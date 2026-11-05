# Changelog — Stratum-Nextcloud (Nextcloud Enterprise Workload)

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [2.4.0] - 2026-11-05

### Security & Operational Hardening (Autonomous Watchdog & Discovery)
- **Autonomous Cold-Start Watchdog Daemon:**
  * Implemented non-blocking background watchdog daemon in `scripts/init-nextcloud.sh` logging to `/proc/1/fd/1` with fallback check (`[ -w /proc/1/fd/1 ]`) for restricted container user-namespaces. If core installation is delayed or requires manual wizard completion, the watchdog polls until installation commits and automatically applies all Stratum enterprise configurations (`trusted_proxies`, `memcache.locking`, `trusted_domains`, `background:cron`, `notify_push`, storage hygiene) without blocking Apache or requiring container restarts.
  * Added process concurrency mutex lock (`/tmp/stratum_init.lock`) preventing overlapping provisioning.
- **SSRF Policy Customization:**
  * Added `NC_ALLOW_LOCAL_REMOTE_SERVERS` parameter (default `false`) empowering operators via `.env` to allow or disallow internal network requests (required when integrating ONLYOFFICE, Collabora, or local webhook endpoints).
- **System Binary Hardening:**
  * Explicitly packaged `imagemagick` CLI tools (`convert`, `identify`) in `Dockerfile` for fallback preview acceleration.
  * Added IPv6 loopback (`::1`) to Apache `remoteip.conf`.
- **Apache MPM Prefork Concurrency Scaling & Memory Safety:**
  * Configured safe worker limit (`MaxRequestWorkers 20`, `MaxSpareServers 8`) based on the formula `(MEM_LIMIT - 256M) / 85M`, avoiding Linux kernel OOM kills under heavy load with a 2 GB Cgroups v2 quota.
  * Added dynamic configuration via `APACHE_MAX_REQUEST_WORKERS` in `.env` applied on boot by `init-nextcloud.sh`.
- **PHP Configuration Precedence Fix:**
  * Renamed performance ini to `00-stratum-performance.ini` in `Dockerfile` to ensure runtime user environment variables (`PHP_MEMORY_LIMIT`, `PHP_UPLOAD_LIMIT`) in `memory-limit.ini` take precedence.
- **Dual-Stack Proxy Trust Chain (Cloudflare IPv4/IPv6 & RFC 1918):**
  * Added dynamic and static fallback registration of Cloudflare IPv6 subnets.
  * Added full RFC 1918 subnets (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `127.0.0.1/32`) in Nextcloud `trusted_proxies`.
- **Volatile Temp Disk for Background Cron:**
  * Mounted dedicated volatile RAM disk (`tmpfs: 512m`) on `cron` container for accelerated preview and video thumbnail processing.
  * Parameterized RAM disk sizes via `NC_TMPFS_SIZE` (1024m) and `NC_CRON_TMPFS_SIZE` (512m).
- **Service Healthchecks:**
  * Added active HTTP healthcheck on `push` service verifying notify_push WebSocket daemon responsiveness on port 7867 (`/test`).
  * Added process healthcheck on `cron` service monitoring `/cron.sh` execution.
- **Notify Push Binary Discovery Resilience:**
  * Expanded binary discovery in `push` and `init-nextcloud.sh` to search both `/var/www/html/custom_apps` and `/var/www/html/apps`.
  * Added synchronization barrier waiting for both binary availability AND `config.php` creation before `notify_push` daemon executes.
  * Passed explicit `REDIS_URL` connection string to `push` container.
- **Database Connection Negotiation Optimization:**
  * Added explicit `POSTGRES_SSLMODE: "${POSTGRES_SSLMODE:-prefer}"` across `docker-compose.yml` and `.env.example` preventing SSL handshake delays over internal Docker subnets.
- **Client Discovery (.well-known) & Reverse Proxy Alignment:**
  * Documented official `.well-known` discovery redirects (`carddav`, `caldav`, `webfinger`, `nodeinfo`) in Nginx reverse proxy configuration for seamless Nextcloud Desktop, DAVx5, and Apple ecosystem synchronization.
  * Corrected stale documentation references to outdated hook paths and synchronized RAM scratch disk size documentation (1024 MB).

## [2.3.0] - 2026-11-05

### Security & Hardening (Offensive Audit Remediation)
- **Lifecycle Hook Attachment (`before-starting/`):** Relocated initialization hook to `/docker-entrypoint-hooks.d/before-starting/init-nextcloud.sh` and baked it directly into the Docker image with `chmod +x`, guaranteeing reliable execution on every boot across Windows/Linux hosts.
- **Data Corruption & Lock Eviction Defense:** Changed Redis eviction policy from `allkeys-lru` to `volatile-lru`, preventing Redis from evicting active file lock keys (`memcache.locking`) under memory pressure.
- **Volatile Temp Disk Expansion:** Expanded `tmpfs: /tmp` to 1024 MB to support multi-gigabyte WebDAV file chunk reassembly and heavy preview generation without disk exhaustion.
- **Cron Memory Starvation Defense:** Allocated `NEXTCLOUD_CRON_MEM_LIMIT=1G` (with 256M reservation) to prevent OOM termination during heavy image processing and video thumbnail extraction via `ffmpeg`.

## [2.2.0] - 2026-11-05

### Scalability & Unattended Operations (Senior Enterprise Baseline)
- **100% Unattended Cold-Start Resilience:**
  * Added automated self-healing database checks on every boot: `occ maintenance:repair`, `occ db:add-missing-indices`, `occ db:add-missing-columns`, and `occ db:add-missing-primary-keys`.
  * Added active startup poll waiting for `installed: true` before executing system configurations.
- **Automated Storage Hygiene (Anti-Disk Exhaustion):**
  * Enforced declarative retention policies (`NC_TRASHBIN_RETENTION`, `NC_VERSIONS_RETENTION`, `NC_ACTIVITY_RETENTION`) automatically pruning files older than 30 days and activity logs older than 14 days under storage constraints.
- **High-Concurrency Transactional Locking:**
  * Configured `memcache.locking => \OC\Memcache\Redis` to delegate all file locks to Redis in-memory locks, eliminating SQL deadlocks and table contention on `oc_file_locks`.
  * Configured `memcache.local => \OC\Memcache\APCu` for local opcode script acceleration.
- **Automated System Cron Mode:**
  * Automatically configured `background:cron` during initialization, enforcing system cron via the dedicated `cron` container and deprecating sluggish browser AJAX cron.
- **Apache MPM Prefork Scaling:**
  * Implemented concurrency boundaries (`MaxRequestWorkers 32`, `MaxConnectionsPerChild 10000`, `Timeout 600`) in `stratum-mpm.conf` to prevent worker memory leaks and eliminate Out-Of-Memory (OOM) kernel panics.
- **ImageMagick PDF Policy Hardening:**
  * Enabled secure PDF thumbnail generation in `/etc/ImageMagick-6/policy.xml` while restricting execution vectors.
- **Notify Push Internal Routing Fix:**
  * Injected internal container aliases `app` and `localhost` into `NEXTCLOUD_TRUSTED_DOMAINS` to resolve `400 Bad Request` untrusted domain failures during WebSocket daemon self-tests.
- **Least-Privilege Daemon Execution:**
  * Configured `push` (`notify_push`) to execute under unprivileged `www-data:www-data` (`user: "33:33"`).
- **Filesystem Permissions Normalization:**
  * Ensured `chmod +x` on the `notify_push` binary occurs within the writable app container, resolving crashes on the read-only mounted push container.
- **Redis Healthcheck Authentication:**
  * Corrected standalone Redis healthcheck to authenticate with `-a "$REDIS_PASSWORD"`.
- **SSRF Protection:**
  * Enforced `allow_local_remote_servers = false` to block Server-Side Request Forgery against internal Docker subnets.

---

## [2.0.0] - 2026-11-05

### Added
- Complete architecture rewrite aligning with **Stratum Sovereign Multi-Tenant Architecture v2.0**.
- Dual operational modes:
  * **Production Mode:** Native integration with `stratum-org` (dual-homed boundary router, sovereign tenant Redis) and `stratum-core` (PostgreSQL 16 persistence via L4 TCP Stream Proxy `stratum-database-nginx`).
  * **Standalone Mode:** Self-contained testing/staging deployment via `--profile standalone` with local PostgreSQL 16 and Redis 7 containers.
- High-Performance WebSockets push engine via dedicated `push` service running Rust `notify_push`.
- Decoupled background queue processing via dedicated `cron` service executing `/cron.sh` every 5 minutes.
- Automated post-installation hook (`scripts/init-nextcloud.sh`) with:
  * Dynamic retrieval and registration of Cloudflare IPv4 edge ranges and WARP CIDRs in `trusted_proxies`.
  * Auto-configuration of `previewgenerator` for thumbnail acceleration.
  * Auto-addition of missing database indices (`occ db:add-missing-indices`).
- Multi-stage hardened `Dockerfile` with optimized PHP 8.3/8.4 OPCache, APCu, memory limits, and unprivileged user mappings.
- Comprehensive step-by-step Spanish operations manual (`docs/MANUAL_DE_USO.md`).
- Automated compose specification CI validation workflow (`.github/workflows/validate-compose.yml`).

### Security
- Enforced strict **Zero Host Ports** policy: no containers publish ports to `0.0.0.0` or host physical interfaces.
- Attached workload strictly to private internal bridge network (`stratum_${TENANT_ORG}_internal`).
- Enforced `no-new-privileges: true` across all containers.
- Dropped unnecessary Linux capabilities (`cap_drop: [ALL]`) and whitelisted only essential POSIX capabilities.
- Added in-memory volatile temporary storage (`tmpfs: /tmp`).
- Bound resources with strict memory, CPU, and PID limits.
- Fully removed legacy monolithic `docker-bootstrap/core` and host `/var/run/docker.sock` exposures.
