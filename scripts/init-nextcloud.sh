#!/bin/bash
# ============================================================================
# STRATUM-CORE — Nextcloud Unattended Provisioner, Scalability & Self-Healing
# Repository: stratum-nextcloud
# Isolation by design, not by discipline.
# ============================================================================
#
# Component ......... init-nextcloud.sh
# Function .......... 100% Unattended, self-healing automated configuration of:
#                     - Reverse proxy trust chain (Cloudflare, WARP, Docker)
#                     - High-concurrency Redis locking & APCu local cache
#                     - System background cron scheduler (background:cron)
#                     - Automated disk hygiene (trash, version & activity auto-prune)
#                     - Database index tuning & cold-start repair
#                     - Autonomous background watchdog for delayed initial boots
#                     - Preview generator scaling & notify_push WebSockets
# Revision .......... 2.4.0
# Status ............ Production (Unattended & Scalable)
# ============================================================================

set -euo pipefail

INIT_FLAG="/var/www/html/data/.stratum_initialized"
LOCK_FILE="/tmp/stratum_init.lock"

# ----------------------------------------------------------------------------
# 1. Helper Functions
# ----------------------------------------------------------------------------

# Secure OCC execution preventing shell injection and user mismatch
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

# Verifies if Nextcloud core is fully installed and operational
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

    # Ensure executable permissions on notify_push binary across custom_apps and apps
    local push_bin
    push_bin="$(find /var/www/html/custom_apps /var/www/html/apps -name notify_push -type f 2>/dev/null | head -n 1 || true)"
    if [ -n "$push_bin" ] && [ -f "$push_bin" ]; then
        chmod +x "$push_bin" 2>/dev/null || true
    fi

    # Apply dynamic Apache MPM Prefork concurrency limits if defined by operator
    if [ -n "${APACHE_MAX_REQUEST_WORKERS:-}" ] && [ -f /etc/apache2/conf-available/stratum-mpm.conf ]; then
        sed -i "s/MaxRequestWorkers .*/MaxRequestWorkers ${APACHE_MAX_REQUEST_WORKERS}/" /etc/apache2/conf-available/stratum-mpm.conf 2>/dev/null || true
    fi
}

# ----------------------------------------------------------------------------
# 3. Primary Architecture Configuration (Runs on First Boot)
# ----------------------------------------------------------------------------
apply_initial_configuration() {
    echo "[Stratum-Init] -> Applying initial system architecture configuration..."

    # Reverse Proxy Chain & Client Real IP Preservation
    run_occ config:system:set forwarded_for_headers 0 --value='HTTP_X_FORWARDED_FOR'

    local idx=0

    # A. Register Cloudflare Edge & WARP ranges (IPv4 and IPv6)
    if [ "${TRUST_CLOUDFLARE_IPS:-true}" = "true" ]; then
        echo "[Stratum-Init] -> Registering Cloudflare Edge & WARP IP CIDRs..."
        local cf_ips_v4
        cf_ips_v4="$(curl -sf --connect-timeout 5 https://www.cloudflare.com/ips-v4 || true)"

        if [ -n "$cf_ips_v4" ]; then
            for ip in $cf_ips_v4; do
                run_occ config:system:set trusted_proxies $idx --value="$ip"
                idx=$((idx+1))
            done
        else
            echo "[Stratum-Init] Notice: Using fallback Cloudflare IPv4 CIDR list."
            for ip in 173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22 141.101.64.0/18 108.162.192.0/18 190.93.240.0/20 188.114.96.0/20 197.234.240.0/22 198.41.128.0/17 162.158.0.0/15 104.16.0.0/13 104.24.0.0/14 172.64.0.0/13 131.0.72.0/22; do
                run_occ config:system:set trusted_proxies $idx --value="$ip"
                idx=$((idx+1))
            done
        fi

        local cf_ips_v6
        cf_ips_v6="$(curl -sf --connect-timeout 5 https://www.cloudflare.com/ips-v6 || true)"
        if [ -n "$cf_ips_v6" ]; then
            for ip in $cf_ips_v6; do
                run_occ config:system:set trusted_proxies $idx --value="$ip"
                idx=$((idx+1))
            done
        else
            for ip in 2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32 2405:8100::/32 2a06:98c0::/29 2c0f:f248::/32; do
                run_occ config:system:set trusted_proxies $idx --value="$ip"
                idx=$((idx+1))
            done
        fi

        # Cloudflare Zero Trust / WARP egress subnet
        run_occ config:system:set trusted_proxies $idx --value='104.28.0.0/14'
        idx=$((idx+1))
    fi

    # B. Register Docker & RFC 1918 private subnets
    if [ "${TRUST_DOCKER_SUBNETS:-true}" = "true" ]; then
        run_occ config:system:set trusted_proxies $idx --value='172.16.0.0/12'
        idx=$((idx+1))
        run_occ config:system:set trusted_proxies $idx --value='10.0.0.0/8'
        idx=$((idx+1))
        run_occ config:system:set trusted_proxies $idx --value='192.168.0.0/16'
        idx=$((idx+1))
        run_occ config:system:set trusted_proxies $idx --value='127.0.0.1/32'
        idx=$((idx+1))
    fi

    # C. Register custom user-defined trusted proxy CIDRs
    if [ -n "${ADDITIONAL_TRUSTED_PROXIES:-}" ]; then
        for custom_ip in ${ADDITIONAL_TRUSTED_PROXIES//,/ }; do
            run_occ config:system:set trusted_proxies $idx --value="$custom_ip"
            idx=$((idx+1))
        done
    fi

    # D. Internal Container Aliases in trusted_domains (Prevents notify_push 400 Bad Request)
    run_occ config:system:set trusted_domains 1 --value="app"
    run_occ config:system:set trusted_domains 2 --value="localhost"
    run_occ config:system:set trusted_domains 3 --value="127.0.0.1"
    if [ -n "${NC_DOMAIN:-}" ]; then
        run_occ config:system:set trusted_domains 0 --value="${NC_DOMAIN}"
    fi

    # High-Concurrency Caching & Transactional Locking (Redis + APCu)
    echo "[Stratum-Init] -> Configuring APCu local cache & Redis distributed locking..."
    run_occ config:system:set memcache.local --value='\OC\Memcache\APCu'
    run_occ config:system:set memcache.distributed --value='\OC\Memcache\Redis'
    run_occ config:system:set memcache.locking --value='\OC\Memcache\Redis'

    # Unattended System Cron Scheduler
    echo "[Stratum-Init] -> Enabling system background cron scheduler (background:cron)..."
    run_occ background:cron

    # Unattended Disk Hygiene & Auto-Pruning (Prevents disk saturation)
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
    run_occ config:system:set cookie_samesite --value="${NC_COOKIE_SAMESITE:-None}"
    run_occ config:system:set maintenance_window_start --value="${NC_MAINTENANCE_WINDOW:-1}" --type=integer
    run_occ config:system:set upgrade.disable-web --value="${NC_DISABLE_WEB_UPGRADE:-true}" --type=boolean
    run_occ config:system:set check_for_working_wellknown_setup --value=false --type=boolean

    # SSRF Protection: block outbound requests to internal subnets unless explicitly enabled by operator
    run_occ config:system:set allow_local_remote_servers --value="${NC_ALLOW_LOCAL_REMOTE_SERVERS:-false}" --type=boolean

    if [ -n "${NC_PHONE_REGION:-}" ]; then
        run_occ config:system:set default_phone_region --value="${NC_PHONE_REGION}"
        echo "[Stratum-Init] Default phone region configured: ${NC_PHONE_REGION}"
    fi

    # Preview Generator App Acceleration
    if [ "${ENABLE_PREVIEW_GENERATOR:-true}" = "true" ]; then
        echo "[Stratum-Init] -> Configuring previewgenerator extension..."
        run_occ app:install previewgenerator 2>/dev/null || true
        run_occ app:enable previewgenerator 2>/dev/null || true
        run_occ config:app:set previewgenerator squareSizes --value="${PREVIEW_SQUARE_SIZES:-32 256}"
        run_occ config:app:set previewgenerator widthSizes  --value="${PREVIEW_WIDTH_SIZES:-256 384}"
        run_occ config:app:set previewgenerator heightSizes --value="${PREVIEW_HEIGHT_SIZES:-256}"
    fi

    # High-Performance WebSocket Push Daemon (notify_push)
    if [ "${ENABLE_NOTIFY_PUSH:-true}" = "true" ]; then
        echo "[Stratum-Init] -> Registering notify_push WebSocket daemon..."
        run_occ app:install notify_push 2>/dev/null || true
        run_occ app:enable notify_push 2>/dev/null || true

        local push_bin
        push_bin="$(find /var/www/html/custom_apps /var/www/html/apps -name notify_push -type f 2>/dev/null | head -n 1 || true)"
        if [ -n "$push_bin" ] && [ -f "$push_bin" ]; then
            chmod +x "$push_bin" 2>/dev/null || true
            echo "[Stratum-Init] Verified executable permissions on $push_bin"
        fi

        if [ -n "${NC_DOMAIN:-}" ]; then
            run_occ config:app:set notify_push base_endpoint --value="https://${NC_DOMAIN}/push"
        fi
    fi

    # Flag Completion
    touch "$INIT_FLAG"
    echo "[Stratum-Init] ==================================================="
    echo "[Stratum-Init] Unattended initialization completed successfully."
    echo "[Stratum-Init] ==================================================="
}

# Orchestrates execution with lock protection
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

# Check if Nextcloud is already installed and healthy right now
if is_nextcloud_installed; then
    echo "[Stratum-Init] Nextcloud installation confirmed healthy."
    execute_stratum_lifecycle
    exit 0
fi

# Otherwise, wait up to 45 seconds for core installation to commit synchronously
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

# If Nextcloud is still not installed (e.g. database still initializing or web wizard pending),
# do NOT abandon configuration! Spawn an autonomous background watchdog and exit cleanly
# so that Apache starts serving HTTP immediately.
echo "[Stratum-Init] Notice: Installation is still in progress or pending web wizard."
echo "[Stratum-Init] Spawning autonomous background watchdog daemon to complete setup upon install..."

watchdog_task() {
    WATCHDOG_MAX=900 # 15 minutes max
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
