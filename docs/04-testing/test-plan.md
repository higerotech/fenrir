# Plan de verificación — MVP NVR

* **Estado:** draft
* **Fecha:** 2026-08-30
* **Decisores:** Jeremi
* **Fase AI-DLC:** 04-testing
* **Versión:** 0.5.1
* **Gate:** 3
* **Alcance de prueba:** sistema desplegado en `nidavellir` (no hay unidades que probar)
* **Requisitos cubiertos:** RF01–RF05, RNF01–RNF03, SR01–SR06, abusos A1–A6, ADR-0011

## Estrategia

La pirámide de tests no aplica: no hay código propio, así que no hay unidad ni integración
que escribir. Lo que sí existe es **una frontera de sistema real y verificable**. Los niveles
se reordenan de abajo arriba así:

| Nivel | Qué prueba | Cuándo | Automatizable |
|---|---|---|---|
| L0 Config | El compose y el YAML son válidos y coherentes | Antes de tocar el host | Sí (§Validación de la fase 03) |
| L1 Servicios | Contenedores arriba, se ven entre sí, MQTT autentica | Tras `up -d` | Parcial |
| L2 Aceptación | Cada RF hace lo que el PRD promete | Runbook §7 | No (requiere ojo humano y caminar) |
| L3 Seguridad | Los abusos A1–A6 fallan como deben | Tras el endurecimiento §8 | Parcial (nmap, ss) |
| L4 Carga y tiempo | RNF01/RNF02 y la retención, que solo se prueba dejando pasar días | 72 h + día 6 + día 15 | Sí (muestreo) |

Nada aquí es "real vs. mock": **todo se prueba contra el sistema real**. La única sustitución
posible es simular el disco lleno, y eso se hace con un archivo de relleno, no con un mock.

## Alcance de prueba sobre la arquitectura

```mermaid
C4Container
    title Alcance de prueba — que se ejercita y desde donde

    Person(tester, "Jeremi (operador)", "Ejecuta el plan")
    System_Ext(cam, "Tapo C310 x2", "Fuente real, no simulada")
    System_Ext(externo, "Punto de vista externo", "Datos moviles, fuera de la WAN", $tags="external")
    System_Ext(mosq, "Broker MQTT de la plataforma", "Ya existente, ADR-0008. L1 L2 auth, ACL y eventos")

    Container_Boundary(scope, "Frontera bajo prueba (nidavellir)") {
        Container(frigate, "Frigate 0.18.4", "Docker", "L1 L2 L4 vivo grabacion deteccion metricas", $tags="owasp-a01")
        ContainerDb(media, "Media store", "Disco dedicado de 1 TB", "L4 crecimiento purga y watermark")
    }

    Rel(tester, frigate, "Ejecuta L2 contra la UI de", "HTTPS 8971")
    Rel(cam, frigate, "Alimenta los casos con video real", "RTSP 554")
    Rel(frigate, mosq, "Se verifica el evento publicado en", "MQTT sobre TLS 8883")
    Rel(frigate, media, "Se mide crecimiento y purga en", "df y find")
    Rel(externo, frigate, "Debe fallar el alcance a", "nmap L3")

    UpdateElementStyle(frigate, $bgColor="#1168bd", $fontColor="#ffffff")
    UpdateRelStyle(externo, frigate, $lineColor="#b30000", $textColor="#b30000")
    UpdateLayoutConfig($c4ShapeInRow="2", $c4BoundaryInRow="1")
```

## Trazabilidad requisito ↔ prueba

Cierra el círculo que el Gate 0 dejó abierto: allí los elementos `satisfies` decían quién
cumple cada requisito; aquí los `verifies` dicen quién lo demuestra.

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
    requirement RF04 {
      id: RF04
      text: Vista en vivo menor o igual a 2 segundos
      risk: medium
      verifymethod: demonstration
    }
    requirement RF05 {
      id: RF05
      text: Eventos publicados en MQTT
      risk: medium
      verifymethod: test
    }
    requirement RNF01 {
      id: RNF01
      text: CPU acotada y frames analizados
      risk: high
      verifymethod: analysis
    }
    requirement RNF03 {
      id: RNF03
      text: Memoria acotada y host con 4 GB disponibles
      risk: high
      verifymethod: analysis
    }
    requirement SR01 {
      id: SR01
      text: UI solo autenticada y sin exposicion WAN
      risk: high
      verifymethod: inspection
    }
    requirement SR06 {
      id: SR06
      text: Sin captura de audio
      risk: high
      verifymethod: test
    }
    element T_Ingesta {
      type: "caso de prueba"
    }
    element T_Retencion {
      type: "caso de prueba"
    }
    element T_Latencia {
      type: "caso de prueba"
    }
    element T_Eventos {
      type: "caso de prueba"
    }
    element T_Carga {
      type: "caso de prueba"
    }
    element T_Memoria {
      type: "caso de prueba"
    }
    element T_Exposicion {
      type: "caso de prueba"
    }
    element T_Audio {
      type: "caso de prueba"
    }
    T_Ingesta - verifies -> RF01
    T_Retencion - verifies -> RF02
    T_Latencia - verifies -> RF04
    T_Eventos - verifies -> RF05
    T_Carga - verifies -> RNF01
    T_Memoria - verifies -> RNF03
    T_Exposicion - verifies -> SR01
    T_Audio - verifies -> SR06
```

## Casos de aceptación

Cada caso se ejecuta una vez y se anota su evidencia (captura, salida de comando o nota) en
la última columna. Un caso sin evidencia **no cuenta como aprobado**.

| ID | Req | Procedimiento | Criterio de aprobación | Evidencia |
|---|---|---|---|---|
| T-01 | RF01 | `ffprobe` a `stream1` y `stream2` de ambas IPs | h264 2304×1296 y 640×360, sin error de auth | |
| T-02 | RF01 | UI: ambas cámaras muestran imagen | 2/2 con imagen viva, sin reconexiones en el log | |
| T-03 | RF02 | `find /srv/fenrir/media/recordings -newermt '-10 min'` | Aparecen segmentos nuevos de ambas cámaras | |
| T-04 | RF03 | Caminar frente a cada cámara | Review item con etiqueta `person` en ambas | |
| T-05 | RF03 | Pasar un coche por el encuadre que lo permita | Etiqueta `car`, clasificado como alerta y no como detección | |
| T-06 | RF04 | Cronometrar reloj real contra la imagen en pantalla, en LAN | ≤2 s | |
| T-07 | RF04 | Repetir T-06 por WireGuard desde datos móviles | ≤2 s y el modo negociado es WebRTC, no MSE | |
| T-08 | RF05 | `mosquitto_sub -u <usuario-lector> -t 'frigate/#' -v` mientras se dispara T-04 | Llega `frigate/events` con el objeto, retraso <3 s | |
| T-09 | RF05 | Detener el contenedor `fenrir-frigate` con el `sub` abierto | `frigate/available` pasa a `stopped` con `docker stop` y a `offline`, por LWT, con `docker kill` | |
| T-10 | RNF02 | Uso del motor de vídeo de la iGPU AMD durante la grabación (herramienta por fijar en HIG-342) | Uso >0 %: decodifica la iGPU, no la CPU | |
| T-11 | RNF01 | 15 min con detección activa para la CPU del contenedor, y 24 h para la del host: `avg_over_time(host:cpu_pct:5m{host="nidavellir"}[24h])`. Consultar las dos series en Prometheus | Contenedor ≤1,4 núcleos y host ≤50 %. Las dos series permiten **atribuir**: si el host sube y Frigate no, el NVR no es la causa | |
| T-12 | RNF01 | Frames sin analizar en cada cámara durante los 15 min de T-11 | ≤1 % en cada una. Por encima, el detector no da abasto: canario de T2 | |
| T-13 | SR06 | `ffprobe -show_streams -select_streams a` sobre un segmento nuevo | Cero streams de audio | |
| T-14 | RF02 | Al día 6: buscar el segmento continuo más antiguo | Nada anterior a 5 días, el disco no crece sin límite | |
| T-15 | RF02 | Al día 31: revisar eventos y snapshots antiguos | Nada anterior a 30 días | |
| T-16 | — | Exportar un clip desde la UI | El archivo exportado existe y se reproduce | |
| T-17 | RNF03 | Durante los 15 min de T-11: `frigate_mem_usage_percent`, `yggdrasil_memoria_disponible_bytes` y `yggdrasil_swap_usado_bytes` en Prometheus | Frigate <80 % de sus 3 GB; `MemAvailable` ≥4 GB; el swap no crece respecto a antes de T-11. Con historial, no una foto | |
| T-18 | RNF03 | Tras T-16 (exportar un clip largo): `docker exec fenrir-frigate df -h /tmp/cache` | El `tmpfs` se drena tras el export y no queda ocupado | |
| T-23 | ADR-0008 | Tras dar de alta al usuario `frigate`, comprobar que **los clientes MQTT que ya existían siguen conectando** | Ninguno pierde acceso. `mosquitto_passwd -c` habría borrado el fichero entero, y este caso es el que lo detecta |
| T-24 | ADR-0008 | `docker exec fenrir-frigate ffmpeg -hwaccel vaapi -hwaccel_device /dev/dri/renderD128 -i ... -f null -` y uso de la iGPU durante la grabación | Sin *permission denied*. Sin `group_add`, VAAPI falla y Frigate cae a CPU sin decirlo claramente |
| T-25 | ADR-0008 | En Prometheus: `up{job="fenrir"}` y una consulta a `frigate_camera_fps` | El target aparece *up* y las métricas llegan, **sin haber publicado el 5000** |
| T-26 | ADR-0010 | `host:cpu_pct:5m{host="nidavellir"}` y `yggdrasil_memoria_disponible_bytes{host="nidavellir"}` | Las dos tienen datos de los últimos 5 min |
| T-27 | T1 | Comparar `frigate_storage_used_bytes/total` con la métrica de host del disco montado en `/srv/fenrir`. Después, arrancar con el disco desmontado | **Las dos deben coincidir** y ser las del disco de 1 TB, no las de la raíz. Sin el disco montado, Fenrir no arranca |
| T-19 | ADR-0011 | Provocar una alerta, lanzar el respaldo y, **en otro equipo** con la clave privada, descifrar la copia: reproducir el vídeo de esa alerta y un exportado, y pasar `integrity_check` a la base | El vídeo muestra la alerta entera, con sus 5 s de margen, y la base responde `ok`. Un respaldo nunca restaurado no es un respaldo | |
| T-20 | ADR-0011 | Apagar el NAS 30 min y lanzar el respaldo. Encenderlo y lanzarlo otra vez | Grabación, vivo y eventos siguen igual. El primer intento falla sin borrar nada; el segundo recupera las alertas pendientes | |
| T-21 | ADR-0009 | `ip route get <ip-cam>` desde `nidavellir`, y reiniciar el appliance con el vídeo en marcha | Las cámaras se alcanzan directamente por la LAN y la grabación no se corta mientras el appliance reinicia | |
| T-22 | RF01 | Dejar el NVR 24 h y revisar reconexiones RTSP en el log | Las cámaras van por Wi-Fi: contar las caídas para saber si el watchdog basta o hay que ajustar `frigate/available` | |

## Pruebas de seguridad (equivalente DAST) — los abusos del PRD como casos

| ID | Abuso | Procedimiento | Criterio |
|---|---|---|---|
| S-01 | A1 acceso UI | Abrir `https://IP:8971` sin sesión desde otro equipo de la LAN | Pide login, y una credencial inválida no entra |
| S-02 | A1 / T6 | `curl -s http://IP-LAN:5000/api/config` desde la LAN | Conexión rechazada: el puerto no está publicado |
| S-03 | A2 / T5 | `sudo ss -lntup` filtrando los puertos del proyecto | Ninguna línea con `0.0.0.0` ni `*` |
| S-04 | A2 / T5 | Desde datos móviles: `nmap -Pn <IP-WAN> -p 8971,8554,8555,1883,8883` | Los cinco `filtered`, repitiendo por cada WAN |
| S-11 | T4 | Simulando la IP de una cámara, intentar alcanzar otros equipos de la LAN | Bloqueado, o riesgo aceptado por escrito según lo que decida HIG-351 |
| S-05 | A3 | Desde una cámara, o simulando su IP, intentar salir a internet | Bloqueado por la regla de egress |
| S-06 | A4 / T1→T7 | Rellenar `/srv/fenrir` hasta el 92 % con `fallocate` y esperar. Vigilar a la vez `docker exec fenrir-frigate df -h /tmp/cache` y `free -h` | Salta la alerta de watermark; los demás servicios del host no se degradan; **y el `tmpfs` no arrastra la memoria del host**: si Frigate muere, lo hace por su `mem_limit` y no se lleva a otro servicio. **Borrar el archivo al terminar** |
| S-07 | A5 | `mosquitto_sub -t '#'` sin credenciales contra el broker existente | Rechazado por `allow_anonymous false` |
| S-12 | ADR-0008, ADR-0010 | Con las credenciales de `frigate`: publicar fuera de `frigate/#`, suscribirse a cualquier tópico, y publicar `OFF` en `frigate/<camara>/recordings/set` | Lo primero se rechaza, no recibe ningún mensaje y la cámara **sigue grabando** |
| S-13 | T9, ADR-0010 | Pedir `fenrir.prom` desde un equipo de la LAN que no sea el appliance; buscar en el fichero `rtsp://` y `cmdline`; con `frigate/#` abierto en Nornas, disparar T-04 | Sin respuesta; cero coincidencias; ningún tópico `snapshot` |
| S-14 | T6 | Desde otro equipo de la LAN: `nmap -Pn <ip-nidavellir> -p 5000,8554,8971` | El 8971 abierto; el 5000 y el 8554 cerrados |
| S-08 | SR05 | `docker image inspect` del digest desplegado contra el registrado en la fase 03 | Coinciden |
| S-10 | T8, ADR-0011 | Desde `nidavellir` y desde el NAS, intentar abrir una copia; buscar la clave privada en los dos; revisar los nombres de los archivos | No se abre sin la clave privada, que no está en ninguno; los nombres solo llevan la fecha |
| S-09 | A1 | Diez intentos de login fallidos seguidos | Quedan registrados y son revisables en el log (A09) |

Cobertura OWASP: A01 (S-01, S-02), A02 (S-03, S-04, S-07), A03 (S-08), A07 (S-01, S-09).
A04 no aplica en el MVP: el cifrado en reposo es un riesgo aceptado y documentado en la
clasificación de datos, no un control que se pueda probar.

## Pruebas de transición de estado (segmento de grabación)

El `stateDiagram-v2` del segmento vive en `docs/02-design/architecture.md` y no se duplica
(regla anti-ruido). Lo que se añade aquí es la **matriz de transiciones**, incluidas las que
no deben ocurrir nunca:

| Desde | Evento | Hacia | Caso | ¿Debe ocurrir? |
|---|---|---|---|---|
| Grabando | Cierre sin detección | Continuo | T-03 | Sí |
| Grabando | Solapa una detección | Evento | T-04 | Sí |
| Continuo | Pasan 5 días | Purgado | T-14 | Sí |
| Evento | Pasan 30 días | Purgado | T-15 | Sí |
| Evento | Jeremi exporta | Exportado | T-16 | Sí |
| **Evento** | **Pasan 5 días** | **Purgado** | T-15 lo descarta | **No**: un evento no se purga con la retención del continuo |
| **Exportado** | **Retención** | **Purgado** | Revisar que el export sobreviva al día 15 | **No**: lo exportado sale del ciclo |

Las dos filas en negrita son el verdadero riesgo de RF02: una retención mal entendida borra
justo lo que se quería conservar. Se verifican por observación en T-15.

## Criterio de salida del Gate 3

Todos los T-xx y S-xx con evidencia anotada, y T-11, T-12 y T-17 dentro de RNF01 y RNF03.
Si T-11 o T-12 fallan **no se fuerza el gate**: se aplica la palanca prevista (bajar
`detect.fps` a 4, luego menos objetos, luego `cpuset`) y se vuelve a medir. Si aun así falla, se
revoca ADR-0009 y se pasa a su plan B.
