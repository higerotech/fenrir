# Project Charter — NVR Doméstico Frigate

* **Estado:** approved (Gate 0, 2026-08-30)
* **Fecha:** 2026-08-30
* **Decisores:** Jeremi
* **Fase AI-DLC:** 00-project
* **Versión:** 0.2.0 (enmienda 2026-12-27: host, almacenamiento y RNF01)
* **Sponsor:** Jeremi
* **Owner del proyecto:** Jeremi

## Visión
Concentrar la videovigilancia del hogar en un NVR local y privado (grabación DVR +
monitoreo casi en tiempo real con detección de objetos), sin dependencia de nubes de
terceros, reutilizando un host que ya existe en la plataforma doméstica.

## Alcance
- Incluye:
  - Despliegue de Frigate 0.18.4 en Docker sobre `nidavellir`, el segundo host de la plataforma (Ubuntu 26.04,
    Ryzen 3 2200G, 13,4 GB), con un disco de 1 TB dedicado a las grabaciones (ADR-0009).
  - Integración de 2× TP-Link Tapo C310 vía RTSP (cámaras ONVIF-compatibles), con
    cuenta local de cámara y reserva DHCP en dnsmasq.
  - Grabación continua con política de retención + retención extendida de eventos.
  - Detección de objetos (persona/vehículo) por CPU sobre el sub-stream.
  - Publicación de eventos hacia Node-RED por el broker MQTT de la plataforma (ADR-0008).
  - Aceleración de video por hardware (VAAPI / iGPU AMD, driver radeonsi; pendiente de verificar en HIG-342).
  - Acceso remoto exclusivamente por el túnel WireGuard de entrada del appliance de red, aún sin montar
    (HIG-362).
- **No incluye (no-scope):**
  - Blink Mini: sin RTSP/ONVIF ni workaround mantenido (protocolo cloud propietario de
    Amazon); permanecen en la app Blink. Candidatas a reemplazo en fase posterior.
    Confirmado por NVR-SPIKE-002 (2026-08-30) con una segunda razón independiente: sin
    plan de suscripción ni Sync Module 2, **hoy no graban nada en ningún sitio**, así que
    no hay material que recuperar aunque el transporte se resolviera.
  - Exposición de ningún puerto del NVR hacia las WAN.
  - Acelerador dedicado (Coral/GPU), búsqueda semántica y reconocimiento facial/matrículas.
    El acelerador es el plan B de ADR-0009 si la CPU no da abasto.
  - Tercera cámara: se evalúa aparte (HIG-363).
  - Integración con Home Assistant (posible ciclo futuro vía MQTT ya disponible).

## Mapa mental del alcance

```mermaid
mindmap
  root((NVR Doméstico))
    Capacidades
      DVR continuo con retención
      Vista en vivo baja latencia
      Detección persona y vehículo
      Eventos por MQTT
    Actores
      Jeremi admin
      Miembro del hogar
      Node-RED consumidor
    Infraestructura
      Nidavellir, segundo host de la plataforma
      Docker Compose
      Disco dedicado de 1 TB para media
    Riesgos
      CPU compartida con otros servicios
      Disco lleno por grabación
      Acceso no autorizado a video
      Audio y ley de Florida
    No-scope
      Blink Mini
      Exposición WAN
      Acelerador y tercera cámara
```

## Stakeholders
| Rol | Nombre | Responsabilidad |
|---|---|---|
| Sponsor / Owner / Operador | Jeremi | Decisión, despliegue y operación |
| Usuarios | Miembros del hogar | Consulta de vivo y grabaciones |

## Restricciones y supuestos
- Host compartido: `nidavellir` ejecuta otros servicios de la plataforma y el NVR no debe
  degradarlos. El presupuesto es RNF01 y RNF03, definidos en el PRD. No es el router de la casa.
- Media en un disco local dedicado; sin cifrado en reposo (mitigado por acceso físico controlado).
- Las Tapo C310 no soportan TLS en RTSP → el tráfico de video viaja en claro dentro de la LAN.
- Las cámaras viven en la LAN y `nidavellir` las alcanza directamente. Sus controles de seguridad
  se aplican y verifican antes de desplegar (HIG-351).

## Métricas de éxito del proyecto
- Latencia de vista en vivo ≤ 2 s (go2rtc/WebRTC) en LAN y por WireGuard.
- 0 puertos del NVR alcanzables desde las WAN (verificado con escaneo externo).
- CPU dentro de RNF01 con 2 cámaras.
- Memoria: el host conserva ≥4 GB disponibles con el NVR en marcha (RNF03).
- Retención cumplida sin llenar el disco (watermark < 90 %).

## Riesgos de alto nivel
- Saturación de CPU en picos simultáneos con los demás servicios del host.
- Cortes bruscos de `nidavellir`: al menos tres en noviembre de 2026, sin causa identificada.
- Fallo del disco único → pérdida de grabaciones (sin RAID). **Mitigado en el diseño** por ADR-0011: copia nocturna
  cifrada en el NAS de la configuración, los exportados y el vídeo de las alertas. El metraje continuo sigue sin
  réplica y se pierde: es una decisión, no un olvido. El NAS está en la misma casa: no cubre robo ni incendio.
- Grabación de audio: Florida exige consentimiento de dos partes (§934.03) → audio
  deshabilitado por defecto en el MVP.
