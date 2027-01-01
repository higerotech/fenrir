# Despliegue — NVR Doméstico Frigate (runbook paso a paso)

* **Estado:** draft — reescrito para `nidavellir` el 2026-12-27 (HIG-339), **sin ejecutar todavía**. Pasa a
  `approved` al cerrar el Gate 4 con las desviaciones reales anotadas. El runbook del appliance está en el
  historial de git.
* **Fecha:** 2026-08-30
* **Decisores:** Jeremi
* **Fase AI-DLC:** 05-deployment
* **Versión:** 0.5.0
* **Gate:** 4
* **Entorno objetivo:** `nidavellir`, Ryzen 3 2200G, Ubuntu Server 26.04 LTS (no enruta). El broker y Prometheus
  están en el appliance de red
* **Estrategia de release:** Despliegue manual deliberado, imagen pineada, rollback por tag

## Vista C4 — Deployment

```mermaid
C4Deployment
    title Despliegue — Fenrir en nidavellir

    Deployment_Node(lan, "LAN domestica", "Trust boundary nftables") {
        Deployment_Node(cams, "Segmento camaras", "Reservas DHCP dnsmasq, egress deny") {
            Container(cam1, "Tapo C310 num 1", "RTSP/ONVIF", "stream1 2304x1296 + stream2 640x360")
            Container(cam2, "Tapo C310 num 2", "RTSP/ONVIF", "stream1 2304x1296 + stream2 640x360")
        }
        Deployment_Node(appliance, "Appliance de red", "Router de la casa, otro proyecto") {
            Container(mosq, "yggdrasil-mosquitto", "eclipse-mosquitto:2", "Broker de la plataforma, 8883 con TLS")
            Container(prom, "yggdrasil-prometheus", "Prometheus", "Metricas y alertas")
        }
        Deployment_Node(nida, "nidavellir, Ryzen 3 2200G", "Ubuntu 26.04, no enruta") {
            Deployment_Node(docker, "Docker Engine", "compose project fenrir") {
                Container(fenrir, "fenrir-frigate", "ghcr 0.18.4, VAAPI radeonsi", "Puertos 8971/8555")
            }
            Container(thor, "Thor", "systemd, 9471 solo al appliance", "Sirve fenrir.prom")
            Deployment_Node(disco, "Disco dedicado de 1 TB", "ext4 en /srv/fenrir") {
                ContainerDb(media, "/srv/fenrir/media", "Segmentos y clips", "Retencion 5/30 dias")
                ContainerDb(cfg, "/srv/fenrir/config", "config.yml + frigate.db", "Backup antes de upgrades")
            }
        }
    }
    Deployment_Node(remoto, "Movil de Jeremi", "Peer WireGuard") {
        Container(cliente, "Navegador / app", "WebRTC", "Vista en vivo y revision")
    }

    Rel(cam1, fenrir, "RTSP a", "554/tcp")
    Rel(cam2, fenrir, "RTSP a", "554/tcp")
    Rel(fenrir, media, "Graba en", "ext4")
    Rel(fenrir, mosq, "Publica eventos", "MQTT sobre TLS, 8883/tcp")
    Rel(prom, thor, "Lee metricas de", "HTTP 9471")
    Rel(cliente, fenrir, "Accede via tunel", "WireGuard UDP")
    UpdateLayoutConfig($c4ShapeInRow="2", $c4BoundaryInRow="1")
```

---

## Paso 0 — Prerrequisitos (HITL antes de ejecutar)
- [ ] Disco dedicado de 1 TB instalado y montado en `/srv/fenrir` (HIG-342). **Mientras llega**, el almacén temporal del
  Paso 3, montado el 2027-01-01.
- [x] Cámaras con IP reservada, cuenta propia y micrófono apagado (Paso 1, HIG-341). Hecho el 2026-12-28.
- [ ] Credenciales de las cámaras rotadas y su salida a internet cortada (HIG-351).
- [ ] Usuario `frigate` en el broker (HIG-344) y puerto 8883 con TLS (HIG-365).
- [ ] IP LAN de `nidavellir` fija: es `FRIGATE_LAN_IP`, el bind de los puertos **y** el candidate de WebRTC.

Las IPs, MACs y contraseñas van al `.env`: **no se escriben en el repo**.

## Paso 1 — Configurar las cámaras Tapo C310 (ONVIF/RTSP local)
1. En la app Tapo, por cada cámara: **Configuración → Avanzado → Cuenta de cámara** →
   crear usuario/contraseña locales (esto habilita RTSP y ONVIF; no usar la cuenta TP-Link).
2. Desactivar el micrófono: **Configuración → Detección y alertas / Cámara → Micrófono → Off**.
3. Firmware al día desde la app (último parche antes de aislarlas de internet).
4. Reserva DHCP para cada cámara en el `dnsmasq` del appliance, y reconectar las cámaras:
   ```
   dhcp-host=<MAC-CAM-1>,<IP-CAM-1>,cam-01
   dhcp-host=<MAC-CAM-2>,<IP-CAM-2>,cam-02
   ```
5. Guardar las cuentas y probar el vídeo desde `nidavellir`, con `deploy/camaras/fenrir-camaras.sh`. Pide cada
   contraseña sin mostrarla, la deja en `/etc/fenrir-camaras.env` (root, 600) y prueba los dos flujos dentro de
   la imagen de Frigate, que trae `ffprobe`:
   ```bash
   sudo install -m 755 fenrir-camaras.sh /usr/local/sbin/fenrir-camaras
   # una sola vez, con las IP reservadas:
   printf 'FRIGATE_CAM1_IP=%s\nFRIGATE_CAM2_IP=%s\n' <IP-CAM-1> <IP-CAM-2> | sudo sh -c 'umask 077; cat > /etc/fenrir-camaras.env'
   sudo fenrir-camaras          # pide las cuentas y prueba; sirve igual para rotarlas
   sudo fenrir-camaras probar   # solo prueba
   ```
   Debe reportar h264, **2304x1296** (stream1) y 640x360 (stream2). El 1920x1080 que
   suponia el diseno no es lo que dan estas C310: medido el 2026-09-09 sobre un
   segmento ya grabado.
   También sale una pista `pcm_alaw`, aunque el micrófono esté apagado: la cámara la anuncia y manda silencio.
   Comprobado el 2026-12-28 con `volumedetect`: −72,2 dB de media y de máximo en las dos. Frigate no la graba (SR06).

## Paso 2 — Comprobar el host
Docker y Compose ya están en `nidavellir`, que los comparte con otros servicios: no se reinstalan ni se
reinicia el demonio.
```bash
docker version --format '{{.Server.Version}}' && docker compose version --short
sudo ss -lntuH | grep -E ':(8971|8555)[[:space:]]' || echo "puertos libres"
```

## Paso 3 — Disco dedicado y decodificación por hardware
**El disco se monta en `/srv/fenrir`, y las carpetas se crean después de montarlo.** Si se crearan antes,
quedarían en la raíz del sistema: con el disco desmontado Docker las encontraría y Fenrir grabaría ahí hasta
llenarla. Marcar el punto de montaje como inmutable, con el disco **sin** montar, impide que alguien las cree.
```bash
sudo mkdir -p /srv/fenrir
mountpoint -q /srv/fenrir && echo "YA MONTADO: no seguir con chattr" || sudo chattr +i /srv/fenrir
# /etc/fstab, con el UUID de `blkid`. nofail: sin el disco, el host arranca igual.
#   UUID=<uuid>  /srv/fenrir  ext4  defaults,noatime,nofail  0  2
sudo systemctl daemon-reload && sudo mount /srv/fenrir
mountpoint /srv/fenrir && sudo mkdir -p /srv/fenrir/config /srv/fenrir/media
getent group render | cut -d: -f3   # -> RENDER_GID en el .env
```
### Mientras llega el disco: almacén temporal (ADR-0009, enmienda 2027-01-01)
En el appliance: un volumen de 500 GB en un fichero del SSD, montado con `X-fstrim.notrim` para no perder la reserva, y
exportado por NFSv4 solo a `nidavellir`. En `nidavellir`:
```bash
sudo mkdir -p /srv/fenrir-red && sudo chattr +i /srv/fenrir-red   # con el NFS SIN montar
# /etc/fstab. softerr: si el appliance cae, Frigate recibe un error en vez de quedarse colgado.
#   <IP-APPLIANCE>:/srv/fenrir-nfs  /srv/fenrir-red  nfs4  rw,vers=4.2,softerr,timeo=100,retrans=3,noatime,nofail,_netdev  0  0
sudo systemctl daemon-reload && sudo mount /srv/fenrir-red
sudo mkdir -p /srv/fenrir/config && sudo ln -s /srv/fenrir-red/media /srv/fenrir/media
```
`media` tiene que ser un **enlace**, no un punto de montaje: sin el NFS queda roto y Docker se niega a arrancar.
Al arrancar el host, Docker debe esperar al montaje. El drop-in apunta al propio montaje y no a `remote-fs.target`, porque
con `nofail` systemd no ordena el uno antes que el otro:
```ini
# /etc/systemd/system/docker.service.d/espera-nfs.conf, y después `systemctl daemon-reload`
[Unit]
Wants=srv-fenrir\x2dred.mount
After=srv-fenrir\x2dred.mount
```

Comprobar que la iGPU decodifica H.264 con el driver que trae la imagen, sin instalar nada en el host:
```bash
docker run --rm --device /dev/dri/renderD128 --group-add "$(getent group render | cut -d: -f3)" \
  -e LIBVA_DRIVER_NAME=radeonsi --entrypoint vainfo \
  ghcr.io/blakeblackshear/frigate:0.18.4@sha256:8fb6d291e58e6ace8bf597a88090b54a4227f01f52573f3c7aec421e3de9821b | grep H264
```
Debe listar perfiles H264 con `VAEntrypointVLD`. Si no lista ninguno, parar: RNF02 no se cumple y la CPU
tendría que decodificar.

## Paso 4 — Desplegar los archivos del proyecto
```bash
sudo install -d -o "$USER" /srv/apps/fenrir && cd /srv/apps/fenrir
# copiar aquí docker-compose.yml, .env.example y frigate/config.yml, de deploy/, y plataforma-ca.crt
cp .env.example .env && chmod 600 .env && nano .env   # rellenar los valores reales
# las seis FRIGATE_CAM* ya están en /etc/fenrir-camaras.env (Paso 1): sustituyen a las del ejemplo
(umask 077; { grep -v '^FRIGATE_CAM' .env; sudo cat /etc/fenrir-camaras.env; } > .env.nuevo) && mv .env.nuevo .env
sudo cp config.yml plataforma-ca.crt /srv/fenrir/config/
```
- `config.yml` es `deploy/frigate/config.yml` y no lleva IPs ni credenciales: entran por variables `FRIGATE_*`.
- `plataforma-ca.crt` es el certificado público de la autoridad de la plataforma (HIG-365). **Tiene que estar
  antes de arrancar**: sin él Frigate falla con `FileNotFoundError`, aunque `docker ps` muestre el contenedor en marcha.
- **Fijar los nombres de cámara antes del primer arranque**: renombrar una después deja huérfano su directorio
  de grabaciones.

Validar antes de arrancar:
```bash
docker compose config -q && echo compose-ok
docker compose run --rm --no-deps --entrypoint "" fenrir python3 -m frigate --validate-config 2>&1 |
  grep "Your config file is valid" || echo "CONFIG NO VALIDA: no arrancar"
```
Hay que leer el texto: `--validate-config` termina con código 0 aunque la configuración sea inválida.

## Paso 5 — Usuario en el broker de la plataforma (ADR-0010)
El NVR no trae broker propio. El usuario `frigate`, su permiso de solo escritura y el puerto 8883 con TLS son
de `higerotech/yggdrasil` y salen con una release suya (HIG-344 y HIG-365): **no se editan a mano en el
contenedor**, porque el broker regenera usuarios y ACL en cada arranque. Aquí solo se pone la contraseña en
`FRIGATE_MQTT_PASSWORD`.

Comprobar desde `nidavellir` que el certificado es válido para esa dirección:
```bash
B=$(sed -n 's/^FRIGATE_MQTT_HOST=//p' .env)
openssl s_client -connect "$B:8883" -CAfile /srv/fenrir/config/plataforma-ca.crt \
  -verify_ip "$B" -verify_return_error </dev/null 2>/dev/null | grep -E '^New, TLSv1|Verify return code'
```
Tienen que salir **las dos** líneas: `New, TLSv1.3` (o 1.2) y `Verify return code: 0 (ok)`. La segunda sola no
prueba nada: `openssl` también la imprime cuando no llegó a haber sesión.

## Paso 6 — Arranque
Antes, comprobar que no ha salido una versión de Frigate con los arreglos que faltan (`config-baseline.md`,
§Cadena de suministro) y que la imagen es la registrada:
```bash
docker compose pull && docker image inspect "$(docker compose config --images)" --format '{{index .RepoDigests 0}}'
```
```bash
cd /srv/apps/fenrir && docker compose up -d
docker compose logs -f fenrir   # buscar la línea con la contraseña admin generada
```
Primer login: `https://IP-LAN:8971` con el usuario `admin` y la contraseña impresa en el
log (certificado autofirmado: aceptar). Cambiar la contraseña desde Settings → Users.

> **Comprobar SAFE MODE antes de dar el arranque por bueno.** Si el config no valida,
> Frigate **no se para**: arranca en modo seguro, graba, detecta y publica en MQTT con
> aspecto de estar sano (`healthy` en `docker ps`), pero **desactiva el mantenimiento de
> almacenamiento y la limpieza de grabaciones y eventos** — es decir, la retención de
> ADR-0004, que es el control de T1, no se aplica y la media crece sin límite.
>
> ```bash
> docker logs fenrir-frigate 2>&1 | grep -iE "safe mode|Config Validation Errors" | head
> ```
> Cualquier salida aquí significa que la configuración **no** está en vigor. El log dice
> línea y clave exactas; corregir y **volver a `docker compose up -d`**.
>
> Y el corolario que costó siete horas el 2026-09-09: **arreglar el fichero no basta**.
> Frigate lee el config al arrancar, así que un contenedor levantado a las 05:29 con un
> config corregido a las 05:34 sigue en modo seguro indefinidamente, con el fichero del
> disco ya correcto y `docker ps` diciendo `healthy`. Editar y reiniciar son un solo paso.

## Paso 7 — Verificación funcional y de carga
- UI: ambas cámaras con imagen en vivo; latencia observada ≤2 s.
- Grabación: aparecen segmentos en `/srv/fenrir/media/recordings/`.
- Detección: caminar frente a una cámara → evento en la pestaña Review.
- MQTT: en el editor de Nornas, un nodo de depuración sobre `frigate/#` recibe `frigate/available` y eventos, y
  ningún tópico `snapshot`.
- Carga (criterio T2, medir 15 min con detección activa):
  ```bash
  docker stats --no-stream fenrir-frigate       # 100 % = 1 núcleo
  cat /sys/class/drm/card1/device/gpu_busy_percent   # uso total de la iGPU
  ```
  El límite es RNF01, en el PRD. Si se excede, las palancas de ADR-0009, en su orden.
- Audio (SR06 / FL §934.03): tomar un segmento recién grabado y comprobar que **no**
  tiene pista de audio. **Dos trampas, las dos comprobadas el 2026-09-09**: `ffprobe` no
  está en el `PATH` del contenedor, y la media del host cuelga de `/srv/fenrir/media/`
  (el `frigate/` interno lo pone el propio montaje). Con la ruta mal o el binario ausente,
  el comando aborta, `grep -c` devuelve `0` y **el test pasa sin haber mirado nada**: por eso
  aquí se comprueba primero que hay segmento.
  ```bash
  FFPROBE=/usr/lib/ffmpeg/8.0/bin/ffprobe   # ojo: no está en el PATH
  seg=$(docker exec fenrir-frigate sh -c 'find /media/frigate/recordings -name "*.mp4" \
        -newermt "-30 minutes" | head -1')
  [ -n "$seg" ] || { echo "SIN SEGMENTOS RECIENTES: el test no prueba nada"; exit 1; }
  docker exec fenrir-frigate $FFPROBE -v error -show_streams -select_streams a "$seg" \
    | grep -c codec_type
  ```
  Debe devolver `0`. (El default de Frigate es `preset-record-generic-audio-aac`; el
  config del proyecto lo fuerza a `preset-record-generic`.) Resultado del 2026-09-09:
  `0` en ambas cámaras, esta vez de verdad.
- Disco: `df -h /srv/fenrir` y anotar crecimiento a las 24 h; alerta si >85 % (T1).
  Medido el 2026-09-09 con las dos cámaras en continuo: **~14 GB/día**
  (4,2 GB en 7 h 09 min). El 2027-01-01, una muestra de 1 min dio ~37 GB/día: falta el dato de 24 h.
- Logs: `docker inspect fenrir-frigate --format '{{.HostConfig.LogConfig}}'` debe mostrar
  `max-size:10m` (T1: json-file sin rotación llena el disco del sistema).

## Paso 8 — Endurecimiento de red (traza T4/T5/T6)
**Por qué el bind importa más que la regla.** Docker publica puertos con DNAT en `PREROUTING`; el paquete
termina en la ruta *forward*, no en `input`. Un `policy drop` en `input` **no** protege un puerto publicado en
`0.0.0.0`. Por eso el compose bindea a `${FRIGATE_LAN_IP}`:
```bash
sudo ss -lntup | grep -E ':(8971|8555|8554|5000)[[:space:]]'
# solo 8971 y 8555, con la IP LAN; ninguna línea con 0.0.0.0 o *, ni con 8554 o 5000
```

1. **Desde la LAN** (S-14), con otro equipo: `nmap -Pn <ip-nidavellir> -p 5000,8554,8971` → solo el 8971 abierto.
   El 5000 y el 8554 no piden contraseña.
2. **Salida de las cámaras** (S-05, HIG-351): en el appliance, las IPs de las cámaras no salen a internet
   (opcional NTP 123/udp).
3. **Desde fuera** (S-04), con datos móviles: `nmap -Pn <IP-WAN> -p 8971,8554,8555,1883,8883` → todo filtrado, por
   cada WAN. `nidavellir` no tiene interfaz WAN y el appliance no le redirige puertos.

## Paso 8bis — Respaldo cifrado al NAS (ADR-0011)

1. **Crear el par de claves fuera de `nidavellir`**, en el equipo de Jeremi: `age-keygen -o fenrir-respaldo.key`. La
   privada se guarda en el gestor de contraseñas, con una segunda copia fuera de línea. No pasa por los hosts, el NAS ni git.
   *Hecho:* se usa la clave común de los respaldos de la plataforma; en `nidavellir`, `/etc/fenrir-respaldo.pub` es un enlace
   a `/etc/respaldos.age.pub`.
2. **Instalar en `nidavellir` solo la clave pública** (la línea `age1…`), el script y el timer. Desde `deploy/backup/`:

   ```bash
   sudo apt-get install -y age sqlite3
   echo 'age1...' | sudo tee /etc/fenrir-respaldo.pub
   sudo install -m 0755 fenrir-respaldar.sh /usr/local/sbin/
   sudo install -m 0644 fenrir-respaldo.service fenrir-respaldo.timer /etc/systemd/system/
   sudo systemctl daemon-reload
   ```

3. **Lanzar el primer respaldo a mano**: `sudo systemctl start fenrir-respaldo.service` y
   `journalctl -u fenrir-respaldo`. Debe acabar en `completo`.
4. **Pasar T-19, T-20 y S-10.** Con T-19 se comprueba también que la clave guardada es la correcta: descubrirlo tras perder
   el disco es tarde. Cómo abrir una copia está en `deploy/backup/README.md`.
5. **Activar el timer y la vigilancia.** Thor ya sabe vigilar respaldos: solo hay que añadir
   `fenrir=/var/lib/fenrir-respaldo/ultimo-exito` a `THOR_RESPALDOS`, y `fenrir-respaldo.timer` a
   `THOR_UNIDADES`, en `/etc/default/yggdrasil-thor`. Va después del primer
   respaldo correcto, porque sin esa marca no hay serie ni alerta.

   ```bash
   sudo systemctl enable --now fenrir-respaldo.timer
   ```

Un respaldo que nunca se ha restaurado no es un respaldo.

## Paso 8ter — Métricas y alertas (ADR-0010)

1. **Instalar el recolector en `nidavellir`.** Desde `deploy/metricas/`; necesita `sqlite3`, del paso anterior:

   ```bash
   sudo install -m 0755 fenrir-recolectar.sh /usr/local/sbin/
   sudo install -m 0644 fenrir-metricas.service fenrir-metricas.timer /etc/systemd/system/
   sudo systemctl daemon-reload && sudo systemctl enable --now fenrir-metricas.timer
   grep -E '^fenrir_' /var/lib/yggdrasil-thor/fenrir.prom    # fenrir_up 1 y una grabación reciente por cámara
   ```

2. **Añadirlo a Thor**, en `/etc/default/yggdrasil-thor`: `fenrir-frigate` a `THOR_CONTENEDORES` y `fenrir-metricas.timer` a
   `THOR_UNIDADES`.
3. **En `higerotech/yggdrasil`**: el job, las reglas y el panel. Llegan al appliance con su release.
4. **Provocar una alerta y comprobar que llega al móvil**, con título y texto.

## Paso 9 — Pipeline de cambio y rollback

```mermaid
flowchart LR
    A[Editar config.yml o compose] --> B[Backup /srv/fenrir/config]
    B --> C[Si cambia el tag: release notes, avisos, escaneo y digest]
    C --> D[docker compose up -d]
    D --> E{UI y camaras OK?}
    E -- si --> F[Verificacion Paso 7]
    E -- no --> R[Rollback: restaurar backup + tag anterior + up -d]
    F --> G{Carga y disco OK 24h}
    G -- no --> R
    G -- si --> H[Registrar en CHANGELOG]
```

## Paso 10 — Orden del despliegue

Las fechas dependen del apagado para instalar el disco (HIG-342); el orden y las dependencias están en el
proyecto FENRIR de Linear.

## Registro
Cada ejecución de este runbook se anota en `CHANGELOG.md` (`[Unreleased]` → versión al
cerrar Gate 4).
