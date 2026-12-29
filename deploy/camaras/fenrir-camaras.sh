#!/bin/bash
# Pide la cuenta local de cada camara, la guarda en un fichero que solo lee root y prueba el video.
#   sudo fenrir-camaras          pide las cuentas y prueba   (Enter en el usuario: conserva la que hay)
#   sudo fenrir-camaras probar   solo prueba
# Las contrasenas no se muestran ni salen de este host. Se guardan codificadas para URL, como las quiere Frigate.
set -euo pipefail
umask 077
F=/etc/fenrir-camaras.env
IMG=ghcr.io/blakeblackshear/frigate:0.18.4@sha256:8fb6d291e58e6ace8bf597a88090b54a4227f01f52573f3c7aec421e3de9821b
[ "$(id -u)" = 0 ] || { echo "ejecutar con sudo" >&2; exit 1; }
[ -s "$F" ] || { echo "falta $F" >&2; exit 1; }
url() { python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.stdin.read(), safe=""))'; }
poner() { # clave; el valor va por el entorno (V), nunca como argumento
    K=$1 awk 'BEGIN{k=ENVIRON["K"]} index($0,k "=")==1{next} {print} END{print k "=" ENVIRON["V"]}' "$F" > "$F.nuevo"
    chmod 600 "$F.nuevo"; mv "$F.nuevo" "$F"
}
if [ "${1:-}" != probar ]; then
    for n in 1 2; do
        ip=$(sed -n "s/^FRIGATE_CAM${n}_IP=//p" "$F")
        echo; echo "Camara $n ($ip)"
        read -rp "  Usuario de la cuenta de camara: " u
        [ -n "$u" ] || { echo "  sin cambios"; continue; }
        while :; do
            read -rsp "  Contrasena (no se ve al escribir): " a; echo
            read -rsp "  Repitela: " b; echo
            [ -n "$a" ] && [ "$a" = "$b" ] && break
            echo "  vacia o no coinciden; otra vez"
        done
        V=$(printf %s "$u" | url) poner "FRIGATE_CAM${n}_USER"
        V=$(printf %s "$a" | url) poner "FRIGATE_CAM${n}_PASSWORD"
        unset u a b; echo "  guardada"
    done
fi
v() { sed -n "s/^FRIGATE_CAM$1_PASSWORD=//p" "$F"; }
if [ -n "$(v 1)" ] && [ "$(v 1)" = "$(v 2)" ]; then echo; echo "AVISO: las dos camaras tienen la misma contrasena; debe ser distinta"; fi
echo
for n in 1 2; do
    [ -n "$(v $n)" ] || { echo "Camara $n: sin cuenta guardada"; continue; }
    for s in stream1 stream2; do
        echo "Camara $n, $s:"
        # shellcheck disable=SC2016  # las variables las expande el shell del contenedor
        docker run --rm --env-file "$F" -e N=$n -e S=$s --entrypoint sh "$IMG" -c '
            eval "U=\$FRIGATE_CAM${N}_USER P=\$FRIGATE_CAM${N}_PASSWORD I=\$FRIGATE_CAM${N}_IP"
            timeout 20 /usr/lib/ffmpeg/8.0/bin/ffprobe -v error -rtsp_transport tcp \
                -show_entries stream=codec_type,codec_name,width,height -of csv "rtsp://$U:$P@$I:554/$S" 2>&1 \
                | sed "s#//.*@#//***@#" | sort -u; :' | sed 's/^/  /' | grep . || echo "  sin respuesta"
    done
done
