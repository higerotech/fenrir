# Observabilidad del NVR (ADR-0008)

Estos ficheros son la **especificación** de la observabilidad del NVR. Se instalan en el
proyecto que gobierna Prometheus, no en este repositorio.

Viven aquí a propósito: si la observabilidad del NVR solo existiera en el otro proyecto, un
cambio en las alertas quedaría fuera del alcance de este, y los umbrales dejarían de estar
trazados a los requisitos que los justifican.

| Fichero | Qué es | Dónde se instala |
|---|---|---|
| `fenrir-job.yml` | Lectura de `fenrir.prom`, que escribe `deploy/metricas/` y sirve Thor | Bloque `scrape_configs` del `prometheus.yml` |
| `fenrir-rules.yml` | 9 alertas del NVR | Directorio de reglas, como `rules/fenrir-alertas.yml` |
| `fenrir-rules.test.yml` | Sus pruebas, con `promtool test rules` | En ningún sitio: corren en el CI de este repositorio |

## El dashboard vive en la plataforma, no aqui

El panel «Fenrir · cámaras» está en `higerotech/yggdrasil`: `deploy/grafana/dashboards/fenrir-nvr.json`. No se duplica aquí:
mantenido en dos sitios se desincroniza el primer día. Dibuja los mismos umbrales que las alertas de este directorio: si
cambia uno aquí, hay que cambiarlo allí.

## Las anotaciones van en castellano por una razon

`resumen` y `descripcion`, no `summary`. Las alertas llegan a Alertmanager y de ahi al flujo
de Nornas (Node-RED), cuyo nodo *Alertmanager -> estados MQTT* hace, para toda alerta que no
lleve etiqueta `wan` —que son todas las nuestras—:

```js
if (firing) aviso(`Heimdall: ${nombre}`, an.resumen || "");
```

Con `summary` la notificacion llega con el cuerpo **vacio**. No falla, no avisa de nada: el
peor modo. Verificado leyendo el flujo el 2026-09-09, antes de instalar el job.

Arista conocida: el titulo del aviso dira `Heimdall: FenrirCaido`, porque el prefijo esta fijo
en esa funcion. Cambiarlo es tocar el flujo de la plataforma, no estas reglas.

## Las métricas de host no están aquí

CPU, memoria, swap y raíz de `nidavellir` las publica Thor, el recolector de la plataforma, y sus 7 alertas viven en
`higerotech/yggdrasil` (`host-alertas.yml`). La especificación de `node_exporter` se retiró sin llegar a desplegarse
(ADR-0010 §4). Los umbrales y su porqué siguen en `docs/06-monitoring/observability.md`.

## Instalación

Paso 8ter del [runbook](../../docs/05-deployment/deployment.md). Validar con `promtool` antes de copiar las reglas a la plataforma.

## Redundancia deliberada en el disco

`DiscoNvrAlto` mira el disco dedicado desde Frigate y Thor lo mira desde el host. **Si discrepan, algo está montado
distinto de lo que la documentación asume.** `RaizHostAlta` vigila otro disco: la raíz, donde viven los demás servicios.

## Nombres

Los jobs de la plataforma siguen nomenclatura nórdica. El NVR es **`fenrir`**, el lobo encadenado: vigila, y el diseño
entero consiste en tenerlo atado, sin salida a internet, sin audio y con la API sin autenticar fuera de toda interfaz.
Renombrarlo exige ajustar las reglas que lo referencian.
