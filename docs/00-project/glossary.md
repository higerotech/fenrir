# Glosario / Lenguaje Ubicuo (DDD)

* **Estado:** approved (Gate 0, 2026-08-30)
* **Fecha:** 2026-08-30
* **Decisores:** Jeremi
* **Fase AI-DLC:** 00-project
* **Versión:** 0.2.0
* **Contextos acotados:** Vigilancia (captura/grabación/eventos), Red doméstica (transporte/aislamiento)

| Término | Definición | Contexto acotado (Bounded Context) |
|---|---|---|
| NVR | Network Video Recorder: sistema que ingiere, graba y analiza streams IP | Vigilancia |
| Cámara | Fuente RTSP registrada en Frigate (Tapo C310) | Vigilancia |
| stream1 / stream2 | Streams RTSP de la C310: principal 2304×1296 (grabación) y sub-stream 640×360 (detección) | Vigilancia |
| Cuenta de cámara | Credencial local creada en la app Tapo que habilita RTSP/ONVIF sin nube | Vigilancia |
| go2rtc | Restreamer embebido en Frigate: multiplexa 1 conexión a cámara hacia N consumidores (WebRTC/RTSP) | Vigilancia |
| Detector | Proceso que ejecuta el modelo de detección de objetos (CPU en este MVP) | Vigilancia |
| Detección | Objeto identificado en un frame (persona, coche…) con score | Vigilancia |
| Evento / Alerta | Objeto seguido en el tiempo que Frigate clasifica para revisión (review: alerts/detections) | Vigilancia |
| Segmento | Trozo de video grabado en disco sujeto a retención | Vigilancia |
| Retención | Días que se conservan segmentos continuos vs eventos antes de purgarse | Vigilancia |
| VAAPI | API de Linux para acelerar video por hardware; en la iGPU AMD de `nidavellir`, vía driver radeonsi | Vigilancia |
| Broker MQTT | Bus de eventos entre Frigate y Node-RED. Es el Mosquitto de la plataforma, no uno propio (ADR-0008) | Vigilancia |
| Appliance | El equipo que actúa como router dual-WAN de la casa. Hospedó el NVR del 2026-09-09 al 2026-09-11 | Red doméstica |
| Nidavellir | Segundo host de la plataforma, donde se despliega el NVR (ADR-0009). No enruta | Vigilancia |
| Reserva DHCP | Asignación fija de IP por MAC en dnsmasq para cada cámara | Red doméstica |
| Trust boundary LAN | Perímetro nftables: nada del NVR ni de las cámaras es alcanzable desde las WAN | Red doméstica |
