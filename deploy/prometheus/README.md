# Observabilidad del NVR (ADR-0008)

> **No instalada desde el 2026-09-11.** Se retiró de la plataforma junto con el despliegue (ver
> `CHANGELOG.md`). Estos ficheros siguen siendo la especificación para el próximo.

Estos ficheros son la **especificación** de la observabilidad del NVR. Se instalan en el
proyecto que gobierna Prometheus, no en este repositorio.

Viven aquí a propósito: si la observabilidad del NVR solo existiera en el otro proyecto, un
cambio en las alertas quedaría fuera del alcance de este, y los umbrales dejarían de estar
trazados a los requisitos que los justifican.

| Fichero | Qué es | Dónde se instala |
|---|---|---|
| `fenrir-job.yml` | Scrape de `fenrir:5000` por la red Docker compartida | Bloque `scrape_configs` del `prometheus.yml` |
| `fenrir-rules.yml` | 7 alertas del NVR | Directorio de reglas, como `rules/fenrir-alertas.yml` |

## El dashboard vive en la plataforma, no aqui

Los paneles de Fenrir los gobierna `higerotech/yggdrasil`. **Hoy no existen alli**: se retiraron
con el despliegue. El JSON (uid `fenrir-nvr`, 14 paneles) se recupera de su historial de git, en el
commit `f11fae8`: `deploy/grafana/dashboards/fenrir/fenrir-nvr.json`. Al contrario que las reglas, el dashboard **no** se duplica aqui: Grafana lo
gobierna la plataforma y un JSON de 14 paneles mantenido en dos sitios se desincroniza
el primer dia.

Lo que si sigue viviendo aqui es **el umbral y su porque**. Los paneles dibujaban los
mismos numeros que las alertas de este directorio, para que panel y alerta no puedan
contradecirse: 50 % de CPU (presupuesto RNF01) y 70 % (CpuNvrAlta), 47 % de memoria
(donde el appliance baja de los 4 GB de RNF03), 80 % por proceso (FenrirMemoriaAlta) y
0,5 fps de media en 10 min (DetectorSaturado). Si cambia un umbral aqui, hay que
cambiarlo alli al reinstalarlos.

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

Se hace en HIG-355, con el recolector de ADR-0010: `fenrir-job.yml` todavía apunta a `fenrir:5000`, que desde el
appliance ya no se alcanza. Validar con `promtool` **antes** de recargar Prometheus.

## Redundancia deliberada en el disco

`DiscoNvrAlto` mira el disco dedicado desde Frigate y Thor lo mira desde el host. **Si discrepan, algo está montado
distinto de lo que la documentación asume.** `RaizHostAlta` vigila otro disco: la raíz, donde viven los demás servicios.

## Nombres

Los jobs de la plataforma siguen nomenclatura nórdica. El NVR es **`fenrir`**, el lobo encadenado: vigila, y el diseño
entero consiste en tenerlo atado, sin salida a internet, sin audio y con la API sin autenticar fuera de toda interfaz.
Renombrarlo exige ajustar las reglas que lo referencian.
