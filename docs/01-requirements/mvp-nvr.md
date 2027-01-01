# PRD — MVP NVR: despliegue Frigate + cámaras ONVIF

* **Estado:** approved (Gate 0, 2026-08-30)
* **Fecha:** 2026-08-30
* **Decisores:** Jeremi
* **Fase AI-DLC:** 01-requirements
* **Versión:** 0.3.0 (enmiendas: 2026-09-05, RNF03; 2026-12-27, host nuevo, RNF01 y criterios; 2027-01-01, RF02 y RF03)
* **Gate:** 0
* **Feature/Épica ID:** NVR-MVP-001
* **Nivel ASVS objetivo:** L1

## Problema y contexto
Las cámaras del hogar están fragmentadas: 2× Tapo C310 (RTSP/ONVIF, visibles solo en la
app Tapo) y 2× Blink Mini (cloud Amazon, sin acceso local). No hay grabación continua
propia, ni retención controlada, ni eventos integrables con el stack IoT (MQTT/Node-RED)
de la plataforma doméstica. Se necesita un concentrador local tipo DVR con
monitoreo casi en tiempo real y capacidad de ampliar cámaras.

## Objetivos / No-objetivos
- **Objetivos:** NVR local con Frigate; ingesta de las 2 C310; DVR continuo con retención;
  vista en vivo ≤2 s; detección de persona/vehículo; eventos por MQTT; cero exposición WAN.
- **No-objetivos:** integrar Blink Mini (técnicamente inviable: sin RTSP ni workaround
  mantenido); Coral/GPU; búsqueda semántica; Home Assistant; audio (legal FL).

## Contexto del sistema (C4 Context)

```mermaid
C4Context
    title Contexto — NVR Doméstico Frigate

    Person(jeremi, "Jeremi", "Administra el NVR y revisa grabaciones")
    Person(hogar, "Miembro del hogar", "Consulta vista en vivo y clips")

    Enterprise_Boundary(lan, "LAN doméstica (trust boundary nftables)") {
        System(nvr, "Fenrir — NVR doméstico", "Ingiere RTSP, graba, detecta objetos y publica eventos")
        System_Ext(camaras, "2x Tapo C310", "Cámaras IP RTSP/ONVIF con cuenta local")
        System_Ext(nodered, "Node-RED + stack IoT", "Consume eventos MQTT para automatizaciones")
    }

    System_Ext(wg, "Cliente WireGuard remoto", "Acceso remoto cifrado del propio Jeremi")
    System_Ext(tapocloud, "Nube TP-Link Tapo", "Solo gestión por app; bloqueable por egress", $tags="external")

    Rel(jeremi, nvr, "Administra y revisa", "HTTPS 8971 LAN")
    Rel(hogar, nvr, "Ve en vivo", "WebRTC 8555 LAN")
    Rel(nvr, camaras, "Ingiere video de", "RTSP 554 en claro")
    Rel(nvr, nodered, "Publica eventos a", "MQTT sobre TLS, 8883")
    Rel(wg, nvr, "Accede vía túnel a", "WireGuard UDP")
    Rel(camaras, tapocloud, "Telemetría opcional a", "TLS saliente")

    UpdateElementStyle(nvr, $bgColor="#1168bd", $fontColor="#ffffff")
    UpdateLayoutConfig($c4ShapeInRow="3", $c4BoundaryInRow="1")
```

## Usuarios y escenarios

### Journey del usuario

```mermaid
journey
    title Revisar un evento de movimiento en una camara
    section Notificación
      Frigate detecta persona: 4: Sistema
      Node-RED notifica por MQTT: 4: Sistema
    section Revisión
      Abre UI Frigate (LAN o WireGuard): 5: Jeremi
      Ve clip y snapshot del evento: 5: Jeremi
    section Seguimiento
      Exporta clip si es relevante: 4: Jeremi
      Segmento expira según retención: 5: Sistema
```

### Escenarios positivos
1. Grabación 24/7 de ambas C310 con purga automática por retención.
2. Persona entra al encuadre → evento con clip/snapshot → mensaje en `frigate/events`.
3. Vista en vivo desde el móvil por WireGuard con latencia ≤2 s.
4. Alta de una tercera cámara ONVIF editando solo `config.yml` (ampliable).

### Escenarios negativos / abuso (requerido por Gate 0)
- **A1 — Acceso no autorizado a la UI:** un invitado de la LAN intenta abrir la UI del
  NVR → la autenticación de Frigate (puerto 8971) lo bloquea; el puerto 5000 interno no
  se publica.
- **A2 — Exposición WAN accidental:** un error de compose publica puertos en las
  interfaces WAN → nftables (default drop en WAN input) actúa como segunda barrera.
- **A3 — Cámara comprometida como pivote:** una C310 vulnerada intenta escanear la LAN o
  exfiltrar a internet → regla de egress que aísla a las cámaras (solo puede hablarle el
  NVR; salida a internet bloqueada).
- **A4 — DoS por disco lleno:** la grabación llena el disco y tumba servicios del host →
  media en disco dedicado + retención con purga + alerta de watermark.
- **A5 — Robo de credenciales RTSP:** las credenciales viajan en claro por RTSP → cuentas
  de cámara dedicadas (no la cuenta TP-Link), alcance limitado a la LAN, rotación.
- **A6 — Captura de audio ilegal:** grabar audio sin consentimiento infringe FL §934.03 →
  audio deshabilitado en cámara y en Frigate.

## Requisitos funcionales
| ID | Requisito |
|---|---|
| RF01 | Ingerir RTSP de las 2 C310 (stream1 grabación, stream2 detección) |
| RF02 | Grabación continua con retención de 5 días y 30 días para eventos |
| RF03 | Detectar persona y vehículo con CPU sobre el sub-stream a 4 fps |
| RF04 | Vista en vivo ≤2 s vía go2rtc (WebRTC) |
| RF05 | Publicar eventos en MQTT (`frigate/events`) consumibles por Node-RED |
| RNF01 | CPU acotada para no degradar los demás servicios del host y analizar todos los frames |
| RNF02 | Decodificación por hardware VAAPI |
| RNF03 | Memoria del proyecto NVR acotada: el host debe conservar ≥4 GB disponibles |

### Definición única de RNF01 y RNF03

Es la única definición: los demás documentos la citan y no la repiten. Los límites vienen de
ADR-0009.

| Requisito | Medida | Límite | Ventana | Fuente |
|---|---|---|---|---|
| RNF01 | CPU del contenedor de Fenrir | ≤1,4 núcleos (35 % de la máquina) | Media de 15 min | Contador de CPU del contenedor, en Prometheus |
| RNF01 | CPU del host | ≤50 % | Media de 24 h | Métricas de host, en Prometheus |
| RNF01 | Frames sin analizar, por cámara | ≤1 % | Media de 15 min | `frigate_skipped_fps` / `frigate_camera_fps` |
| RNF03 | Memoria disponible del host | ≥4 GB | Mínimo en 24 h | Métricas de host, en Prometheus |
| RNF03 | Memoria del contenedor de Fenrir | ≤80 % de sus 3 GB | Media de 15 min | `fenrir_memory_bytes`, sin la caché de ficheros |

Las de host las publica Thor (HIG-345) y las del contenedor, el recolector de Fenrir (HIG-355): las series
están en ADR-0010. Sin las dos, la prueba de carga no puede cerrar estos requisitos.

### Criterios de aceptación

| Requisito | Se cumple cuando | Prueba |
|---|---|---|
| RF01 | Las dos cámaras se ven en vivo y entregan stream1 a 2304×1296 y stream2 a 640×360 | T-01, T-02 |
| RF02 | Aparecen segmentos continuos de ambas cámaras; al día 6 no queda continuo de más de 5 días, y al día 31 no quedan eventos de más de 30 | T-03, T-14, T-15 |
| RF03 | Una persona frente a cada cámara, y un coche en la que lo permita, generan su alerta | T-04, T-05 |
| RF04 | La imagen en vivo llega con ≤2 s de retraso en la LAN y por WireGuard | T-06, T-07 |
| RF05 | El evento llega a `frigate/events` en <3 s y `frigate/available` deja de ser `online` al parar Fenrir | T-08, T-09 |
| RNF01 | Se cumplen a la vez los tres límites de la tabla anterior | T-11, T-12 |
| RNF02 | La iGPU decodifica el vídeo durante la grabación | T-10, T-24 |
| RNF03 | Se cumplen los dos límites de la tabla anterior y el `tmpfs` se vacía tras exportar | T-17, T-18 |
| SR01, SR02 | La UI exige login, el 5000 no responde y nada del NVR se alcanza desde las WAN | S-01 a S-04 |
| SR03 | El escaneo de secretos del repo sale limpio | Gate 2 |
| SR04 | Las cámaras no pueden salir a internet | S-05 |
| SR05 | El digest desplegado es el registrado | S-08 |
| SR06 | Los segmentos no tienen pista de audio | T-13 |

**Enmienda 2026-09-05 (posterior al Gate 0).** RNF03 se añade tras detectar que el
presupuesto de recursos solo cubría CPU. En un host compartido, agotar la
memoria hace tanto daño como agotar la CPU, y no había requisito, ni SLO, ni prueba.
No reabre el Gate 0: sus criterios (abuso, ASVS, threat assessment, clasificación) siguen
satisfechos; esto los refuerza. El presupuesto concreto:

| Componente | Techo | Cómo se impone |
|---|---|---|
| Contenedor `fenrir-frigate` (incluye tmpfs y shm) | 3 GB | `mem_limit` en el compose |
| **Total del proyecto** | **≤3 GB de los 13,4 GB** | Es su único contenedor: el broker es de la plataforma (ADR-0008) |
| `MemAvailable` del host en régimen normal | ≥4 GB | Alerta (fase 06) |
| Swap atribuible al NVR | 0 en régimen normal | Alerta: swapear degrada a todos los servicios del host |

El límite del contenedor tiene que cubrir el `tmpfs` (techo 954 MiB) y el `shm` (160 MiB)
además del RSS: en cgroup v2 esas páginas se cargan al cgroup del contenedor, no al host.
Por eso 3 GB y no 2 — con 2 GB quedarían 966 MiB para procesos, sin margen.

## Trazabilidad de requisitos

```mermaid
requirementDiagram
    requirement RF01 {
      id: RF01
      text: Ingesta RTSP de ambas C310
      risk: medium
      verifymethod: test
    }
    requirement RF02 {
      id: RF02
      text: DVR continuo con retencion y purga
      risk: high
      verifymethod: test
    }
    requirement RF05 {
      id: RF05
      text: Eventos publicados en MQTT
      risk: medium
      verifymethod: test
    }
    requirement SR01 {
      id: SR01
      text: UI solo autenticada y sin exposicion WAN
      risk: high
      verifymethod: inspection
    }
    element Frigate {
      type: "servicio"
    }
    element Nftables {
      type: "control de red"
    }
    element VerifDespliegue {
      type: "prueba"
    }
    Frigate - satisfies -> RF01
    Frigate - satisfies -> RF02
    Frigate - satisfies -> RF05
    Nftables - satisfies -> SR01
    VerifDespliegue - verifies -> RF01
    VerifDespliegue - verifies -> RF02
    VerifDespliegue - verifies -> SR01
```

## Requisitos de seguridad (mapeados a OWASP ASVS)
| Req | ASVS | Nivel | OWASP Top 10 |
|---|---|---|---|
| SR01: UI autenticada (8971), puerto 5000 no publicado | V2.1 Autenticación | L1 | A01, A07 |
| SR02: cero puertos NVR alcanzables desde WAN (nftables) | V13 Config de red | L1 | A05 |
| SR03: credenciales en `.env` (600), nunca en git | V6 Secretos | L1 | A02 |
| SR04: cámaras aisladas (egress deny a internet) | V13 | L1 | A05 |
| SR05: imagen fijada por digest, `0.18.4` (sin `latest`/`stable`) | V14 Integridad | L1 | A08 |
| SR06: audio deshabilitado (FL §934.03) | — legal | — | — |

## Threat assessment inicial

```mermaid
flowchart LR
    WG([Cliente WireGuard]) -->|"UDP cifrado"| FW
    subgraph LAN [Trust boundary: LAN nftables]
      FW[Appliance router] --> NVR[Frigate NVR en nidavellir]
      CAM1[C310 num 1] -->|"RTSP en claro"| NVR
      CAM2[C310 num 2] -->|"RTSP en claro"| NVR
      NVR -->|"eventos"| MQTT[(Broker de la plataforma)]
      MQTT --> NR[Node-RED]
      NVR --> HDD[(Disco dedicado)]
    end
    CAM1 -.->|"TLS saliente, bloqueable"| CLOUD([Nube Tapo])
```

```mermaid
quadrantChart
    title DREAD inicial — MVP NVR
    x-axis Baja probabilidad --> Alta probabilidad
    y-axis Bajo impacto --> Alto impacto
    quadrant-1 Atender ya
    quadrant-2 Monitorear
    quadrant-3 Aceptar
    quadrant-4 Planear
    Exposicion WAN accidental: [0.3, 0.9]
    Disco lleno DoS: [0.7, 0.7]
    Camara comprometida pivote: [0.4, 0.7]
    Acceso UI no autorizado LAN: [0.35, 0.6]
    RTSP en claro sniffing LAN: [0.25, 0.45]
    Saturacion CPU del host: [0.6, 0.55]
```

## Métricas de éxito
Las del charter, más: evento visible en `frigate/events` <3 s tras la detección;
purga verificada al alcanzar la retención.

## Dependencias y riesgos
- Depende de: reservas DHCP en dnsmasq para las cámaras; un disco de 1 TB
  dedicado en `nidavellir` (HIG-342); el túnel WireGuard de entrada para RF04 (HIG-362).
- Riesgo abierto: rendimiento real del detector CPU en `nidavellir`. Se mide en la prueba de
  carga (HIG-353); si excede RNF01 se aplican las palancas de ADR-0009.
