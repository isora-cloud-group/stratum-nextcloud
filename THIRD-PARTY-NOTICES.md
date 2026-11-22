# Third-Party Notices & Upstream Component Licenses — Stratum-Nextcloud

> **Informational Notice — Not Legal Advice:**  
> `stratum-nextcloud` (the Compose definitions, hardened Dockerfile, initialization/entrypoint scripts, CI pipelines, and documentation authored by **Sandra Gabriela Puerto Torres (SGPT)** / **Isora Cloud Group**) is distributed under the **Apache License, Version 2.0 (Apache-2.0)**. When building or deploying `stratum-nextcloud`, operators pull and execute upstream third-party software under each upstream project's independent license terms.  
>  
> This inventory summarizes declared upstream licenses for planning and compliance visibility **without constituting legal advice or opinion**. Before offering `stratum-nextcloud` as a commercial SaaS or hosted managed service to external third parties, review all items marked `[LEGAL-REVIEW-REQUIRED]` with qualified intellectual property counsel.

---

## 1. Upstream Container Images & Bundled Applications

| Component / Image | Role in `stratum-nextcloud` | Upstream License | Managed Commercial Deployment Flag |
| :--- | :--- | :--- | :--- |
| **`nextcloud:31-apache`** *(Nextcloud Server)* | Core collaboration, WebDAV & PHP/Apache runtime (`app`, `cron`) | **AGPL-3.0** *(GNU Affero General Public License v3.0)* | **[LEGAL-REVIEW-REQUIRED — MEDIUM/HIGH]:** Under AGPL-3.0 Section 13, modifying Nextcloud Server (or AGPL apps) and allowing remote users to interact with it over a network requires making the corresponding source code available under AGPL-3.0. Commercial branding, distribution, and hosted offerings are also subject to the Nextcloud Trademark Policy. |
| **`nextcloud/previewgenerator` (`v5.9.0`)** | Pre-packaged thumbnail acceleration app | **AGPL-3.0-or-later** | **[LEGAL-REVIEW-REQUIRED — MEDIUM/HIGH]:** Same AGPL-3.0 network-interaction source disclosure obligations apply if modified. |
| **`nextcloud/notify_push` (`v1.4.2`)** | Pre-packaged Rust WebSockets daemon (`push`) | **AGPL-3.0-or-later** | **[LEGAL-REVIEW-REQUIRED — MEDIUM/HIGH]:** Same AGPL-3.0 network-interaction source disclosure obligations apply if modified. |
| **`valkey/valkey:8.1-alpine`** | In-memory cache, `memcache.locking` & `notify_push` Pub/Sub (`dedicated` & `standalone` profiles; replaces Redis) | **BSD-3-Clause** (Linux Foundation) | Permissive OSI license. Resolves the source-available RSALv2 / SSPLv1 / AGPLv3 restrictions introduced in Redis >= 7.4. Retain upstream copyright and BSD-3-Clause notices. |
| **`postgres:16-alpine`** | Relational persistence engine (`dedicated` & `standalone` profiles, `scram-sha-256`) | **PostgreSQL License** (Permissive, MIT/BSD-style) | Permissive OSI license. Retain upstream copyright notice. |
| **Debian Bookworm Runtime Tools** (`ffmpeg`, `imagemagick`, `smbclient`, `busybox-static`, `tini`, `gosu`) | Media thumbnails, SMB external storage, system cron & PID 1 reaping | Mixed **GPLv2+/LGPL/Apache-2.0/MIT** | Installed via official Debian packages (`apt`) inside the container image; verify binary redistribution rules if publishing pre-built container images externally. |

See the platform-wide [stratum-core THIRD-PARTY-NOTICES.md](../stratum-core/THIRD-PARTY-NOTICES.md) for Tier 1 and Tier 2 components.

---

## 2. Nominative Trademark Fair Use Notice

References to **Nextcloud®** describe compatibility with the upstream Nextcloud Server software package and do not imply endorsement, sponsorship, or partnership by Nextcloud GmbH.

References to **Redis®** (including residual PHP/upstream driver identifiers such as `\OC\Memcache\Redis`, `phpredis`, `REDIS_HOST`, `REDIS_HOST_PORT`, `REDIS_HOST_PASSWORD`, `REDIS_URL`, and `REDISCLI_AUTH`) are used strictly in a **nominative descriptive sense** to identify wire-protocol compatibility (**RESP2/RESP3**) between Nextcloud's PHP client / `notify_push` Rust client and **Valkey 8.1** (`valkey/valkey:8.1-alpine`). All trademarks remain the exclusive property of their respective owners.
