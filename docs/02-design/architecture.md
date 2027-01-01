# Diseño del Sistema — NVR Doméstico Frigate

* **Estado:** approved (Gate 1, 2026-08-30; enmendado 2026-12-27)
* **Fecha:** 2026-08-30
* **Decisores:** Jeremi
* **Fase AI-DLC:** 02-design
* **Versión:** 0.2.1
* **Gate:** 1
* **Estilo arquitectónico:** Servicios COTS contenedorizados sobre host compartido (sin código propio)
* **ADRs relacionadas:** ADR-0001, ADR-0003, ADR-0004, ADR-0008, ADR-0009, ADR-0010

## Contextos acotados (DDD)
| Bounded Context | Responsabilidad | Entidades núcleo |
|---|---|---|
| Vigilancia | Ingesta, grabación, detección, eventos | Cámara, Segmento, Evento |
| Red doméstica | Transporte, aislamiento, acceso remoto | Reserva DHCP, reglas nftables, peer WireGuard |

## Vista C4 — Container

```mermaid
C4Container
    title Contenedores — NVR en el segundo host de la plataforma

    Person(jeremi, "Jeremi", "Admin y usuario")
    System_Ext(cam1, "Tapo C310 num 1", "RTSP 554 / ONVIF 2020")
    System_Ext(cam2, "Tapo C310 num 2", "RTSP 554 / ONVIF 2020")
    System_Ext(nodered, "Node-RED", "Automatizaciones IoT")
    System_Ext(mosquitto, "Broker MQTT de la plataforma", "Mosquitto ya existente en el appliance de red (ADR-0008)")
    System_Ext(prom, "Prometheus de la plataforma", "En el appliance de red; recoge metricas y evalua alertas")

    System_Boundary(host, "Nidavellir, Ryzen 3 2200G (Ubuntu 26.04, no enruta)") {
        Container(frigate, "Frigate 0.18.4", "Docker, Python/ffmpeg, VAAPI radeonsi", "NVR: go2rtc + detector CPU + grabador", $tags="owasp-a01")
        ContainerDb(media, "Media store", "Disco dedicado de 1 TB, /srv/fenrir/media", "Segmentos, clips y snapshots (Confidencial)")
        ContainerDb(cfgdb, "Config + SQLite", "/srv/fenrir/config", "config.yml, frigate.db, credenciales UI")
    }

    Rel(cam1, frigate, "Envia stream1 y stream2 a", "RTSP en claro")
    Rel(cam2, frigate, "Envia stream1 y stream2 a", "RTSP en claro")
    Rel(frigate, media, "Escribe segmentos en", "ext4 local")
    Rel(frigate, cfgdb, "Lee config y persiste metadatos en", "ext4 local")
    Rel(frigate, mosquitto, "Publica eventos en", "MQTT sobre TLS 8883, auth")
    Rel(nodered, mosquitto, "Se suscribe a frigate/# en", "MQTT 1883 auth")
    Rel(prom, frigate, "Recoge metricas de", "fichero servido por Thor, solo al appliance")
    Rel(jeremi, frigate, "Usa UI autenticada de", "HTTPS 8971 / WebRTC 8555")

    UpdateElementStyle(frigate, $bgColor="#1168bd", $fontColor="#ffffff")
    UpdateLayoutConfig($c4ShapeInRow="2", $c4BoundaryInRow="1")
```

**Frontera entre hosts.** El broker y Prometheus están en el appliance de red y Fenrir en
`nidavellir`, así que ya no comparten red Docker como preveía ADR-0008. Los eventos MQTT y las
métricas cruzan la LAN como fija ADR-0010: una cuenta MQTT de solo escritura sobre TLS y un fichero de métricas
que solo puede leer el appliance.

Nota C4 Component: los internos de Frigate (go2rtc, detector, recorder) son COTS y su
descomposición no aporta decisiones propias; se omite por la regla anti-ruido. El
`classDiagram` (Code) no aplica: el MVP es configuración, no desarrollo.

## Flujos críticos (comportamiento)

```mermaid
sequenceDiagram
    autonumber
    participant C as C310 (stream2 640x360)
    participant G as go2rtc/ffmpeg (VAAPI)
    participant D as Detector CPU
    participant R as Grabador
    participant M as Broker MQTT
    participant N as Node-RED
    C->>G: RTSP sub-stream 4 fps
    G->>D: frames con movimiento
    D->>D: inferencia persona/vehiculo
    alt objeto confirmado
        D->>R: marca evento (clip + snapshot)
        D->>M: publish frigate/events (JSON)
        M->>N: notifica suscriptores
    else sin objeto
        D-->>G: descarta frames
    end
    Note over R: stream1 2304x1296 se graba 24/7 en paralelo
```

## Ciclo de vida de la entidad núcleo (Segmento de grabación)

```mermaid
stateDiagram-v2
    [*] --> Grabando
    Grabando --> Continuo: cierre de segmento sin evento
    Grabando --> Evento: solapa una deteccion
    Continuo --> Purgado: retencion 5 dias
    Evento --> Purgado: retencion 14 dias (alertas)
    Evento --> Exportado: Jeremi exporta clip
    Exportado --> [*]
    Purgado --> [*]
```

## Modelo de datos y dominio

```mermaid
erDiagram
    CAMARA ||--o{ SEGMENTO : produce
    CAMARA ||--o{ EVENTO : origina
    EVENTO ||--o{ SEGMENTO : "se solapa con"
    CAMARA { string nombre  string ip  string rol_streams }
    SEGMENTO { datetime inicio  int duracion_s  string ruta  string modo_retencion }
    EVENTO { string id  string etiqueta  float score  datetime inicio  datetime fin }
```

## Contratos de API (interfaces del sistema)
| Interfaz | Endpoint | Protocolo | AuthN/Z | Consumidor |
|---|---|---|---|---|
| Ingesta principal | `rtsp://<user>:<pass>@<ip-cam>:554/stream1` | RTSP | Cuenta local de cámara | Frigate (rol record vía go2rtc) |
| Ingesta detección | `rtsp://<user>:<pass>@<ip-cam>:554/stream2` | RTSP | Cuenta local de cámara | Frigate (rol detect) |
| UI + API | `https://<ip-lan>:8971/` | HTTPS | Login Frigate (admin generado al primer arranque) | Jeremi / hogar |
| Vivo baja latencia | `:8555` TCP/UDP | WebRTC | Sesión UI | Navegador/móvil (requiere `go2rtc.webrtc.candidates`; sin ellos degrada a MSE y RF04 no se cumple) |
| Eventos | topic `frigate/events` | MQTT sobre TLS (8883) | Usuario `frigate` del broker, solo escritura (ADR-0010) | Node-RED |
| Disponibilidad | topic `frigate/available` | MQTT | ídem | Node-RED (watchdog) |
| Métricas | `fenrir.prom`, servido por Thor | HTTP | Solo admite la IP del appliance | Prometheus |

Puerto 8554 (restream RTSP sin contraseña): **no publicado**; Frigate lo usa en `127.0.0.1`, dentro del
contenedor. Puerto 5000 (API interna sin auth): **no publicado** fuera del contenedor. Lo lee
un recolector desde dentro del contenedor, que escribe `fenrir.prom` (ADR-0010).

## Patrones de seguridad seleccionados (por amenaza DREAD priorizada)
| Amenaza | Patrón / Control | OWASP |
|---|---|---|
| Exposición WAN accidental | Defensa en profundidad: bind de los puertos publicados a la IP LAN (primario) + `DOCKER-USER`/default-drop nftables (secundario) | A05 |
| Disco lleno (DoS) | Cuota implícita por retención + purga automática + watermark monitorizado | A05 |
| Cámara comprometida | Segmentación: egress deny de cámaras a internet y a la LAN salvo NVR | A05 |
| Acceso UI no autorizado | AuthN nativa Frigate en 8971; 5000 solo loopback del contenedor | A01/A07 |
| Secretos en repo | `.env` fuera de git + sustitución `FRIGATE_*` en config | A02 |
| Captura de audio ilegal (SR06) | Doble control: micrófono off en cámara + `preset-record-generic` (graba sin pista de audio) | — legal |
| Supply chain imagen | Tag y digest fijados (`0.18.4`) + release notes y escaneo antes de subir (ADR-0003) | A08 |
