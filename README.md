# Stratum-Nextcloud · Enterprise Workload Architecture
*(Nextcloud 31 · Apache + PHP 8.3/8.4 · Valkey 8.1 ACL · Zero Runtime Egress)*

> *"Isolation by design, not by discipline."*
>
> 📖 **[Step-by-Step Operations and Deployment Manual](docs/MANUAL_DE_USO.md)** · 📜 **[Third-Party Notices (AGPL-3.0 / BSD-3-Clause)](THIRD-PARTY-NOTICES.md)**

[![Platform](https://img.shields.io/badge/Platform-Stratum%20Core%20v3.0-4f46e5?style=for-the-badge&logo=docker&logoColor=white)](https://github.com/isora-cloud-group/stratum-core)
[![Architect & copyright holder](https://img.shields.io/badge/Architect%20%26%20copyright%20holder-Sandra%20Gabriela%20Puerto%20Torres-f59e0b?style=for-the-badge)](https://www.linkedin.com/in/sandra-puerto/)
[![Distributor](https://img.shields.io/badge/Distributor-Isora%20Cloud%20Group-0ea5e9?style=for-the-badge)](https://isora.com.co)
[![Implementation](https://img.shields.io/badge/Implementation-Google%20Antigravity%20AI-6366f1?style=for-the-badge)](https://stratum.isora.com.co)
[![Initial Synthesis](https://img.shields.io/badge/v1%20Synthesis-DeepSeek-0ea5e9?style=for-the-badge)](https://stratum.isora.com.co)
[![Security](https://img.shields.io/badge/Security-Zero%20Public%20Ports%20%7C%20Valkey%20ACL-emerald?style=for-the-badge)](SECURITY.md)
[![License](https://img.shields.io/badge/License-Apache--2.0-blue.svg?style=for-the-badge)](LICENSE)

**Product Suite:** Stratum Sovereign Multi-Tenant Architecture  
**Repository:** `stratum-nextcloud` *(nextcloud-stratum)*  
**Component:** `consumer-workload`  
**Pattern:** Stratum Consumer Workload (Tier 3)  
**Revision:** `3.0.0`  
**Status:** Production (4-Scenario Explicit Profiles · Zero Runtime Egress)

---

## 1. Overview & Honest 4-Scenario Support Matrix

`stratum-nextcloud` packages a hardened **Nextcloud 31 (`nextcloud:31-apache`)** collaboration, WebDAV storage, background cron, and `notify_push` WebSocket stack for the **Stratum v3.0.0** architecture.

All network isolation is enforced via **Linux kernel network namespaces (`internal: true`, `enable_icc: "false"`) and netfilter `DOCKER-USER` firewall chains** (not physical hardware separation). Every service in `docker-compose.yml` carries an explicit `profiles:` declaration (zero unprofiled services; legacy `all` profile removed).

### Supported Scenarios (4 of 5 Stratum Scenarios)

| Scenario (`--profile`) | Services Started | Exact Network Placement | Persistence & Cache | Port Publishing |
| :--- | :--- | :--- | :--- | :--- |
| **`multi-org`** | `app-multi-org`, `cron-multi-org`, `push-multi-org` | All 3 inside `tenant_network` (`stratum_${TENANT_ORG}_internal`, `internal: true`) | Shared core PostgreSQL 16 via `stratum-database-nginx:5432` + sovereign org **Valkey 8.1 ACL** (`valkey:6379`) | None (**Zero Public Ports**) |
| **`multi-org-dedicated`** | `app-multi-org-dedicated`, `cron-multi-org-dedicated`, `push-multi-org-dedicated`, `postgres`, `valkey` | **Only `app`** is dual-homed (`tenant_network` + `app_internal`). `cron`, `push`, `postgres`, `valkey` live **exclusively** in `app_internal` (`internal: true`) | Private PostgreSQL 16 (`scram-sha-256`) + Private Valkey 8.1 ACL inside `app_internal` | None (**Zero Public Ports**) |
| **`unique-org-dedicated`** | `app-unique-org-dedicated`, `cron-unique-org-dedicated`, `push-unique-org-dedicated`, `postgres`, `valkey` | **Only `app`** is dual-homed (`stratum_applications` with alias `app-${APP_PROJECT}` + `app_internal`). `cron`, `push`, `postgres`, `valkey` live **exclusively** in `app_internal` (`internal: true`) | Private PostgreSQL 16 (`scram-sha-256`) + Private Valkey 8.1 ACL inside `app_internal` | None (**Zero Public Ports**) |
| **`standalone`** | `app-standalone`, `cron-standalone`, `push-standalone`, `postgres`, `valkey` | `app` bridges `standalone_local` (`enable_icc: "false"`) + `app_internal` (`internal: true`); `cron`, `push`, `postgres`, `valkey` live **exclusively** in `app_internal` | Private PostgreSQL 16 (`scram-sha-256`) + Private Valkey 8.1 ACL inside `app_internal` | `127.0.0.1:${APP_LOCAL_PORT:-8080}:80` (Loopback dev exception only) |
| **`docker-compose.outbound.yml`** *(optional override, OFF by default)* | Modifies `app-multi-org`, `app-multi-org-dedicated`, `app-unique-org-dedicated` | Attaches **only the web container (`app-*`)** to `stratum_outbound` | Never attaches `cron`, `push`, `postgres`, or `valkey` to `stratum_outbound` | None |

> **Why Standard `unique-org` (Without Dedicated Cache) Is Intentionally Omitted:**  
> In `unique-org`, `stratum-core/gateway` provides `stratum_applications` (`internal: true`) and `stratum-apps-gatekeeper` (L7 HTTP + L4 PostgreSQL/MongoDB proxy), with **no** shared Valkey engine in `stratum_applications` — and persistence/cache engines (`valkey`, `postgres`) are strictly prohibited from attaching to `stratum_applications`. Because Nextcloud mandates an active Valkey server for distributed cache, transactional locking (`memcache.locking`), and `notify_push` Pub/Sub, single-organization deployments **must** use **`unique-org-dedicated`** so Valkey stays confined inside `app_internal` (`internal: true`).

---

## 2. Topology & Security Invariants

### 2.1. "Only Web Is Dual-Homed" & Internal `/push` Reverse Proxy

In `multi-org-dedicated`, `unique-org-dedicated`, and `standalone`, **only `app` connects two networks**. Neither `cron`, `push`, `postgres`, nor `valkey` ever touches `tenant_network`, `stratum_applications`, or `standalone_local`.

To serve `notify_push` WebSockets (`/push/ws`) without exposing `push` to `stratum_applications`, `Dockerfile` enables Apache `mod_proxy`, `mod_proxy_http`, and `mod_proxy_wstunnel` with `/etc/apache2/conf-available/stratum-push-proxy.conf` (activated automatically when `ENABLE_INTERNAL_PUSH_PROXY=true`):

```mermaid
flowchart TD
    subgraph UniqueOrg ["unique-org-dedicated (Mono-Org Gatekeeper)"]
        GK["stratum-apps-gatekeeper:8080<br/>(stratum_dmz -> stratum_applications)"]
        APPS_NET(("stratum_applications<br/>internal: true"))
        APP["app-unique-org-dedicated<br/>alias: app-nextcloud (:80)<br/>Apache mod_proxy /push -> push:7867"]
        subgraph AppInternal ["app_internal (stratum_${APP_PROJECT}_internal, internal: true)"]
            PUSH["push:7867 (UID 33, read_only, cap_drop ALL)"]
            CRON["cron (/cron.sh, read_only, cap_drop ALL)"]
            PG[("postgres:16-alpine<br/>scram-sha-256, read_only")]
            VK[("valkey:8.1-alpine<br/>UID 999:1000, read_only, --aclfile")]
        end
    end

    GK -->|"HTTP + WebSocket (/ and /push)"| APPS_NET --> APP
    APP -->|"ProxyPass /push/ws & /push/"| PUSH
    APP -->|"SQL :5432"| PG
    APP -->|"RESP :6379 (phpredis)"| VK
    PUSH -->|"RESP Pub/Sub :6379"| VK
    CRON -.->|"Shared Volume (nextcloud_data)"| APP
```

### 2.2. Eliminating Runtime Internet Egress (`CON-05`)

Previous revisions downloaded `previewgenerator`, `notify_push`, and Cloudflare IP CIDRs at container boot — failing inside `internal: true` networks. In v3.0.0:
* **Build-Time App Packaging:** `Dockerfile` downloads, verifies (`sha256sum`), and stages `previewgenerator` (`v5.9.0`) and `notify_push` (`v1.4.2`, multi-arch `x86_64`/`aarch64`/`armv7` binaries) into `/opt/stratum-apps/` and `/usr/src/nextcloud/custom_apps/` during `docker build` (with clean offline build fallback).
* **Offline-First Init Hook:** `scripts/init-nextcloud.sh` runs **zero** `occ app:install` network calls (uses `occ app:enable` on pre-packaged apps) and loads Cloudflare Edge & WARP CIDRs from `/etc/stratum/cloudflare-ips-v4.txt` and `/etc/stratum/cloudflare-ips-v6.txt` unless `FETCH_CLOUDFLARE_IPS=true` is explicitly enabled alongside `docker-compose.outbound.yml`.

### 2.3. Valkey 8.1 ACL Migration & Nominative Compatibility (`ADR-0005`)

* **Valkey 8.1 (`valkey/valkey:8.1-alpine`, BSD-3-Clause)** replaces Redis 7 (resolving RSALv2/SSPLv1/AGPLv3 license conflicts).
* Runs as unprivileged **`999:1000` (`valkey`)**, **`read_only: true`**, **`cap_drop: [ALL]`**, volatile `tmpfs` `/data`, and generates `/tmp/users.acl` (`0600`) disabling `-acl -config -module -debug -shutdown -save -bgsave -bgrewriteaof -replicaof -slaveof`.
* Healthchecks authenticate via `REDISCLI_AUTH="$$VALKEY_PASSWORD" valkey-cli ping | grep -q PONG` (verified on Valkey `8.1.12`, avoiding password leaks in process arguments).
* **Migration Drain Rule:** When migrating from Redis 7 to Valkey 8.1, drain/flush active locks and ephemeral queues before cutting over, as Stratum runs caches with `--save "" --appendonly no`.
* **Nominative Compatibility Note:** Nextcloud PHP drivers (`phpredis` / `\OC\Memcache\Redis`) and environment keys (`REDIS_HOST`, `REDIS_URL`, `REDISCLI_AUTH`) are retained solely as nominative RESP2/RESP3 protocol identifiers connecting to Valkey 8.1.

---

## 3. Uniform Tier 3 Environment Contract (`.env.example`)

| Variable | Default | Purpose |
| :--- | :--- | :--- |
| `APP_PROJECT` | `nextcloud` | Produces alias `app-${APP_PROJECT}` in `unique-org-dedicated` & derives `app_internal` |
| `TENANT_ORG` | `tenant` | Organization slug (required in `multi-org*`) |
| `APP_PORT` / `APP_LOCAL_PORT` | `80` / `8080` | Internal Apache port / loopback host port (ONLY used in `--profile standalone`) |
| `DB_CONNECTION` / `DB_HOST` / `DB_PORT` | `pgsql` / `stratum-database-nginx` / `5432` | Persistence contract (`dedicated*` & `standalone` target private `postgres` automatically) |
| `DB_NAME` / `DB_USER` / `DB_PASSWORD` | `tenant_nextcloud` / `tenant_nextcloud` / *(required)* | Scoped DB role (never defaults to `stratum_admin`) |
| `CACHE_HOST` / `CACHE_PORT` / `CACHE_PASSWORD` | `valkey` / `6379` / *(required)* | Uniform Valkey 8.1 RESP cache & lock contract |
| `NEXTCLOUD_IMAGE` / `NEXTCLOUD_IMAGE_TAG` / `NEXTCLOUD_VERSION` | `stratum-nextcloud` / `3.0.0` / `31-apache` | Pinned Nextcloud image & tag (zero `:latest`) |
| `POSTGRES_IMAGE` / `POSTGRES_VERSION` | `postgres` / `16-alpine` | Pinned PostgreSQL 16 image |
| `STRATUM_CACHE_IMAGE` / `STRATUM_CACHE_VERSION` | `valkey/valkey` / `8.1-alpine` | Pinned Valkey 8.1 image (zero `:latest`) |
| `FETCH_CLOUDFLARE_IPS` | `false` | Offline static Cloudflare CIDR files by default (`true` requires outbound access) |
| `ENABLE_INTERNAL_PUSH_PROXY` | `false` (`true` in `dedicated`/`standalone`) | Toggles Apache `/push` reverse proxy to `push:7867` over `app_internal` |
| `NC_COOKIE_SAMESITE` | `Lax` | Hardened default (`None` only if cross-origin iframe embedding is explicitly needed) |

---

## 4. Quick Start

```bash
cp .env.example .env
# Edit DB_PASSWORD, CACHE_PASSWORD, NC_ADMIN_PASSWORD, NC_DOMAIN, TENANT_ORG / APP_PROJECT
chmod 600 .env

# Build the hardened Nextcloud 31 image (with pre-packaged apps)
docker compose --env-file .env --profile multi-org build app-multi-org

# 1. Multi-Org (shared core DB + org Valkey)
docker compose --env-file .env --profile multi-org up -d

# 2. Multi-Org Dedicated (private postgres + valkey inside app_internal)
docker compose --env-file .env --profile multi-org-dedicated up -d

# 3. Unique-Org Dedicated (mono-org gatekeeper + private app_internal)
docker compose --env-file .env --profile unique-org-dedicated up -d

# 4. Standalone Local Dev (bound strictly to 127.0.0.1:8080)
docker compose --env-file .env --profile standalone up -d

# Optional Outbound Override (ONLY when App Store / SMTP / Federation is justified):
docker compose --env-file .env -f docker-compose.yml -f docker-compose.outbound.yml --profile unique-org-dedicated up -d
```

See [docs/MANUAL_DE_USO.md](docs/MANUAL_DE_USO.md) for route registration (`stratum route add --push-target` and `stratum route unique-org`), health checks, OCC maintenance, and named-volume backups.

---

## 5. Shared Responsibility & Residual Risks

* **Shared Application Segments:** In standard `multi-org` (`stratum_${TENANT_ORG}_internal`), peer workloads inside the same organization share an L2/L3 bridge. Stratum enforces inter-organization isolation and `DOCKER-USER` egress rules; **the operator assumes residual risk within shared tenant segments** and should choose `multi-org-dedicated` or `unique-org-dedicated` when higher workload isolation is required.
* **ISO 27001 / SOC 2 / GDPR Context:** `multi-org` / `multi-org-dedicated` support tenant-level network separation and atomic per-tenant deletion (`stratum org delete`); `unique-org-dedicated` isolates Nextcloud's database and Valkey inside `app_internal`, while external access separation across internal organization apps relies on database roles and Nextcloud RBAC.
* **ImageMagick PDF Previews Disabled by Default:** `ENABLE_IMAGEMAGICK_PDF=false` keeps `rights="none"` on PDF coders and omits `ghostscript` to eliminate PDF/PS parser RCE exposure.

---

## 6. Authorship, Governance and License

* **Conceived, Designed & Copyrighted:** **Sandra Gabriela Puerto Torres (SGPT)** ([LinkedIn](https://www.linkedin.com/in/sandra-puerto/) · [GitHub](https://github.com/sandra-puerto))
* **Commercial Distribution:** **Isora Cloud Group (ICG)** ([isora.com.co](https://isora.com.co))
* **Implementation:** Agentic Engineering with **Google Antigravity AI** (v1 initial synthesis with **DeepSeek**)
* **License:** Apache License, Version 2.0 ([LICENSE](LICENSE))
* **Third-Party Legal Notice:** Nextcloud Server, `previewgenerator`, and `notify_push` are independently licensed under **AGPL-3.0**. Review [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) with legal counsel before commercial managed SaaS offerings.
