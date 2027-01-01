#!/usr/bin/env bash
# fenrir-respaldar.sh: respaldo nocturno y cifrado de Fenrir al NAS (ADR-0011).
#
# Sube hasta tres archivos por noche, cifrados con age antes de salir del host:
#   fenrir-config-<UTC>.tar.age       config/, el despliegue con su .env y una copia de frigate.db
#   fenrir-alertas-<UTC>.tar.age      video y capturas de las alertas terminadas que aun no se copiaron
#   fenrir-exportados-<UTC>.tar.age   exportados terminados que aun no se copiaron
# Este host solo tiene la clave publica: no puede abrir lo que sube.
#
# El continuo no se copia. El video de las alertas esta en media/recordings/ mezclado con el, y solo
# la base sabe que segmentos son de una alerta: media/clips/ guarda capturas, no video.
#
# Lo lanza fenrir-respaldo.timer. A mano: sudo systemctl start fenrir-respaldo.service
set -euo pipefail
umask 077

DATOS=${FENRIR_DATOS:-/srv/fenrir}                       # config/ y media/
APP=${FENRIR_APP:-/srv/apps/fenrir}                      # docker-compose.yml y .env
NAS=${RESPALDO_NAS:-/mnt/nas/respaldos}                  # tiene que ser un punto de montaje
DESTINO=${RESPALDO_DESTINO:-$NAS/fenrir}
CLAVE=${RESPALDO_CLAVE:-/etc/fenrir-respaldo.pub}        # clave PUBLICA de age
ESTADO=${RESPALDO_ESTADO:-/var/lib/fenrir-respaldo}
ESPERA_NAS=${RESPALDO_ESPERA_NAS:-60}                    # s que se espera a que el NAS responda
COPIAS_CONFIG=${RESPALDO_COPIAS_CONFIG:-14}
DIAS_ALERTAS=${RESPALDO_DIAS_ALERTAS:-30}
DIAS_EXPORTADOS=${RESPALDO_DIAS_EXPORTADOS:-180}
MARGEN=5        # s que Frigate conserva antes y despues de una alerta (pre_capture, post_capture)
REPOSO=${RESPALDO_REPOSO:-900}   # s tras el final de una alerta: sus ultimos segmentos ya estan en disco

inicio=$(date -u +%s)
fecha=$(date -u +%Y%m%dT%H%M%SZ)
tmp=$DATOS/.respaldo             # lleva credenciales: en el disco del host, nunca en media/, que puede ser un NFS
video=$DATOS/media/.respaldo     # junto a los videos: se enlazan, y un enlace no cruza de un disco a otro

log() { echo "respaldo: $*"; }
die() { echo "respaldo: ERROR: $*" >&2; exit 1; }

mkdir -p "$ESTADO"
exec 9> "$ESTADO/cerrojo"
flock -n 9 || { echo "respaldo: ya hay otro en curso" >&2; exit 1; }

# "<inicio> <1|0> <duracion_s>", salga bien o mal: Thor lo publica.
al_salir() {
    local rc=$? resultado=0
    [ "$rc" = 0 ] && resultado=1
    rm -rf "$tmp" "$video" || echo "respaldo: AVISO: quedan restos en $tmp o $video" >&2
    echo "$inicio $resultado $(( $(date -u +%s) - inicio ))" > "$ESTADO/ultimo-intento.tmp" \
        && mv -f "$ESTADO/ultimo-intento.tmp" "$ESTADO/ultimo-intento" || echo "respaldo: AVISO: no pude anotar el intento" >&2
}
trap al_salir EXIT
trap 'exit 143' TERM
trap 'exit 130' INT

[ -f "$DATOS/config/frigate.db" ] || die "no existe $DATOS/config/frigate.db: ¿esta montado el disco?"
[ -d "$DATOS/media/" ] || die "no existe $DATOS/media: ¿esta montado el almacen?"
[ -f "$APP/.env" ] || die "no existe $APP/.env"
[ -s "$CLAVE" ] || die "falta la clave publica en $CLAVE"
if grep -q "AGE-SECRET-KEY" "$CLAVE"; then die "$CLAVE contiene la clave PRIVADA: quitarla de este host"; fi

# El primer acceso dispara el automontaje. Sin comprobar el montaje se escribiria en el disco del sistema.
timeout -k 5 "$ESPERA_NAS" ls "$NAS" >/dev/null || die "el NAS no responde en $NAS"
mountpoint -q "$NAS" || die "$NAS no esta montado"
mkdir -p "$DESTINO"
chmod 700 "$DESTINO"
rm -f "$DESTINO"/.fenrir-*.parcial    # restos de una noche interrumpida

rm -rf "$tmp" "$video"    # si una noche murio a medias, sus enlaces retienen espacio ya purgado
mkdir "$tmp" "$video"

# ---------------------------------------------------------------------------------------------
# subir <tipo> <directorio>: cifra al vuelo, relee del NAS y solo entonces le da su nombre.
subir() {
    local nombre="fenrir-$1-$fecha.tar.age" suma releida
    local parcial="$DESTINO/.$nombre.parcial"
    suma=$(tar -C "$2" --numeric-owner -cf - . | age -R "$CLAVE" | tee "$parcial" | sha256sum | cut -d' ' -f1)
    sync "$parcial"
    dd if="$parcial" iflag=nocache count=0 status=none 2>/dev/null || true   # que la relectura no salga de la cache
    releida=$(sha256sum < "$parcial" | cut -d' ' -f1)
    [ "$suma" = "$releida" ] || die "$nombre no coincide al releerlo del NAS"
    echo "$suma  $nombre" > "$DESTINO/$nombre.sha256"
    mv -f "$parcial" "$DESTINO/$nombre"
    log "$nombre verificado ($(du -h "$DESTINO/$nombre" | cut -f1))"
}

# enlazar <lista> <directorio>: enlaza las rutas de la lista. Asi la purga de Frigate no puede
# quitarlas a mitad de la subida. Una que ya no esta se avisa; si no esta ninguna, algo va mal.
enlazar() {
    local ruta total=0 faltan=0
    while IFS= read -r ruta; do
        case "$ruta" in *..*) die "ruta inesperada en la base: $ruta" ;; media/?*) ;; *) die "ruta inesperada en la base: $ruta" ;; esac
        total=$((total + 1))
        mkdir -p "$2/$(dirname "$ruta")"
        ln "$DATOS/$ruta" "$2/$ruta" 2>/dev/null && continue
        [ ! -e "$DATOS/$ruta" ] || die "no pude enlazar $ruta"
        faltan=$((faltan + 1))
    done < "$1"
    [ "$total" = 0 ] || [ "$faltan" -lt "$total" ] || die "no existe ninguno de los $total ficheros que dice la base"
    [ "$faltan" = 0 ] || log "AVISO: $faltan de $total ficheros ya no estan en disco"
}

# --- 1. Configuracion ----------------------------------------------------------------------------
mkdir -p "$tmp/config/config"
base=$tmp/config/config/frigate.db
# .backup es consistente con Frigate escribiendo; cp o rsync no.
sqlite3 -readonly -cmd ".timeout 60000" "$DATOS/config/frigate.db" ".backup '$base'" || die "no pude copiar la base"
[ "$(sqlite3 "$base" 'PRAGMA journal_mode=delete; PRAGMA integrity_check;' 2>/dev/null | tail -n 1)" = ok ] \
    || die "la copia de la base no pasa integrity_check"
find "$DATOS/config" -mindepth 1 -maxdepth 1 ! -name 'frigate.db*' ! -name backup.db ! -name model_cache \
    -exec cp -a -t "$tmp/config/config" {} +
cp -a "$APP" "$tmp/config/despliegue"
subir config "$tmp/config"

# --- 2. Que alertas y exportados faltan por copiar -----------------------------------------------
# Se recuerda lo ya copiado por su id y no por una fecha: una alerta que se cierra tarde o una noche
# fallida no dejan huecos.
touch "$ESTADO/alertas-copiadas" "$ESTADO/exportados-copiados"
mkdir -p "$video/alertas" "$video/exportados"
sqlite3 -readonly -bail "$base" > /dev/null <<SQL || die "no pude consultar la base"
.mode tabs
CREATE TEMP TABLE copiadas(id TEXT);
CREATE TEMP TABLE copiados(id TEXT);
.import --schema temp '$ESTADO/alertas-copiadas' copiadas
.import --schema temp '$ESTADO/exportados-copiados' copiados
CREATE TEMP TABLE alertas AS
  SELECT id, camera, start_time, end_time, thumb_path, data FROM reviewsegment
  WHERE severity = 'alert' AND end_time IS NOT NULL AND end_time < $inicio - $REPOSO
    AND id NOT IN (SELECT id FROM copiadas);
CREATE TEMP TABLE segmentos AS
  SELECT a.id AS alerta, r.path FROM alertas a JOIN recordings r
    ON r.camera = a.camera AND r.start_time <= a.end_time + $MARGEN AND r.end_time >= a.start_time - $MARGEN;
.output '$tmp/alertas.ids'
SELECT id FROM alertas;
.output '$tmp/alertas.rutas'
SELECT DISTINCT replace(path, '/media/frigate/', 'media/') FROM segmentos ORDER BY 1;
.output '$tmp/alertas.capturas'
SELECT replace(thumb_path, '/media/frigate/', 'media/') FROM alertas WHERE thumb_path <> ''
UNION SELECT 'media/clips/' || a.camera || '-' || d.value || s.sufijo
  FROM alertas a, json_each(a.data, '\$.detections') d,
    (SELECT '.jpg' AS sufijo UNION SELECT '-clean.webp' UNION SELECT '-clean.png') s;
.output '$video/alertas/alertas.tsv'
SELECT 'inicio_utc', 'fin_utc', 'camara', 'objetos', 'id', 'segmentos';
SELECT datetime(start_time, 'unixepoch'), datetime(end_time, 'unixepoch'), camera,
    json_extract(data, '\$.objects'), id,
    (SELECT group_concat(replace(path, '/media/frigate/', 'media/'), ' ') FROM (SELECT path FROM segmentos WHERE alerta = alertas.id ORDER BY path))
  FROM alertas ORDER BY start_time;
.output '$tmp/exportados.ids'
SELECT id FROM export WHERE in_progress = 0 AND id NOT IN (SELECT id FROM copiados);
.output '$tmp/exportados.rutas'
SELECT replace(video_path, '/media/frigate/', 'media/') FROM export
  WHERE in_progress = 0 AND id NOT IN (SELECT id FROM copiados);
SQL

# marcar <tipo> <fichero de estado> <tabla>: suma lo copiado y olvida lo que Frigate ya purgo.
marcar() {
    cat "$2" "$tmp/$1.ids" | sort -u > "$2.nuevo"
    sqlite3 -readonly "$base" "SELECT id FROM $3" | sort -u | comm -12 - "$2.nuevo" > "$2.vigente"
    mv -f "$2.vigente" "$2"
    rm -f "$2.nuevo"
}

# --- 3. Alertas ------------------------------------------------------------------------------------
if [ -s "$tmp/alertas.ids" ]; then
    enlazar "$tmp/alertas.rutas" "$video/alertas"
    # No toda alerta tiene todas las capturas: se enlazan las que haya.
    while IFS= read -r ruta; do [ ! -f "$DATOS/$ruta" ] || echo "$ruta"; done \
        < "$tmp/alertas.capturas" > "$tmp/alertas.capturas-hay"
    enlazar "$tmp/alertas.capturas-hay" "$video/alertas"
    subir alertas "$video/alertas"
    marcar alertas "$ESTADO/alertas-copiadas" reviewsegment
fi
log "alertas nuevas: $(wc -l < "$tmp/alertas.ids")"

# --- 4. Exportados ---------------------------------------------------------------------------------
if [ -s "$tmp/exportados.ids" ]; then
    enlazar "$tmp/exportados.rutas" "$video/exportados"
    subir exportados "$video/exportados"
    marcar exportados "$ESTADO/exportados-copiados" export
fi
log "exportados nuevos: $(wc -l < "$tmp/exportados.ids")"

# --- 5. Retencion ----------------------------------------------------------------------------------
# Solo se llega aqui con todo lo de esta noche verificado. La fecha es la del nombre: la del fichero
# la pone el reloj del NAS.
shopt -s nullglob
borrados=0
borrar() { rm -f "$1" "$1.sha256"; borrados=$((borrados + 1)); }
caducar() {   # tipo, dias
    local f marca limite
    limite=$(date -u -d "-$2 days" +%Y%m%dT%H%M%SZ)
    for f in "$DESTINO/fenrir-$1-"*.tar.age; do
        marca=${f##*/fenrir-"$1"-}; marca=${marca%.tar.age}
        [[ "$marca" =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || continue
        if [[ "$marca" < "$limite" ]]; then borrar "$f"; fi
    done
}
caducar alertas "$DIAS_ALERTAS"
caducar exportados "$DIAS_EXPORTADOS"
configs=("$DESTINO"/fenrir-config-*.tar.age)    # el glob sale ordenado, del mas antiguo al mas nuevo
for ((i = 0; i < ${#configs[@]} - COPIAS_CONFIG; i++)); do borrar "${configs[i]}"; done

date -u +%s > "$ESTADO/ultimo-exito.tmp"
mv -f "$ESTADO/ultimo-exito.tmp" "$ESTADO/ultimo-exito"
log "completo en $(( $(date -u +%s) - inicio )) s; $borrados caducado(s) borrado(s)"
