# Project Charter — NVR Doméstico Frigate

* **Estado:** approved (Gate 0, 2026-08-30)
* **Fecha:** 2026-08-30
* **Decisores:** Jeremi
* **Fase AI-DLC:** 00-project
* **Versión:** 0.1.0
* **Sponsor:** Jeremi
* **Owner del proyecto:** Jeremi

## Visión
Concentrar la videovigilancia del hogar en un NVR local y privado (grabación DVR +
monitoreo casi en tiempo real con detección de objetos), sin dependencia de nubes de
terceros, reutilizando el appliance de red existente.

## Alcance
- Incluye:
  - Despliegue de Frigate 0.17.2 en Docker sobre el appliance (Ubuntu 24.04, i3-3240, 8 GB).
  - Integración de 2× TP-Link Tapo C310 vía RTSP (cámaras ONVIF-compatibles), con
    cuenta local de cámara y reserva DHCP en dnsmasq.
  - Grabación continua con política de retención + retención extendida de eventos.
  - Detección de objetos (persona/vehículo) por CPU sobre el sub-stream.
  - Publicación de eventos hacia Node-RED por el broker MQTT de la plataforma (ADR-0008).
  - Aceleración de video por hardware (VAAPI / Intel HD 2500, driver i965).
  - Acceso remoto exclusivamente por el túnel WireGuard ya planificado.
- **No incluye (no-scope):**
  - Blink Mini: sin RTSP/ONVIF ni workaround mantenido (protocolo cloud propietario de
    Amazon); permanecen en la app Blink. Candidatas a reemplazo en fase posterior.
    Confirmado por NVR-SPIKE-002 (2026-08-30) con una segunda razón independiente: sin
    plan de suscripción ni Sync Module 2, **hoy no graban nada en ningún sitio**, así que
    no hay material que recuperar aunque el transporte se resolviera.
  - Exposición de ningún puerto del NVR hacia las WAN.
  - Acelerador dedicado (Coral/GPU), búsqueda semántica (el i3-3240 carece de AVX2) y
    reconocimiento facial/matrículas.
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
      Appliance i3-3240 compartido con router
      Docker Compose
      HDD SATA para media
    Riesgos
      CPU compartida con nftables y WireGuard
      Disco lleno por grabación
      Acceso no autorizado a video
      Audio y ley de Florida
    No-scope
      Blink Mini
      Exposición WAN
      Coral y AVX2
```

## Stakeholders
| Rol | Nombre | Responsabilidad |
|---|---|---|
| Sponsor / Owner / Operador | Jeremi | Decisión, despliegue y operación |
| Usuarios | Miembros del hogar | Consulta de vivo y grabaciones |

## Restricciones y supuestos
- Host compartido: el mismo equipo es router dual-WAN (nftables, dnsmasq, WireGuard);
  el NVR no debe degradar el enrutamiento (presupuesto: <50 % de CPU sostenida).
- CPU Ivy Bridge sin AVX2 → funciones de IA avanzadas de Frigate quedan fuera.
- Media en HDD SATA local; sin cifrado en reposo (mitigado por acceso físico controlado).
- Las Tapo C310 no soportan TLS en RTSP → el tráfico de video viaja en claro dentro de la LAN.
- **Temporal (ADR-0007):** las cámaras están en el Wi-Fi del lado WAN mientras se adquiere el
  equipamiento Wi-Fi definitivo. El diseño objetivo no cambia; la desviación tiene condición
  de salida escrita y credenciales a rotar al migrar.

## Métricas de éxito del proyecto
- Latencia de vista en vivo ≤ 2 s (go2rtc/WebRTC) en LAN y por WireGuard.
- 0 puertos del NVR alcanzables desde las WAN (verificado con escaneo externo).
- CPU sostenida del contenedor Frigate < 50 % con 2 cámaras.
- Memoria: el host conserva ≥4 GB disponibles con el NVR en marcha (RNF03).
- Retención cumplida sin llenar el disco (watermark < 90 %).

## Riesgos de alto nivel
- Saturación de CPU en picos simultáneos (detección + cifrado WireGuard + NAT).
- Fallo del HDD único → pérdida de grabaciones (sin RAID). **Mitigado parcialmente** desde
  ADR-0006: el NAS respalda alertas, snapshots, exportados y `config/`. El metraje continuo
  sigue sin réplica y se pierde: es una decisión, no un olvido.
- Grabación de audio: Florida exige consentimiento de dos partes (§934.03) → audio
  deshabilitado por defecto en el MVP.
