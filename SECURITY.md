# Security Policy — Stratum-Nextcloud

**Repository:** `stratum-nextcloud`  
**Security Operations:** security@isora.com.co  
**General Contact:** contact@isora.com.co  
**Revision:** 2.4.0  
**Status:** Production (Unattended & Scalable)  

---

## 1. Supported Versions

Security updates are provided for the following active revisions:

| Component | Supported Revision | Status |
|---|---|---|
| `stratum-nextcloud` | 2.4.x | :white_check_mark: Active / Supported |
| Platform Baseline (Stratum-Core) | 2.x | :white_check_mark: Supported |
| Legacy Bootstrap Monolith | < 2.0 | :x: Deprecated / Unsupported |

---

## 2. Reporting a Vulnerability

**Do not report security vulnerabilities through public GitHub issues, discussions, or any other public channel.**

To report a vulnerability, send an email to:

> **security@isora.com.co**

Include the following information in the report:

1. **Type of vulnerability:** Classification (e.g., privilege escalation, lateral network movement, authentication bypass, container breakout).
2. **Affected component:** Specify `app`, `push`, `cron`, `scripts/init-nextcloud.sh`, or `docker-compose.yml`.
3. **Affected revision:** The revision number declared in the component's header (e.g., 2.4.0).
4. **Description:** A precise description of the issue and the conditions under which it manifests.
5. **Reproduction steps:** A minimal, reproducible sequence of actions demonstrating the vulnerability.
6. **Impact assessment:** An evaluation of the potential consequences if left unaddressed.
7. **Suggested remediation:** Optional. Any proposed patch or mitigation.

---

## 3. Threat Model & Confinement (STRIDE Analysis)

| Threat | Stratum Architectural Countermeasure |
|:---|:---|
| **Spoofing** | Workloads authenticate with dedicated database credentials. Reverse proxies validate tenant Host headers. Dynamic registration of trusted proxies ensures genuine client IPs are logged without forgery. |
| **Tampering** | Root filesystem is protected; volatile writes are confined to in-memory `tmpfs` mounts (`/tmp`). Privilege escalation is blocked via `no-new-privileges: true`. |
| **Repudiation** | Client IPs are preserved across Cloudflare Tunnel and NPM via `forwarded_for_headers` and structured Nextcloud audit logging. |
| **Information Disclosure** | **Zero Host Ports:** No container binds ports to `0.0.0.0`. Database engines run in isolated subnets with no public internet routes. |
| **Denial of Service** | Cgroups v2 compute bounds (`mem_limit`, `cpus`, `pids_limit`) prevent resource starvation. In-memory LRU eviction in Redis prevents Out-Of-Memory kernel panics. |
| **Elevation of Privilege** | All unneeded Linux capabilities are dropped (`cap_drop: [ALL]`). Access to `/var/run/docker.sock` is strictly prohibited. |
