# Fenrir — NVR doméstico

Concentrador de videovigilancia local (DVR + monitoreo casi en tiempo real) sobre Frigate.
Documentación bajo metodología AI-DLC.

> **Estado: sin desplegar.** Se retiró del appliance de red el 2026-09-11 por consumo de CPU. El
> host nuevo está decidido en ADR-0009, pero la documentación de diseño y despliegue todavía
> describe el appliance anterior (Ubuntu Server 24.04, i3-3240). Detalle en `CHANGELOG.md`.

**Fenrir** es el nombre del proyecto dentro de la plataforma doméstica, cuyos componentes
siguen nomenclatura nórdica (`yggdrasil` la plataforma, `mimir` las métricas, `odin` los
paneles, `ratatosk` el broker). El lobo encadenado: vigila, y el diseño entero consiste en
tenerlo atado — sin salida a internet, sin pista de audio, con la API sin autenticar fuera
de toda interfaz. **Frigate** es el software que lo implementa; el nombre del producto se
mantiene donde designa al producto.

## Mapa del repo

- `docs/00-project/` — charter, glosario, clasificación de datos, ADRs
- `docs/01-requirements/` — PRD del MVP (Gate 0)
- `docs/02-design/` — arquitectura C4 y threat model STRIDE+DREAD (Gate 1)
- `docs/03-implementation/` — baseline de configuracion y cadena de suministro (Gate 2)
- `docs/04-testing/` — plan de verificacion: aceptacion, seguridad y carga (Gate 3)
- `docs/05-deployment/` — runbook paso a paso del despliegue (borrador hacia Gate 4)
- `docs/06-monitoring/` — SLIs/SLOs, alertas y respuesta a incidentes (Gate 5)
- `deploy/` — docker-compose, config de Frigate y de Prometheus (artefactos ejecutables).
  Los subdirectorios llevan el nombre del **software** cuya configuración contienen
  (`frigate/`, `prometheus/`), no el del proyecto.
- `.ai-dlc/gates/` — checklists de los Gates 0 a 5
- `CHANGELOG.md` — Keep a Changelog 1.1.0 + SemVer 2.0.0

## Anonimización

Este repositorio es público y documenta la postura de seguridad de una casa concreta, así
que **ningún dato real del despliegue vive en él**:

| Dato real | Dónde vive | Cómo aparece en el repo |
|---|---|---|
| IP LAN del appliance | `.env` (600, gitignored) | `${FRIGATE_LAN_IP}` |
| IPs de las cámaras | `.env` | `{FRIGATE_CAM1_IP}`, `{FRIGATE_CAM2_IP}` |
| MACs de las cámaras | dnsmasq del appliance | `<MAC-CAM-1>` |
| Credenciales RTSP y MQTT | `.env` y `passwd` (ambos gitignored) | `CAMBIAR` |
| Ubicación de cada cámara | Solo en la UI del NVR | `cam_01`, `cam_02` |

Los valores de ejemplo del `.env.example` usan `192.0.2.0/24`, el rango que RFC 5737
reserva para documentación: si ves esa IP en algún sitio, es un marcador, no un despliegue.
No es una medida de seguridad —el threat model no depende de ella— sino de higiene: evita
regalar el mapa. Al añadir documentación, mantener la convención.
