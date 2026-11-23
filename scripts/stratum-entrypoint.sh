#!/bin/bash
# ============================================================================
# STRATUM-CORE — Nextcloud Pre-Entrypoint Proxy & Concurrency Configurator
# Repository: stratum-nextcloud
# Isolation by design, not by discipline.
# ============================================================================

set -euo pipefail

# Toggle internal Apache /push reverse proxy (enabled in isolated & test modes)
if [ "${ENABLE_INTERNAL_PUSH_PROXY:-false}" = "true" ] && [ "${ENABLE_NOTIFY_PUSH:-true}" = "true" ]; then
    a2enconf stratum-push-proxy >/dev/null 2>&1 || true
else
    a2disconf stratum-push-proxy >/dev/null 2>&1 || true
fi

# Apply validated Apache MPM Prefork MaxRequestWorkers before Apache boots
if [ -n "${APACHE_MAX_REQUEST_WORKERS:-}" ]; then
    if [[ "${APACHE_MAX_REQUEST_WORKERS}" =~ ^[1-9][0-9]*$ ]] && [ -f /etc/apache2/conf-available/stratum-mpm.conf ]; then
        sed -i "s/MaxRequestWorkers .*/MaxRequestWorkers        ${APACHE_MAX_REQUEST_WORKERS}/" /etc/apache2/conf-available/stratum-mpm.conf
    else
        echo "[Stratum-Entrypoint] Warning: Ignoring invalid APACHE_MAX_REQUEST_WORKERS='${APACHE_MAX_REQUEST_WORKERS}'." >&2
    fi
fi

exec /entrypoint.sh "$@"
