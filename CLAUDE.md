# CLAUDE.md — Stratum-Nextcloud Guidelines & Architecture Directives

> **«Aislamiento por diseño, no por disciplina»** — *(“Isolation by design, not by discipline”)*

## Repository Overview
`stratum-nextcloud` packages an enterprise-grade, hardened **Nextcloud 31 (`31-apache`)** collaboration suite for **Stratum v3.0.0**. It operates as an isolated **Consumer Workload (Tier 3)**.

## Architectural Constraints
1. **Honest 4-Scenario Explicit Profiles (Zero Unprofiled Services):**
   - `multi-org`: `app-multi-org`, `cron-multi-org`, `push-multi-org` attached to `stratum_${TENANT_ORG}_internal` (`external: true`), consuming PostgreSQL 16 via `stratum-database-nginx:5432` and organization Valkey 8.1 ACL at `valkey:6379`.
   - `multi-org-dedicated`: Only `app` is dual-homed (`tenant_network` + `app_internal`); `cron`, `push`, `postgres`, `valkey` live exclusively in `app_internal` (`internal: true`).
   - `unique-org-dedicated`: Only `app` is dual-homed (`stratum_applications` with alias `app-${APP_PROJECT:-nextcloud}` + `app_internal`); `cron`, `push`, `postgres`, `valkey` live exclusively in `app_internal` (`internal: true`). Standard `unique-org` without dedicated Valkey is omitted because Nextcloud requires Valkey and engines never attach to `stratum_applications`.
   - `standalone`: `cron`, `push`, `postgres`, `valkey` confined to `app_internal` (`internal: true`); `app-standalone` bridges `standalone_local` (`enable_icc: "false"`) + `app_internal` and binds strictly `127.0.0.1:${APP_LOCAL_PORT:-8080}:80`.
   - `docker-compose.outbound.yml` (optional, OFF by default): attaches ONLY `app-*` to `stratum_outbound`.
2. **Zero Public Ports & Network Rules:**
   - Never bind `0.0.0.0` or `::`. Never attach any service directly to `stratum_dmz`.
   - Never combine `external: true` and `internal: true` on any network declaration.
   - Internal `/push` WebSockets in `dedicated` and `standalone` are proxied by Apache (`stratum-push-proxy.conf`, `ENABLE_INTERNAL_PUSH_PROXY=true`) to `http://push:7867/` and `ws://push:7867/ws` over `app_internal`.
3. **Zero Runtime Egress & Hardening:**
   - `previewgenerator` (`v5.9.0`), `notify_push` (`v1.4.2`), and static Cloudflare CIDR files are packaged at build time in `Dockerfile`; `scripts/init-nextcloud.sh` uses `occ app:enable` (never `app:install`) and `FETCH_CLOUDFLARE_IPS=false` by default.
   - All services enforce `no-new-privileges: true` and `cap_drop: [ALL]`. `push` runs as `33:33` (`read_only: true`); `valkey` (`8.1-alpine`) runs as `999:1000` (`read_only: true`, `--aclfile /tmp/users.acl`, `REDISCLI_AUTH`); `postgres` (`16-alpine`) runs `scram-sha-256` + `read_only: true`.
   - Never use `:latest` image tags anywhere.

## Validation Commands
```bash
cp .env.example .env
for p in multi-org multi-org-dedicated unique-org-dedicated standalone; do
  docker compose --env-file .env --profile "$p" config --quiet
done
docker compose --env-file .env -f docker-compose.yml -f docker-compose.outbound.yml --profile unique-org-dedicated config --quiet
bash -n scripts/init-nextcloud.sh
bash -n scripts/stratum-entrypoint.sh
```

## Attribution & Legal
- **Author & Platform Architecture:** Sandra Gabriela Puerto Torres (SGPT) / Isora Cloud Group
- **Implementation:** Google Antigravity AI (v1 synthesis with DeepSeek)
- **License:** Apache License, Version 2.0 (Apache-2.0)
- **Third-Party Legal Notice:** Nextcloud Server, `previewgenerator`, and `notify_push` are licensed under **AGPL-3.0** by Nextcloud GmbH (see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)).
- **Version:** `3.0.0`
