# Step-by-Step Operations and Deployment Manual — Stratum-Nextcloud
### Stratum Sovereign Multi-Tenant Architecture — Isolation-by-Design Tooling Suite

> **"Isolation by design, not by discipline."**
>
> *Stratum is a sovereign reference architecture and container engineering toolkit designed to operate multiple independent organizations on a single physical or virtual infrastructure, providing topological isolation across network namespaces and an unattended administrative control plane.*

**Component:** Enterprise Collaboration & WebDAV Workload (Nextcloud Enterprise — Tier 3)  
**Revision:** 2.4.0  
**License:** Apache License, Version 2.0 (Apache-2.0)  
**Copyright:** Sandra Gabriela Puerto Torres / Isora Cloud Group  
**Contact & Support:** `contact@isora.com.co` | [https://stratum.isora.com.co](https://stratum.isora.com.co)

---

## 📋 Table of Contents
1. [Introduction and Architectural Role](#1-introduction-and-architectural-role)
2. [Unattended Operations and Scalability Guarantees](#2-unattended-operations-and-scalability-guarantees)
3. [Prerequisites and System Requirements](#3-prerequisites-and-system-requirements)
4. [Step 1: Database Provisioning via Stratum-CLI](#4-step-1-database-provisioning-via-stratum-cli)
5. [Step 2: Environment Configuration (.env)](#5-step-2-environment-configuration-env)
6. [Step 3: Production Deployment (Island Integration)](#6-step-3-production-deployment-island-integration)
7. [Step 4: Standalone Autonomous Testing (--profile standalone)](#7-step-4-standalone-autonomous-testing---profile-standalone)
8. [Step 5: Route Publication in Organization Island (Nginx & WebSockets)](#8-step-5-route-publication-in-organization-island-nginx--websockets)
9. [Step 6: Health Verification, Notify Push and First Access](#9-step-6-health-verification-notify-push-and-first-access)
10. [Step 7: Recommended Settings for WebDAV and Desktop Clients](#10-step-7-recommended-settings-for-webdav-and-desktop-clients)
11. [Operations, System Cron Tasks and Maintenance with OCC](#11-operations-system-cron-tasks-and-maintenance-with-occ)
12. [Backup and Disaster Recovery](#12-backup-and-disaster-recovery)
13. [Troubleshooting Guide](#13-troubleshooting-guide)

---

## 1. Introduction and Architectural Role

`stratum-nextcloud` operates as a **Tier 3 Consumer Workload** inside the Stratum architecture. It delegates Layer 7 ingress, TLS termination, and external boundary routing to `stratum-org`, connects to PostgreSQL 16 through the Split-Horizon proxy (`stratum-database-nginx:5432`), and offloads file locks, sessions, and WebSocket pub/sub messaging to dedicated sovereign Redis.

---

## 2. Unattended Operations and Scalability Guarantees

* **Zero Host Ports:** No public ports are bound to host network interfaces.
* **Autonomous Initialization Watchdog:** An automated background daemon executes `occ maintenance:repair`, adds missing database indices, and applies performance tuning on first boot without blocking web traffic.
* **Redis Locking & In-Memory Cache:** `memcache.locking` eliminates transactional SQL lock contention on `oc_file_locks` during concurrent file syncs.
* **Rust WebSockets (`notify_push`):** Dispatches real-time file notifications to desktop and mobile apps without battery-draining HTTP polling loops.
* **Decoupled Background Cron:** System cron runs in an isolated container every 5 minutes (`background:cron`), ensuring background cleanup tasks never degrade web worker response times.

---

## 3. Prerequisites and System Requirements

1. **Stratum-Core Active:** PostgreSQL cluster operational in the data tier.
2. **Organization Island Network:** Private network `stratum_${TENANT_ORG}_internal` provisioned (`external: true`).
3. **RAM Quota:** Minimum 2 GB of RAM allocated for the Nextcloud stack (`app`, `cron`, `push`).

---

## 4. Step 1: Database Provisioning via Stratum-CLI

Execute on the management node:

```bash
stratum db create <TENANT_ORG> nextcloud -e postgres
```

The CLI outputs the provisioned credentials:
* Database: `<TENANT_ORG>_nextcloud`
* User: `<TENANT_ORG>_user`
* Password: `<generated_database_password>`

---

## 5. Step 2: Environment Configuration (.env)

Create your environment file:

```bash
cp .env.example .env
nano .env
```

Configure parameters:
```ini
TENANT_ORG=acme
TZ=UTC
NC_DOMAIN=cloud.example.com
NC_ADMIN_USER=stratum_admin
NC_ADMIN_PASSWORD=your_secure_admin_password
POSTGRES_HOST=stratum-database-nginx
POSTGRES_DB=acme_nextcloud
POSTGRES_USER=acme_user
POSTGRES_PASSWORD=your_database_password
REDIS_HOST=redis
REDIS_PASSWORD=your_sovereign_redis_password
```

---

## 6. Step 3: Production Deployment (Island Integration)

Build the hardened image and launch services:

```bash
docker compose build app
docker compose up -d
```

Verify service status:
```bash
docker compose ps
```

---

## 7. Step 4: Standalone Autonomous Testing (`--profile standalone`)

For local workstations or testing environments outside Stratum Core:

```bash
# 1. Create tenant network
docker network create stratum_acme_internal

# 2. Boot standalone stack (Nextcloud + local Postgres 16 + local Redis 7)
docker compose --profile standalone up -d

# 3. Check health status
docker compose ps
```

---

## 8. Step 5: Route Publication in Organization Island (Nginx & WebSockets)

Register the main WebDAV application route:
```bash
stratum route add <TENANT_ORG> nextcloud -d cloud.example.com -t stratum-app-<TENANT_ORG>-nextcloud:80
```

Register the WebSocket push route:
```bash
stratum route add <TENANT_ORG> nextcloud-push -d cloud.example.com/push -t stratum-app-<TENANT_ORG>-nextcloud-push:7867 --websocket
```

---

## 9. Step 6: Health Verification, Notify Push and First Access

Verify that the application and WebSocket engine are operational:

```bash
# Verify container health
docker compose exec app curl -s http://127.0.0.1:80/status.php

# Run notify_push self-test
docker compose exec app occ notify_push:self-test
```

---

## 10. Step 7: Recommended Settings for WebDAV and Desktop Clients

For optimal sync performance:
* **Chunk Size:** Set client chunk size to `100MB` for gigabyte file transfers.
* **Concurrent Uploads:** Allow up to 3 parallel file sync streams in client settings.

---

## 11. Operations, System Cron Tasks and Maintenance with OCC

Run OCC commands safely without permission issues:

```bash
# Check installation status
docker compose exec -u www-data app php occ status

# Trigger manual background cron
docker compose exec -u www-data app php /cron.sh

# Re-scan user files
docker compose exec -u www-data app php occ files:scan --all

# Put Nextcloud into maintenance mode
docker compose exec -u www-data app php occ maintenance:mode --on

# Disable maintenance mode
docker compose exec -u www-data app php occ maintenance:mode --off
```

---

## 12. Backup and Disaster Recovery

### Database Dump
```bash
docker compose --profile standalone exec postgres pg_dump -U acme_user -d acme_nextcloud > nextcloud_db_backup.sql
```

### Data and Config Backup
```bash
tar -czvf nextcloud_data_backup.tar.gz ./volumes/data ./volumes/config
```

---

## 13. Troubleshooting Guide

| Symptom | Probable Cause | Recommended Resolution |
|:---|:---|:---|
| **`Access through untrusted domain`** | `NC_DOMAIN` missing from `trusted_domains`. | Verify `NC_DOMAIN` in `.env` and restart stack. |
| **`SQLSTATE[08006] Connection refused`** | Database proxy offline or unreachable. | Verify `stratum-core` is running or check `--profile standalone`. |
| **`Redis connection failed: WRONGPASS`** | Redis credential desynchronization. | Check `REDIS_PASSWORD` in `.env` and restart stack. |
| **`notify_push: self-test failed`** | Gateway not forwarding `/push` route to port 7867. | Verify WebSocket route registration in `stratum-org`. |
