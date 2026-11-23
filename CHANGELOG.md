# Changelog — Stratum-Nextcloud (Nextcloud Enterprise Workload)

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [3.1.0] - 2026-11-22

### Changed
- **Two-Mode Topology (`isolated` & `test` Only — No `delegated`):** Consolidated legacy `multi-org`, `multi-org-dedicated`, `unique-org-dedicated`, and `standalone` scenarios into explicit `isolated` (single-org via `stratum-org` + `tunnel/` or multi-org) and `test` (`127.0.0.1` loopback exception) Compose profiles. Retired `stratum_applications`, `standalone_local`, and `STRATUM_SCENARIO` / `STANDALONE_PROTOCOL` contracts in favor of `test_local`, `APP_TEST_NETWORK`, and `TEST_PROTOCOL`. `stratum-core/tests/validate_specs.py` rejects `delegated` on `stratum-nextcloud`.
- **Valkey 8.1 Multi-User ACL Contract:** Upgraded `valkey` in `app_internal` to `user default off`, dedicated `user healthcheck on >$VALKEY_HEALTHCHECK_PASSWORD -@all +ping` (strict left-to-right rule order), and app user `${CACHE_USER}` (`-@dangerous -@admin -acl -config ... -keys`) consumed natively via `REDIS_HOST_USER` (`redis.config.php` / `/entrypoint.sh`) and `REDIS_URL="redis://user:pass@valkey:6379"` in `notify_push`.
- **Trusted Proxy Ranges:** Added Stratum daemon pool (`10.200.0.0/16`) and `stratum_dmz` (`10.201.0.0/16`) alongside `172.16.0.0/12` and loopback in `Dockerfile` (`remoteip.conf`) and `scripts/init-nextcloud.sh` (`trusted_proxies`).
- **CI, Docs & Governance (`3.1.0`):** Updated `.github/workflows/ci.yml` (`main` branch triggers, `isolated`/`test` invariants, live `--profile test` Valkey ACL smoke test), `.env.example` (1:1 parity), `docker-compose.outbound.yml` (`app-isolated` with explicit `profiles: [isolated]`), `.gitignore` (`AUDITORIA*.md`), `CLAUDE.md`, pointer `.cursorrules`, `README.md`, `SECURITY.md`, `CONTRIBUTING.md`, `THIRD-PARTY-NOTICES.md`, and `docs/MANUAL_DE_USO.md`.

## [3.0.0] - 2026-11-22

### Added
- **Explicit 4-Scenario Compose Profiles & Uniform Tier 3 Env Contract:** Replaced unprofiled default services and legacy `all` profile with explicit `multi-org`, `multi-org-dedicated`, `unique-org-dedicated`, and `standalone` profiles (`APP_PROJECT=nextcloud`, uniform `DB_*` & `CACHE_*` contract in `.env.example`).
- **Dual-Homed Web Invariant & Private `app_internal` (`internal: true`):** In `multi-org-dedicated`, `unique-org-dedicated`, and `standalone`, confined `cron`, `push`, private `postgres:16-alpine` (`scram-sha-256`), and private `valkey/valkey:8.1-alpine` ACL exclusively inside `app_internal` (`internal: true`, `enable_ipv6: false`). Only `app-*` bridges `tenant_network` / `stratum_applications` (with alias `app-${APP_PROJECT}`) and `app_internal`.
- **Internal Apache `/push` WebSocket Reverse Proxy:** Enabled `mod_proxy`, `mod_proxy_http`, and `mod_proxy_wstunnel` with `/etc/apache2/conf-available/stratum-push-proxy.conf` (controlled via `ENABLE_INTERNAL_PUSH_PROXY` in `scripts/stratum-entrypoint.sh`) so `/push` works in `dedicated` and `standalone` modes without exposing `push` to `stratum_applications`.
- **Optional Outbound Override (`docker-compose.outbound.yml`):** Off by default; attaches exclusively the web service (`app-*`) to `stratum_outbound` when App Store, SMTP, or Federation egress is explicitly authorized.
- **Supply Chain, CI & Legal Governance:** Added `.dockerignore`, `renovate.json`, `THIRD-PARTY-NOTICES.md` (flagging AGPL-3.0 upstream components for legal review), and upgraded `.github/workflows/ci.yml` with `actionlint`, `hadolint`, `gitleaks`, `trivy`, 4-profile + `outbound` matrix validation, and standalone Valkey ACL smoke tests.

### Changed
- **Migration from Redis 7 to Valkey 8.1 ACL (`ADR-0005`):** Replaced `redis:7-alpine` with `valkey/valkey:8.1-alpine` (BSD-3-Clause) running as UID `999:1000`, `read_only: true`, `cap_drop: [ALL]`, `--aclfile /tmp/users.acl` (`0600`) disabling `ACL`/`CONFIG`/`MODULE`/`DEBUG`/`SHUTDOWN`/`SAVE`/`BGSAVE`/`BGREWRITEAOF`/`REPLICAOF`/`SLAVEOF`, `--maxmemory-policy allkeys-lru`, `384M` container memory limit (`256mb` `--maxmemory`), and `REDISCLI_AUTH` healthcheck.
- **Pinned Base & Runtime Versions (Zero `:latest`):** Pinned `nextcloud:31-apache`, `stratum-nextcloud:3.0.0`, `postgres:16-alpine`, and `valkey/valkey:8.1-alpine` via `.env.example` variables and `Dockerfile` `ARG`s.
- **Zero Public Ports Policy (`ADR-0007`):** Updated security model and documentation to prohibit `0.0.0.0`/`::` bindings while restricting `standalone` port publication strictly to `127.0.0.1:${APP_LOCAL_PORT:-8080}:80` (with isolated `standalone_local` + `app_internal` bridges).
- **Documentation & Manual Corrections (`NC-09`):** Documented honest 4-scenario matrix (explaining why standard `unique-org` without dedicated Valkey is omitted), Shared Responsibility, Redis->Valkey drain procedure, and fixed `occ` / `cron.php` / `stratum route` / named-volume backup commands in `docs/MANUAL_DE_USO.md`.

### Security
- **Eliminated Runtime Internet Egress (`CON-05` / `NC-01`):** Packaged and SHA256-verified `previewgenerator` (`v5.9.0`) and `notify_push` (`v1.4.2`) plus static Cloudflare IPv4/IPv6 CIDR files at build time in `Dockerfile`; replaced `occ app:install` with offline `occ app:enable` and gated live Cloudflare IP fetch behind `FETCH_CLOUDFLARE_IPS=false`.
- **Capability Dropping & Read-Only Enforcement (`NC-04`):** Enforced `cap_drop: [ALL]`, `read_only: true`, and `no-new-privileges: true` on `cron-*`, `push-*`, `postgres`, and `valkey`, removed `stratum_admin` default `DB_USER`, and URL-encoded `CACHE_PASSWORD` inside `push` without exposing secrets in `argv`.
- **Hardened Image & Input Validation (`NC-05` / `NC-06` / `NC-08`):** Removed `ghostscript` and kept ImageMagick `PDF` coder at `rights="none"` by default; purged `-dev` build headers after compiling PHP extensions; scoped `RemoteIPInternalProxy` / `trusted_proxies` to `172.16.0.0/12` + `127.0.0.1/32`; validated `APACHE_MAX_REQUEST_WORKERS` and `ADDITIONAL_TRUSTED_PROXIES`; defaulted `NC_COOKIE_SAMESITE` to `Lax`.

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
