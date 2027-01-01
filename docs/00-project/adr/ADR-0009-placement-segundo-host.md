# ADR-0009: Placement — segundo host de la plataforma, con detector por CPU

* **Estado:** accepted — aprobada por Jeremi con la fusión de su PR; condicionada a la prueba
  de carga del Gate 3. Ver §Condición de revocación.
* **Fecha:** 2026-12-27
* **Decisores:** Jeremi
* **Fase AI-DLC:** 02-design
* **Versión:** 1.2.0 (enmiendas: 2026-12-27, disco dedicado y cámaras en la LAN; 2027-01-01, almacén temporal y 4 fps)
* **ID:** ADR-0009
* **Supersede / Superseded-by:** **supersede a ADR-0002**
* **Controles OWASP afectados:** A05 (segmentación de red)
* **Tarea:** HIG-335

## Contexto

ADR-0002 puso el NVR en el appliance de red. Se retiró de ahí el 2026-09-11: Frigate consumía el
33,8 % de la máquina (1,35 núcleos, casi todo del detector), el appliance promediaba un 45,7 % de
CPU con picos del 96,5 %, y aun así entre el 10 y el 11 % de los frames se quedaba sin analizar.
Ese equipo es el router de la casa y el router manda.

No consta que antes se probaran las palancas que ADR-0002 pedía agotar (`detect.fps` a 4,
`cpuset`, menos objetos rastreados). Siguen disponibles y aquí pasan a ser obligatorias antes de
revocar.

Lo que no cambia: el componente necesita estar cerca de las cámaras y el vídeo no sale de casa.
La nube sigue descartada por las mismas razones que en ADR-0002.

La plataforma tiene hoy un segundo host, `nidavellir`, que ADR-0002 no consideró.
Medido el 2026-12-27, solo en lectura:

| Recurso | Medida |
|---|---|
| CPU | Ryzen 3 2200G, 4 núcleos, con AVX2 |
| Uso medio diario, 7 días | Entre el 9 y el 22 %, salvo un día al 41 % incluyendo espera de disco |
| Muestras de 10 min por encima del 50 % | 17 de unas 990; máximo 86,9 % |
| RAM | 9,9 GB disponibles de 13,4 |
| Disco para grabaciones | NVMe de 953 GB con 269 GB libres, compartido con otros datos |
| Salud de los discos | SMART correcto en los dos, sin sectores pendientes ni errores |
| Estabilidad | Al menos 3 cortes bruscos en noviembre, sin causa identificada; ninguno en diciembre |
| Red | Una sola interfaz; no enruta |

## Decisión

1. **Host:** Fenrir se despliega en `nidavellir`.
2. **Detector:** por CPU, sobre el sub-stream. No se compra acelerador, que sigue fuera del
   alcance del charter.
3. **Decodificación:** por la iGPU AMD (VAAPI). **Sin verificar:** el dispositivo de render existe,
   pero falta comprobar que decodifica H.264.
4. **Grabaciones:** en un **disco dedicado de 1 TB**, instalado antes del despliegue (HIG-342). Si el
   disco no está montado, Fenrir no arranca. *Enmienda 2026-12-27:* la versión 1.0.0 usaba el NVMe,
   que está al 72 % y guarda otros datos; los ~105 GB del MVP lo dejaban cerca del 83 %.
5. **Límites del contenedor:** `cpus: 2.0` y `mem_limit: 3g`. Protegen a los demás servicios aunque
   Frigate se desboque. ADR-0002 no ponía tope de CPU.

### Enmienda 2027-01-01 — almacén temporal por red

El disco se retrasa. **Mientras llega**, el vídeo se graba en el SSD del appliance, montado por NFS:

- Un volumen de **500 GB reservados**: Fenrir no puede llenar el SSD ni quitar espacio a otros servicios.
- Solo `nidavellir` puede montarlo. El vídeo cruza la LAN sin cifrar, como ya hace el RTSP de las cámaras.
- `config/` y `frigate.db` se quedan en `nidavellir`: SQLite sobre NFS no es fiable.
- Medido: 100 MB/s de escritura y 117 de lectura, frente a los ~0,4 MB/s que piden las dos cámaras.
- Si el montaje falta, Docker se niega a arrancar Fenrir (comprobado el 2027-01-01).

**Lo que se pierde:** si cae el appliance, Fenrir deja de grabar. **Termina** al instalar el disco (HIG-342): se copia el
vídeo, se monta el disco en `/srv/fenrir` y se retiran el volumen, la exportación y la regla del cortafuegos.

**Palanca 1 aplicada:** con 5 fps, de día quedaba sin analizar el 14 % y el 9 % de los frames y Fenrir usaba 1,76 núcleos.
Con 4 fps, 0 % y ~1 %, con 1,30 núcleos. Medias de 15 min del 2026-12-29, sin grabar; se repite con grabación en HIG-353.

## Presupuesto

| Medida | Límite | Ventana |
|---|---|---|
| CPU del contenedor de Fenrir | ≤ 1,4 núcleos (35 % de la máquina) | Media de 15 min |
| CPU del host | ≤ 50 % | Media de 24 h |
| Frames sin analizar | ≤ 1 % en cada cámara | Media de 15 min |
| RAM disponible del host | ≥ 4 GB | Mínimo en 24 h |

Se separa la CPU del contenedor de la del host a propósito. El host ya supera el 50 % a ratos sin
Fenrir, así que un límite de 15 min sobre el host culparía al NVR de carga ajena. El 0 % de frames
descartados que pedía el plan de pruebas resultó inalcanzable y se sustituye por un umbral medible.

**La cuenta no está ganada de antemano.** Si Frigate gastara aquí lo mismo que en el appliance,
sumaría unos 34 puntos: entre un 43 y un 56 % de media en un día normal. Se espera menos, por ser
un procesador más moderno y con AVX2, pero es una estimación hasta que se mida.

## Alternativas consideradas

| Opción | Pros | Contras | Veredicto |
|---|---|---|---|
| `nidavellir`, detector por CPU | Sin compra; ya vigilado; no es el router | Comparte CPU y disco con otros servicios; cortes de noviembre sin explicar | **Elegida** |
| Mini-PC dedicado | Aísla los fallos y la carga | Compra (~150–250 USD según ADR-0002); otro equipo que mantener | Plan B |
| `nidavellir` con acelerador | Libera casi toda la CPU del detector | Compra; exige enmendar el charter | Plan B |
| Volver al appliance | Sin cambios de diseño | Ya falló, medido, y es el router | Descartada |
| Nube | — | El vídeo sale de casa y consume la subida | Descartada |

## Condición de revocación

Se mide en el Gate 3 (HIG-353). Si se incumple el presupuesto, se aplican en este orden, midiendo
tras cada una: `detect.fps` a 4, menos objetos rastreados y `cpuset`.

**Se revoca esta ADR**, y se pasa al mini-PC o al acelerador, si después de las tres se cumple
cualquiera de estas:

- Se sigue incumpliendo cualquier límite del presupuesto.
- Otro servicio del host se degrada de forma medible y se arregla al parar Fenrir.
- El host vuelve a sufrir cortes bruscos con Fenrir en marcha y se le pueden atribuir.

También se reabre al pasar de 2 cámaras. La tercera se evalúa en HIG-363.

## Consecuencias

- **Positivas:** un fallo del NVR ya no afecta al enrutamiento de la casa. El único gasto es el disco.
- **Negativas:** si cae `nidavellir`, caen a la vez Fenrir y los demás servicios. Instalar
  el disco exige apagar el host una vez.
- **ADR-0007:** *enmienda 2026-12-27:* `nidavellir` alcanza las cámaras directamente por la LAN, sin
  pasar por el appliance. El vídeo se valida en HIG-341.
- **ADR-0008:** el broker y Prometheus están en el otro host. Ya no hay red Docker compartida, y la
  integración se rediseña en ADR-0010 sin publicar el puerto 5000.
- **`deploy/`:** el driver `i965`, el grupo de render y la red externa eran del appliance; adaptados en HIG-339.
- **Threat model:** T2 deja de amenazar al router y pasa a los servicios vecinos; T1 queda
  confinada al disco dedicado. Revisado en HIG-337, junto con el charter, RNF01 y RNF03.
