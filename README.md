# Stratum-Nextcloud · Enterprise Workload Architecture
*(PHP 8.3/8.4 · Nextcloud Enterprise Collaboration Suite)*

> *"Isolation by design, not by discipline."*
>
> 📖 **[Manual de Operación y Despliegue Paso a Paso](docs/MANUAL_DE_USO.md)**

[![Platform](https://img.shields.io/badge/Platform-Stratum%20Core%20v2.0-4f46e5?style=for-the-badge&logo=docker&logoColor=white)](https://github.com/isora-cloud-group/stratum-core)
[![Architect & copyright holder](https://img.shields.io/badge/Architect%20%26%20copyright%20holder-Sandra%20Gabriela%20Puerto%20Torres-f59e0b?style=for-the-badge)](https://www.linkedin.com/in/sandra-puerto/)
[![Distributor](https://img.shields.io/badge/Distributor-Isora%20Cloud%20Group-0ea5e9?style=for-the-badge)](https://isora.com.co)
[![Implementation](https://img.shields.io/badge/Implementation-Google%20Antigravity%20AI-6366f1?style=for-the-badge)](https://stratum.isora.com.co)
[![Security](https://img.shields.io/badge/Security-Zero%20Host%20Ports%20%7C%20Cap--Drop-emerald?style=for-the-badge)](SECURITY.md)
[![License](https://img.shields.io/badge/License-Apache--2.0-blue.svg?style=for-the-badge)](LICENSE)

**Product Suite:** Stratum Sovereign Multi-Tenant Architecture  
**Repository:** `stratum-nextcloud` *(nextcloud-stratum)*  
**Component:** `consumer-workload`  
**Pattern:** Stratum Sovereign Consumer (Tier 3)  
**Revision:** 2.4.0  
**Status:** Production (Unattended & Scalable)  

---

## 1. Overview

`stratum-nextcloud` provides an enterprise-ready, hardened deployment setup for **Nextcloud** designed to operate as a **pure Tier 3 consumer workload** within the **Stratum-Core Organization Island Architecture**.

It strictly enforces topological isolation and senior production invariants:
* **Zero Host Ports:** No network ports are published to host physical interfaces (`0.0.0.0` or `127.0.0.1`) in production. Ingress arrives exclusively through the Organization Boundary Router (`stratum-org`).
* **Isolated Workload Network:** Operates exclusively inside `stratum_${TENANT_ORG}_internal` (`external: true`). Zero direct network route to `stratum_dmz`.
* **Split-Horizon Persistence:** Connects to PostgreSQL 16 via the Layer 4 persistence proxy (`stratum-database-nginx`) without exposing real database IP addresses.
* **Dual Operational Modes:**
  * **Production Mode:** Consumes shared persistence from `stratum-core` and sovereign memory cache from `stratum-org`.
  * **Standalone Mode (`--profile standalone`):** Emulates persistence locally with dedicated PostgreSQL 16 and Redis 7 containers for developer testing and isolated staging environments (identical to the architecture pattern in `stratum-overleaf`).
* **100% Unattended Lifespan:** Auto-recovers on reboots, repairs database schemas on startup, executes automatic database index additions, and enforces automatic file retention policies (`trashbin` and `versions`) to prevent disk saturation.
* **High-Concurrency Scalability:**
  * In-memory Redis locking (`memcache.locking`) eliminates database row-level deadlocks during concurrent file syncing.
  * APCu local cache (`memcache.local`) accelerates PHP opcode performance.
  * Apache MPM Prefork bounds prevent process explosion and OOM panics under heavy load.
* **High-Performance WebSockets (`notify_push`):** Integrates the Rust daemon to push real-time file system events to desktop and mobile clients without HTTP polling.
* **Decoupled Background Tasks:** Dedicated system cron daemon executing `/cron.sh` every 5 minutes with Nextcloud configured for native system cron (`background:cron`).

---

## 2. Architecture & Confinement Topology

### 2.1. Mode A: Production Island Integration (Recommended)

In production, Nextcloud operates as a pure consumer workload. Ingress is terminated by the organization boundary router, database queries are proxied blindly across the DMZ, and caching utilizes the dedicated sovereign Redis:

```mermaid
flowchart TD
    subgraph Host ["Host Server (Zero Host Ports - 0.0.0.0 Unbound)"]
        subgraph DMZ_NET ["Perimeter Network: stratum_dmz"]
            GW["stratum-core / gateway<br/>(Nginx Proxy Manager)"]
            CORE_PROXY["stratum-core / database<br/>(L4 Stream Proxy :5432)"]
        end

        subgraph DB_NET ["Persistence Subnet: stratum_database_internal (internal: true)"]
            POSTGRES["PostgreSQL 16 Engine"]
        end

        subgraph ORG_ISLAND ["Tenant Island: stratum_${TENANT_ORG}_internal (internal: true)"]
            ORG_ROUTER["stratum-org-nginx<br/>(Boundary Router & L4 Proxy)"]
            ORG_REDIS["stratum-org-redis<br/>(Dedicated Redis 7)"]
            
            subgraph NEXTCLOUD_STACK ["Workload: stratum-nextcloud (Tier 3)"]
                NC_APP["stratum-app-${TENANT_ORG}-nextcloud<br/>(PHP / Apache / WebDAV)"]
                NC_CRON["stratum-app-${TENANT_ORG}-nextcloud-cron<br/>(System Cron Runner)"]
                NC_PUSH["stratum-app-${TENANT_ORG}-nextcloud-push<br/>(Rust notify_push WebSockets)"]
            end
        end
    end

    GW -->|"Ingress HTTP / WebSockets"| ORG_ROUTER
    ORG_ROUTER -->|"Forward Web Traffic"| NC_APP
    ORG_ROUTER -->|"Forward /push/ WebSockets"| NC_PUSH
    NC_APP -->|"Cache, Sessions & In-Memory Locks"| ORG_REDIS
    NC_PUSH -->|"Pub/Sub Event Bus"| ORG_REDIS
    NC_CRON -.->|"Local Socket / IPC"| NC_APP
    NC_APP -->|"Split-Horizon SQL :5432"| ORG_ROUTER
    ORG_ROUTER -->|"Forward across DMZ"| CORE_PROXY
    CORE_PROXY -->|"Commit Query"| POSTGRES
```

### 2.2. Mode B: Standalone Autonomous Deployment (`--profile standalone`)

For developer testing, CI pipelines, or local staging without `stratum-core` or `stratum-org`:

```mermaid
flowchart TD
    subgraph Local_Host ["Local Workstation / Staging Host"]
        subgraph STANDALONE_NET ["Isolated Network: stratum_${TENANT_ORG}_internal"]
            STANDALONE_APP["stratum-app-${TENANT_ORG}-nextcloud<br/>(PHP / Apache / WebDAV)"]
            STANDALONE_CRON["stratum-app-${TENANT_ORG}-nextcloud-cron<br/>(System Cron Runner)"]
            STANDALONE_PUSH["stratum-app-${TENANT_ORG}-nextcloud-push<br/>(Rust notify_push WebSockets)"]
            STANDALONE_DB["stratum-app-${TENANT_ORG}-nextcloud-postgres-standalone<br/>(PostgreSQL 16 Dedicated)"]
            STANDALONE_REDIS["stratum-app-${TENANT_ORG}-nextcloud-redis-standalone<br/>(Redis 7 Dedicated)"]
        end
    end

    DEV_USER["Developer / QA Client"] -->|"Direct HTTP :8080 (Dev Ports)"| STANDALONE_APP
    STANDALONE_APP -->|"Local SQL :5432"| STANDALONE_DB
    STANDALONE_APP -->|"Cache & Locking :6379"| STANDALONE_REDIS
    STANDALONE_PUSH -->|"Event Bus :6379"| STANDALONE_REDIS
    STANDALONE_CRON -.->|"Executes /cron.sh"| STANDALONE_APP
```

### 2.3. Sequential Event & WebSocket Flow

```mermaid
sequenceDiagram
    participant C as Desktop / Mobile Client
    participant R as Boundary Router (stratum-org)
    participant APP as Nextcloud Web Engine (app)
    participant PUSH as Notify Push Daemon (push)
    participant REDIS as Sovereign Redis (redis)
    participant DB as PostgreSQL 16 (postgres)

    C->>R: 1. File Upload / Modify (HTTP PUT/PROPFIND)
    R->>APP: Forward to Nextcloud WebDAV
    APP->>DB: Commit file metadata & version
    DB-->>APP: Transaction committed
    APP->>REDIS: Publish file_change event to channel
    REDIS-->>PUSH: Broadcast event to notify_push
    PUSH-->>R: Push WebSocket frame (:7867)
    R-->>C: 2. Immediate WebSocket notification
    Note over C: Client updates UI without polling
```

---

## 3. Workload Services Specification

| Service | Container Name | Role | Base Image | Wire Protocol / Port |
|:---|:---|:---|:---|:---|
| `app` | `stratum-app-${TENANT_ORG}-nextcloud` | Nextcloud application, WebDAV, files & office backend | Built from `Dockerfile` (`nextcloud:latest`) | HTTP :80 (Internal to `stratum_${TENANT_ORG}_internal`) |
| `cron` | `stratum-app-${TENANT_ORG}-nextcloud-cron` | Asynchronous system task runner | Built from `Dockerfile` | Internal process (`/cron.sh`) |
| `push` | `stratum-app-${TENANT_ORG}-nextcloud-push` | Real-time WebSockets event broker (`notify_push`) | Built from `Dockerfile` | TCP :7867 (Internal to `stratum_${TENANT_ORG}_internal`) |
| `postgres` | `stratum-app-${TENANT_ORG}-nextcloud-postgres-standalone` | Standalone Relational Database *(Profile: `standalone`)* | `postgres:16-alpine` | TCP :5432 (Internal to `stratum_${TENANT_ORG}_internal`) |
| `redis` | `stratum-app-${TENANT_ORG}-nextcloud-redis-standalone` | Standalone In-Memory Engine *(Profile: `standalone`)* | `redis:7-alpine` | TCP :6379 (Internal to `stratum_${TENANT_ORG}_internal`) |

---

## 4. Initialization Hook (`scripts/init-nextcloud.sh`)

Nextcloud relies on an automated, idempotent initialization script executed via Docker entrypoint hooks:

### 4.1. What the Script Does Step-by-Step
1. **Active Core Poll & Autonomous Watchdog:** Checks `occ status` until `installed: true` is confirmed. If initial installation is delayed (such as cold database bootstrap or manual web wizard), spawns an autonomous non-blocking background watchdog daemon that guarantees 100% automated post-install hardening without blocking Apache startup.
2. **Self-Healing on Every Boot:** Executes `occ maintenance:repair`, `occ db:add-missing-indices`, and column checks on startup, ensuring smooth container updates without manual intervention.
3. **Idempotency Guard:** Verifies `/var/www/html/data/.stratum_initialized`. If the primary installation committed previously, redundant steps are skipped.
4. **Reverse Proxy Trust Chain:**
   * Configures `forwarded_for_headers` as `HTTP_X_FORWARDED_FOR`.
   * Queries and injects **Cloudflare Edge IPv4 CIDRs** and the **Cloudflare WARP/Zero Trust range (`104.28.0.0/14`)** into `trusted_proxies`.
   * Registers Docker internal subnets (`172.16.0.0/12`, `10.0.0.0/8`).
   * Injects internal container aliases (`app`, `localhost`) into `trusted_domains` to allow `notify_push` self-tests without 400 Bad Request errors.
5. **High-Concurrency Memory Caching & Locking:**
   * Configures `memcache.locking => \OC\Memcache\Redis` to delegate transactional locks to Redis, eliminating SQL row locks on `oc_file_locks`.
   * Configures `memcache.local => \OC\Memcache\APCu` for in-memory opcode execution.
   * Configures `memcache.distributed => \OC\Memcache\Redis` for multi-worker distributed caching.
6. **Unattended System Cron Scheduling:**
   * Executes `occ background:cron` to enforce system cron execution via the dedicated `cron` container, deprecating inefficient web/AJAX cron.
7. **Automated Storage Hygiene (Disk Exhaustion Defense):**
   * Configures retention obligations for trashbin, file versions, and activity logs (`NC_TRASHBIN_RETENTION`, `NC_VERSIONS_RETENTION`, `NC_ACTIVITY_RETENTION`).
8. **Security & Regional Parameterization:**
   * Sets `cookie_samesite = None` for seamless reverse proxy session negotiation.
   * Disables insecure web-based updates via `upgrade.disable-web = true`.
   * Blocks SSRF requests to internal subnets via `allow_local_remote_servers = false`.
   * Sets `default_phone_region` if `NC_PHONE_REGION` is defined.
9. **App Accelerations:** Installs and tunes `previewgenerator` and `notify_push`, ensuring executable binary permissions on `/custom_apps/notify_push/bin`.

### 4.2. Why Registering Cloudflare & Reverse Proxy IPs is Mandatory
* **Prevents Global Brute-Force Lockout:** Nextcloud has native brute-force protection that throttles IP addresses with failed logins. In a proxied architecture, without `trusted_proxies`, Nextcloud sees all connections originating from the same Cloudflare Edge or Docker proxy IP. If one user fails their password repeatedly, **the entire organization gets locked out**.
* **Blocks Header Spoofing:** Nextcloud strictly ignores `X-Forwarded-For` unless the upstream node is listed in `trusted_proxies`. This prevents external attackers from injecting forged IP headers.
* **Audit Trail Compliance (SOC 2, ISO 27001, GDPR):** Ensures file access, modifications, and downloads log the genuine client IP address rather than datacenter proxy IPs.
* **Seamless Corporate WARP Access:** Guarantees employees connecting through Cloudflare WARP (`104.28.0.0/14`) connect without handshake rejections or untrusted proxy warnings.

---

## 5. Configuration & User Empowerment via `.env`

Every feature and policy is controllable from the environment file. Users never need to modify shell scripts or compose descriptors:

| Variable | Default Value | Description |
|:---|:---|:---|
| `TENANT_ORG` | `tenant` | Tenant organization identifier (determines network & container naming). |
| `TZ` | `UTC` | International timezone (e.g., `UTC`, `America/New_York`, `Europe/London`, `Asia/Tokyo`). |
| `NC_DOMAIN` | `cloud.example.com` | Public FQDN through which users access Nextcloud. |
| `NEXTCLOUD_VERSION` | `latest` | Base image tag from official Docker Hub Nextcloud repository. |
| `NC_ADMIN_USER` | `stratum_admin` | Initial superuser username for first boot. |
| `NC_ADMIN_PASSWORD` | *(required)* | Initial superuser password (minimum 32 characters recommended). |
| `POSTGRES_HOST` | `stratum-database-nginx` | Hostname of relational database (`stratum-database-nginx` in prod; `postgres` in standalone). |
| `POSTGRES_DB` | `tenant_nextcloud` | PostgreSQL database name. |
| `POSTGRES_USER` | `tenant_user` | PostgreSQL database user. |
| `POSTGRES_PASSWORD` | *(required)* | PostgreSQL database password. |
| `POSTGRES_SSLMODE` | `prefer` | SSL negotiation mode for database connections (`disable`, `prefer`, `require`). |
| `REDIS_HOST` | `redis` | Redis in-memory cache host (`stratum-org-${TENANT_ORG}-redis` or `redis`). |
| `REDIS_PASSWORD` | *(required)* | Redis authentication password. |
| `REDIS_MAXMEMORY` | `256mb` | Maximum memory allocation for standalone Redis instance. |
| `REDIS_MAXMEMORY_POLICY` | `volatile-lru` | Key eviction policy protecting active `memcache.locking` file locks. |
| `PHP_MEMORY_LIMIT` | `1024M` | Memory limit for PHP worker execution. |
| `PHP_UPLOAD_LIMIT` | `16G` | Maximum allowable file size for WebDAV uploads. |
| `APACHE_MAX_REQUEST_WORKERS` | `20` | Max concurrent Apache prefork workers (`(MEM_LIMIT - 256M)/85M`). |
| `NC_TMPFS_SIZE` | `1024m` | Size of volatile RAM disk for `/tmp` in `app` container. |
| `NC_CRON_TMPFS_SIZE` | `512m` | Size of volatile RAM disk for `/tmp` in `cron` container. |
| `NC_PHONE_REGION` | *(blank)* | Optional ISO 3166-1 alpha-2 code (e.g., `US`, `GB`, `DE`, `ES`, `MX`). |
| `NC_MAINTENANCE_WINDOW` | `1` | Daily maintenance start hour (0-23 UTC). |
| `NC_TRASHBIN_RETENTION` | `auto, 30` | Auto-pruning rules for deleted files. |
| `NC_VERSIONS_RETENTION` | `auto, 30` | Auto-pruning rules for file revision history. |
| `NC_ACTIVITY_RETENTION` | `14` | Days to retain activity audit logs before purging. |
| `NC_ALLOW_LOCAL_REMOTE_SERVERS` | `false` | Allow/block SSRF requests to internal subnets (true for ONLYOFFICE/Collabora). |
| `TRUST_CLOUDFLARE_IPS` | `true` | Automatically register Cloudflare Edge & WARP IPv4 CIDRs. |
| `TRUST_DOCKER_SUBNETS` | `true` | Automatically register Docker bridge subnets in proxy chain. |
| `ADDITIONAL_TRUSTED_PROXIES` | *(blank)* | Comma-separated list of custom proxy CIDRs to trust. |
| `ENABLE_PREVIEW_GENERATOR` | `true` | Install and configure thumbnail pre-generation app. |
| `ENABLE_NOTIFY_PUSH` | `true` | Install and configure high-performance WebSocket push engine. |
| `ENABLE_MISSING_INDICES` | `true` | Execute database index optimization during initial bootstrap. |
| `NC_HOST_PORT` | `8080` | Port bound to localhost strictly for local standalone development. |

---

## 6. Quick Start

### 6.1. Mode A: Production Deployment (Stratum Island Integration)

1. **Aprovisionar la Base de Datos:**
   ```bash
   stratum db create <TENANT_ORG> nextcloud -e postgres
   ```

2. **Configurar el Archivo de Entorno:**
   ```bash
   cp .env.example .env
   nano .env
   ```
   Ajuste `TENANT_ORG`, `NC_DOMAIN`, `POSTGRES_PASSWORD` y `REDIS_PASSWORD`.

3. **Iniciar los Servicios:**
   ```bash
   docker compose build app
   docker compose up -d
   ```

4. **Publicar la Ruta en la Isla Organizacional:**
   ```bash
   stratum route add <TENANT_ORG> nextcloud -d cloud.example.com -t stratum-app-<TENANT_ORG>-nextcloud:80
   ```

### 6.2. Mode B: Standalone Staging / Pruebas Locales Autónomas (`--profile standalone`)

Para ejecutar Nextcloud de forma independiente en un entorno local o servidor de pruebas sin dependencias de `stratum-core`:

1. **Crear la red del inquilino (si no existe):**
   ```bash
   docker network create stratum_tenant_internal
   ```

2. **Configurar variables:**
   ```bash
   cp .env.example .env
   ```
   *(Opcional: descomente `# ports: - "${NC_HOST_PORT:-8080}:80"` en `docker-compose.yml` para acceder vía localhost:8080).*

3. **Iniciar con el perfil Standalone:**
   ```bash
   docker compose --profile standalone up -d
   ```

4. **Verificar el estado:**
   ```bash
   docker compose ps
   ```
   Confirmará que `app`, `cron`, `push`, `postgres` y `redis` se encuentran en ejecución.

---

## 7. Senior Hardening & Scalability Baseline

* **Apache MPM Prefork Concurrency Bounds:** Se establecen límites estrictos (`MaxRequestWorkers 20`, `MaxSpareServers 8`, `MaxConnectionsPerChild 10000`), parametrizables mediante `APACHE_MAX_REQUEST_WORKERS`, evitando que la concurrencia de PHP supere la cuota de RAM (2 GB) asignada en Cgroups v2 y eliminando terminaciones por OOM-Killer.
* **RemoteIP Real IP Alignment:** Módulo `remoteip` activo en Apache registrando la IP real del cliente en los logs de acceso web.
* **ImageMagick PDF Security Hardening:** Política segura en `/etc/ImageMagick-6/policy.xml` habilitando la generación de miniaturas PDF sin exponer vectores de ejecución arbitraria.
* **WebDAV Stream Tuning:** Se configuran tiempos de espera extendidos (`600s`) y buffers desactivados en el proxy reverso para transferencias estables de archivos gigabyte sin cortes de conexión.
* **Volatile RAM Scratch Space:** Montaje `tmpfs` en `/tmp` (1024 MB en `app` y 512 MB en `cron`) con `nosuid,nodev,exec` para descargas, ensamblaje de chunks WebDAV y generación acelerada de miniaturas, protegiendo el almacenamiento persistente contra desgaste SSD.
* **Kernel Sandboxing:**
  * `no-new-privileges: true` forzado en todos los contenedores.
  * Todas las capacidades Linux eliminadas (`cap_drop: [ALL]`), restituyendo únicamente las indispensables (`CHOWN`, `DAC_OVERRIDE`, `SETGID`, `SETUID`, `NET_BIND_SERVICE`).
  * `push` ejecutándose con usuario no privilegiado `www-data` (UID 33:33).
  * `shm_size: 256m` en `app` y `postgres` evitando errores de memoria compartida en Cgroups v2.

---

## 8. Authorship, Governance and License

* **Conceived & Designed:** **Sandra Gabriela Puerto Torres (SGPT)** ([LinkedIn](https://www.linkedin.com/in/sandra-puerto/) · [GitHub](https://github.com/sandra-puerto))
* **Commercial Distribution:** **Isora Cloud Group (ICG)** ([isora.com.co](https://isora.com.co))
* **Implementation:** Agentic Engineering with **Google Antigravity AI**
* **License:** Apache License, Version 2.0 (Apache-2.0).
* **Safe Harbor:** Nextcloud Server is independently licensed under the GNU Affero General Public License v3.0 (AGPL-3.0) by Nextcloud GmbH.
