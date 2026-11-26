# CLAUDE.md — Engineering Guide for `stratum-nextcloud`

## Role & Overview
`stratum-nextcloud` packages a hardened **Nextcloud 31 (`nextcloud:31-apache`)** collaboration suite for the **Stratum Sovereign Multi-Tenant Architecture (`v3.1.0` suite / `3.1.0` component)** under **Apache-2.0**.

## Supported Deployment Modes (2 Modes — NO `delegated`)
Because Nextcloud requires stateful POSIX file locks, background `cron`, and `notify_push` WebSocket synchronization across a shared persistent volume alongside private PostgreSQL + Valkey 8.1 engines, `delegated` mode is intentionally omitted (`stratum-core/tests/validate_specs.py` rejects `delegated`):

1. **`isolated`** (`--profile isolated`):
   - **Dual-homed web only:** `app-isolated` attaches to `tenant_network` (`external: true`, `stratum_${TENANT_ORG}_internal`, aliases `nextcloud`, `nextcloud-app`, `app-${APP_PROJECT:-nextcloud}`, `stratum-app-${APP_PROJECT:-nextcloud}`) and `app_internal` (`internal: true`, `enable_ipv6: false`). `TENANT_ORG` is required.
   - **Confined workers & engines (`app_internal` only):** `cron-isolated`, `push-isolated`, private `postgres:16-alpine` (`scram-sha-256`), and private `valkey/valkey:8.1-alpine` ACL never join `tenant_network`.
   - **Single-org deployments** run one `stratum-org` instance (`<org>`) + `tunnel/` bay, then deploy `stratum-nextcloud` in `--profile isolated`.
2. **`test`** (`--profile test`):
   - Local/CI self-contained stack inside `app_internal` (`internal: true`) plus `test_local` (`enable_icc: false`).
   - `app-test` binds strictly to `127.0.0.1:${APP_LOCAL_PORT:-8080}:80` (**Zero Public Ports** loopback exception). Never bind `0.0.0.0` or `::`.
3. **Optional Web-Only Outbound Override (`docker-compose.outbound.yml`, OFF by default):**
   - Attaches **exclusively `app-isolated`** (`profiles: ["isolated"]`) to external `stratum_outbound` (`enable_icc=false`, `DOCKER-USER` restricted). Never attaches `cron-*`, `push-*`, `postgres`, `valkey`, or `test`.

## Critical Invariants & Valkey 8.1 ACL Contract
- Every service in `docker-compose.yml` and `docker-compose.outbound.yml` MUST declare an explicit `profiles:` list (`isolated` and/or `test`). Shared engines (`postgres`, `valkey`) use `profiles: [isolated, test]`, omit `-isolated`/`-test` container suffixes, and omit static `stratum.mode` labels.
- **Valkey 8.1 ACL (`valkey/valkey:8.1-alpine`, BSD-3-Clause):**
  - `user: "999:1000"`, `read_only: true`, `--aclfile /tmp/users.acl` (`chmod 600`).
  - `user default off` (anonymous/default access disabled).
  - `user healthcheck on >$VALKEY_HEALTHCHECK_PASSWORD -@all +ping` (strict left-to-right rule order!).
  - App user `${CACHE_USER:-${TENANT_ORG:-tenant}_${APP_PROJECT:-nextcloud}}` authenticates via `REDIS_HOST_USER` / `REDIS_HOST_PASSWORD` (supported natively by `nextcloud:31-apache`'s `/usr/src/nextcloud/config/redis.config.php` and `/entrypoint.sh`) and `REDIS_URL="redis://user:pass@valkey:6379"` in `notify_push`, with `-@dangerous -acl -config -module -debug -shutdown -save -bgsave -bgrewriteaof -replicaof -slaveof -keys`.
- **Internal `/push` Proxy & Trusted Proxies:** Apache proxies `/push/*` internally to `push:7867` (`app_internal`). `Dockerfile` (`remoteip.conf`) and `scripts/init-nextcloud.sh` (`trusted_proxies`) trust `172.16.0.0/12`, `10.200.0.0/16` (Stratum daemon pool), `10.201.0.0/16` (`stratum_dmz`), loopback, and offline Cloudflare CIDRs (`FETCH_CLOUDFLARE_IPS=false`).
- **Hardening & Build Context:** `no-new-privileges:true`, `cap_drop: [ALL]` (+ minimal capabilities where required), `init: true`, `AUDITORIA*.md` ignored in `.gitignore`, `.env*` excluded in `.dockerignore`, zero `:latest` tags, and 1:1 `.env.example` <-> `docker-compose*.yml` variable parity.

## Validation Commands
```bash
# Validate both allowed modes + outbound override
for p in isolated test; do
  docker compose --env-file .env.example --profile "$p" config --quiet
done
docker compose --env-file .env.example -f docker-compose.yml -f docker-compose.outbound.yml --profile isolated config --quiet

# Linters & Suite Specification Validator
docker run --rm -v "$(pwd):/repo:ro" hadolint/hadolint:v2.12.0-alpine hadolint /repo/Dockerfile
docker run --rm -v "$(pwd):/mnt:ro" koalaman/shellcheck:v0.10.0 /mnt/scripts/*.sh
docker run --rm -v "$(pwd)/..:/work" -w /work python:3.12-alpine sh -c "pip install -q pyyaml && python -B stratum-core/tests/validate_specs.py"
```

## Ownership & Version
- **Revision:** `3.1.0` (`nextcloud:31-apache`, `postgres:16-alpine`, `valkey/valkey:8.1-alpine`)
- **Architect, Designer & Project Owner:** Sandra Gabriela Puerto Torres (SGPT) / Isora Cloud Group *(architect and designer; not the code creator)* — [https://stratum.isora.com.co](https://stratum.isora.com.co)
- **Code Generation & AI Engineering:** Google Antigravity AI · DeepSeek *(initial v1 code generation)*
- **License:** Apache-2.0 (`LICENSE`; see `THIRD-PARTY-NOTICES.md` for AGPL-3.0 / PHP / PostgreSQL / BSD-3-Clause notices).
