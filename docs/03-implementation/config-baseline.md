# Implementación — baseline de configuración y cadena de suministro

* **Estado:** draft
* **Fecha:** 2026-08-30
* **Decisores:** Jeremi
* **Fase AI-DLC:** 03-implementation
* **Versión:** 0.4.1
* **Gate:** 2
* **Rama principal:** main
* **Estrategia de branching:** trunk-based con ramas cortas por gate
* **ADRs relacionadas:** ADR-0003 (imagen pineada), ADR-0004 (retención), ADR-0008 (broker y observabilidad)

## Qué significa "implementar" en este proyecto

No hay código propio: el sistema es COTS configurado (Frigate). El artefacto
implementado es el **conjunto de archivos de `deploy/`**, y el Gate 2 se traduce así:

| Gate 2 canónico | Equivalente aquí | Evidencia |
|---|---|---|
| SAST limpio | Config validada: `docker compose config` + arranque sin `config validation error` | §Validación |
| Dependencias verificadas | Imágenes pineadas por tag **y digest**, escaneadas | §Cadena de suministro |
| 80 % de cobertura | No aplica → se sustituye por cobertura de **requisitos**: cada RF/RNF con un caso de aceptación (Gate 3) | `docs/04-testing/test-plan.md` |

El `classDiagram` de nivel Code no se dibuja: no hay abstracciones propias que documentar
(regla anti-ruido — un diagrama que no responde una pregunta no se dibuja).

## Inventario de artefactos y su trazabilidad

| Archivo | Qué decide | Traza a |
|---|---|---|
| `deploy/docker-compose.yml` | Imágenes, bind de puertos, devices, logging, tmpfs | ADR-0003, T1, T5, T6 |
| `deploy/frigate/config.yml` | Cámaras, detector, retención, review, audio, WebRTC | RF01–RF05, RNF02, SR06, ADR-0004 |
| `deploy/prometheus/` | Job de scrape y alertas; se instalan en la plataforma | ADR-0008, T1, T2, T7 |
| `deploy/backup/` | Respaldo cifrado al NAS | ADR-0011, T8 |
| `deploy/camaras/` | Cuentas de las cámaras y prueba del vídeo | RF01, SR03, SR06 |
| `deploy/.env.example` | Contrato de secretos y de la IP LAN | SR03, T5, RF04 |

Cambios de configuración con impacto en seguridad o en un requisito **no se hacen sueltos**:
entran por el flujo del §9 del runbook y se anotan en el `CHANGELOG.md`.

## Estrategia de ramas y releases

```mermaid
gitGraph
   commit id: "chore: license"
   commit id: "docs: gates 0-1 + deploy" tag: "v0.2.0"
   commit id: "feat: presupuesto de memoria" tag: "v0.3.0"
   commit id: "feat: integracion con la plataforma del host" tag: "v0.4.0"
   commit id: "feat: rediseno para nidavellir" tag: "v0.5.0"
   branch feature/gate-2-baseline
   commit id: "fix: config version 0.17-0"
   commit id: "sec: bind LAN + sin audio"
   checkout main
   merge feature/gate-2-baseline tag: "v0.6.0"
   branch feature/gate-3-verificacion
   commit id: "test: plan de aceptacion"
   commit id: "test: evidencias del despliegue"
   checkout main
   merge feature/gate-3-verificacion tag: "v0.7.0"
   commit id: "deploy: runbook ejecutado" tag: "v1.0.0"
   branch feature/gate-5-observabilidad
   commit id: "ops: alertas en Prometheus"
   checkout main
   merge feature/gate-5-observabilidad tag: "v1.1.0"
```

Una rama por gate, vida corta, merge a `main` al aprobar el gate y tag SemVer que coincide
con el corte del `CHANGELOG`. Los cambios entre gates que añadan requisitos o controles
también cortan su MINOR: por eso `v0.3.0`, `v0.4.0` y `v0.5.0` no pertenecen a ningún gate.

### Cómo se corta una versión

Los cambios de diseño van por rama y PR. **El corte de versión no**: es mecánico —mover
`[Unreleased]` a su número, ajustar los enlaces de comparación y los MINOR previstos de los
gates— y no toca ninguna decisión. Hacerlo por PR costaba una ronda de revisión para algo que
no tiene nada que revisar.

El ruleset `Protect-MAIN` del repositorio exige que todo cambio entre por PR, así que el
push directo no es posible — y no hay que desactivarlo para conseguir el objetivo. Como el
ruleset **no exige aprobaciones** (`required_approving_review_count: 0`), la PR se crea y se
mergea en el mismo paso, sin intervención de nadie:

```bash
git checkout -b release/vX.Y.Z
# editar CHANGELOG y los "previsto" de los gates
git commit -am "release: corta X.Y.Z"
git push -u origin release/vX.Y.Z
gh pr create --base main --fill && gh pr merge --merge --delete-branch
git checkout main && git pull --ff-only
git tag -a vX.Y.Z -m "..." && git push origin vX.Y.Z
```

Se conserva la protección de `main` y se elimina la espera. Si alguna vez el ruleset pasa a
exigir aprobaciones, este procedimiento deja de funcionar solo y habrá que revisarlo.

Dos reglas que se ganaron su sitio con los hechos:

- **Los gates reservan *el siguiente* MINOR, no un número fijo.** `0.3.0`, `0.4.0` y `0.5.0` se
  consumieron con cambios entre gates. Fijar el número por adelantado asumía que entre gates
  no se publica nada, y ya falló tres veces.
- **El tag apunta al commit del corte, no a `main` sin más.** Un tag publicado no se mueve,
  así que no se clava sobre un commit cuyo CHANGELOG todavía dice `[Unreleased]`.

Cuando exista historial real, este grafo se **deriva**, no se
mantiene a mano:

```bash
python ~/.claude/skills/ai-dlc/scripts/gitgraph_from_log.py . --branch main \
  --out docs/03-implementation/repo-history.md
```

## Validación de configuración (equivalente a SAST)

La CI (`.github/workflows/validar.yml`, HIG-334) hace estas cuatro comprobaciones en cada push y PR con los valores de
`.env.example`. Además exige el digest de la imagen, que el 5000 y el 8554 no se publiquen y que el Compose pase todas
las variables que usa `config.yml`. **No arranca Frigate:** eso sigue siendo manual (runbook, Paso 4). A mano:

```bash
# 1. El compose renderiza y las variables del .env resuelven
docker compose -f deploy/docker-compose.yml config >/dev/null && echo compose-ok

# 2. Ningún puerto queda en 0.0.0.0 (T5) — revisar host_ip en el render
docker compose -f deploy/docker-compose.yml config | grep -E 'host_ip|published'

# 3. El YAML de Frigate parsea antes de tocar el host
python -c "import yaml;yaml.safe_load(open('deploy/frigate/config.yml',encoding='utf-8'))"

# 4. Los diagramas de la documentación siguen siendo válidos
python ~/.claude/skills/ai-dlc/scripts/validate_mermaid.py docs
```

**Validación con el propio Frigate** (hecha el 2026-12-27 con la imagen 0.18.4 y dos cámaras RTSP simuladas): la
configuración es válida, arranca sin modo seguro, analiza 5 fps por cámara, graba sin pista de audio aunque la
cámara la envíe, y publica por TLS con la cuenta de solo escritura. Las series de ADR-0010 siguen existiendo.
**No probado:** VAAPI en la GPU de AMD ni las Tapo reales (HIG-346). El comando está en el Paso 4 del runbook; hay que
leer su texto, porque su código de salida es 0 aunque falle.

El arranque real es la validación definitiva: Frigate rechaza un config inválido y lo dice
en el log. `docker compose logs fenrir | grep -i "validation"` debe salir vacío.

**Versión del schema.** `config.yml` declara `version: 0.18-0`, que es el
`CURRENT_CONFIG_VERSION` de `frigate/util/config.py` en el tag `v0.18.4`. Declarar una
versión superior a la del binario hace que las migraciones se salten en silencio. Al subir
de minor, comparar este valor con el del nuevo tag **antes** de arrancar.

## Cadena de suministro (OWASP A03)

Pinear por tag no es suficiente: un tag puede reapuntarse. Fijar y registrar el digest.

```bash
docker pull ghcr.io/blakeblackshear/frigate:0.18.4
docker image inspect ghcr.io/blakeblackshear/frigate:0.18.4 \
  --format '{{index .RepoDigests 0}}'
```

| Imagen | Tag | Digest | Escaneo |
|---|---|---|---|
| `ghcr.io/blakeblackshear/frigate` | `0.18.4` (2026-12-06) | `sha256:8fb6d291e58e6ace8bf597a88090b54a4227f01f52573f3c7aec421e3de9821b` | Trivy 0.76.1, 2026-12-27 |

La imagen del broker no aparece aquí: la gobierna el proyecto de la plataforma (ADR-0008).

### Por qué 0.18.4 y no 0.17.2

| Aviso de Frigate | Gravedad | Corregido en |
|---|---|---|
| GHSA-mfpr-ww27-42p4: crear un administrador sin contraseña por el 8971 | Crítica (9.1) | 0.18.4 |
| GHSA-74fj-g666-3rv9: fuerza bruta contra el login | Alta (7.5) | 0.18.0 |
| CVE-2026-123007 y CVE-2026-123633: memoria de nginx por HTTP/2, antes del login | Sin puntuar aquí | 0.18.3 |

### Escaneo de 0.18.4

| | 0.17.2 | 0.18.4 |
|---|---|---|
| CVE críticos distintos | 20 | 9 |
| CVE altos distintos | 283 | 204 |

**Cómo repetirlo.** La imagen declara Debian 13, pero 74 de sus paquetes son de Debian 12, y Trivy los compara todos
con la 13: da 27 críticos, varios falsos (entre ellos el `xz` de 2024). La cifra buena sale de dos escaneos: uno normal
para `libc`, `libgcc`, `libstdc++` y `base-files`, y otro con `--distro debian/12` para el resto.

**Los 9 críticos no son alcanzables por la red en este despliegue:**

| Paquete | CVE | Por qué |
|---|---|---|
| Go de `tempio` | CVE-2022-23806, CVE-2023-24538, CVE-2023-24540, CVE-2024-24790 | Genera ficheros de configuración al arrancar; no escucha ni recibe datos de la red |
| Go de `yq` | CVE-2025-68121 | Lee YAML local; no abre conexiones TLS |
| `libsqlite3-0` | CVE-2025-7458 | Exige poder ejecutar SQL arbitrario |
| `libglib2.0-0` | CVE-2026-58016 | Exige XML de D-Bus, que Frigate no recibe |
| `libxml2` | CVE-2026-6653 | Exige XML malicioso; las cámaras entregan RTSP |
| `zlib1g` | CVE-2023-45853 | Está en MiniZip, que Debian no compila en el paquete |

**Altos:** 87 en `tempio` y `yq`, 68 en paquetes de Debian y 49 en Python. De los de Python, los más cercanos al 8971:

- `starlette` y `python-multipart` (agotar la CPU con una petición): nginx pide sesión antes, salvo en el login.
- `joserfc` (CVE-2026-27932, CVE-2026-49852): no aplican. Frigate no descifra JWE y su clave nunca está vacía.

### Riesgo residual que se acepta

Los acepta Jeremi al fusionar el PR de HIG-340. Ninguno tiene arreglo en una versión publicada de Frigate.

| Riesgo | Alcance aquí | Qué lo limita |
|---|---|---|
| **nginx 1.30.7: CVE-2026-137663 y CVE-2026-141128**, corregidos en 1.30.9. Trivy no los ve, porque Frigate compila su nginx | Pueden alcanzarse **sin contraseña** desde la LAN o la VPN: la configuración usa subpeticiones y TLS 1.3. No se ha probado a explotarlos. nginx corre como root dentro del contenedor | 8971 solo en la LAN y WireGuard; contenedor sin privilegios; sin exposición a internet (T5) |
| GHSA-4xp7-86rr-9758: una fuente RTSP maliciosa tumba go2rtc | Exige una cámara comprometida | Credencial por cámara y egress deny (HIG-351); aviso de cámara caída |
| GHSA-w3c4-957q-2jw4 y GHSA-74x4-gw64-2mq5: SSRF y permisos por cámara | Exigen sesión | Un solo usuario, administrador |
| Los 9 críticos y 204 altos de las tablas de arriba | No alcanzables, o con sesión | Lo mismo |

**La aceptación caduca** con la primera versión de Frigate que traiga nginx 1.30.9 o posterior. Se comprueba antes de
desplegar (runbook, Paso 6) y una vez al mes mientras siga abierta.

Antes de cualquier subida de versión: leer las release notes del tag destino, hacer backup de
`/srv/fenrir/config` (incluye `frigate.db`) y seguir el flujo del §9 del runbook.

## Secretos (OWASP A02)

- `.env` (modo 600) está en `.gitignore`; el repo solo lleva
  `.env.example` con valores de relleno.
- Frigate sustituye únicamente variables con prefijo `FRIGATE_`; ese prefijo es el contrato.
- Verificación antes de publicar, y en cada gate:
  ```bash
  gitleaks detect --no-git --redact   # o: git log -p | grep -iE 'password|rtsp://[^ ]*:'
  ```
- Rotación: cuenta de cámara Tapo y usuarios MQTT se rotan al cerrar el Gate 4 y ante
  cualquier sospecha; rotar implica `mosquitto_passwd` en el broker de la plataforma + `.env` + `docker compose up -d`.

## Riesgo abierto que entra al Gate 3

El detector es `cpu`, por decisión de ADR-0009. En el appliance dejaba sin analizar entre el 10 y
el 11 % de los frames; su coste en `nidavellir` es desconocido hasta medirlo. La señal temprana de
saturación es `frigate_skipped_fps`. Se mide en el Gate 3 contra RNF01 y decide si ADR-0009 se
mantiene o se pasa a su plan B.
