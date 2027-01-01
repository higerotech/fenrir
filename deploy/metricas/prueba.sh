#!/usr/bin/env bash
# Prueba fenrir-recolectar.sh con un docker simulado. Las series son las de un Frigate 0.18.4 real.
set -euo pipefail
cd "$(dirname "$0")"
SCRIPT=$PWD/fenrir-recolectar.sh
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
mal=0
ok() { if eval "$2"; then echo "ok  $1"; else echo "MAL $1"; mal=1; fi; }

mkdir -p "$t/bin" "$t/cg" "$t/salida"
export FENRIR_BASE=$t/frigate.db FENRIR_METRICAS_DIR=$t/salida FENRIR_CGROUP=$t/cg FENRIR_ESPERA=3
F=$t/salida/fenrir.prom
cat > "$t/bin/docker" <<EOF
#!/bin/sh
[ ! -e "$t/colgado" ] || exec sleep 30
[ ! -e "$t/caido" ] || exit 1
cat "$t/metricas"
EOF
chmod +x "$t/bin/docker"
export PATH=$t/bin:$PATH
cat > "$t/metricas" <<'EOF'
# HELP frigate_camera_fps x
frigate_audio_rms{camera_name="cam_01"} 0.0
frigate_camera_fps{camera_name="cam_01"} 4.1
frigate_camera_fps{camera_name="cam_02"} 4.0
frigate_detection_fps{camera_name="cam_01"} 4.1
frigate_process_fps{camera_name="cam_01"} 4.0
frigate_skipped_fps{camera_name="cam_01"} 0.0
frigate_detector_inference_speed_seconds{name="cpu0"} 0.05
frigate_cpu_usage_percent{pid="frigate.full_system"} 36.8
frigate_mem_usage_percent{pid="frigate.full_system"} 39.8
frigate_cpu_usage_percent{cmdline="ffmpeg -i rtsp://usuario:clave@192.0.2.10/stream1",pid="77"} 12.0
frigate_storage_total_bytes{storage="/media/frigate/recordings"} 4.68256e+011
frigate_storage_used_bytes{storage="/media/frigate/recordings"} 1.574e+09
frigate_camera_events_total{camera="cam_01",label="person"} 7.0
EOF
printf 'usage_usec 3847900537\nnr_periods 1\n' > "$t/cg/cpu.stat"
echo 2729803776 > "$t/cg/memory.current"; echo 3221225472 > "$t/cg/memory.max"
printf 'anon 900000000\ninactive_file 1628114944\nactive_file 1688832\n' > "$t/cg/memory.stat"
sqlite3 "$FENRIR_BASE" "CREATE TABLE recordings(camera TEXT, start_time REAL);
  INSERT INTO recordings VALUES('cam_01', 1000.5), ('cam_01', 2000.7), ('cam_02', 1500.2);"

correr() { bash "$SCRIPT"; }
tiene() { grep -qxF -- "$1" "$F"; }

echo "== en marcha"
ok "termina bien" correr
ok "fenrir_up a 1" 'tiene "fenrir_up 1"'
ok "pasan las series de la lista" '[ "$(grep -c "^frigate_" "$F")" = 10 ]'
ok "ni lineas de comandos, ni RTSP, ni detecciones, ni audio" '! grep -qE "cmdline|rtsp|events|audio" "$F"'
ok "ultima grabacion de cada camara" 'tiene "fenrir_ultima_grabacion_timestamp_seconds{camera_name=\"cam_01\"} 2000" && tiene "fenrir_ultima_grabacion_timestamp_seconds{camera_name=\"cam_02\"} 1500"'
ok "CPU en segundos" 'tiene "fenrir_cpu_usage_seconds_total 3847.901"'
ok "memoria sin la cache de ficheros, y su tope" 'tiene "fenrir_memory_bytes 1100000000" && tiene "fenrir_memory_limit_bytes 3221225472"'
ok "marca de tiempo de ahora" '[ $(($(date +%s) - $(sed -n "s/^fenrir_recolector_timestamp_seconds //p" "$F"))) -lt 20 ]'
ok "legible por el servidor y sin restos" '[ "$(stat -c %a "$F")" = 644 ] && [ "$(ls -A "$t/salida")" = fenrir.prom ]'

echo "== cuando algo falla"
sqlite3 "$FENRIR_BASE" "DELETE FROM recordings WHERE camera='cam_02'"
ok "camara sin ninguna grabacion: 0" 'correr && tiene "fenrir_ultima_grabacion_timestamp_seconds{camera_name=\"cam_02\"} 0"'
mv "$FENRIR_BASE" "$t/otra"; ok "sin base: 0, no una serie que falta" 'correr && tiene "fenrir_ultima_grabacion_timestamp_seconds{camera_name=\"cam_01\"} 0"'; mv "$t/otra" "$FENRIR_BASE"
touch "$t/caido"; ok "Frigate caido: fenrir_up a 0 y ninguna serie suya" 'correr && tiene "fenrir_up 0" && ! grep -q "^frigate_" "$F"'; rm "$t/caido"
# shellcheck disable=SC2034   # `i` se usa dentro del eval
i=$(date +%s)
touch "$t/colgado"; ok "Frigate colgado: fenrir_up a 0 sin quedarse esperando" 'correr && tiene "fenrir_up 0" && [ $(($(date +%s) - i)) -lt 10 ]'; rm "$t/colgado"
cp "$t/metricas" "$t/m"; : > "$t/metricas"; ok "respuesta vacia: fenrir_up a 0" 'correr && tiene "fenrir_up 0"'; mv "$t/m" "$t/metricas"
[ -z "${COPIAR_PROM:-}" ] || { correr && cp "$F" "$COPIAR_PROM"; }    # para promtool check metrics
exit $mal
