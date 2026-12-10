# tabula

![Version: 0.1.0](https://img.shields.io/badge/Version-0.1.0-informational?style=flat-square) ![AppVersion: 1.0.0](https://img.shields.io/badge/AppVersion-1.0.0-informational?style=flat-square)

This chart deploys tabula-server, the GDPR data-subject-request engine that plans, assembles and settles access and erasure jobs across registered sections — with its gRPC task API for remote workers, the optional HTTP request API for host backends, Postgres as the job store, object storage for the export volumes, file-backed configuration rolled out through checksum annotations, and optional Prometheus metrics.

tabula-server is one process: the gRPC task API remote workers call
(`tabula.task.v1.TaskService`), the engine that plans, assembles and settles access and erasure
jobs from the section catalog, the sweeper, and optionally the HTTP request API host backends call
for their subjects. Every replica runs the same process and replicas share only PostgreSQL and the
blob stores, so the Deployment scales out.

## Prerequisites

- Kubernetes 1.28+
- Helm 3 or 4
- A PostgreSQL the server can own a schema in. `postgresql.enabled` runs an evaluation-tier one in
  the release; anything that matters belongs on a PostgreSQL somebody operates.
- At least one blob store for the export parts and volumes: S3, GCS, Azure Blob, or a
  `filesystem` store on a volume you mount (single replica only).
- The token issuer remote workers authenticate against. In Kubernetes that is the API server's
  service-account issuer, and each worker presents a projected ServiceAccount token minted for
  `auth.audience`.
- The Prometheus Operator CRDs, if a ServiceMonitor is enabled
- Cilium 1.16+, if `networkPolicy.engine` is `cilium` or `both`

## Quick start

```shell
helm repo add timschoenle https://timschoenle.github.io/helm-charts
helm repo update

helm install [RELEASE_NAME] timschoenle/tabula \
  --namespace [NAMESPACE] --create-namespace \
  --set auth.issuer=https://kubernetes.default.svc.cluster.local \
  --set databaseUrl='postgres://tabula:...@postgres:5432/tabula' \
  --set tasks.leaseTokenKey="$(openssl rand -base64 32)" \
  --set keys.current=k1 \
  --set keys.keys.k1="$(openssl rand -base64 32)" \
  --set blobs.main.backend=s3 \
  --set blobs.main.s3.bucket=tabula-exports \
  --set blobs.main.s3.region=eu-central-1 \
  --set blobs.main.s3.access_key_id=... \
  --set blobs.main.s3.secret_access_key=...
```

The chart refuses to render without the issuer, a database, the lease token key, a key ring and a
blob store, because the server refuses to start without them. Upgrade with
`helm upgrade [RELEASE_NAME] timschoenle/tabula -n [NAMESPACE]`, remove with
`helm uninstall [RELEASE_NAME] -n [NAMESPACE]`.

## Who may call

- **Remote workers** call the task API on the `grpc` port. `workers` maps each token's `sub` (for a
  ServiceAccount, `system:serviceaccount:<namespace>:<name>`) to the sections it may register and
  serve.
- **Host backends** call the request API on the `http` port, with `requests.enabled`. Only the
  principals under `requests.hosts` are accepted, and the host vouches for the subject, so list
  backends only, never a token a browser holds.

Both APIs speak plaintext (h2c gRPC and HTTP/1.1) and carry bearer tokens. The chart therefore
renders no Ingress or HTTPRoute: keep the Service on the cluster network, or put a mesh's mTLS or
a TLS-terminating proxy in front of it. With `networkPolicy.enabled`, allow the workers' and hosts'
namespaces through `networkPolicy.extraIngress`, and PostgreSQL and the blob stores through
`networkPolicy.extraEgress` where the defaults do not already reach them.

When the issuer's key set cannot be fetched, `auth.tokenReview` falls back to the cluster's
TokenReview API. It needs `automountServiceAccountToken: true`, and with `rbac.create` the chart
binds the ServiceAccount to `system:auth-delegator`.

## Configuration

Every setting the image reads is described by the configuration contract this chart vendors, and
the chart's own values are mapped onto it one by one. To see the mapping:

```shell
just explain tabula
```

The chart writes its configuration to a file rather than to the environment. That is not a style
choice: the loader refuses a key supplied by both layers, and a value in the environment is
readable by `kubectl describe pod` and by every child process the container starts.

`config` is the escape hatch — a raw tree merged over everything the chart derives from the
first-class values above it, so it can both extend and override them. `configExtraToml` is
appended verbatim after that, for anything the TOML renderer cannot express.

Two tables are switched rather than always written, because the server serves a listener whenever
the table is present: `requests.enabled` writes `[requests]` and `metrics.enabled` writes
`[metrics]`. The container and Service ports follow `tasks.listen`, `requests.listen` and
`metrics.listen`.

The image has no health endpoint yet, so every probe is a TCP check on the gRPC listener.

## Operations

`tabula-admin` ships in the same image and runs operator commands against the job store with the
server's configuration:

```shell
DEPLOYMENT=$(kubectl -n [NAMESPACE] get deploy \
  -l app.kubernetes.io/instance=[RELEASE_NAME],app.kubernetes.io/name=tabula \
  -o jsonpath='{.items[0].metadata.name}')
kubectl -n [NAMESPACE] exec "deploy/${DEPLOYMENT}" -- tabula-admin jobs list --kind erase --status failed
```

The Deployment is named like every other object in the release (`fullnameOverride`, or the release
name with `-tabula` appended unless it already contains it), so the command looks it up by label.
With `nameOverride`, use that value for `app.kubernetes.io/name`.

The [runbook](https://github.com/TimSchoenle/tabula/blob/main/docs/runbook.md) says when to use
which command, and [docs/stability.md](https://github.com/TimSchoenle/tabula/blob/main/docs/stability.md)
how upgrades and downgrades work across releases.

## Credentials

Point `existingSecret` at a Secret you created yourself to keep the values out of the Helm
release object entirely. The key ring and the blob stores' access keys arrive one file per entry,
`keys__keys__<id>` and `blobs__<id>__<backend>__<field>`; under `existingSecret` keep listing each
key id and each credential field in `values.yaml` with an empty value, so the pod knows which files
to project.

Rotating an inline key ring (`keys.keys`) takes a rollout, not just an edit. The server reads
`keys.keys` once at start; only a mounted `keys.dir` is watched. A chart-managed Secret changes
the pod template's checksum and rolls the pods by itself, but a change inside an `existingSecret`
does not. Rotate in two releases:

1. Add the new key under a new id (under `existingSecret`, to the Secret and as an empty entry in
   `keys.keys`), keep `keys.current` on the old id, and roll every replica
   (`kubectl rollout restart` for an `existingSecret`).
2. Once every replica runs with both keys, point `keys.current` at the new id and roll again.

Keep the old key in the ring until no retained export still needs it.

The table below is generated from the contract by `just config-readme` and must not be edited by
hand. What the contract cannot say — the chart value that carries a credential, and the condition
under which a release needs it — goes in `config-contract.yaml` under `credentials:`, and appears
here as two more columns. A chart whose contract declares no credential carries neither the
markers nor this section.

<!-- @config-credentials -->
Every credential below is read from a **file in the secrets directory**, named for the
configuration path it carries with `.` written as `__`. A file spelt any other way is
mounted and never read. Those names are the keys of the Secret this chart mounts, except
where a note below says otherwise.

| Secrets file | Required | Chart value | When |
|---|---|---|---|
| `database_url` | yes | `databaseUrl` | always — the job store is opened during startup |
| `keys__keys` | no |  | unless `keys.dir` names a mounted ring; one Secret key `keys__keys__<id>` per id in `keys.keys` |
| `ledger_key` | no | `ledgerKey` | to replay erasures after a backup restore |
| `requests__ticket_key` | no | `requests.ticketKey` | `requests.enabled`, for HMAC ticket digests |
| `tasks__lease_token_key` | yes | `tasks.leaseTokenKey` | always — it seals every lease token |

The same value is addressable as the variable `TABULA_<PATH>`, upper-cased with `.`
written as `__`, and that spelling with `_FILE` appended names a file whose contents
supply it.
<!-- @config-credentials end -->

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| affinity | object | `{}` | Explicit affinity rules. Wins over `podAntiAffinity`. |
| archive | object | `{"compressionLevel":null,"compressionMemory":null,"encoding":null,"format":null,"parallelEntries":null,"prefix":"export","volumeMaxBytes":1073741824}` | The `archive` settings. |
| archive.compressionLevel | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | DEFLATE level of every entry: 0 stores, 9 compresses hardest (`archive.compression_level`). |
| archive.compressionMemory | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | About how many bytes compression may hold: 3 MiB per parallel entry at least (`archive.compression_memory`). |
| archive.encoding | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | How rows are written into part entries: `ndjson` as stored, `json` as one array per part, or `csv` with a header row (`archive.encoding`). |
| archive.format | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | How volumes are packaged: `sealed` for the host to open and stream, or `aes_zip` for a password-protected ZIP the blob store can serve (`archive.format`). |
| archive.parallelEntries | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Parts of a volume compressed at once, each on its own blocking thread (`archive.parallel_entries`). |
| archive.prefix | string | `"export"` | Start of every volume's file name: 1 to 32 of `[a-z0-9-]` (`archive.prefix`). |
| archive.volumeMaxBytes | int | `1073741824` | Largest volume, in bytes; at least four parts of the largest size (`archive.volume_max_bytes`). |
| auth | object | `{"audience":"tabula","bearerTokenPath":null,"caPath":null,"issuer":"","jwksUri":null,"timeout":"10s","tokenReview":false}` | The `auth` settings. |
| auth.audience | string | `"tabula"` | The audience tokens must be minted for (`aud`) (`auth.audience`). |
| auth.bearerTokenPath | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | A token file sent when fetching keys, for an issuer that serves them only to authenticated callers (the Kubernetes API server) (`auth.bearer_token_path`). |
| auth.caPath | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | CA bundle for the issuer, such as the cluster CA (`auth.ca_path`). |
| auth.issuer | string | `""` | The token issuer (`iss`): in Kubernetes, the API server's service-account issuer (`auth.issuer`). |
| auth.jwksUri | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | The issuer's key set; discovered from the issuer when unset (`auth.jwks_uri`). |
| auth.timeout | string | `"10s"` | Longest a key fetch or token review may take (`auth.timeout`). |
| auth.tokenReview | bool | `false` | Fall back to the cluster's TokenReview API when the key set cannot be fetched. Needs the `system:auth-delegator` ClusterRole (`auth.token_review`). |
| automountServiceAccountToken | bool | `false` | Mount the ServiceAccount API token into the pod. Set on the pod itself, which is what actually keeps the token out of the container: the ServiceAccount-level setting is ignored as soon as a pod names a different account. |
| autoscaling | object | `{"enabled":false,"maxReplicas":5,"minReplicas":1,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":80}` | Horizontal Pod Autoscaler over the Deployment. Replicas share only Postgres and the blob stores, so the server scales out. While it is enabled the Deployment renders no `replicas`, so `replicaCount` is ignored and a `helm upgrade` leaves the current scale alone. |
| autoscaling.enabled | bool | `false` | Enable Horizontal Pod Autoscaler (HPA) |
| autoscaling.maxReplicas | int | `5` | Maximum replicas |
| autoscaling.minReplicas | int | `1` | Minimum replicas |
| autoscaling.targetCPUUtilizationPercentage | int | `80` | Target CPU utilization (%) |
| autoscaling.targetMemoryUtilizationPercentage | int | `80` | Target memory utilization (%) |
| blobs | object | `{}` | The blob stores, by id: 1 to 64 of `[a-z0-9_-]`. With one store, `placement` may be left out (`blobs`). Written as the image reads it, except the access keys (`s3.access_key_id`, `s3.secret_access_key`, `azure.access_key`, `gcs.service_account_key`): those are taken out of the ConfigMap and delivered as files in the secrets directory, `blobs__<id>__<backend>__<field>`. Under `existingSecret` keep each credential field with an empty value and put the file in that Secret. A `filesystem` store needs a volume at `root`, mounted through `extraVolumes` and `extraVolumeMounts`, and holds a single replica's blobs only. |
| commonAnnotations | object | `{}` | Annotations added to every object this chart creates. |
| commonLabels | object | `{}` | Labels added to every object this chart creates. |
| config | object | `{}` | loader refuses to combine with a file. |
| configExtraToml | string | `""` | Verbatim TOML added to the rendered configuration, after its top-level keys and before its first table, so the top-level keys written here stay top-level. A key or table the rendered configuration already defines is refused at render time. The escape hatch for the shapes the chart's TOML renderer cannot express. |
| configMount | object | `{"configDir":"/etc/tabula/config","secretsDir":"/etc/tabula/secrets"}` | Where the rendered configuration and the credential files are mounted. Neither is ever mounted with `subPath`: a subPath mount is resolved once at container start and never receives kubelet updates. |
| configMount.configDir | string | `"/etc/tabula/config"` | Directory the rendered `config.toml` is mounted at, passed as `TABULA_CONFIG`. The loader merges every `*.toml` in it. |
| configMount.secretsDir | string | `"/etc/tabula/secrets"` | Directory the credential files are mounted at, passed as `TABULA_SECRETS_DIR`. |
| databaseUrl | string | `""` | The Postgres URL of the job store. Supply it from the secrets directory or a `_FILE` variable, never from the TOML file (`database_url`). Delivered as the secrets-directory file `database_url`. |
| engine | object | `{"gone":"fail","goneAfter":"1d","profile":{"classes":["control","extract.light","extract.heavy"],"concurrency":4,"lease":"30s","maxTaskCost":1000000000},"refresh":"30s","runtime":{"blobSweepDelay":null,"blobSweepTimeout":null,"heavyClass":"extract.heavy","heavyCost":100000,"lightClass":"extract.light","pollMax":null,"pollMin":null,"reapInterval":null,"settleTimeout":null,"shutdownGrace":null}}` | The `engine` settings. |
| engine.gone | string | `"fail"` | What happens to a gone section's tasks: `fail` the job, or `skip_exports` (`engine.gone`). |
| engine.goneAfter | string | `"1d"` | How long a section's service may go without claiming or registering before the section is marked gone (`engine.gone_after`). |
| engine.profile | object | `{"classes":["control","extract.light","extract.heavy"],"concurrency":4,"lease":"30s","maxTaskCost":1000000000}` | The `engine.profile` settings. |
| engine.profile.classes | list | `["control","extract.light","extract.heavy"]` | Task classes this worker claims (`engine.profile.classes`). |
| engine.profile.concurrency | int | `4` | Tasks run at once (`engine.profile.concurrency`). |
| engine.profile.lease | string | `"30s"` | How long a claimed task may go without a heartbeat before another worker may take it (`engine.profile.lease`). |
| engine.profile.maxTaskCost | int | `1000000000` | Largest task cost this worker will claim (`engine.profile.max_task_cost`). |
| engine.refresh | string | `"30s"` | How often the section catalog is read (`engine.refresh`). |
| engine.runtime | object | `{"blobSweepDelay":null,"blobSweepTimeout":null,"heavyClass":"extract.heavy","heavyCost":100000,"lightClass":"extract.light","pollMax":null,"pollMin":null,"reapInterval":null,"settleTimeout":null,"shutdownGrace":null}` | The `engine.runtime` settings. |
| engine.runtime.blobSweepDelay | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Wait after a job ends before each of its blob sweeps (see [`JobStore::blob_sweeps_due`]). Must be at least twice the lease plus `settle_timeout`, so a writer that lost its lease has stopped (`engine.runtime.blob_sweep_delay`). |
| engine.runtime.blobSweepTimeout | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Longest one job's blob sweep may delete for; a slower one is abandoned and deferred. The job is held twice as long (see [`JobStore::begin_blob_sweep`]), so a retry never starts while a delete may still run (`engine.runtime.blob_sweep_timeout`). |
| engine.runtime.heavyClass | string | `"extract.heavy"` | Class given to partitions costing more than `heavy_cost` (`engine.runtime.heavy_class`). |
| engine.runtime.heavyCost | int | `100000` | The light/heavy threshold, in estimated rows (`engine.runtime.heavy_cost`). |
| engine.runtime.lightClass | string | `"extract.light"` | Class given to partitions costing at most `heavy_cost` (`engine.runtime.light_class`). |
| engine.runtime.pollMax | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Longest idle wait between empty claims (`engine.runtime.poll_max`). |
| engine.runtime.pollMin | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | First idle wait between empty claims; doubles up to `poll_max` (`engine.runtime.poll_min`). |
| engine.runtime.reapInterval | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | How often this worker repairs expired leases (see [`JobStore::reap`]) and sweeps the blobs of ended jobs (`engine.runtime.reap_interval`). |
| engine.runtime.settleTimeout | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Longest wait for one store call that settles a task, so a hung store cannot hang shutdown (`engine.runtime.settle_timeout`). |
| engine.runtime.shutdownGrace | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | How long in-flight tasks may run on after shutdown before their leases are released (`engine.runtime.shutdown_grace`). |
| existingSecret | string | `""` | which files to project. |
| extraEnv | list | `[]` | Additional environment variables for the application container. |
| extraVolumeMounts | list | `[]` | Additional volume mounts added to the application container. |
| extraVolumes | list | `[]` | Additional volumes added to the pod. |
| fullnameOverride | string | `""` | Override the full generated resource name. |
| image | object | `{"pullPolicy":"","registry":"","repository":"timschoenle/tabula-server","tag":"v1.0.0@sha256:7a8997e71276b3414a7b5317b7f6d43a181fa0756f49c78f83ba83deebcf6ee8"}` | Container image the pod runs, composed as `registry/repository:tag`. |
| image.pullPolicy | string | `""` | The image pull policy. Empty resolves automatically from the tag/digest. |
| image.registry | string | `""` | Registry host. Empty means Docker Hub. |
| image.repository | string | `"timschoenle/tabula-server"` | The container image repository. |
| image.tag | string | `"v1.0.0@sha256:7a8997e71276b3414a7b5317b7f6d43a181fa0756f49c78f83ba83deebcf6ee8"` | The container image tag. Defaults to the chart's `appVersion` when empty. |
| imagePullSecrets | list | `[]` | Optional image pull secrets for private registries |
| keys | object | `{"current":null,"dir":null,"keys":{}}` | The `keys` settings. |
| keys.current | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Id of the key that wraps new data keys, when `keys` holds the ring (`keys.current`). |
| keys.dir | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Directory holding one file per key and a `current` file, as a mounted Secret lays it out (`keys.dir`). |
| keys.keys | object | `{}` | The key ring, by id, each key 32 bytes of standard base64 (`openssl rand -base64 32`). Each entry is delivered as its own file in the secrets directory, `keys__keys__<id>`, and never written into the ConfigMap. Previous keys stay listed until no data key wrapped with them remains. Under `existingSecret` list each id with an empty value, so the pod knows which files to project, and put the keys in that Secret. Set exactly one of this and `keys.dir`. |
| kubeVersionOverride | string | `""` | Kubernetes version to target when branching on API availability. Lets `helm template` render for a specific cluster version without a live connection. |
| ledgerKey | string | `""` | The key erasure-ledger digests are made with: at least 32 bytes of standard base64. Without it, erasures are not recorded for replay after a backup restore (`ledger_key`). Delivered as the secrets-directory file `ledger_key`. |
| livenessProbe | object | `{"enabled":true,"failureThreshold":3,"initialDelaySeconds":10,"periodSeconds":10,"tcpSocket":{"port":"grpc"},"timeoutSeconds":5}` | Liveness probe, whose failure restarts the container. `successThreshold` is dropped from the rendered probe, because the API server accepts nothing but 1 there. |
| livenessProbe.enabled | bool | `true` | Enable liveness probe |
| livenessProbe.failureThreshold | int | `3` | Failure threshold |
| livenessProbe.initialDelaySeconds | int | `10` | Initial delay before probe starts |
| livenessProbe.periodSeconds | int | `10` | Probe frequency |
| livenessProbe.tcpSocket | object | `{"port":"grpc"}` | The probe handler, in the same four forms `startupProbe.tcpSocket` accepts; set `tcpSocket: null` when switching to another one. |
| livenessProbe.tcpSocket.port | string | `"grpc"` | Port the probe connects to |
| livenessProbe.timeoutSeconds | int | `5` | Probe timeout |
| maxConnections | int | `16` | Connections the server keeps to Postgres (`max_connections`). |
| metrics | object | `{"enabled":false,"listen":"0.0.0.0:9090","serviceMonitor":{"enabled":false,"interval":"30s","labels":{},"metricRelabelings":[],"relabelings":[],"scrapeTimeout":"10s"}}` | The Prometheus scrape endpoint and the objects that scrape it. |
| metrics.enabled | bool | `false` | Serve `GET /metrics` on `metrics.listen`. Writes the `[metrics]` table into the configuration, whose presence is what makes the server bind the listener, and declares the `metrics` container and Service port. Off, no scrape listener exists. |
| metrics.listen | string | `"0.0.0.0:9090"` | Address the scrape endpoint (`GET /metrics`) listens on. It has no authentication: keep it on the cluster network (`metrics.listen`). |
| metrics.serviceMonitor | object | `{"enabled":false,"interval":"30s","labels":{},"metricRelabelings":[],"relabelings":[],"scrapeTimeout":"10s"}` | Prometheus Operator scrape configuration. |
| metrics.serviceMonitor.enabled | bool | `false` | Create a ServiceMonitor. Needs `metrics.enabled` and the Prometheus Operator CRDs; the render fails rather than skipping the object, because a release that quietly drops its ServiceMonitor installs cleanly and is never scraped. |
| metrics.serviceMonitor.interval | string | `"30s"` | Scrape interval. |
| metrics.serviceMonitor.labels | object | `{}` | Extra labels, e.g. the `release` label a Prometheus Operator `serviceMonitorSelector` requires. |
| metrics.serviceMonitor.metricRelabelings | list | `[]` | `metricRelabelings` applied to every sample the scrape returns. |
| metrics.serviceMonitor.relabelings | list | `[]` | `relabelings` applied to the scrape target before the scrape. |
| metrics.serviceMonitor.scrapeTimeout | string | `"10s"` | Scrape timeout. |
| migrate | bool | `true` | Apply tabula's migrations at startup. Turn off when the schema is migrated by another tool (`export_migrations`) (`migrate`). |
| nameOverride | string | `""` | Override the chart name used in resource names and labels. |
| namespaceOverride | string | `""` | Deploy into a namespace other than the release namespace. |
| networkPolicy | object | `{"cilium":{"description":"","egress":{"customRules":[],"dnsMatchPatterns":[],"entityPorts":[],"fqdnPorts":[],"httpRules":[],"toEntities":[],"toFQDNs":[]},"enableDefaultDeny":true,"extraEgress":[],"extraIngress":[],"ingress":{"customRules":[],"fromEntities":[]}},"egress":{"cidr":"0.0.0.0/0","customRules":[],"dns":{"enabled":true,"namespaceSelector":{"kubernetes.io/metadata.name":"kube-system"},"podSelector":{"k8s-app":"kube-dns"}},"enabled":true,"except":["10.0.0.0/8","172.16.0.0/12","192.168.0.0/16","169.254.0.0/16"],"http":{"enabled":false},"https":{"enabled":true}},"enabled":false,"engine":"kubernetes","extraEgress":[],"extraIngress":[],"ingress":{"controller":{"enabled":true,"namespace":"traefik","ports":[],"selector":{"app.kubernetes.io/name":"traefik"}},"customRules":[],"enabled":true,"gateway":{"enabled":true,"namespace":"","ports":[],"selector":{}},"monitoring":{"enabled":true,"namespace":"monitoring","namespaceSelector":{},"ports":[]}}}` | Network policy configuration |
| networkPolicy.cilium | object | `{"description":"","egress":{"customRules":[],"dnsMatchPatterns":[],"entityPorts":[],"fqdnPorts":[],"httpRules":[],"toEntities":[],"toFQDNs":[]},"enableDefaultDeny":true,"extraEgress":[],"extraIngress":[],"ingress":{"customRules":[],"fromEntities":[]}}` | Cilium-only additions, used when `engine` is `cilium` or `both`. Everything above is translated into the CiliumNetworkPolicy automatically; these are the rules the portable API has no way to express.  `extraIngress`, `extraEgress` and the per-section `customRules` above are *not* carried over: those are verbatim `networking.k8s.io/v1` rule objects and are not valid CNP. The fields below are their counterparts. |
| networkPolicy.cilium.description | string | `""` | `spec.description`, which Cilium surfaces in `cilium policy get` and in Hubble flow verdicts. The one place to record why a rule exists where an operator debugging a drop will actually see it. |
| networkPolicy.cilium.egress | object | `{"customRules":[],"dnsMatchPatterns":[],"entityPorts":[],"fqdnPorts":[],"httpRules":[],"toEntities":[],"toFQDNs":[]}` | Cilium-only egress rules. |
| networkPolicy.cilium.egress.customRules | list | `[]` | Additional egress rules in CiliumNetworkPolicy form, appended verbatim. |
| networkPolicy.cilium.egress.dnsMatchPatterns | list | `[]` | What the DNS proxy may resolve, e.g. `- matchPattern: "*.example.com"`. Defaults to everything, which only permits the lookup — an answer is still only reachable if some rule allows the address. |
| networkPolicy.cilium.egress.entityPorts | list | `[]` | Restrict the `toEntities` rule to specific ports. Empty means all ports. |
| networkPolicy.cilium.egress.fqdnPorts | list | `[]` | Ports the `toFQDNs` rule allows. Defaults to TCP/443. |
| networkPolicy.cilium.egress.httpRules | list | `[]` | L7 HTTP rules layered onto the `toFQDNs` rule, e.g. `- method: GET` / `path: "/v1/.*"`. Turns "may reach this host" into "may make these requests to this host". Costs a proxy hop per connection. |
| networkPolicy.cilium.egress.toEntities | list | `[]` | Named destination sets, e.g. `world` for everything outside the cluster, or `kube-apiserver`. Not a synonym for the `egress.cidr`/`except` translation: `world` does not carve out the cloud metadata endpoint the way those defaults do. |
| networkPolicy.cilium.egress.toFQDNs | list | `[]` | Destinations by name rather than by address, e.g. `- matchName: api.example.com` or `- matchPattern: "*.example.com"`. This is the rule the CIDR-based `egress.https` was always a poor approximation of: "may reach the internet on 443" permits every public host that exists, where this permits the ones the application actually talks to.  Enforced against the addresses Cilium's DNS proxy saw returned for the name, so `egress.dns.enabled` must stay on — the render fails if it is not. |
| networkPolicy.cilium.enableDefaultDeny | bool | `true` | State default-deny explicitly rather than relying on it being implied by the presence of rules. This is what makes the intentional default-deny case — a policy with an empty rule list — actually deny, instead of being treated as no policy at all. Cilium 1.16+. |
| networkPolicy.cilium.extraEgress | list | `[]` | Extra egress rules in CiliumNetworkPolicy form, appended regardless of `egress.enabled`. |
| networkPolicy.cilium.extraIngress | list | `[]` | Extra ingress rules in CiliumNetworkPolicy form, appended regardless of `ingress.enabled`. |
| networkPolicy.cilium.ingress | object | `{"customRules":[],"fromEntities":[]}` | Cilium-only ingress rules. |
| networkPolicy.cilium.ingress.customRules | list | `[]` | Additional ingress rules in CiliumNetworkPolicy form, appended verbatim. |
| networkPolicy.cilium.ingress.fromEntities | list | `[]` | Named source sets, e.g. `cluster`, `host`, `remote-node`, `world`, `kube-apiserver`. A named entity stays correct when the cluster is renumbered; a CIDR list does not. |
| networkPolicy.egress | object | `{"cidr":"0.0.0.0/0","customRules":[],"dns":{"enabled":true,"namespaceSelector":{"kubernetes.io/metadata.name":"kube-system"},"podSelector":{"k8s-app":"kube-dns"}},"enabled":true,"except":["10.0.0.0/8","172.16.0.0/12","192.168.0.0/16","169.254.0.0/16"],"http":{"enabled":false},"https":{"enabled":true}}` | Egress configuration |
| networkPolicy.egress.cidr | string | `"0.0.0.0/0"` | Destination CIDR for the HTTP/HTTPS rules |
| networkPolicy.egress.customRules | list | `[]` | Custom egress rules |
| networkPolicy.egress.dns | object | `{"enabled":true,"namespaceSelector":{"kubernetes.io/metadata.name":"kube-system"},"podSelector":{"k8s-app":"kube-dns"}}` | DNS configuration for egress |
| networkPolicy.egress.dns.enabled | bool | `true` | Allow egress to DNS |
| networkPolicy.egress.dns.namespaceSelector | object | `{"kubernetes.io/metadata.name":"kube-system"}` | Namespace selector for the DNS service |
| networkPolicy.egress.dns.podSelector | object | `{"k8s-app":"kube-dns"}` | Pod selector for the DNS service |
| networkPolicy.egress.enabled | bool | `true` | Enable egress rules |
| networkPolicy.egress.except | list | `["10.0.0.0/8","172.16.0.0/12","192.168.0.0/16","169.254.0.0/16"]` | CIDRs carved out of `cidr`. Defaults exclude RFC1918 private space and link-local 169.254.0.0/16, which covers the cloud instance metadata endpoint. |
| networkPolicy.egress.http | object | `{"enabled":false}` | HTTP configuration for egress |
| networkPolicy.egress.http.enabled | bool | `false` | Allow egress to HTTP (TCP/80) |
| networkPolicy.egress.https | object | `{"enabled":true}` | HTTPS configuration for egress |
| networkPolicy.egress.https.enabled | bool | `true` | Allow egress to HTTPS (TCP/443) |
| networkPolicy.enabled | bool | `false` | Enable network policies |
| networkPolicy.engine | string | `"kubernetes"` | Which policy dialect to render. `kubernetes` emits the portable `networking.k8s.io/v1` pair; `cilium` emits `CiliumNetworkPolicy`, which can express FQDN destinations, named entities and L7 rules that the portable API cannot; `both` emits both, for the window in which a cluster is migrating between CNIs.  The engine picks the dialect, not the rules: every value below is translated either way. |
| networkPolicy.extraEgress | list | `[]` | Extra egress rules appended regardless of `egress.enabled`. |
| networkPolicy.extraIngress | list | `[]` | Extra ingress rules appended regardless of `ingress.enabled`. |
| networkPolicy.ingress | object | `{"controller":{"enabled":true,"namespace":"traefik","ports":[],"selector":{"app.kubernetes.io/name":"traefik"}},"customRules":[],"enabled":true,"gateway":{"enabled":true,"namespace":"","ports":[],"selector":{}},"monitoring":{"enabled":true,"namespace":"monitoring","namespaceSelector":{},"ports":[]}}` | Ingress configuration |
| networkPolicy.ingress.controller | object | `{"enabled":true,"namespace":"traefik","ports":[],"selector":{"app.kubernetes.io/name":"traefik"}}` | Ingress Controller configuration |
| networkPolicy.ingress.controller.enabled | bool | `true` | Allow ingress from Ingress Controller |
| networkPolicy.ingress.controller.namespace | string | `"traefik"` | Namespace where Ingress Controller is running (default: traefik) |
| networkPolicy.ingress.controller.ports | list | `[]` | Restrict the rule to specific ports. Empty means all ports. |
| networkPolicy.ingress.controller.selector | object | `{"app.kubernetes.io/name":"traefik"}` | Pod selector for Ingress Controller (default: Traefik label) |
| networkPolicy.ingress.customRules | list | `[]` | Custom ingress rules |
| networkPolicy.ingress.enabled | bool | `true` | Enable ingress rules |
| networkPolicy.ingress.gateway | object | `{"enabled":true,"namespace":"","ports":[],"selector":{}}` | Allow traffic from the Gateway API data plane. Only rendered when `gateway.enabled` is also set, so it costs nothing on a chart exposed through an Ingress.  Needs no configuration in the common case: the Gateway that must be admitted is by definition the one `gateway.parentRefs` names, so both fields below are derived from it. |
| networkPolicy.ingress.gateway.enabled | bool | `true` | Allow ingress from the Gateway's data plane. |
| networkPolicy.ingress.gateway.namespace | string | `""` | Namespace the data plane runs in. Empty derives it from `gateway.parentRefs`. |
| networkPolicy.ingress.gateway.ports | list | `[]` | Restrict the rule to specific ports. Empty means all ports. |
| networkPolicy.ingress.gateway.selector | object | `{}` | Pod selector matching the data plane. Empty derives `gateway.networking.k8s.io/gateway-name: <parentRef>`, the label Cilium, Envoy Gateway, Istio and NGINX Gateway Fabric all put on the pods they provision for a Gateway. |
| networkPolicy.ingress.monitoring | object | `{"enabled":true,"namespace":"monitoring","namespaceSelector":{},"ports":[]}` | Monitoring configuration for ingress |
| networkPolicy.ingress.monitoring.enabled | bool | `true` | Allow ingress from monitoring namespace |
| networkPolicy.ingress.monitoring.namespace | string | `"monitoring"` | Namespace where monitoring tools are running |
| networkPolicy.ingress.monitoring.namespaceSelector | object | `{}` | Namespace selector matching the monitoring namespace, replacing `namespace` when set. For a Prometheus labelled rather than named, or one of several namespaces that scrape. |
| networkPolicy.ingress.monitoring.ports | list | `[]` | Restrict the rule to specific ports. Empty means all ports. |
| nodeSelector | object | `{}` | Node selector for pod assignment. |
| placement | object | `{"deliverable":{"stores":null},"part":{"stores":null},"regions":null,"stores":null}` | The `placement` settings. |
| placement.deliverable | object | `{"stores":null}` | The `placement.deliverable` settings. |
| placement.deliverable.stores | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | The stores, by id, each with its weight (`placement.deliverable.stores`). |
| placement.part | object | `{"stores":null}` | The `placement.part` settings. |
| placement.part.stores | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | The stores, by id, each with its weight (`placement.part.stores`). |
| placement.regions | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Placement of the jobs tagged with each region (`placement.regions`). |
| placement.stores | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Stores for every class of blob of a job without a region, by id, each with its weight (`placement.stores`). |
| podAnnotations | object | `{}` | Additional annotations to add to the pod. |
| podAntiAffinity | string | `""` | Shorthand for spreading replicas across nodes. `soft` prefers, `hard` requires. Ignored when `affinity` is set. |
| podDisruptionBudget | object | `{"enabled":false,"maxUnavailable":1,"minAvailable":null}` | PodDisruptionBudget for the pods. Set exactly one of `minAvailable` and `maxUnavailable`; the API server refuses a budget carrying both. With both `null` the chart renders `maxUnavailable: 1`. A `minAvailable` at or above `replicaCount` (without autoscaling) is refused too, since no eviction could ever satisfy it and every node drain would block on the pod. |
| podDisruptionBudget.enabled | bool | `false` | Enable PodDisruptionBudget |
| podDisruptionBudget.maxUnavailable | int | `1` | Maximum unavailable pods |
| podDisruptionBudget.minAvailable | string | `nil` | Minimum available pods |
| podLabels | object | `{}` | Additional labels to add to the pod. |
| podSecurityContext | object | `{"fsGroup":1001,"runAsGroup":1001,"runAsUser":1001}` | Pod security context, merged over the preset. |
| podSecurityContext.fsGroup | int | `1001` | Group ID for file system access |
| podSecurityContext.runAsGroup | int | `1001` | Primary group ID to run as |
| podSecurityContext.runAsUser | int | `1001` | User ID to run as |
| podSecurityContextPreset | string | `"restricted"` | Pod security context baseline. `restricted` applies the Pod Security Standards restricted profile (`runAsNonRoot`, `seccompProfile: RuntimeDefault`, `fsGroupChangePolicy: OnRootMismatch`) on top of the identity fields below. |
| postgresql | object | `{"auth":{"database":"tabula","password":"","username":"tabula"},"enabled":false,"image":{"pullPolicy":"","registry":"","repository":"postgres","tag":"18.7@sha256:64c8b0d31e4ab6ea665e8426ea406a94bf52de3c05b3a4a8bf713704eefa9328"},"persistence":{"enabled":true,"existingClaim":"","size":"8Gi","storageClassName":""},"resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}}}` | An evaluation-tier PostgreSQL in this release: one replica, one claim, no backups, no operator. It lets a bare cluster run the chart end to end. For anything that matters, leave it off and point `databaseUrl` at a PostgreSQL somebody operates. With it on and `databaseUrl` empty, the chart builds the URL for it. |
| postgresql.auth | object | `{"database":"tabula","password":"","username":"tabula"}` | Credentials for the bundled database. |
| postgresql.auth.database | string | `"tabula"` | Database name. |
| postgresql.auth.password | string | `""` | Database password. Required with `postgresql.enabled`; kept in a Secret of its own. |
| postgresql.auth.username | string | `"tabula"` | Database role. |
| postgresql.enabled | bool | `false` | Deploy the bundled PostgreSQL. |
| postgresql.image | object | `{"pullPolicy":"","registry":"","repository":"postgres","tag":"18.7@sha256:64c8b0d31e4ab6ea665e8426ea406a94bf52de3c05b3a4a8bf713704eefa9328"}` | Repository and tag for the bundled PostgreSQL. |
| postgresql.image.pullPolicy | string | `""` | The image pull policy. Empty resolves automatically from the tag/digest. |
| postgresql.image.registry | string | `""` | Registry host. Empty means Docker Hub. |
| postgresql.image.repository | string | `"postgres"` | Image repository: the official PostgreSQL image. |
| postgresql.image.tag | string | `"18.7@sha256:64c8b0d31e4ab6ea665e8426ea406a94bf52de3c05b3a4a8bf713704eefa9328"` | Image tag, pinned by digest. Changing the *major* version in place does not work: PostgreSQL refuses to start on a data directory written by a different major, and this chart runs no `pg_upgrade`. |
| postgresql.persistence | object | `{"enabled":true,"existingClaim":"","size":"8Gi","storageClassName":""}` | The volume the data directory lives on. |
| postgresql.persistence.enabled | bool | `true` | Persist the data directory on a PersistentVolumeClaim. Off, every job, audit row and erasure record is lost when the pod is rescheduled. |
| postgresql.persistence.existingClaim | string | `""` | Use an existing claim instead of creating one. |
| postgresql.persistence.size | string | `"8Gi"` | Requested volume size. |
| postgresql.persistence.storageClassName | string | `""` | Storage class. Empty uses the cluster default. |
| postgresql.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}}` | Resource requests and limits for the database container. |
| postgresql.resources.limits | object | `{"memory":"512Mi"}` | Resource limits. |
| postgresql.resources.limits.memory | string | `"512Mi"` | Maximum allowed memory usage. No CPU limit is set on purpose: it only throttles. |
| postgresql.resources.requests | object | `{"cpu":"100m","memory":"256Mi"}` | Resource requests. |
| postgresql.resources.requests.cpu | string | `"100m"` | Minimum CPU requested. |
| postgresql.resources.requests.memory | string | `"256Mi"` | Minimum guaranteed memory allocation. |
| priorityClassName | string | `""` | Optional Kubernetes PriorityClass name. |
| rbac | object | `{"create":true}` | Cluster RBAC the server needs. |
| rbac.create | bool | `true` | With `auth.tokenReview`, bind the ServiceAccount to the `system:auth-delegator` ClusterRole, which is what lets it call the TokenReview API. Turn off to manage the binding yourself. |
| readinessProbe | object | `{"enabled":true,"failureThreshold":3,"initialDelaySeconds":5,"periodSeconds":5,"tcpSocket":{"port":"grpc"},"timeoutSeconds":3}` | Readiness probe. While it fails the pod leaves the Service endpoints and keeps running. |
| readinessProbe.enabled | bool | `true` | Enable readiness probe |
| readinessProbe.failureThreshold | int | `3` | Failure threshold |
| readinessProbe.initialDelaySeconds | int | `5` | Initial delay before probe starts |
| readinessProbe.periodSeconds | int | `5` | Probe frequency |
| readinessProbe.tcpSocket | object | `{"port":"grpc"}` | The probe handler, in the same four forms `startupProbe.tcpSocket` accepts; set `tcpSocket: null` when switching to another one. |
| readinessProbe.tcpSocket.port | string | `"grpc"` | Port the probe connects to |
| readinessProbe.timeoutSeconds | int | `3` | Probe timeout |
| replicaCount | int | `1` | Number of application replicas. |
| requests | object | `{"delivery":{"channel":"host_stream","redirectTtl":"5m"},"enabled":false,"hosts":null,"listen":"0.0.0.0:8080","maxAttempts":5,"singletonClass":"control","ticketKey":"","ticketTtl":"5m"}` | The HTTP request API host backends call for their subjects (`tabula-axum`). |
| requests.delivery | object | `{"channel":"host_stream","redirectTtl":"5m"}` | The `requests.delivery` settings. |
| requests.delivery.channel | string | `"host_stream"` | `host_stream`, or `presigned_redirect` for AES ZIP volumes served by the blob store (`requests.delivery.channel`). |
| requests.delivery.redirectTtl | string | `"5m"` | How long a redirect URL stays valid, minted anew per download; 1s to 1h (`requests.delivery.redirect_ttl`). |
| requests.enabled | bool | `false` | Serve the request API on `requests.listen`. Writes the `[requests]` table into the configuration, whose presence is what makes the server bind the listener, and declares the `http` container and Service port. Needs `requests.hosts`. |
| requests.hosts | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | The host backends allowed to act for their subjects, by credential, each with the tenants it may act in (`requests.hosts`). |
| requests.listen | string | `"0.0.0.0:8080"` | Address the HTTP server listens on (`requests.listen`). |
| requests.maxAttempts | int | `5` | Attempts per task of a requested job (`requests.max_attempts`). |
| requests.singletonClass | string | `"control"` | The class the requested jobs' singleton tasks run in; one of `engine.profile.classes` (`requests.singleton_class`). |
| requests.ticketKey | string | `""` | Key tickets are digested with (HMAC-SHA-256): at least 32 bytes of standard base64. Plain SHA-256 when unset (`requests.ticket_key`). Delivered as the secrets-directory file `requests__ticket_key`. |
| requests.ticketTtl | string | `"5m"` | How long a minted ticket can be redeemed; at most an hour (`requests.ticket_ttl`). |
| resources | object | `{"limits":{"cpu":"100m","memory":"50Mi"},"requests":{"cpu":"10m","memory":"35Mi"}}` | Requests and limits for the container, passed through to the pod spec unchanged. |
| resources.limits | object | `{"cpu":"100m","memory":"50Mi"}` | Ceiling for the container. Past the memory limit the kubelet OOM-kills it; past the CPU limit it is throttled instead. |
| resources.limits.cpu | string | `"100m"` | Maximum CPU usage (e.g. 100m = 0.1 core) |
| resources.limits.memory | string | `"50Mi"` | Maximum memory usage (e.g. 64Mi) |
| resources.requests | object | `{"cpu":"10m","memory":"35Mi"}` | What the scheduler reserves. Without a CPU request the pod is BestEffort and is the first thing evicted under node pressure. |
| resources.requests.cpu | string | `"10m"` | Guaranteed CPU request |
| resources.requests.memory | string | `"35Mi"` | Guaranteed memory request |
| revisionHistoryLimit | int | `3` | Number of old ReplicaSets retained for rollback. |
| securityContext | object | `{}` | Container security context, merged over the preset. A writable /tmp is provided automatically via an emptyDir volume. |
| securityContextPreset | string | `"restricted"` | Container security context baseline. `restricted` drops all Linux capabilities and forbids privilege escalation, running as root and a writable root filesystem. |
| service | object | `{"annotations":{},"grpcPort":50051,"httpPort":8080,"metricsPort":9090,"type":"ClusterIP"}` | The Service in front of the pods. Remote workers reach the gRPC task API through it, host backends the request API. Both speak plaintext (h2c gRPC and HTTP/1.1) and carry bearer tokens: keep the Service on the cluster network, or put a service mesh's mTLS or a TLS-terminating proxy in front of it, and never expose it directly. |
| service.annotations | object | `{}` | Additional service annotations |
| service.grpcPort | int | `50051` | Service port of the gRPC task API. The container port is not configured here: it is the port half of `tasks.listen`. |
| service.httpPort | int | `8080` | Service port of the HTTP request API, with `requests.enabled`. The container port is the port half of `requests.listen`. |
| service.metricsPort | int | `9090` | Service port of the scrape endpoint, with `metrics.enabled`. The container port is the port half of `metrics.listen`. |
| service.type | string | `"ClusterIP"` | Kubernetes service type |
| serviceAccount | object | `{"annotations":{},"automountToken":false,"create":true,"name":""}` | ServiceAccount the pods run under. `create: false` with no `name` means the `default` one. |
| serviceAccount.annotations | object | `{}` | Additional annotations for the service account |
| serviceAccount.automountToken | bool | `false` | Whether to automount the service account token |
| serviceAccount.create | bool | `true` | Whether to create a dedicated service account |
| serviceAccount.name | string | `""` | Custom service account name (auto-generated if empty) |
| startupProbe | object | `{"enabled":true,"failureThreshold":60,"initialDelaySeconds":2,"periodSeconds":5,"successThreshold":1,"tcpSocket":{"port":"grpc"},"timeoutSeconds":3}` | Startup probe. The image has no health endpoint yet, so every probe is a TCP check on the gRPC listener, which binds once the configuration has loaded, the job store has been reached and the migrations have run. |
| startupProbe.enabled | bool | `true` | Enable startup probe |
| startupProbe.failureThreshold | int | `60` | Failure threshold. Generous, because the first start applies every migration before the listener binds. |
| startupProbe.initialDelaySeconds | int | `2` | Initial delay before probe starts |
| startupProbe.periodSeconds | int | `5` | Probe frequency |
| startupProbe.successThreshold | int | `1` | Success threshold |
| startupProbe.tcpSocket | object | `{"port":"grpc"}` | The probe handler. `httpGet`, `exec` and `grpc` are accepted in its place, but set `tcpSocket: null` with `exec` or `grpc`: Helm merges the new handler beside this default, and the probe takes the first handler set in the order `httpGet`, `tcpSocket`, `exec`, `grpc`, so a leftover `tcpSocket` wins over those two (an `httpGet` wins over it, but clearing it keeps the values honest). An enabled probe with no handler fails the render. |
| startupProbe.tcpSocket.port | string | `"grpc"` | Port the probe connects to |
| startupProbe.timeoutSeconds | int | `3` | Probe timeout |
| store | object | `{"maxDefer":"7d","maxInFlightPerJob":8,"retryAfterMax":"1h","retryBase":"1s","retryMax":"5m"}` | The `store` settings. |
| store.maxDefer | string | `"7d"` | How long after its creation a job without a deadline may keep deferring tasks whose source is not ready; a job with a deadline defers until the deadline instead (`store.max_defer`). |
| store.maxInFlightPerJob | int | `8` | Most tasks of one job leased at once, so one job cannot take every worker (`store.max_in_flight_per_job`). |
| store.retryAfterMax | string | `"1h"` | Longest wait a section's retry hint (`SectionError::retry_after`) can ask for, so a hostile `Retry-After` cannot park a task for years (`store.retry_after_max`). |
| store.retryBase | string | `"1s"` | Delay before the first retry; doubles per attempt (`store.retry_base`). |
| store.retryMax | string | `"5m"` | Longest retry delay (`store.retry_max`). |
| strategy | object | `{}` | Deployment update strategy. Empty uses the Kubernetes default rolling update. |
| sweeper | object | `{"batch":null,"claimLease":null,"drain":null,"interval":"5m","jobRetention":null,"orphanGrace":"2h","tempGrace":null}` | The `sweeper` settings. |
| sweeper.batch | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Artifacts claimed at once (`sweeper.batch`). |
| sweeper.claimLease | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | How long a claimed purge may take before another sweeper retries it (`sweeper.claim_lease`). |
| sweeper.drain | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Wait after the last download of an exhausted or expired artifact, so its reader has opened the blob. With presigned redirects, at least their lifetime (`tabula_archive::Delivery::check_drain`) (`sweeper.drain`). |
| sweeper.interval | string | `"5m"` | Wait between passes (`sweeper.interval`). |
| sweeper.jobRetention | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Age after its end at which a job's row is deleted, with its tasks, parts, artifacts and tickets. Unset (the default) keeps every job. A job is only deleted once its blob sweeps ran and none of its volumes can still be downloaded; its audit trail stays (`sweeper.job_retention`). |
| sweeper.orphanGrace | string | `"2h"` | Age at which a blob nothing refers to is deleted. At least an hour: a blob is written before the row that refers to it (`sweeper.orphan_grace`). |
| sweeper.tempGrace | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Age at which a temporary file from a write that never finished is deleted. Writes still streaming stay younger than this (`sweeper.temp_grace`). |
| tasks | object | `{"lease":"1m","leaseTokenKey":"","listen":"0.0.0.0:50051","maxClaim":16,"maxPartBytes":67108864,"maxWait":"20s"}` | The `tasks` settings. |
| tasks.lease | string | `"1m"` | How long a claimed task stays leased without a heartbeat (`tasks.lease`). |
| tasks.leaseTokenKey | string | `""` | The key lease tokens are sealed with: 32 bytes of standard base64, the same on every replica. Changing it invalidates every lease in flight; their tasks are retried (`tasks.lease_token_key`). Delivered as the secrets-directory file `tasks__lease_token_key`. |
| tasks.listen | string | `"0.0.0.0:50051"` | Address the gRPC server listens on (`tasks.listen`). |
| tasks.maxClaim | int | `16` | Most tasks one claim returns (`tasks.max_claim`). |
| tasks.maxPartBytes | int | `67108864` | Largest part a remote extract may produce, in bytes; the archive's volume cap is checked against it (`tasks.max_part_bytes`). |
| tasks.maxWait | string | `"20s"` | Longest a claim waits for work before answering with none (`tasks.max_wait`). |
| telemetry | object | `{"logFormat":"json","logLevel":"info"}` | The `telemetry` settings. |
| telemetry.logFormat | string | `"json"` | How each record is written: `json`, one object per line, or `plain` text (`telemetry.log_format`). |
| telemetry.logLevel | string | `"info"` | Which records are written, as `tracing` filter directives: a level (`info`), or a level per target (`warn,tabula_server=debug`) (`telemetry.log_level`). |
| terminationGracePeriodSeconds | int | `30` | Grace period for pod shutdown. |
| terms | object | `{"maxDownloads":3,"ttl":"7d"}` | The `terms` settings. |
| terms.maxDownloads | int | `3` | Downloads each volume allows: 1 to 2147483647, the artifact store's 32-bit count (`terms.max_downloads`). |
| terms.ttl | string | `"7d"` | Time from the end of the assembly until the volumes expire: 1 second to 365 days (`terms.ttl`). |
| tolerations | list | `[]` | Tolerations for pod assignment. |
| topologySpreadConstraints | list | `[]` | Pod topology spread constraints for availability. |
| workers | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Each remote worker's credential (the token's `sub`, for a ServiceAccount `system:serviceaccount:<namespace>:<name>`) and what it may serve (`workers`). |

## Source Code

* <https://github.com/TimSchoenle/tabula>

## Maintainers

| Name | Email | Url |
| ---- | ------ | --- |
| Tim Schönle | <contact@tim-schoenle.de> |  |

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.14.2](https://github.com/norwoodj/helm-docs/releases/v1.14.2)
