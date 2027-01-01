# Observabilidad y respuesta a incidentes — NVR Doméstico

* **Estado:** draft
* **Fecha:** 2026-08-30
* **Decisores:** Jeremi
* **Fase AI-DLC:** 06-monitoring
* **Versión:** 0.9.0
* **Gate:** 5
* **SLOs (ref):** métricas de éxito del charter y del PRD
* **On-call:** Jeremi (único operador; sin rotación)
* **ADRs relacionadas:** ADR-0009 (condición de revocación), ADR-0008 (stack de observabilidad;
  supersede a ADR-0005)

## Principio: monitorizar lo que ya decidimos que importa

No se inventan métricas nuevas. Cada SLI de esta fase existe porque ya había un número
comprometido en el charter o una amenaza priorizada en el threat model. Si una métrica no
traza a ninguna de las dos cosas, no se recolecta.

Frigate expone Prometheus en `/api/metrics`, y la plataforma **ya ejecuta Prometheus,
Grafana y Alertmanager** en el appliance de red (ADR-0008). Así que casi todos los SLIs salen de una sola fuente sin
instrumentación propia y sin desplegar nada nuevo: la especificación del job y de las reglas
está en `deploy/prometheus/`, y se instala en el proyecto que gobierna Prometheus.

Las métricas de host las aporta Thor, el recolector de la plataforma (ADR-0010 §4). Hacen falta porque las dos preguntas que deciden si se sostiene —¿la CPU
degrada a los demás servicios (RNF01, ADR-0009)? ¿queda `MemAvailable` sobre 4 GB
(RNF03)?— **no se pueden responder desde Frigate**, que solo expone su propio proceso.

> La **frescura del respaldo** (ADR-0011) también sale de Thor, que ya vigila los demás respaldos del host. Se activa en el
> Paso 8bis del runbook, tras el primer respaldo correcto.

> **Advertencia de honestidad.** Los umbrales de abajo son los del charter, decididos antes
> de tener datos. Están marcados como *provisionales* hasta el baseline de 72 h del Gate 4;
> ese baseline es el que los confirma o los corrige. Un umbral que se ajusta con datos no es
> un fallo del plan, es el plan.

## SLIs, SLOs y de dónde sale cada número

| SLI | Fuente | SLO | Origen | Estado |
|---|---|---|---|---|
| Latencia de vista en vivo | Cronometrado (T-06/T-07) | ≤2 s en LAN y por WireGuard | Charter, RF04 | Fijo |
| CPU del contenedor de Fenrir | `fenrir_cpu_usage_seconds_total` (HIG-355) | RNF01 | RNF01, T2 | **Provisional** |
| CPU del host | `host:cpu_pct:5m`, media de 24 h | RNF01. Sola no culpa al NVR: el host ya pasa del 50 % a ratos sin Fenrir | RNF01, ADR-0009 | **Provisional** |
| Frames sin analizar | `frigate_skipped_fps` | RNF01 | RNF01, T2 (canario del detector) | **Provisional** |
| Ocupación del media store | `frigate_storage_used_bytes / frigate_storage_total_bytes` | <90 % | Charter, T1 | Fijo |
| Memoria del contenedor Frigate | `fenrir_memory_bytes / fenrir_memory_limit_bytes` | <80 % de su `mem_limit` de 3 GB | RNF03, T7 | Fijo |
| Memoria disponible del host | `yggdrasil_memoria_disponible_bytes` | ≥4 GB con el NVR en marcha | RNF03, T7 | **Provisional** |
| Swap del host | `yggdrasil_swap_usado_bytes` | Sin crecer por el NVR; el host ya usa unos 57 MB sin él. **Aviso**: es swap del host, no atribuido al NVR; atribuir exige `docker stats` | RNF03 | Fijo |
| Grabación por cámara | Edad de `fenrir_ultima_grabacion_timestamp_seconds` | <10 min | RF02 | Fijo |
| Disponibilidad por cámara | `frigate_camera_fps` > 0 y `frigate/available` | ≥99 % mensual | RF01 | **Provisional** |
| Retraso detección → MQTT | Marca de tiempo del evento contra la recepción | <3 s | PRD, RF05 | Fijo |
| Coste de inferencia | `frigate_detector_inference_speed_seconds` | Sin tendencia creciente | ADR-0001 (deuda del detector CPU) | Observar |
| Frescura del respaldo | `yggdrasil_respaldo_ultimo_exito_timestamp_seconds{respaldo="fenrir"}` | <30 h | ADR-0011, T8 | Fijo |
| Salud de los servicios vecinos | Alertas de la plataforma sobre `nidavellir` | Sin degradación contra la línea base previa a Fenrir (HIG-342) | ADR-0009 | **Provisional** |

**Error budget.** Con uso doméstico no hay contrato que respetar, así que el presupuesto se
usa como disparador de decisión, no como castigo: si la disponibilidad de una cámara baja
del 99 % mensual (≈7 h), la causa se investiga antes de añadir cámaras nuevas. Si
se incumple RNF01 se aplican las palancas de ADR-0009 y, si no bastan, se revoca. Y si el host
empieza a swapear por culpa del NVR, el presupuesto se considera agotado de inmediato: degrada a
todos los servicios.

**La métrica que importa de verdad es la última.** Todo lo demás mide el NVR; esa mide el
daño colateral a los demás servicios, que es el riesgo real de haber elegido un host compartido.

## De la señal a la persona

```mermaid
sequenceDiagram
    autonumber
    participant F as Frigate (/api/metrics, MQTT)
    participant R as Recolector y Thor (nidavellir)
    participant P as Prometheus (evalua reglas)
    participant A as Alertmanager
    participant M as Broker MQTT de la plataforma
    participant N as Nornas (Node-RED, notifica)
    participant J as Jeremi (on-call)
    participant D as Bitacora de incidentes

    loop cada 30 s
        R->>F: GET /api/metrics dentro del contenedor
        F-->>R: storage, camera_fps, skipped_fps
        P->>R: GET /fenrir.prom
        R-->>P: series permitidas, cgroup y fenrir_up
    end

    alt condicion cumplida durante todo el for de la regla
        P->>A: alerta en firing con severidad
        A->>N: entrega la alerta
        N->>J: notifica con el resumen de la alerta
        J->>D: abre entrada de incidente
    else pico aislado
        P-->>P: vuelve de pending a inactiva, sin avisar
    end

    F->>M: publish frigate/available (LWT) y frigate/events
    M->>N: entrega los topics suscritos

    Note over N,J: Sin rotacion de on-call: si Jeremi no esta,<br/>el sistema degrada solo y se revisa despues
```

Prometheus evalúa y Alertmanager enruta (ADR-0008); Node-RED ya no sondea métricas, solo entrega
el aviso y consume los eventos MQTT.

El `for:` de cada regla no es un detalle: sin él, un pico de CPU durante un
`apt upgrade` genera una alerta que enseña a ignorar las alertas.

## Puntos de recolección

El `C4Deployment` del sistema vive en `docs/05-deployment/deployment.md` y es único; aquí
solo se anota **dónde se engancha la telemetría** (regla anti-ruido: un objeto, un diagrama).

| Nodo del despliegue | Qué se recolecta | Cómo | Retención de la señal |
|---|---|---|---|
| Contenedor `fenrir-frigate` | Métricas Prometheus | Recolector local que escribe `fenrir.prom`; Thor lo sirve solo al appliance (ADR-0010) | La del TSDB de Prometheus |
| Contenedor `fenrir-frigate` | Eventos y disponibilidad | MQTT `frigate/#` en el broker del appliance, a través de la LAN | Igual que los eventos |
| Contenedor `fenrir-frigate` | Logins fallidos de la UI (A09) | `docker logs fenrir-frigate` | 30 MB por rotación (3×10 MB) |
| `nidavellir` | CPU, memoria, swap y sistemas de ficheros | Thor, una vez por minuto (ADR-0010 §4) | La del TSDB |
| `/srv/fenrir` | Ocupación, desde dos vantajes | `frigate_storage_*` y la métrica de host del disco dedicado. **Si discrepan, algo está montado distinto de lo que la documentación asume** | La del TSDB |
| `/srv/fenrir` | Ocupación | Métrica de storage; `df -h` como respaldo | Manual |

**Cómo se alcanza el 5000 sin publicarlo.** Un recolector en `nidavellir` lo consulta desde
dentro del contenedor y escribe un fichero que Thor sirve solo al appliance (ADR-0010). El 5000 no se
publica en ninguna interfaz.

## Alertas

**Del NVR**, las 9 de `deploy/prometheus/fenrir-rules.yml`:

| Alerta | Condición | Severidad | Traza | Runbook |
|---|---|---|---|---|
| `FenrirCaido` | Responde menos del 70 % de los últimos 10 min (`fenrir_up`): avisa a los 5 min de pararse, y también si se reinicia en bucle. **Con `mem_limit`, un reinicio repetido suele ser OOM del contenedor**: confirmar con `docker inspect fenrir-frigate --format '{{.State.OOMKilled}}'` | **Crítica** | A10, T7 | I-4 |
| `FenrirSinMetricas` | El fichero no llega o lleva más de 3 min sin renovarse | Media | A09 | `systemctl status fenrir-metricas.timer` |
| `CamaraCaida` | `frigate_camera_fps` = 0 durante 5 min | **Crítica** | RF01 | I-1 |
| `CamaraSinGrabar` | Hay imagen, pero ningún segmento nuevo en más de 10 min | **Crítica** | RF02 | I-8 |
| `DiscoNvrAlto` | Ocupación de `/media/frigate` >85 % durante 15 min | Media | T1 | I-2 |
| `DiscoNvrCritico` | Ídem >92 % durante 5 min | **Crítica** | T1 | I-2 |
| `DetectorSaturado` | Más del 1 % sin analizar, de media en 15 min, durante 15 min | Media | T2 | I-3 |
| `CpuNvrAlta` | CPU del contenedor >1,4 núcleos de media en 15 min, durante 15 min | Media | RNF01 | I-3 |
| `FenrirMemoriaAlta` | Memoria del contenedor, sin la caché de ficheros, >80 % de su tope de media en 15 min | Media | RNF03, T7 | I-6 |

**Del host**, 7. Viven y se prueban en la plataforma (`host-alertas.yml` de `higerotech/yggdrasil`); aquí queda el
umbral y su porqué:

| Alerta | Condición | Severidad | Traza | Runbook |
|---|---|---|---|---|
| `HostMemoriaBaja` | `MemAvailable` <4 GiB durante 15 min | Media | RNF03, T7 | I-6 |
| `HostMemoriaCritica` | `MemAvailable` <1,5 GiB durante 5 min | **Crítica** | RNF03, T7 | I-6 |
| `HostSwapEnUso` | Swap >256 MiB durante 15 min | Media | RNF03 | I-6 |
| `HostCpuSobrePresupuesto` | CPU >50 % de media en 24 h, durante 1 h | Media | RNF01 | I-3 |
| `HostCpuSaturada` | CPU >85 % durante 30 min | Media | T2 | I-3 |
| `RaizHostAlta` | Raíz con <15 % libre durante 15 min | Media | T1 | I-2 |
| `RaizHostCritica` | Raíz con <8 % libre durante 5 min | **Crítica** | T1 | I-2 |

**Sin regla en este repositorio**, aunque tienen runbook:

- **Respaldo obsoleto** (I-7): lo avisa la plataforma con `RespaldoAtrasado` (>30 h sin completar, llega al móvil) y
  `RespaldoFallido` (último intento con error, solo en el tablero).
- **Servicios vecinos degradados** (I-5): los vigila la plataforma con sus propias alertas.
- **`frigate/available` distinto de `online`** (I-1; `stopped` es una parada ordenada, `offline` una caída): llega por MQTT, no por Prometheus.

Las reglas se enrutan por el Alertmanager
que ya existe, que ya sabe entregar a una persona. El Gate 5 deja de depender de construir
un notificador. Sigue en pie el criterio: una alerta que solo escribe en un log **no cumple
el Gate 5** — si nadie la ve, no es una alerta.

**Por qué la CPU del host avisa por la media de 24 h.** Es la ventana de RNF01. Con 15 min avisaría sin Fenrir: el host
ya pasa a ratos del 50 %. La alerta de carga se retira, porque repetía lo que dice la de CPU.

**Los umbrales de CPU, memoria y detector son los de RNF01 y RNF03**, sin margen: si una alerta salta a menudo, el requisito
no se cumple o está mal puesto. Se revisan tras dos semanas de datos.

**Por qué el disco avisa al 85 % y no al 90 % del charter.** El umbral nació cuando `/srv` compartía
volumen con la raíz del appliance. Con el disco dedicado de ADR-0009 llenarlo solo para al NVR, y se
conserva porque da margen para reaccionar antes de llegar al 90 %.

## Ciclo de vida de un incidente

```mermaid
stateDiagram-v2
    [*] --> Detectado: la regla cumple su for y dispara
    Detectado --> Triado: Jeremi mira la metrica y el log
    Triado --> Descartado: pico o falso positivo
    Triado --> Mitigando: afecta a grabacion, vivo o servicios vecinos
    Mitigando --> Resuelto: la accion del runbook funciona
    Mitigando --> Escalado: no funciona o afecta a otros servicios
    Escalado --> Resuelto: rollback al ultimo estado bueno
    Resuelto --> PostMortem: fue critico o se repitio
    Descartado --> AjusteUmbral: el umbral generaba ruido
    AjusteUmbral --> [*]
    PostMortem --> NuevoRequisito: abre el ciclo 2
    PostMortem --> [*]
    Resuelto --> [*]
```

`Descartado --> AjusteUmbral` es una transición de primera clase a propósito: en un sistema
de un solo operador, el modo de fallo más probable no es que falle el NVR, es que las
alertas se vuelvan ruido y se dejen de mirar.

## Runbooks de incidente

**I-1 · Cámara caída.** Ping a la IP de la cámara. Si responde: `docker compose restart
fenrir` y revisar el log en busca de errores de RTSP. Si no responde: comprobar la reserva
DHCP en dnsmasq (¿cambió la IP?) y la alimentación. Causa frecuente: la cámara perdió el
Wi-Fi o la app Tapo aplicó una actualización de firmware que reseteó la cuenta local.

**I-2 · Disco casi lleno.** Confirmar con `df -h /srv/fenrir`. Verificar que la purga está
funcionando: `find /srv/fenrir/media/recordings -mtime +5 | head`. Si aparecen
archivos más viejos que la retención, la purga está fallando (revisar el log de Frigate). Si
la purga funciona y aun así se llena, el dimensionado quedó corto: bajar la retención
continua o mover el media store a un disco mayor. **No borrar a mano** salvo emergencia: la
base de datos quedaría desincronizada de los archivos.

**I-3 · Detector saturado o CPU alta.** Primero **atribuir**, que ahora se puede: comparar la
CPU del host (`host:cpu_pct:5m`) con la de Fenrir (`fenrir_cpu_usage_seconds_total`). Si
el host está alto y Frigate no, el NVR es la víctima y no la causa, y tocar `detect.fps` no
arregla nada. Confirmado que es el NVR, palancas en el orden de ADR-0009: (1) `detect.fps`
de 5 a 4; (2) reducir objetos rastreados (quitar `cat`/`dog`, que sirven de poco y cuestan
igual); (3) `cpuset` en el compose para dejar núcleos libres a los demás servicios; (4) si nada
basta, revocar ADR-0009 hacia un mini-PC o un acelerador. Registrar qué palanca se usó: es la
evidencia con la que se decide el ciclo 2.

**I-4 · Contenedor en crash-loop.** `docker compose logs --tail 200 fenrir`. Si es un error
de validación de config, restaurar el backup de `/srv/fenrir/config` y aplicar el flujo del
§9 del runbook. Si empezó tras una subida de versión, hacer rollback al tag anterior — para
eso está pineado.

**I-6 · Presión de memoria.** Primero separar quién la consume: `docker stats --no-stream`
contra `free -h`. Si el contenedor está cerca de sus 3 GB, mirar de dónde sale — el `tmpfs`
cuenta dentro del límite, así que `docker exec fenrir-frigate df -h /tmp/cache` es la comprobación
clave. **Si el tmpfs está lleno, el problema real es el disco, no la memoria**: la caché no
puede drenar al disco y crece hacia su techo (acoplamiento T1→T7); ir al runbook I-2 y volver.
Si el tmpfs está vacío y el RSS sube solo, es una fuga: reiniciar el contenedor recupera el
servicio y anotar el episodio; la tendencia se ve en el historial de `fenrir_memory_bytes`
en Prometheus. Si quien consume es el host y no el NVR, el NVR es
la víctima y no la causa. Lo que **no** hay que hacer es subir el `mem_limit` para que deje
de avisar: ese límite es lo que impide que el OOM killer se lleve otro servicio por delante.

**I-7 · Respaldo obsoleto.** El respaldo lo lanza `nidavellir`: mirar primero
`systemctl status fenrir-respaldo` y `journalctl -u fenrir-respaldo`, que dice el motivo. Las causas probables son que el NAS no responda o no tenga espacio, o que la base no pase
`integrity_check`. Las alertas pendientes se copian solas en el siguiente intento, **pero solo mientras sigan en el
NVR: hay 30 días** desde la más antigua. **Esta alerta es de las que más importan aunque parezca menor**: un respaldo
que dejó de correr en silencio da una red de seguridad que no existe. No silenciarla sin arreglar la causa.

**I-8 · Cámara sin grabar.** Se ve en vivo, pero no se guarda: casi siempre es el almacén. En `nidavellir`,
`timeout 10 df -h /srv/fenrir/media/`: si no responde o da error, falla el montaje (con el almacén temporal, el NFS del
appliance); si está lleno, ir a I-2. Si el almacén está bien, buscar el motivo en `docker logs --tail 200 fenrir-frigate` y
reiniciar el contenedor. Lo que no se grabó no se recupera.

**I-5 · Servicios vecinos degradados (crítica).** Los demás servicios de `nidavellir` mandan sobre
el NVR. `docker compose stop` en el proyecto `fenrir`, confirmar que se recuperan, y solo entonces
investigar. Si parar el NVR lo arregla, se cumple una condición de revocación de ADR-0009. El
enrutamiento de la casa ya no depende de este host: si se degrada, lo atiende la plataforma.

## Hitos y bucle hacia el ciclo 2

```mermaid
timeline
    title Del despliegue al siguiente ciclo
    section Puesta en marcha
        Dia 0 : Cutover y primer arranque : Baseline de CPU y disco
        Dia 6 : Primera purga del continuo : Confirma RF02
    section Estabilizacion
        Dia 15 : Primera purga de alertas : Confirma la retencion completa
        Semana 4 : Umbrales ajustados con datos reales : Se cierra el Gate 5
    section Ciclo 2
        Mes 2 : Tercera camara y 30 dias de eventos : Segun la CPU medida
        Mes 3 : VLAN de camaras y reemplazo de las Blink : Entra al PRD del ciclo 2
```

Según AI-DLC, los hallazgos de esta fase no se quedan aquí: abren el siguiente ciclo de
requisitos actualizando **primero el C4 Context** y propagando hacia abajo. Los candidatos ya
identificados son la tercera cámara (HIG-363), la VLAN de cámaras (mitigación pendiente de T3 y T4)
y el reemplazo de las Blink Mini, hoy en no-scope explícito.
