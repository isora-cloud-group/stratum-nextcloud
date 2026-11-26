# ============================================================================
# STRATUM-CORE — Nextcloud Enterprise Workload Container Builder
# Repository: stratum-nextcloud
# Isolation by design, not by discipline.
# ============================================================================
#
# Component ......... nextcloud
# Function .......... Hardened Nextcloud 31-apache runtime with build-time
#                     packaged apps (previewgenerator, notify_push), offline
#                     Cloudflare CIDR lists, PHP OPCache/APCu/phpredis (Valkey
#                     RESP compatibility), Apache RemoteIP & internal /push
#                     WebSocket proxy, MPM Prefork bounds, and -dev purge.
# Artifact .......... Dockerfile
# Revision .......... 3.1.0
# Status ............ Production (Zero Runtime Egress)
# ============================================================================

ARG NEXTCLOUD_VERSION=31-apache
FROM nextcloud:${NEXTCLOUD_VERSION}

ARG TARGETARCH
ARG PREVIEWGENERATOR_VERSION=5.9.0
ARG PREVIEWGENERATOR_SHA256=faf27587fc3138ec265a68fa8127d7bfb520b118f07a56e8150c07a44e7779f6
ARG NOTIFY_PUSH_VERSION=1.4.2
ARG NOTIFY_PUSH_SHA256=4bd2d62de2de3814e399297bc2443ed127a3ca730e540976a959c0b5a89cc380
ARG ENABLE_IMAGEMAGICK_PDF=false

ENV DEBIAN_FRONTEND=noninteractive
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# ----------------------------------------------------------------------------
# 1. Runtime Libraries, PHP Extensions (bz2, smbclient) & -dev Build Purge
# ----------------------------------------------------------------------------
# hadolint ignore=DL3008
RUN set -eux; \
    savedAptMark="$(apt-mark showmanual)"; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        curl \
        ffmpeg \
        gosu \
        imagemagick \
        libbz2-dev \
        libsmbclient-dev \
        procps \
        smbclient \
        tini; \
    docker-php-ext-install -j"$(nproc)" bz2; \
    pecl install smbclient; \
    docker-php-ext-enable smbclient; \
    rm -rf /tmp/pear; \
    apt-mark auto '.*' > /dev/null; \
    printf '%s\n' "$savedAptMark" curl ffmpeg gosu imagemagick procps smbclient tini | xargs -rt apt-mark manual; \
    ldd "$(php -r 'echo ini_get("extension_dir");')"/*.so \
        | awk '/=>/ { so = $(NF-1); if (index(so, "/usr/local/") == 1) { next }; gsub("^/(usr/)?", "", so); print so }' \
        | sort -u \
        | xargs -rt dpkg-query --search \
        | awk 'sub(":$", "", $1) { print $1 }' \
        | sort -u \
        | xargs -rt apt-mark manual; \
    apt-get purge -y --auto-remove -o APT::AutoRemove::RecommendsImportant=false; \
    rm -rf /var/lib/apt/lists/*

# ----------------------------------------------------------------------------
# 2. ImageMagick PDF Policy Hardening (Disabled by Default — Opt-In Build Arg)
# ----------------------------------------------------------------------------
RUN set -eux; \
    if [ "${ENABLE_IMAGEMAGICK_PDF}" = "true" ]; then \
        for pol in /etc/ImageMagick-6/policy.xml /etc/ImageMagick-7/policy.xml; do \
            if [ -f "$pol" ]; then \
                sed -i 's/<policy domain="coder" rights="none" pattern="PDF" \/>/<policy domain="coder" rights="read" pattern="PDF" \/>/g' "$pol"; \
            fi; \
        done; \
    fi

# ----------------------------------------------------------------------------
# 3. Apache Hardening, MPM Prefork, RemoteIP & Internal /push Proxy
# ----------------------------------------------------------------------------
RUN set -eux; \
    a2enmod remoteip headers rewrite ssl proxy proxy_http proxy_wstunnel; \
    { \
        echo 'RemoteIPHeader X-Forwarded-For'; \
        echo 'RemoteIPInternalProxy 172.16.0.0/12'; \
        echo 'RemoteIPInternalProxy 10.200.0.0/16'; \
        echo 'RemoteIPInternalProxy 10.201.0.0/16'; \
        echo 'RemoteIPInternalProxy 127.0.0.1'; \
        echo 'RemoteIPInternalProxy ::1'; \
    } > /etc/apache2/conf-available/remoteip.conf; \
    { \
        echo 'ServerTokens Prod'; \
        echo 'ServerSignature Off'; \
        echo 'TraceEnable Off'; \
        echo 'Timeout 600'; \
        echo 'KeepAlive On'; \
        echo 'MaxKeepAliveRequests 100'; \
        echo 'KeepAliveTimeout 5'; \
    } > /etc/apache2/conf-available/stratum-security.conf; \
    { \
        echo '<IfModule mpm_prefork_module>'; \
        echo '    StartServers             4'; \
        echo '    MinSpareServers          4'; \
        echo '    MaxSpareServers          8'; \
        echo '    MaxRequestWorkers        20'; \
        echo '    MaxConnectionsPerChild   10000'; \
        echo '</IfModule>'; \
    } > /etc/apache2/conf-available/stratum-mpm.conf; \
    { \
        echo '# Internal reverse proxy for isolated & test profiles where push lives in app_internal'; \
        echo 'ProxyPreserveHost On'; \
        echo 'ProxyPass /push/ws ws://push:7867/ws retry=0'; \
        echo 'ProxyPass /push/ http://push:7867/ retry=0'; \
        echo 'ProxyPassReverse /push/ http://push:7867/'; \
    } > /etc/apache2/conf-available/stratum-push-proxy.conf; \
    a2enconf remoteip stratum-security stratum-mpm

# ----------------------------------------------------------------------------
# 4. Enterprise PHP & OPCache Tuning (00- prefix allows env override precedence)
# ----------------------------------------------------------------------------
RUN { \
    echo 'memory_limit = 1024M'; \
    echo 'upload_max_filesize = 16G'; \
    echo 'post_max_size = 16G'; \
    echo 'max_execution_time = 3600'; \
    echo 'max_input_time = 3600'; \
    echo 'output_buffering = 0'; \
    echo 'apc.enable_cli = 1'; \
    echo 'opcache.enable = 1'; \
    echo 'opcache.enable_cli = 1'; \
    echo 'opcache.interned_strings_buffer = 32'; \
    echo 'opcache.max_accelerated_files = 10000'; \
    echo 'opcache.memory_consumption = 256'; \
    echo 'opcache.save_comments = 1'; \
    echo 'opcache.revalidate_freq = 1'; \
} > /usr/local/etc/php/conf.d/00-stratum-performance.ini

# ----------------------------------------------------------------------------
# 5. Build-Time App Packaging (CON-05: Zero Runtime App Store Downloads)
# ----------------------------------------------------------------------------
# Pre-packages verified Nextcloud 31 releases of previewgenerator & notify_push
# into /opt/stratum-apps and /usr/src/nextcloud/custom_apps. If building in an
# offline environment without internet access, download failure logs a clean notice
# without breaking offline builds; if download succeeds, SHA256 is mandatory.
RUN set -eux; \
    mkdir -p /opt/stratum-apps /usr/src/nextcloud/custom_apps /etc/stratum; \
    install_app() { \
        local app_name="$1" url="$2" sha="$3" tmp_tgz="/tmp/${1}.tar.gz"; \
        if curl -fsSL --retry 3 --connect-timeout 15 -o "$tmp_tgz" "$url"; then \
            echo "${sha}  ${tmp_tgz}" | sha256sum -c -; \
            tar -xzf "$tmp_tgz" -C /opt/stratum-apps; \
            cp -a "/opt/stratum-apps/${app_name}" "/usr/src/nextcloud/custom_apps/${app_name}"; \
            rm -f "$tmp_tgz"; \
        else \
            echo "[Stratum-Build] Notice: Offline build or download unavailable for ${app_name}; build-time pre-packaging skipped." >&2; \
            rm -f "$tmp_tgz"; \
        fi; \
    }; \
    install_app "previewgenerator" \
        "https://github.com/nextcloud-releases/previewgenerator/releases/download/v${PREVIEWGENERATOR_VERSION}/previewgenerator-v${PREVIEWGENERATOR_VERSION}.tar.gz" \
        "${PREVIEWGENERATOR_SHA256}"; \
    install_app "notify_push" \
        "https://github.com/nextcloud-releases/notify_push/releases/download/v${NOTIFY_PUSH_VERSION}/notify_push-v${NOTIFY_PUSH_VERSION}.tar.gz" \
        "${NOTIFY_PUSH_SHA256}"; \
    if [ -d /opt/stratum-apps/notify_push/bin ]; then \
        case "${TARGETARCH:-amd64}" in \
            amd64) NP_ARCH="x86_64" ;; \
            arm64) NP_ARCH="aarch64" ;; \
            arm)   NP_ARCH="armv7" ;; \
            *)     NP_ARCH="x86_64" ;; \
        esac; \
        chmod +x /opt/stratum-apps/notify_push/bin/*/notify_push /usr/src/nextcloud/custom_apps/notify_push/bin/*/notify_push 2>/dev/null || true; \
        echo "[Stratum-Build] Pre-packaged notify_push binaries (TARGETARCH=${TARGETARCH:-amd64}, mapped=${NP_ARCH})."; \
    fi; \
    chown -R www-data:root /opt/stratum-apps /usr/src/nextcloud/custom_apps

# ----------------------------------------------------------------------------
# 6. Static Offline Cloudflare IP Lists (Zero Runtime Egress Default)
# ----------------------------------------------------------------------------
RUN { \
    printf '%s\n' \
        173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22 \
        141.101.64.0/18 108.162.192.0/18 190.93.240.0/20 188.114.96.0/20 \
        197.234.240.0/22 198.41.128.0/17 162.158.0.0/15 104.16.0.0/13 \
        104.24.0.0/14 172.64.0.0/13 131.0.72.0/22; \
} > /etc/stratum/cloudflare-ips-v4.txt \
    && { \
    printf '%s\n' \
        2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32 \
        2405:8100::/32 2a06:98c0::/29 2c0f:f248::/32; \
} > /etc/stratum/cloudflare-ips-v6.txt

# ----------------------------------------------------------------------------
# 7. Baked Entrypoint & Initialization Hooks + Directory Normalization
# ----------------------------------------------------------------------------
RUN mkdir -p /docker-entrypoint-hooks.d/before-starting /var/www/html/data /var/www/html/custom_apps \
    && chown -R www-data:www-data /var/www/html
COPY scripts/init-nextcloud.sh /docker-entrypoint-hooks.d/before-starting/init-nextcloud.sh
COPY scripts/stratum-entrypoint.sh /usr/local/bin/stratum-entrypoint.sh
RUN chmod +x /docker-entrypoint-hooks.d/before-starting/init-nextcloud.sh /usr/local/bin/stratum-entrypoint.sh

EXPOSE 80

HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
    CMD curl -fsS http://127.0.0.1:80/status.php || exit 1

ENTRYPOINT ["/usr/local/bin/stratum-entrypoint.sh"]
CMD ["apache2-foreground"]
