# Stratum-Nextcloud · Enterprise Collaboration Suite
*(Hardened Nextcloud 31 · Stratum Core v3.1.0 Architecture · Revision `3.1.0`)*

> **«Aislamiento por diseño, no por disciplina»** — *(“Isolation by design, not by discipline”)*  
> *Stratum is a reference architecture and tooling suite designed to reduce reliance on operational discipline when isolating workloads via **Linux kernel network namespaces (`internal: true`) and `DOCKER-USER` firewall rules**; it does not constitute a guarantee of security outcome.*
>
> 📖 **[Manual de Operación y Despliegue Paso a Paso](docs/MANUAL_DE_USO.md)** · 📜 **[Third-Party Notices (AGPL-3.0 / BSD-3-Clause)](THIRD-PARTY-NOTICES.md)**

[![Architecture](https://img.shields.io/badge/Architecture-Stratum%20Core%20v3.1-4f46e5?style=for-the-badge&logo=docker&logoColor=white)](https://github.com/isora-cloud-group/stratum-core)
[![Architect & Designer](https://img.shields.io/badge/Architect%20%26%20Designer-Sandra%20Gabriela%20Puerto%20Torres%20(SGPT)-f59e0b?style=for-the-badge&logo=shield&logoColor=white)](https://www.linkedin.com/in/sandra-puerto/)
[![Umbrella Organization](https://img.shields.io/badge/Umbrella%20Org-Isora%20Cloud%20Group-0ea5e9?style=for-the-badge&logo=cloud&logoColor=white)](https://stratum.isora.com.co)
[![Engine](https://img.shields.io/badge/Nextcloud-31--apache%20(PHP%208.3)-0284c7?style=for-the-badge&logo=nextcloud&logoColor=white)](Dockerfile)
[![Cache](https://img.shields.io/badge/Cache-Valkey%208.1%20ACL%20(BSD--3)-dc2626?style=for-the-badge&logo=linux&logoColor=white)](THIRD-PARTY-NOTICES.md)
[![Security](https://img.shields.io/badge/Security-Zero%20Public%20Ports-emerald?style=for-the-badge)](SECURITY.md)
[![License](https://img.shields.io/badge/License-Apache--2.0-blue.svg?style=for-the-badge)](LICENSE)

**Product Suite:** Stratum Sovereign Multi-Tenant Architecture (`v3.1.0`)  
**Repository:** `stratum-nextcloud`  
**Component:** `consumer-workload`  
**Revision:** `3.1.0` (`nextcloud:31-apache`, `postgres:16-alpine`, `valkey/valkey:8.1-alpine`)  
**Status:** Production (Zero Runtime Egress Default · Zero `:latest` Tags)

---

## 1. Overview & Supported Deployment Modes (No `delegated` Mode)

`stratum-nextcloud` packages an enterprise-hardened **Nextcloud 31 (`31-apache`)** runtime with offline-packaged `previewgenerator` (`5.9.0`) and `notify_push` (`1.4.2`), PHP APCu/OPCache/`phpredis` (RESP2/RESP3 compatible with Valkey 8.1), Apache internal `/push` WebSocket proxying, and unattended provisioning.

Every service declares explicit Compose `profiles:`. Single-organization deployments instantiate one `stratum-org` island (`tunnel/` + org router) and deploy workloads in **`isolated`** mode.

| Profile (`--profile`) | Topology & Isolation Boundary | PostgreSQL `16-alpine` | Valkey `8.1-alpine` (ACL) | Host Ports | Status |
|---|---|---|---|---|---|
| **`isolated`** | Dual-homed `app-isolated` (`tenant_network` + private `app_internal` `internal:true`); `cron-isolated`, `push-isolated`, `postgres`, `valkey` confined to `app_internal` | Dedicated (`scram-sha-256`) inside `app_internal` | Dedicated ACL user + `default off` + `healthcheck` inside `app_internal` | None | **Production (Single- & Multi-Org)** |
| **`test`** | Self-contained inside `app_internal` (`internal:true`) + `test_local` (`enable_icc:false`) | Dedicated (`scram-sha-256`) inside `app_internal` | Dedicated ACL user inside `app_internal` | `127.0.0.1:${APP_LOCAL_PORT:-8080}:80` | Local Dev / CI Only |
| `docker-compose.outbound.yml` *(OFF by default)* | Attaches **exclusively `app-isolated`** to `stratum_outbound` (`enable_icc:false`, `DOCKER-USER` filtered) | N/A | N/A | None | Optional Production Web Egress |

> **Why `delegated` mode is intentionally omitted:**  
> Nextcloud relies on tightly coupled POSIX file locks, APCu/distributed transactional locking, background `cron`, and `notify_push` WebSockets sharing a dedicated state perimeter. Sharing an external database proxy or shared organization Valkey bus increases blast radius across co-located apps; `stratum-core/tests/validate_specs.py` enforces strictly `isolated` and `test` for `stratum-nextcloud`.

---

## 2. Network Isolation & Security Architecture

```mermaid
graph LR
    CF["Cloudflare Tunnel (stratum-org/tunnel)"] -->|"Bay /28"| NPM["Central NPM (10.201.0.10 / stratum_dmz)"]
    NPM -->|"L7 HTTPS/WebDAV/WS"| ORG["stratum-org Nginx Router"]
    ORG -->|"tenant_network (internal: true)"| APP["app-isolated<br/>Apache :80 + /push -> push:7867"]

    subgraph AppInternal ["app_internal (internal: true, enable_ipv6: false)"]
        APP -->|"5432 scram-sha-256"| PG[("postgres:16-alpine<br/>read_only: true")]
        APP -->|"6379 ACL user"| VK[("valkey:8.1-alpine<br/>user default off")]
        CRON["cron-isolated<br/>read_only: true"] -->|"nextcloud_data"| APP
        PUSH["push-isolated (33:33)<br/>REDIS_URL ACL"] -->|"6379"| VK
    end

    APP -.->|"Optional docker-compose.outbound.yml"| OUT(("stratum_outbound"))
```

### Security Highlights (`3.1.0`)
- **Zero Public Ports (`0.0.0.0` / `::` Prohibited):** `isolated` binds zero host ports. Only `--profile test` exposes `127.0.0.1:${APP_LOCAL_PORT:-8080}:${APP_PORT:-80}` (documented loopback exception alongside the core NPM admin panel bind).
- **Dedicated Valkey 8.1 ACL (`valkey/valkey:8.1-alpine`, BSD-3-Clause):** Runs non-root (`999:1000`), `read_only: true`, ephemeral `--save "" --appendonly no`, `--aclfile /tmp/users.acl` (`0600`) with `user default off`, `user healthcheck on >... -@all +ping` (strict left-to-right rule order), and app user `${CACHE_USER}` (`-@dangerous -acl -config -module -debug -shutdown -save -bgsave -bgrewriteaof -replicaof -slaveof -keys`). Nextcloud connects via `REDIS_HOST_USER` (`redis.config.php`) and `notify_push` via `redis://user:pass@valkey:6379`.
- **Internal `/push` WebSocket Reverse Proxy:** Apache proxies `/push/ws` and `/push/` internally to `push:7867` inside `app_internal`, keeping `push` completely unreachable from `tenant_network` or `stratum_outbound`.
- **Zero Runtime Egress Default & Trusted Proxy Pools:** Pre-packaged `previewgenerator` + `notify_push` (SHA256-verified at image build) and static Cloudflare CIDRs (`FETCH_CLOUDFLARE_IPS=false`). Apache `remoteip.conf` and `init-nextcloud.sh` trust `172.16.0.0/12`, `10.200.0.0/16`, `10.201.0.0/16` (`stratum_dmz`), and loopback.
- **Process & Capability Hardening:** `no-new-privileges:true`, `cap_drop: [ALL]` with minimum required capabilities, `init: true`, `pid` limits, `tmpfs` with `nosuid,nodev` (plus `exec` where PHP/binary runtime requires), and `.dockerignore`/`.gitignore` blocking secrets and `AUDITORIA*.md`.

---

## 3. Prerequisites & Redis -> Valkey Migration Notice

1. **Production (`--profile isolated`):** Deploy Tier 1 **`stratum-core`** (`init-core-networks.sh`, `stratum-firewall.sh`, `dmz/`, `gateway/`) and Tier 2 **`stratum-org`** (`<org>` island + `tunnel/`), which creates external network `stratum_${TENANT_ORG}_internal`.
2. **Local Development (`--profile test`):** Requires only Docker Engine `24.0+` and Docker Compose `v2.20+`.

> [!WARNING]
> **Drain Queues & Locks Before Migrating from Redis to Valkey 8.1:**  
> Stratum configures Valkey ephemerally (`--save "" --appendonly no`). Stop active clients cleanly and drain locks/queues before switching an existing volume from legacy Redis to Valkey 8.1. Residual identifiers (`\OC\Memcache\Redis`, `phpredis`, `REDIS_HOST_USER`, `REDIS_URL`, alias `redis`) are kept solely in a nominative sense for RESP2/RESP3 wire-protocol compatibility.

---

## 4. Quickstart Deployment

### Step 1: Configure `.env`
```bash
cp .env.example .env && chmod 600 .env
# Generate 32-byte secrets for DB_PASSWORD, CACHE_PASSWORD, VALKEY_HEALTHCHECK_PASSWORD, NC_ADMIN_PASSWORD:
stratum secret -l 32 -n 4 -q
```

### Step 2: Validate & Build Image
```bash
docker compose --env-file .env --profile isolated config --quiet
docker compose --env-file .env --profile isolated build
```

### Step 3: Start Exactly One Mode
```bash
# A. Production Isolated Mode (single-org or multi-org):
docker compose --profile isolated up -d
stratum route add <org> nextcloud --domain cloud.example.com --target nextcloud:80 --max-body 0

# B. Production Isolated + Optional Web-Only Outbound Internet (e.g., App Store / SMTP):
docker compose -f docker-compose.yml -f docker-compose.outbound.yml --profile isolated up -d

# C. Local Development / CI Test Mode (127.0.0.1:8080 only):
docker compose --profile test up -d
```

### Step 4: Verify Health & Isolation
```bash
docker compose --profile isolated ps
stratum doctor --live-probes
```

### Storage Tiering & Optional Cold Storage
- `STRATUM_CORE_PATH` (default `./volumes/app` → `/var/www/html`): Nextcloud core, apps, `config/config.php`, and `NC_LOGFILE` (`/var/www/html/config/nextcloud.log`) on fast local SSD.
- `STRATUM_DATA_PATH` (default `./volumes/data` → `/var/www/html/data`): User data directory; can be pointed to NFS, a secondary disk, or FUSE/Rclone. See [extras/cold-storage-rclone-b2/README.md](extras/cold-storage-rclone-b2/README.md) for the decoupled Backblaze B2 / S3 Rclone VFS guide.
- **Background Cron:** Handled out-of-the-box by `cron-isolated` / `cron-test` (`occ background:cron`). If you ever disable the cron sidecar, use a host `crontab` entry: `*/5 * * * * docker exec -u 33 <container_app> php -f /var/www/html/cron.php`.

---

## 5. Architecture, Governance & License

* **Architecture & Systems Design:** Sandra Gabriela Puerto Torres (SGPT) *(architect and designer; not the code creator)*
* **Code Generation & AI Engineering:** Google Antigravity AI · DeepSeek *(initial v1 code generation)*
* **Umbrella Organization:** Isora Cloud Group *(non-commercial project organization; released freely to the community)*
* **Websites:** [https://stratum.isora.com.co](https://stratum.isora.com.co) · [https://sandrapuerto.com](https://sandrapuerto.com)
* **Contacts:** [contact@isora.com.co](mailto:contact@isora.com.co) · [security@isora.com.co](mailto:security@isora.com.co) · [legal@isora.com.co](mailto:legal@isora.com.co)
* **License:** Solely under the **Apache License, Version 2.0** ([LICENSE](LICENSE)) — not registered with DNDA. See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) for upstream AGPL-3.0 (Nextcloud Server / apps), PostgreSQL, and BSD-3-Clause (Valkey) notices.

> **Disclaimer:** *Provided "AS IS" without warranty or guarantee of security outcome (obligación de medio, no de resultado). Operators remain responsible for host hardening, firewall activation, backups, and legal compliance review.*
