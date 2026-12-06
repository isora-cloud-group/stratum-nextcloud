# Optional Cold Storage Tiering: Backblaze B2 / S3 via Rclone VFS

> **Decoupled Optional Module:** This directory is completely independent of the core `docker-compose.yml` stack. Use it only when delegating `STRATUM_DATA_PATH` (`/var/www/html/data`) to Backblaze B2 or S3-compatible object storage while keeping `STRATUM_CORE_PATH` (`/var/www/html` — apps, `config/config.php`, and `nextcloud.log`) on fast local SSD.

---

## 1. Prerequisites & Bucket Lifecycle

1. **Install `rclone` and `fuse3` on the host:**
   ```bash
   sudo apt-get update && sudo apt-get install -y rclone fuse3
   ```
2. **Enable `user_allow_other` in `/etc/fuse.conf`:**
   Uncomment `user_allow_other` in `/etc/fuse.conf` so Docker containers running as UID/GID `33` (`www-data`) can access the FUSE mount.
3. **Configure Backblaze B2 Bucket Lifecycle:**
   In your Backblaze B2 bucket settings, set **Lifecycle Rules** to **"Keep only the last version of the file"** (unless you explicitly want B2-level object versioning on top of Nextcloud's `NC_VERSIONS_RETENTION`).

---

## 2. Configure `/etc/rclone/rclone.conf`

Run `rclone config` (or create `/etc/rclone/rclone.conf` with `chmod 600`) for your `b2` or `s3` remote:

```bash
sudo mkdir -p /etc/rclone
sudo rclone --config=/etc/rclone/rclone.conf config
sudo chmod 600 /etc/rclone/rclone.conf
```

---

## 3. Sizing Safety Rule (`PHP_UPLOAD_LIMIT` vs `--vfs-cache-max-size`)

> [!WARNING]
> **Keep max upload size strictly below `1/3` of `--vfs-cache-max-size`:**  
> Nextcloud assembles chunked uploads inside `/var/www/html/data/<user>/uploads/` before committing the final file. With `--vfs-cache-mode=full`, both chunks and the assembled file occupy local VFS cache simultaneously.
>
> * With the default `--vfs-cache-max-size=50G`, set `PHP_UPLOAD_LIMIT=10G` (or `8G`) in `.env` (note that `.env.example` defaults `PHP_UPLOAD_LIMIT=16G`, which leaves very little margin for concurrent uploads).
> * Always align your reverse-proxy body limit (`stratum route add ... --max-body` / `client_max_body_size`) accordingly.

---

## 4. Install the `systemd` Mount Service

1. Copy the template unit and replace `<REMOTE_NAME>`, `<BUCKET_NAME>`, and `<TENANT_ORG>`:
   ```bash
   sudo cp extras/cold-storage-rclone-b2/rclone-b2.service.example /etc/systemd/system/rclone-b2.service
   sudo nano /etc/systemd/system/rclone-b2.service
   ```
2. Enable and start the mount:
   ```bash
   sudo systemctl daemon-reload
   sudo systemctl enable --now rclone-b2.service
   ls -ld /mnt/backblaze_data
   # Expected: drwxrwx--- ... 33 33 ... /mnt/backblaze_data
   ```

---

## 5. Point `stratum-nextcloud` to `/mnt/backblaze_data`

In the repository's `.env` file, set:

```env
STRATUM_CORE_PATH=./volumes/app
STRATUM_DATA_PATH=/mnt/backblaze_data
PHP_UPLOAD_LIMIT=10G
```

Then start (or recreate) the stack:

```bash
docker compose --profile isolated up -d
```

> [!NOTE]
> Because `NC_LOGFILE` defaults to `/var/www/html/config/nextcloud.log` (on `STRATUM_CORE_PATH`), Nextcloud's continuous log writes stay on local SSD and do not generate unnecessary B2 API calls or VFS cache churn.
