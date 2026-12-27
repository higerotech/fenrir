# Despliegue — NVR Doméstico Frigate (runbook paso a paso)

* **Estado:** ready — Gates 0 y 1 aprobados 2026-08-30; **ejecutable**. Pasa a `approved`
  al cerrar el Gate 4 con las desviaciones reales anotadas.
* **Aviso (2026-09-11):** el despliegue que siguió este runbook se desmontó. No ejecutarlo tal
  cual: describe el appliance anterior y hay que adaptarlo al host nuevo.
* **Fecha:** 2026-08-30
* **Decisores:** Jeremi
* **Fase AI-DLC:** 05-deployment
* **Versión:** 0.1.0
* **Gate:** 4
* **Entorno objetivo:** Appliance i3-3240, Ubuntu Server 24.04 LTS (host router)
* **Estrategia de release:** Despliegue manual deliberado, imagen pineada, rollback por tag

## Vista C4 — Deployment

```mermaid
C4Deployment
    title Despliegue — Fenrir en el appliance compartido

    Deployment_Node(lan, "LAN domestica", "Trust boundary nftables") {
        Deployment_Node(cams, "Segmento camaras", "Reservas DHCP dnsmasq, egress deny") {
            Container(cam1, "Tapo C310 num 1", "RTSP/ONVIF", "stream1 2304x1296 + stream2 640x360")
            Container(cam2, "Tapo C310 num 2", "RTSP/ONVIF", "stream1 2304x1296 + stream2 640x360")
        }
        Deployment_Node(appliance, "Appliance i3-3240", "Ubuntu 24.04, tambien router") {
            Deployment_Node(docker, "Docker Engine", "compose project fenrir") {
                Container(fenrir, "fenrir-frigate", "ghcr 0.17.2, VAAPI i965", "Puertos 8971/8554/8555")
                Container(mosq, "yggdrasil-mosquitto", "eclipse-mosquitto:2", "Broker YA existente, otro proyecto (ADR-0008)")
            }
            Deployment_Node(disco, "HDD SATA", "ext4") {
                ContainerDb(media, "/srv/fenrir/media", "Segmentos y clips", "Retencion 5/14 dias")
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
    Rel(fenrir, mosq, "Publica eventos", "1883/tcp")
    Rel(cliente, fenrir, "Accede via tunel", "WireGuard UDP")
    UpdateLayoutConfig($c4ShapeInRow="2", $c4BoundaryInRow="1")
```

---

## Paso 0 — Prerrequisitos y decisiones (HITL antes de ejecutar)
- [ ] IPs definitivas de las cámaras, fijadas por reserva DHCP. Van al `.env` como
      `FRIGATE_CAM1_IP` / `FRIGATE_CAM2_IP`: **no se escriben en el repo** (§Anonimización).
- [x] Capacidad medida 2026-09-08: **422 GB libres**. Con 5 días de continuo (~70 GB) más
      alertas (~35 GB estimados), la ocupación queda en el 28 % del watermark del 90 %. ADR-0004 v1.2.
- [ ] Contraseñas listas: cuenta de cámara Tapo (una por cámara), usuario MQTT `frigate`.
- [ ] Confirmar que el micrófono de las cámaras quedará deshabilitado (FL §934.03).
- [ ] IP LAN del appliance (`FRIGATE_LAN_IP`): es el bind de los puertos publicados **y**
      el candidate de WebRTC. Debe ser la IP que ven tanto la LAN como los peers WireGuard.

## Paso 1 — Configurar las cámaras Tapo C310 (ONVIF/RTSP local)
1. En la app Tapo, por cada cámara: **Configuración → Avanzado → Cuenta de cámara** →
   crear usuario/contraseña locales (esto habilita RTSP y ONVIF; no usar la cuenta TP-Link).
2. Desactivar el micrófono: **Configuración → Detección y alertas / Cámara → Micrófono → Off**.
3. Firmware al día desde la app (último parche antes de aislarlas de internet).
4. Direccionamiento fijo. **Dos casos según dónde estén las cámaras:**

   *Destino (cámaras en la LAN del appliance)* — reserva DHCP en `dnsmasq`:
   ```
   dhcp-host=<MAC-CAM-1>,<IP-CAM-1>,cam-01
   dhcp-host=<MAC-CAM-2>,<IP-CAM-2>,cam-02
   ```
   Reiniciar dnsmasq y reconectar las cámaras.

   *Estado actual (ADR-0007, cámaras en el Wi-Fi del lado WAN)* — el appliance no las
   direcciona. Poner **IP fija en la propia cámara** desde la app Tapo: no depende de la
   configuración de un router ajeno, que es lo que interesa en un montaje transitorio.

5. *Solo en el estado actual:* **comprobar** —no fijar— la ruta hacia las cámaras.
   ```bash
   ip route get <ip-cam-1>    # debe salir por la interfaz esperada
   ip route show | grep <red-camaras>
   ```
   Si aparece como `proto kernel scope link`, es una **ruta conectada**: la interfaz tiene
   dirección en esa misma red y ninguna regla adicional hace falta, porque una ruta
   conectada siempre gana sobre la ruta por defecto y el balanceo dual-WAN no la toca.
   Solo si la red de las cámaras estuviera a un salto de distancia habría que fijar una
   regla de política.
6. Verificación desde el appliance:
   ```bash
   source .env   # trae FRIGATE_CAM1_IP y las credenciales, sin teclearlas
   ffprobe -rtsp_transport tcp \
     "rtsp://$FRIGATE_RTSP_USER:$FRIGATE_RTSP_PASSWORD@$FRIGATE_CAM1_IP:554/stream1"
   ffprobe -rtsp_transport tcp \
     "rtsp://$FRIGATE_RTSP_USER:$FRIGATE_RTSP_PASSWORD@$FRIGATE_CAM1_IP:554/stream2"
   ```
   Debe reportar h264, **2304x1296** (stream1) y 640x360 (stream2). El 1920x1080 que
   suponia el diseno no es lo que dan estas C310: medido el 2026-09-09 sobre un
   segmento ya grabado.

## Paso 2 — Instalar Docker Engine + Compose
```bash
sudo apt-get update && sudo apt-get install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] \
  https://download.docker.com/linux/ubuntu noble stable" | \
  sudo tee /etc/apt/sources.list.d/docker.list
sudo apt-get update && sudo apt-get install -y docker-ce docker-ce-cli containerd.io \
  docker-buildx-plugin docker-compose-plugin
sudo usermod -aG docker jeremi   # re-login para aplicar
```
Nota router: Docker crea sus propias cadenas de iptables/nftables (`DOCKER-USER`). Tras
instalar, verificar que las reglas WAN del router siguen activas (`sudo nft list ruleset`)
antes de continuar. Los puertos publicados por Docker se controlan además desde la cadena
`DOCKER-USER` — la regla de cierre WAN va en el Paso 8.

## Paso 3 — Preparar almacenamiento y verificación VAAPI

> **No hay volumen dedicado y no se puede tallar uno** (verificado 2026-09-09: el grupo de
> volúmenes no tiene espacio sin asignar). `/srv/fenrir` vive en la raíz, compartida con el
> resto de servicios del host. Consecuencia práctica: la alerta de disco baja al 85 % y pasa
> a ser el control principal de T1, no el secundario.
```bash
sudo mkdir -p /srv/fenrir/{config,media}
sudo apt-get install -y vainfo intel-gpu-tools
LIBVA_DRIVER_NAME=i965 vainfo   # debe listar perfiles H264 (VAEntrypointVLD)
getent group render | cut -d: -f3   # -> este GID va a RENDER_GID en el .env
```
Si `vainfo` no lista H264, instalar `i965-va-driver` en el host es irrelevante para el
contenedor (Frigate trae sus drivers), pero confirma que `/dev/dri/renderD128` existe.

## Paso 4 — Desplegar los archivos del proyecto
```bash
sudo mkdir -p /opt/fenrir && cd /opt/fenrir
# copiar deploy/docker-compose.yml, deploy/.env.example → .env, deploy/frigate/
cp deploy/.env.example .env && chmod 600 .env && nano .env   # rellenar credenciales reales
cp deploy/frigate/config.yml /srv/fenrir/config/config.yml
```
`config.yml` no lleva ninguna IP ni credencial: todo entra por variables `FRIGATE_*` desde
el `.env`. Lo único editable en el YAML son los nombres de cámara (`cam_01`, `cam_02`) y las
zonas. **Fijar los nombres antes del primer arranque**: renombrar una cámara después deja
huérfano su directorio de grabaciones, porque Frigate almacena la media por nombre.
`FRIGATE_LAN_IP` del `.env` alimenta dos cosas a la vez: el bind de los puertos en el
compose (T5) y `go2rtc.webrtc.candidates` en el config (RF04). Validar antes de arrancar:
```bash
docker compose config >/dev/null && echo compose-ok
```

## Paso 5 — Usuario en el broker existente (ADR-0008)

El NVR **no despliega broker propio**: usa el que ya corre en el host, que tiene
`allow_anonymous false`, `password_file` y `acl_file`. Hay que darle de alta un usuario y
sus ACLs, sin tocar los que ya existen.

```bash
# Crear el usuario. OJO: -c BORRA el fichero y con el todos los usuarios actuales.
docker exec -it <contenedor-mosquitto>   mosquitto_passwd -b /mosquitto/data/passwd frigate 'CLAVE_FRIGATE'

# ACL: anadir al final del acl_file, sin borrar lo anterior
#   user frigate
#   topic write frigate/#
#   topic read  frigate/#
docker exec -it <contenedor-mosquitto> sh -c 'cat >> /mosquitto/data/acl'

docker restart <contenedor-mosquitto>   # recarga passwd y acl
```

> **`mosquitto_passwd -c` borra el fichero entero.** En un broker compartido con otros
> clientes ya dados de alta, usarlo por inercia deja sin acceso a todo lo demas.

## Paso 6 — Arranque
```bash
cd /opt/fenrir && docker compose up -d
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
- MQTT: `docker exec -it <contenedor-mosquitto> mosquitto_sub -u <usuario-lector> -P 'CLAVE' -t 'frigate/#' -v`
  → debe fluir `frigate/available` y eventos.
- Carga (criterio T2, medir 15 min con detección activa):
  ```bash
  htop                       # frigate.detector + ffmpeg
  sudo intel_gpu_top         # confirma decodificación en la iGPU (Video engine > 0%)
  ```
  Presupuesto: <50 % CPU sostenida. Si se excede: bajar `detect.fps` a 4, o limitar el
  contenedor (`cpuset: "0,1"`) — decisión HITL de Gate 1.
- Audio (SR06 / FL §934.03): tomar un segmento recién grabado y comprobar que **no**
  tiene pista de audio. **Dos trampas, las dos comprobadas el 2026-09-09**: `ffprobe` no
  está en el `PATH` del contenedor, y la media del host cuelga de `/srv/fenrir/media/`
  (el `frigate/` interno lo pone el propio montaje). Con la ruta mal o el binario ausente,
  el comando aborta, `grep -c` devuelve `0` y **el test pasa sin haber mirado nada**: por eso
  aquí se comprueba primero que hay segmento.
  ```bash
  FFPROBE=/usr/lib/ffmpeg/7.0/bin/ffprobe   # ojo: no está en el PATH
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
  (4,2 GB en 7 h 09 min), un tercio de lo que estimaba ADR-0004.
- Logs: `docker inspect fenrir-frigate --format '{{.HostConfig.LogConfig}}'` debe mostrar
  `max-size:10m` (T1: json-file sin rotación llena el disco del router).

## Paso 8 — Endurecimiento de red (traza T4/T5)
**Por qué el bind importa más que la regla.** Docker publica puertos con DNAT en
`PREROUTING`; el paquete termina en la ruta *forward*, no en `input`. Un `policy drop`
en la cadena `input` del router **no** protege un puerto publicado en `0.0.0.0`. Por eso
el compose bindea a `${FRIGATE_LAN_IP}` (control primario) y las reglas de abajo son la
segunda barrera. Verificar el bind real antes de nada:
```bash
sudo ss -lntup | grep -E '8971|8554|8555|1883'   # ninguna línea debe decir 0.0.0.0 o *
```

Pendiente de las MACs/IPs definitivas (mismo insumo que espera la config nftables del
router). Intención de reglas, a integrar en el ruleset del proyecto de red:
1. `DOCKER-USER` / input WAN: drop de 8971, 8554, 8555 y 1883 desde interfaces WAN.
2. Egress cámaras: drop de las IPs de ambas cámaras → WAN (opcional permitir NTP 123/udp);
   permitir solo cámara ↔ appliance en 554/2020.
3. Verificación externa: desde fuera (datos móviles), `nmap -Pn IP-WAN -p 8971,8554,8555,1883`
   → todo filtrado.

## Paso 8bis — Respaldo al NAS (ADR-0006)

El appliance **no monta nada**: la tarea la inicia el NAS. Los dos scripts y sus dos crons
están en `deploy/backup/` con su propio README; aquí solo el acceso desde el appliance.

**La base de datos se respalda aparte y por una razón**: `rsync` sobre una SQLite viva puede
dar un fichero roto, y una copia rota parece un respaldo hasta el día que la necesitas. Un
cron en el appliance ejecuta `snapshot-db.sh` (usa `sqlite3 .backup`, valida con
`integrity_check` y publica con un `mv` atómico) poco antes de que el NAS tire.

```bash
sudo useradd -r -m -s /bin/bash nvrbackup
sudo install -d -m 700 -o nvrbackup -g nvrbackup /home/nvrbackup/.ssh
# Pegar la clave publica del NAS restringida a rsync de solo lectura.
# En authorized_keys va TODO EN UNA SOLA LINEA; aqui se parte solo para leerla:
#   command="rrsync -ro /srv/fenrir",no-agent-forwarding,no-port-forwarding,
#   no-pty,no-X11-forwarding ssh-ed25519 AAAA...
sudo -u nvrbackup nano /home/nvrbackup/.ssh/authorized_keys
sudo chmod 600 /home/nvrbackup/.ssh/authorized_keys
# Lectura de la media sin poder escribir ni borrar:
sudo setfacl -R -m u:nvrbackup:rX /srv/fenrir/config /srv/fenrir/media/clips
```

En el NAS, tarea programada diaria que tire de `config/`, `clips/` y los exportados. **No
del continuo**: son ~14 GB/día y replicarlo reintroduce el I/O de red que ADR-0006 descarta.

Verificar de verdad, no suponer (T-19): restaurar un archivo cualquiera desde el NAS y
reproducirlo. Un respaldo que nunca se ha restaurado no es un respaldo.

## Paso 9 — Pipeline de cambio y rollback

```mermaid
flowchart LR
    A[Editar config.yml o compose] --> B[Backup /srv/fenrir/config]
    B --> C[Revisar release notes si cambia el tag]
    C --> D[docker compose up -d]
    D --> E{UI y camaras OK?}
    E -- si --> F[Verificacion Paso 7]
    E -- no --> R[Rollback: restaurar backup + tag anterior + up -d]
    F --> G{Carga y disco OK 24h}
    G -- no --> R
    G -- si --> H[Registrar en CHANGELOG]
```

## Paso 10 — Plan de corte (gantt)

```mermaid
gantt
    title Cutover MVP NVR
    dateFormat YYYY-MM-DD
    section Preparacion
    Camaras y reservas DHCP     :a1, 2026-08-31, 1d
    Docker y almacenamiento     :a2, after a1, 1d
    section Despliegue
    Compose y primer arranque   :crit, a3, after a2, 1d
    Verificacion funcional      :a4, after a3, 1d
    section Cierre
    Endurecimiento nftables     :crit, a5, after a4, 1d
    Observacion 72h carga/disco :a6, after a5, 3d
```

## Anexo — Migración de nombres a Fenrir (una sola vez)

El despliegue que ya estaba corriendo se llamaba `nvr`/`frigate` y vivía en `/opt/nvr` y
`/srv/frigate`. Este anexo lo lleva a los nombres nuevos. **No forma parte del runbook**:
una instalación desde cero ya nace con ellos.

**Lo primero, porque decide el orden de todo lo demás:** el nombre del proyecto compose
cambia. Un `docker compose down` con el compose *nuevo* no encuentra el stack viejo y lo
deja huérfano, con el contenedor `frigate` retenido y el puerto 8971 ocupado. Hay que
pararlo **con el compose viejo, antes de mover nada**.

```bash
# 1. Parar el stack viejo, desde su propio directorio y su propio compose
cd /opt/nvr && docker compose down

# 2. Mover datos y raiz de despliegue
sudo mv /srv/frigate /srv/fenrir
sudo mv /opt/nvr     /opt/fenrir

# 3. Traer los artefactos renombrados
cd /opt/fenrir/repo && git pull
cp deploy/docker-compose.yml /opt/fenrir/
cp deploy/frigate/config.yml /srv/fenrir/config/

# 4. Levantar con los nombres nuevos
cd /opt/fenrir && docker compose up -d
docker ps --filter name=fenrir-frigate
```

**Por qué mover la media no rompe la base.** `recordings.path` guarda la ruta *interna del
contenedor* — `/media/frigate/recordings/...` en las 5.298 filas del 2026-09-09, sin una
sola excepción — y el destino del montaje no cambia: sigue siendo `/media/frigate`. Lo que
se mueve es el origen en el host. Comprobarlo antes de mover, no después:

```bash
docker exec fenrir-frigate python3 -c "import sqlite3;   print(sqlite3.connect('/config/frigate.db').execute(   'select distinct substr(path,1,25), count(*) from recordings group by 1').fetchall())"
```

Si aparece algún prefijo que empiece por `/srv/`, **parar**: esa fila sí guarda ruta de
host y habría que reescribirla antes de mover nada.

**Verificación del salto** (todo esto debería seguir igual que antes):

```bash
docker logs fenrir-frigate 2>&1 | grep -iE "safe mode|Config Validation Errors" | head  # vacio
docker exec fenrir-frigate du -sh /media/frigate/recordings   # el mismo tamano de antes
```

**Costura que queda con el nombre viejo, a propósito**: el usuario y los tópicos MQTT
siguen siendo `frigate` y `frigate/#`. Viven en el broker de `yggdrasil`, con su ACL, y los
consume Node-RED: renombrarlos es un cambio de la plataforma con clientes que romper, no
parte de esta migración.

## Registro
Cada ejecución de este runbook se anota en `CHANGELOG.md` (`[Unreleased]` → versión al
cerrar Gate 4).
