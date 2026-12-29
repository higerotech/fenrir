# Gate 2 — Implementation

> Adaptación: este proyecto no tiene código propio (COTS configurado). El equivalente a
> "SAST limpio + deps verificadas + 80 % cobertura" es **configuración validada + cadena de
> suministro verificada + historial versionado**. Artefacto: `docs/03-implementation/`.

- [ ] Repositorio git inicializado, `main` como rama principal, primer commit con Gates 0–1
- [ ] `docs/03-implementation/repo-history.md` generado con `scripts/gitgraph_from_log.py`
- [ ] Validación de config (equivale a SAST):
  - [ ] `docker compose config` sin errores
  - [ ] `config.yml` parsea y Frigate arranca sin `config validation error` en el log
  - [x] `version:` del config coincide con `CURRENT_CONFIG_VERSION` del tag desplegado
- [ ] Cadena de suministro (A03, equivale a deps verificadas):
  - [x] Digest SHA256 de `frigate:0.18.4` anotado en el repo (el broker ya no es nuestro:
        lo gobierna el proyecto de la plataforma, ADR-0008)
  - [x] Escaneo de imagen (`trivy image` o `docker scout cves`) revisado; CVEs críticos triados
  - [x] Release notes de 0.18.0 a 0.18.4 leídas (cambios de schema respecto al config)
- [ ] Secretos (A02): escaneo del repo (`gitleaks detect`) limpio; `.env` ignorado
- [x] **HITL**: Jeremi acepta los CVEs residuales de la imagen (al fusionar el PR de HIG-340)

Al aprobar: cortar el siguiente MINOR (previsto `0.6.0`).

> El número no se fija de antemano. `0.3.0` se consumió el 2026-09-08 con el presupuesto de
> memoria, `0.4.0` el 2026-09-09 con la integración en la plataforma del host y `0.5.0` el
> 2026-12-28 con el cambio de nombre y de host: tres cambios entre gates. Reservar un número
> fijo asumía que entre gates no se publica nada, y ya van tres veces que resulta falso.
