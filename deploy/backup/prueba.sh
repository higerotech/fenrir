#!/usr/bin/env bash
# Prueba fenrir-respaldar.sh con datos simulados. El esquema es el de una base real de Frigate 0.18.4.
set -euo pipefail
cd "$(dirname "$0")"
SCRIPT=$PWD/fenrir-respaldar.sh
t=$(mktemp -d); m=$(mktemp -d /dev/shm/fenrir.XXXXXX)    # media/ en otro sistema de ficheros, como en produccion
trap 'rm -rf "$t" "$m"' EXIT
[ "$(stat -c %d "$t")" != "$(stat -c %d "$m")" ] || { echo "MAL /dev/shm y $t son el mismo sistema de ficheros: la prueba no valdria"; exit 1; }
mal=0
ok() { if eval "$2"; then echo "ok  $1"; else echo "MAL $1"; mal=1; fi; }

ahora=$(date -u +%s); T=$((ahora - 7200))    # la hora 0 de los datos: hace dos horas
D=$t/fenrir; NAS=$t/nas; N=$NAS/fenrir; E=$t/estado
export FENRIR_DATOS=$D FENRIR_APP=$t/app RESPALDO_NAS=$NAS RESPALDO_CLAVE=$t/clave.pub RESPALDO_ESTADO=$E

# mountpoint, tee y ls falsos: el NAS de la prueba es una carpeta, y a veces falla.
mkdir -p "$t/bin" "$D/config"; ln -s "$m" "$D/media"
mkdir -p "$D/media/recordings/h/cam_01" "$D/media/recordings/h/cam_02" "$D/media/clips/review" "$D/media/exports" "$t/app" "$NAS"
printf '#!/bin/sh\n[ ! -e "%s/sin-montar" ]\n' "$t" > "$t/bin/mountpoint"
printf '#!/bin/sh\nif [ -e "%s/corrompe" ]; then /usr/bin/tee "$1.x"; { cat "$1.x"; echo x; } > "$1"; rm "$1.x"; else exec /usr/bin/tee "$@"; fi\n' "$t" > "$t/bin/tee"
printf '#!/bin/sh\n[ ! -e "%s/colgado" ] || exec sleep 30\nexec /bin/ls "$@"\n' "$t" > "$t/bin/ls"
chmod +x "$t/bin/"*
export PATH=$t/bin:$PATH
age-keygen -o "$t/clave.key" 2>/dev/null
age-keygen -y "$t/clave.key" > "$RESPALDO_CLAVE"

echo "CLAVE_CAMARA=secreta" > "$t/app/.env"; echo "services: {}" > "$t/app/docker-compose.yml"
echo "mqtt: {}" > "$D/config/config.yml"; echo jwt > "$D/config/.jwt_secret"
sql() { sqlite3 "$D/config/frigate.db" "$1"; }
sql 'PRAGMA journal_mode=wal;
CREATE TABLE "recordings" ("id" VARCHAR(30) NOT NULL PRIMARY KEY, "camera" VARCHAR(20) NOT NULL, "path" VARCHAR(255) NOT NULL, "start_time" DATETIME NOT NULL, "end_time" DATETIME NOT NULL, "duration" REAL NOT NULL, "objects" INTEGER, "motion" INTEGER, "segment_size" REAL NOT NULL, "dBFS" INTEGER, "regions" INTEGER, "motion_heatmap" TEXT NULL);
CREATE TABLE "reviewsegment" ("id" VARCHAR(30) NOT NULL PRIMARY KEY, "camera" VARCHAR(20) NOT NULL, "start_time" DATETIME NOT NULL, "end_time" DATETIME, "severity" VARCHAR(30) NOT NULL, "thumb_path" VARCHAR(255) NOT NULL, "data" JSON NOT NULL);
CREATE TABLE "export" ("id" VARCHAR(30) NOT NULL PRIMARY KEY, "camera" VARCHAR(20) NOT NULL, "name" VARCHAR(100) NOT NULL, "date" DATETIME NOT NULL, "video_path" VARCHAR(255) NOT NULL, "thumb_path" VARCHAR(255) NOT NULL, "in_progress" INTEGER NOT NULL, "export_case_id" VARCHAR(30) NULL);' > /dev/null

for cam in cam_01 cam_02; do for s in $(seq 0 10 590); do    # 10 min de segmentos de 10 s por camara
    r=recordings/h/$cam/$s.mp4; echo "$cam $s" > "$D/media/$r"
    echo "INSERT INTO recordings VALUES('$cam-$s','$cam','/media/frigate/$r',$((T + s)),$((T + s + 10)),10,0,0,1,0,0,NULL);"
done; done | sqlite3 "$D/config/frigate.db"
alerta() {   # id, camara, inicio, fin (o NULL), gravedad
    local fin=NULL; [ "$4" = NULL ] || fin=$((T + $4))
    echo thumb > "$D/media/clips/review/thumb-$2-$1.webp"; echo foto > "$D/media/clips/$2-ev$1.jpg"
    sql "INSERT INTO reviewsegment VALUES('$1','$2',$((T + $3)),$fin,'$5','/media/frigate/clips/review/thumb-$2-$1.webp','{\"detections\":[\"ev$1\"],\"objects\":[\"person\"]}');"
}
exportado() { echo "video $1" > "$D/media/exports/$1.mp4"; sql "INSERT INTO export VALUES('$1','cam_01','$1',$T,'/media/frigate/exports/$1.mp4','x',$2,NULL);"; }
alerta a1 cam_01 107 113 alert          # cruza dos segmentos; con el margen (102-118) siguen siendo 100 y 110
alerta a2 cam_02 206 214 alert          # con el margen (201-219): 200 y 210
alerta a3 cam_02 303 312 alert          # el margen (298-317) suma el segmento anterior: 290, 300 y 310
alerta gato cam_01 400 410 detection    # no es alerta
alerta viva cam_01 500 NULL alert       # sin terminar
exportado x1 0; exportado x2 1          # x2 sigue en proceso

correr() { sleep 1; bash "$SCRIPT" > "$t/log" 2>&1; }    # 1 s: el nombre lleva la hora
cuantos() { find "$N" -name "fenrir-$1-*.tar.age" | wc -l; }
abrir() { rm -rf "$t/r"; mkdir "$t/r"; age -d -i "$t/clave.key" "$(find "$N" -name "fenrir-$1-*.tar.age" | sort | tail -n 1)" | tar -x -C "$t/r"; }
videos() { (cd "$t/r" && find media/recordings -type f | sed 's/^media.recordings.h.//' | sort | tr '\n' ' '); }

echo "== primera noche"
ok "termina bien" correr || cat "$t/log"
abrir alertas
ok "solo los segmentos de las alertas, con margen" '[ "$(videos)" = "cam_01/100.mp4 cam_01/110.mp4 cam_02/200.mp4 cam_02/210.mp4 cam_02/290.mp4 cam_02/300.mp4 cam_02/310.mp4 " ]'
ok "contenido intacto" 'cmp -s "$t/r/media/recordings/h/cam_02/290.mp4" "$D/media/recordings/h/cam_02/290.mp4"'
ok "capturas de las tres alertas y de nada mas" '[ "$(find "$t/r/media/clips" -type f | wc -l)" = 6 ]'
ok "indice con las tres alertas" '[ "$(wc -l < "$t/r/alertas.tsv")" = 4 ] && grep -q "a3.*290.mp4.*310.mp4" "$t/r/alertas.tsv"'
abrir exportados; ok "solo el exportado terminado" '[ "$(find "$t/r" -type f -printf %f)" = x1.mp4 ]'
abrir config
ok "configuracion, .env y secreto de sesion" 'grep -q secreta "$t/r/despliegue/.env" && [ -f "$t/r/config/config.yml" ] && [ -f "$t/r/config/.jwt_secret" ]'
ok "base integra, sin wal ni shm" '[ "$(sqlite3 "$t/r/config/frigate.db" "pragma integrity_check; select count(*) from recordings")" = "$(printf "ok\n120")" ] && [ ! -e "$t/r/config/frigate.db-wal" ]'
ok "ningun dato en claro en el NAS" '! grep -rqE "secreta|cam_0|person" "$N"'
ok "otra clave no abre la copia" 'age-keygen -o "$t/otra.key" 2>/dev/null; ! age -d -i "$t/otra.key" "$N"/fenrir-config-*.age >/dev/null 2>&1'
ok "sumas correctas y permisos cerrados" '(cd "$N" && sha256sum -c --quiet ./*.sha256) && [ -z "$(find "$N" -perm /077)" ]'
ok "anota exito e intento" '[ $(($(date +%s) - $(cat "$E/ultimo-exito"))) -lt 30 ] && [ "$(cut -d" " -f2 "$E/ultimo-intento")" = 1 ]'
ok "no deja restos" '[ ! -e "$D/.respaldo" ] && [ ! -e "$D/media/.respaldo" ] && [ -z "$(find "$N" -name ".*.parcial")" ]'

echo "== segunda noche, sin novedades"
ok "solo sube la configuracion" 'correr && [ "$(cuantos config) $(cuantos alertas) $(cuantos exportados)" = "2 1 1" ]'

echo "== noches malas"
sql "UPDATE reviewsegment SET end_time=$((T + 505)) WHERE id='viva'; UPDATE export SET in_progress=0 WHERE id='x2'"
touch "$N/fenrir-alertas-20200101T000000Z.tar.age"; cp "$E/ultimo-exito" "$t/exito"
falla() {   # nombre, texto esperado: falla por ese motivo, no toca lo que habia ni anota exito
    find "$N" -type f ! -name '.*' -exec sha256sum {} + > "$t/previo"
    cuantos alertas > "$t/previas"
    if correr; then echo "MAL $1: no fallo"; mal=1; return; fi
    ok "$1" 'grep -q "'"$2"'" "$t/log" && sha256sum -c --quiet "$t/previo" && [ "$(cuantos alertas)" = "$(cat "$t/previas")" ] && cmp -s "$E/ultimo-exito" "$t/exito" && [ "$(cut -d" " -f2 "$E/ultimo-intento")" = 0 ]'
}
touch "$t/sin-montar"; falla "NAS sin montar" "no esta montado"; rm "$t/sin-montar"
touch "$t/colgado"; RESPALDO_ESPERA_NAS=2 falla "NAS colgado" "no responde"; rm "$t/colgado"
touch "$t/corrompe"; falla "el NAS corrompe lo escrito" "no coincide"; rm "$t/corrompe"
sql "PRAGMA wal_checkpoint(TRUNCATE)" >/dev/null; cp "$D/config/frigate.db" "$t/buena.db"
dd if=/dev/urandom of="$D/config/frigate.db" bs=4096 seek=2 count=6 conv=notrunc status=none; falla "base corrupta" "base"; rm -f "$D"/config/frigate.db*; cp "$t/buena.db" "$D/config/frigate.db"
cat "$t/clave.key" >> "$RESPALDO_CLAVE"; falla "clave privada en el host" "PRIVADA"; age-keygen -y "$t/clave.key" > "$RESPALDO_CLAVE"
rm "$D/media"; falla "almacen de video sin montar" "almacen"; ln -s "$m" "$D/media"
mv "$D/media/recordings" "$t/rec"; falla "la base apunta a videos que no existen" "ninguno"; mv "$t/rec" "$D/media/recordings"
exec 8> "$E/cerrojo"; flock 8; ok "no corren dos a la vez" '! correr 8>&- && grep -q "ya hay otro" "$t/log"'; exec 8>&-

echo "== la noche siguiente"
rm "$D/media/recordings/h/cam_01/490.mp4"    # purgado mientras tanto
ok "se recupera y avisa de lo ya purgado" 'correr && grep -q "AVISO: 1 de 3" "$t/log"' || cat "$t/log"
abrir alertas; ok "trae la alerta pendiente y solo esa" '[ "$(videos)" = "cam_01/500.mp4 cam_01/510.mp4 " ]'
abrir exportados; ok "trae el exportado pendiente" '[ "$(find "$t/r" -type f -printf %f)" = x2.mp4 ]'
ok "borra la alerta caducada" '[ ! -e "$N/fenrir-alertas-20200101T000000Z.tar.age" ] && [ "$(cuantos alertas)" = 2 ]'

echo "== retencion"
d() { date -u -d "-$1 days" +%Y%m%dT%H%M%SZ; }
touch "$N/fenrir-alertas-$(d 29).tar.age" "$N/fenrir-alertas-$(d 31).tar.age" "$N/fenrir-exportados-$(d 179).tar.age" "$N/fenrir-exportados-$(d 181).tar.age" "$N/fenrir-alertas-raro.tar.age"
for i in $(seq 1 20); do touch "$N/fenrir-config-$(d $((i + 1))).tar.age"; done
ok "termina bien" correr
ok "alertas a 30 dias y exportados a 180" '[ -e "$N/fenrir-alertas-$(d 29 | cut -c1-8)"*.age ] && [ -z "$(find "$N" -name "fenrir-alertas-$(d 31 | cut -c1-8)*" -o -name "fenrir-exportados-$(d 181 | cut -c1-8)*")" ] && [ -n "$(find "$N" -name "fenrir-exportados-$(d 179 | cut -c1-8)*")" ]'
ok "14 configuraciones, las mas nuevas" '[ "$(cuantos config)" = 14 ] && [ -z "$(find "$N" -name "fenrir-config-$(d 21 | cut -c1-8)*")" ]'
ok "no toca un nombre que no entiende" '[ -e "$N/fenrir-alertas-raro.tar.age" ]'
sql "DELETE FROM reviewsegment WHERE id='a1'"; correr || true
sql "INSERT INTO reviewsegment SELECT 'a4',camera,start_time,end_time,severity,thumb_path,data FROM reviewsegment WHERE id='a2'"; correr || true
ok "olvida las alertas que Frigate purgo" '! grep -qx a1 "$E/alertas-copiadas" && grep -qx a4 "$E/alertas-copiadas"'
exit $mal
