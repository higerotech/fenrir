# Threat Model — NVR Doméstico Frigate

* **Estado:** approved (Gate 1, 2026-08-30; enmendado 2026-12-28)
* **Fecha:** 2026-08-30
* **Decisores:** Jeremi
* **Fase AI-DLC:** 02-design
* **Versión:** 0.3.1
* **Gate:** 1
* **Alcance:** NVR (Frigate + media) sobre `nidavellir`, host compartido con otros servicios, y su usuario en el broker
  MQTT de la plataforma (ADR-0008)
* **Metodología:** STRIDE + DREAD
* **Clasificación de datos (ref):** `docs/00-project/data-classification.md`

## Diagrama de flujo de datos (DFD)

El DFD del sistema vive en el PRD (`docs/01-requirements/mvp-nvr.md`, threat assessment) y
es el insumo de este análisis — no se duplica (regla anti-ruido). Trust boundaries:
1. **WAN ↔ appliance**: nftables default-drop; nada del NVR cruza este límite. `nidavellir` no
   tiene interfaz WAN: está detrás del appliance.
2. **LAN ↔ segmento cámaras**: las C310 solo aceptan/emiten tráfico con el NVR; egress a
   internet bloqueado (opcional dejar NTP). Es requisito previo al despliegue y se verifica con
   S-05 y S-11 (HIG-351).
3. **Host ↔ contenedores**: Docker sin `privileged`; solo `/dev/dri` expuesto a Frigate.
4. **LAN ↔ remoto**: únicamente peers WireGuard autenticados (sin montar, HIG-362).
5. **`nidavellir` ↔ appliance**: eventos MQTT y métricas cruzan la LAN (T9).

## Análisis STRIDE
| Componente | Spoofing | Tampering | Repudiation | Info Disclosure | DoS | Elevation |
|---|---|---|---|---|---|---|
| UI Frigate (8971) | Fuerza bruta login → password fuerte, LAN-only | Config alterada → permisos 600 y git | Sin log centralizado (aceptado MVP) | Sesiones robadas en LAN → riesgo bajo, HTTPS interno | Flood LAN (bajo) | Puerto 5000 sin auth → **no publicado** |
| Streams RTSP cámaras | Cámara falsa suplanta IP → reserva DHCP + credencial por cámara | Inyección de video (MITM LAN) → aceptado L1, LAN física controlada | — | **Video y credenciales en claro** → confinado a LAN, VLAN futura | Desconexión de cámara → watchdog `frigate/available` | Firmware cámara comprometido → egress deny, actualizaciones |
| Broker MQTT de la plataforma (8883 con TLS) | Cliente anónimo → `allow_anonymous false` + passwd | Publicación de eventos falsos → credencial única por cliente. **Órdenes a Frigate** (parar la grabación) → nadie más escribe en `frigate/#` y Frigate no lo lee (ADR-0010) | — | Metadatos de presencia en topics → auth obligatoria | Flood de publish → solo clientes autenticados; la ACL limita a `frigate` a `frigate/#` | — |
| Media store (disco dedicado) | — | Borrado/alteración local → acceso físico controlado | — | Robo del disco → sin cifrado, riesgo asumido. **El respaldo crea una segunda copia, cifrada (T8)** | **Disco lleno** → retención + purga + alerta al 85 % | — |
| Host compartido (`nidavellir`) | — | — | — | — | **Detector CPU compite con los demás servicios** → `cpus: 2.0`, límite de fps y palancas de ADR-0009. **Memoria**: sin `mem_limit` el OOM killer elige víctima por heurística → límite por contenedor (T7) | Escape de contenedor → imagen oficial pineada, sin privileged |

## Amenazas priorizadas (DREAD)

```mermaid
quadrantChart
    title DREAD priorizado — diseño
    x-axis Baja probabilidad --> Alta probabilidad
    y-axis Bajo impacto --> Alto impacto
    quadrant-1 Atender ya
    quadrant-2 Monitorear
    quadrant-3 Aceptar
    quadrant-4 Planear
    T1 Disco lleno: [0.7, 0.45]
    T2 CPU compartida degradada: [0.6, 0.55]
    T3 RTSP en claro: [0.25, 0.45]
    T4 Pivote desde camara: [0.55, 0.75]
    T5 Exposicion WAN: [0.25, 0.9]
    T6 Puerto 5000 sin auth: [0.3, 0.8]
    T7 Agotamiento de memoria: [0.35, 0.6]
    T8 Copia en el NAS: [0.2, 0.5]
    T9 MQTT y metricas en la LAN: [0.25, 0.3]
```

| ID | Amenaza | D | R | E | A | D | Score | Control / ADR |
|---|---|---|---|---|---|---|---|---|
| T1 | Grabación llena el disco. Con el **disco dedicado** de ADR-0009 se para el NVR, no el host. Vuelve a afectar a todo el host si el disco no se monta y Fenrir graba en la raíz, así que sin montaje no debe arrancar (HIG-342). **Escala a memoria**: el `tmpfs` es donde aterrizan los segmentos antes de pasar al disco, así que un disco lleno impide drenar la caché y esta crece hacia su techo de 954 MiB en RAM (ver T7) | 4 | 9 | 8 | 4 | 6 | 6.2 | Retención + purga (config.yml); disco dedicado; rotación de logs json-file; `mem_limit` acota el desbordamiento; alerta watermark (runbook §7) |
| T2 | Detector satura CPU y degrada los demás servicios de `nidavellir`, o deja frames sin analizar | 5 | 8 | 7 | 6 | 7 | 6.6 | `cpus: 2.0`; detect 4 fps sub-stream + VAAPI; RNF01 medido en el Gate 3; ADR-0009 |
| T5 | Puertos NVR expuestos a WAN por error | 9 | 3 | 4 | 9 | 5 | 6.0 | Bind explícito a `${FRIGATE_LAN_IP}` en compose (Docker hace DNAT y **no** pasa por `input`, así que el default-drop por sí solo no basta) + reglas `DOCKER-USER`; verificación §8 del runbook |
| T6 | API 5000 sin auth alcanzable en LAN | 8 | 4 | 6 | 6 | 6 | 6.0 | Puerto no mapeado en compose; solo 8971 autenticado. El 8554, que serviría el vídeo sin contraseña, tampoco se publica (S-14) |
| T7 | Agotamiento de memoria del host: el OOM killer del kernel elige víctima por heurística y puede matar otro servicio de la plataforma en vez de Frigate | 6 | 3 | 3 | 6 | 5 | 4.6 | `mem_limit` acota el contenedor: mata Docker a Frigate, no el kernel a un vecino (RNF03); alerta de `MemAvailable` |
| T4 | C310 comprometida pivotea o exfiltra | 7 | 5 | 6 | 7 | 6 | **6.2 (sin control)** / 5.4 (con él) | Egress deny de las cámaras en nftables, **obligatorio antes de desplegar** (HIG-351). El movimiento dentro de la LAN se trata aparte: VLAN o riesgo aceptado por escrito |
| T8 | El respaldo crea una segunda ubicación de vídeo Confidencial y de credenciales: quien entre en el NAS o se lo lleve tiene los archivos. **Perder la clave privada** deja el respaldo inservible | 5 | 3 | 2 | 5 | 3 | 3.6 | Cifrado con `age` antes de salir del host, que solo tiene la clave pública; clave privada fuera de hosts y NAS, con segunda copia; sin el continuo; caducidad de 30 días para las alertas (ADR-0011) |
| T3 | Sniffing RTSP/credenciales. Se puntúa a 6.0 hasta cerrar la condición de salida de ADR-0007 | 6 | 5 | 6 | 6 | 7 | **6.0 (temporal)** / 4.2 (destino) | Credencial única por cámara y **rotación** antes de desplegar (HIG-351); WPA2/WPA3 fuerte |
| T9 | Los eventos MQTT y las métricas cruzan la LAN entre `nidavellir` y el appliance: exposición de credenciales y de metadatos de presencia | 3 | 2 | 2 | 3 | 3 | 2.6 | **MQTT con TLS** (ADR-0010, HIG-365). Cuenta MQTT de solo escritura, que no puede dar órdenes a Frigate; sin imágenes por MQTT; métricas por lista cerrada y solo para el appliance; el 5000 sigue sin publicarse |

## Controles y trazabilidad
- T1, T2 → `deploy/frigate/config.yml` (retención, fps) + runbook §7 (verificación de carga)
  + reglas de disco en `deploy/prometheus/fenrir-rules.yml`. El disco dedicado
  lo monta HIG-342.
- T4, T5 → reglas nftables del proyecto router (HIG-351 y HIG-348).
- T5, T6 → `deploy/docker-compose.yml` (mapeo mínimo + bind a la IP LAN; 5000 sin publicar).
- T3, T4 → condición de salida de ADR-0007, que se completa antes de desplegar (HIG-351).
- T9 → ADR-0010: ACL (HIG-344) y TLS (HIG-365) en Yggdrasil, `mqtt.enabled: false` por cámara (HIG-339) y recolector
  (HIG-355). Verificación en S-12 y S-13.
- T8 → ADR-0011: el archivo sale cifrado de `nidavellir` y Frigate no usa ninguna ruta del NAS. Lo implementa
  HIG-349. Verificación en T-19, T-20 y S-10.
- T7 → `mem_limit` en el contenedor (RNF03) + SLI `frigate_mem_usage_percent` y alerta de
  `MemAvailable` del host; verificación en T-17. El acoplamiento T1→T7 es el hallazgo que
  motivó el requisito: el disco lleno no es solo un problema de disco.
- SR06 (audio) → `deploy/frigate/config.yml`: `ffmpeg.output_args.record: preset-record-generic`.
  El default de Frigate graba audio (`preset-record-generic-audio-aac`); apagar el micrófono
  en la cámara era un control de un solo punto de fallo.
- Secretos → `.env` (600) + sustitución `FRIGATE_*`; ADR-0003.
- Se cierra antes de desplegar: T4 (HIG-351). T9, con el TLS de HIG-365.
