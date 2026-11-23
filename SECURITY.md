# Security Policy — Stratum-Nextcloud

**Repository:** `stratum-nextcloud`  
**Security Operations:** security@isora.com.co  
**General Contact:** contact@isora.com.co  
**Revision:** `3.1.0`  
**Status:** Production (Zero Public Ports · Zero Runtime Egress · Valkey 8.1 ACL)

---

## 1. Supported Versions

Security updates are provided for the following active revisions:

| Component | Supported Revision | Status |
|---|---|---|
| `stratum-nextcloud` | 3.1.x | Active / Supported |
| Platform Baseline (`stratum-core` / `stratum-org`) | 3.0.x | Active / Supported |
| Legacy Redis 7 / Unprofiled or `< 3.1` Stacks | < 3.1 | Deprecated / Unsupported |

---

## 2. Reporting a Vulnerability

**Do not report security vulnerabilities through public GitHub issues, discussions, or any other public channel.**

Send encrypted or private vulnerability reports to **security@isora.com.co** including:
1. **Vulnerability class** (e.g., privilege escalation, lateral network movement, authentication bypass, SSRF, container breakout).
2. **Affected service & mode** (`app-*`, `cron-*`, `push-*`, `postgres`, `valkey`, `Dockerfile`, `scripts/init-nextcloud.sh`, `docker-compose.yml`).
3. **Revision** (`3.1.0`) and reproduction steps.
4. **Impact assessment** and suggested remediation (optional).

---

## 3. Threat Model & Confinement Controls

Network boundaries are enforced through **Linux kernel network namespaces (`internal: true`, `enable_icc: "false"`) and `DOCKER-USER` firewall chains**, not physical hardware separation.

| Threat Vector | Stratum v3.0.0 Architectural Countermeasure |
| :--- | :--- |
| **Public Port Exposure** | **Zero Public Ports (`ADR-0007`):** `0.0.0.0` and `::` bindings are strictly prohibited. Production `isolated` mode binds zero host ports; `test` binds exclusively `127.0.0.1:${APP_LOCAL_PORT:-8080}:${APP_PORT:-80}` using `test_local` (`enable_icc: "false"`) alongside `app_internal` (`internal: true`). |
| **Lateral Movement & Engine Exposure** | **Only Web Is Dual-Homed:** In both `isolated` and `test`, `cron`, `push`, `postgres`, and `valkey` reside exclusively in `app_internal` (`internal: true`). Apache proxies `/push` internally to `push:7867` so `push` never joins `tenant_network` or `test_local`. (`delegated` mode is intentionally omitted.) |
| **Runtime Supply-Chain / Egress Abuse** | **Zero Runtime Egress (`CON-05`):** `previewgenerator` (`v5.9.0`) and `notify_push` (`v1.4.2`) are downloaded, SHA256-verified, and packaged during `docker build`, and Cloudflare CIDRs load from static image files (`FETCH_CLOUDFLARE_IPS=false`). `docker-compose.outbound.yml` is off by default and attaches only `app-isolated`. |
| **In-Memory Engine Abuse** | **Valkey 8.1 ACL (`ADR-0005`):** Runs as UID `999:1000`, `read_only: true`, `cap_drop: [ALL]`, `--aclfile /tmp/users.acl` (`0600`) with `user default off`, `user healthcheck -@all +ping`, and dedicated app user (`REDIS_HOST_USER` / `REDIS_URL`) disabling `-@dangerous`, `ACL`, `CONFIG`, `MODULE`, `DEBUG`, `SHUTDOWN`, `SAVE`, `BGSAVE`, `BGREWRITEAOF`, `REPLICAOF`, `SLAVEOF`, and `KEYS`. |
| **Privilege Escalation & Capability Abuse** | `no-new-privileges: true` on every container; `cap_drop: [ALL]` on `app`, `cron` (`SETGID`/`SETUID` only), `push` (`user: "33:33"`, `read_only: true`), `valkey` (zero `cap_add`), and `postgres` (`scram-sha-256`, `read_only: true`). |
| **ImageMagick / Ghostscript RCE** | `ghostscript` is omitted and ImageMagick `PDF` coder remains `rights="none"` by default (`ENABLE_IMAGEMAGICK_PDF=false`). Build-time `-dev` headers (`libbz2-dev`, `libsmbclient-dev`) are purged after PECL compilation. |
| **Proxy Header Spoofing & CSRF** | Apache `RemoteIPInternalProxy` and Nextcloud `trusted_proxies` default to scoped Docker/Stratum bridge pools (`172.16.0.0/12`, `10.200.0.0/16`, `10.201.0.0/16`, loopback — not broad `0.0.0.0/0`), `ADDITIONAL_TRUSTED_PROXIES` is CIDR-validated with globbing disabled, and `NC_COOKIE_SAMESITE` defaults to `Lax`. |
| **SSRF & Secret Leaks** | `allow_local_remote_servers` defaults to `false`; `push` URL-encodes `CACHE_USER`/`CACHE_PASSWORD` in memory without exposing secrets in `argv` or `ps`; `.dockerignore` blocks `.env*` and docs from the build context. |

---

## 4. Shared Responsibility Disclaimer

Stratum is a reference architecture and tooling suite designed to reduce operational error; it does not constitute a guarantee of security outcome. In `isolated` mode, `app-isolated` connects to `stratum_${TENANT_ORG}_internal` alongside other workloads of the same organization island (while keeping `cron`, `push`, `postgres`, and `valkey` isolated inside `app_internal`). The deploying operator retains responsibility for host hardening, netfilter activation, backups, third-party Nextcloud plugins, and credential lifecycle management.
