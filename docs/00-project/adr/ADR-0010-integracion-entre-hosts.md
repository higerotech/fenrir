# ADR-0010: Integración entre hosts: MQTT cifrado de solo escritura y métricas por fichero

* **Estado:** accepted (la acepta Jeremi al fusionar el PR de HIG-338)
* **Fecha:** 2026-12-27
* **Decisores:** Jeremi
* **Fase AI-DLC:** 02-design
* **Versión:** 1.3.0 (2026-12-27: valor `stopped` de Frigate 0.18, HIG-340; métricas de host con Thor, HIG-345; 2027-01-01:
  última grabación por cámara, HIG-355)
* **ID:** ADR-0010
* **Supersede / Superseded-by:** sustituye el apartado **Red** de ADR-0008; el resto de ADR-0008 sigue vigente
* **Controles OWASP afectados:** A01 (cuenta MQTT de solo escritura), A02 (el 5000 sigue sin publicarse), A04
  (MQTT con TLS), A09 (métricas y alertas)
* **Contraparte:** PRD F-003 y ADR-0016 de `higerotech/yggdrasil`

## Contexto

ADR-0008 daba por hecho que Fenrir compartía host y red Docker con el broker y con Prometheus. Con ADR-0009
Fenrir va en `nidavellir` y los dos siguen en el appliance, así que eventos y métricas cruzan la LAN.

Comprobado el 2026-12-27 en el código de Frigate 0.17.2 y con Mosquitto 2.0.22, la versión de la plataforma:

- **Frigate acepta órdenes por MQTT.** Se suscribe a `frigate/#` y atiende `frigate/<camara>/recordings/set`,
  `frigate/<camara>/enabled/set` y `frigate/restart`, entre otras. Quien pueda escribir ahí puede parar la grabación.
- **La cuenta de septiembre lo permitía.** Con `readwrite` sobre `frigate/#`, una orden enviada con la propia
  credencial de Frigate le llega. Con permiso solo de escritura no le llega ninguna, y sigue publicando.
- **Frigate publica imágenes por defecto.** `cameras.<camara>.mqtt.enabled` vale `true`: envía un JPEG de cada objeto
  detectado, retenido en el broker.
- **`/api/metrics` incluye la línea de comandos de cada proceso.** Frigate enmascara las credenciales RTSP, pero esas
  series no hacen falta fuera del host.

## Decisión

**1. Eventos: conexión directa al broker por la LAN, con una cuenta de solo escritura.**

- El usuario `frigate` tiene `topic write frigate/#` y nada más. No lee, así que no recibe órdenes de nadie.
- Nadie más escribe en `frigate/#`. Las órdenes a Frigate se dan en su interfaz, con sesión.
- Solo Nornas lee `frigate/#`. El usuario `iot` deja de leerlo: lo tenía en septiembre y revela cuándo hay gente.
- **Ninguna imagen por MQTT:** `mqtt.enabled: false` en cada cámara. No afecta a los eventos ni a las imágenes que se
  ven en la interfaz.

**2. Métricas: un recolector local escribe un fichero, y la plataforma lo lee.**

- Un temporizador en `nidavellir` pide cada 30 s `/api/metrics` **desde dentro del contenedor** y escribe
  `fenrir.prom` en el directorio que ya sirve Thor. Ese servicio solo admite al appliance. Es el camino que ya usa Bragi.
- Solo pasan las series de una lista cerrada. Las que llevan línea de comandos por proceso se quedan fuera.
- El recolector añade series propias: `fenrir_up`, `fenrir_recolector_timestamp_seconds` y el consumo de CPU y
  memoria del cgroup del contenedor, que es la fuente de RNF01 y RNF03.
- **El 5000 no se publica en ninguna interfaz.** T6 no cambia.

**3. El tramo MQTT va cifrado con TLS** (decisión de Jeremi del 2026-12-27, HIG-365).

- Frigate se conecta al puerto 8883 del broker con `tls_ca_certs`, que apunta al certificado de una autoridad propia de
  la plataforma. El certificado de la autoridad es público; su clave privada no sale del appliance.
- Frigate comprueba la autoridad y que el certificado corresponda a la dirección del broker. `tls_insecure` queda
  prohibido, porque quita la segunda comprobación.
- El usuario `frigate` solo existe en el 8883: si la configuración apunta por error al 1883, el broker lo rechaza.

Probado con Mosquitto 2.0.22 y `paho-mqtt` 2.1, la librería de Frigate: conecta por TLS 1.3, y falla con otra
autoridad, con otro nombre, sin TLS en el 8883 y con su usuario en el 1883.

**Lo que sigue en claro, aceptado por escrito:** las métricas, que no llevan credenciales ni recuento de detecciones, y
el vídeo RTSP de las cámaras, que muestra la presencia en casa a quien pueda escuchar esa parte de la red.

**4. Métricas de host: las publica Thor, sin `node_exporter`** (HIG-345; sustituye lo que decía ADR-0008).

- Thor es el recolector de la plataforma. Ya corre en `nidavellir`, ya lo lee Prometheus y solo admite al appliance. Se
  le añaden CPU, memoria y swap.
- `node_exporter` queda descartado: otro contenedor, con la raíz del host montada, para cuatro datos.
- **Límite que se acepta:** una muestra por minuto y solo las series de la tabla. Basta para medias de 15 min y de 24 h.

### Contrato de tópicos

| Tópico | Contenido | Retenido | Consumidor |
|---|---|---|---|
| `frigate/available` | `online`, `stopped` (parada ordenada) u `offline` (lo publica el broker si Frigate se cae). Avisar con todo lo que no sea `online` | Sí | Nornas: aviso de NVR caído |
| `frigate/events` | JSON con `type` (`new`, `update`, `end`), `before` y `after`. Sin imagen | No | Nornas: automatizaciones |

Frigate publica más tópicos bajo `frigate/#`. No forman parte del contrato: usar otro exige añadirlo a esta tabla.

### Contrato de métricas

| Serie | Origen | Uso |
|---|---|---|
| `frigate_camera_fps`, `frigate_process_fps`, `frigate_skipped_fps`, `frigate_detection_fps` | Frigate | RF01, RNF01 |
| `frigate_detector_inference_speed_seconds` | Frigate | Deriva del detector |
| `frigate_storage_used_bytes`, `frigate_storage_total_bytes` | Frigate | T1 |
| `frigate_cpu_usage_percent` y `frigate_mem_usage_percent`, solo del sistema completo | Frigate | Diagnóstico |
| `fenrir_cpu_usage_seconds_total`, `fenrir_memory_bytes` (sin la caché de ficheros), `fenrir_memory_limit_bytes` | cgroup | RNF01, RNF03 |
| `fenrir_ultima_grabacion_timestamp_seconds`, por cámara | `frigate.db` | `CamaraSinGrabar`: la cámara se ve pero no se guarda |
| `host:cpu_pct:5m{host="nidavellir"}` | Thor y una regla de la plataforma | RNF01, CPU del host |
| `yggdrasil_memoria_disponible_bytes`, `yggdrasil_swap_usado_bytes` | Thor | RNF03 |
| `yggdrasil_fs_libre_bytes`, `yggdrasil_fs_tamano_bytes` | Thor | T1 |
| `fenrir_up` | Recolector | `FenrirCaido` |
| `fenrir_recolector_timestamp_seconds` | Recolector | Detectar un fichero viejo |

**`up{job="fenrir"}` deja de servir para saber si Fenrir vive.** Ahora mide el servidor de ficheros, que responde
aunque Frigate esté parado. `FenrirCaido` mira `fenrir_up`, y `FenrirSinMetricas` avisa si el fichero envejece (HIG-355).

## Alternativas consideradas

| Opción | Pros | Contras | Riesgo de seguridad |
|---|---|---|---|
| **MQTT con TLS y solo escritura, y fichero de Thor (elegida)** | Oculta credencial y metadatos; sin contenedores nuevos | Una autoridad y un certificado que renovar, un puerto más en el broker y un recolector que mantener | Bajo |
| Lo mismo con MQTT en claro | Nada que renovar | Quien escuche en la LAN ve la presencia en casa y la credencial | Medio |
| Publicar el 5000 solo para el appliance | Prometheus lee directo, sin recolector | Ese puerto da la API completa sin contraseña: un fallo en el filtro abre el NVR entero | Alto |
| Leer las métricas por el 8971 | Puerto ya publicado y con sesión | Prometheus tendría que iniciar sesión y renovar el token, con un usuario de la interfaz | Medio: credencial de la interfaz fuera del host |
| Un broker en `nidavellir` con puente | Los eventos no se pierden si cae el appliance | Contradice ADR-0008: otro broker y otras credenciales | Más superficie |

## Consecuencias

- **Positivas:** la credencial MQTT robada ya no sirve para parar la grabación; no salen imágenes por el bus; los eventos
  no se pueden leer escuchando la red.
- **Negativas:** ninguna automatización puede activar o pausar cámaras por MQTT. Si hiciera falta, se abre un tópico
  concreto, nunca `frigate/#`.
- **Si caduca el certificado:** Fenrir sigue grabando, pero dejan de llegar los eventos. Hay una alerta 30 días antes.
- **Si cae el appliance:** Fenrir sigue grabando, pero los eventos de ese rato no se reenvían: Frigate los descarta sin
  conexión. Las métricas dejan un hueco.
- **Por comprobar en el despliegue (HIG-346):** que ningún evento largo supere los
  64 KB que admite el broker.
- **Impacto en el threat model:** T9 baja de 4.4 a 2.6.
- **Condición de revisión:** que se necesite dar órdenes a Frigate por MQTT, o que las métricas pasen a incluir datos de
  presencia.
