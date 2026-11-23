# Manual de Operación y Despliegue — Stratum-Nextcloud
### Arquitectura Stratum Core `v3.0.0` · Revisión `3.1.0`

> **«Aislamiento por diseño, no por disciplina»**  
> *Stratum es una arquitectura de referencia y conjunto de herramientas para aislar cargas mediante **namespaces de red del kernel Linux (`internal: true`) y reglas `DOCKER-USER`**. No constituye garantía de resultado (obligación de medio, no de resultado).*

**Componente:** Colaboración Empresarial Nextcloud `31-apache`  
**Versión:** `3.1.0` (`nextcloud:31-apache`, `postgres:16-alpine`, `valkey/valkey:8.1-alpine`)  
**Licencia:** Apache-2.0 (`LICENSE`; avisos AGPL-3.0 / BSD-3-Clause en [THIRD-PARTY-NOTICES.md](../THIRD-PARTY-NOTICES.md))  
**Titularidad y Arquitectura:** Sandra Gabriela Puerto Torres (SGPT) / Isora Cloud Group  

---

## 1. Matriz de Modos Soportados (Solo `isolated` y `test`)

Nextcloud requiere bloqueos transaccionales, cron de sistema y WebSockets `notify_push` sobre un volumen compartido con motores dedicados dentro de `app_internal`. Por decisión arquitectónica, **el modo `delegated` no existe** para `stratum-nextcloud`:

| Modo (`--profile`) | Red de Exposición | Motores (`postgres`, `valkey`) | Puertos en Host | Uso Recomendado |
|---|---|---|---|---|
| **`isolated`** | Solo `app-isolated` une `stratum_${TENANT_ORG}_internal` y `app_internal` | Privados en `app_internal` (`internal: true`) | Ninguno | **Producción (mono-org y multi-org)** |
| **`test`** | Solo `test_local` (`enable_icc=false`) y `app_internal` | Privados en `app_internal` (`internal: true`) | `127.0.0.1:${APP_LOCAL_PORT:-8080}:80` | Desarrollo local / CI |
| `docker-compose.outbound.yml` | Adjunta `stratum_outbound` **solo** a `app-isolated` | N/A | Ninguno | Egreso web justificado en producción |

*(En despliegues mono-organización, cree una única isla en `stratum-org` con `tunnel/` y ejecute Nextcloud en `--profile isolated`.)*

---

## 2. Aviso de Migración Redis -> Valkey 8.1

> [!WARNING]
> Valkey 8.1 se ejecuta sin persistencia en disco (`--save "" --appendonly no`) y con **ACLs estrictos** (`user default off`, `user healthcheck -@all +ping`, usuario dedicado `${CACHE_USER}` sin comandos peligrosos ni `KEYS`). Antes de migrar desde Redis legado, detenga sesiones activas y drene colas/bloqueos pendientes. Identificadores heredados como `REDIS_HOST_USER` o `\OC\Memcache\Redis` son únicamente nominativos para compatibilidad de protocolo RESP.

---

## 3. Paso 1: Configurar `.env` y Secretos

```bash
cp .env.example .env && chmod 600 .env
# Genere 4 secretos de 32 bytes para DB_PASSWORD, CACHE_PASSWORD, VALKEY_HEALTHCHECK_PASSWORD y NC_ADMIN_PASSWORD:
stratum secret -l 32 -n 4 -q
```

Variables esenciales en `.env`:
- `TENANT_ORG`: identificador de organización (obligatorio en `--profile isolated`; genera `stratum_${TENANT_ORG}_internal`).
- `NC_DOMAIN`: dominio público HTTPS (ej. `cloud.example.com`).
- `DB_USER` / `DB_NAME` / `DB_PASSWORD`: credenciales privadas del contenedor `postgres:16-alpine` (`scram-sha-256`).
- `CACHE_USER` / `CACHE_PASSWORD` / `VALKEY_HEALTHCHECK_PASSWORD`: usuario ACL de Valkey 8.1 (consumido por Nextcloud mediante `REDIS_HOST_USER` y por `notify_push` vía `REDIS_URL`).
- `TRUST_CLOUDFLARE_IPS=true`, `FETCH_CLOUDFLARE_IPS=false`: listas Cloudflare offline empaquetadas más rangos `172.16.0.0/12`, `10.200.0.0/16` y `10.201.0.0/16` (`stratum_dmz`) en `trusted_proxies`.

---

## 4. Paso 2: Validar, Construir y Desplegar

```bash
# Validar configuración sin exponer secretos reales:
docker compose --env-file .env.example --profile isolated config --quiet

# Construir imagen endurecida (empaqueta previewgenerator y notify_push por SHA256):
docker compose --env-file .env --profile isolated build

# Despliegue en producción (--profile isolated):
docker compose --profile isolated up -d

# Opcional: habilitar salida web únicamente para app-isolated (App Store, SMTP, Federación):
docker compose -f docker-compose.yml -f docker-compose.outbound.yml --profile isolated up -d

# Alternativa solo local/CI (--profile test en 127.0.0.1:8080):
docker compose --profile test up -d
```

---

## 5. Paso 3: Publicar Ruta en `stratum-org` y Verificar Aislamiento

```bash
# Registrar ruta HTTP/WebDAV/WebSocket (max-body 0 recomendado para archivos grandes):
stratum route add <org> nextcloud --domain cloud.example.com --target nextcloud:80 --max-body 0

# Auditoría integral de aislamiento y probes de Valkey/ACLs:
stratum doctor --live-probes
```

En `--profile isolated`, Apache expone `/push/` y `/push/ws` redirigiendo internamente a `push:7867` dentro de `app_internal`, de modo que ni `push-isolated`, ni `cron-isolated`, ni `postgres`, ni `valkey` tocan `tenant_network` o `stratum_outbound`.

---

## 6. Respaldos y Diagnóstico

- **Respaldo Postgres privado:**
  ```bash
  docker exec -e PGPASSWORD="$DB_PASSWORD" stratum-app-${TENANT_ORG}-nextcloud-postgres \
    pg_dump -U "$DB_USER" -d "$DB_NAME" -Fc > "nextcloud_${TENANT_ORG}_$(date +%Y%m%d).dump"
  ```
- **Verificar ACLs de Valkey 8.1 en vivo:**
  ```bash
  docker exec stratum-app-${TENANT_ORG}-nextcloud-valkey sh -c \
    'valkey-cli --user "$VALKEY_APP_USER" --pass "$VALKEY_PASSWORD" CONFIG GET maxmemory'
  # Esperado: NOPERM (usuario sin privilegios administrativos)
  ```
- **Verificar `trusted_proxies` / IP real detrás de Cloudflare + DMZ:**
  ```bash
  docker exec -u www-data stratum-app-${TENANT_ORG}-nextcloud-isolated \
    php occ config:system:get trusted_proxies
  ```
