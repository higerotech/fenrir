# Respaldo cifrado de Fenrir al NAS (ADR-0011)

`fenrir-respaldar.sh` corre cada noche en `nidavellir`, cifra y sube al NAS. La instalación está en el
[Paso 8bis del runbook](../../docs/05-deployment/deployment.md).

| Archivo en el NAS | Contenido | Retención |
|---|---|---|
| `fenrir-config-<UTC>.tar.age` | `config/`, `/srv/apps/fenrir` con su `.env` y una copia consistente de `frigate.db` | 14 copias |
| `fenrir-alertas-<UTC>.tar.age` | Vídeo y capturas de las alertas nuevas, y `alertas.tsv` como índice | 30 días |
| `fenrir-exportados-<UTC>.tar.age` | Exportados nuevos | 180 días |

Cada uno lleva al lado su `.sha256`. Una noche sin alertas ni exportados sube solo la configuración.

## Recuperar una alerta

En un equipo con la clave privada, que **nunca** se copia a `nidavellir` ni al NAS:

```bash
sha256sum -c fenrir-alertas-<UTC>.tar.age.sha256
mkdir copia && age -d -i fenrir-respaldo.key fenrir-alertas-<UTC>.tar.age | tar -x -C copia
```

`copia/alertas.tsv` dice, por cada alerta, la hora en UTC, la cámara, el objeto y sus segmentos en orden. Son MP4
de unos 10 s que se reproducen sueltos.

## Recuperar la configuración

El archivo trae `config/`, que va a `/srv/fenrir/config`, y `despliegue/`, que va a `/srv/apps/fenrir`. Restaurar
con Frigate parado y sin dejar los `frigate.db-wal` y `frigate.db-shm` anteriores: aplicados sobre otra base, la corrompen.

La base restaurada lista también las grabaciones que se perdieron con el disco.

## Pruebas

`bash deploy/backup/prueba.sh` necesita `age` y `sqlite3`. Provoca los fallos que importan: NAS sin montar, colgado o que
corrompe lo escrito, base dañada, vídeo ya purgado y una noche fallida que se recupera en la siguiente.
