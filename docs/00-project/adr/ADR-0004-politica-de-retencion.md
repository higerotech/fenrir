# ADR-0004: Política de retención 5 días continuo / 30 días eventos

* **Estado:** accepted
* **Fecha:** 2026-08-30
* **Decisores:** Jeremi
* **Fase AI-DLC:** 02-design
* **Versión:** 1.3.0 (enmiendas: 2026-09-08, capacidad medida; 2026-12-27, crecimiento medido; 2027-01-01, eventos a 30 días)
* **ID:** ADR-0004
* **Supersede / Superseded-by:** —
* **Controles OWASP afectados:** A02 (disponibilidad por agotamiento de disco), A04 (minimización de datos)

## Contexto
La retención es la decisión que gobierna a la vez el requisito RF02, la amenaza mejor
puntuada del threat model (T1, score 7.6: la grabación llena el HDD y degrada el router) y
la minimización de datos de la clasificación (el video es Confidencial y no cifrado en
reposo: guardar menos es guardar mejor). Era el HITL abierto del Gate 1.

Dimensionado: 2 cámaras en continuo ocupan **~14 GB/día**, medido el 2026-09-09. La estimación
inicial, de ~2 Mbps por cámara, era el triple; la enmienda del 2026-12-27 lo recoge.

## Decisión
Retención escalonada por valor de la grabación, no uniforme:

| Clase | Días | Coste estimado |
|---|---|---|
| Continuo (`record.continuous.days`) | 5 | ~185 GB |
| Alertas — person, car (`record.alerts.retain`) | 30 | Solo los segmentos con evento |
| Detecciones — cat, dog (`record.detections.retain`) | 30 | Marginal |
| Snapshots (`snapshots.retain.default`) | 30 | Marginal |

### Enmienda 2026-09-08 — de 3 a 5 días

La versión 1.0.0 fijó 3 días y se aceptó **condicionada a ≥200 GB libres**, sin conocer la
capacidad real. Medida: **422 GB disponibles**, holgura ×2,1 sobre la condición. El techo
operativo es el watermark del 90 % de T1, o sea **380 GB**. Los tamaños de esta tabla son los
estimados ese día, no los medidos después:

| Continuo | GB | + alertas 14 d (~35) | % del techo |
|---|---|---|---|
| 3 d | 130 | 165 | 43 % |
| **5 d (elegido)** | **216** | **251** | **66 %** |
| 7 d | 302 | 337 | 89 % |
| 9 d | 389 | 424 | no cabe |

Se elige 5 días y no 7 por dos razones. La primera es margen: el crecimiento real todavía no
está medido —el dimensionado de 43,2 GB/día es una estimación— y apurar al 89 % del techo
antes de tener el dato de 24 h deja sin colchón para la desviación. La segunda es que **la
capacidad no es el único criterio**: el video es Confidencial y no está cifrado en reposo,
así que retener menos sigue siendo un control de minimización, no una limitación que haya
que superar porque ahora cabe. 5 días cubren un fin de semana largo, que era el caso de uso
que motivaba subir.

Si el crecimiento medido a 24 h se confirma por debajo de lo estimado, subir a 7 días es un
cambio de una línea y esta ADR se vuelve a enmendar.

### Enmienda 2026-12-27 — crecimiento medido

El 2026-09-09 se midieron **4,2 GB en 7 h 09 min** con las dos cámaras en continuo, unos
**14 GB/día**: un 67 % menos de lo estimado. Supera el 25 % de desvío que obliga a revisar
esta ADR, y la revisión concluye:

- **Se mantienen 5 días.** El espacio ya no limita, pero la segunda razón de la enmienda
  anterior sigue en pie: retener menos video Confidencial sin cifrar es un control.
- El continuo ocupa ~70 GB. Subir a 7 días serían ~98 GB y sigue siendo un cambio de una línea.
- Con el disco dedicado de 1 TB (ADR-0009), continuo y alertas (~105 GB) ocupan en torno al 11 %.
- Es una extrapolación de 7 horas, no de 24. Las alertas (~35 GB) siguen sin medir. El dato de
  24 h se toma en el próximo despliegue.

### Enmienda 2027-01-01 — eventos a 30 días

Jeremi decide **5 días de continuo y 30 de eventos**. Medido en `nidavellir` con las dos cámaras:

- **Continuo:** 1,70 Mbps por cámara, ~18,4 GB al día. Es más del doble de lo medido en septiembre, y sale de una muestra
  de 1 minuto y de día: se confirma con 24 h de grabación.
- **Eventos:** ~1,3 GB al día entre las dos, según tres días de detecciones.

| Continuo + 30 días de eventos | 2 cámaras | 3 cámaras (supuesto: la tercera gasta como la que más) |
|---|---|---|
| **5 días (elegido)** | **~215 GB** | **~335 GB** |
| 7 días | ~285 GB | ~440 GB |
| 14 días | ~535 GB | ~810 GB |

El coste es conservar 30 días de vídeo Confidencial de eventos en vez de 14. El continuo no sube, por la misma razón de
minimización que en las enmiendas anteriores.

La clasificación en alertas y detecciones se declara de forma explícita en `review:` aunque
coincida con el default de Frigate, para que la retención sea trazable desde el config sin
tener que conocer los defaults del producto.

## Alternativas consideradas
| Opción | Pros | Contras | Riesgo |
|---|---|---|---|
| 5 d continuo / 14 d alertas | Cubre un fin de semana largo con margen; el incidente que importa sobrevive dos semanas | Un hecho descubierto pasada la semana pierde su contexto continuo | **Elegido (v1.1)** |
| 3 d continuo / 14 d alertas | Mínimo de datos retenidos | Un fin de semana largo se sale del continuo por poco | Aceptado en v1.0, superado por la capacidad real |
| 7 d continuo / 30 d alertas | Más margen para descubrir algo tarde | 89 % del techo sin tener medido el crecimiento real; y más video Confidencial retenido | Diferido hasta el dato de 24 h |
| 1 d continuo / 30 d alertas | Mínimo consumo de disco | Sin contexto continuo alrededor del evento: se ve el qué, no el antes | Pierde valor probatorio |
| Solo eventos, sin continuo | Consumo mínimo | Lo que el detector no marca no existió nunca; ningún DVR real funciona así | Incumple RF02 |

## Consecuencias
- Positivas: T1 acotado por diseño y no por vigilancia; menos video Confidencial retenido, lo
  que reduce el impacto de un robo del disco (riesgo aceptado en la clasificación de datos).
- Negativas / deuda: un incidente descubierto pasado el día 5 conserva el clip pero pierde el
  metraje continuo de alrededor. Es el precio explícito de no llenar el disco del router.
- Condición de revisión: si el crecimiento real medido a 24 h se desvía más de un 25 % del
  estimado, o si el disco pasa del 90 %, esta ADR se revisa antes de añadir la tercera cámara.
- El respaldo al NAS (ADR-0011) **no** amplía esta retención: son cosas distintas. Frigate no
  tiene almacenamiento por niveles —su retención purga, no migra— así que lo que sale de esta
  ventana se borra del NVR, y lo que el NAS conserve vive fuera de su índice.
- Verificación: T-14 y T-15 del plan de pruebas — la purga no se da por hecha, se observa el
  día 6 y el día 15.
