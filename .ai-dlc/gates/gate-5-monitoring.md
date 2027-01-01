# Gate 5 — Monitoring

> Artefacto: `docs/06-monitoring/observability.md`.
>
> El recolector corre en `nidavellir` desde el 2027-01-01 (HIG-355). El job, las alertas y el panel llegan con la release de
> Yggdrasil; falta ver una alerta real en el móvil.

- [ ] SLIs/SLOs definidos con su fuente de medida (CPU del host, % de disco, uptime por cámara,
      latencia de vivo, retraso evento→MQTT) y error budget
- [ ] Watchdog de disponibilidad: Node-RED suscrito a `frigate/available`; alerta si `offline`
- [ ] Alertas de disco al 85 % y al 92 % en `/srv/fenrir` (T1) con destino real (no solo un log)
- [ ] Alertas de CPU y de frames sin analizar ajustadas a RNF01 (T2), condición de revocación de ADR-0009
- [ ] Alertas de memoria (T7): `MemAvailable` del host <1,5 GB y Frigate >80 % de su límite
- [ ] Métricas de `nidavellir` (HIG-345) y del contenedor (HIG-355) recogidas: sin ellas RNF01 y RNF03 no se
      pueden verificar y ADR-0009 se queda sin condición de revocación medible
- [ ] Logging de seguridad (A09): logins fallidos de la UI de Frigate revisables
- [ ] `sequenceDiagram` señal→alerta→on-call y `stateDiagram-v2` del ciclo de incidente
- [ ] Proceso de incidentes escrito: cámara caída, disco lleno, contenedor en crash-loop,
      servicios vecinos degradados
- [ ] `timeline` de hitos del ciclo y hallazgos que abren el ciclo 2 (bucle 06 → 01)
- [ ] **HITL**: Jeremi valida los umbrales de alerta tras 2 semanas de datos reales

Al aprobar: cortar el siguiente MINOR tras 1.0.0 y abrir ciclo 2 (acelerador, VLAN de cámaras, reemplazo de Blink).
