# Contributing to Stratum Nextcloud Consumer Workload

Contributions to **Stratum Nextcloud** are welcomed. This repository implements the Nextcloud Enterprise collaboration suite tailored for the **Stratum-Core Organization Island Architecture**.

---

## 1. Architectural Invariants

Every contribution must maintain the following architectural principles established by **Sandra Gabriela Puerto Torres**:

1. **Pure Consumer Workload:** This repository must NOT introduce reverse proxies (Nginx), perimeter gateways, or exposed ingress tunnels. Persistent databases and distributed memory caches are consumed externally through the organization boundary in production; dedicated standalone containers are permitted strictly under the `standalone` Compose profile for developer isolation.
2. **Network Decoupling:** The workload must attach exclusively to the organization's internal network (`stratum_${TENANT_ORG}_internal`) via `external: true`.
3. **Tenant Agnosticism:** Never introduce organization-specific hardcoded names, paths, domains, or credentials. All tenant properties must remain configurable through environment variables (`${TENANT_ORG}`).
4. **Zero Host Ports:** No container may publish ports directly to `0.0.0.0` or host physical interfaces in production. Ingress is terminated by the organization boundary router (`stratum-org`).
5. **Decoupled Background Tasks:** Cron executions must not run via AJAX or Webcron in production; they are handled by the dedicated `cron` service container.
6. **High-Performance WebSockets:** Real-time client updates and file changes are processed via `notify_push` (`push` service container).
7. **Hardening Baseline:**
   * `no-new-privileges: true` on all services.
   * Minimal required Linux capabilities (`cap_drop: [ALL]` with strictly whitelisted additions).
   * `pids_limit` and compute resource boundaries strictly preserved.
   * `tmpfs` mounts for volatile directories (`/tmp`).

---

## 2. Contribution Workflow

1. **Fork the Repository:** Create a fork on GitHub.
2. **Create a Topic Branch:**
   ```bash
   git checkout -b feat/opcache-optimization
   ```
3. **Validate Compose Specifications:**
   Ensure your Compose files are valid and conform to Compose Specification v2:
   ```bash
   docker compose config
   ```
4. **Documentation Sync:**
   If a change impacts environment variables, container capabilities, or volume mounts, update `README.md` and `docs/MANUAL_DE_USO.md`.
5. **Commit Conventions:** Use concise, imperative commit messages:
   * `feat(dockerfile): optimize php opcache buffers for high-density tenants`
   * `fix(compose): add notify_push healthcheck retry logic`
   * `docs(manual): expand steps for occ db:add-missing-indices`
6. **Submit a Pull Request:** Submit your PR against `main` with detailed justification and validation steps.
