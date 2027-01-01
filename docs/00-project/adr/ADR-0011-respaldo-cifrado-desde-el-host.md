# ADR-0011: Respaldo cifrado al NAS, enviado desde el host e incluyendo el vídeo de las alertas

* **Estado:** accepted
* **Fecha:** 2026-12-28
* **Decisores:** Jeremi
* **Fase AI-DLC:** 02-design
* **Versión:** 1.2.0 (2026-12-28: la vigilancia la hace Thor, no HIG-355; 2027-01-01: dos directorios temporales)
* **ID:** ADR-0011
* **Supersede / Superseded-by:** Supersede a ADR-0006
* **Controles OWASP afectados:** A01 (acceso a la copia), A02 (cifrado en reposo), A08 (integridad de la copia)

## Contexto

ADR-0006 proponía que el NAS tirase de los datos por SSH. Nunca se montó, y al retirar Fenrir en septiembre se
perdieron las grabaciones sin copia. Al revisarlo para el host nuevo, tres de sus premisas no se sostienen:

1. **Copiaba la carpeta equivocada.** Daba por hecho que `media/clips/` contiene el vídeo de las alertas. En Frigate
   0.18.4 guarda capturas, miniaturas y vistas previas. El vídeo está en `media/recordings/`, en segmentos cortos
   mezclados con el continuo, y solo la base de datos sabe cuáles pertenecen a una alerta.
2. **El host ya no es el router.** El motivo principal para no enviar por NFS era no meter ese cliente en la máquina que
   enruta. `nidavellir` no enruta, y ya monta el NAS y envía ahí los respaldos de otros servicios.
3. **Los permisos del NAS no bastan para vídeo Confidencial.** NFSv3 no autentica al cliente de verdad. La protección
   tiene que ir en el propio archivo.

El NAS tenía 590 GB libres el 2026-12-28 y pierde unos 0,13 GB al día.

## Decisión

**Cada noche, `nidavellir` cifra y envía al NAS la configuración, los exportados y el vídeo de las alertas.** Lo hace un
timer de systemd, como los demás respaldos del host.

| Qué | Cómo se elige | Tamaño | Retención en el NAS |
|---|---|---|---|
| `config/`, `.env` y copia de `frigate.db` | Completo cada noche | MB | 14 copias |
| Vídeo de las alertas | Segmentos de `recordings/` que se solapan con una alerta terminada desde la última copia, más los 5 s de margen que Frigate guarda antes y después | ~35 GB cada 14 días, **sin medir** | 30 días |
| Capturas y miniaturas de esas alertas | Las de los mismos eventos | Marginal | 30 días |
| Exportados | Los terminados desde la última copia | Variable | 180 días |

**El continuo no se copia**, y las detecciones que no son alerta (gato, perro) tampoco.

```mermaid
sequenceDiagram
    participant T as Timer nocturno (nidavellir)
    participant F as Disco de Fenrir
    participant N as NAS
    T->>F: Copia consistente de frigate.db + integrity_check
    T->>F: Consulta en la copia los segmentos de las alertas nuevas
    T->>N: Archivo cifrado con age, con nombre temporal
    T->>N: Relee el archivo y compara la suma sha256
    alt Coincide
        T->>N: Renombra y borra lo que pasa de su retención
        T->>T: Anota el éxito y qué alertas copió
    else No coincide o el NAS no responde
        T->>T: Falla sin borrar nada, y la noche siguiente reintenta lo mismo
    end
```

### Reglas que la implementación debe cumplir

- **Cifrado con `age` antes de salir del host.** `nidavellir` solo tiene la clave pública. La privada la guarda Jeremi
  fuera de los hosts y del NAS, con una segunda copia: **si se pierde, ningún respaldo se puede abrir**.
- **La base se copia con `sqlite3 .backup`**, no con `cp` ni `rsync`: sobre una base en uso pueden dejar un fichero roto.
- **Frigate no depende del NAS.** Ninguna ruta de Frigate está en el NAS, y el script corre aparte, con prioridad baja y
  tiempo máximo. Un NAS colgado bloquea el respaldo, nunca la grabación.
- **Lo copiado se recuerda por el identificador de cada alerta, y solo si la copia se verificó.** Una noche fallida se recupera en la siguiente mientras el
  vídeo siga en el NVR, es decir, hasta 30 días.
- **Dos directorios temporales** (2027-01-01). Los vídeos se enlazan en `media/.respaldo`, porque un enlace no cruza de un
  sistema de ficheros a otro y `media/` puede ser un NFS. La configuración y sus credenciales se preparan en el disco del
  host y nunca en `media/`, por donde viajarían en claro.
- **La retención se decide por la fecha del nombre**, no por la del fichero, que la pone el reloj del NAS.
- **El último éxito se anota en `nidavellir`** con el formato que Thor ya lee de los demás respaldos. Más de 30 h sin éxito
  dispara la alerta que la plataforma ya tiene.

## Alternativas consideradas

| Opción | Pros | Contras | Riesgo de seguridad |
|---|---|---|---|
| **Envío cifrado con el vídeo de las alertas (elegida)** | Conserva lo que se querría tener tras un incidente. Mismo patrón que los demás respaldos del host | Hay que consultar la base para elegir segmentos; ~75 GB en el NAS a 30 días, sin medir | Bajo: el NAS solo ve archivos cifrados |
| Envío cifrado sin alertas | Pocos MB y un script más simple | Si muere el disco se pierde toda alerta que nadie exportó | Bajo |
| El NAS tira por SSH (ADR-0006) | El host no necesita el NAS montado | Abre acceso SSH del NAS al host; no está comprobado que el NAS pueda programar la tarea; el vídeo queda en claro en el NAS | Medio |
| Copiar `recordings/` entero | No hay que elegir segmentos | ~14 GB al día y duplica todo el vídeo Confidencial | Medio |
| No hacer nada | Cero trabajo | La muerte del disco vuelve a borrar todo | — |

## Consecuencias

- Positivas: la muerte del disco deja de borrar las alertas. Se pierden, como mucho, las posteriores a la última copia y
  el continuo.
- **Límite conocido:** el NAS está en la misma casa. Esto no cubre un robo o un incendio que se lleve los dos equipos.
- **Amplía la vida del vídeo:** una alerta dura 30 días en el NVR y otros tantos en el NAS desde que se copia, y lo que se borra a mano en Frigate sigue
  en la copia hasta que caduca. Es el precio de tener respaldo, y por eso va cifrado y con caducidad.
- La copia no se ve en la interfaz de Frigate: recuperar una alerta es descifrar un archivo y abrir los vídeos.
- **Condición de revisión:** si las alertas de 30 días pasan de 150 GB, o el NAS baja de 200 GB libres, se recorta su
  retención. El tamaño real se anota con HIG-354.
- Impacto en el threat model: T8 baja de 4.8 a 3.6.
- Implementación y verificación: HIG-349, con T-19 (restauración real), T-20 (NAS apagado) y S-10 (la copia no se abre sin
  la clave privada).
