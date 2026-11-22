# Step-by-Step Operations and Deployment Manual — Stratum-Nextcloud
### Stratum Sovereign Multi-Tenant Architecture — Isolation-by-Design Tooling Suite

> **"Isolation by design, not by discipline."**
>
> *Stratum is a reference architecture and container engineering toolkit built to operate multiple organizations or single-organization applications on shared infrastructure with Linux network namespace isolation and an unattended control plane.*

**Component:** Enterprise Collaboration & WebDAV Workload (Nextcloud 31 — Tier 3)  
**Revision:** `3.0.0`  
**License:** Apache License, Version 2.0 (Apache-2.0) — see [THIRD-PARTY-NOTICES.md](../THIRD-PARTY-NOTICES.md) for AGPL-3.0 notices  
**Copyright:** Sandra Gabriela Puerto Torres (SGPT) / Isora Cloud Group  
**Contact & Support:** `contact@isora.com.co` | [https://stratum.isora.com.co](https://stratum.isora.com.co)

---

## 1. Supported Scenarios & Architectural Role

`stratum-nextcloud` implements **4 explicit Docker Compose profiles** (never run without `--profile` or `COMPOSE_PROFILES`, and never combine conflicting profiles):

1. **`multi-org`:** Multi-tenant organization island. `app-multi-org`, `cron-multi-org`, and `push-multi-org` join `stratum_${TENANT_ORG}_internal`, consuming central PostgreSQL 16 via `stratum-database-nginx:5432` and the organization's Valkey 8.1 ACL (`valkey:6379`).
2. **`multi-org-dedicated`:** Same organization ingress, except `cron`, `push`, private `postgres` (`scram-sha-256`), and private `valkey` 8.1 ACL are confined inside `app_internal` (`internal: true`). **Only `app`** is dual-homed (`tenant_network` + `app_internal`) and proxies `/push` internally to `push:7867`.
3. **`unique-org-dedicated`:** Single-organization (`stratum-core/gateway --profile unique-org`) deployment. **Only `app`** connects to `stratum_applications` (alias `app-${APP_PROJECT:-nextcloud}`) and `app_internal` (`internal: true`); Apache proxies `/push` internally to `push:7867` so `push` never joins `stratum_applications`. *(Standard `unique-org` without dedicated Valkey is omitted because Nextcloud requires Valkey and engines never attach to `stratum_applications`.)*
4. **`standalone`:** Local development/staging without `stratum-core` or `stratum-org`. `cron`, `push`, `postgres`, and `valkey` run exclusively in `app_internal` (`internal: true`), while `app-standalone` binds strictly to `127.0.0.1:${APP_LOCAL_PORT:-8080}:80`.

*Optional Override:* `docker-compose.outbound.yml` (off by default) attaches **only `app-*`** to `stratum_outbound` when App Store downloads, external SMTP, or Federation are explicitly authorized.

---

## 2. Step 1: Provision Credentials & Database

### Scenario `multi-org` (Central Database via `stratum-cli`)
```bash
stratum db create <TENANT_ORG> nextcloud -e postgres
```
`stratum-cli` provisions least-privilege role `<TENANT_ORG>_nextcloud` with `scram-sha-256` and `REVOKE ALL FROM PUBLIC`.

### Scenarios `multi-org-dedicated`, `unique-org-dedicated`, `standalone`
Generate strong passwords (`stratum secret -q`) for `DB_PASSWORD`, `CACHE_PASSWORD`, and `NC_ADMIN_PASSWORD`. The private `postgres` (`scram-sha-256`) and `valkey` (`8.1-alpine` ACL) containers inside `app_internal` initialize automatically on first boot.

---

## 3. Step 2: Configure `.env`

```bash
cp .env.example .env
chmod 600 .env
nano .env
```

Key fields to verify:
* `APP_PROJECT=nextcloud` (produces alias `app-nextcloud` in `unique-org-dedicated`)
* `TENANT_ORG=acme` (required for `multi-org*`; sets `stratum_acme_internal`)
* `NC_DOMAIN=cloud.example.com`
* `DB_NAME=acme_nextcloud` / `DB_USER=acme_nextcloud` / `DB_PASSWORD=<strong-secret>`
* `CACHE_HOST=valkey` / `CACHE_PASSWORD=<strong-secret>`
* `FETCH_CLOUDFLARE_IPS=false` (offline static Cloudflare CIDRs bundled in image)

*(Note: When migrating an existing `multi-org` deployment from Redis 7 to Valkey 8.1, drain/flush active queues and locks before swapping containers.)*

---

## 4. Step 3: Build & Launch by Scenario

First build the hardened Nextcloud 31 image (pre-packages `previewgenerator` `5.9.0` & `notify_push` `1.4.2` at build time):

```bash
docker compose --env-file .env --profile multi-org build app-multi-org
```

Then start **exactly one** scenario profile:

```bash
# Option A: Multi-Org
docker compose --env-file .env --profile multi-org up -d

# Option B: Multi-Org Dedicated
docker compose --env-file .env --profile multi-org-dedicated up -d

# Option C: Unique-Org Dedicated
docker compose --env-file .env --profile unique-org-dedicated up -d

# Option D: Standalone Local Development (http://127.0.0.1:8080)
docker compose --env-file .env --profile standalone up -d
```

Verify container health:
```bash
docker compose --env-file .env --profile <SCENARIO> ps
```

---

## 5. Step 4: Route Publication

### A. In `multi-org` (Direct Nginx Proxy to `app` and `push`)
```bash
stratum route add <TENANT_ORG> nextcloud \
  -d cloud.example.com \
  -t stratum-app-<TENANT_ORG>-nextcloud:80 \
  --push-target stratum-app-<TENANT_ORG>-nextcloud-push:7867
```

### B. In `multi-org-dedicated` (Apache Internal `/push` Proxy)
Because `push` stays strictly inside `app_internal`, route all traffic (including `/push`) to the dual-homed web container:
```bash
stratum route add <TENANT_ORG> nextcloud \
  -d cloud.example.com \
  -t stratum-app-<TENANT_ORG>-nextcloud-dedicated:80
```

### C. In `unique-org-dedicated` (NPM + `stratum-apps-gatekeeper`)
Generate and validate the NPM Advanced Configuration snippet with `stratum-cli`:
```bash
stratum route unique-org nextcloud --port 80 -d cloud.example.com --check
```
In NPM (`http://127.0.0.1:81`), create a Proxy Host pointing to `stratum-apps-gatekeeper:8080`, enable WebSockets Support, and paste the output snippet under **Advanced -> Custom Nginx Configuration**:
```nginx
proxy_set_header X-Stratum-Upstream "app-nextcloud";
proxy_set_header X-Stratum-Port "80";
```
Apache inside `app-unique-org-dedicated` forwards `/push/ws` and `/push/` directly to `push:7867` inside `app_internal`.

---

## 6. Step 5: Verification & OCC Operations

Replace `<PROFILE>` and `<APP_SERVICE>` with your active profile (e.g., `--profile unique-org-dedicated` and `app-unique-org-dedicated`, or `--profile standalone` and `app-standalone`):

```bash
# Check Nextcloud status endpoint inside app
docker compose --profile <PROFILE> exec <APP_SERVICE> curl -fsS http://127.0.0.1:80/status.php

# Run occ status safely as www-data
docker compose --profile <PROFILE> exec -u www-data <APP_SERVICE> php /var/www/html/occ status

# Run notify_push self-test
docker compose --profile <PROFILE> exec -u www-data <APP_SERVICE> php /var/www/html/occ notify_push:self-test

# Trigger a manual Nextcloud background cron run (uses cron.php, NOT /cron.sh)
docker compose --profile <PROFILE> exec -u www-data <APP_SERVICE> php /var/www/html/cron.php

# Re-scan user files
docker compose --profile <PROFILE> exec -u www-data <APP_SERVICE> php /var/www/html/occ files:scan --all

# Toggle maintenance mode
docker compose --profile <PROFILE> exec -u www-data <APP_SERVICE> php /var/www/html/occ maintenance:mode --on
docker compose --profile <PROFILE> exec -u www-data <APP_SERVICE> php /var/www/html/occ maintenance:mode --off
```

---

## 7. Backup & Disaster Recovery

### Relational Database Dump
* **Dedicated / Standalone (`postgres` container):**
  ```bash
  docker compose --profile <PROFILE> exec postgres \
    pg_dump -U "${DB_USER}" -d "${DB_NAME}" > nextcloud_db_backup.sql
  ```
* **Multi-Org (Central `stratum-core` database):**
  ```bash
  stratum backup <TENANT_ORG> nextcloud -e postgres
  ```

### Nextcloud Named Volume (`nextcloud_data`) Backup
Because `docker-compose.yml` stores application state in the named Docker volume `stratum-app-${TENANT_ORG}-${APP_PROJECT}-data`, back it up safely via an ephemeral read-only mount:
```bash
docker run --rm \
  -v "stratum-app-${TENANT_ORG}-${APP_PROJECT}-data:/source:ro" \
  -v "$PWD:/backup" \
  alpine:3.21 tar -czf "/backup/nextcloud_data_backup.tar.gz" -C /source .
```

---

## 8. Troubleshooting Guide

| Symptom | Probable Cause | Resolution |
| :--- | :--- | :--- |
| **`Access through untrusted domain`** | `NC_DOMAIN` or alias missing from `trusted_domains`. | Verify `NC_DOMAIN` / `APP_PROJECT` in `.env` and re-run `init-nextcloud.sh` or `occ config:system:set trusted_domains`. |
| **`notify_push: self-test failed`** | `ENABLE_INTERNAL_PUSH_PROXY` disabled in `dedicated`/`standalone`, or `/push` not routed in `multi-org`. | Confirm `ENABLE_INTERNAL_PUSH_PROXY=true` in `dedicated`/`standalone`, or pass `--push-target` to `stratum route add` in `multi-org`. |
| **`WRONGPASS` / `NOAUTH` on Valkey** | `CACHE_PASSWORD` mismatch or stale `redis.config.php`. | Align `CACHE_PASSWORD` across `app`, `push`, and `valkey` (or `stratum-org`), then restart stack. |
| **`stratum doctor` reports profile conflict** | `COMPOSE_PROFILES` or containers from incompatible scenarios running simultaneously. | Stop conflicting scenario (`docker compose --profile <old> down`) before starting the target profile. |
