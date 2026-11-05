# Manual de Operación y Despliegue Paso a Paso — Stratum-Nextcloud
### Stratum Sovereign Multi-Tenant Architecture — Isolation-by-Design Tooling Suite

> **«Aislamiento por diseño, no por disciplina»**  
> *(“Isolation by design, not by discipline”)*
>
> *Stratum es una arquitectura de referencia soberana y un conjunto de herramientas de ingeniería de contenedores para operar múltiples organizaciones independientes sobre una misma infraestructura física o virtual, con aislamiento topológico en namespaces de red y un plano de control administrativo desatendido.*

**Componente:** Carga de Trabajo de Colaboración y Almacenamiento WebDAV (Nextcloud Enterprise — Tier 3)  
**Versión:** 2.4.0  
**Licencia:** Apache License, Version 2.0 (Apache-2.0)  
**Titularidad:** Sandra Gabriela Puerto Torres / Isora Cloud Group  
**Contacto y Soporte:** `contact@isora.com.co` | [https://stratum.isora.com.co](https://stratum.isora.com.co)

---

## 📋 Tabla de Contenidos
1. [Introducción y Rol en la Arquitectura](#1-introducción-y-rol-en-la-arquitectura)
2. [Garantías de Operación Desatendida y Escalabilidad](#2-garantías-de-operación-desatendida-y-escalabilidad)
3. [Requisitos Previos Indispensables](#3-requisitos-previos-indispensables)
4. [Paso 1: Aprovisionar Base de Datos con Stratum-CLI](#4-paso-1-aprovisionar-base-de-datos-con-stratum-cli)
5. [Paso 2: Configuración del Archivo .env](#5-paso-2-configuración-del-archivo-env)
6. [Paso 3: Despliegue en Modo Producción (Integración con la Isla)](#6-paso-3-despliegue-en-modo-producción-integración-con-la-isla)
7. [Paso 4: Despliegue en Modo Standalone (Pruebas Locales Autónomas)](#7-paso-4-despliegue-en-modo-standalone-pruebas-locales-autónomas)
8. [Paso 5: Publicación de Rutas en la Isla Organizacional (Nginx y WebSockets)](#8-paso-5-publicación-de-rutas-en-la-isla-organizacional-nginx-y-websockets)
9. [Paso 6: Verificación de Salud, Notify Push y Primer Acceso](#9-paso-6-verificación-de-salud-notify-push-y-primer-acceso)
10. [Paso 7: Ajustes Recomendados para WebDAV y Clientes de Escritorio](#10-paso-7-ajustes-recomendados-para-webdav-y-clientes-de-escritorio)
11. [Operaciones, Tareas Cron y Mantenimiento con OCC](#11-operaciones-tareas-cron-y-mantenimiento-con-occ)
12. [Copias de Seguridad y Recuperación ante Desastres](#12-copias-de-seguridad-y-recuperación-ante-desastres)
13. [Resolución de Problemas Frecuentes (Troubleshooting)](#13-resolución-de-problemas-frecuentes-troubleshooting)

---

## 1. Introducción y Rol en la Arquitectura

`stratum-nextcloud` implementa el patrón de **Carga de Trabajo Consumidora (Tier 3)** optimizada para alojar la suite empresarial de almacenamiento, sincronización y colaboración Nextcloud en un esquema de aislamiento multi-inquilino de alta densidad:

```mermaid
flowchart TD
    subgraph Host ["Servidor Host (Zero Host Ports - 0.0.0.0 sin enlaces)"]
        subgraph DMZ_NET ["Red Perimetral: stratum_dmz"]
            GW["stratum-core / gateway<br/>(Nginx Proxy Manager)"]
            CORE_PROXY["stratum-core / database<br/>(L4 Stream Proxy :5432)"]
        end

        subgraph DB_NET ["Subred Persistencia: stratum_database_internal (internal: true)"]
            POSTGRES["PostgreSQL 16 Engine"]
        end

        subgraph ORG_ISLAND ["Isla de Inquilino: stratum_${TENANT_ORG}_internal (internal: true)"]
            ORG_ROUTER["stratum-org-nginx<br/>(Router de Frontera & Proxy L4)"]
            ORG_REDIS["stratum-org-redis<br/>(Redis 7 Soberano Dedicado)"]
            
            subgraph NEXTCLOUD_STACK ["Workload: stratum-nextcloud (Tier 3)"]
                NC_APP["stratum-app-${TENANT_ORG}-nextcloud<br/>(PHP / Apache / WebDAV)"]
                NC_CRON["stratum-app-${TENANT_ORG}-nextcloud-cron<br/>(Ejecutor de Cron del Sistema)"]
                NC_PUSH["stratum-app-${TENANT_ORG}-nextcloud-push<br/>(Daemon WebSockets notify_push)"]
            end
        end
    end

    GW -->|"Ingreso Web / WebSockets"| ORG_ROUTER
    ORG_ROUTER -->|"Despacho Web"| NC_APP
    ORG_ROUTER -->|"Despacho /push/ WebSockets"| NC_PUSH
    NC_APP -->|"Caché, Sesiones y Bloqueos en Memoria"| ORG_REDIS
    NC_PUSH -->|"Bus de Eventos Pub/Sub"| ORG_REDIS
    NC_CRON -.->|"Ejecución /cron.sh"| NC_APP
    NC_APP -->|"Conexión SQL :5432 Split-Horizon"| ORG_ROUTER
    ORG_ROUTER -->|"Túnel por DMZ"| CORE_PROXY
    CORE_PROXY -->|"Transacción"| POSTGRES
```

---

## 2. Garantías de Operación Desatendida y Escalabilidad

Para permitir una operación continua desatendida durante meses o años sin requerir intervención manual de un administrador:

1. **Auto-Reparación en Cada Arranque (Cold-Start Resilience):**
   El hook [`scripts/init-nextcloud.sh`](../scripts/init-nextcloud.sh) ejecuta en cada inicio del contenedor las tareas de `occ maintenance:repair`, verificación de integridad de columnas y adición de índices faltantes en PostgreSQL (`occ db:add-missing-indices`). Si un reinicio abrupto del servidor interrumpe una transacción, el contenedor se recupera automáticamente.

2. **Higiene de Almacenamiento Automática (Anti-Saturación de Disco):**
   Se configuran políticas declarativas de retención (`trashbin_retention_obligation = auto, 30` y `versions_retention_obligation = auto, 30`). Cuando el espacio en disco comienza a reducirse, Nextcloud purga automáticamente versiones antiguas y archivos de papelera de más de 30 días, evitando que el volumen persistente colapse.

3. **Bloqueos Transaccionales en Memoria (`memcache.locking`):**
   Se delega el bloqueo transaccional de archivos a Redis (`\OC\Memcache\Redis`). Esto elimina los bloqueos a nivel de fila en la tabla `oc_file_locks` de PostgreSQL, permitiendo que cientos de clientes sincronicen archivos en paralelo sin contención de base de datos ni *deadlocks*.

4. **Escalabilidad de Procesos Apache (MPM Prefork Bounds):**
   Se configuran límites de concurrencia estrictos (`MaxRequestWorkers 20`, `MaxSpareServers 8`, `MaxConnectionsPerChild 10000`), parametrizables mediante `APACHE_MAX_REQUEST_WORKERS`.
   > **Fórmula de dimensionamiento:** `(NEXTCLOUD_MEM_LIMIT - 256M OPCache) / 85M por proceso PHP ≈ 20 workers`.  
   Esto garantiza que aún bajo picos intensos de concurrencia, el consumo de RAM de Apache y PHP se mantenga acotado a ~1.95 GB, evitando que el OOM-Killer del kernel Linux termine los procesos de la aplicación.

5. **Watchdog Autónomo en Segundo Plano (Delayed Cold-Start Resilience):**
   Si el contenedor de la aplicación inicia antes de que la base de datos complete su aprovisionamiento inicial de clúster o si el administrador requiere completar pasos adicionales, el script de inicialización no aborta ni deja el sistema a medio configurar. Lanza un demonio watchdog en segundo plano no bloqueante (con salida redirigida a `/proc/1/fd/1`) que sondea la finalización de la instalación y aplica automáticamente el 100% del endurecimiento corporativo, proxies, dominios y caché.

6. **Notificaciones Push en Tiempo Real por WebSockets (`notify_push`):**
   El demonio compilado en Rust desacoplado en el contenedor `push` escucha eventos en Redis y los transmite de forma instantánea a los clientes de escritorio y móviles mediante WebSockets persistentes en el puerto 7867, eliminando el sondeo HTTP repetitivo (*HTTP polling fatigue*) y reduciendo drásticamente la carga de CPU y red en el clúster.

7. **Protección Anti Brute-Force y Trazabilidad Real (`trusted_proxies` dinámicos):**
   Nextcloud cuenta con protección nativa contra fuerza bruta. Si no se registran adecuadamente los rangos de Cloudflare y Docker en `trusted_proxies`, el sistema asume que todos los usuarios provienen de la misma IP interna del proxy; un único usuario que falle su clave bloquearía a toda la organización. Stratum registra dinámicamente tanto rangos IPv4/IPv6 de Cloudflare como subredes privadas RFC 1918 (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), preservando la cabecera `X-Forwarded-For` genuina.

---

## 3. Requisitos Previos Indispensables

Antes de iniciar el despliegue en producción, compruebe que el servidor host cuenta con:
1. **Stratum-Core en Ejecución:** Clúster de base de datos (`PostgreSQL 16`), proxy L4 y la red `stratum_dmz` activos.
2. **Isla Organizacional Activa (`stratum-org`):** La red privada `stratum_${TENANT_ORG}_internal` y su router Nginx de frontera deben estar en funcionamiento.
   ```bash
   # Comprobar la existencia de la red del inquilino (ej: org 'acme')
   docker network ls --filter "name=stratum_acme_internal"
   ```
3. **Stratum-CLI Instalado:** Para el aprovisionamiento automatizado y seguro de credenciales y rutas.

---

## 4. Paso 1: Aprovisionar Base de Datos con Stratum-CLI

En la terminal del servidor host, cree la base de datos y el usuario dedicado para Nextcloud:

```bash
stratum db create <TENANT_ORG> nextcloud --engine postgres
```

El comando generará una contraseña criptográfica segura y mostrará los parámetros de conexión requeridos:
* **Host:** `stratum-database-nginx`
* **Base de datos:** `<TENANT_ORG>_nextcloud`
* **Usuario:** `<TENANT_ORG>_user`
* **Contraseña:** `[CLAVE_GENERADA]`

---

## 5. Paso 2: Configuración del Archivo .env

Cree el archivo `.env` a partir de la plantilla provista:

```bash
cp .env.example .env
nano .env
```

Ajuste los valores correspondientes al inquilino con parámetros internacionales:

```ini
# Identificador de la organización
TENANT_ORG=acme
TZ=UTC
NC_DOMAIN=cloud.example.com

# Credenciales del administrador inicial
NC_ADMIN_USER=stratum_admin
NC_ADMIN_PASSWORD=ContrasenaUltraSeguraMinimo32Caracteres!

# Persistencia relacional (obtenida del comando stratum db create)
POSTGRES_HOST=stratum-database-nginx
POSTGRES_PORT=5432
POSTGRES_DB=acme_nextcloud
POSTGRES_USER=acme_user
POSTGRES_PASSWORD=ContrasenaGeneradaPorStratumCli
POSTGRES_SSLMODE=prefer

# Caché en memoria (Redis soberano de la isla stratum-org)
REDIS_HOST=redis
REDIS_PORT=6379
REDIS_PASSWORD=ContrasenaRedisDeLaIslaOrganizacional

# Rendimiento y región (ej: US, GB, DE, ES, MX o dejar en blanco)
PHP_MEMORY_LIMIT=1024M
PHP_UPLOAD_LIMIT=16G
APACHE_MAX_REQUEST_WORKERS=20
NC_TMPFS_SIZE=1024m
NC_CRON_TMPFS_SIZE=512m
NC_PHONE_REGION=US
NC_MAINTENANCE_WINDOW=1
NC_ALLOW_LOCAL_REMOTE_SERVERS=false

# Retención y limpieza desatendida
NC_TRASHBIN_RETENTION=auto, 30
NC_VERSIONS_RETENTION=auto, 30
NC_ACTIVITY_RETENTION=14
```

---

## 6. Paso 3: Despliegue en Modo Producción (Integración con la Isla)

En el modo producción, Nextcloud se integra a la infraestructura de `stratum-org` y `stratum-core`:

```bash
# Construir la imagen con extensiones y optimizaciones
docker compose build app

# Levantar los servicios de la aplicación
docker compose up -d
```

Este comando iniciará:
* `stratum-app-<org>-nextcloud`: Servidor de aplicaciones y WebDAV.
* `stratum-app-<org>-nextcloud-cron`: Ejecutor automático de tareas del sistema en segundo plano.
* `stratum-app-<org>-nextcloud-push`: Servidor WebSockets de notificaciones en tiempo real.

Monitoree el arranque y el proceso de auto-inicialización:
```bash
docker compose logs -f app
```
Espere hasta que el script `scripts/init-nextcloud.sh` complete la configuración de índices, proxies y extensiones.

---

## 7. Paso 4: Despliegue en Modo Standalone (Pruebas Locales Autónomas)

Si un desarrollador o ingeniero de QA desea probar Nextcloud en su estación de trabajo o servidor local sin tener levantado `stratum-core` ni `stratum-org` (idéntico al flujo de `stratum-overleaf`):

```mermaid
flowchart TD
    subgraph Staging_Host ["Host de Pruebas / Estación Local"]
        subgraph STANDALONE_ISLAND ["Red Interna: stratum_tenant_internal"]
            ST_APP["stratum-app-tenant-nextcloud<br/>(PHP / Apache)"]
            ST_CRON["stratum-app-tenant-nextcloud-cron"]
            ST_PUSH["stratum-app-tenant-nextcloud-push"]
            ST_DB["stratum-app-tenant-nextcloud-postgres-standalone<br/>(PostgreSQL 16)"]
            ST_REDIS["stratum-app-tenant-nextcloud-redis-standalone<br/>(Redis 7)"]
        end
    end

    DEV["Navegador / Cliente Local"] -->|"Acceso Directo :8080"| ST_APP
    ST_APP -->|"Conexión SQL :5432"| ST_DB
    ST_APP -->|"Caché y Bloqueos :6379"| ST_REDIS
    ST_PUSH -->|"Canal de Eventos"| ST_REDIS
```

### Pasos de Despliegue Standalone:
1. **Crear la red del inquilino (si no existe):**
   ```bash
   docker network create stratum_tenant_internal
   ```
2. **Habilitar puerto local (opcional):**  
   Descomente la línea de puertos en `docker-compose.yml` (`- "${NC_HOST_PORT:-8080}:80"`).
3. **Ejecutar con el perfil `standalone`:**
   ```bash
   docker compose --profile standalone up -d
   ```
   Este modo levantará automáticamente los contenedores dedicados `postgres` y `redis` locales con alias de red totalmente compatibles (`stratum-database-nginx` y `redis`).

### Verificación de Estado en Standalone:
```bash
docker compose ps
```
Confirmará 5 contenedores en estado `Up` o `healthy`:
* `stratum-app-<org>-nextcloud`
* `stratum-app-<org>-nextcloud-cron`
* `stratum-app-<org>-nextcloud-push`
* `stratum-app-<org>-nextcloud-postgres-standalone`
* `stratum-app-<org>-nextcloud-redis-standalone`

---

## 8. Paso 5: Publicación de Rutas en la Isla Organizacional (Nginx y WebSockets)

Para exponer Nextcloud hacia los usuarios a través del router perimetral Nginx de `stratum-org`:

```bash
stratum route add <TENANT_ORG> nextcloud -d cloud.example.com -t stratum-app-<TENANT_ORG>-nextcloud:80
```

### Enrutamiento para WebSockets (`notify_push`)
Para garantizar el funcionamiento de las notificaciones en tiempo real sin polling HTTP, verifique que en el archivo de configuración virtual de Nginx (`stratum-org/nginx/conf.d/<org>-nextcloud.conf`) se incluya el bloque `/push/`:

```nginx
server {
    listen 80;
    server_name cloud.example.com;

    client_max_body_size 16G;

    # Optimización de WebDAV
    proxy_buffering off;
    proxy_request_buffering off;
    proxy_read_timeout 600s;
    proxy_send_timeout 600s;

    # Redirecciones oficiales para sincronización CalDAV / CardDAV y federación
    location = /.well-known/carddav {
        return 301 /remote.php/dav;
    }
    location = /.well-known/caldav {
        return 301 /remote.php/dav;
    }
    location = /.well-known/webfinger {
        return 301 /index.php/.well-known/webfinger;
    }
    location = /.well-known/nodeinfo {
        return 301 /index.php/.well-known/nodeinfo;
    }

    location / {
        proxy_pass http://stratum-app-<TENANT_ORG>-nextcloud:80;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
    }

    location /push/ {
        proxy_pass http://stratum-app-<TENANT_ORG>-nextcloud-push:7867/;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
    }
}
```

Recargue la configuración del router:
```bash
stratum route reload <TENANT_ORG>
```

---

## 9. Paso 6: Verificación de Salud, Notify Push y Primer Acceso

### 1. Comprobar estado de los contenedores
```bash
docker compose ps
```
Todos los servicios (`app`, `cron`, `push`) deben reportar estado `healthy` o `running`.

### 2. Verificar el daemon de Notify Push
Ejecute la verificación de extremo a extremo del servicio de WebSockets:
```bash
docker compose exec app php /var/www/html/occ notify_push:setup https://cloud.example.com/push
```
El comando debe reportar confirmación positiva de conectividad y sockets.

### 3. Primer Acceso
Abra su navegador en `https://cloud.example.com` e inicie sesión con las credenciales definidas en `NC_ADMIN_USER` y `NC_ADMIN_PASSWORD`.

---

## 10. Paso 7: Ajustes Recomendados para WebDAV y Clientes de Escritorio

Para evitar fallos o demoras en la sincronización de archivos masivos a través de clientes de escritorio Nextcloud Desktop:

1. **Parámetros del Proxy Inverso (NPM / Nginx):**
   * Desactivar el almacenamiento en búfer de peticiones (`proxy_buffering off;` y `proxy_request_buffering off;`).
   * Aumentar el tamaño máximo de cuerpo: `client_max_body_size 16G;`.
   * Ampliar los tiempos de espera para cargas prolongadas:
     ```nginx
     proxy_connect_timeout 600s;
     proxy_send_timeout 600s;
     proxy_read_timeout 600s;
     ```

---

## 11. Operaciones, Tareas Cron y Mantenimiento con OCC

Todas las tareas administrativas de Nextcloud se efectúan a través de la herramienta oficial `occ`:

```bash
# Ejecutar comandos occ de forma segura como el usuario www-data
docker compose exec -u www-data app php /var/www/html/occ status

# Activar modo mantenimiento (para migraciones mayores)
docker compose exec -u www-data app php /var/www/html/occ maintenance:mode --on

# Desactivar modo mantenimiento
docker compose exec -u www-data app php /var/www/html/occ maintenance:mode --off

# Forzar escaneo de archivos en caso de cargas manuales
docker compose exec -u www-data app php /var/www/html/occ files:scan --all

# Pre-generar miniaturas de imágenes para acelerar la navegación web
docker compose exec -u www-data app php /var/www/html/occ preview:pre-generate

# Ejecutar optimización manual de tablas de base de datos
docker compose exec -u www-data app php /var/www/html/occ db:add-missing-indices
```

---

## 12. Copias de Seguridad y Recuperación ante Desastres

### 1. Volcado Atómico de la Base de Datos
Utilice la CLI oficial de Stratum para generar un respaldo comprimido y fechado:
```bash
stratum backup <TENANT_ORG> nextcloud -e postgres
```

### 2. Respaldo del Volumen de Archivos
```bash
docker run --rm \
  --volumes-from stratum-app-<TENANT_ORG>-nextcloud:ro \
  -v $(pwd)/backups:/backup \
  alpine tar czf /backup/nextcloud-data-$(date +%Y%m%d%H%M%S).tar.gz /var/www/html/data
```

---

## 13. Resolución de Problemas Frecuentes (Troubleshooting)

### Error de "Trusted Domain" al ingresar
* **Causa:** El dominio utilizado no coincide con `NEXTCLOUD_TRUSTED_DOMAINS`.
* **Solución:**
  ```bash
  docker compose exec -u www-data app php /var/www/html/occ config:system:set trusted_domains 3 --value="nuevo.dominio.com"
  ```

### Advertencia de "Reverse Proxy Headers" en la vista de administración
* **Causa:** La IP de Cloudflare o del proxy inverso no figura en la lista de confianza.
* **Solución:** Re-ejecute el aprovisionamiento de proxies:
  ```bash
  docker compose exec app bash /docker-entrypoint-hooks.d/before-starting/init-nextcloud.sh
  ```

### Cliente Desktop presenta bucles de re-sincronización
* **Causa:** Archivos de base de datos local corruptos o buffering activado en Nginx.
* **Solución:** Compruebe que `proxy_buffering off;` esté presente en la configuración del proxy y limpie el índice en Nextcloud con:
  ```bash
  docker compose exec -u www-data app php /var/www/html/occ files:cleanup
  ```
