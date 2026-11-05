# ============================================================================
# STRATUM-CORE — Nextcloud Enterprise Workload Container Builder
# Repository: stratum-nextcloud
# Isolation by design, not by discipline.
# ============================================================================
#
# Component ......... nextcloud
# Function .......... Hardened Nextcloud application runtime with optimized
#                     PHP OPCache, APCu, Redis session caching, WebDAV tuning,
#                     Apache RemoteIP real IP preservation, MPM Prefork scaling,
#                     ImageMagick PDF preview policy, and unprivileged execution.
# Artifact .......... Dockerfile
# Revision .......... 2.4.0
# Status ............ Production (Unattended & Scalable)
# ============================================================================

ARG NEXTCLOUD_VERSION=latest
FROM nextcloud:${NEXTCLOUD_VERSION}

USER root

# Inhibit interactive prompts during package installations
ENV DEBIAN_FRONTEND=noninteractive

# ----------------------------------------------------------------------------
# 1. System Libraries & Preview Acceleration Tools
# ----------------------------------------------------------------------------
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl \
    ffmpeg \
    imagemagick \
    libmagickwand-dev \
    libgmp-dev \
    libbz2-dev \
    smbclient \
    libsmbclient-dev \
    tini \
    procps \
    ghostscript \
    gosu \
    && rm -rf /var/lib/apt/lists/*

# ----------------------------------------------------------------------------
# 2. PHP Extensions Compilation & Activation
# ----------------------------------------------------------------------------
RUN docker-php-ext-install -j$(nproc) \
    bz2 \
    gmp \
    pcntl \
    bcmath \
    && (pecl install --force imagick smbclient 2>/dev/null || true) \
    && (docker-php-ext-enable imagick smbclient 2>/dev/null || true)

# ----------------------------------------------------------------------------
# 3. ImageMagick Policy Hardening (Enables PDF previews securely)
# ----------------------------------------------------------------------------
RUN if [ -f /etc/ImageMagick-6/policy.xml ]; then \
        sed -i 's/<policy domain="coder" rights="none" pattern="PDF" \/>/<policy domain="coder" rights="read" pattern="PDF" \/>/g' /etc/ImageMagick-6/policy.xml; \
    fi; \
    if [ -f /etc/ImageMagick-7/policy.xml ]; then \
        sed -i 's/<policy domain="coder" rights="none" pattern="PDF" \/>/<policy domain="coder" rights="read" pattern="PDF" \/>/g' /etc/ImageMagick-7/policy.xml; \
    fi

# ----------------------------------------------------------------------------
# 4. Apache Hardening, MPM Prefork Scaling & RemoteIP Configuration
# ----------------------------------------------------------------------------
RUN a2enmod remoteip headers rewrite ssl \
    && { \
        echo 'RemoteIPHeader X-Forwarded-For'; \
        echo 'RemoteIPInternalProxy 10.0.0.0/8'; \
        echo 'RemoteIPInternalProxy 172.16.0.0/12'; \
        echo 'RemoteIPInternalProxy 192.168.0.0/16'; \
        echo 'RemoteIPInternalProxy 127.0.0.1'; \
        echo 'RemoteIPInternalProxy ::1'; \
    } > /etc/apache2/conf-available/remoteip.conf \
    && { \
        echo 'ServerTokens Prod'; \
        echo 'ServerSignature Off'; \
        echo 'TraceEnable Off'; \
        echo 'Timeout 600'; \
        echo 'KeepAlive On'; \
        echo 'MaxKeepAliveRequests 100'; \
        echo 'KeepAliveTimeout 5'; \
    } > /etc/apache2/conf-available/stratum-security.conf \
    && { \
        echo '<IfModule mpm_prefork_module>'; \
        echo '    StartServers             4'; \
        echo '    MinSpareServers          4'; \
        echo '    MaxSpareServers          8'; \
        echo '    MaxRequestWorkers        20'; \
        echo '    MaxConnectionsPerChild   10000'; \
        echo '</IfModule>'; \
    } > /etc/apache2/conf-available/stratum-mpm.conf \
    && a2enconf remoteip stratum-security stratum-mpm

# ----------------------------------------------------------------------------
# 5. Enterprise PHP & OPCache Performance Hardening
# ----------------------------------------------------------------------------
# Named with prefix 00- to ensure user environment overrides (memory-limit.ini) take precedence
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
# 6. Baked Initialization Hook (Ensures executable bit on all host OS)
# ----------------------------------------------------------------------------
RUN mkdir -p /docker-entrypoint-hooks.d/before-starting
COPY scripts/init-nextcloud.sh /docker-entrypoint-hooks.d/before-starting/init-nextcloud.sh
RUN chmod +x /docker-entrypoint-hooks.d/before-starting/init-nextcloud.sh

# ----------------------------------------------------------------------------
# 7. Permission & Directory Normalization
# ----------------------------------------------------------------------------
RUN mkdir -p /var/www/html/data /var/www/html/custom_apps \
    && chown -R www-data:www-data /var/www/html

EXPOSE 80

ENTRYPOINT ["/entrypoint.sh"]
CMD ["apache2-foreground"]
