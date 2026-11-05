# CLAUDE.md — Stratum-Nextcloud Guidelines & Architecture Directives

> **«Aislamiento por diseño, no por disciplina»** — *(“Isolation by design, not by discipline”)*

## Repository Overview
`stratum-nextcloud` packages an enterprise-grade, hardened **Nextcloud** collaboration suite for the **Stratum Sovereign Multi-Tenant Architecture**. It operates as an isolated **Consumer Workload (Tier 3)**.

## Architectural Constraints
1. **Network Boundary:**
   - Attached strictly to `stratum_${TENANT_ORG}_internal`.
   - Never exposes host ports; ingress is terminated at the organization Nginx router (`stratum-org`).
2. **Persistence & In-Memory Layer:**
   - **Production Mode:**
     * PostgreSQL: Relational persistence consumed via split-horizon proxy at `stratum-database-nginx:5432`.
     * Redis: In-memory cache & locking consumed via `stratum-org-${TENANT_ORG}-redis:6379`.
   - **Standalone Mode (`--profile standalone`):**
     * Emulates persistence locally using dedicated PostgreSQL 16 and Redis 7 containers.
3. **Hardening & Performance:**
   - Decoupled `cron` service running `/cron.sh` avoiding AJAX/Webcron latency.
   - Dedicated `push` service executing the Rust `notify_push` binary for instant WebSockets events.
   - Dynamic Cloudflare & Docker IP proxy trust established at boot via `scripts/init-nextcloud.sh`.
   - `tmpfs` on `/tmp` for volatile operations.
   - Security constraints: `no-new-privileges: true`, minimal POSIX capabilities, and strict resource quotas.

## Validation Commands
```bash
# Validate Docker Compose configuration:
cp .env.example .env
docker compose config --quiet

# Build hardened Nextcloud image:
docker compose build app

# Start in production mode (requires stratum-org & stratum-core):
docker compose up -d

# Start in standalone mode (local development / testing):
docker compose --profile standalone up -d

# Check container health and status:
docker compose ps
docker compose logs -f app
```

## Attribution & Legal
- **Author & Platform Architecture:** Sandra Gabriela Puerto Torres / Isora Cloud Group
- **License:** Apache License, Version 2.0 (Apache-2.0)
- **Safe Harbor Notice:** Nextcloud Server is open-source software licensed under AGPL-3.0 by Nextcloud GmbH. Packaging, orchestration, and configuration are licensed under Apache-2.0.
- **Version:** 2.4.0
