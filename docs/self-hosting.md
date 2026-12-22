# Self-Hosting & Production Deployment Guide

## Choose a starting point

| Goal | Start here | What to expect |
| --- | --- | --- |
| Check an SDK upload | [Empty collector](first-event.md) on the current main branch | Loopback port 8088, one dev application, no persisted data |
| Reproduce a regression | `./scripts/dev-quickstart.sh` or `docker compose up --build` from the repository root | Seeded demo on 8080. Use an isolated development machine for Compose |
| Run a persistent instance | [Published image and digest](https://github.com/caliper-apm/caliper/releases/tag/v1.12.1) or the single-binary setup below | Own data directory. The image alone does not run the Compose seed service |

### Run a published image with a dedicated volume

Use this for an isolated local evaluation. The image index includes Linux amd64 and arm64. The restart check below was exercised on Linux arm64. The v1.12.1 image does not implement the current `--first-app` flow.

```bash
image=ghcr.io/caliper-apm/caliper:v1.12.1
docker manifest inspect "$image"
docker pull "$image"
docker image inspect "$image" --format '{{.RepoDigests}}'
volume="$(docker volume create)"
echo "Keep this volume name for the restart check: $volume"
docker run --rm -p 127.0.0.1:18080:8080 -v "$volume:/data" "$image"
```

In another terminal check `curl -fsS http://127.0.0.1:18080/healthz`, then [open the console](http://127.0.0.1:18080/). To check persistence, use a compatible test client or, **only on the empty test volume**, identify this container with `docker ps` and run `docker exec CONTAINER_ID seed-replay --events 3000 --verify=false`. This inserts synthetic data. Record `storage.total_events` from the health endpoint. Stop the container with Ctrl+C, then repeat only the `docker run` line in the original shell. Check that the same nonzero count returns. Keep the volume for future runs or remove only the disposable test volume after stopping the container.

For repeatable deployment verify the digest and pin the image. The v1.12.1 index observed on 2026-12-22 was `ghcr.io/caliper-apm/caliper@sha256:2bdf290eca03e4e17ab4bed85415e03404d1e6527afb5dffe7e7e5a13a860a94`. Before exposing a deployment, configure authentication and TLS, limit access to the intended applications, back up the data and rehearse a restore to an isolated instance. Check snapshot compatibility before reverting an image.

### Demo isolation

Run `./scripts/dev-quickstart.sh` with a fresh `CALIPER_DATA_DIR` for a reproducible demo. The script writes to `.data` by default. Do not point the demo at a directory holding your application's events. The script starts a loopback server on 8080 and a mock API on 8090. It uploads symbols and writes simulated events. Stop both services with Ctrl+C before using those ports again.

The [Compose file](../docker-compose.yml) builds from this checkout. The default services include `caliper-seed` and publish ports 8080 and 8090 without a loopback restriction. Use an isolated development machine and a dedicated Compose project. Review the rendered ports, volumes and credentials before starting. The `cluster` profile also enables ClickHouse, PostgreSQL and a second collector. See [the cluster example](#compose-cluster) before choosing a profile.

---

### Upgrading stability reports

- **Embedded** · New snapshots preserve issue counts, distinct installations and sample context by day, build, adapter, scene and device. A legacy compacted snapshot can still serve whole-bucket totals. If a filter cuts through a legacy bucket, the collector reports the missing dimensions. Widen the scope or rebuild in a separate data directory from retained source events. Keep a backup before upgrading. Old binaries cannot interpret the new issue rows.
- **ClickHouse** · Apply the [idempotent schema migration](../server/internal/storage/clickhouse/schema.sql) before switching collectors when automatic migration is disabled. The stability table gains `scene` and `policy_id`. Existing rows retain `unknown` and empty policy values until replayed from source.

## 1. Tier 1 — Single-Binary Embedded Mode

For a persistent local instance, run these commands from the repository root with Go 1.23+, Node.js 22.13+ and npm. This example binds only to loopback, uses a separate directory and does not seed traffic. It has no authentication. Keep it on a trusted development machine.

```bash
(cd console && npm ci && VITE_DEMO_MODE=false VITE_BASE_PATH=/ npm run build)
(cd server && CGO_ENABLED=0 go build -o ../bin/caliper ./cmd/caliper)
data_dir="$HOME/.local/share/caliper-example"
mkdir -p "$data_dir"
./bin/caliper \
  --addr 127.0.0.1:18080 \
  --data-dir "$data_dir" \
  --console-dist ./console/dist \
  --otlp-traces-endpoint= \
  --alert-interval 30s
```

Check [the console](http://127.0.0.1:18080/) and `curl -fsS http://127.0.0.1:18080/healthz`. Use the same directory on restart. Avoid running this at the same time as the image example on port 18080. For a permanent deployment choose a durable directory outside the checkout, restrict its permissions and verify your backups. For a guaranteed development sampling policy use the [empty collector](first-event.md) separately.

---

## 2. Tier 2 — Stateless Multi-Replica HA Cluster (ClickHouse + PostgreSQL + S3/MinIO)

<a id="compose-cluster"></a>

**Local cluster example.** The sample uses ClickHouse for analytics, PostgreSQL for metadata and the local `/data` volume for objects. It supplies development credentials and publishes ports 8081, 8123 and 5432 to the host. On an isolated test machine, start only the cluster collector and its dependencies in a separate project to avoid also seeding the embedded collector.

```bash
docker compose --project-name caliper-cluster-test --profile cluster up -d --build caliper-cluster
curl -fsS --retry 12 --retry-connrefused --retry-delay 2 http://127.0.0.1:8081/healthz
```

Allow the database health checks and collector startup to finish before checking health. Stop this project with `docker compose --project-name caliper-cluster-test --profile cluster down`. Its named volumes persist.

**Separate deployment with shared object storage.** Supply actual services and inject `CALIPER_POSTGRES_DSN`, `CALIPER_S3_ACCESS_KEY` and `CALIPER_S3_SECRET_KEY` through your deployment's secret manager. Mount the [RBAC configuration](#rbac-file), provision an authenticated TLS endpoint, and adjust the example addresses, bucket, network binding and console path for your environment. The example uses the binary built above.

```bash
./bin/caliper \
  --addr 127.0.0.1:8080 \
  --data-dir= \
  --storage-driver clickhouse \
  --clickhouse-endpoint http://clickhouse:8123 \
  --clickhouse-db caliper \
  --clickhouse-migrate=true \
  --meta-driver postgres \
  --postgres-migrate=true \
  --postgres-max-conns 25 \
  --object-store s3 \
  --s3-endpoint https://s3.us-east-1.amazonaws.com \
  --s3-bucket caliper-symbols-prod \
  --s3-region us-east-1 \
  --auth-config /etc/caliper/rbac.json \
  --console-dist ./console/dist \
  --alert-interval 30s
```

With `--postgres-migrate=true` the server applies the [PostgreSQL schema](../server/internal/storage/postgres/schema.sql) at startup. Verify connectivity, migrations, storage permissions and recovery in a staging deployment. Do not infer production readiness from the local demo.

---

## 3. Tier 3 — Kubernetes Helm Chart

The [chart](../deploy/helm/caliper-apm/values.yaml) uses `ghcr.io/caliper-apm/caliper:v1.12.1` by default. Keep the `v` prefix when selecting a release tag. To update a deployment that pinned `1.8.0`, remove the stale override or set `--set-string image.tag=v1.12.1`. Check the [image digest](#run-a-published-image-with-a-dedicated-volume) before deploying.

Preview the default Deployment from the repository root.

```bash
helm lint ./deploy/helm/caliper-apm
helm template caliper ./deploy/helm/caliper-apm --namespace observability
```

The chart creates only a Deployment. Provide ClickHouse and PostgreSQL before installation. The default local object store is per Pod. Use shared storage for symbols and remote logs across replicas.

- Configure `storage.clickhouseEndpoint`. If the server requires authentication, use a deployment overlay to supply `--clickhouse-user` and `--clickhouse-password` from Secret-backed environment variables. The chart does not provision database users.
- Inject `CALIPER_POSTGRES_DSN` from a Secret and leave `metaStore.postgresDsn` empty. Setting the latter puts the DSN in the rendered command arguments.
- On a fresh database, install with `--set replicaCount=1` and wait for readiness. Concurrent PostgreSQL migrations can race when recreating constraints. After verifying the schema, upgrade with the same settings plus `--set replicaCount=2 --set metaStore.migrate=false`. Plan schema migrations explicitly on subsequent upgrades.

The following example previews external services. Supply private settings separately and check pod health, authentication, TLS, storage and backup recovery in a test cluster before exposing the service.

```bash
helm template caliper ./deploy/helm/caliper-apm \
  --namespace observability --set replicaCount=3 \
  --set storage.driver=clickhouse \
  --set storage.clickhouseEndpoint=http://clickhouse.observability:8123 \
  --set metaStore.driver=postgres \
  --set objectStore.driver=s3 \
  --set objectStore.s3Endpoint=http://minio.observability:9000 \
  --set objectStore.s3Bucket=caliper-blobs
```

The chart ships with `/healthz` liveness/readiness probes and standard Prometheus scrape annotations (`prometheus.io/scrape: "true"`, `prometheus.io/path: "/metrics"`).

---

<a id="rbac-file"></a>

## 4. RBAC & Security Configuration (`--auth-config`)

The [config loader](../server/internal/auth/rbac.go) expects a `keys` array. Use an individual `key` and `actor` per principal. The following strings are placeholders. Replace every one before use, keep the file out of Git and grant read access only to the service account.

```json
{
  "keys": [
    { "key": "REPLACE_INGEST", "actor": "mobile-fleet", "role": "ingest_only", "app_ids": ["com.example.app"] },
    { "key": "REPLACE_VIEWER", "actor": "release-check", "role": "viewer", "app_ids": ["com.example.app"] },
    { "key": "REPLACE_OPERATOR", "actor": "ci-release", "role": "operator", "app_ids": ["com.example.app"] }
  ]
}
```

To test locally, append `--auth-config /path/to/rbac.json` to the **single-binary** startup command and restart. Set `CALIPER_VIEWER_KEY` securely in a separate terminal. A valid viewer key for the selected app should return HTTP 200, even if the list is empty.

```bash
curl -fsS -H "X-Caliper-Key: ${CALIPER_VIEWER_KEY:?set a test viewer key}" \
  'http://127.0.0.1:18080/v1/releases?app_id=com.example.app&platform=android&env=dev'
```

A viewer can read analytics. Use a separate operator key for release registration and symbol uploads. The `admin` role can read audit logs. Omitting `app_ids` or supplying an empty list grants access across applications. Use explicit scopes. The legacy `--api-key` flag leaves analytics reads open. Use `--auth-config` for role-based access.

For audited session lookups supply a meaningful reason (at least four characters). Audit entries in a persistent embedded store use `audit.wal.jsonl`. Review `GET /v1/audit/logs` with an authorized admin account. Check persistence for your chosen storage backend.

---

## 5. CI/CD Zero-Lie Release Quality Gate

Use the [local composite action](../packages/github-action/release-gate/action.yml) after checking out the repository. It builds the CLI from the adjacent `server` directory. Set `app-id` to your release's app. For PR comments, grant the job the necessary write permission or leave `post-pr-comment` disabled. The action has no `adapter` input. For the native-only comparison use the [CLI example](release-safety.md) instead.

```yaml
- uses: ./packages/github-action/release-gate
  with:
    server-url: https://apm.example.com
    api-key: ${{ secrets.CALIPER_API_KEY }}
    app-id: com.example.app
    platform: android
    baseline-version: "1.0.0"
    candidate-version: "1.1.0"
    require-symbols: "true"
    post-pr-comment: "false"
```

The CLI returns `0` for PASS, `2` for BLOCK, `3` for GATED (insufficient or incompatible evidence) and `1` on usage or connection errors. The action defaults to requiring symbols. Leave `allow-gated` disabled in deployment jobs.

---

## 6. Self-Observability

- **Health**: `GET /healthz`
- **Telemetry Data Integrity**: `GET /v1/ops/source-health?platform=android` (contract acceptance rate, symbol coverage %, zero-frame window isolation ratio)
- **Prometheus Metrics**: `GET /metrics` (`caliper_ingest_events_accepted_total`, `caliper_ingest_events_rejected_total`, `caliper_storage_total_events`, etc.)
- **OTLP Export**: `GET /v1/otlp/export?platform=android`
