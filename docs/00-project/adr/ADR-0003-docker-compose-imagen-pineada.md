# ADR-0003: Docker Compose con imagen pineada

* **Estado:** accepted
* **Fecha:** 2026-08-30
* **Decisores:** Jeremi
* **Fase AI-DLC:** 02-design
* **Versión:** 1.1.0 (2026-12-27: sube a 0.18.4 y fija el digest, HIG-340)
* **ID:** ADR-0003
* **Supersede / Superseded-by:** —
* **Controles OWASP afectados:** A02 (secretos), A08 (integridad de software)

## Contexto
Frigate no se distribuye como paquete nativo de Ubuntu; el método soportado es Docker.
El host es crítico (router): las actualizaciones no pueden ser sorpresivas y los secretos
no pueden vivir en el repo.

## Decisión
`docker compose` con:
1. Imagen fijada por tag **y digest**, hoy `ghcr.io/blakeblackshear/frigate:0.18.4` — nunca `stable`/`latest`: el
   schema de config cambia entre minors y un pull desatendido puede dejar el contenedor
   sin arrancar contra el YAML existente.
2. Secretos vía `.env` (modo 600, en `.gitignore`) y sustitución `FRIGATE_*` en config.
3. Contenedores sin `privileged`; solo `/dev/dri/renderD128` para VAAPI; `restart:
   unless-stopped`.

### Revisión 1.1.0: de 0.17.2 a 0.18.4

- **Motivo:** 0.17.2 permite crear un administrador sin contraseña por el 8971 (GHSA-mfpr-ww27-42p4, CVSS 9.1). El
  arreglo solo existe en 0.18.4; la rama 0.17 no recibe parches.
- **Regla de subida:** una versión se adopta con dos semanas publicada, como en la plataforma. Un aviso crítico
  alcanzable en nuestro despliegue permite adelantarla.
- **Antes de cada subida:** release notes, avisos de seguridad del proyecto, escaneo de la imagen y ensayo con
  nuestra configuración. El resultado se anota en `docs/03-implementation/config-baseline.md`.

## Alternativas consideradas
| Opción | Pros | Contras | Riesgo de seguridad |
|---|---|---|---|
| Compose + tag pineado | Reproducible, actualización deliberada | Update manual | Bajo |
| Tag stable con auto-pull | Siempre al día | Rotura silenciosa en cambios de schema | Integridad A08 |
| Instalación bare-metal | Sin capa Docker | No soportada upstream, dependencias frágiles | Parcheo manual |

## Consecuencias
- Positivas: rollback trivial (`docker compose down` + tag anterior + backup de config).
- Negativas / deuda: Docker Engine pasa a ser dependencia del appliance; revisar release
  notes en cada upgrade (procedimiento en runbook §9).
- Impacto en threat model: mitiga T6 (mapeo mínimo de puertos) y supply chain.
