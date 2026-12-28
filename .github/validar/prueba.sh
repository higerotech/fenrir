#!/usr/bin/env bash
# Comprueba que los validadores fallan cuando deben: rompe una copia de cada cosa y exige el error.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
PY=${PYTHON:-python3}
mal=0

debe_fallar() {   # nombre, texto esperado, comando...
  local nombre=$1 texto=$2 salida; shift 2
  if salida=$("$@" 2>&1); then echo "MAL $nombre: no fallo"; mal=1
  elif grep -qF "$texto" <<<"$salida"; then echo "ok  $nombre"
  else echo "MAL $nombre: fallo por otro motivo: $salida"; mal=1; fi
}
compose_roto() {   # nombre, texto esperado, fichero, expresion de sed
  rm -rf "$tmp/deploy"; cp -r deploy "$tmp/deploy"
  sed -i "$4" "$tmp/deploy/$3"
  if cmp -s "deploy/$3" "$tmp/deploy/$3"; then echo "MAL $1: el sed no cambio nada"; mal=1; return; fi
  debe_fallar "$1" "$2" "$PY" .github/validar/compose.py "$tmp/deploy"
}

mkdir "$tmp/docs"
printf '%s\n' '```mermaid' 'flowchart LR' '  A[sin cerrar --> B' '```' > "$tmp/docs/roto.md"
debe_fallar "diagrama roto" "roto.md:1" node .github/validar/mermaid.mjs "$tmp/docs"
rm "$tmp/docs/roto.md"
debe_fallar "carpeta sin diagramas" "0 diagramas" node .github/validar/mermaid.mjs "$tmp/docs"

compose_roto "Compose con una clave invalida" "docker compose config:" docker-compose.yml 's/^    container_name:/    nombre_inventado:/'
compose_roto "variable sin definir" "avisa" .env.example '/^RENDER_GID=/d'
compose_roto "imagen sin digest" "sin digest" docker-compose.yml 's/@sha256:[0-9a-f]*//'
compose_roto "puerto en todas las interfaces" "(T5)" docker-compose.yml 's/"${FRIGATE_LAN_IP}:8971:8971"/"8971:8971"/'
compose_roto "puerto 8554 publicado" "(T6)" docker-compose.yml 's/:8971:8971"/:8554:8554"/'
compose_roto "config.yml roto" "YAML valido" frigate/config.yml 's/^mqtt:/mqtt: [/'
compose_roto "variable que el Compose no pasa" "FRIGATE_NUEVA" frigate/config.yml 's/{FRIGATE_MQTT_HOST}/{FRIGATE_NUEVA}/'
exit $mal
