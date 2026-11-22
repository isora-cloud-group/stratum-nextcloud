#!/bin/bash
# ============================================================================
# STRATUM-CORE — Nextcloud Unattended Provisioner, Scalability & Self-Healing
# Repository: stratum-nextcloud
# Isolation by design, not by discipline.
# ============================================================================
#
# Component ......... init-nextcloud.sh
# Function .......... 100% Unattended, offline-first automated configuration of:
#                     - Reverse proxy trust chain (offline Cloudflare CIDRs + Docker)
#                     - High-concurrency Valkey locking & APCu local cache (phpredis)
#                     - System background cron scheduler (background:cron)
#                     - Automated disk hygiene (trash, version & activity auto-prune)
#                     - Database index tuning & cold-start repair
#                     - Autonomous background watchdog for delayed initial boots
#                     - Build-packaged previewgenerator & notify_push activation
# Revision .......... 3.0.0
# Status ............ Production (Zero Runtime Egress Default)
# ============================================================================

set -euo pipefail

INIT_FLAG="/var/www/html/data/.stratum_initialized"
LOCK_FILE="/tmp/stratum_init.lock"

# ----------------------------------------------------------------------------
# 1. Helper Functions
# ----------------------------------------------------------------------------

run_occ() {
    if [ ! -f /var/www/html/occ ]; then
        return 1
    fi
    if [ "$(id -u)" = "0" ]; then
        if command -v gosu >/dev/null 2>&1; then
            gosu www-data php /var/www/html/occ "$@"
        else
            su -s /bin/sh www-data -c 'exec php /var/www/html/occ "$@"' -- "$@"
        fi
    else
        php /var/www/html/occ "$@"
    fi
}

is_nextcloud_installed() {
    if [ -f /var/www/html/config/config.php ]; then
        local status_out
        status_out="$(run_occ status 2>/dev/null || true)"
        if echo "$status_out" | grep -q "installed: true"; then
            return 0
        fi
    fi
    return 1
}

is_valid_cidr_or_ip() {
    local candidate="$1"
    if [[ "$candidate" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}(/[0-9]{1,2})?$ ]] || [[ "$candidate" =~ ^[0-9a-fA-F:]+(/[0-9]{1,3})?$ ]]; then
        return 0
    fi
    return 1
}

# Stages pre-packaged build-time apps from /opt/stratum-apps if absent in volume
ensure_packaged_app_staged() {
    local app_name="$1"
    if [ ! -d "/var/www/html/custom_apps/${app_name}" ] && [ ! -d "/var/www/html/apps/${app_name}" ]; then
        if [ -d "/opt/stratum-apps/${app_name}" ]; then
            echo "[Stratum-Init] -> Staging pre-packaged ${app_name} from /opt/stratum-apps..."
            cp -a "/opt/stratum-apps/${app_name}" "/var/www/html/custom_apps/${app_name}" 2>/dev/null || true
        fi
    fi
}

# ----------------------------------------------------------------------------
# 2. Self-Healing & Database Consistency (Runs on Every Boot)
# ----------------------------------------------------------------------------
apply_maintenance_and_repair() {
    echo "[Stratum-Init] -> Running automated self-healing & database consistency checks..."
    run_occ maintenance:repair --no-interaction || true
    if [ "${ENABLE_MISSING_INDICES:-true}" = "true" ]; then
        run_occ db:add-missing-indices --no-interaction || true
        run_occ db:add-missing-columns --no-interaction || true
        run_occ db:add-missing-primary-keys --no-interaction || true
    fi

    # Stage pre-packaged apps if upgrading an existing persistent volume
    if [ "${ENABLE_PREVIEW_GENERATOR:-true}" = "true" ]; then
        ensure_packaged_app_staged "previewgenerator"
    fi
    if [ "${ENABLE_NOTIFY_PUSH:-true}" = "true" ]; then
        ensure_packaged_app_staged "notify_push"
    fi

    # Ensure executable permissions on notify_push binaries across custom_apps and apps
    local arch
    arch="$(uname -m)"
    [ "$arch" = "arm64" ] && arch="aarch64"
    for push_bin in \
        "/var/www/html/custom_apps/notify_push/bin/${arch}/notify_push" \
        "/var/www/html/apps/notify_push/bin/${arch}/notify_push"; do
        if [ -f "$push_bin" ]; then
            chmod +x "$push_bin" 2>/dev/null || true
        fi
    done
}

# ----------------------------------------------------------------------------
# 3. Primary Architecture Configuration (Runs on First Boot)
# ----------------------------------------------------------------------------
apply_initial_configuration() {
    echo "[Stratum-Init] -> Applying initial system architecture configuration (offline-first)..."

    # Reverse Proxy Chain & Client Real IP Preservation
    run_occ config:system:set forwarded_for_headers 0 --value='HTTP_X_FORWARDED_FOR'

    local idx=0

    # A. Register Cloudflare Edge & WARP CIDRs (Offline Static List by Default)
    if [ "${TRUST_CLOUDFLARE_IPS:-true}" = "true" ]; then
        local cf_ips_v4=""
        local cf_ips_v6=""

        if [ "${FETCH_CLOUDFLARE_IPS:-false}" = "true" ]; then
            echo "[Stratum-Init] -> FETCH_CLOUDFLARE_IPS=true: querying live Cloudflare IP ranges..."
            cf_ips_v4="$(curl -fsS --connect-timeout 5 https://www.cloudflare.com/ips-v4 2>/dev/null || true)"
            cf_ips_v6="$(curl -fsS --connect-timeout 5 https://www.cloudflare.com/ips-v6 2>/dev/null || true)"
        else
            echo "[Stratum-Init] -> Registering offline pre-packaged Cloudflare Edge & WARP CIDRs..."
        fi

        if [ -z "$cf_ips_v4" ] && [ -r /etc/stratum/cloudflare-ips-v4.txt ]; then
            cf_ips_v4="$(cat /etc/stratum/cloudflare-ips-v4.txt)"
        fi
        if [ -z "$cf_ips_v4" ]; then
            cf_ips_v4="173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22 141.101.64.0/18 108.162.192.0/18 190.93.240.0/20 188.114.96.0/20 197.234.240.0/22 198.41.128.0/17 162.158.0.0/15 104.16.0.0/13 104.24.0.0/14 172.64.0.0/13 131.0.72.0/22"
        fi

        set -f
        for ip in $cf_ips_v4; do
            if is_valid_cidr_or_ip "$ip"; then
                run_occ config:system:set trusted_proxies "$idx" --value="$ip"
                idx=$((idx+1))
            fi
        done

        if [ -z "$cf_ips_v6" ] && [ -r /etc/stratum/cloudflare-ips-v6.txt ]; then
            cf_ips_v6="$(cat /etc/stratum/cloudflare-ips-v6.txt)"
        fi
        if [ -z "$cf_ips_v6" ]; then
            cf_ips_v6="2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32 2405:8100::/32 2a06:98c0::/29 2c0f:f248::/32"
        fi

        for ip in $cf_ips_v6; do
            if is_valid_cidr_or_ip "$ip"; then
                run_occ config:system:set trusted_proxies "$idx" --value="$ip"
                idx=$((idx+1))
            fi
        done
        set +f

        # Cloudflare Zero Trust / WARP egress subnet
        run_occ config:system:set trusted_proxies "$idx" --value='104.28.0.0/14'
        idx=$((idx+1))
    fi

    # B. Register scoped Docker internal bridge pool (172.16.0.0/12 + loopback)
    if [ "${TRUST_DOCKER_SUBNETS:-true}" = "true" ]; then
        run_occ config:system:set trusted_proxies "$idx" --value='172.16.0.0/12'
        idx=$((idx+1))
        run_occ config:system:set trusted_proxies "$idx" --value='127.0.0.1/32'
        idx=$((idx+1))
    fi

    # C. Register custom user-defined trusted proxy CIDRs (glob-safe & validated)
    if [ -n "${ADDITIONAL_TRUSTED_PROXIES:-}" ]; then
        set -f
        for custom_ip in ${ADDITIONAL_TRUSTED_PROXIES//,/ }; do
            if is_valid_cidr_or_ip "$custom_ip"; then
                run_occ config:system:set trusted_proxies "$idx" --value="$custom_ip"
                idx=$((idx+1))
            else
                echo "[Stratum-Init] Warning: Skipping invalid ADDITIONAL_TRUSTED_PROXIES entry '${custom_ip}'." >&2
            fi
        done
        set +f
    fi

    # D. Internal Container Aliases in trusted_domains (Prevents notify_push 400 Bad Request)
    if [ -n "${NC_DOMAIN:-}" ]; then
        run_occ config:system:set trusted_domains 0 --value="${NC_DOMAIN}"
    fi
    run_occ config:system:set trusted_domains 1 --value="app"
    run_occ config:system:set trusted_domains 2 --value="app-${APP_PROJECT:-nextcloud}"
    run_occ config:system:set trusted_domains 3 --value="localhost"
    run_occ config:system:set trusted_domains 4 --value="127.0.0.1"

    # High-Concurrency Caching & Transactional Locking (Valkey RESP + APCu)
    # Note: `\OC\Memcache\Redis` is the nominative phpredis driver speaking RESP2/RESP3 to Valkey 8.1.
    echo "[Stratum-Init] -> Configuring APCu local cache & Valkey distributed locking (phpredis)..."
    run_occ config:system:set memcache.local --value='\OC\Memcache\APCu'
    run_occ config:system:set memcache.distributed --value='\OC\Memcache\Redis'
    run_occ config:system:set memcache.locking --value='\OC\Memcache\Redis'

    # Unattended System Cron Scheduler
    echo "[Stratum-Init] -> Enabling system background cron scheduler (background:cron)..."
    run_occ background:cron

    # Unattended Disk Hygiene & Auto-Pruning
    echo "[Stratum-Init] -> Setting automated file lifecycle & storage retention policies..."
    run_occ config:system:set trashbin_retention_obligation --value="${NC_TRASHBIN_RETENTION:-auto, 30}"
    run_occ config:system:set versions_retention_obligation --value="${NC_VERSIONS_RETENTION:-auto, 30}"
    run_occ config:system:set activity_expire_days --value="${NC_ACTIVITY_RETENTION:-14}" --type=integer
    run_occ config:system:set filelocking.enabled --value=true --type=boolean
    run_occ config:system:set enable_previews --value=true --type=boolean
    run_occ config:system:set preview_max_x --value=2048 --type=integer
    run_occ config:system:set preview_max_y --value=2048 --type=integer
    run_occ config:system:set preview_max_filesize_image --value=50 --type=integer

    # Security & Regional Hardening
    echo "[Stratum-Init] -> Applying security hardening & regional parameters..."
    run_occ config:system:set cookie_samesite --value="${NC_COOKIE_SAMESITE:-Lax}"
    run_occ config:system:set maintenance_window_start --value="${NC_MAINTENANCE_WINDOW:-1}" --type=integer
    run_occ config:system:set upgrade.disable-web --value="${NC_DISABLE_WEB_UPGRADE:-true}" --type=boolean
    run_occ config:system:set check_for_working_wellknown_setup --value=false --type=boolean

    # SSRF Protection: block outbound requests to internal subnets unless explicitly enabled
    run_occ config:system:set allow_local_remote_servers --value="${NC_ALLOW_LOCAL_REMOTE_SERVERS:-false}" --type=boolean

    if [ -n "${NC_PHONE_REGION:-}" ]; then
        run_occ config:system:set default_phone_region --value="${NC_PHONE_REGION}"
        echo "[Stratum-Init] Default phone region configured: ${NC_PHONE_REGION}"
    fi

    # Preview Generator Activation (Zero Runtime Download — Build-Packaged Only)
    if [ "${ENABLE_PREVIEW_GENERATOR:-true}" = "true" ]; then
        ensure_packaged_app_staged "previewgenerator"
        if [ -d /var/www/html/custom_apps/previewgenerator ] || [ -d /var/www/html/apps/previewgenerator ]; then
            echo "[Stratum-Init] -> Enabling pre-packaged previewgenerator extension..."
            run_occ app:enable previewgenerator 2>/dev/null || true
            run_occ config:app:set previewgenerator squareSizes --value="${PREVIEW_SQUARE_SIZES:-32 256}"
            run_occ config:app:set previewgenerator widthSizes  --value="${PREVIEW_WIDTH_SIZES:-256 384}"
            run_occ config:app:set previewgenerator heightSizes --value="${PREVIEW_HEIGHT_SIZES:-256}"
        else
            echo "[Stratum-Init] Notice: previewgenerator not packaged in image; skipping offline activation."
        fi
    fi

    # WebSocket Push Activation (notify_push — Build-Packaged Only)
    if [ "${ENABLE_NOTIFY_PUSH:-true}" = "true" ]; then
        ensure_packaged_app_staged "notify_push"
        if [ -d /var/www/html/custom_apps/notify_push ] || [ -d /var/www/html/apps/notify_push ]; then
            echo "[Stratum-Init] -> Enabling pre-packaged notify_push WebSocket daemon..."
            run_occ app:enable notify_push 2>/dev/null || true

            local arch push_bin
            arch="$(uname -m)"
            [ "$arch" = "arm64" ] && arch="aarch64"
            push_bin="/var/www/html/custom_apps/notify_push/bin/${arch}/notify_push"
            if [ -f "$push_bin" ]; then
                chmod +x "$push_bin" 2>/dev/null || true
                echo "[Stratum-Init] Verified executable permissions on $push_bin"
            fi

            local base_url=""
            if [ -n "${OVERWRITECLIURL:-}" ]; then
                base_url="${OVERWRITECLIURL%/}/push"
            elif [ -n "${NC_DOMAIN:-}" ]; then
                base_url="https://${NC_DOMAIN}/push"
            fi
            if [ -n "$base_url" ]; then
                run_occ config:app:set notify_push base_endpoint --value="$base_url"
            fi
        else
            echo "[Stratum-Init] Notice: notify_push not packaged in image; skipping offline activation."
        fi
    fi

    # Flag Completion
    touch "$INIT_FLAG"
    echo "[Stratum-Init] ==================================================="
    echo "[Stratum-Init] Unattended initialization completed successfully."
    echo "[Stratum-Init] ==================================================="
}

execute_stratum_lifecycle() {
    if [ -f "$LOCK_FILE" ]; then
        echo "[Stratum-Init] Notice: Initialization lock active. Another process is provisioning."
        return 0
    fi
    touch "$LOCK_FILE"
    trap 'rm -f "$LOCK_FILE"' EXIT

    apply_maintenance_and_repair

    if [ -f "$INIT_FLAG" ]; then
        echo "[Stratum-Init] Primary configuration flag present. Maintenance check completed."
        rm -f "$LOCK_FILE"
        trap - EXIT
        return 0
    fi

    apply_initial_configuration
    rm -f "$LOCK_FILE"
    trap - EXIT
}

# ----------------------------------------------------------------------------
# 4. Entrypoint Hook Execution Flow
# ----------------------------------------------------------------------------
echo "[Stratum-Init] ==================================================="
echo "[Stratum-Init] Initializing Stratum Sovereign Nextcloud Workload..."
echo "[Stratum-Init] ==================================================="

if is_nextcloud_installed; then
    echo "[Stratum-Init] Nextcloud installation confirmed healthy."
    execute_stratum_lifecycle
    exit 0
fi

echo "[Stratum-Init] Nextcloud core installation not yet committed. Awaiting auto-install..."
MAX_WAIT=45
WAITED=0
while [ $WAITED -lt $MAX_WAIT ]; do
    if is_nextcloud_installed; then
        echo "[Stratum-Init] Nextcloud core installation confirmed healthy."
        execute_stratum_lifecycle
        exit 0
    fi
    sleep 3
    WAITED=$((WAITED + 3))
done

echo "[Stratum-Init] Notice: Installation is still in progress or pending web wizard."
echo "[Stratum-Init] Spawning autonomous background watchdog daemon to complete setup upon install..."

watchdog_task() {
    WATCHDOG_MAX=900
    WATCHDOG_TIME=0
    while [ $WATCHDOG_TIME -lt $WATCHDOG_MAX ]; do
        sleep 5
        WATCHDOG_TIME=$((WATCHDOG_TIME + 5))
        if is_nextcloud_installed; then
            echo "[Stratum-Watchdog] Nextcloud core installation detected after ${WATCHDOG_TIME}s!"
            execute_stratum_lifecycle
            echo "[Stratum-Watchdog] Stratum enterprise configuration successfully applied in background."
            break
        fi
    done
    if [ $WATCHDOG_TIME -ge $WATCHDOG_MAX ]; then
        echo "[Stratum-Watchdog] Warning: Watchdog timeout reached (15m). Setup must be finalized manually."
    fi
}

if [ -w /proc/1/fd/1 ] 2>/dev/null; then
    watchdog_task >/proc/1/fd/1 2>/proc/1/fd/2 &
else
    watchdog_task &
fi

exit 0
