#!/usr/bin/env bash
# fenrir-recolectar.sh: metricas de Fenrir para la plataforma (ADR-0010).
#
# Lo lanza fenrir-metricas.timer cada 30 s. Escribe fenrir.prom en el directorio que sirve Thor, que solo
# admite al appliance. El puerto 5000 no se publica: se consulta desde dentro del contenedor.
#
# Solo salen las series de la lista. Quedan fuera las de cada proceso, que llevan su linea de comandos, y
# el recuento de detecciones, que diria cuando hay gente en casa a quien escuche la red.
set -uo pipefail

CONTENEDOR=${FENRIR_CONTENEDOR:-fenrir-frigate}
BASE=${FENRIR_BASE:-/srv/fenrir/config/frigate.db}
SALIDA=${FENRIR_METRICAS_DIR:-/var/lib/yggdrasil-thor}
CGROUP=${FENRIR_CGROUP:-}            # solo para la prueba
ESPERA=${FENRIR_ESPERA:-15}          # s que se espera a Frigate: colgado cuenta como caido

m=()
metrica() { m+=("$1"); }
ayuda() { metrica "# HELP $1 $3"; metrica "# TYPE $1 $2"; }

# --- Frigate ---------------------------------------------------------------------------------------
frigate=$(timeout -k 2 "$ESPERA" docker exec "$CONTENEDOR" curl -sf -m 10 http://127.0.0.1:5000/api/metrics 2>/dev/null \
    | awk '
        /^frigate_(camera|process|skipped|detection)_fps[{]camera_name="[A-Za-z0-9_-]+"[}] / { print; next }
        /^frigate_detector_inference_speed_seconds[{]name="[A-Za-z0-9_-]+"[}] / { print; next }
        /^frigate_storage_(used|total)_bytes[{]storage="[A-Za-z0-9_\/-]+"[}] / { print; next }
        /^frigate_(cpu|mem)_usage_percent[{]pid="frigate.full_system"[}] / { print; next }')
camaras=$(sed -n 's/^frigate_camera_fps{camera_name="\([^"]*\)"}.*/\1/p' <<< "$frigate")

ayuda fenrir_up gauge "1 si Frigate responde y publica sus camaras"
metrica "fenrir_up $([ -n "$camaras" ] && echo 1 || echo 0)"
[ -z "$frigate" ] || metrica "$frigate"

# --- Ultima grabacion ------------------------------------------------------------------------------
# Frigate anota un segmento en la base cuando ya lo ha movido al almacen: si esto no avanza, la camara
# no esta quedando grabada aunque se vea. 0 = ninguna, o no se pudo leer la base.
if [ -n "$camaras" ]; then
    ayuda fenrir_ultima_grabacion_timestamp_seconds gauge "Inicio del ultimo segmento guardado (epoch)"
    while IFS= read -r c; do
        t=$(timeout 8 sqlite3 -readonly -cmd ".timeout 5000" "$BASE" \
            "SELECT CAST(max(start_time) AS INTEGER) FROM recordings WHERE camera = '$c'" 2>/dev/null)
        metrica "fenrir_ultima_grabacion_timestamp_seconds{camera_name=\"$c\"} ${t:-0}"
    done <<< "$camaras"
fi

# --- Contenedor: la fuente de RNF01 y RNF03 --------------------------------------------------------
if [ -z "$CGROUP" ]; then
    pid=$(timeout 5 docker inspect -f '{{.State.Pid}}' "$CONTENEDOR" 2>/dev/null)
    [ "${pid:-0}" -gt 0 ] && CGROUP="/sys/fs/cgroup$(sed -n 's/^0:://p' "/proc/$pid/cgroup" 2>/dev/null)"
fi
if [ -n "$CGROUP" ] && [ -r "$CGROUP/cpu.stat" ]; then
    ayuda fenrir_cpu_usage_seconds_total counter "CPU consumida por el contenedor"
    metrica "fenrir_cpu_usage_seconds_total $(awk '$1 == "usage_usec" { printf "%.3f", $2 / 1e6 }' "$CGROUP/cpu.stat")"
    # Sin la cache de ficheros, que el kernel libera sola: con ella pareceria siempre casi lleno.
    ayuda fenrir_memory_bytes gauge "Memoria del contenedor, sin la cache de ficheros"
    metrica "fenrir_memory_bytes $(awk -v t="$(cat "$CGROUP/memory.current")" \
        '$1 == "active_file" || $1 == "inactive_file" { t -= $2 } END { printf "%.0f", t }' "$CGROUP/memory.stat")"
    ayuda fenrir_memory_limit_bytes gauge "Tope de memoria del contenedor (0 = sin tope)"
    metrica "fenrir_memory_limit_bytes $(sed 's/^max$/0/' "$CGROUP/memory.max")"
fi

ayuda fenrir_recolector_timestamp_seconds gauge "Momento de la ultima recoleccion (epoch)"
metrica "fenrir_recolector_timestamp_seconds $(date +%s)"

tmp=$(mktemp "$SALIDA/.fenrir.prom.XXXXXX") || exit 1
trap 'rm -f "$tmp"' EXIT
printf '%s\n' "${m[@]}" > "$tmp" && chmod 0644 "$tmp" && mv -f "$tmp" "$SALIDA/fenrir.prom"
