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
# Revision .......... 3.1.0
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
# 2. App Staging & Maintenance Repair (Runs Maintenance Only on Existing Installs)
# ----------------------------------------------------------------------------
stage_packaged_apps() {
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

apply_maintenance_and_repair() {
    echo "[Stratum-Init] -> Running automated self-healing & database consistency checks..."
    run_occ maintenance:repair --no-interaction || true
    if [ "${ENABLE_MISSING_INDICES:-true}" = "true" ]; then
        run_occ db:add-missing-indices --no-interaction || true
        run_occ db:add-missing-columns --no-interaction || true
        run_occ db:add-missing-primary-keys --no-interaction || true
    fi
}

# ----------------------------------------------------------------------------
# 3. Primary Architecture Configuration (Runs Atomically on First Boot)
# ----------------------------------------------------------------------------
apply_initial_configuration() {
    echo "[Stratum-Init] -> Applying initial system architecture configuration (offline-first, atomic import)..."

    local proxies_nl=""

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
                proxies_nl="${proxies_nl}${ip}"$'\n'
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
                proxies_nl="${proxies_nl}${ip}"$'\n'
            fi
        done
        set +f

        # Cloudflare Zero Trust / WARP egress subnet
        proxies_nl="${proxies_nl}104.28.0.0/14"$'\n'
    fi

    # B. Register scoped Docker & Stratum internal bridge pools (daemon + DMZ + loopback)
    if [ "${TRUST_DOCKER_SUBNETS:-true}" = "true" ]; then
        proxies_nl="${proxies_nl}172.16.0.0/12"$'\n'
        proxies_nl="${proxies_nl}10.200.0.0/16"$'\n'
        proxies_nl="${proxies_nl}10.201.0.0/16"$'\n'
        proxies_nl="${proxies_nl}127.0.0.1/32"$'\n'
    fi

    # C. Register custom user-defined trusted proxy CIDRs (glob-safe & validated)
    if [ -n "${ADDITIONAL_TRUSTED_PROXIES:-}" ]; then
        set -f
        for custom_ip in ${ADDITIONAL_TRUSTED_PROXIES//,/ }; do
            if is_valid_cidr_or_ip "$custom_ip"; then
                proxies_nl="${proxies_nl}${custom_ip}"$'\n'
            else
                echo "[Stratum-Init] Warning: Skipping invalid ADDITIONAL_TRUSTED_PROXIES entry '${custom_ip}'." >&2
            fi
        done
        set +f
    fi

    # D. Atomic configuration import (APCu/Valkey locking via redis.config.php, trusted proxies/domains, retention & apps)
    local import_json="/tmp/stratum_config_import.json"
    local has_preview="false" has_push="false"
    if [ "${ENABLE_PREVIEW_GENERATOR:-true}" = "true" ]; then
        ensure_packaged_app_staged "previewgenerator"
        if [ -d /var/www/html/custom_apps/previewgenerator ] || [ -d /var/www/html/apps/previewgenerator ]; then
            has_preview="true"
        else
            echo "[Stratum-Init] Notice: previewgenerator not packaged in image; skipping offline activation."
        fi
    fi
    if [ "${ENABLE_NOTIFY_PUSH:-true}" = "true" ]; then
        ensure_packaged_app_staged "notify_push"
        if [ -d /var/www/html/custom_apps/notify_push ] || [ -d /var/www/html/apps/notify_push ]; then
            has_push="true"
            local arch push_bin
            arch="$(uname -m)"
            [ "$arch" = "arm64" ] && arch="aarch64"
            push_bin="/var/www/html/custom_apps/notify_push/bin/${arch}/notify_push"
            if [ -f "$push_bin" ]; then
                chmod +x "$push_bin" 2>/dev/null || true
                echo "[Stratum-Init] Verified executable permissions on $push_bin"
            fi
        else
            echo "[Stratum-Init] Notice: notify_push not packaged in image; skipping offline activation."
        fi
    fi

    STRATUM_TRUSTED_PROXIES="$proxies_nl" \
    STRATUM_HAS_PREVIEW="$has_preview" \
    STRATUM_HAS_PUSH="$has_push" \
    php <<'PHP' > "$import_json"
<?php
        $envStr = static function (string $k, string $default = ""): string {
            $v = getenv($k);
            return ($v !== false && $v !== "") ? $v : $default;
        };
        $envBool = static function (string $k, string $default): bool {
            $v = getenv($k);
            return strtolower(($v !== false && $v !== "") ? $v : $default) === "true";
        };
        $envInt = static function (string $k, int $default): int {
            $v = getenv($k);
            return ($v !== false && $v !== "") ? (int)$v : $default;
        };

        $proxies = array_values(array_filter(array_map("trim", explode("\n", $envStr("STRATUM_TRUSTED_PROXIES")))));
        $domains = [];
        $ncDomain = $envStr("NC_DOMAIN");
        if ($ncDomain !== "") {
            $domains[] = $ncDomain;
        }
        foreach (["app", "nextcloud", "app-" . $envStr("APP_PROJECT", "nextcloud"), "localhost", "127.0.0.1"] as $alias) {
            if (!in_array($alias, $domains, true)) {
                $domains[] = $alias;
            }
        }

        $system = [
            "forwarded_for_headers" => ["HTTP_X_FORWARDED_FOR"],
            "trusted_proxies" => $proxies,
            "trusted_domains" => $domains,
            "memcache.local" => "\\OC\\Memcache\\APCu",
            "memcache.distributed" => "\\OC\\Memcache\\Redis",
            "memcache.locking" => "\\OC\\Memcache\\Redis",
            "trashbin_retention_obligation" => $envStr("NC_TRASHBIN_RETENTION", "auto, 30"),
            "versions_retention_obligation" => $envStr("NC_VERSIONS_RETENTION", "auto, 30"),
            "activity_expire_days" => $envInt("NC_ACTIVITY_RETENTION", 14),
            "logfile" => $envStr("NC_LOGFILE", "/var/www/html/config/nextcloud.log"),
            "log_rotate_size" => $envInt("NC_LOG_ROTATE_SIZE", 104857600),
            "filelocking.enabled" => true,
            "enable_previews" => true,
            "preview_max_x" => 2048,
            "preview_max_y" => 2048,
            "preview_max_filesize_image" => 50,
            "cookie_samesite" => $envStr("NC_COOKIE_SAMESITE", "Lax"),
            "maintenance_window_start" => $envInt("NC_MAINTENANCE_WINDOW", 1),
            "upgrade.disable-web" => $envBool("NC_DISABLE_WEB_UPGRADE", "true"),
            "check_for_working_wellknown_setup" => false,
            "allow_local_remote_servers" => $envBool("NC_ALLOW_LOCAL_REMOTE_SERVERS", "false"),
        ];

        $phoneRegion = $envStr("NC_PHONE_REGION");
        if ($phoneRegion !== "") {
            $system["default_phone_region"] = $phoneRegion;
        }

        $apps = [];
        if ($envStr("STRATUM_HAS_PREVIEW") === "true") {
            $apps["previewgenerator"] = [
                "squareSizes" => $envStr("PREVIEW_SQUARE_SIZES", "32 256"),
                "widthSizes" => $envStr("PREVIEW_WIDTH_SIZES", "256 384"),
                "heightSizes" => $envStr("PREVIEW_HEIGHT_SIZES", "256"),
            ];
        }
        if ($envStr("STRATUM_HAS_PUSH") === "true") {
            $overwriteCli = $envStr("OVERWRITECLIURL");
            if ($overwriteCli !== "") {
                $apps["notify_push"] = ["base_endpoint" => rtrim($overwriteCli, "/") . "/push"];
            } elseif ($ncDomain !== "") {
                $apps["notify_push"] = ["base_endpoint" => "https://" . $ncDomain . "/push"];
            }
        }

        $payload = ["system" => $system];
        if (!empty($apps)) {
            $payload["apps"] = $apps;
        }
        echo json_encode($payload, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES) . "\n";
PHP
    chmod 644 "$import_json"

    echo "[Stratum-Init] -> Importing system, proxy trust, APCu/Valkey caching & lifecycle config..."
    run_occ config:import "$import_json"
    rm -f "$import_json"

    # Unattended System Cron Scheduler & Build-Packaged Apps Activation
    echo "[Stratum-Init] -> Enabling system background cron scheduler (background:cron)..."
    run_occ background:cron
    if [ "$has_preview" = "true" ]; then
        echo "[Stratum-Init] -> Enabling pre-packaged previewgenerator extension..."
        run_occ app:enable previewgenerator 2>/dev/null || true
    fi
    if [ "$has_push" = "true" ]; then
        echo "[Stratum-Init] -> Enabling pre-packaged notify_push WebSocket daemon..."
        run_occ app:enable notify_push 2>/dev/null || true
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

    stage_packaged_apps

    if [ -f "$INIT_FLAG" ]; then
        apply_maintenance_and_repair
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
