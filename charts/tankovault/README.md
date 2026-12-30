# tankovault

![Version: 12.0.11](https://img.shields.io/badge/Version-12.0.11-informational?style=flat-square) ![AppVersion: 17.0.1](https://img.shields.io/badge/AppVersion-17.0.1-informational?style=flat-square)

This chart deploys the full TankoVault manga aggregator stack — frontend, api, control-plane, worker, notifier, privacy, sync, challenge-solver and render — hardened to the restricted Pod Security Standard, with file-backed configuration that reloads in place instead of restarting pods, optional bundled PostgreSQL, Valkey, NATS JetStream and TRAWL, and optional Prometheus metrics, alerting rules and Grafana dashboards.

TankoVault is a multi-service manga/manhwa aggregator and tracker. It indexes series metadata
across provider sites and layers watchlists, read progress, notifications and AniList
synchronisation on top — it stores links and metadata only, and never downloads, caches or
serves chapter images.

This chart deploys the whole system: the `frontend` SPA server, the `api` edge, the
`control-plane` scheduler, the `worker` fetch tier, `notifier`, `sync`, `challenge-solver` and
the optional headless `render` tier, plus the one-shot `bootstrap` migration and seeding steps.

> [!IMPORTANT]
> **Upgrading an existing release?** Read
> [UPGRADING.md](https://github.com/TimSchoenle/helm-charts/blob/main/charts/tankovault/UPGRADING.md)
> first. Three versions need a manual step that nothing else will remind you about: 4.0.0 (the
> shared `internal.token` is gone, and the services **refuse to boot** on it), 3.1.0 (pgvector,
> and a one-off `REINDEX` on the bundled database) and 3.0.3 (a one-off StatefulSet recreate).

## Where to look

| If you are | Read |
|---|---|
| installing for the first time | [Quick start](#quick-start), then [Exposure](#exposure) |
| upgrading across 4.0.0 | [Inter-service authentication](#inter-service-authentication) |
| putting Cloudflare in front of it | [Running behind Cloudflare](#running-behind-cloudflare) |
| wiring up your own datastores | [The bundled datastores are evaluation-tier](#the-bundled-datastores-are-evaluation-tier) |
| wondering why a config change did not restart anything | [Configuration reloads instead of restarting](#configuration-reloads-instead-of-restarting) |
| supplying secrets yourself | [Generated credentials](#generated-credentials), [Configuration and secrets](#configuration-and-secrets) |
| deploying through Argo CD | [Argo CD and `bootstrap.migrate.ordering`](#argo-cd-and-bootstrapmigrateordering) |
| running under a cluster-wide default-deny | [The bootstrap Jobs need a policy too](#the-bootstrap-jobs-need-a-policy-too) |
| hooking up Prometheus or Grafana | [Observability](#observability) |
| reporting errors and traces to Sentry | [Error reporting and tracing with Sentry](#error-reporting-and-tracing-with-sentry) |
| running this under your own name | [Branding](#branding) |
| publishing terms or a privacy policy | [Legal documents](#legal-documents) |
| turning on two-factor authentication | [Two-factor authentication](#two-factor-authentication) |
| tuning how fast the catalogue is crawled | [Crawl concurrency and the connection pool](#crawl-concurrency-and-the-connection-pool) |
| deciding what a reader is allowed to see | [Adult content is gated off](#adult-content-is-gated-off-and-this-chart-does-not-open-it) |

## Prerequisites

- Kubernetes 1.19+
- Helm 3.0+
- A PostgreSQL database **with [pgvector](https://github.com/pgvector/pgvector) available** —
  either the bundled one (`postgresql.enabled=true`, which runs `pgvector/pgvector`) or your own
  (`externalDatabase.*`). See [Recommendations need pgvector](#recommendations-need-pgvector).
- A NATS server with JetStream enabled, if `worker` or `control-plane` are deployed. It must be
  TLS-enabled under the default `internal.identity=mtls`
- An internal PKI, under the default `internal.identity=mtls`: either cert-manager and a CA issuer
  (the recommended path — the chart issues and the controller renews), or one `kubernetes.io/tls`
  Secret per service that you supply and renew yourself. `internal.identity=token` needs neither.
  See [Inter-service authentication](#inter-service-authentication)
- The Prometheus Operator CRDs, if `metrics.serviceMonitor` or `metrics.prometheusRule` are enabled
- An ingress controller, if `ingress.enabled=true`
- The Gateway API CRDs and a `Gateway` to attach to, if `gateway.enabled=true`
- Cilium 1.16+, if `networkPolicy.engine` is `cilium` or `both`
- A dual-stack pod network, to scrape every provider. Not a hard requirement — the stack installs
  and runs IPv4-only — but a handful of provider origins are reachable over IPv6 and nothing else.
  See [The worker needs IPv6 to reach some providers](#the-worker-needs-ipv6-to-reach-some-providers)

## Quick start

Nothing stateful is created unless you ask for it, and the only credentials you must supply are
the ones issued by somebody else. The smallest working install is therefore:

```shell
helm repo add timschoenle https://timschoenle.github.io/helm-charts
helm repo update

helm install tankovault timschoenle/tankovault \
  --set internal.identity=token \
  --set postgresql.enabled=true \
  --set nats.enabled=true \
  --set valkey.enabled=true \
  --set trawl.enabled=true \
  --set bootstrap.seedAdmin.enabled=true
```

That is an evaluation stack — see
[the bundled datastores](#the-bundled-datastores-are-evaluation-tier) before it carries anything
you care about. `services.sync` additionally needs an
[AniList OAuth application](https://anilist.co/settings/developer); set
`services.sync.enabled=false` if you do not want it.

`internal.identity=token` is what makes that line installable on a cluster with nothing else on
it. The chart's default is `mtls`, which is the mode to run in production and takes its
certificates either from cert-manager — the recommended source, two values to configure — or from
Secrets you already have; [Inter-service authentication](#inter-service-authentication) is the
whole of that decision. The bundled NATS is the other reason `token` appears here: it serves
plaintext, and `mtls` requires TLS to the broker.

### Generated credentials

Every credential whose value is meaningful only inside the release is generated when you leave it
empty, and remembered afterwards: the chart reads the previous value back out of its own `Secret`,
so `helm upgrade` never rotates one out from under a running workload.

| Value | Generated when empty | Read it back with |
|---|---|---|
| `auth.passwordPepper` | first install only (see below) | `auth__password_pepper` |
| `auth.mfaEncryptionKey` | `services.api.enabled` | `auth__mfa_encryption_key` |
| `auth.tokenSigningKey` | `services.api.enabled`, without `auth.signingKeyPath` | `auth__token_signing_key` |
| `auth.dpopNonceKey` | `services.api.enabled` | `auth__dpop_nonce_key` |
| `internal.tokens.api` | `identity=token`, api enabled | `internal__tokens__api` |
| `internal.tokens.worker` | `identity=token`, worker enabled | `internal__tokens__worker` |
| `anilist.tokenEncryptionKey` | `services.sync.enabled` | `anilist__token_encryption_key` |
| `bootstrap.seedAdmin.password` | `bootstrap.seedAdmin.enabled` | `seed_admin_password` |
| `postgresql.auth.password` | `postgresql.enabled` | `postgresql__password` |

```shell
kubectl get secret tankovault-credentials -o jsonpath='{.data.seed_admin_password}' | base64 -d
```

Set a value explicitly only when it has to be known outside the release. Values issued by a third
party — the AniList application credentials, SMTP and webhook endpoints — are never generated,
because they cannot be invented. Generation also requires the chart to own the `Secret`: with
`existingSecret` set it fills in nothing.

`auth.passwordPepper` is the one exception to "generated when empty": it is generated only when
this release has no `Secret` yet. Introducing a pepper into a release that has been storing
unpeppered password hashes would make every one of them unverifiable, so an upgrade never adds
one — a release running without a pepper keeps running without it until you set the value
yourself, at which point every existing password is invalidated deliberately rather than by
surprise.

> [!WARNING]
> **Back the `Secret` up.** Losing `auth__password_pepper` invalidates every stored password;
> losing `anilist__token_encryption_key` forces every account to re-link. That is true however
> those values were set, but generated values exist nowhere else.

## Configuration reloads instead of restarting

This is the one place where the chart deliberately departs from the convention used by the other
charts in this repository, and it is worth understanding before you change anything.

Every TankoVault service watches the directories its configuration came from. When the kubelet
refreshes a mounted `ConfigMap` or `Secret`, the service re-reads the whole configuration and
rebuilds its runtime in place. So this chart:

- delivers **all** configuration as files, never as environment variables. Only the four
  process-level keys that are read before the layered configuration exists
  (`TANKOVAULT_PROFILE`, `TANKOVAULT_CONFIG`, `TANKOVAULT_SECRETS_DIR`, `RUST_LOG`) are passed
  through the environment;
- mounts them as whole directories, never with `subPath`, because a `subPath` mount is resolved
  once at container start and never updated;
- emits **no `checksum/config` pod annotations**, so `helm upgrade` with a changed `config` value
  does not roll the Deployments.

A configuration change therefore takes effect within a kubelet sync period (roughly a minute),
with the pods' restart count unchanged. Verify it that way, too:

```shell
kubectl get pods -l app.kubernetes.io/part-of=tankovault \
  -o custom-columns=NAME:.metadata.name,RESTARTS:.status.containerStatuses[0].restartCount
```

Four changes do not behave like the rest:

| Change | Effect |
|---|---|
| `telemetry.*`, `metrics.*` | Installed process-globally; needs a real restart |
| `auth.tokenSigningKey` | Signs every user out, unless staged (see upstream's OPERATIONS.md) |
| `auth.passwordPepper` | Reloads, and invalidates **every stored password** |
| `anilist.tokenEncryptionKey` | Reloads, but does not re-seal tokens already stored |

Set `configReload.rolloutOnChange=true` if you would rather configuration changes behave like an
ordinary image bump.

## Configuration and secrets

`config` is the TankoVault TOML tree exactly as `docs/CONFIGURATION.md` documents it, so a key
written `TANKOVAULT_RATE_LIMIT__AUTH__PER_MINUTE` upstream is written here as:

```yaml
config:
  rate_limit:
    auth:
      per_minute: 10
```

`services.<name>.config` overrides it for one service. Apart from credentials and the topology keys
below, every key a service's contract declares also has a first-class chart value —
`rateLimit.auth.perMinute` for the key above — which is emitted only when set and, when set, takes
precedence over the same key in `config`. Left null,
the key in `config` (or the image's default) stands.

The chart fills in the topology itself —
each service's `bind_addr`, `telemetry.service_name`, the peer URLs, and the datastore
endpoints — and derives `anilist.redirect_uri`, `email.base_url` and `auth.webauthn_origin` from
the ingress, because all three are bound to the browser-visible origin and produce runtime-only
failures when they disagree with it.

Credentials go in a `Secret` and are mounted as one file per key, named for the configuration
path with `__` for nesting (`auth__token_signing_key`, `anilist__token_encryption_key`). **Each pod
receives only the keys its own service reads**, so the `worker` — the tier that parses untrusted
provider HTML — never has the token-signing key on its filesystem.

To keep credentials out of the release entirely, pre-create the Secret and set `existingSecret`.
The chart then generates nothing, so this Secret must carry every key the enabled services need:

```shell
kubectl create secret generic tankovault-credentials \
  --from-literal=auth__token_signing_key="$(openssl genpkey -algorithm ed25519 -outform DER | openssl base64 -A)" \
  --from-literal=auth__dpop_nonce_key="$(openssl rand -hex 32)" \
  --from-literal=anilist__token_encryption_key="$(openssl rand -base64 32)" \
  --from-literal=internal__tokens__api="$(openssl rand -hex 32)" \
  --from-literal=internal__tokens__worker="$(openssl rand -hex 32)"
```

The last two are needed only under `internal.identity=token`, and they are the one pair of keys
whose name is *not* a configuration path: one token is read as `internal.caller.token` by the
caller that presents it and as `internal.peers.<caller>.token` by each of its callees, so the
Secret key is storage and the projected file name carries the configuration path.

Every credential the ten images declare, and which of them read each one:

<!-- @config-credentials -->
Every credential below is read from a **file in the secrets directory**, named for the
configuration path it carries with `.` written as `__`. A file spelt any other way is
mounted and never read. Those names are the keys of the Secret this chart mounts, except
where a note below says otherwise.

| Secrets file | Required | Chart value | Read by | When |
|---|---|---|---|---|
| `anilist__client_secret` | yes | `anilist.clientSecret` | `sync` | `services.sync.enabled`, and issued by AniList rather than generated |
| `anilist__token_encryption_key` | yes | `anilist.tokenEncryptionKey` | `sync` | `services.sync.enabled`; generated when empty |
| `auth__dpop_nonce_key` | no | `auth.dpopNonceKey` | `api` | `services.api.enabled`; generated when empty |
| `auth__dpop_nonce_previous_key` | no | `auth.dpopNoncePreviousKey` | `api` | during a rotation of the DPoP nonce key only |
| `auth__mfa_encryption_key` | no | `auth.mfaEncryptionKey` | `api` | `services.api.enabled`; generated when empty |
| `auth__password_pepper` | no | `auth.passwordPepper` | `api`, `bootstrap` | generated on a first install only — see above |
| `auth__refresh_token_key` | no | `auth.refreshTokenKey` | `api` | optional, never generated; keep it stable once set |
| `auth__refresh_token_previous_key` | no | `auth.refreshTokenPreviousKey` | `api` | during a rotation of the refresh-token key only |
| `auth__token_signing_key` | no | `auth.tokenSigningKey` | `api` | `services.api.enabled` without `auth.signingKeyPath`; generated when empty |
| `channels__discord_webhook_url` | no | `channels.discordWebhookUrl` | `notifier` | `services.notifier.enabled`, for the Discord channel |
| `channels__webhook_url` | no | `channels.webhookUrl` | `notifier` | `services.notifier.enabled`, for a generic webhook |
| `database__url` | yes |  | `api`, `bootstrap`, `control-plane`, `notifier`, `privacy`, `sync`, `worker` | derived from `postgresql` or `externalDatabase`; set it only through `config` or an `existingSecret` |
| `email__password` | no | `email.password` | `api`, `notifier` | with `email.host` |
| `email__url` | no |  | `api`, `notifier` | not surfaced as a value; write it into `config` or the Secret |
| `internal__caller__token` | no |  | `api`, `challenge-solver`, `control-plane`, `notifier`, `privacy`, `render`, `sync`, `worker` | `internal.identity=token`; stored under the Secret key `internal__tokens__<caller>` and projected to this file name, one per caller — see above |
| `internal__token` | no |  | `api`, `challenge-solver`, `control-plane`, `notifier`, `privacy`, `render`, `sync`, `worker` | the pre-4.0 shared token, refused at boot upstream; see the migration note above |
| `nats__url` | yes |  | `api`, `control-plane`, `notifier`, `privacy`, `worker` | derived from `nats` or `externalNats` |
| `privacy__blob__s3__access_key_id` | no | `privacy.blob.s3.accessKeyId` | `api`, `privacy` | `privacy.blob.backend=s3` |
| `privacy__blob__s3__secret_access_key` | no | `privacy.blob.s3.secretAccessKey` | `api`, `privacy` | `privacy.blob.backend=s3` |
| `privacy__keys__keys` | no |  | `api`, `privacy` | always (`api` and `privacy`); one Secret key `privacy__keys__keys__<id>` per id in `privacy.keys.keys`, generated when empty |
| `privacy__ledger_key` | no | `privacy.ledgerKey` | `api`, `privacy` | `services.privacy.enabled`, delivered to `privacy` alone; generated when empty |
| `privacy__ticket_key` | no | `privacy.ticketKey` | `api`, `privacy` | `services.api.enabled`, delivered to `api` alone; generated when empty |
| `redis__url` | no |  | `api`, `control-plane`, `privacy` | derived from `redis` or `externalRedis` |
| `seed_admin_password` | no | `bootstrap.seedAdmin.password` | `bootstrap` | `bootstrap.seedAdmin.enabled`; generated when empty |
| `telemetry__sentry__dsn` | no | `telemetry.sentry.dsn` | `api`, `challenge-solver`, `control-plane`, `frontend`, `notifier`, `privacy`, `render`, `sync`, `worker` | `telemetry.sentry.enabled` |

The same value is addressable as the variable `TANKOVAULT_<PATH>`, upper-cased with `.`
written as `__`, and that spelling with `_FILE` appended names a file whose contents
supply it.
<!-- @config-credentials end -->

## Inter-service authentication

Each service exposes privileged routes that only certain other services may call, and each callee
carries a compiled-in table of which caller may reach which route. `internal.identity` chooses
only how a caller **proves who it is** — authorisation is identical either way, so the two modes
differ in nothing else:

| Mode | A caller is | Needs |
|---|---|---|
| `mtls` (default) | the DNS SAN on its verified client certificate | an internal PKI — cert-manager (recommended) or one Secret per service — and a TLS-enabled NATS |
| `token` | a per-caller secret in `X-Internal-Token` | nothing |

Exactly two services make privileged calls, and that is the whole graph:

| Service | Calls | Called by |
|---|---|---|
| `api` | control-plane, sync, worker | — (public edge) |
| `worker` | challenge-solver, render | api |
| `control-plane`, `sync` | — | api |
| `challenge-solver`, `render` | — | worker |
| `notifier`, `frontend` | — | — |

`worker` is the only service that is both a caller and a callee. `notifier` is neither — it
speaks only to NATS — and still carries the mTLS material, because under `mtls` the broker
connection presents the same client certificate. `frontend` reads none of this: it proxies
`/v1/*` to the API as an ordinary public request and holds no caller identity in either mode.

The NetworkPolicies are that same table: `render` and `challenge-solver` admit `worker` and
nothing else, which matters because both fetch caller-supplied URLs. The one edge in the policies
that is not in the table is `frontend` to `api` — the public request path, which carries no caller
identity by design.

### `mtls`

Certificates come from one of two sources. **cert-manager is the default and the recommended
one** — it renews and rotates on its own, so nothing expires unattended, and the name a service is
identified by is requested on the certificate and written into its peers' configuration by the
same helper, so the two halves cannot drift:

```yaml
internal:
  identity: mtls
  tls:
    source: certManager          # the default
    certManager:
      issuerRef:
        name: internal-ca
        kind: ClusterIssuer
```

That is the whole configuration. The chart issues one `Certificate` per service — `notifier`
included, `frontend` excluded — each usable as both a client and a server certificate, and reads
the CA out of the `ca.crt` key cert-manager writes into the same Secret. No second object, no
second volume, no trust-manager.

The other source is Secrets you already have, from an external PKI, a Vault Agent sidecar, SPIRE,
or issued by hand. Nothing about the mode changes; the chart simply creates no `Certificate` and
requires no controller:

```yaml
internal:
  identity: mtls
  tls:
    source: existingSecrets
    existingSecrets:                             # one per service, never one shared by two
      api: tankovault-api-tls
      controlPlane: tankovault-control-plane-tls
      worker: tankovault-worker-tls
      notifier: tankovault-notifier-tls
      sync: tankovault-sync-tls
      challengeSolver: tankovault-challenge-solver-tls
      render: tankovault-render-tls
    sans:                                        # only if your PKI issues names of its own
      api: api.tankovault.internal
      worker: worker.tankovault.internal
```

Each Secret is `kubernetes.io/tls`-shaped (`tls.crt`, `tls.key`, and `ca.crt` unless the CA comes
from elsewhere). Three rules the chart enforces or you have to keep:

- **One certificate per service.** A service *is* the SANs on the certificate it presents, so a
  Secret shared by two lets either speak as the other. The chart refuses that combination, and
  refuses to render at all while any enabled service has no Secret named — a pod that waits
  forever on a missing volume is not a failure anyone reads as a configuration mistake.
- **Each certificate must be valid for the Service name its peers dial**,
  `<release>-tankovault-<slug>`. Two different checks read it: peers verify the *identity* — the
  name under `sans`, or the derived `<service>.<namespace>.svc` — against every DNS SAN, while the
  handshake separately verifies the host actually dialed. One certificate carrying both satisfies
  both.
- **Renewal is yours.** Nothing in the release renews a supplied certificate, and one that expires
  stops every privileged call at once. This is the reason cert-manager is the recommended source.

#### Where the CA comes from

`internal.tls.ca.source` picks it, independently of where the keypairs come from:

| `ca.source` | Reads | Use it when |
|---|---|---|
| `certificateSecret` (default) | the `ca.crt` key of the keypair Secret already mounted | the common case — cert-manager writes it for a CA issuer, and most PKIs ship the same layout |
| `configMap` | a ConfigMap, which is what a trust-manager `Bundle` writes | the more robust setup: one bundle for the cluster, rotatable independently of any one certificate, and the only option when your issuer does not populate `ca.crt` |
| `secret` | a Secret | a PKI that ships its root that way |

`internal.tls.ca.bundle.create` renders the trust-manager `Bundle` itself, for a cluster that has
no cluster-wide one. It is **off by default** because a Bundle is cluster-scoped, so two releases
creating the same name would be two objects overwriting each other — the usual case is pointing
`internal.tls.ca.name` at the ConfigMap an existing Bundle already writes here.

```yaml
internal:
  tls:
    ca:
      source: configMap
      name: tankovault-ca
      bundle:
        create: true
        sources:
          - secret: { name: internal-ca, key: ca.crt }   # your CA, in cert-manager's namespace
```

#### The rest of the mode

- **Rotation is not a rollout.** Each service re-reads the files every 30 seconds and swaps the
  credential without dropping connections, so a renewal is invisible to the fleet. No `checksum/`
  annotation names the TLS Secret, deliberately.
- **NATS must speak TLS.** Under `mtls` a service presents its client certificate to the broker
  too. The bundled `nats` serves plaintext only, so `nats.enabled=true` with `identity: mtls` is
  refused at render time rather than found at runtime.

The peer URLs follow the mode: `control_plane_url`, `sync_url`, `worker_url` and
`worker.challenge_solver_endpoint` become `https://` under `mtls`, because upstream refuses to
boot on a plaintext peer URL there — the connection would be accepted, offer no client
certificate and encrypt nothing, while the peer's own configuration still says it requires both.
The frontend's `api_upstream` deliberately stays plaintext: it is a reverse-proxied public request
rather than an internal call.

#### The probes move to a plaintext port

A kubelet probe presents no client certificate, so on a mutually authenticated listener its plain
`GET /health` is answered with a TLS alert rather than a response — the symptom is
`malformed HTTP response "\x15\x03\x03…"` and every replica killed by its own startup probe. The
probes therefore get a listener of their own on `internal.tls.probePort` (9091), carrying
`/health` and `/ready` and nothing else, and the chart points all three probes at it:

| Service | Probes on | Why |
|---|---|---|
| `control-plane`, `worker`, `sync`, `challenge-solver`, `render` | `probes` (9091) | they serve the mutually authenticated listener |
| `api` | `http` | it holds a certificate to present to peers, but serves its own port to the frontend as ordinary public traffic |
| `notifier` | `http` | it presents its certificate to NATS and serves nothing mutually authenticated |
| `frontend` | `http` | it takes no part in this at all |

The port is opened on the container and **not** published on the Service: the kubelet reaches the
pod directly. The scrape does not move with the probes — it stays on `metrics.port`, so a
deployment that merged the scrape onto an authenticated port keeps it there. Under
`identity: token` none of this applies and the probes answer on the request port as usual.

A probe you have already pointed somewhere yourself is left alone; only a handler still aimed at
the `http` port is moved. If you override one under `mtls`, point it at `probes`.

### `token`

```yaml
internal:
  identity: token
```

One secret per caller, generated and remembered across upgrades, and each callee receives only
the tokens of the callers it accepts. Holding `worker`'s token opens the routes `worker` may call
and nothing else; a compromised `challenge-solver` — which is only ever a callee — holds no
caller credential at all. Set `internal.tokens.api` / `internal.tokens.worker` explicitly only if
a value has to be known outside the release; each is length-checked at 32 characters in every
profile (`openssl rand -hex 32`).

### Migrating off `internal.token`

The shared token is **refused at boot** by app 4.0.0, in every profile, with no dual-accept
window. A release that carries it through does not degrade — every service stops. The chart fails
the render if `internal.token` is set, naming the replacement, so a values file carrying it cannot
reach a cluster.

The one case the chart cannot see is `existingSecret`: it never reads that Secret's contents, so a
stale `internal__token` in it surfaces as every pod failing to boot at once. Remove that key, and
under `identity: token` add `internal__tokens__api` and `internal__tokens__worker` in its place.

### Per-service NATS accounts

The account each service connects to is carried in its NATS URL, so per-service accounts — what
actually stops `notifier` publishing scan tasks — are delivered as one URL per service:

```yaml
externalNats:
  perServiceSecret: tankovault-nats-accounts   # keys: api, control-plane, worker, notifier
```

Each pod projects its own key as `nats__url`, replacing the derived URL entirely. The accounts
themselves are NATS server configuration: the services present what you give them here and
cannot assert what a broker does not enforce.

### Two-factor authentication

`auth.mfaEncryptionKey` seals every enrolled TOTP secret at rest. The chart generates one when
`services.api` is enabled and remembers it across upgrades, so a default install needs nothing —
but two properties are worth knowing before you touch it:

- **It must never change once anyone has enrolled.** A TOTP secret is symmetric, unlike a password
  hash: rotating or losing the key locks every enrolled account out of its second factor, and the
  repair is clearing `user_totp` and having them enrol again. It is deliberately not derived from
  `auth.tokenSigningKey`, which is routine to rotate. Back the Secret up alongside `auth.passwordPepper`.
- **Leaving it unset is not neutral.** Unset disables authenticator-app enrolment only — security
  keys and recovery codes still work — but a second factor is required by the *authorization path*
  for any account holding an administrative permission, not by a feature flag. The seeded
  administrator holds all of them, so an install without this key leaves it a hardware security key
  as its only route into the console.

The rest is runtime configuration and goes under `config` like anything else:

```yaml
config:
  auth:
    totp_issuer: TankoVault              # what an authenticator app files the entry under
    step_up_ttl_minutes: 5               # how long a "sudo" elevation lasts
    mfa_challenge_ttl_minutes: 5         # how long a half-finished sign-in may sit
```

Two feature flags govern the rest, both in the admin console. `accounts.mfa` is on by default and
gates enrolment — switching it off hides the option but leaves factors already enrolled working, so
a flag change cannot quietly downgrade an account that opted into protection. `accounts.mfa_required`
ships **off** and extends the requirement from administrators to everyone; turning it on confines
every account without a second factor to the enrolment surface, so pick the day for it.

### Crawl concurrency and the connection pool

A worker scans `worker.max_concurrent_providers` providers at once — 4 by default, and it runs at
most one task per provider, so that number is both its task concurrency and the count of distinct
providers it has in flight. Raising it is the first thing to reach for when the backlog is not
draining and the fetch panels show idle time:

```yaml
services:
  worker:
    config:
      worker:
        max_concurrent_providers: 8
      database:
        max_connections: 32
```

**Raise the pool with it.** Crawl politeness is unaffected — a provider's `rps` and `concurrency`
are enforced by a fetch stack cached per provider that every task for that provider shares — but
`database.max_connections` is not. It defaults to 16 *per replica*, and a scan that cannot acquire
a connection queues on `acquire` and then times out, which surfaces as database errors rather than
as the saturation it is. `0` is clamped to `1`: it would deadlock the consumer loop rather than
disable it, and stopping the crawl is what `providers.active` is for.

Read the result on the pipeline dashboard's *Providers in flight, and lanes with work* panel,
recorded as `namespace_job:scan_tasks_inflight:avg`. Pinned at the cap means the queue is the
constraint and there is more work than concurrency; below the cap while the backlog row is
non-empty means every remaining provider already has a task in flight, and neither a higher cap
nor more worker replicas will help — only more providers would.

The other direction matters on the bundled datastore. Pools are ceilings, not reservations, so
seven replicas at 16 have never actually held 112 connections against `pgvector/pgvector`'s
default `max_connections=100` — but a worker fleet that now really does run several scans at once
holds more of its pool than it used to. It is one more reason the bundled database is
[evaluation-tier](#the-bundled-datastores-are-evaluation-tier).

### Metadata authority and the tag guard

`metadata.priority` decides which source owns each field of a series, and `metadata.tags` decides
which scraped "genres" are refused before they become a facet chip, a recommender term, or an
alternative title:

```yaml
config:
  metadata:
    priority:
      description: [anilist, adapter]
      content_type: [anilist, adapter]
      status: [anilist, adapter]
      release_year: [anilist, adapter]
    tags:
      use_defaults: true       # the shipped refusals: `updating`, `status`, `manga`, ...
      blocklist: [bookmark]    # added to them, never replacing them
      adult_tags: []           # additions only; see below
```

Put both under the top-level `config`, **not** under `services.sync.config`. Two writers put
metadata on a series row — the worker's catalogue scan and sync's enrichment pass — and both read
these sections. A priority only `sync` had was no priority at all: every enriched description was
overwritten by the next scrape. `services.<name>.config` is still the right place for a knob one
service owns, such as `worker.max_concurrent_providers` above.

Only `anilist` and `adapter` are accepted in a priority list, and anything else is a boot failure
naming the key rather than a silently ignored entry, so a typo cannot read as deliberate
de-prioritisation.

### Automatic-merge guards

The duplicate sweep can merge two already-existing series without asking, which deletes a series
row and the id it carries. Four guards turn a pair that clears both the identity rule and the
score threshold into a review-queue row instead, and all four are on by default:

| Key under `config.matching` | Catches |
|---|---|
| `block_auto_merge_on_numeric_conflict` | `Overlord` against `Overlord 2` — nothing else in the scorer distinguishes a sequel from its predecessor |
| `block_auto_merge_on_author_conflict` | Both name authors and share none: a remake, a spin-off, an unrelated work with the same title |
| `block_auto_merge_on_year_conflict` | Release years three or more years apart |
| `block_auto_merge_on_type_conflict` | Both declare a medium and disagree (manga against manhwa) |

Switching one off does not switch its signal off — it still fires, is still scored, and is still
recorded on the decision journal; it just stops blocking the merge. `GET /v1/admin/merge-decisions`
carries `blocked_by` per row, so the way to size these is to run with them on and read the near
misses. The type guard is the one worth reconsidering first, on a deployment whose providers infer
the medium from the site they were scraped from rather than from the work.

## Migrations

Schema migration is a discrete step, never something a service does at startup.
`bootstrap.migrate.mode` defaults to `auto`, which picks:

- **`job`** when the database is external — a `pre-install,pre-upgrade` hook, so the new schema
  is in place before any new code sees it;
- **`initContainer`** when `postgresql.enabled=true` — a pre-install hook would run before the
  bundled StatefulSet exists and could only ever time out. Running it in every pod is safe and
  is sanctioned upstream; sqlx takes a Postgres advisory lock for the duration.

The migration Job runs before Helm creates any of the release's own objects, so what it needs has
to exist ahead of it, at weight `-10` against the Job's `-5`. The ServiceAccount and the bootstrap
ConfigMap are Helm hooks themselves, deliberately not deleted when the hook finishes, because the
release's workloads use them for as long as they run.

The credentials are different. The release's Secret, `<release>-tankovault-credentials`, is an
ordinary release resource, because a hook is deleted and recreated on every upgrade and an upgrade
interrupted in between would lose every generated credential. The Job instead reads a hook-only
copy, `<release>-tankovault-migrate-credentials`, holding `database__url` alone and deleted when
the event finishes.

With `networkPolicy.enabled` there is one more at that weight, also deleted when the event
finishes: a copy of the bootstrap Jobs' policy, which the release's own copy replaces moments
later. See [The bootstrap Jobs need a policy too](#the-bootstrap-jobs-need-a-policy-too).

> [!NOTE]
> Being hooks, the ServiceAccount and the ConfigMap do not appear in `helm get manifest`, are not
> reverted by `helm rollback`, and **survive `helm uninstall`**. The credentials Secret survives
> it too, on purpose (`helm.sh/resource-policy: keep`): the bundled PostgreSQL's volume and
> everything sealed under those keys outlive the release, and a reinstall under the same name
> reads them back. Delete the `<release>` ServiceAccount, the `<release>-bootstrap-config`
> ConfigMap and the `<release>-tankovault-credentials` Secret by hand if you want the namespace
> empty.

### Argo CD and `bootstrap.migrate.ordering`

Argo CD compiles a `pre-install,pre-upgrade` hook into its PreSync phase, and PreSync runs to
completion before **any** Sync-phase resource is applied. Sync waves only order within a phase, so
no weight can place a PreSync hook after something in Sync.

That is fatal in one specific setup: `database__url` supplied from an ExternalSecret. On a first
install the migration Job mounts a Secret that does not exist yet, the pod sits in
`ContainerCreating` on `FailedMount`, the Job never completes, PreSync never finishes, Sync never
starts — and the ExternalSecret that would have created the Secret is therefore never applied. The
deadlock does not resolve on its own, and nothing inside PreSync can break it: marking the source
optional or adding a wait-for-secret initContainer only changes which step hangs.

Set `bootstrap.migrate.ordering=argoSyncWave` for that case. The Job drops its hook annotations
entirely and becomes an ordinary tracked resource at `bootstrap.migrate.argoSyncWaveBase` (default
`0`), with the workloads one wave above it. Argo holds a wave until the previous one is healthy and
a Job is healthy only once it is Complete, so the ordering `pre-upgrade` used to guarantee is
recovered inside the Sync phase, where the ExternalSecret reconciles alongside it.

Two things follow from the Job no longer being a hook:

- Its name carries a short digest of the pod spec (`<release>-tankovault-migrate-1a2b3c4d`),
  because `spec.template` is immutable and re-applying a Job under a stable name would either be
  rejected or silently do nothing. A changed image or spec is a new Job that runs; an unchanged one
  resolves to the Job already sitting there Complete. Superseded names are left for Argo to prune.
- Anything the migration depends on — the ExternalSecret itself, a database provisioned by an
  operator — must be given a sync wave **strictly below** `argoSyncWaveBase`.

The default is unchanged, so `helm install` consumers and anyone happy with the hook are
unaffected. Only `bootstrap.migrate.mode: job` is affected; the seed steps stay `post-install`
because PostSync runs after Sync and their secrets already exist.

One more thing rides on the wave: the bootstrap Jobs' NetworkPolicy takes `argoSyncWaveBase`
**minus one**. Argo CD orders resources inside a wave by kind, from a fixed list that `Job` is on
and a policy object is not — and an unlisted kind sorts last. Left in the same wave the policy
would be applied after the pod it protects, and the migration would start into a namespace still
denying its DNS; Cilium heals that moments later, but the Job spends retries on the race. Give
anything the migration depends on a wave below the policy's, not just below the Job's.

## Recommendations need pgvector

TankoVault 1.3.0 adds a recommender: a vector model built from the catalogue on the
control-plane's schedule and queried per reader on the `api`. Migration
`0027_recsys_signals` runs `CREATE EXTENSION vector`, so **from that release on the database must
have pgvector available**. The migration fails loudly rather than degrading, because a recommender
that silently returns nothing is worse than one that refuses to start.

- **`postgresql.enabled=true`**: the bundled image is `pgvector/pgvector:pg18` — the same
  PostgreSQL major as the `postgres:18-alpine` it replaced, with the extension preinstalled, same
  entrypoint, same environment contract, same uid, so the existing PVC is reused in place and no
  other value changes. **An existing release needs one manual step afterwards**; see
  [UPGRADING.md](https://github.com/TimSchoenle/helm-charts/blob/main/charts/tankovault/UPGRADING.md#310).
  A fresh install needs nothing.
- **`externalDatabase.*`**: install the extension package *before* upgrading — `apt install
  postgresql-18-pgvector`, or your managed provider's equivalent; RDS, Cloud SQL and Azure
  Flexible Server all ship it behind an allowlist setting. The migration only needs it to be
  installable, and issues the `CREATE EXTENSION` itself.

Rolling the migration back drops the recommender's tables and deliberately leaves the extension in
place, since dropping it would cascade into every column typed by it.

### Build cadence and cost

The model is built by the `control-plane`'s scheduler, on the elected leader only, and only while
the `catalogue.recommendations` feature flag is on. Both cadences are ordinary configuration, so
they go under `services.controlPlane.config` like anything else:

```yaml
services:
  controlPlane:
    config:
      scheduler:
        recsys_incremental_interval_secs: 900     # re-embeds what changed
        recsys_full_interval_secs: 604800         # re-solves the projection; 0 disables
        recsys_batch: 512                         # series per streamed batch
        recsys_incremental_max: 20000             # ceiling on one incremental pass
```

Three things about this are worth knowing before you tune it:

- **The full build is not about freshness.** The incremental pass covers changed series; the full
  one exists for vocabulary and idf drift, which is why weekly is enough.
- **A deployment that has never completed a full build has no projection basis, and every
  incremental build refuses to run** — deliberately, because projecting against a partially-solved
  basis yields vectors that are not comparable with the stored ones. Both timers fire once
  immediately when the leader starts, so a fresh install builds on the control-plane's first
  scheduler tick rather than waiting a week. The consequence to remember is the other direction:
  every restart of the leading replica starts a full rebuild.
- **`recsys_batch` is the only knob on the builder's peak memory in the streaming stages.** The
  covariance matrix that dominates the rest is bounded upstream at ~32 MB regardless of catalogue
  size, so the `medium` preset on `control-plane` is not the constraint — but a batch raised far
  above the default against a memory limit will be, and an OOM-killed builder leaves no log line
  and no `failed` metric, only a restart.

To run without the recommender, switch the `catalogue.recommendations` feature flag off in the
admin console. Setting both intervals to `0` stops the builds but leaves the surface on, which
serves empty shelves rather than hiding them.

## Adult content is gated off, and this chart does not open it

From TankoVault 3.0.0 a series flagged adult is excluded from every surface — Discover, search,
the recommender — unless **two** things are both true: the deployment has the
`catalogue.adult_content` feature flag on, and the reader has opted in and attested their age at
`PUT /v1/me/content-prefs`. Anonymous callers cannot satisfy the second and so never see gated
series at all.

The flag is runtime state in the database, set from the admin console, and it ships **off**. This
chart deliberately exposes no value for it: it is the one flag whose default-on failure mode is
showing adult material to an audience nobody chose, and turning it on should be a decision with a
name attached to it rather than a line in a values file. An upgrade therefore hides content a
release was previously serving, which is the intended direction — see
[UPGRADING.md](https://github.com/TimSchoenle/helm-charts/blob/main/charts/tankovault/UPGRADING.md#320).

What the chart *can* influence is the classifier that decides which series are flagged. Two
independent writers feed it: AniList's `isAdult`, which is authoritative wherever the enrichment
sweep found a match and may say either yes or no, and an ingest classifier over the provider's own
genre chips, which may only ever say **yes** and which nothing clears — a provider dropping a chip
and an adapter selector breaking are indistinguishable from the scan's side, and one of them
silently reopens a gate. The shipped terms mean explicit sexual content and nothing else; `ecchi`,
`yaoi`, `yuri`, `bl`, `mature`, `seinen`, `josei` and `doujinshi` are deliberately not among them.
Add your own providers' terms, and note there is no switch that drops the shipped ones:

```yaml
config:
  metadata:
    tags:
      adult_tags: [smut, hentai]
```

The classifier runs against the raw scrape, *before* `metadata.tags.blocklist` — so a term added
there to keep it out of the facet list cannot hide an adult signal from the gate as a side effect.

## Exposure

Only the frontend is published. It serves the SPA and reverse-proxies `/v1/*` to the API, so one
origin covers the whole application and the SPA's API calls, its SSE stream, its session cookies
and its passkey origin all resolve without a cross-origin hop.

`control-plane`, `sync`, `render` and `challenge-solver` expose privileged contracts and upstream
publishes none of them even on a single host. Giving any of the four a Service type other than
`ClusterIP` fails rendering unless you also set `allowUnsafeExposure=true`.

`ingress.api.enabled` adds a second Ingress for split-origin clients. If you use it, set
`config.security.cors.allowed_origins` and `config.auth.webauthn_origin` to match, or logins will
fail in ways that only show up in a browser.

### Running behind Cloudflare

The frontend serves the SPA shell under a Content-Security-Policy it assembles itself, hashing
every inline script in the shell at startup. Cloudflare's bot products inject their own inline
`<script>` **at the edge**, long after that hash was taken — so `script-src` refuses it and the
detection silently never runs. No code change can reach that, which is why there are two flags:

```yaml
cloudflare:
  scriptNonce: true    # Bot Fight Mode, JavaScript Detections, the challenge platform
  turnstile: false     # a Turnstile widget embedded in a page this app serves
```

Both default off, and both belong off anywhere that is not actually behind Cloudflare — each
admits something the policy otherwise refuses, and an unused concession is only a weakness. Most
of what the bot products need is already covered without them: the `/cdn-cgi/challenge-platform/`
scripts and their beacons are same-origin, so `script-src 'self'` and `connect-src 'self'` reach
them. These two are what `'self'` never can.

`scriptNonce` sends a freshly minted `'nonce-…'` in `script-src` on every response; Cloudflare
reads it out of the response header and copies it onto what it injects, so nothing is stamped
into the shell and the shell's own inline scripts keep being admitted by hash. Decide it rather
than setting it by default. An injected script that can already run could read the header back
off a same-origin fetch and admit further inline script — it cannot forge a nonce ahead of time
(128 CSPRNG bits, minted per response), and it still reaches neither `'unsafe-eval'` nor an
off-origin host.

`turnstile` admits `https://challenges.cloudflare.com` in `script-src` **and** `frame-src`, which
is one flag because Turnstile loads `api.js` and then frames the widget from that same host;
admitting the script alone renders an empty box. `frame-ancestors 'none'` is untouched — this app
framing the widget is the opposite direction from this app being framed. A managed-challenge
interstitial needs neither flag: it is a Cloudflare-served document carrying its own policy.

> [!WARNING]
> **Turn Rocket Loader off for this hostname**, and do not put an edge cache in front of the app
> shell. Rocket Loader is a *speed* feature, not a bot product: no flag here makes it work, and it
> breaks the app outright by re-injecting the SPA's `<script type="module">`, whose reload misses
> the bundle, resolves to the app shell, and is rejected as `text/html`. Cloudflare's documented
> opt-out cannot be applied, because the tag is generated at build time — disable it zone-wide or
> with a Configuration Rule for this host. Caching the shell breaks the other half: the nonce is
> only safe while every reader gets their own, and a cached shell pins one across all of them for
> the lifetime of the entry, which is `'unsafe-inline'` with extra steps.

## The bundled datastores are evaluation-tier

`postgresql`, `valkey`, `nats` and `trawl` exist so that `helm install` produces a working
stack on a bare cluster. Each is a single instance with no replication and no failover, and the
bundled PostgreSQL has no point-in-time recovery. Before this carries anything you care about,
move to `externalDatabase`, `externalRedis` and `externalNats`.

`trawl` is the exception to "evaluation-tier": it is the solver back-end upstream ships and there
is no managed alternative to graduate to. Size it with `trawl.resources` rather than a t-shirt
preset — each entry in `trawl.browserPoolSize` is a full Firefox, and the largest preset this
repository offers caps memory below what one of them needs. It keeps its per-domain solved-session
cache in the Redis the services already use; `trawl.redis.enabled=false` turns that off, at the
cost of re-solving from a cold browser on every request.

It is also the one bundled workload built to run more than one replica, and its defaults are
chosen so that works on a cluster with no spare capacity. A rollout replaces one pod at a time
rather than starting a second browser pool beside the first, so `trawl.podAntiAffinity: hard`
is safe at any `replicaCount` up to the node count. The anti-affinity term matches TRAWL's own
pods only, and on Kubernetes 1.33 or later only pods of the same revision. On two or more nodes:

```yaml
trawl:
  enabled: true
  replicaCount: 2
  podAntiAffinity: hard
  podDisruptionBudget:
    enabled: true
  minReadySeconds: 30
  # A contended node can slow a cold Firefox past the image's 90s launch limit, which is fatal.
  browserLaunchTimeoutMs: 180000
```

They are embedded rather than pulled in as subcharts for concrete reasons, recorded in
`Chart.yaml`: the official Valkey chart defines its own `common.image`, which collides with this
repository's `common` library because Helm's template namespace is global across dependencies;
and the NATS chart ships no `values.schema.json`, so `helm schema` derives a closed one from its
own values and makes the very `merge` patches unsettable that its pods need in order to pass this
repository's policy scan.

## Observability

Every service serves a Prometheus scrape on an isolated port. `metrics.serviceMonitor.enabled`
creates **one ServiceMonitor per service**, because metrics carry no service label and the `job`
label is the sole identifier of which service emitted a series.

`jobLabel` is pointed at `app.kubernetes.io/component` deliberately: without it the Prometheus
Operator sets `job` to the Service name, while the vendored rules match on the bare slug
(`up{job=~"api|frontend"}`). The rules would load without error and simply never fire.

The recording rules, alerting rules and dashboards under `rules/` and `dashboards/` are this
chart's own, written against upstream's metric catalogue (`docs/OBSERVABILITY.md`) and against a
Kubernetes deployment of it: every runbook is a `kubectl` command built from labels the alert
itself carries, so it needs no knowledge of the release name.

Readiness is taken from the services' own `service_ready` and `service_dependency_up` gauges. No
blackbox prober is involved, and `TankoVaultDependencyDown` names the failing dependency —
postgres, nats or redis — in the alert rather than sending you to `curl /ready`.

The recommender gets its own rules for the same reason the scan pipeline does: both of its failure
modes are invisible everywhere else. A model that has stopped being built keeps serving, stale and
then empty, without a single error or a millisecond of added latency
(`TankoVaultRecsysBuildFailing`); and an empty shelf is a `200` returned faster than a full one
(`TankoVaultRecsysShelvesEmpty`). Neither moves the request-path metrics at all.

The scan pipeline gets a section of its own for a different reason: `scan_task_duration_seconds`
says a task took nine minutes and nothing about what for, which is the question an operator
actually has. **Why a scan is slow** splits that wall clock two ways — the share spent waiting for
*permission to send* (the concurrency gate, the token rate, the crawl delay and whatever adaptive
penalty a 429 has earned), and, for the remainder, which stage of the task it went into. The two
readings have opposite remedies, so each gets an alert. `TankoVaultScanPaceBound` means the
crawler is being exactly as polite as it was configured to be, and only `politeness.rps` or
`crawl_delay_ms` will change that; `TankoVaultScanIngestBound` means the time is in our own
catalogue write, and the database is where to look. Both are `severity: info` — neither is an
outage, and the value is the diagnosis rather than the page.

Two alerts that a chart should not reinvent are deliberately absent, because the Prometheus
Operator this chart already requires ships both: `KubeDeploymentReplicasMismatch` for replica
shortfalls (it reads kube-state-metrics, which knows the desired count; nothing this chart emits
does), and `PrometheusRuleFailures` for the case where these rule groups stop evaluating.

Every one of these objects needs its CRDs. When they are missing the chart refuses to render and
says which API is absent, rather than dropping the objects and leaving you with a release that
installed cleanly and is not monitored. Rendering offline — `helm template` reports the built-in
API surface but no CRDs — needs
`--api-versions monitoring.coreos.com/v1 --api-versions grafana.integreatly.org/v1beta1`.

### Queue depth needs the NATS exporter

NATS speaks its own monitoring protocol and publishes no Prometheus exposition, so the scan
pipeline's backlog — tasks waiting per provider lane, tasks being redelivered, whether the
notifier's fan-out queue is draining — is invisible without a translator. `metrics.natsExporter`
deploys one and relabels the opaque JetStream `consumer_name` into `provider` and `scan`, so
backlog and throughput can be read on the same axis.

It is off by default. While it is off those series simply do not exist: the panels are empty and
the alerts built on them never fire, rather than a missing exporter reading as a healthy queue.
The exporter scrapes NATS' **monitoring** listener on `:8222`, which is a different port and
protocol from the client URL, so an external NATS needs `metrics.natsExporter.url` set explicitly.

### Confining the rules to this release

A `PrometheusRule` is not scoped to the namespace it lives in. Left alone, `up{job="api"} == 0`
matches an `api` job anywhere Prometheus can see it, so a second TankoVault release — or anyone
else's service that happens to produce the same `job` label — makes both alert on each other's
outages.

`metrics.prometheusRule.scope` defaults to `namespace` and rewrites every expression to match only
series from this release's namespace. Set it to `none` when the Prometheus already sets
`enforcedNamespaceLabel` and would perform the same rewrite itself. The mechanism is a placeholder
substitution rather than PromQL parsing: every selector in `rules/*.yml` carries
`tankovault_scope=~".*"`, an always-true matcher on a label nothing emits, and the chart swaps it
for a real one — so the files are valid, loadable PromQL before and after, and a new rule that
forgets the token fails the render instead of quietly escaping the scope.

Two releases in the *same* namespace cannot be told apart by this or by `enforcedNamespaceLabel`.

### Turning alerts off, retuning them, and adding your own

The rules ship with defaults that suit most installs and no install exactly, so four presets sit
under `metrics.prometheusRule`. Every one of them is checked against the rules the chart actually
ships, and a name that matches nothing fails the render rather than being ignored — a values file
that says an alert is off while it still pages at 3am is the one outcome this whole surface exists
to prevent.

| Preset | What it does |
| --- | --- |
| `disabledAlerts` | drops alerts by name |
| `disabledGroups` | drops whole rule groups by name |
| `additionalRuleLabels` | adds labels to every alert, for Alertmanager routing |
| `severityOverrides` | sets one alert's `severity` |
| `forOverrides` | sets one alert's `for` — how long the condition must hold |
| `thresholds` | moves a declared threshold inside a rule expression |
| `additionalRuleGroups` | appends rule groups of your own |

```yaml
metrics:
  prometheusRule:
    enabled: true
    # Route this whole release away from the production rotation.
    additionalRuleLabels:
      team: platform
      tier: staging

    # Two info-level alerts this deployment does not act on.
    disabledAlerts:
      - TankoVaultVersionSkew
      - TankoVaultScanPaceBound

    # A pool that legitimately runs hot here.
    thresholds:
      TankoVaultDatabasePoolSaturated:
        saturation: 0.95

    severityOverrides:
      TankoVaultSseEventsUndeliverable: info
    forOverrides:
      TankoVaultServiceDown: 15m
```

Labels resolve most-specific-last: the rule file's own labels lose to `additionalRuleLabels`,
which loses to `severityOverrides`. Recording rules are out of reach of all of it — `disabledGroups`
refuses a group that holds any, and labels are never attached to one, because a label changes the
identity of the series a recording rule produces and every dashboard panel and expression reading
it would silently stop matching.

**Not every number in a rule is a threshold somebody chose**, which is why `thresholds` is opt-in
per alert rather than a search-and-replace over the expressions. Only what
[`rules/tunables.yaml`](rules/tunables.yaml) declares can be moved; that file names each tunable,
says what it means, and bounds it. Two reasons for the restriction, and both are the kind of
mistake that looks fine in review:

- A threshold is a *substring* of PromQL, and often not the only one that looks like it.
  `TankoVaultHighServerErrorRatio` compares against `0.05` twice — once as the 5xx ratio that
  counts as broken, once as the request rate below which that ratio is too noisy to believe — and
  nothing textual tells the two apart.

  Each tunable therefore carries an `anchor` — the substring of that expression which contains its
  own default and occurs exactly once — so an override moves the number it was meant to and no
  other. Anchors are verified on every pull request and again at render time; a rule edit that
  orphans one fails the build.
- Some comparisons are derived rather than chosen. `TankoVaultLatencyDegraded` compares p99 against
  `2.5`, a boundary in the application's own `LATENCY_BUCKETS`; `histogram_quantile` interpolates
  *within* a bucket, so any other value reports an interpolated number rather than an observed
  one. `TankoVaultLatencyCritical` compares against `10`, the top finite bucket, with `>=` —
  the function cannot return more than that boundary, so `> 12` would be a critical alert that
  reads perfectly reasonably and can never fire. Both would be inviting as values and both would
  quietly disarm paging, so neither is offered. Their traffic `floor` is offered, because how much
  traffic makes a quantile mean anything is a site's own judgement.

### Every ratio has a floor, and household installs are why

A ratio over a counter is undefined below some volume. One failed delivery out of two is 50%, a
p99 over four requests *is* the slowest of those four, and a scan lane that settled three tasks in
fifteen minutes says nothing about whether its provider is broken. Every ratio and quantile alert
this chart ships therefore carries a second conjunct comparing the ratio's own denominator against
a `floor`, recorded as a series in its own right so the alert reads as one thought:

```promql
namespace_channel:notifications_delivered_errors:ratio_rate15m{...} > 0.5
  and namespace_channel:notifications_delivered:rate15m{...} > 0.005
```

The defaults are deliberately low — this chart is installed for one household as often as for
anything larger — and every one of them is a tunable. They are the first thing to raise on an
install that pages on quiet lanes, and the first thing to lower on a large one that wants to hear
about a channel with few subscribers:

```yaml
metrics:
  prometheusRule:
    thresholds:
      # A busy deployment: ignore a lane doing less than a task a minute.
      TankoVaultScanTasksFailing:
        floor: 0.017
      # A single-user install that still wants to know its one email channel is broken.
      TankoVaultNotificationDeliveryFailing:
        floor: 0
```

`rules-tests/volume_floor_test.yml` pins the half that is easy to lose: each of these alerts
staying **quiet** while its ratio sits at 1.0 and its volume sits just under the floor. An alert
that fires on the only three scan tasks of the afternoon is one an operator silences, and after
that the real outage is silent too.

Anything the chart will not tune, you can still replace outright: switch the shipped rule off with
`disabledAlerts` and write your own through `additionalRuleGroups`. Groups appended that way are
emitted as written, never passed through Helm's template engine, so a `$labels` reference in an
annotation reaches Prometheus intact — which also means no `{{ .Release.Name }}`
in them. `additionalRuleLabels` is the one thing that does reach them, because it describes the
release rather than the rules, and there precedence flips: a label you set on your own rule wins.

Disabling an alert changes only the rendered object. The rule stays in `rules/`, stays covered by
the `promtool` suite in CI, and comes back the moment you stop disabling it.

### Getting the dashboards into a Grafana in another namespace

Grafana has no Kubernetes-native dashboard type, so there are two ways to deliver one and they
differ in exactly the way that matters here.

`metrics.dashboard.enabled` writes a labelled ConfigMap for a Grafana sidecar to discover. The
sidecar decides which namespaces it watches, not this chart: unless the Grafana release sets
`sidecar.dashboards.searchNamespace` to `ALL` or to a list including this namespace — and the
default is Grafana's own — the ConfigMap is created and nothing ever reads it.

`metrics.dashboard.grafanaOperator.enabled` additionally creates a `GrafanaDashboard` per file for
clusters running [grafana-operator](https://github.com/grafana/grafana-operator) v5. That resource
carries `allowCrossNamespaceImport`, so the dashboard declares its own reach and a Grafana
elsewhere can import it without any cluster-wide sidecar configuration. Point `instanceSelector`
at the labels on your `Grafana` custom resource. The resources reference the ConfigMap through
`configMapRef` rather than inlining the JSON, so the ConfigMap stays enabled and the dashboard is
stored once.

There are two dashboards: a service overview (liveness, readiness and its dependencies, the
request path, the database pool, edge policy) and a scan pipeline (scheduling, per-provider
throughput and backlog, outbound fetches and throttling, notifications, AniList, and the
recommendation model built from the catalogue the rest of it fills). Neither pins a datasource
UID — both expose a `Data source` picker and a `Namespace` picker, so one copy works for every
release in the cluster.

The rules have no such choice. `PrometheusRule` is already the Prometheus Operator's own CRD and
has no per-object cross-namespace grant — a Prometheus decides what it loads through
`ruleNamespaceSelector` and `ruleSelector`. `metrics.prometheusRule.labels` is the half of that a
chart can influence; on a kube-prometheus-stack cluster it usually has to carry
`release: kube-prometheus-stack` or the rules are created and never loaded.

### Error reporting and tracing with Sentry

Everything above is aggregate: a rate, a histogram, a gauge. None of it carries the one failing
request. `telemetry.sentry.*` adds the other half — errors, panics and end-to-end distributed
traces — and it is **off**, which is not a default so much as a property: while it is off no
client, no panic hook and no layer is installed in any service, nothing leaves the process, and
this chart renders exactly what it rendered before.

```yaml
telemetry:
  sentry:
    enabled: true
    dsn: https://<key>@<host>/<project>
    tracesSampleRate: 0.1
```

That is a release-level switch and not a per-service one, because a trace is only worth having
end to end. One reader action is one trace across the whole tier: the id rides the proxy hop the
frontend opens to the API, every call the API makes to `control-plane`, `sync` and `worker`,
every NATS message the broker delivers, and every solve the worker sends to `challenge-solver`
and `render`. Background work — the scheduler sweeps, each consumed broker message, the
recommendation build, the audit retention pass — becomes a transaction of its own rather than
disappearing into a process that serves no requests.

`tracesSampleRate` is the fraction of traces a service **starts**, not a switch for taking part
in one: a service left at `0` still continues a trace handed to it, so setting one service
differently cannot cut the tier-wide trace in half. Set it uniformly anyway — the service that
starts a trace is the one whose rate decides whether it exists at all. Leaving it at `0` is the
configuration for error reporting with no tracing, which is a reasonable place to start.

Where one service genuinely has to differ, `services.<name>.config.telemetry.sentry.<key>` is the
highest-precedence configuration layer and overrides a single key on a single service, without
splitting the switch into eight.

#### The egress rule this chart cannot write for you

The DSN is a credential — the key embedded in it is a bearer token for the project's ingest
endpoint — so the chart delivers it as a file in `TANKOVAULT_SECRETS_DIR` and never reads it.
That has a consequence worth stating plainly: **it cannot open a NetworkPolicy for a host it does
not know.** Three of the eight services (`frontend`, `control-plane`, `challenge-solver`) are
granted no egress beyond the cluster at all, and the other five reach only what
`networkPolicy.internetCidrs` allows.

So under `networkPolicy.enabled`, name the ingest endpoint yourself:

```yaml
networkPolicy:
  extraEgress:                 # appended to every policy this chart renders
    - to:
        - ipBlock:
            cidr: 34.120.195.249/32
      ports:
        - port: 443
          protocol: TCP
```

or, under Cilium, as a name rather than an address:

```yaml
networkPolicy:
  engine: cilium
  cilium:
    egress:
      toFQDNs:
        - matchName: o0.ingest.sentry.io
```

Getting this wrong fails silently and in the worst possible way: an SDK that cannot reach its
endpoint queues events and then discards them. Nothing errors, nothing logs, and the Sentry
project simply stays empty — which reads as "no errors" rather than as "no connectivity".

#### Where the DSN lives, and what changes when it does

`telemetry.sentry.dsn` goes into the Secret this chart renders, under
`telemetry__sentry__dsn`, and is projected into all eight service pods. To keep it out of
`helm get values` entirely, leave the value empty and put that key in the Secret named by
`existingSecret` — the chart projects it either way, and naming an existing Secret is taken as
the answer to where the DSN is. A key that turns out not to be in there is a boot failure naming
it, on every service at once, because a service told to report with nowhere to report to refuses
to start rather than running with a reporter that reports nothing. The chart refuses the case it
can see offline: the switch on with neither a DSN nor an `existingSecret`.

Two consequences of the projection are worth knowing before you switch it on. The `frontend` pod
reads no other credential, so it gains a secrets volume and a `TANKOVAULT_SECRETS_DIR` it did not
have. And `telemetry.*` is one of the two carve-outs from this chart's in-place configuration
reload — the client is built once at boot — so switching Sentry on or off is a restart, not a
reload. Set `configReload.rolloutOnChange: true` to have the chart roll the Deployments for you.

#### What is deliberately not sent

`sendDefaultPii` is off, and it is two controls rather than one. On, every event carries the
client IP, the resolved user and the unredacted request header set — `Authorization` and `Cookie`
included — to a third party, and it is also the flag that stops the HTTP middleware redacting
sensitive headers. `spanAttributes` is off for a smaller version of the same reason: span fields
here routinely carry ids and reader-supplied titles, and a transaction is retained for longer
than a log line. If this deployment publishes a privacy policy under `legal.documents`, these two
settings are what that policy has to agree with.

`captureLevel` (`error`) and `breadcrumbLevel` (`info`) both sit *under* the subscriber's own
filter, so a record that `config.telemetry.log_filter` drops never reaches Sentry either,
whatever they are set to. That is the one surprise in this block: raising `captureLevel` cannot
recover a record the log filter has already discarded.

## Branding

Everything a running deployment shows a reader about *itself* — the name, the wordmark, the
tagline, the copyright line, the licence label and the two project links — is configuration rather
than a literal in the binary, so a fork rebrands with a values change instead of a rebuild of the
WASM bundle and the desktop installers.

Every key under `branding` is optional and every empty one is left out of the rendered config, so
an untouched block reproduces the shipped identity exactly. A normal install sets none of it.

```yaml
branding:
  name: MangaBox
  wordmark:
    lead: Manga
    accent: Box
  tagline: everything you read, in one place
  copyright:
    holder: Example Org
    year: "2024–2026"
  licence:
    name: AGPL-3.0-or-later
    url: https://example.org/licence
  projectUrl: https://example.org/mangabox
  releasesUrl: https://example.org/mangabox/releases
  botUserAgent: MangaBox/1.0 (+https://example.org/bot)
```

Three services read it, and the chart writes each of them only the half it reads:

| Service | What it gets | What it does with it |
|---|---|---|
| `api` | everything but `botUserAgent` | Publishes the reader-facing subset unauthenticated at `GET /v1/branding` — the SPA's rail, footer and document title are built from that response — and stamps the name into transactional email, the WebAuthn prompt and the TOTP issuer. |
| `frontend` | `name`, `tagline` | Rewrites the served app shell's `<title>` and description, so a tab and a link unfurl are named before the WASM bundle finishes booting. |
| `worker` | `botUserAgent` | The identifiable crawler user-agent, applied to any provider still carrying the built-in default. Never published to clients. |

`GET /v1/branding` stays open on a deployment with the account gate on: the sign-in screen is the
whole public face of a private deployment, and it draws the wordmark.

> [!IMPORTANT]
> **The wordmark does not follow `name`.** Left unset with the shipped name the lockup is
> `Tankō`+`Vault`; left unset with any other name it is that name drawn as one word. No rule would
> split an arbitrary name the way this one is split, and a lockup pairing your name with this
> project's accent half is worse than a plain one — so set both `wordmark.lead` and
> `wordmark.accent` if you want a two-tone lockup of your own. The chart refuses an accent half
> with no lead half, which would otherwise be silently ignored.

Two more things behave in ways worth knowing before you set them. `tagline` replaces a
**translated** string with one literal in every language, so leave it alone unless the shipped
sentence does not describe your deployment. And `copyright.notice` is printed verbatim and
outranks `copyright.holder`, `copyright.year` *and* the catalogue's translation of the line — the
chart refuses the combination rather than letting the fields sit there meaning nothing.

What stays out of reach: the identifiers the desktop build registers with the operating system —
the keyring service name, the Windows `AppUserModelID`, the autostart registry value, the
installer's product name — are fixed at build time upstream. They have to agree with what the
installer wrote, and changing one under a running install would strand saved credentials and
silence toasts rather than rebrand anything.

Renaming is a rollout, not a reload: `branding` lands in the checksummed config file, the app
shell is rewritten at boot, and the SPA reads `/v1/branding` from a running API. Existing passkeys
and authenticator enrolments are unaffected — the relying party is identified by
`config.auth.webauthn_rp_id`, and a provisioned TOTP secret keeps the issuer it was enrolled with,
so only newly enrolled credentials carry the new name.

## Legal documents

TankoVault 1.2.0 lets an operator publish terms, a privacy policy and an imprint, served
unauthenticated by the API at `/v1/legal` and `/v1/legal/{slug}`; the frontend builds its footer's
Legal column from that index. Upstream ships none of the texts, because every deployment is a
different operator under different law and an imprint is a statutory requirement in some
jurisdictions and meaningless in others. With no documents configured the index is empty and the
footer publishes no Legal column at all, rather than links that 404.

Each document under `legal.documents.<slug>` is either served or linked, never both:

| Key | What it is | Delivered as |
|---|---|---|
| `body` | The Markdown text per locale, inline in your values | A ConfigMap, projected into the API pod's secrets directory under `legal__documents__<slug>__body__<locale>` |
| `url` | An absolute `http(s)` link to a document hosted elsewhere | `config.toml`; nothing is mounted |

The chart refuses a document that sets both or neither, naming the slug — the service would
otherwise refuse to boot on the same condition at container start.

The texts stay out of `config.toml`, and so out of the pod's `checksum/config` annotation: the
service reloads its secrets directory when the kubelet refreshes it, so correcting a policy is a
values change and a kubelet sync, never a restart. Adding a document or a locale adds a file,
which the service only watches from its next start.

Chart 6.0.0 follows TankoVault 11, which replaced `legal.dir` and the per-document `sources`
paths with `body`; see [UPGRADING.md](https://github.com/TimSchoenle/helm-charts/blob/main/charts/tankovault/UPGRADING.md#600).

## Upgrading

Version-by-version migration notes live in
[UPGRADING.md](https://github.com/TimSchoenle/helm-charts/blob/main/charts/tankovault/UPGRADING.md).
Read it before upgrading across 3.0.3 or 3.1.0 — both need a manual step, and neither fails in a
way that points at it.

## Exposing it through Gateway API

`ingress` and `gateway` are independent switches, so a cluster moving from an Ingress controller
to a Gateway implementation can run both while it migrates. What gets published is the same and
for the same reason — the frontend serves the SPA and reverse-proxies `/v1/*` to the API, so one
origin covers the whole application:

```yaml
ingress:
  enabled: false

gateway:
  enabled: true
  parentRefs:
    - name: shared-gateway
      namespace: gateway-system
  host: tankovault.example.com
  tls:
    enabled: true
```

Only the route belongs to this chart; the `Gateway` — its listeners, its address, its certificates
— is the cluster operator's, and `parentRefs` is how the route asks to be attached to one.
`gateway.create` renders one for an install that has no cluster-wide Gateway, in which case a
route that names no parent attaches to it automatically.

> [!IMPORTANT]
> `gateway.tls.enabled` is what the derived external URL takes its scheme from, and it is
> meaningful even when the Gateway is somebody else's — it says this hostname is served over
> HTTPS, not that this chart terminates it. `anilist.redirect_uri`, `email.base_url` and
> `auth.webauthn_origin` are all derived from that URL, and the refresh cookie is always
> `Secure`: an `http://` origin produces a login that appears to
> succeed and lands straight back on the sign-in page. The chart refuses that combination at
> render time rather than letting you find it in production.

The API can take its own hostname exactly as it can under Ingress, with the same warning attached
— a split origin means CORS, `auth.webauthn_origin` and cookie `SameSite` all have to line up:

```yaml
gateway:
  api:
    enabled: true
    host: api.tankovault.example.com
```

What used to live in controller-specific annotations is a typed field: `gateway.filters` for
header manipulation, rewrites, redirects and mirroring, `gateway.timeouts` for
`request`/`backendRequest`, and `gateway.httpsRedirect.enabled` in place of an `ssl-redirect`
annotation.

> [!NOTE]
> Leave `gateway.timeouts.request` unset. The SPA holds the `/v1/events` SSE stream open through
> this route, and a request timeout cuts a long-lived stream at the Gateway — the symptom is a UI
> that quietly stops updating rather than an error anybody sees. `backendRequest` is the one to
> set if you want a bound on ordinary requests.

The NetworkPolicies follow automatically: the frontend admits the Gateway's data plane when
`gateway.enabled` is set, the API when `gateway.api.enabled` is, and the peer is derived from
`gateway.parentRefs` — `gateway.networking.k8s.io/gateway-name`, the label Cilium, Envoy Gateway,
Istio and NGINX Gateway Fabric all put on the pods they provision. Restating the Gateway's
identity under `networkPolicy` would be a second place to edit on a rename, and a policy naming
the wrong Gateway looks correct and blocks everything. `networkPolicy.gateway` overrides either
half for an implementation that labels its pods differently.

## The worker needs IPv6 to reach some providers

A handful of provider origins answer an IPv4 client with a bare nginx `404` on **every** route,
`/` included, and serve the same request normally over IPv6. It is reproducible rather than a
flap: same second, same CDN edge, `curl -4` against several addresses versus `curl -6`. Sibling
sites on the same platform answer both, which is what made it look like a per-site problem.

That failure is unusually quiet, because a `404` is not a bot-management signal. Nothing escalates
it to the challenge solver, the circuit breaker does not read it as challenged, and in the scan
log it reads as "the site removed that page". The providers simply never register a series.
TankoVault 7.3.0 fixes the resolver half — it orders resolved addresses IPv6-first, the way a
browser does, and falls back to IPv4 as before. The cluster has to supply the other half.

Two things have to be true, and only the second is this chart's:

1. **The pods need an IPv6 address.** That is the cluster's dual-stack configuration —
   `--node-cidr-mask-size-ipv6` on the controller manager and a CNI handing out v6 pod addresses
   — and nothing a chart can set. On a single-stack cluster the worker keeps working and those
   providers keep failing.
2. **The egress policy has to permit IPv6.** `networkPolicy.internetCidrs` defaults to
   `["0.0.0.0/0", "::/0"]` for exactly this. A v4-only list on a dual-stack cluster denies the
   fetches the resolver has just started preferring, and denies them as a policy drop — a connect
   timeout that names nothing, on the one path that was supposed to be fixed.

The private ranges are carved out per family, because `networking.k8s.io/v1` rejects an `except`
that falls outside its own `cidr` and would reject the whole object. The v6 list is the longer
one: `fc00::/7` and `fe80::/10` are the counterparts of RFC1918 and 169.254.0.0/16, and
`::ffff:0:0/96` plus the four NAT64 well-known-prefix images close the two ways IPv6 has of
spelling an IPv4 address — `::ffff:169.254.169.254` is the metadata endpoint, and the v4 excepts
do not see it. NAT64 still reaches public IPv4; only the images of the private ranges are removed.

Keeping `::/0` on an IPv4-only cluster costs nothing: a rule for a family the pods hold no address
in matches no traffic. Remove it to deny IPv6 egress deliberately.

Under `networkPolicy.engine: cilium` the same applies to `toCIDRSet`, from the same helper — and
if you replace the CIDR rule with `cilium.egress.toFQDNs` below, an FQDN rule is enforced against
whatever addresses Cilium's DNS proxy saw returned for the name, AAAA records included, so naming
the host covers both families without listing either.

## The bootstrap Jobs need a policy too

`bootstrap migrate`, `seed-admin` and `seed-providers` run as Jobs, not as workloads — no Service,
no Deployment — and until 5.3.0 they were the one thing in this chart no policy selected. That is
invisible for as long as an unselected pod is an unrestricted pod. It stops being invisible the
moment something else default-denies the namespace, which on most clusters is a
`CiliumClusterwideNetworkPolicy` selecting every endpoint outside `kube-system`. The Jobs then run
with zero allow rules, and the migration fails like this:

```
error communicating with database: failed to lookup address information: Try again
```

`Try again` is `EAI_AGAIN` — a DNS timeout, not `NXDOMAIN`. Nothing in the message names a network
policy, so the Job retries up to `bootstrap.migrate.backoffLimit` and the whole thing reads as a
database outage. The bundled database is not exempt: PostgreSQL's own policy has always admitted
`bootstrap` on the ingress side, which is worth nothing while the client cannot resolve the host
it is admitted to.

From 5.3.0 the chart emits `<release>-tankovault-bootstrap` whenever a bootstrap Job actually
renders — `bootstrap.migrate.mode` resolving to `job`, or either seed step enabled. It grants DNS,
plus the bundled PostgreSQL on 5432 when `postgresql.enabled`, and nothing else: those pods mount
`database__url`, `auth__password_pepper` and `seed_admin_password` and no other credential, and
`automountServiceAccountToken: false` rules out the API server too.

**A database outside the cluster needs no new setting.** `networkPolicy.extraEgress` (and
`networkPolicy.cilium.extraEgress`) is appended to every policy this chart renders, so the rule
you already wrote to let the services reach it now reaches these Jobs as well. Emitting the policy
at all is the whole of the fix.

The policy claims the egress direction only. These Jobs listen on nothing, so `policyTypes` names
just `Egress` — and under Cilium the object carries no `ingress:` key and states
`enableDefaultDeny: {ingress: false}`, because in that dialect a policy claims a direction two
ways and both have to agree. Claiming ingress here would invent a denial out of an object written
only to let these pods out. `extraIngress` is therefore not added to it; `extraEgress` is.

Getting it applied *before* the Job is a separate problem, and each ordering solves it
differently:

- **`bootstrap.migrate.ordering: helmHook`** (the default) makes the migration a
  `pre-install,pre-upgrade` hook, and Helm applies every hook of an event before any of the
  release's own manifests — so the plain policy does not exist yet when the Job runs. A second
  copy of it, `<release>-tankovault-bootstrap-hook`, is rendered as the same hook at weight `-10`,
  below the Job's `-5`, and deleted once the event succeeds. That deletion is safe rather than a
  second race: Helm runs every hook in an event to completion before applying any
  `hook-succeeded` deletion.
- **`bootstrap.migrate.ordering: argoSyncWave`** gives the plain policy `argoSyncWaveBase` minus
  one; see [Argo CD and `bootstrap.migrate.ordering`](#argo-cd-and-bootstrapmigrateordering).

The seed steps need neither. They are `post-install` hooks, which run *after* the release's
manifests, by which time the plain policy is installed.

## Network policies with Cilium

`networkPolicy.engine` picks the dialect the per-service policies are written in — `kubernetes`
(default), `cilium`, or `both` for a CNI migration. Both are rendered from the same derived
topology, so the engine changes how the rules are written and never what they are.

The internet rules are what the switch buys. `worker` scrapes provider sites, `sync` talks to
AniList and `notifier` reaches SMTP and webhook endpoints — real egress needs that the portable
API can only express as `0.0.0.0/0` and `::/0` minus the private ranges and the metadata endpoint.
That permits every public host that exists, held by precisely the tier you least want holding it:

```yaml
networkPolicy:
  enabled: true
  engine: cilium
  cilium:
    description: "outbound to the hosts each tier actually talks to"
    egress:
      toFQDNs:
        - matchName: graphql.anilist.co
        - matchPattern: "*.mangadex.org"
      fqdnPorts:
        - port: 443
          protocol: TCP
        - port: 587      # SMTP submission, if notifier sends mail directly
          protocol: TCP
      dnsMatchPatterns:
        - matchPattern: "*.anilist.co"
        - matchPattern: "*.mangadex.org"
```

Setting `toFQDNs` *replaces* the CIDR rule for every service that carried it, rather than adding
to it — emitting both would leave the broad rule in place and make the narrow one decorative. The
in-cluster half of the graph is untouched: service-to-service and datastore rules are the same
edges either way.

`dnsMatchPatterns` is not optional decoration. An FQDN rule is enforced against the addresses
Cilium's DNS proxy saw returned for that name, so the DNS rule has to be there to observe the
lookup; the chart fails the render if FQDN destinations are named with the DNS rule turned off.

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| allowUnsafeExposure | bool | `false` | Permit `control-plane`, `sync`, `render` and `challenge-solver` to use a Service type other than `ClusterIP`. Off by default and validated, because those four expose privileged contracts: upstream publishes none of them even on a single host, and reaching them directly bypasses both the frontend proxy and the rate limiter. |
| anilist | object | `{"clientId":"","clientSecret":"","defaultConflictPolicy":null,"graphqlUrl":null,"minRequestIntervalMs":null,"oauthBase":null,"redirectUri":"","tokenEncryptionKey":""}` | The AniList OAuth application accounts are linked through, read by `services.sync`. |
| anilist.clientId | string | `""` | AniList OAuth application client ID. Register at <https://anilist.co/settings/developer>. |
| anilist.clientSecret | string | `""` | AniList OAuth application client secret. |
| anilist.defaultConflictPolicy | string | `null` (unset): the key is left out and the image default applies, `newest_wins`. | Which side wins a two-sided change for a reader who has expressed no preference. Each reader may override it on their own link (`anilist.default_conflict_policy`). |
| anilist.graphqlUrl | string | `null` (unset): the key is left out and the image default applies, `https://graphql.anilist.co`. | The `GraphQL` endpoint every read and write goes to. Overridable so a test can point it at a stub (`anilist.graphql_url`). |
| anilist.minRequestIntervalMs | string | `null` (unset): the key is left out and the image default applies, `700`. | Shortest gap between two requests to `AniList`, in milliseconds. It paces this deployment's whole traffic, not one reader's: `AniList` rate-limits per application (`anilist.min_request_interval_ms`). |
| anilist.oauthBase | string | `null` (unset): the key is left out and the image default applies, `https://anilist.co/api/v2/oauth`. | Base URL the `authorize` and `token` paths hang off (`anilist.oauth_base`). |
| anilist.redirectUri | string | `""` | OAuth redirect URI. Left empty it is derived from the ingress as `<external URL>/account/anilist-callback`. It must point at the **frontend**, not the API: the API callback would need the SPA's in-memory bearer token, which a browser redirect cannot carry. |
| anilist.tokenEncryptionKey | string | `""` | Base64 of exactly 32 bytes, sealing every user's AniList token at rest. Left empty the chart generates one when `services.sync` is enabled and remembers it across upgrades, which is the recommended setting; set one explicitly (`openssl rand -base64 32`) only if it has to be known outside the release. Losing it forces every account to re-link; leaking it exposes every stored token. Rotating it does not re-seal tokens already stored. |
| audit | object | `{"enabled":null,"recordIp":null,"recordUserAgent":null,"retentionDays":null,"sweepIntervalHours":null}` | Audit trail of security-relevant actions, read by `api`. Every key left null keeps the image's default. |
| audit.enabled | string | `null` (unset): the key is left out and the image default applies, `true`. | Write audit records. `false` installs a sink that discards them (`audit.enabled`). |
| audit.recordIp | string | `null` (unset): the key is left out and the image default applies, `false`. | Record the client IP. Off by default, since an IP is personal data under GDPR Art. 4(1) (`audit.record_ip`). |
| audit.recordUserAgent | string | `null` (unset): the key is left out and the image default applies, `false`. | Record the client `User-Agent` alongside each event (`audit.record_user_agent`). |
| audit.retentionDays | string | `null` (unset): the key is left out and the image default applies, `365`. | Days to retain audit records before the sweep deletes them. `0` disables the sweep, which GDPR Art. 5(1)(e), storage limitation, rarely allows (`audit.retention_days`). |
| audit.sweepIntervalHours | string | `null` (unset): the key is left out and the image default applies, `24`. | Hours between retention sweeps. Ignored when [`Self::retention_days`] is `0` (`audit.sweep_interval_hours`). |
| auth | object | `{"dpop":{"iatWindow":null,"nonceBucket":null,"origin":null},"dpopNonceKey":"","dpopNoncePreviousKey":"","feed":{"heartbeat":null,"poll":null,"reconnectDelay":null},"mfaChallengeTtlMinutes":null,"mfaEncryptionKey":"","passwordPepper":"","refreshTokenKey":"","refreshTokenPreviousKey":"","session":{"absolute":null,"accessTtl":null,"cacheCap":null,"idle":null,"leeway":null,"revocationLag":null,"rotationGrace":null},"signingKeyPath":null,"signingKeyStageSecs":null,"stepUpMaxTtlMinutes":null,"stepUpTtlMinutes":null,"tokenAudience":null,"tokenIssuer":null,"tokenNextPublicKey":null,"tokenPreviousPublicKey":null,"tokenSigningKey":"","totpIssuer":null,"webauthnRpId":null,"webauthnRpName":null}` | The long-lived secrets the API signs and seals with, and its session settings. Each secret is generated on a first install and kept across upgrades; the pepper and the MFA key can never change afterwards. |
| auth.dpop | object | `{"iatWindow":null,"nonceBucket":null,"origin":null}` | DPoP proof verification (`auth.dpop`). Written only when one of its keys is set; `origin` then defaults to the external URL the chart derives `auth.webauthn_origin` from, and the render fails if there is none. All unset, the image uses that origin and its own windows. |
| auth.dpop.iatWindow | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | How far a proof's `iat` may stray from the server's clock. Wide, because the nonce supplies freshness (`auth.dpop.iat_window`). |
| auth.dpop.nonceBucket | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | The length of one nonce bucket. A nonce is accepted for between one and two buckets (`auth.dpop.nonce_bucket`). |
| auth.dpop.origin | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | The public origin (and any path prefix) proofs name, such as `https://app.example.com`. Configured, never read from the request's `Host`, which the client controls (`auth.dpop.origin`). Must be `https` in production. |
| auth.dpopNonceKey | string | `""` | The key DPoP nonces are derived from (`auth.dpop_nonce_key`): at least 32 bytes, the same on every replica, so a nonce one replica issues is accepted by all. A production profile refuses to start without one. Left empty the chart generates one and remembers it across upgrades. Never the token signing key or the pepper. |
| auth.dpopNoncePreviousKey | string | `""` | During a rotation of `dpopNonceKey`: the key it replaced, whose nonces are still accepted (`auth.dpop_nonce_previous_key`). Remove it after two nonce buckets (`dpop.nonceBucket` × 2). Never generated. |
| auth.feed | object | `{"heartbeat":null,"poll":null,"reconnectDelay":null}` | The revocation change feed's intervals (`auth.feed`). `heartbeat` must be at most half of `session.revocationLag`. |
| auth.feed.heartbeat | string | `null` (unset): the key is left out and the image default applies, `2s`. | How often a heartbeat is requested, which must come back on the subscription. Keep it below half the policy's `revocation_lag` (`auth.feed.heartbeat`). |
| auth.feed.poll | string | `null` (unset): the key is left out and the image default applies, `30s`. | How often the whole marker window is also read directly, in case a hint was lost (`auth.feed.poll`). |
| auth.feed.reconnectDelay | string | `null` (unset): the key is left out and the image default applies, `1s`. | How long to wait before resubscribing after a failure (`auth.feed.reconnect_delay`). |
| auth.mfaChallengeTtlMinutes | string | `null` (unset): the key is left out and the image default applies, `5`. | How long a half-finished sign-in (password accepted, second factor still owed) may sit before the user has to start again (`auth.mfa_challenge_ttl_minutes`). |
| auth.mfaEncryptionKey | string | `""` | Base64 of exactly 32 bytes (`auth.mfa_encryption_key`), sealing every enrolled TOTP secret at rest. A TOTP secret is symmetric, unlike a password hash — whoever reads the column can mint that account's codes — so a database dump must not be enough on its own. Left empty the chart generates one when `services.api` is enabled and remembers it across upgrades, which is the recommended setting; set one explicitly (`openssl rand -base64 32`) only if it has to be known outside the release. **It must never change once anyone has enrolled**: rotating or losing it locks every enrolled account out of its second factor, and the only repair is clearing `user_totp` and having them enrol again. Deliberately not derived from `tokenSigningKey`, which is routine to rotate. Unset disables authenticator-app enrolment only — security keys and recovery codes still work — but the seeded administrator holds permissions that require a second factor, so unset leaves it only a hardware key. |
| auth.passwordPepper | string | `""` | Server-side pepper mixed into every argon2id hash, so a database leak alone cannot be brute-forced offline. Left empty the chart generates one **on a first install only** and remembers it across upgrades; a release that already exists without a pepper keeps running without one, because every password stored unpeppered would stop verifying the moment one appeared. For the same reason it must never change once set: rotating or losing it invalidates every stored password, so back the Secret up. The `seed-admin` step receives the identical value, or the administrator it creates could never log in. |
| auth.refreshTokenKey | string | `""` | The key refresh tokens are stored under as HMAC-SHA-256 digests instead of plain SHA-256 (`auth.refresh_token_key`): at least 32 bytes. Empty keeps plain SHA-256. Once set, tokens stored under SHA-256 are still found, so no session ends; keep it stable afterwards, or every session signs out. Never generated. |
| auth.refreshTokenPreviousKey | string | `""` | During a rotation of `refreshTokenKey`: the key it replaced, whose tokens are still found (`auth.refresh_token_previous_key`). Set, it replaces the SHA-256 lookup, so set it only once `session.absolute` has passed since the first key was configured. Never generated. |
| auth.session | object | `{"absolute":null,"accessTtl":null,"cacheCap":null,"idle":null,"leeway":null,"revocationLag":null,"rotationGrace":null}` | Token and session lifetimes, as durations such as `30m` or `30d` (`auth.session`). The image refuses an `[auth.session]` table that does not name all seven keys, so once any of them is set the chart writes all seven, filling the unset ones with the image defaults shown here. `accessTtl` must be 5 to 60 minutes. |
| auth.session.absolute | string | `null` (unset): the key is left out and the image default applies, `90d`. | A session ends this long after it began, however active (`auth.session.absolute`). |
| auth.session.accessTtl | string | `null` (unset): the key is left out and the image default applies, `30m`. | An access token's lifetime (`auth.session.access_ttl`). |
| auth.session.cacheCap | string | `null` (unset): the key is left out and the image default applies, `1000000`. | Most markers the cache holds before it stops trusting itself (`auth.session.cache_cap`). |
| auth.session.idle | string | `null` (unset): the key is left out and the image default applies, `30d`. | A session ends after this long without a refresh (`auth.session.idle`). |
| auth.session.leeway | string | `null` (unset): the key is left out and the image default applies, `30s`. | Clock skew tolerated on `exp` across replicas (`auth.session.leeway`). |
| auth.session.revocationLag | string | `null` (unset): the key is left out and the image default applies, `5s`. | How long the change feed may be silent before the cache stops trusting itself (`auth.session.revocation_lag`). |
| auth.session.rotationGrace | string | `null` (unset): the key is left out and the image default applies, `1m`. | How long after its own rotation a refresh token is still honoured, absorbing a raced or interrupted rotation instead of treating an honest retry as theft (`auth.session.rotation_grace`). |
| auth.signingKeyPath | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | A file holding the access-token signing key instead of `tokenSigningKey`: PKCS#8 as PEM (what cert-manager writes to `tls.key`) or DER, reread every few seconds, so a renewed key rotates with no deploy (`auth.signing_key_path`). Mount the file yourself, e.g. with `services.api.extraVolumes`. Excludes `tokenSigningKey`, `tokenNextPublicKey` and `tokenPreviousPublicKey`; while it is unset the chart delivers `tokenSigningKey`. |
| auth.signingKeyStageSecs | string | `null` (unset): the key is left out and the image default applies, `120`. | Seconds a renewed key from `signingKeyPath` only verifies before it signs: longer than the slowest replica takes to see the renewed file, about a minute for a Kubernetes Secret (`auth.signing_key_stage_secs`). |
| auth.stepUpMaxTtlMinutes | string | `null` (unset): the key is left out and the image default applies, `240`. | The ceiling on that sliding: the longest an elevation is honoured after it was earned, however continuously it is used (`auth.step_up_max_ttl_minutes`). |
| auth.stepUpTtlMinutes | string | `null` (unset): the key is left out and the image default applies, `30`. | How long a step-up elevation survives **unused** before a sensitive action prompts again. Every elevated request slides it forward (`auth.step_up_ttl_minutes`). |
| auth.tokenAudience | string | `null` (unset): the key is left out and the image default applies, `tankovault-api`. | The `aud` every access token carries and must carry (`auth.token_audience`). |
| auth.tokenIssuer | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | The `iss` every access token carries and must carry: this deployment's public origin. Unset, the image falls back to `auth.webauthn_origin`, which this chart derives from the external URL (`auth.token_issuer`). |
| auth.tokenNextPublicKey | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | During a signing-key rotation's stage phase: the new key's public JWK, the second line `keygen` prints. Every replica then accepts tokens the new key signs before any replica signs with it (`auth.token_next_public_key`). |
| auth.tokenPreviousPublicKey | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | During a signing-key rotation's promote phase: the replaced key's public JWK, which keeps verifying the tokens it signed until they expire. Remove it once one access-token lifetime has passed (`auth.token_previous_public_key`). |
| auth.tokenSigningKey | string | `""` | The Ed25519 key that signs access tokens (`auth.token_signing_key`): base64 (standard alphabet) of the PKCS#8 DER, the first line upstream's `cargo run -p xtask -- keygen` prints. A production profile refuses to start without one. Left empty the chart generates one and remembers it across upgrades, which is the recommended setting; set one explicitly only if it has to be known outside the release. Rotating it signs every user out at once unless it is staged with `tokenNextPublicKey` and `tokenPreviousPublicKey`. Not generated while `signingKeyPath` is set, which replaces it. |
| auth.totpIssuer | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | The issuer name an authenticator app files the entry under. Defaults to [`Self::webauthn_rp_name`], then to the product name: one label for both prompts (`auth.totp_issuer`). |
| auth.webauthnRpId | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Relying-party id: the registrable domain credentials are bound to. Defaults to [`Self::webauthn_origin`]'s host. Set to a parent domain only if the app moves between subdomains and keys must survive the move (`auth.webauthn_rp_id`). |
| auth.webauthnRpName | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | The name the authenticator shows in its prompt ("Save a passkey for …"); purely cosmetic (`auth.webauthn_rp_name`). |
| bootstrap | object | `{"image":{"repository":"timschoenle/tankovault-bootstrap","tag":"v17.0.1@sha256:80e981a2e9fb846cfedabddf1e8e72ac168645051d8ee3211c36be1e85b1786d"},"migrate":{"argoSyncWaveBase":0,"backoffLimit":3,"mode":"auto","ordering":"helmHook"},"resources":{"limits":{"memory":"256Mi"},"requests":{"cpu":"50m","memory":"128Mi"}},"seedAdmin":{"email":"","enabled":false,"password":"","username":"admin"},"seedProviders":{"enabled":false}}` | Schema migration and first-install seeding, all from the `bootstrap` image. Nothing published carries a destructive command; resetting the schema is not available in any image. |
| bootstrap.image | object | `{"repository":"timschoenle/tankovault-bootstrap","tag":"v17.0.1@sha256:80e981a2e9fb846cfedabddf1e8e72ac168645051d8ee3211c36be1e85b1786d"}` | Repository and tag for the bootstrap image. Registry and pull policy come from the top-level `image`. |
| bootstrap.image.repository | string | `"timschoenle/tankovault-bootstrap"` | Image repository. |
| bootstrap.image.tag | string | `"v17.0.1@sha256:80e981a2e9fb846cfedabddf1e8e72ac168645051d8ee3211c36be1e85b1786d"` | Image tag, pinned by digest. |
| bootstrap.migrate | object | `{"argoSyncWaveBase":0,"backoffLimit":3,"mode":"auto","ordering":"helmHook"}` | How and when `bootstrap migrate` runs against the database. |
| bootstrap.migrate.argoSyncWaveBase | int | `0` | Sync wave the migration Job takes under `ordering: argoSyncWave`; the workloads take this plus one, which is what reproduces the `pre-upgrade` guarantee — Argo CD holds a wave until the previous one is healthy, and a Job is healthy only once it is Complete. Anything the migration itself depends on — the ExternalSecret carrying `database__url`, a database some operator provisions — must be given a wave strictly below this one.  The bootstrap Jobs' NetworkPolicy is given this **minus one** for exactly that reason, and it has to be: Argo CD orders resources inside a wave by kind from a fixed list that `Job` is on and a policy object is not, and unlisted kinds sort last. In the same wave the policy would therefore be applied after the Job it protects, and the migration would start into a namespace still denying its DNS. |
| bootstrap.migrate.backoffLimit | int | `3` | Retries before the migration Job is considered failed. |
| bootstrap.migrate.mode | string | `"auto"` | How `bootstrap migrate` runs. `job` is a `pre-install,pre-upgrade` Helm hook, correct when the database already exists. `initContainer` runs it in every service pod, which is what the bundled PostgreSQL needs — a pre-install hook would run before the StatefulSet exists and could only ever fail. Concurrent runs are safe: sqlx takes a Postgres advisory lock. `auto` picks `initContainer` when `postgresql.enabled`, otherwise `job`. |
| bootstrap.migrate.ordering | string | `"helmHook"` | How the migration Job is ordered against the workloads. Ignored unless `mode` resolves to `job`, and irrelevant under plain `helm install`, which has no phases to order across. `helmHook` is the `pre-install,pre-upgrade` hook, which Argo CD compiles to the PreSync phase — and PreSync runs before **every** Sync-phase resource, with sync waves ordering only within a phase. So when `database__url` arrives from an ExternalSecret, a first install deadlocks and never recovers: the Job's projected secrets volume names a Secret that does not exist yet, the pod sits in ContainerCreating on FailedMount, the Job never completes, PreSync never finishes, Sync never starts, and the ExternalSecret that would have created that Secret is therefore never applied. Nothing inside PreSync can break the cycle. `argoSyncWave` drops the hook annotations entirely and orders the Job by sync wave inside the Sync phase instead, where the ExternalSecret reconciles alongside it.  Either ordering puts the bootstrap Jobs' NetworkPolicy ahead of the Job, because a policy that lands after the pod it protects is the same outage as no policy: under `helmHook` a second copy of it is rendered as a `pre-install,pre-upgrade` hook at weight `-10` and deleted once the event succeeds, since the plain resource is not applied until every hook has run; under `argoSyncWave` the plain resource takes `argoSyncWaveBase` minus one. |
| bootstrap.resources | object | `{"limits":{"memory":"256Mi"},"requests":{"cpu":"50m","memory":"128Mi"}}` | Resource requests and limits for the bootstrap containers. These are one-shot commands: they migrate the schema and seed reference data, then exit. |
| bootstrap.resources.limits | object | `{"memory":"256Mi"}` | Resource limits. |
| bootstrap.resources.limits.memory | string | `"256Mi"` | Maximum allowed memory usage. No CPU limit is set on purpose: a CPU limit does not protect the node the way a memory limit does, it only throttles this container. |
| bootstrap.resources.requests | object | `{"cpu":"50m","memory":"128Mi"}` | Resource requests. |
| bootstrap.resources.requests.cpu | string | `"50m"` | Minimum CPU requested. |
| bootstrap.resources.requests.memory | string | `"128Mi"` | Minimum guaranteed memory allocation. |
| bootstrap.seedAdmin | object | `{"email":"","enabled":false,"password":"","username":"admin"}` | The first administrator, created once on install and never touched again. |
| bootstrap.seedAdmin.email | string | `""` | Administrator email address. |
| bootstrap.seedAdmin.enabled | bool | `false` | Create the first administrator. Create-only: re-running changes nothing. This is the only account privilege is ever minted for, since registration confers none. Runs as an initContainer of the `api` pod, so the API never opens registration before the administrator exists (a `post-install` Job when `services.api.enabled=false`). It runs on every api pod start, so turn this off once the install has its administrator: otherwise an administrator whose email and username are both changed, or who is deleted, is recreated, and one whose old email or username a stranger then registers makes `seed-admin` fail and every new api pod stall in Init. |
| bootstrap.seedAdmin.password | string | `""` | Initial administrator password. Left empty the chart generates one and remembers it across upgrades; NOTES.txt prints the command that reads it back out of the Secret. It is created with the same `auth.passwordPepper` the API runs with, because a mismatch produces an account that can never log in. |
| bootstrap.seedAdmin.username | string | `"admin"` | Administrator username. |
| bootstrap.seedProviders | object | `{"enabled":false}` | The built-in provider presets, installed once on install. |
| bootstrap.seedProviders.enabled | bool | `false` | Install the built-in provider presets. Each can be disabled or retargeted from the admin console afterwards. |
| branding | object | `{"botUserAgent":"","copyright":{"holder":"","notice":"","year":""},"licence":{"name":"","url":""},"name":"","projectUrl":"","releasesUrl":"","tagline":"","wordmark":{"accent":"","lead":""}}` | What this deployment calls itself. The name, the wordmark, the tagline, the copyright line, the licence label and the two project links all come from here rather than from a literal in the binary, so rebranding a fork is a values change instead of a rebuild of the WASM bundle and the desktop installers. Three services read it: `api` publishes the reader-facing subset unauthenticated at `/v1/branding` — the SPA's rail, footer and document title are built from it, and it stays open on a deployment with the account gate on, because the sign-in screen draws the wordmark — and stamps the name into transactional email, the WebAuthn prompt and the TOTP issuer; `frontend` writes it into the served app shell so a tab and a link unfurl are named before the WASM bundle boots; `worker` reads `botUserAgent` alone.  Every key is optional, and every empty one is left out of the rendered configuration, so an untouched block reproduces the shipped identity exactly. This is for a deployment that is not TankoVault; a normal install fills in none of it. |
| branding.botUserAgent | string | `""` | The identifiable crawler user-agent the `worker` sends, applied to any provider still carrying the built-in default; a provider whose politeness settings name their own keep it. Never published to clients. Set it on a fork so the sites it crawls can attribute the traffic to you and reach you about it — `MyDeployment/1.0 (+https://example.org/bot)` is the shape operators expect. |
| branding.copyright | object | `{"holder":"","notice":"","year":""}` | The footer's copyright line. |
| branding.copyright.holder | string | `""` | Who holds it. Empty keeps `Tim Schönle`, which is upstream's — set it on any deployment that publishes its own footer. |
| branding.copyright.notice | string | `""` | The whole notice, verbatim, for when `© {year} {holder}` does not fit. Wins over `holder` and `year` **and** over the catalogue's translation of the line, so those two become dead configuration next to it and the chart refuses the pair. |
| branding.copyright.year | string | `""` | A year or a range (`2024–2026`). Empty resolves per response to the current year, so a deployment nobody has touched since December is not still claiming last year. Quote it: a bare `2026` is an integer to YAML and a string to the service. |
| branding.licence | object | `{"name":"","url":""}` | How the deployment's own code is licensed, as printed in the footer. This is a label the footer prints, not a licence grant: it says nothing about what you may do with the upstream code, which is governed by the licence the source ships under. |
| branding.licence.name | string | `""` | What the footer prints. Empty keeps `PolyForm Noncommercial 1.0.0`. |
| branding.licence.url | string | `""` | Absolute `http(s)` URL the label links to. Empty renders it as plain text, which is what a self-hosted deployment with nowhere to point should show rather than a dead link. |
| branding.name | string | `""` | The product name, in prose. Substituted for `{brand}` in every translated message that names it, and used as the WebAuthn relying-party name and the TOTP issuer unless `config.auth.webauthn_rp_name` / `config.auth.totp_issuer` name one. Empty keeps `TankoVault`.  Renaming this does **not** re-key existing passkeys or authenticators: the relying party is identified by `webauthn_rp_id`, and a TOTP secret already provisioned keeps the issuer it was enrolled with. Only newly enrolled credentials carry the new name. |
| branding.projectUrl | string | `""` | Absolute `http(s)` URL for the footer's source link and the desktop client's About tab. Empty keeps this project's repository. |
| branding.releasesUrl | string | `""` | Absolute `http(s)` URL where a reader downloads the native client. Advertised by the web build only. Empty keeps this project's latest release. |
| branding.tagline | string | `""` | One line under the wordmark. Empty keeps the shipped tagline, which is **translated**; setting it replaces that with this one string in every language. That is the right trade only for a deployment the shipped sentence does not describe. |
| branding.wordmark | object | `{"accent":"","lead":""}` | The two-tone lockup drawn in the SPA's rail and footer. |
| branding.wordmark.accent | string | `""` | The half drawn in the accent colour. Empty draws `lead` alone. Meaningless without `lead`, and the chart refuses that combination rather than rendering a lockup nothing reads. |
| branding.wordmark.lead | string | `""` | The half drawn in the body colour. Setting this is what opts into a two-tone lockup: left empty, a deployment that set `name` draws that name as one word, because the shipped `Tankō`/`Vault` split is a property of the shipped name and not a template to pour another one into. |
| channels | object | `{"discordWebhookUrl":"","emailTo":[],"timeoutSecs":null,"webhookUrl":""}` | Notification fan-out targets read by the `notifier` service. |
| channels.discordWebhookUrl | string | `""` | Discord webhook URL. Empty disables the channel. |
| channels.emailTo | list | `[]` | Static recipient addresses for new-chapter notifications. Empty disables the channel. |
| channels.timeoutSecs | string | `null` (unset): the key is left out and the image default applies, `10`. | Per-request timeout for channel deliveries (`channels.timeout_secs`). |
| channels.webhookUrl | string | `""` | Generic outbound webhook URL. Empty disables the channel. |
| chapterOutliers | object | `{"enabled":null,"gapFactor":null,"maxRejectedFraction":null,"minBody":null,"minGap":null,"minSample":null,"sparseFactor":null}` | Rejection of chapter numbers that sit implausibly far from a series' sequence, read by `worker`. |
| chapterOutliers.enabled | string | `null` (unset): the key is left out and the image default applies, `true`. | Whether a scan rejects anything at all (`chapter_outliers.enabled`). |
| chapterOutliers.gapFactor | string | `null` (unset): the key is left out and the image default applies, `20`. | Multiple of typical spacing past which a jump is suspicious (`chapter_outliers.gap_factor`). |
| chapterOutliers.maxRejectedFraction | string | `null` (unset): the key is left out and the image default applies, `0.25`. | Ceiling on the fraction of one listing a scan may reject (`chapter_outliers.max_rejected_fraction`). |
| chapterOutliers.minBody | string | `null` (unset): the key is left out and the image default applies, `5`. | Chapters that must survive any single scan (`chapter_outliers.min_body`). |
| chapterOutliers.minGap | string | `null` (unset): the key is left out and the image default applies, `10`. | Absolute floor on a suspicious jump, in chapter numbers (`chapter_outliers.min_gap`). |
| chapterOutliers.minSample | string | `null` (unset): the key is left out and the image default applies, `6`. | Smallest listing worth judging (`chapter_outliers.min_sample`). |
| chapterOutliers.sparseFactor | string | `null` (unset): the key is left out and the image default applies, `20`. | Multiple of typical spacing past which a trailing run is noise, not a continuation (`chapter_outliers.sparse_factor`). |
| client | object | `{"maxVersion":null,"minVersion":null,"releaseRepo":null}` | The native-client versions `api` accepts, and the repository it points clients at for releases. |
| client.maxVersion | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | The newest client version this deployment supports. Unset means the running service's own version, since client and server are released together at one version (`client.max_version`). |
| client.minVersion | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | The oldest client version this deployment supports. Unset means no floor (`client.min_version`). |
| client.releaseRepo | string | `null` (unset): the key is left out and the image default applies, `TimSchoenle/TankoVault`. | The GitHub repository, as `owner/name`, that the native client reads its releases from (`client.release_repo`). |
| cloudflare | object | `{"scriptNonce":false,"turnstile":false}` | What the frontend's Content-Security-Policy concedes to Cloudflare, one flag per product. Both default off and both belong off on a deployment that is not behind Cloudflare: each admits something the policy otherwise refuses, and an unused concession is only a weakness. Nothing else Cloudflare's bot products need is opened here — the `/cdn-cgi/challenge-platform/` scripts and their beacons are same-origin, so `script-src 'self'` and `connect-src 'self'` already cover them. These are the only two things `'self'` can never reach. |
| cloudflare.scriptNonce | bool | `false` | Send a freshly minted `'nonce-…'` in `script-src` on every response. Set this when the zone runs Bot Fight Mode, JavaScript Detections or the challenge platform: each injects an inline `<script>` at the edge, *after* the frontend has hashed the shell, so `script-src` refuses it and the detection silently never runs. Cloudflare reads the nonce out of the response header and copies it onto what it injects, so nothing is stamped into the shell and the shell's own inline scripts keep being admitted by hash. Decide this rather than setting it by default: an injected script that can already run could read the header back off a same-origin fetch and admit further inline script. It cannot forge a nonce ahead of time (128 CSPRNG bits, minted per response) and it still reaches neither `'unsafe-eval'` nor an off-origin host — but that argument rests on the shell being served `Cache-Control: no-cache`, so **do not put an edge cache in front of the shell**. A cached shell pins one nonce across every reader for the lifetime of the entry, which is `'unsafe-inline'` with extra steps. |
| cloudflare.turnstile | bool | `false` | Admit `https://challenges.cloudflare.com` in `script-src` and `frame-src`, for a Turnstile widget embedded **in** a page the frontend serves. One flag reaches both directives because Turnstile loads `api.js` and then frames the widget from that same host; admitting the script without the frame renders an empty box. A managed-challenge interstitial needs nothing here — it is a Cloudflare-served document carrying its own policy. `frame-ancestors 'none'` is untouched: this app framing the widget is the opposite direction from this app being framed. |
| commonAnnotations | object | `{}` | Annotations added to every object this chart creates. |
| commonLabels | object | `{}` | Labels added to every object this chart creates. |
| config | object | `{}` | Global TankoVault configuration, expressed exactly as the TOML tree documented in `docs/CONFIGURATION.md` (`database.max_connections`, `security.cors.allowed_origins`, ...). It is rendered to a ConfigMap and mounted as a file, never passed as environment variables, so **changing a value here reloads the running services in place instead of restarting them**. Two carve-outs from upstream: `telemetry.*` and `metrics.*` are installed process-globally and still need a restart to take effect. |
| configExtraToml | string | `""` | Verbatim TOML appended after the rendered `config` tree. The escape hatch for the shapes this chart's TOML renderer cannot express: an array of arrays, an array mixing tables and scalars, and TOML's own literal types such as a datetime. Arrays of tables render natively. |
| configReload | object | `{"configDir":"/etc/tankovault/config","rolloutOnChange":false,"secretsDir":"/etc/tankovault/secrets"}` | Where the configuration and the credential files land in the container, and whether a change to either rolls the Deployments. |
| configReload.configDir | string | `"/etc/tankovault/config"` | Directory the configuration fragments are mounted at, passed as `TANKOVAULT_CONFIG`. |
| configReload.rolloutOnChange | bool | `false` | Add `checksum/config` pod annotations so a configuration change rolls the Deployments. Off by default, and deliberately so: every TankoVault service watches the directories its configuration came from and rebuilds its runtime when the kubelet updates the mounted ConfigMap or Secret, which is strictly better than a rollout. Turn this on only if you want config changes to behave like an ordinary image bump. |
| configReload.secretsDir | string | `"/etc/tankovault/secrets"` | Directory the credential files are mounted at, passed as `TANKOVAULT_SECRETS_DIR`. |
| database | object | `{"acquireTimeoutSecs":null,"maxConnections":null}` | Connection-pool settings for every service that opens one, and for the `bootstrap` Job. The URL is a credential and travels through the Secret instead. |
| database.acquireTimeoutSecs | string | `null` (unset): the key is left out and the image default applies, `10`. | How long a caller waits for a pooled connection before failing, in seconds (`database.acquire_timeout_secs`). |
| database.maxConnections | string | `null` (unset): the key is left out and the image default applies, `16`. | Upper bound on the connection pool (`database.max_connections`). |
| defaults | object | `{"affinity":{},"automountServiceAccountToken":false,"extraEnv":[],"extraVolumeMounts":[],"extraVolumes":[],"livenessProbe":{"enabled":true,"failureThreshold":5,"httpGet":{"path":"/health","port":"http"},"periodSeconds":30,"timeoutSeconds":5},"nodeSelector":{},"podAnnotations":{},"podAntiAffinity":"soft","podLabels":{},"podSecurityContext":{"fsGroup":1001,"runAsGroup":1001,"runAsUser":1001},"podSecurityContextPreset":"restricted","priorityClassName":"","readinessProbe":{"enabled":true,"failureThreshold":3,"httpGet":{"path":"/ready","port":"http"},"periodSeconds":10,"timeoutSeconds":3},"resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}},"revisionHistoryLimit":3,"securityContext":{},"securityContextPreset":"restricted","startupProbe":{"enabled":true,"failureThreshold":30,"httpGet":{"path":"/health","port":"http"},"periodSeconds":5,"timeoutSeconds":3},"strategy":{},"terminationGracePeriodSeconds":30,"tolerations":[],"topologySpreadConstraints":[]}` | Settings shared by every TankoVault workload. Anything here can be overridden per service under `services.<name>`, which is merged over this block. |
| defaults.affinity | object | `{}` | Explicit affinity rules. Wins over `podAntiAffinity` when set. |
| defaults.automountServiceAccountToken | bool | `false` | Whether to automount the service account token. Nothing in TankoVault talks to the Kubernetes API. |
| defaults.extraEnv | list | `[]` | Extra environment variables. Use sparingly: this chart delivers configuration as files precisely so it can be reloaded, and a `TANKOVAULT_*` key supplied both here and as a mounted secret file **fails the boot** rather than resolving by precedence. |
| defaults.extraVolumeMounts | list | `[]` | Extra container volume mounts. |
| defaults.extraVolumes | list | `[]` | Extra pod volumes. |
| defaults.livenessProbe | object | `{"enabled":true,"failureThreshold":5,"httpGet":{"path":"/health","port":"http"},"periodSeconds":30,"timeoutSeconds":5}` | Liveness probe. Uses `/health`, never `/ready`: `/ready` reports on Postgres and NATS, so wiring liveness to it would turn a database blip into a fleet-wide restart storm. |
| defaults.livenessProbe.enabled | bool | `true` | Enable the liveness probe. |
| defaults.livenessProbe.failureThreshold | int | `5` | Consecutive failures before the container is restarted. |
| defaults.livenessProbe.httpGet | object | `{"path":"/health","port":"http"}` | HTTP handler for the probe. |
| defaults.livenessProbe.httpGet.path | string | `"/health"` | Liveness path. |
| defaults.livenessProbe.httpGet.port | string | `"http"` | Named container port to probe. |
| defaults.livenessProbe.periodSeconds | int | `30` | Probe interval. |
| defaults.livenessProbe.timeoutSeconds | int | `5` | Probe timeout. |
| defaults.nodeSelector | object | `{}` | Node selector for pod assignment. |
| defaults.podAnnotations | object | `{}` | Extra pod annotations. |
| defaults.podAntiAffinity | string | `"soft"` | Pod anti-affinity across nodes. `soft` prefers spreading replicas, `hard` requires it. |
| defaults.podLabels | object | `{}` | Extra pod labels. |
| defaults.podSecurityContext | object | `{"fsGroup":1001,"runAsGroup":1001,"runAsUser":1001}` | Pod security context, merged over the preset. The identity fields match the numeric nonroot user baked into every published TankoVault image (`USER 1001:1001`). |
| defaults.podSecurityContext.fsGroup | int | `1001` | Group ID applied to mounted volumes. |
| defaults.podSecurityContext.runAsGroup | int | `1001` | Primary group ID to run as. |
| defaults.podSecurityContext.runAsUser | int | `1001` | User ID to run as. |
| defaults.podSecurityContextPreset | string | `"restricted"` | Pod security context baseline. |
| defaults.priorityClassName | string | `""` | Priority class for the pods. |
| defaults.readinessProbe | object | `{"enabled":true,"failureThreshold":3,"httpGet":{"path":"/ready","port":"http"},"periodSeconds":10,"timeoutSeconds":3}` | Readiness probe. Uses `/ready`, which probes every registered dependency concurrently and returns per-dependency detail. |
| defaults.readinessProbe.enabled | bool | `true` | Enable the readiness probe. |
| defaults.readinessProbe.failureThreshold | int | `3` | Consecutive failures before the pod leaves the Service. |
| defaults.readinessProbe.httpGet | object | `{"path":"/ready","port":"http"}` | HTTP handler for the probe. |
| defaults.readinessProbe.httpGet.path | string | `"/ready"` | Readiness path. |
| defaults.readinessProbe.httpGet.port | string | `"http"` | Named container port to probe. |
| defaults.readinessProbe.periodSeconds | int | `10` | Probe interval. |
| defaults.readinessProbe.timeoutSeconds | int | `3` | Probe timeout. Upstream bounds each dependency check at 2s, so 3s leaves headroom without letting a wedged probe hang. |
| defaults.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}}` | Default resource requests and limits, overridden per service below. A service's own `resources` block is merged over this one, so it only has to state what differs. |
| defaults.resources.limits | object | `{"memory":"512Mi"}` | Resource limits. |
| defaults.resources.limits.memory | string | `"512Mi"` | Maximum allowed memory usage. No CPU limit is set on purpose: a CPU limit does not protect the node the way a memory limit does, it only throttles this container. |
| defaults.resources.requests | object | `{"cpu":"100m","memory":"256Mi"}` | Resource requests. |
| defaults.resources.requests.cpu | string | `"100m"` | Minimum CPU requested. |
| defaults.resources.requests.memory | string | `"256Mi"` | Minimum guaranteed memory allocation. |
| defaults.revisionHistoryLimit | int | `3` | Number of old ReplicaSets to retain. |
| defaults.securityContext | object | `{}` | Container security context, merged over the preset. |
| defaults.securityContextPreset | string | `"restricted"` | Container security context baseline. Safe for every service: eight of the nine images are bare `scratch` layers holding only the binary, the musl loader and a CA bundle, so there is no writable path to depend on. |
| defaults.startupProbe | object | `{"enabled":true,"failureThreshold":30,"httpGet":{"path":"/health","port":"http"},"periodSeconds":5,"timeoutSeconds":3}` | Startup probe. Hits `/health`, which deliberately checks nothing external. |
| defaults.startupProbe.enabled | bool | `true` | Enable the startup probe. |
| defaults.startupProbe.failureThreshold | int | `30` | Consecutive failures before the container is considered failed. |
| defaults.startupProbe.httpGet | object | `{"path":"/health","port":"http"}` | HTTP handler for the probe. |
| defaults.startupProbe.httpGet.path | string | `"/health"` | Liveness path. |
| defaults.startupProbe.httpGet.port | string | `"http"` | Named container port to probe. |
| defaults.startupProbe.periodSeconds | int | `5` | Probe interval. |
| defaults.startupProbe.timeoutSeconds | int | `3` | Probe timeout. |
| defaults.strategy | object | `{}` | Deployment update strategy, used by a service that does not set its own `strategy`. |
| defaults.terminationGracePeriodSeconds | int | `30` | Grace period for shutdown. Every service cancels its work loop on SIGTERM and stops between units of work. |
| defaults.tolerations | list | `[]` | Tolerations for pod assignment. |
| defaults.topologySpreadConstraints | list | `[]` | Topology spread constraints. |
| email | object | `{"baseUrl":"","envelopeFrom":null,"from":"","host":"","password":"","port":587,"security":"starttls","timeoutSecs":null,"username":""}` | Transactional email relay, shared by `api` (password reset, verification) and `notifier`. The channel is enabled only when a relay and `from` are both present; a partial configuration falls back to a no-op mailer that logs and drops. |
| email.baseUrl | string | `""` | Public base URL used to build links in outgoing mail. Left empty it is derived from the ingress. Leaving it pointed at localhost produces unusable links in real emails. |
| email.envelopeFrom | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | SMTP envelope sender (`MAIL FROM`), which can differ from the visible [`Self::from`] header (`email.envelope_from`). |
| email.from | string | `""` | `From` header, e.g. `TankoVault <no-reply@example.com>`. Required for any mail to be sent. |
| email.host | string | `""` | SMTP host. Empty disables outbound email entirely. |
| email.password | string | `""` | SMTP password. |
| email.port | int | `587` | SMTP port. |
| email.security | string | `"starttls"` | Transport security for the relay connection. |
| email.timeoutSecs | string | `null` (unset): the key is left out and the image default applies, `0`. | Per-message send timeout, in seconds (`email.timeout_secs`). |
| email.username | string | `""` | SMTP username. |
| existingSecret | string | `""` | Name of an existing Secret holding the credentials, instead of having the chart render one from the values above. When set it takes precedence and no credential value is written into the Helm release. Its keys are the configuration paths with `__` for nesting and no dots — `auth__password_pepper`, `auth__mfa_encryption_key`, `auth__token_signing_key` (unless `auth.signingKeyPath` is set), `auth__dpop_nonce_key`, `auth__dpop_nonce_previous_key` (during a nonce-key rotation only), `auth__refresh_token_key` and `auth__refresh_token_previous_key` (both optional), `anilist__client_id`, `anilist__client_secret`, `anilist__token_encryption_key`, `email__username`, `email__password`, `channels__discord_webhook_url`, `channels__webhook_url`, `database__url`, `redis__url`, `nats__url`. Only the keys a given service reads are projected into it. `nats__url` is the broker URL the chart would otherwise derive from `externalNats.url`, and is not needed under `externalNats.perServiceSecret`. With the bundled NATS and `nats.auth.enabled` (the default) it is replaced by one user per service: `nats__password__<user>` for the broker and `nats__url__<user>` (`nats://<user>:<password>@<fullname>-nats:4222`, the bundled NATS Service) for the service, for each of `api`, `control_plane`, `worker`, `notifier` and `privacy` (the user names themselves are `api`, `control-plane`, `worker`, `notifier`, `privacy`); each password must start with a letter and be alphanumeric (see `nats.auth.passwords`). TankoVault v12 adds `privacy__kek__keys__<id>` for every id in `privacy.kek.keys` (read by `api` and `privacy`), `privacy__ledger_key`, and, with `privacy.database.dedicatedRole` and no `privacy.database.url`/`existingSecret`, `privacy__database__url` (`postgres://tankovault_privacy:<password>@<host>:5432/<db>`) and `privacy__database__password`; with `privacy.blob.backend: s3` also `privacy__blob__access_key_id` and `privacy__blob__secret_access_key`. Under `internal.identity=token` add `internal__tokens__api` and `internal__tokens__worker`: those two are keyed by caller rather than by configuration path, because one token is read as `internal.caller.token` by the caller and as `internal.peers.<caller>.token` by each of its callees, and the projection maps the key onto whichever path the reading pod needs. Under `mtls` no internal credential is needed at all. |
| externalDatabase | object | `{"existingSecret":"","url":"","urlKey":"database__url"}` | Point TankoVault at a PostgreSQL you already run. Used whenever `postgresql.enabled` is false, and the only supported production topology. |
| externalDatabase.existingSecret | string | `""` | Name of an existing Secret holding the connection URL. |
| externalDatabase.url | string | `""` | Connection URL, e.g. `postgres://user:password@host:5432/tankovault`. Rendered into the chart's Secret; prefer `existingSecret` so it never enters the Helm release. |
| externalDatabase.urlKey | string | `"database__url"` | Key within that Secret. |
| externalNats | object | `{"perServiceSecret":"","url":""}` | Point TankoVault at a NATS you already run. Used whenever `nats.enabled` is false. |
| externalNats.perServiceSecret | string | `""` | Name of an existing Secret holding one NATS URL per service, keyed by service slug (`api`, `control-plane`, `worker`, `notifier`), for an external broker; the bundled NATS generates its own (`nats.auth`). Each pod projects its own key as `nats__url`, which replaces the derived URL entirely. This is how per-service NATS **accounts** are delivered — the thing that stops `notifier` publishing scan tasks — since the credential belongs in the URL and so cannot live in the ConfigMap. Note that the accounts themselves are NATS server configuration: the services present what you give them here, and cannot assert what a broker does not enforce. |
| externalNats.url | string | `""` | Connection URL, e.g. `nats://host:4222`. Required by control-plane, worker and notifier; optional on the API, where its absence only degrades the live notification stream. Under `internal.identity=mtls` the services present their client certificate to the broker and require TLS on that connection, so it must be a TLS-enabled NATS. |
| externalRedis | object | `{"existingSecret":"","url":"","urlKey":"redis__url"}` | Point TankoVault at a Redis-compatible server you already run. Used whenever `valkey.enabled` is false. |
| externalRedis.existingSecret | string | `""` | Name of an existing Secret holding the connection URL. |
| externalRedis.url | string | `""` | Connection URL, e.g. `redis://host:6379`. Empty leaves Redis unconfigured, which is supported: the rate limiter and scheduler both degrade rather than fail. |
| externalRedis.urlKey | string | `"redis__url"` | Key within that Secret. |
| externalTrawl | object | `{"url":""}` | Point the challenge solver at a TRAWL you already run. |
| externalTrawl.url | string | `""` | Endpoint URL, e.g. `http://trawl:8191`. |
| features | object | `{"refreshSecs":null}` | How often services re-read the feature flags. |
| features.refreshSecs | string | `null` (unset): the key is left out and the image default applies, `15`. | Seconds between refreshes of a service's cached flag snapshot. It is how long a change takes to reach the other replicas; the replica that served the change applies it at once (`features.refresh_secs`). |
| frontend | object | `{"connectTimeoutSecs":null,"hstsMaxAgeSecs":null,"maxBodyBytes":null,"noticesJsonPath":null,"noticesPath":null,"staticDir":null}` | Settings for the `frontend` service's own HTTP server and static assets. |
| frontend.connectTimeoutSecs | string | `null` (unset): the key is left out and the image default applies, `10`. | Connection-establishment timeout for the upstream, not a whole-request timeout, since an SSE stream stays open indefinitely (`frontend.connect_timeout_secs`). |
| frontend.hstsMaxAgeSecs | string | `null` (unset): the key is left out and the image default applies, `63072000`. | `max-age` of the `Strict-Transport-Security` header the frontend sends on every response, in seconds; `0` sends none. No `includeSubDomains`. Set `0` when the Ingress or Gateway in front already adds the header, so it is not sent twice (`frontend.hsts_max_age_secs`). |
| frontend.maxBodyBytes | string | `null` (unset): the key is left out and the image default applies, `10485760`. | Largest request body accepted on this hop (`frontend.max_body_bytes`). |
| frontend.noticesJsonPath | string | `null` (unset): the key is left out and the image default applies, `/THIRD-PARTY-NOTICES.json`. | The same notices as the structured inventory the `/licenses` screen renders, served at `/third-party-notices.json` (`frontend.notices_json_path`). |
| frontend.noticesPath | string | `null` (unset): the key is left out and the image default applies, `/THIRD-PARTY-NOTICES`. | The generated third-party licence notices, served at `/third-party-notices` (`frontend.notices_path`). |
| frontend.staticDir | string | `null` (unset): the key is left out and the image default applies, `/srv/www`. | Directory the built SPA bundle is served from. Baked into the image at `/srv/www` (`frontend.static_dir`). |
| fullnameOverride | string | `""` | Override the fully qualified release name. |
| gateway | object | `{"addresses":[],"allowedRoutes":{},"annotations":{},"api":{"annotations":{},"enabled":false,"filters":[],"host":"","timeouts":{}},"create":false,"enabled":false,"filters":[],"gatewayClassName":"","host":"","httpPort":80,"httpsPort":443,"httpsRedirect":{"enabled":false,"sectionName":"","statusCode":301},"infrastructure":{},"listeners":[],"parentRefs":[],"path":"/","timeouts":{},"tls":{"certificateRefs":[],"enabled":false,"mode":"Terminate","options":{}},"url":""}` | Gateway API exposure, the successor to `ingress` and an independent switch from it: a cluster migrating from an Ingress controller to a Gateway implementation runs both for a while.  What it publishes is the same thing `ingress` does and for the same reason — the frontend serves the SPA and reverse-proxies `/v1/*` to the API, so one origin covers the whole application. Only the mechanism differs: the `Gateway` (its listeners, its address, its certificates) belongs to the cluster operator, and this chart owns the `HTTPRoute` that attaches to it. |
| gateway.addresses | list | `[]` | Addresses requested for the created Gateway, e.g. a fixed `IPAddress`. |
| gateway.allowedRoutes | object | `{}` | Which routes may attach to the created Gateway's listeners. Defaults to `Same`. |
| gateway.annotations | object | `{}` | Annotations for the HTTPRoute. |
| gateway.api | object | `{"annotations":{},"enabled":false,"filters":[],"host":"","timeouts":{}}` | A second route publishing the API on its own hostname, for split-origin clients. Enabling it means the browser origin no longer matches the API origin, so CORS, `auth.webauthn_origin` and cookie `SameSite` all have to be set consistently or logins break in ways that only appear at runtime. |
| gateway.api.annotations | object | `{}` | Annotations for the API HTTPRoute. |
| gateway.api.enabled | bool | `false` | Create the API HTTPRoute. |
| gateway.api.filters | list | `[]` | Filters applied to the API route. |
| gateway.api.host | string | `""` | Hostname the API is served on. |
| gateway.api.timeouts | object | `{}` | Timeouts for the API route. |
| gateway.create | bool | `false` | Also create the Gateway itself, for an install with no cluster-wide one to attach to. A route that names no parent attaches to it automatically. |
| gateway.enabled | bool | `false` | Create an HTTPRoute for the frontend. Requires the `gateway.networking.k8s.io` CRDs; the render fails loudly rather than silently dropping the route when they are absent. |
| gateway.filters | list | `[]` | Filters applied to the frontend route: `RequestHeaderModifier`, `ResponseHeaderModifier`, `RequestRedirect`, `URLRewrite`, `RequestMirror`, `ExtensionRef`. This is where an Ingress controller's annotations end up, as typed fields. |
| gateway.gatewayClassName | string | `""` | GatewayClass that programs the created Gateway, e.g. `cilium`, `istio`, `envoy-gateway`. Required by `create`; a Gateway without one is never reconciled. |
| gateway.host | string | `""` | Hostname the application is served on. |
| gateway.httpPort | int | `80` | Port for the derived HTTP listener. |
| gateway.httpsPort | int | `443` | Port for the derived HTTPS listener. |
| gateway.httpsRedirect | object | `{"enabled":false,"sectionName":"","statusCode":301}` | A second route that redirects plaintext traffic to HTTPS. Under Ingress this was a controller-specific annotation; Gateway API expresses it as a typed `RequestRedirect` filter, which means it has to be a real object. |
| gateway.httpsRedirect.enabled | bool | `false` | Create the redirect route. |
| gateway.httpsRedirect.sectionName | string | `""` | Listener to bind the redirect to. Must be the plaintext one: attached to every listener the redirect would also apply to the HTTPS listener and loop forever. Defaults to `http`, the name of the listener `create` renders. |
| gateway.httpsRedirect.statusCode | int | `301` | Redirect status code. `301` or `302`. |
| gateway.infrastructure | object | `{}` | `infrastructure.labels` / `infrastructure.annotations` for the created Gateway, passed through to the load balancer the implementation provisions. Where Cilium's LB-IPAM annotations go. |
| gateway.listeners | list | `[]` | Listeners for the created Gateway, replacing the derived `http`/`https` pair entirely. |
| gateway.parentRefs | list | `[]` | Gateways the routes attach to. Each entry takes `name` and optionally `namespace`, `sectionName`, `port`, `group` and `kind`. Required unless `create` is set: a route with no parent is accepted by the API server and then never programmed by any listener. |
| gateway.path | string | `"/"` | Path prefix the route matches. |
| gateway.timeouts | object | `{}` | Timeouts for the frontend route: `request` and `backendRequest`, as Go durations.  Leave `request` unset or generous if the SPA holds the `/v1/events` SSE stream open through this route — a request timeout cuts a long-lived stream at the Gateway, and the symptom is a UI that quietly stops updating rather than an error anybody sees. |
| gateway.tls | object | `{"certificateRefs":[],"enabled":false,"mode":"Terminate","options":{}}` | TLS for the route's hostname. |
| gateway.tls.certificateRefs | list | `[]` | Secrets holding the certificate for the created Gateway's listener. Required by `Terminate`: unlike an Ingress there is no convention by which one is looked up from the hostname. Ignored without `create` — otherwise the certificate is the Gateway owner's. |
| gateway.tls.enabled | bool | `false` | The hostname is served over HTTPS. Two effects: it adds the HTTPS listener when `create` is set, and it is what the derived external URL takes its scheme from — so set it even when the Gateway is somebody else's and it is their listener terminating TLS. Note the refresh cookie is always `Secure`, so sessions are lost over plain HTTP on any host other than `localhost`. |
| gateway.tls.mode | string | `"Terminate"` | TLS mode for the created Gateway's listener. |
| gateway.tls.options | object | `{}` | Implementation-specific TLS options for the created Gateway's listener. |
| gateway.url | string | `""` | Override the derived external URL used for `anilist.redirect_uri`, `email.base_url` and `auth.webauthn_origin`. Takes precedence over `ingress.url`. Set this when TLS terminates on a proxy in front of the Gateway. |
| image | object | `{"pullPolicy":"","registry":""}` | Registry and pull policy shared by every image this chart runs. The repository and the tag are per component, under `services.<name>.image` and the bundled datastores. |
| image.pullPolicy | string | `""` | Image pull policy. Empty derives it from the tag: pinned digests and versions get `IfNotPresent`, `latest` gets `Always`. |
| image.registry | string | `""` | Registry host shared by every TankoVault image. Empty means Docker Hub. |
| imagePullSecrets | list | `[]` | Image pull secrets for private registries. |
| ingress | object | `{"annotations":{},"api":{"annotations":{},"enabled":false,"host":""},"className":"","enabled":false,"host":"","path":"/","pathType":"Prefix","tls":{"enabled":false,"secretName":""},"url":""}` | Ingress. Only the frontend is exposed by default; it serves the SPA and proxies `/v1/*` to the API, so one origin covers the whole application and same-origin cookies, SSE and passkey origins all line up without extra configuration. |
| ingress.annotations | object | `{}` | Extra Ingress annotations. |
| ingress.api | object | `{"annotations":{},"enabled":false,"host":""}` | A second Ingress publishing the API on its own hostname, for split-origin clients. Enabling it means the browser origin no longer matches the API origin, so CORS, `auth.webauthn_origin` and cookie `SameSite` all have to be set consistently or logins break in ways that only appear at runtime. |
| ingress.api.annotations | object | `{}` | Extra Ingress annotations. |
| ingress.api.enabled | bool | `false` | Create the API Ingress. |
| ingress.api.host | string | `""` | Hostname the API is served on. |
| ingress.className | string | `""` | IngressClass name. |
| ingress.enabled | bool | `false` | Create an Ingress for the frontend. |
| ingress.host | string | `""` | Hostname the application is served on. |
| ingress.path | string | `"/"` | Path prefix. |
| ingress.pathType | string | `"Prefix"` | Path type. |
| ingress.tls | object | `{"enabled":false,"secretName":""}` | TLS on the primary Ingress. |
| ingress.tls.enabled | bool | `false` | Terminate TLS. Note the refresh cookie is always `Secure`, so sessions are lost over plain HTTP on any host other than `localhost`. |
| ingress.tls.secretName | string | `""` | Name of the TLS Secret. Defaults to `<fullname>-tls` when empty. |
| ingress.url | string | `""` | Override the derived external URL used for `anilist.redirect_uri`, `email.base_url` and `auth.webauthn_origin`. Set this when TLS terminates on a proxy in front of the ingress. |
| internal | object | `{"identity":"mtls","tls":{"ca":{"bundle":{"create":false,"namespaceSelector":{},"sources":[]},"key":"ca.crt","name":"tankovault-ca","source":"certificateSecret"},"caDir":"/etc/tankovault/tls-ca","certDir":"/etc/tankovault/tls","certManager":{"duration":"2160h","issuerRef":{"group":"cert-manager.io","kind":"ClusterIssuer","name":""},"privateKey":{"algorithm":"ECDSA","rotationPolicy":"Always","size":256},"renewBefore":"360h"},"existingSecrets":{"api":"","challengeSolver":"","controlPlane":"","notifier":"","privacy":"","render":"","sync":"","worker":""},"probePort":9091,"sans":{},"source":"certManager"},"token":"","tokens":{"api":"","worker":""}}` | How the services identify each other on their privileged internal routes. Authorisation is the same either way — every callee carries a compiled-in table of which callers may reach which routes — so this chooses only how a caller proves who it is, and the two modes are otherwise indistinguishable. |
| internal.identity | string | `"mtls"` | Identification mode. `mtls` identifies a caller by the DNS SAN on its verified client certificate; it is the default, it needs no credential in the release at all, and the certificates can come either from cert-manager or from Secrets you already have. `token` gives each caller its own secret, presented in `X-Internal-Token`, and is the mode for clusters with no PKI to hand. |
| internal.tls | object | `{"ca":{"bundle":{"create":false,"namespaceSelector":{},"sources":[]},"key":"ca.crt","name":"tankovault-ca","source":"certificateSecret"},"caDir":"/etc/tankovault/tls-ca","certDir":"/etc/tankovault/tls","certManager":{"duration":"2160h","issuerRef":{"group":"cert-manager.io","kind":"ClusterIssuer","name":""},"privateKey":{"algorithm":"ECDSA","rotationPolicy":"Always","size":256},"renewBefore":"360h"},"existingSecrets":{"api":"","challengeSolver":"","controlPlane":"","notifier":"","privacy":"","render":"","sync":"","worker":""},"probePort":9091,"sans":{},"source":"certManager"}` | Certificate material for `identity: mtls`. Ignored entirely under `token`. |
| internal.tls.ca | object | `{"bundle":{"create":false,"namespaceSelector":{},"sources":[]},"key":"ca.crt","name":"tankovault-ca","source":"certificateSecret"}` | Where the CA every service verifies its peers against comes from. |
| internal.tls.ca.bundle | object | `{"create":false,"namespaceSelector":{},"sources":[]}` | The trust-manager `Bundle` that produces the ConfigMap, rendered as part of this release. Only meaningful with `source: configMap`. |
| internal.tls.ca.bundle.create | bool | `false` | Render the `Bundle`. Off by default because a Bundle is cluster-scoped: two releases creating the same name would be two objects overwriting each other. Leave it off and point `ca.name` at the ConfigMap your existing cluster-wide Bundle already writes here. |
| internal.tls.ca.bundle.namespaceSelector | object | `{}` | Label selector for the namespaces the Bundle writes into. Empty confines it to this release's namespace; a Bundle with no selector at all would write a ConfigMap into every namespace in the cluster. |
| internal.tls.ca.bundle.sources | list | `[]` | trust-manager `spec.sources`, verbatim. Required when `create` is set, because nothing in an issuer reference says where the CA certificate lives — a `ClusterIssuer` names a Secret in cert-manager's namespace, not in this one. For a CA issuer that is usually `[{secret: {name: internal-ca, key: ca.crt}}]`. |
| internal.tls.ca.key | string | `"ca.crt"` | Key holding the PEM bundle, in whichever object `source` selects. |
| internal.tls.ca.name | string | `"tankovault-ca"` | Name of the ConfigMap or Secret holding the bundle. Required unless `source` is `certificateSecret`, which reads the keypair Secret the service already mounts. With `bundle.create` this is also the name of the trust-manager `Bundle`. |
| internal.tls.ca.source | string | `"certificateSecret"` | CA source. `certificateSecret` reads it from the `ca.crt` key of the same Secret that holds the keypair — the default, because it needs no second object, no second volume and no trust-manager: cert-manager writes that key for a CA issuer, and the `kubernetes.io/tls` + `ca.crt` layout is what most PKIs produce anyway. `configMap` reads a ConfigMap, which is what a trust-manager `Bundle` writes and the more robust setup: one bundle for the cluster, rotatable independently of any single certificate, and the only option when your issuer does not populate `ca.crt`. `secret` reads a Secret, for a PKI that ships its root that way. |
| internal.tls.caDir | string | `"/etc/tankovault/tls-ca"` | Directory the CA bundle is mounted at, when it comes from an object of its own. Kept apart from `certDir` because the two are then written by different controllers — a cert-manager Secret and a trust-manager ConfigMap — and a volume can only carry one. |
| internal.tls.certDir | string | `"/etc/tankovault/tls"` | Directory the keypair is mounted at, as `tls.crt` and `tls.key`. With `ca.source: certificateSecret` the bundle is read from this directory too. |
| internal.tls.certManager | object | `{"duration":"2160h","issuerRef":{"group":"cert-manager.io","kind":"ClusterIssuer","name":""},"privateKey":{"algorithm":"ECDSA","rotationPolicy":"Always","size":256},"renewBefore":"360h"}` | Settings for `source: certManager`. Ignored under `existingSecrets`. |
| internal.tls.certManager.duration | string | `"2160h"` | Requested certificate lifetime. |
| internal.tls.certManager.issuerRef | object | `{"group":"cert-manager.io","kind":"ClusterIssuer","name":""}` | The cert-manager issuer that signs each service's certificate. It has to be one whose CA every service can also verify against, so a public ACME issuer is the wrong shape here — a CA `Issuer` or `ClusterIssuer`, or a Vault/Venafi issuer, is what this expects. |
| internal.tls.certManager.issuerRef.group | string | `"cert-manager.io"` | API group of the issuer resource. |
| internal.tls.certManager.issuerRef.kind | string | `"ClusterIssuer"` | Issuer kind. |
| internal.tls.certManager.issuerRef.name | string | `""` | Issuer name. Required under `source: certManager`; there is no default to fall back on. |
| internal.tls.certManager.privateKey | object | `{"algorithm":"ECDSA","rotationPolicy":"Always","size":256}` | Private key policy, passed to the Certificate verbatim. `rotationPolicy: Always` issues a fresh key on every renewal rather than re-signing the old one. |
| internal.tls.certManager.privateKey.algorithm | string | `"ECDSA"` | Key algorithm. |
| internal.tls.certManager.privateKey.rotationPolicy | string | `"Always"` | Whether a renewal also rotates the private key. |
| internal.tls.certManager.privateKey.size | int | `256` | Key size, in the units the algorithm uses. |
| internal.tls.certManager.renewBefore | string | `"360h"` | How far ahead of expiry cert-manager renews. Renewal needs no rollout: the services re-read the files every 30 seconds and swap the credential without dropping connections, which is why no `checksum/` annotation names these Secrets. |
| internal.tls.existingSecrets | object | `{"api":"","challengeSolver":"","controlPlane":"","notifier":"","privacy":"","render":"","sync":"","worker":""}` | Secrets holding each service's keypair, for `source: existingSecrets`, keyed by service. Every enabled service but the `frontend` needs one — including `notifier` and `privacy`, which present theirs to NATS — and the chart refuses to render while any is missing rather than producing a pod that waits forever on a volume.  Each must be a `kubernetes.io/tls`-shaped Secret (`tls.crt`, `tls.key`), and **no two services may share one**: a service is identified by the SANs on the certificate it presents, so a shared Secret would let either of them speak as the other. Each certificate has to be valid for the Service name its peers dial it at — `<release>-tankovault-<slug>` — and, if it also carries the name under `sans`, for that. |
| internal.tls.probePort | int | `9091` | Container port carrying `/health` and `/ready` in **plaintext**, beside the mutually authenticated listener. A kubelet probe presents no client certificate, so on the mTLS port its plain `GET /health` is answered with a TLS alert and every replica is killed by its own startup probe — the chart therefore opens this port and points the three probes at it on every service that serves the mTLS listener (`control-plane`, `worker`, `sync`, `challenge-solver`, `render`). `api` and `notifier` hold a certificate but serve no mTLS listener, and their probes are untouched.  It carries the two probes and nothing else: the scrape stays on `metrics.port`, so a deployment that deliberately merged the scrape onto an authenticated port keeps it there. The port is opened on the container only and not published on the Service — the kubelet reaches the pod directly.  There is no off switch: upstream drops the listener only for a literal `null`, which this chart's TOML renderer cannot express, and turning it off would break the probes the chart writes. Ignored entirely under `identity: token`, where the probes answer on the request port like everywhere else. |
| internal.tls.sans | object | `{}` | The DNS name each service is identified by, keyed by service, overriding the derived `<release>-tankovault-<slug>.<namespace>.svc`. This is the name written into every peer's configuration and, under `source: certManager`, requested on the certificate too — the two halves always agree because one value sets both.  For an external PKI that issues names of its own (`api.tankovault.internal`), name them here. The verifier checks the configured name against *every* DNS SAN on the presented certificate rather than only the first, so a certificate carrying both the in-cluster name and yours satisfies both this and the hostname check on the dialed address. |
| internal.tls.source | string | `"certManager"` | Where each service's keypair comes from. `certManager` has this chart issue one `Certificate` per service and is the recommended path by some distance: cert-manager renews and rotates on its own, so nothing here expires unattended, and the SANs cannot drift from what the peer configuration expects because the same template writes both. `existingSecrets` takes Secrets you produced some other way — an external PKI, a Vault Agent sidecar, SPIRE, or a certificate issued by hand — and creates no `Certificate` at all. In that mode renewal is yours to arrange, and a certificate that expires stops every privileged call in the release. |
| internal.token | string | `""` | **Removed in chart 4.0.0.** The single shared token that used to open every privileged route on every service. Upstream refuses it at boot in every profile with no dual-accept window, so this chart fails the render with the migration path rather than letting a release carry it into a fleet-wide crash loop. Use `internal.identity` with `internal.tls` or `internal.tokens`. |
| internal.tokens | object | `{"api":"","worker":""}` | Per-caller tokens for `identity: token`, keyed by caller name. Exactly two services make privileged calls — `api` and `worker` — so exactly two tokens exist, and each callee receives only the tokens of the callers it accepts: holding `worker`'s opens the routes `worker` may call and nothing else. Left empty the chart generates each one and remembers it across upgrades, which is the recommended setting; set one explicitly (minimum 32 characters, e.g. `openssl rand -hex 32`) only if it has to be known outside the release. Ignored under `mtls`, and the chart refuses to render rather than leave a value here meaning nothing. |
| kubeVersionOverride | string | `""` | Override the detected Kubernetes version used for API version selection. |
| legal | object | `{"defaultLocale":null,"documents":null}` | Operator-published legal documents, served unauthenticated by the API at `/v1/legal` and `/v1/legal/{slug}`; the frontend's footer builds its Legal column from that index. Upstream ships none of these on purpose — every deployment is a different operator under different law, and an imprint is a statutory requirement in some jurisdictions and meaningless in others. With no documents the index is empty and the footer publishes no Legal column at all, rather than links that 404. |
| legal.defaultLocale | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Locale served when neither the request nor its `Accept-Language` header matches a published one, for example `en`. Without it, the first published locale in alphabetical order is served (`legal.default_locale`). |
| legal.documents | string | `null` (unset): the key is left out and the image default applies, `{ }`. | The published documents, keyed by the slug their URL uses. A slug is lowercase letters, digits, `_` and `-`, at most 64 characters, and starts with a letter or a digit (`legal.documents`).  Each document carries exactly one of `body` and `url`, and the chart refuses a document that sets both or neither:  - `body`: the Markdown text per locale. The chart writes it into a ConfigMap and projects each   text into the API pod's secrets directory rather than into `config.toml`, so an edit is   picked up without a restart and does not move `checksum/config`. A new document or locale   is a new file, which the service only watches from its next start. - `url`: an absolute `http(s)` link to a document hosted elsewhere.  `title` is a display name per locale, `updated` a free-form line shown verbatim, and `order` the position in the index, lowest first.  <details><summary>Example</summary>  ```yaml legal:   defaultLocale: en   documents:     terms:       order: 1       updated: "2026-08-04"       title:         en: Terms of Service         de: Nutzungsbedingungen       body:         en: |           # Terms of Service           ...         de: |           # Nutzungsbedingungen           ...     imprint:       title:         de: Impressum       url: https://example.org/impressum ```  </details> |
| matching | object | `{"autoMerge":null,"blockAutoMergeOnAuthorConflict":null,"blockAutoMergeOnNumericConflict":null,"blockAutoMergeOnTypeConflict":null,"blockAutoMergeOnYearConflict":null,"candidateLimit":null,"high":null,"low":null,"model":null}` | Duplicate-series matching: the score thresholds and the conflicts that block an automatic merge. |
| matching.autoMerge | string | `null` (unset): the key is left out and the image default applies, `0.97`. | At or above this score, and only when a primary identity rule fired, the duplicate sweep may merge two existing series without an operator. A corroborated alias is eligible from [`Self::low`] up, whatever this is set to, because its corroboration, not its score, is the evidence. Either way an edition conflict, or a numeric conflict with its guard enabled, reports the pair distinct, and an external-id or live-timing veto or any other enabled merge guard holds it for review. [`Self::high`] files an incoming source; this deletes a series that already exists. `tankovault_matcher::adjudicate` defines the identity rules, vetoes and guards (`matching.auto_merge`). |
| matching.blockAutoMergeOnAuthorConflict | string | `null` (unset): the key is left out and the image default applies, `true`. | Both series name authors and share none: a remake, a spin-off, or an unrelated work with the same title. Off costs nothing on a catalogue whose providers rarely publish credits, because the signal cannot fire without credits on both sides (`matching.block_auto_merge_on_author_conflict`). |
| matching.blockAutoMergeOnNumericConflict | string | `null` (unset): the key is left out and the image default applies, `true`. | Titles carrying different numbers (`Overlord` against `Overlord 2`) are reported as distinct works. Switching this off makes a sequel merge-eligible on title similarity alone, and no other rule tells a sequel from its predecessor (`matching.block_auto_merge_on_numeric_conflict`). |
| matching.blockAutoMergeOnTypeConflict | string | `null` (unset): the key is left out and the image default applies, `true`. | Both series declare a medium and they disagree (manga against manhwa). Worth switching off on a deployment whose providers guess the medium from the site they scraped it from (`matching.block_auto_merge_on_type_conflict`). |
| matching.blockAutoMergeOnYearConflict | string | `null` (unset): the key is left out and the image default applies, `true`. | Release years three or more years apart, as with re-serialisations and remakes that share an exact title. The year never moves a score, so this guard is the only way it holds a pair back (`matching.block_auto_merge_on_year_conflict`). |
| matching.candidateLimit | string | `null` (unset): the key is left out and the image default applies, `10`. | How many trigram candidates to score per query title. A higher value widens the index scan (`matching.candidate_limit`). |
| matching.high | string | `null` (unset): the key is left out and the image default applies, `0.85`. | At or above this score, and only when the incoming title is the series' own title under an identity rule, the worker attaches to the existing series outright. External sync maps a remote entry on the score alone (`matching.high`). |
| matching.low | string | `null` (unset): the key is left out and the image default applies, `0.6`. | At or above this score, a title that did not attach creates the series and flags the pair for operator review (`matching.low`). |
| matching.model | string | `null` (unset): the key is left out and the image default applies, `v2`. | Which scorer the duplicate sweep acts on. `shadow` keeps `v1` in charge and records what `v2` would have decided for every pair where the two differ, for the shadow diff report (`matching.model`). |
| metadata | object | `{"enrichBatch":null,"enrichEnabled":null,"enrichIntervalSecs":null,"enrichMaxSeries":null,"priority":{"contentType":null,"cover":null,"default":null,"description":null,"releaseYear":null,"status":null,"title":null},"tags":{"adultTags":null,"blocklist":null,"useDefaults":null}}` | Metadata enrichment (`sync`) and the per-field source priority and tag filtering (`sync`, `worker`, `api`). |
| metadata.enrichBatch | string | `null` (unset): the key is left out and the image default applies, `200`. | Series fetched per DB page during a sweep (`metadata.enrich_batch`). |
| metadata.enrichEnabled | string | `null` (unset): the key is left out and the image default applies, `true`. | Whether the background enrichment worker runs. On by default (`metadata.enrich_enabled`). |
| metadata.enrichIntervalSecs | string | `null` (unset): the key is left out and the image default applies, `3600`. | Seconds between enrichment sweeps (`metadata.enrich_interval_secs`). |
| metadata.enrichMaxSeries | string | `null` (unset): the key is left out and the image default applies, `2000`. | Upper bound on series processed per sweep (paces `AniList`'s rate limit) (`metadata.enrich_max_series`). |
| metadata.priority | object | `{"contentType":null,"cover":null,"default":null,"description":null,"releaseYear":null,"status":null,"title":null}` | Source order per metadata field: the first source with a value wins. |
| metadata.priority.contentType | string | `null` (unset): the key is left out and the image default applies, `[anilist, adapter]`. | Priority order for the medium/origin classification (`metadata.priority.content_type`). |
| metadata.priority.cover | string | `null` (unset): the key is left out and the image default applies, `[anilist, adapter]`. | Priority order for the cover image URL (`metadata.priority.cover`). |
| metadata.priority.default | string | `null` (unset): the key is left out and the image default applies, `[anilist, adapter]`. | Fallback order for any field whose list was explicitly emptied (`metadata.priority.default`). |
| metadata.priority.description | string | `null` (unset): the key is left out and the image default applies, `[anilist, adapter]`. | Priority order for the long-form series description (`metadata.priority.description`). |
| metadata.priority.releaseYear | string | `null` (unset): the key is left out and the image default applies, `[anilist, adapter]`. | Priority order for the year of first publication (`metadata.priority.release_year`). |
| metadata.priority.status | string | `null` (unset): the key is left out and the image default applies, `[anilist, adapter]`. | Priority order for the publication status (`metadata.priority.status`). |
| metadata.priority.title | string | `null` (unset): the key is left out and the image default applies, `[anilist, adapter]`. | Priority order for the canonical/display title (`metadata.priority.title`). |
| metadata.tags | object | `{"adultTags":null,"blocklist":null,"useDefaults":null}` | Which tags are kept, and which are treated as adult content. |
| metadata.tags.adultTags | string | `null` (unset): the key is left out and the image default applies, `[]`. | Additional genre chips that classify a series as adult, matched on their slug (`metadata.tags.adult_tags`). |
| metadata.tags.blocklist | string | `null` (unset): the key is left out and the image default applies, `[]`. | Additional refused terms, matched on their slug: `N/A`, `n/a` and `n-a` are one entry (`metadata.tags.blocklist`). |
| metadata.tags.useDefaults | string | `null` (unset): the key is left out and the image default applies, `true`. | Whether the shipped [`tankovault_domain::DEFAULT_BLOCKED_TERMS`] apply (`metadata.tags.use_defaults`). |
| metrics | object | `{"dashboard":{"enabled":false,"folder":"","grafanaOperator":{"allowCrossNamespaceImport":true,"enabled":false,"folder":"","instanceSelector":{"matchLabels":{"dashboards":"grafana"}},"resyncPeriod":"5m"},"label":"grafana_dashboard","labelValue":"1","namespace":""},"enabled":true,"httpRequests":null,"natsExporter":{"enabled":false,"image":{"repository":"natsio/prometheus-nats-exporter","tag":"0.20.3@sha256:4b8ddc1c86fec360b5cd3d5e1fbc6fb52bdafd5805bba3901cc52926538af255"},"resources":{"limits":{"memory":"64Mi"},"requests":{"cpu":"10m","memory":"32Mi"}},"url":""},"port":9090,"prometheusRule":{"additionalRuleGroups":[],"additionalRuleLabels":{},"disabledAlerts":[],"disabledGroups":[],"enabled":false,"forOverrides":{},"labels":{},"namespace":"","scope":"namespace","severityOverrides":{},"thresholds":{}},"route":null,"serviceMonitor":{"enabled":false,"interval":"15s","labels":{},"scrapeTimeout":"10s"}}` | Prometheus integration. Every service serves a scrape on an isolated port, outside the request-facing listener and outside its own HTTP metrics middleware. |
| metrics.dashboard | object | `{"enabled":false,"folder":"","grafanaOperator":{"allowCrossNamespaceImport":true,"enabled":false,"folder":"","instanceSelector":{"matchLabels":{"dashboards":"grafana"}},"resyncPeriod":"5m"},"label":"grafana_dashboard","labelValue":"1","namespace":""}` | Grafana dashboard delivery, through a labelled ConfigMap and optionally through grafana-operator. |
| metrics.dashboard.enabled | bool | `false` | Create a ConfigMap holding the upstream Grafana overview dashboard. |
| metrics.dashboard.folder | string | `""` | Grafana folder to file the dashboards under, for both delivery mechanisms: the sidecar reads it from a `grafana_folder` annotation on the ConfigMap and the operator from a field on its own resource. Empty leaves each to its default. |
| metrics.dashboard.grafanaOperator | object | `{"allowCrossNamespaceImport":true,"enabled":false,"folder":"","instanceSelector":{"matchLabels":{"dashboards":"grafana"}},"resyncPeriod":"5m"}` | The grafana-operator v5 path, rendered in addition to the ConfigMap rather than instead of it. |
| metrics.dashboard.grafanaOperator.allowCrossNamespaceImport | bool | `true` | Let the CRs bind to Grafana instances outside this namespace. This is the entire point of the operator path: with `false` the operator only considers Grafana CRs in this release's own namespace, and a Grafana living elsewhere never imports the dashboard. |
| metrics.dashboard.grafanaOperator.enabled | bool | `false` | Also create one `GrafanaDashboard` per dashboard, for clusters running grafana-operator v5. Unlike the sidecar ConfigMap, whose discovery is a property of the *Grafana* release, a `GrafanaDashboard` declares its own reach, so a Grafana in another namespace can import it without cluster-wide sidecar configuration. The CRs reference the ConfigMap through `configMapRef` rather than inlining the JSON, so `dashboard.enabled` must stay true. Requires the `grafana.integreatly.org/v1beta1` CRDs; rendering fails loudly without them. |
| metrics.dashboard.grafanaOperator.folder | string | `""` | Folder to file the dashboards under, for the operator path only. Overrides `folder` when set; empty falls back to it. |
| metrics.dashboard.grafanaOperator.instanceSelector | object | `{"matchLabels":{"dashboards":"grafana"}}` | Label selector for the Grafana instances to import into. Must select something: an empty selector matches no instance, which the chart refuses rather than rendering a CR that reconciles into nothing. |
| metrics.dashboard.grafanaOperator.instanceSelector.matchLabels | object | `{"dashboards":"grafana"}` | Labels every Grafana custom resource to import into has to carry. |
| metrics.dashboard.grafanaOperator.resyncPeriod | string | `"5m"` | How often the operator re-reconciles the dashboard, undoing edits made in the Grafana UI. A Go duration. |
| metrics.dashboard.label | string | `"grafana_dashboard"` | Label a Grafana sidecar watches for dashboard ConfigMaps. The sidecar only picks the ConfigMap up if Grafana is configured to look in this namespace — its own by default. Either set `sidecar.dashboards.searchNamespace` to `ALL` on the Grafana release, or use `grafanaOperator` below, which carries the cross-namespace grant on the dashboard itself. |
| metrics.dashboard.labelValue | string | `"1"` | Value for that label. |
| metrics.dashboard.namespace | string | `""` | Namespace for the ConfigMap and, when enabled, the `GrafanaDashboard` resources beside it. Empty uses the release namespace. Which namespaces the sidecar watches is configured on the *Grafana* release and cannot be reached from here, so putting the ConfigMap where it is already looking is the only cross-namespace move the sidecar path has. The custom resources move with it, because `configMapRef` resolves in their own namespace. |
| metrics.enabled | bool | `true` | Expose the metrics port on each Service. |
| metrics.httpRequests | string | `null` (unset): the key is left out and the image default applies, `true`. | Also record per-request HTTP metrics. The request histogram is the expensive, high-cardinality part, so it has its own switch (`metrics.http_requests`). |
| metrics.natsExporter | object | `{"enabled":false,"image":{"repository":"natsio/prometheus-nats-exporter","tag":"0.20.3@sha256:4b8ddc1c86fec360b5cd3d5e1fbc6fb52bdafd5805bba3901cc52926538af255"},"resources":{"limits":{"memory":"64Mi"},"requests":{"cpu":"10m","memory":"32Mi"}},"url":""}` | The sidecar that turns NATS' own monitoring protocol into a Prometheus exposition. |
| metrics.natsExporter.enabled | bool | `false` | Deploy `prometheus-nats-exporter` next to NATS. NATS speaks its own monitoring protocol and no Prometheus exposition, so without this the scan pipeline's queue depth — tasks waiting per provider lane, tasks being redelivered, whether the notifier backlog is draining — is invisible. Nothing the services emit substitutes: they can report tasks handed out, not tasks still sitting in the broker. The rules and dashboard panels that need it are simply empty while it is off, never falsely green. |
| metrics.natsExporter.image | object | `{"repository":"natsio/prometheus-nats-exporter","tag":"0.20.3@sha256:4b8ddc1c86fec360b5cd3d5e1fbc6fb52bdafd5805bba3901cc52926538af255"}` | Repository and tag for the exporter image. |
| metrics.natsExporter.image.repository | string | `"natsio/prometheus-nats-exporter"` | Image repository. |
| metrics.natsExporter.image.tag | string | `"0.20.3@sha256:4b8ddc1c86fec360b5cd3d5e1fbc6fb52bdafd5805bba3901cc52926538af255"` | Image tag, pinned by digest. |
| metrics.natsExporter.resources | object | `{"limits":{"memory":"64Mi"},"requests":{"cpu":"10m","memory":"32Mi"}}` | Resource requests and limits for the exporter. It polls two JSON endpoints and re-serves them; it does no work proportional to traffic. |
| metrics.natsExporter.resources.limits | object | `{"memory":"64Mi"}` | Resource limits. |
| metrics.natsExporter.resources.limits.memory | string | `"64Mi"` | Maximum allowed memory usage. |
| metrics.natsExporter.resources.requests | object | `{"cpu":"10m","memory":"32Mi"}` | Resource requests. |
| metrics.natsExporter.resources.requests.cpu | string | `"10m"` | Minimum CPU requested. |
| metrics.natsExporter.resources.requests.memory | string | `"32Mi"` | Minimum guaranteed memory allocation. |
| metrics.natsExporter.url | string | `""` | NATS monitoring endpoint to scrape. Defaults to the bundled NATS' `:8222`. This is not the client URL: `externalNats.url` points at 4222 and speaks the NATS protocol, while the exporter reads HTTP on the monitoring listener, so an external NATS needs this set explicitly — e.g. `http://nats.example.com:8222`. |
| metrics.port | int | `9090` | Port the Prometheus exposition is served on. |
| metrics.prometheusRule | object | `{"additionalRuleGroups":[],"additionalRuleLabels":{},"disabledAlerts":[],"disabledGroups":[],"enabled":false,"forOverrides":{},"labels":{},"namespace":"","scope":"namespace","severityOverrides":{},"thresholds":{}}` | The recording and alerting rules under `rules/`, installed as a PrometheusRule. |
| metrics.prometheusRule.additionalRuleGroups | list | `[]` | Extra rule groups, appended to the ones this chart ships. Each entry is a Prometheus rule group — a `name`, a list of `rules`, optionally an `interval` — emitted as written: they are not passed through Helm's template engine, so a `$labels` reference in an annotation reaches Prometheus intact instead of being resolved to an empty string on the way past. That also means no `{{ .Release.Name }}` in them.  `additionalRuleLabels` does reach these, because it describes the release rather than the rules — skipping them would route exactly the alerts you wrote yourself back into the rotation you were keeping this install out of. Precedence flips: a label you set on your own rule wins, since it is already you speaking rather than a default of the chart's.  This is what makes `disabledAlerts` honest: switch a shipped rule off and write your own with the arithmetic you wanted. A group whose name collides with a shipped one is refused, because Prometheus rejects the whole object rather than the duplicate. |
| metrics.prometheusRule.additionalRuleLabels | object | `{}` | Labels merged into every alert this chart ships, for Alertmanager routing. This is how a staging release keeps itself out of the production on-call rotation. Applied to alerting rules only: a label on a recording rule changes the identity of the series it records, and every dashboard panel and expression reading it would silently stop matching.  These beat the labels in the rule files, which is the point of them, and lose to `severityOverrides`, which is more specific.  Example: `{team: platform, tier: staging}` |
| metrics.prometheusRule.disabledAlerts | list | `[]` | Alerts to drop, by name. Refused when the name is not one this chart ships — a typo here is the one failure the whole feature must not produce, because it leaves the values file saying an alert is off while it still pages. The rules stay in `rules/` and stay tested; only the rendered object loses them.  Example: `[TankoVaultVersionSkew, TankoVaultScanPaceBound]` |
| metrics.prometheusRule.disabledGroups | list | `[]` | Rule groups to drop entirely, by name. Refused when the name is not one this chart ships, and refused for a group holding recording rules: dashboards and other alerts read the series those produce, so dropping one leaves panels blank and expressions matching nothing, and neither reports an error. Use `disabledAlerts` for the alerts that consume it.  Example: `[tankovault-recsys, tankovault-anilist]` |
| metrics.prometheusRule.enabled | bool | `false` | Create a PrometheusRule from the recording and alerting rules under `rules/`. |
| metrics.prometheusRule.forOverrides | object | `{}` | Per-alert `for` duration, keyed by alert name — how long the condition must hold before the alert fires. A Prometheus duration such as `30s`, `15m` or `1h30m`; write zero as `0m` so YAML keeps it a string. Anything Prometheus cannot parse is refused here, because it would otherwise be refused at load time and take the alert's whole rule group down with it.  Example: `{TankoVaultServiceDown: 15m}` |
| metrics.prometheusRule.labels | object | `{}` | Extra labels for the PrometheusRule. |
| metrics.prometheusRule.namespace | string | `""` | Namespace for the PrometheusRule. Empty uses the release namespace. A Prometheus loads rules from whichever namespaces its `ruleNamespaceSelector` names, which this chart cannot reach; landing the object in one of them is the move that is left. The rules stay scoped to this release either way — `scope` is derived from the release, not from where the object lands. |
| metrics.prometheusRule.scope | string | `"namespace"` | Confine the rules to this release's namespace. A `PrometheusRule` is not scoped to the namespace it lives in, so an unscoped `up{job="api"} == 0` matches an `api` job anywhere Prometheus can see — a second TankoVault release, or anyone else's service that happens to produce the same `job` label, and the two then alert on each other. `namespace` rewrites every rule expression to match only series from this namespace; `none` installs them as written, which is correct when a Prometheus already sets `enforcedNamespaceLabel` and would do the same rewrite itself, and wrong otherwise. Two releases of this chart in *one* namespace cannot be told apart by either mechanism. |
| metrics.prometheusRule.severityOverrides | object | `{}` | Per-alert `severity` label, keyed by alert name. The most specific setting there is, so it beats both the rule file and `additionalRuleLabels`. Refused for an alert this chart does not ship, and for one the same values disable.  Example: `{TankoVaultVersionSkew: warning}` |
| metrics.prometheusRule.thresholds | object | `{}` | Threshold overrides, keyed by alert name and then by tunable name. Only the thresholds this chart declares in [`rules/tunables.yaml`](rules/tunables.yaml) can be moved, and that file says what each one means and what it is bounded by; setting anything else is refused with the list of names that would have worked.  Not every number in a rule is a threshold somebody chose. A `histogram_quantile` compared against a bucket boundary reports an observed value and against anything else an interpolated one, and a comparison against the top finite bucket has to be `>=` because the function cannot return more than that. Both would look perfectly reasonable as a value and both would quietly disarm paging, so neither is offered. Disable the alert and re-add your own through `additionalRuleGroups` if you need different arithmetic.  Example: `{TankoVaultDatabasePoolSaturated: {saturation: 0.8}}` |
| metrics.route | string | `null` (unset): the key is left out and the image default applies, `/metrics`. | Path the scrape endpoint is mounted at (`metrics.route`). |
| metrics.serviceMonitor | object | `{"enabled":false,"interval":"15s","labels":{},"scrapeTimeout":"10s"}` | Prometheus Operator scrape configuration, one ServiceMonitor per enabled service. |
| metrics.serviceMonitor.enabled | bool | `false` | Create one ServiceMonitor per service. One per service, not one for the release: the `job` label is the sole identifier of which service emitted a metric, and collapsing them would silently break every per-service rule. |
| metrics.serviceMonitor.interval | string | `"15s"` | Scrape interval. |
| metrics.serviceMonitor.labels | object | `{}` | Extra labels, e.g. the `release` label a Prometheus Operator selector requires. |
| metrics.serviceMonitor.scrapeTimeout | string | `"10s"` | Scrape timeout. |
| nameOverride | string | `""` | Override the chart name used in resource names. |
| namespaceOverride | string | `""` | Override the namespace objects are created in. |
| nats | object | `{"auth":{"enabled":true,"passwords":{"api":"","controlPlane":"","notifier":"","privacy":"","worker":""}},"enabled":false,"eventsMaxAgeSecs":null,"image":{"repository":"nats","tag":"2-alpine@sha256:fa092d225d8f01cf6a2e8dd0cb51f2dc9457a4cabc47996c18eb1c0bd79aa523"},"persistence":{"enabled":true,"existingClaim":"","size":"10Gi","storageClassName":""},"resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}}}` | Bundled NATS JetStream, the task queue and event bus the control plane, worker and notifier are built on: a single instance with a file store on a PVC. Embedded rather than taken from the NATS authors' chart because that chart ships no `values.schema.json`, so `helm schema` derives a closed one from its own values.yaml and makes the `container.merge` and `podTemplate.merge` patches unsettable — and those patches are the only way to give its pods the security context and resource requests this repository's policy scan requires. Evaluation-tier like the other bundled datastores: no clustering, so no replication and no failover. Use `externalNats` for anything real. |
| nats.auth | object | `{"enabled":true,"passwords":{"api":"","controlPlane":"","notifier":"","privacy":"","worker":""}}` | Authentication on the bundled NATS. |
| nats.auth.enabled | bool | `true` | Give each service that speaks to the broker (`api`, `control-plane`, `worker`, `notifier`, `privacy`) a NATS user of its own, allowed only the subjects its code uses, as upstream's `deploy/nats/nats.conf` does. Passwords are generated into the chart's Secret and remembered across upgrades (see `existingSecret` for the keys). Off leaves the broker open to any pod the network policy lets reach it. |
| nats.auth.passwords | object | `{"api":"","controlPlane":"","notifier":"","privacy":"","worker":""}` | Fixed passwords for the five users, instead of generated ones. A renderer that cannot `lookup` the existing Secret (Argo CD) generates fresh passwords on every render, so set these, or use `existingSecret`, there. Each must start with a letter and be alphanumeric: it is spliced into a URL unescaped, and the server reads a value that looks like a number or a boolean as one and refuses to start. |
| nats.auth.passwords.api | string | `""` | Password of the `api` user. Empty generates one. |
| nats.auth.passwords.controlPlane | string | `""` | Password of the `control-plane` user. Empty generates one. |
| nats.auth.passwords.notifier | string | `""` | Password of the `notifier` user. Empty generates one. |
| nats.auth.passwords.privacy | string | `""` | Password of the `privacy` user. Empty generates one. |
| nats.auth.passwords.worker | string | `""` | Password of the `worker` user. Empty generates one. |
| nats.enabled | bool | `false` | Deploy the bundled NATS. |
| nats.eventsMaxAgeSecs | string | `null` (unset): the key is left out and the image default applies, `604800`. | Longest the events stream keeps an event no consumer has acked, in seconds (`nats.events_max_age_secs`). |
| nats.image | object | `{"repository":"nats","tag":"2-alpine@sha256:fa092d225d8f01cf6a2e8dd0cb51f2dc9457a4cabc47996c18eb1c0bd79aa523"}` | Repository and tag for the bundled NATS. |
| nats.image.repository | string | `"nats"` | Image repository. |
| nats.image.tag | string | `"2-alpine@sha256:fa092d225d8f01cf6a2e8dd0cb51f2dc9457a4cabc47996c18eb1c0bd79aa523"` | Image tag, pinned by digest. |
| nats.persistence | object | `{"enabled":true,"existingClaim":"","size":"10Gi","storageClassName":""}` | The volume the JetStream file store lives on. |
| nats.persistence.enabled | bool | `true` | Persist the JetStream file store. Without it every queued scan task and every undelivered event is lost when the pod is rescheduled. |
| nats.persistence.existingClaim | string | `""` | Use an existing claim instead of creating one. |
| nats.persistence.size | string | `"10Gi"` | Requested volume size. |
| nats.persistence.storageClassName | string | `""` | Storage class. Empty uses the cluster default. |
| nats.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}}` | Resource requests and limits for the NATS container. JetStream keeps its working set in memory, so raise the limit alongside the stream retention. |
| nats.resources.limits | object | `{"memory":"512Mi"}` | Resource limits. |
| nats.resources.limits.memory | string | `"512Mi"` | Maximum allowed memory usage. |
| nats.resources.requests | object | `{"cpu":"100m","memory":"256Mi"}` | Resource requests. |
| nats.resources.requests.cpu | string | `"100m"` | Minimum CPU requested. |
| nats.resources.requests.memory | string | `"256Mi"` | Minimum guaranteed memory allocation. |
| networkPolicy | object | `{"cilium":{"description":"","egress":{"dnsMatchPatterns":[],"entityPorts":[],"fqdnPorts":[],"httpRules":[],"toEntities":[],"toFQDNs":[]},"enableDefaultDeny":true,"extraEgress":[],"extraIngress":[],"ingress":{"fromEntities":[]}},"enabled":false,"engine":"kubernetes","extraEgress":[],"extraIngress":[],"gateway":{"namespaceSelector":{},"podSelector":{}},"ingressController":{"namespaceSelector":{},"podSelector":{}},"internetCidrs":["0.0.0.0/0","::/0"],"monitoring":{"namespaceSelector":{}}}` | NetworkPolicies. Default-deny per service, then exactly the peers each one needs. Written per service rather than through the `common` builder, which cannot express pod-to-pod rules between nine workloads. |
| networkPolicy.cilium | object | `{"description":"","egress":{"dnsMatchPatterns":[],"entityPorts":[],"fqdnPorts":[],"httpRules":[],"toEntities":[],"toFQDNs":[]},"enableDefaultDeny":true,"extraEgress":[],"extraIngress":[],"ingress":{"fromEntities":[]}}` | Cilium-only additions, used when `engine` is `cilium` or `both`. The whole topology above is rendered into the CiliumNetworkPolicies automatically; these are the rules the portable API has no way to express.  `extraIngress` and `extraEgress` above are *not* carried over: those are verbatim `networking.k8s.io/v1` rule objects and are not valid CNP. The fields below are their counterparts. |
| networkPolicy.cilium.description | string | `""` | `spec.description`, which Cilium surfaces in `cilium policy get` and in Hubble flow verdicts. The one place to record why a rule exists where an operator debugging a drop will actually see it. |
| networkPolicy.cilium.egress | object | `{"dnsMatchPatterns":[],"entityPorts":[],"fqdnPorts":[],"httpRules":[],"toEntities":[],"toFQDNs":[]}` | Cilium-only egress rules. |
| networkPolicy.cilium.egress.dnsMatchPatterns | list | `[]` | What the DNS proxy may resolve, e.g. `- matchPattern: "*.example.com"`. Defaults to everything, which only permits the lookup — an answer is still only reachable if some rule allows the address. |
| networkPolicy.cilium.egress.entityPorts | list | `[]` | Restrict the `toEntities` rule to specific ports. Empty means all ports. |
| networkPolicy.cilium.egress.fqdnPorts | list | `[]` | Ports the `toFQDNs` rule allows. Defaults to TCP/443. SMTP submission needs 587 here if `notifier` sends mail directly. |
| networkPolicy.cilium.egress.httpRules | list | `[]` | L7 HTTP rules layered onto the `toFQDNs` rule, e.g. `- method: GET` / `path: "/v1/.*"`. Costs a proxy hop per connection. |
| networkPolicy.cilium.egress.toEntities | list | `[]` | Named destination sets added to every policy, e.g. `kube-apiserver`. |
| networkPolicy.cilium.egress.toFQDNs | list | `[]` | The hosts the internet-facing tiers may reach, by name: `- matchName: api.anilist.co` or `- matchPattern: "*.example.com"`. Set, this *replaces* the `internetCidrs` rule for every service that carries it — `worker`, `sync`, `notifier`, `render` and the bundled TRAWL. That is the point: `0.0.0.0/0` on 443 permits every public host that exists, and a scraping tier is precisely the one you do not want holding that.  Emitting both would leave the broad rule in place and make this one decorative, so it is a substitution rather than an addition. |
| networkPolicy.cilium.enableDefaultDeny | bool | `true` | State default-deny explicitly rather than relying on it being implied by the presence of rules. Requires Cilium 1.16+. Applied per direction rather than to both at once: a policy claims the directions it actually has rules for, so the bootstrap Jobs' policy — egress only, since those Jobs serve nothing — cannot deny inbound traffic it was never written to govern. |
| networkPolicy.cilium.extraEgress | list | `[]` | Extra egress rules in CiliumNetworkPolicy form, appended to every policy this chart renders, the bootstrap Jobs' included — see `networkPolicy.extraEgress` for why that is the whole of what an outside database needs. |
| networkPolicy.cilium.extraIngress | list | `[]` | Extra ingress rules in CiliumNetworkPolicy form, appended to every policy that governs ingress. Not the bootstrap Jobs' policy, which governs none — see `networkPolicy.extraIngress`. |
| networkPolicy.cilium.ingress | object | `{"fromEntities":[]}` | Cilium-only ingress rules, added to every service's policy. |
| networkPolicy.cilium.ingress.fromEntities | list | `[]` | Named source sets, e.g. `cluster`, `host`, `remote-node`, `kube-apiserver`. |
| networkPolicy.enabled | bool | `false` | Create NetworkPolicies. |
| networkPolicy.engine | string | `"kubernetes"` | Which policy dialect to render. `kubernetes` emits the portable `networking.k8s.io/v1` objects; `cilium` emits `CiliumNetworkPolicy`, which can express FQDN destinations, named entities and L7 rules that the portable API cannot; `both` emits both, for the window in which a cluster is migrating between CNIs.  Both dialects are rendered from the same derived topology, so they cannot describe different graphs — the engine picks how the rules are written, never what they are. |
| networkPolicy.extraEgress | list | `[]` | Extra egress rules appended to every policy this chart renders, the bootstrap Jobs' included. That last part is what covers a database outside the cluster: the migration and seed steps have to reach it, and the chart cannot know where it is — so the rule you already wrote for the services is the rule those Jobs get, and there is no `bootstrap.database.*` knob to keep in step with it. |
| networkPolicy.extraIngress | list | `[]` | Extra ingress rules appended to every policy that governs ingress. The bootstrap Jobs' policy governs none — those Jobs serve nothing, and claiming the direction would deny inbound traffic on the strength of an object written only to let them out — so it is not added there. |
| networkPolicy.gateway | object | `{"namespaceSelector":{},"podSelector":{}}` | Selectors matching the Gateway API data plane, allowed to reach the frontend (and the API when `gateway.api.enabled` is set). Left empty they are derived from `gateway.parentRefs`: the namespace of the first parent, and `gateway.networking.k8s.io/gateway-name` — the label Cilium, Envoy Gateway, Istio and NGINX Gateway Fabric all put on the pods they provision.  Restating the Gateway's identity here would be a second place to edit on a rename, and a policy naming the wrong Gateway looks correct and blocks all inbound traffic. |
| networkPolicy.gateway.namespaceSelector | object | `{}` | Namespace selector matching the Gateway's data plane. Empty derives it. |
| networkPolicy.gateway.podSelector | object | `{}` | Pod selector matching the Gateway's data plane. Empty derives it. |
| networkPolicy.ingressController | object | `{"namespaceSelector":{},"podSelector":{}}` | Selectors matching the ingress controller. Read only while an Ingress is enabled, and only for the service that Ingress publishes. |
| networkPolicy.ingressController.namespaceSelector | object | `{}` | Namespace selector matching the ingress controller, allowed to reach the frontend. |
| networkPolicy.ingressController.podSelector | object | `{}` | Pod selector matching the ingress controller. |
| networkPolicy.internetCidrs | list | `["0.0.0.0/0","::/0"]` | Egress CIDRs treated as "the internet". The worker scrapes provider sites, sync talks to AniList and the notifier reaches SMTP and webhook endpoints, so these tiers need it. The private ranges and the cloud metadata endpoint are excluded automatically, per family — see `tankovault.netpol.internetExcept` for what each list holds and why the v6 one is longer.  Dual-stack by default, and the v6 half is load-bearing rather than symmetry. Several provider origins answer an IPv4 client with a bare nginx `404` on every route while serving the same request normally over IPv6, so TankoVault 7.3.0 resolves IPv6-first the way a browser does. On a dual-stack cluster a v4-only rule here denies exactly those fetches — and denies them as a policy drop, which surfaces as a connect timeout rather than as anything naming a policy.  Harmless on a single-stack cluster: a rule for a family the pods have no address in matches no traffic. Drop `::/0` only to deny IPv6 egress deliberately, and expect those providers to fail if you do. IPv6 egress additionally needs the pods to *have* a v6 address, which is the cluster's dual-stack configuration and not something this chart can set. |
| networkPolicy.monitoring | object | `{"namespaceSelector":{}}` | Where scrapes are allowed from. Every enabled service and datastore gains an ingress rule on the metrics port for it. |
| networkPolicy.monitoring.namespaceSelector | object | `{}` | Namespace selector matching Prometheus, allowed to reach the metrics port. |
| postgresql | object | `{"auth":{"database":"tankovault","password":"","username":"tankovault"},"enabled":false,"image":{"repository":"pgvector/pgvector","tag":"pg18@sha256:63e9cea029fb69c2afb405eadc3e39e40d0619028d7745d203c04fd3352d3f2d"},"persistence":{"enabled":true,"existingClaim":"","size":"20Gi","storageClassName":""},"resources":{"limits":{"memory":"1Gi"},"requests":{"cpu":"250m","memory":"512Mi"}}}` | Bundled PostgreSQL. A single instance with a PVC, on the same image the upstream compose stack pins. Deliberately not an operator and not a third-party subchart, so `helm install` works on a bare cluster — but equally deliberately **not a production database**: one replica, no failover, no point-in-time recovery. Use `externalDatabase` for anything real — and give it [pgvector](https://github.com/pgvector/pgvector), which migration `0027` requires. |
| postgresql.auth | object | `{"database":"tankovault","password":"","username":"tankovault"}` | Credentials for the bundled database. The password is generated and kept across upgrades when left empty. |
| postgresql.auth.database | string | `"tankovault"` | Database name. |
| postgresql.auth.password | string | `""` | Database password. Generated and persisted across upgrades when left empty. |
| postgresql.auth.username | string | `"tankovault"` | Database role. |
| postgresql.enabled | bool | `false` | Deploy the bundled PostgreSQL. |
| postgresql.image | object | `{"repository":"pgvector/pgvector","tag":"pg18@sha256:63e9cea029fb69c2afb405eadc3e39e40d0619028d7745d203c04fd3352d3f2d"}` | Repository and tag for the bundled PostgreSQL. |
| postgresql.image.repository | string | `"pgvector/pgvector"` | Image repository. `pgvector/pgvector`, not stock `postgres`: TankoVault migration `0027_recsys_signals` runs `CREATE EXTENSION vector` and the recommender retrieves through an HNSW index, so the extension is a hard dependency of the deployment rather than an optional extra. This is the official PostgreSQL image with pgvector preinstalled — same major, same entrypoint, same environment contract, same `postgres` uid — so nothing else in this block changes and an existing PVC is reused in place. It is Debian-based rather than Alpine, which `postgresql.resources` below already accommodates. |
| postgresql.image.tag | string | `"pg18@sha256:63e9cea029fb69c2afb405eadc3e39e40d0619028d7745d203c04fd3352d3f2d"` | Image tag, pinned by digest. Held to the same digest as upstream's compose stack and CI services, so the database this chart runs is the one the queries were type-checked against. |
| postgresql.persistence | object | `{"enabled":true,"existingClaim":"","size":"20Gi","storageClassName":""}` | The volume the data directory lives on. |
| postgresql.persistence.enabled | bool | `true` | Persist the data directory on a PersistentVolumeClaim. Turning this off means the whole catalogue is lost when the pod is rescheduled. |
| postgresql.persistence.existingClaim | string | `""` | Use an existing claim instead of creating one. |
| postgresql.persistence.size | string | `"20Gi"` | Requested volume size. |
| postgresql.persistence.storageClassName | string | `""` | Storage class. Empty uses the cluster default. |
| postgresql.resources | object | `{"limits":{"memory":"1Gi"},"requests":{"cpu":"250m","memory":"512Mi"}}` | Resource requests and limits for the database container. This is the evaluation-tier datastore; a production PostgreSQL is sized by whoever runs it. |
| postgresql.resources.limits | object | `{"memory":"1Gi"}` | Resource limits. |
| postgresql.resources.limits.memory | string | `"1Gi"` | Maximum allowed memory usage. No CPU limit is set on purpose: a CPU limit does not protect the node the way a memory limit does, it only throttles this container. |
| postgresql.resources.requests | object | `{"cpu":"250m","memory":"512Mi"}` | Resource requests. |
| postgresql.resources.requests.cpu | string | `"250m"` | Minimum CPU requested. |
| postgresql.resources.requests.memory | string | `"512Mi"` | Minimum guaranteed memory allocation. |
| privacy | object | `{"archive":{"compressionLevel":null,"compressionMemory":null,"encoding":null,"parallelEntries":null,"prefix":null,"volumeMaxBytes":null},"blob":{"backend":"filesystem","fanout":null,"persistence":{"accessModes":["ReadWriteOnce"],"annotations":{},"existingClaim":"","size":"5Gi","storageClass":""},"root":"/var/lib/tankovault/privacy","s3":{"accessKeyId":"","bucket":"","endpoint":null,"pathStyle":null,"prefix":null,"region":null,"secretAccessKey":""}},"database":{"createRole":null,"dedicatedRole":true,"existingSecret":"","password":"","url":"","urlKey":"url"},"host":{"backupRetentionDays":30,"eraseBatchRows":null,"eraseLockTimeoutMs":null,"ledgerRetentionDays":null,"maxAttempts":null,"partBytes":null,"partRows":null,"restrictionLiftNoticeDays":null,"ticketTtlSecs":null,"upkeepIntervalSecs":null},"keys":{"current":"v1","keys":{"v1":""}},"ledgerKey":"","profile":{"classes":null,"concurrency":null,"lease":null,"maxTaskCost":null},"store":{"maxDefer":null,"maxInFlightPerJob":null,"retryAfterMax":null,"retryBase":null,"retryMax":null},"sweeper":{"batch":null,"claimLease":null,"drain":null,"interval":null,"jobRetention":null,"orphanGrace":null,"tempGrace":null},"terms":{"maxDownloads":null,"ttl":null},"ticketKey":"","worker":{"blobSweepDelay":null,"blobSweepTimeout":null,"heavyClass":null,"heavyCost":null,"lightClass":null,"pollMax":null,"pollMin":null,"reapInterval":null,"settleTimeout":null,"shutdownGrace":null}}` | Personal-data exports, account erasure and restriction of processing, run on tabula since TankoVault v16. Read by the `privacy` service, which runs the export and erasure jobs and the erasure ledger, and by `api`, which creates the jobs, opens the sealed export volumes and serves them. Upstream has both read the same `[privacy]` block, so the chart renders this tree into both documents; `api` ignores what it does not use. The key ring and the blob store must be the same on both, which is why they live here rather than under `services.*.config`. |
| privacy.archive | object | `{"compressionLevel":null,"compressionMemory":null,"encoding":null,"parallelEntries":null,"prefix":null,"volumeMaxBytes":null}` | How export volumes are packaged (`privacy.archive`). `format` is not surfaced: `api` serves only `sealed` volumes and refuses anything else at boot. |
| privacy.archive.compressionLevel | string | `null` (unset): the key is left out and the image default applies, `6`. | DEFLATE level of every entry: 0 stores, 9 compresses hardest (`privacy.archive.compression_level`). |
| privacy.archive.compressionMemory | string | `null` (unset): the key is left out and the image default applies, `67108864`. | About how many bytes compression may hold: 3 MiB per parallel entry at least (`privacy.archive.compression_memory`). |
| privacy.archive.encoding | string | `null` (unset): the key is left out and the image default applies, `ndjson`. | How rows are written into part entries: `ndjson` as stored, `json` as one array per part, or `csv` with a header row (`privacy.archive.encoding`). |
| privacy.archive.parallelEntries | string | `null` (unset): the key is left out and the image default applies, `1`. | Parts of a volume compressed at once, each on its own blocking thread (`privacy.archive.parallel_entries`). |
| privacy.archive.prefix | string | `null` (unset): the key is left out and the image default applies, `tankovault`. | Start of every volume's file name: 1 to 32 of `[a-z0-9-]` (`privacy.archive.prefix`). |
| privacy.archive.volumeMaxBytes | string | `null` (unset): the key is left out and the image default applies, `1073741824`. | Largest volume, in bytes; at least four parts of the largest size (`privacy.archive.volume_max_bytes`). |
| privacy.blob | object | `{"backend":"filesystem","fanout":null,"persistence":{"accessModes":["ReadWriteOnce"],"annotations":{},"existingClaim":"","size":"5Gi","storageClass":""},"root":"/var/lib/tankovault/privacy","s3":{"accessKeyId":"","bucket":"","endpoint":null,"pathStyle":null,"prefix":null,"region":null,"secretAccessKey":""}}` | Where parts, sealed export volumes and the erasure ledger are kept. `filesystem` keeps them on a volume `privacy` writes and `api` reads; `s3` keeps them in a bucket both reach. Same on both services, which the chart guarantees by rendering one value into both documents. |
| privacy.blob.backend | string | `"filesystem"` | `filesystem` keeps blobs under `root`; `s3` keeps them in the bucket under `s3` (`privacy.blob.backend`). With `filesystem` the chart mounts `persistence` read-write into `privacy` and read-only into `api`; with `s3` it mounts nothing and opens internet egress for `privacy`. Switching moves nothing: see this chart's UPGRADING.md. |
| privacy.blob.fanout | string | `null` (unset): the key is left out and the image default applies, `true`. | Spread keys over 256 two-hex-digit prefixes (`tabula_core::KeyFanout`), for object stores that limit the request rate per prefix. Set it only on an empty store: blobs written without it are not found with it, and the other way round (`privacy.blob.fanout`). |
| privacy.blob.persistence | object | `{"accessModes":["ReadWriteOnce"],"annotations":{},"existingClaim":"","size":"5Gi","storageClass":""}` | The volume behind `backend: filesystem`. Parts on it are personal data in the clear, so it is mounted only into `privacy` (read-write) and `api` (read-only). |
| privacy.blob.persistence.accessModes | list | `["ReadWriteOnce"]` | Access modes of the chart's claim. With `ReadWriteOnce`, `api` and `privacy` must run on one node to share it, so the chart adds a required pod affinity from `api` to `privacy` and refuses more than one `privacy` replica. `ReadWriteMany` lifts both. |
| privacy.blob.persistence.annotations | object | `{}` | Extra annotations on the chart's claim. |
| privacy.blob.persistence.existingClaim | string | `""` | An existing PersistentVolumeClaim to use instead of the one the chart creates. |
| privacy.blob.persistence.size | string | `"5Gi"` | Size of the chart's claim. Volumes are bounded by `terms.ttl` and `terms.maxDownloads`, so this is roughly a week of exports. |
| privacy.blob.persistence.storageClass | string | `""` | Storage class of the chart's claim. Empty uses the cluster default. |
| privacy.blob.root | string | `"/var/lib/tankovault/privacy"` | Directory the `privacy` service writes parts, sealed volumes and the ledger to, and `api` reads volumes from (`privacy.blob.root`). Also the path the chart mounts `persistence` at, so the two cannot disagree. Unused with `backend: s3`. |
| privacy.blob.s3 | object | `{"accessKeyId":"","bucket":"","endpoint":null,"pathStyle":null,"prefix":null,"region":null,"secretAccessKey":""}` | The bucket behind `backend: s3` (`privacy.blob.s3`). The settings are written whenever they are set, so switching the backend is a one-value change. |
| privacy.blob.s3.accessKeyId | string | `""` | Access key id. Required with `backend = "s3"` (`privacy.blob.s3.access_key_id`). Delivered as the secrets-directory file `privacy__blob__s3__access_key_id`. `api` only reads, so a read-only key would do for it, but the chart delivers one pair to both. |
| privacy.blob.s3.bucket | string | `""` | Bucket the blobs go into. It must exist. Required with `backend = "s3"` (`privacy.blob.s3.bucket`). |
| privacy.blob.s3.endpoint | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Base URL of the service, such as `https://s3.eu-central-1.amazonaws.com` or `http://rustfs:9000`; such a service root needs `path_style`, and without it the endpoint must be the bucket's own URL. `None` uses AWS's endpoint for the region. Plain `http://` is accepted only when spelled out here (`privacy.blob.s3.endpoint`). |
| privacy.blob.s3.pathStyle | string | `null` (unset): the key is left out and the image default applies, `false`. | Addresses the bucket in the path (`endpoint/bucket/key`) instead of the host name. Required when `endpoint` is a service root, as with most self-hosted servers (`privacy.blob.s3.path_style`). |
| privacy.blob.s3.prefix | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Key prefix every object is stored under, so one bucket can hold several stores (`privacy.blob.s3.prefix`). |
| privacy.blob.s3.region | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Signing region (`privacy.blob.s3.region`). |
| privacy.blob.s3.secretAccessKey | string | `""` | Secret access key. Required with `backend = "s3"` (`privacy.blob.s3.secret_access_key`). Delivered as the secrets-directory file `privacy__blob__s3__secret_access_key`. |
| privacy.database | object | `{"createRole":null,"dedicatedRole":true,"existingSecret":"","password":"","url":"","urlKey":"url"}` | How `privacy` connects to PostgreSQL. Upstream runs it as `tankovault_privacy`, a role that holds only what `tankovault_grant_privacy_role()` grants (migration 0074) — every `migrate` re-applies the grants. The role name is fixed upstream. |
| privacy.database.createRole | string | `nil` | Create the role and set its password from an `ensure-db-role` initContainer on every `privacy` pod start, connected with the owner's database URL (it needs `CREATEROLE`), and grant it when the schema already exists. `null` does so whenever the chart builds the role's URL itself — the bundled PostgreSQL, or `externalDatabase.url` — and not when `url` or `existingSecret` below supply it. Runs `psql` from `postgresql.image`.  The role is cluster-wide in PostgreSQL and its name is fixed upstream, so this assumes the PostgreSQL cluster belongs to this release alone, as the bundled one does. Two releases sharing an external cluster would each reset the other's password on every start: set `false` on both and manage the one role, with one password, yourself. |
| privacy.database.dedicatedRole | bool | `true` | Connect as `tankovault_privacy` rather than the owner role every other service uses. `false` gives `privacy` the shared `database.url`. |
| privacy.database.existingSecret | string | `""` | An existing Secret holding the role's connection URL, for an `externalDatabase` whose own URL is in a Secret the chart cannot read to derive from. |
| privacy.database.password | string | `""` | The role's password. Generated and remembered when empty. Alphanumeric only: it is spliced into the URL unescaped. With the global `existingSecret` it is read from its `privacy__database__password` key, and the URL from `privacy__database__url`. |
| privacy.database.url | string | `""` | The role's full connection URL, for a role the operator manages. Overrides the derived one and turns `createRole` off unless it is set explicitly, which is refused. |
| privacy.database.urlKey | string | `"url"` | Key in `existingSecret` holding the URL. |
| privacy.host | object | `{"backupRetentionDays":30,"eraseBatchRows":null,"eraseLockTimeoutMs":null,"ledgerRetentionDays":null,"maxAttempts":null,"partBytes":null,"partRows":null,"restrictionLiftNoticeDays":null,"ticketTtlSecs":null,"upkeepIntervalSecs":null}` | TankoVault's own privacy settings beside tabula's (`privacy.host`). |
| privacy.host.backupRetentionDays | int | `30` | Days the operator keeps database backups. Required by the image, which publishes no default: only the operator knows it, and the ledger's retention is checked against it (`privacy.host.backup_retention_days`). `30` is upstream's compose default, not a fact about this cluster; set it to what your backups actually keep. `null` leaves the key out, and the `privacy` service then refuses to start. |
| privacy.host.eraseBatchRows | string | `null` (unset): the key is left out and the image default applies, `1000`. | Most rows one erase batch deletes; each batch is its own short transaction (`privacy.host.erase_batch_rows`). |
| privacy.host.eraseLockTimeoutMs | string | `null` (unset): the key is left out and the image default applies, `2000`. | Milliseconds an erase batch waits for a lock before it gives up and its task retries (`privacy.host.erase_lock_timeout_ms`). |
| privacy.host.ledgerRetentionDays | string | `null` (unset): the key is left out and the image default applies, `400`. | Days an erasure ledger entry is kept. At least `backup_retention_days`, so no backup that could bring an erased account back outlives the entry that erases it again (`privacy.host.ledger_retention_days`). |
| privacy.host.maxAttempts | string | `null` (unset): the key is left out and the image default applies, `5`. | Attempts each task of a job `api` creates gets before the job fails (`privacy.host.max_attempts`). |
| privacy.host.partBytes | string | `null` (unset): the key is left out and the image default applies, `16777216`. | Approximate most bytes in one part file, counted as stored row size (`privacy.host.part_bytes`). |
| privacy.host.partRows | string | `null` (unset): the key is left out and the image default applies, `10000`. | Most rows in one part file (`privacy.host.part_rows`). |
| privacy.host.restrictionLiftNoticeDays | string | `null` (unset): the key is left out and the image default applies, `14`. | Days between telling a subject that a restriction of processing will be lifted and the lift taking effect (GDPR Art. 18(3)) (`privacy.host.restriction_lift_notice_days`). |
| privacy.host.ticketTtlSecs | string | `null` (unset): the key is left out and the image default applies, `60`. | Seconds a download ticket can be redeemed for (`privacy.host.ticket_ttl_secs`). |
| privacy.host.upkeepIntervalSecs | string | `null` (unset): the key is left out and the image default applies, `300`. | Seconds between passes that copy the erasure ledger into the blob store, lift due restrictions and audit failed erasures (`privacy.host.upkeep_interval_secs`). |
| privacy.keys | object | `{"current":"v1","keys":{"v1":""}}` | The key ring export volumes are sealed under: `privacy` seals with `current`, `api` opens with any of `keys`. Both services refuse to start without them. The chart delivers the ring as `current` plus one secrets-directory file per key; upstream's `keys.dir` alternative is not surfaced. |
| privacy.keys.current | string | `"v1"` | Id of the key that wraps new data keys (`privacy.keys.current`). Must name an entry of `keys`. Lowercase letters and digits, optionally joined by single underscores or hyphens: the id is part of the file name the key is delivered under, where `__` is the nesting separator. |
| privacy.keys.keys | object | `{"v1":""}` | The keys, by id: base64 (standard alphabet) of exactly 32 bytes each, `openssl rand -base64 32` (`privacy.keys.keys`). An empty value is generated and remembered. Each is delivered as the secrets-directory file `privacy__keys__keys__<id>`, and with `existingSecret` the ids listed here are the keys projected from it. Rotate in two steps: add an id and roll both services, then point `current` at it; drop the old one once `terms.ttl` has passed. Losing a key makes the volumes it sealed undownloadable. |
| privacy.ledgerKey | string | `""` | Base64 (standard alphabet) key, at least 32 bytes, the erasure ledger digests subjects under. Required on `privacy`: the service refuses to start without a usable one. Never reuse the password pepper; losing it stops `reapply-erasures` from recognising erased accounts (`privacy.ledger_key`). Delivered to `privacy` alone as the secrets-directory file `privacy__ledger_key`. Generated and remembered when empty; keep a copy with the backups' own secrets. |
| privacy.profile | object | `{"classes":null,"concurrency":null,"lease":null,"maxTaskCost":null}` | Which tasks a `privacy` replica claims, and how many at once (`privacy.profile`). |
| privacy.profile.classes | string | `null` (unset): the key is left out and the image default applies, `[privacy.control, privacy.light, privacy.heavy]`. | Task classes this worker claims (`privacy.profile.classes`). |
| privacy.profile.concurrency | string | `null` (unset): the key is left out and the image default applies, `4`. | Tasks run at once (`privacy.profile.concurrency`). |
| privacy.profile.lease | string | `null` (unset): the key is left out and the image default applies, `1m`. | How long a claimed task may go without a heartbeat before another worker may take it (`privacy.profile.lease`). |
| privacy.profile.maxTaskCost | string | `null` (unset): the key is left out and the image default applies, `1000000`. | Largest task cost this worker will claim (`privacy.profile.max_task_cost`). |
| privacy.store | object | `{"maxDefer":null,"maxInFlightPerJob":null,"retryAfterMax":null,"retryBase":null,"retryMax":null}` | Job store limits and retry backoff (`privacy.store`). |
| privacy.store.maxDefer | string | `null` (unset): the key is left out and the image default applies, `7d`. | How long after its creation a job without a deadline may keep deferring tasks whose source is not ready; a job with a deadline defers until the deadline instead (`privacy.store.max_defer`). |
| privacy.store.maxInFlightPerJob | string | `null` (unset): the key is left out and the image default applies, `8`. | Most tasks of one job leased at once, so one job cannot take every worker (`privacy.store.max_in_flight_per_job`). |
| privacy.store.retryAfterMax | string | `null` (unset): the key is left out and the image default applies, `1h`. | Longest wait a section's retry hint (`SectionError::retry_after`) can ask for, so a hostile `Retry-After` cannot park a task for years (`privacy.store.retry_after_max`). |
| privacy.store.retryBase | string | `null` (unset): the key is left out and the image default applies, `1s`. | Delay before the first retry; doubles per attempt (`privacy.store.retry_base`). |
| privacy.store.retryMax | string | `null` (unset): the key is left out and the image default applies, `5m`. | Longest retry delay (`privacy.store.retry_max`). |
| privacy.sweeper | object | `{"batch":null,"claimLease":null,"drain":null,"interval":null,"jobRetention":null,"orphanGrace":null,"tempGrace":null}` | The sweeper that deletes expired, used-up and orphaned blobs and old job rows (`privacy.sweeper`). |
| privacy.sweeper.batch | string | `null` (unset): the key is left out and the image default applies, `32`. | Artifacts claimed at once (`privacy.sweeper.batch`). |
| privacy.sweeper.claimLease | string | `null` (unset): the key is left out and the image default applies, `5m`. | How long a claimed purge may take before another sweeper retries it (`privacy.sweeper.claim_lease`). |
| privacy.sweeper.drain | string | `null` (unset): the key is left out and the image default applies, `1m`. | Wait after the last download of an exhausted or expired artifact, so its reader has opened the blob. With presigned redirects, at least their lifetime (`tabula_archive::Delivery::check_drain`) (`privacy.sweeper.drain`). |
| privacy.sweeper.interval | string | `null` (unset): the key is left out and the image default applies, `5m`. | Wait between passes (`privacy.sweeper.interval`). |
| privacy.sweeper.jobRetention | string | `null` (unset): the key is left out and the image default applies, `90d`. | Age after its end at which a job's row is deleted, with its tasks, parts, artifacts and tickets. Unset (the default) keeps every job. A job is only deleted once its blob sweeps ran and none of its volumes can still be downloaded; its audit trail stays (`privacy.sweeper.job_retention`). |
| privacy.sweeper.orphanGrace | string | `null` (unset): the key is left out and the image default applies, `1d`. | Age at which a blob nothing refers to is deleted. At least an hour: a blob is written before the row that refers to it (`privacy.sweeper.orphan_grace`). |
| privacy.sweeper.tempGrace | string | `null` (unset): the key is left out and the image default applies, `1h`. | Age at which a temporary file from a write that never finished is deleted. Writes still streaming stay younger than this (`privacy.sweeper.temp_grace`). |
| privacy.terms | object | `{"maxDownloads":null,"ttl":null}` | How long a finished export stays downloadable, and how often (`privacy.terms`). |
| privacy.terms.maxDownloads | string | `null` (unset): the key is left out and the image default applies, `5`. | Downloads each volume allows: 1 to 2147483647, the artifact store's 32-bit count (`privacy.terms.max_downloads`). |
| privacy.terms.ttl | string | `null` (unset): the key is left out and the image default applies, `7d`. | Time from the end of the assembly until the volumes expire: 1 second to 365 days (`privacy.terms.ttl`). |
| privacy.ticketKey | string | `""` | Base64 (standard alphabet) key, at least 32 bytes, download tickets are digested under (HMAC-SHA-256). Required on `api`: it refuses to start without a usable one. A key of its own, never the ledger key or the password pepper (`privacy.ticket_key`). Delivered to `api` alone as the secrets-directory file `privacy__ticket_key`. Generated and remembered when empty. |
| privacy.worker | object | `{"blobSweepDelay":null,"blobSweepTimeout":null,"heavyClass":null,"heavyCost":null,"lightClass":null,"pollMax":null,"pollMin":null,"reapInterval":null,"settleTimeout":null,"shutdownGrace":null}` | The task runner inside `privacy` (`privacy.worker`). Twice `profile.lease` plus `settleTimeout` must fit in `blobSweepDelay`, or the service refuses to start. |
| privacy.worker.blobSweepDelay | string | `null` (unset): the key is left out and the image default applies, `15m`. | Wait after a job ends before each of its blob sweeps. Must be at least twice the lease plus `settle_timeout`, so a writer that lost its lease has stopped (`privacy.worker.blob_sweep_delay`). |
| privacy.worker.blobSweepTimeout | string | `null` (unset): the key is left out and the image default applies, `10m`. | Longest one job's blob sweep may delete for; a slower one is abandoned and deferred. The job is held twice as long, so a retry never starts while a delete may still run (`privacy.worker.blob_sweep_timeout`). |
| privacy.worker.heavyClass | string | `null` (unset): the key is left out and the image default applies, `privacy.heavy`. | Class given to partitions costing more than `heavy_cost` (`privacy.worker.heavy_class`). |
| privacy.worker.heavyCost | string | `null` (unset): the key is left out and the image default applies, `50000`. | The light/heavy threshold, in estimated rows (`privacy.worker.heavy_cost`). |
| privacy.worker.lightClass | string | `null` (unset): the key is left out and the image default applies, `privacy.light`. | Class given to partitions costing at most `heavy_cost` (`privacy.worker.light_class`). |
| privacy.worker.pollMax | string | `null` (unset): the key is left out and the image default applies, `5s`. | Longest idle wait between empty claims (`privacy.worker.poll_max`). |
| privacy.worker.pollMin | string | `null` (unset): the key is left out and the image default applies, `100ms`. | First idle wait between empty claims; doubles up to `poll_max` (`privacy.worker.poll_min`). |
| privacy.worker.reapInterval | string | `null` (unset): the key is left out and the image default applies, `15s`. | How often this worker repairs expired leases and sweeps the blobs of ended jobs (`privacy.worker.reap_interval`). |
| privacy.worker.settleTimeout | string | `null` (unset): the key is left out and the image default applies, `10s`. | Longest wait for one store call that settles a task, so a hung store cannot hang shutdown (`privacy.worker.settle_timeout`). |
| privacy.worker.shutdownGrace | string | `null` (unset): the key is left out and the image default applies, `30s`. | How long in-flight tasks may run on after shutdown before their leases are released (`privacy.worker.shutdown_grace`). |
| profile | string | `"production"` | Deployment profile, passed as `TANKOVAULT_PROFILE`. This is a process-level key: it is read before the layered configuration exists, so it can only ever come from the environment. `production` is what turns on the fail-fast secret validation and turns off the API docs endpoint; anything other than exactly `production` leaves those safeties off. |
| rateLimit | object | `{"auth":{"burst":null,"perMinute":null},"enabled":null,"expensive":{"burst":null,"perMinute":null},"global":{"burst":null,"perMinute":null},"trustForwardedFor":null}` | Request rate limiting. The backend is chosen by the chart: Redis when Valkey is configured, in-process otherwise. |
| rateLimit.auth | object | `{"burst":null,"perMinute":null}` | Limits for the authentication endpoints. |
| rateLimit.auth.burst | string | `null` (unset): the key is left out and the image default applies, `5`. | The most requests a client may spend back-to-back (`rate_limit.auth.burst`). |
| rateLimit.auth.perMinute | string | `null` (unset): the key is left out and the image default applies, `10`. | Sustained requests allowed per minute per client key, which is the bucket's refill rate (`rate_limit.auth.per_minute`). |
| rateLimit.enabled | string | `null` (unset): the key is left out and the image default applies, `true`. | Enforce limits. When `false` the layer is not mounted and costs nothing per request (`rate_limit.enabled`). |
| rateLimit.expensive | object | `{"burst":null,"perMinute":null}` | Limits for endpoints that are costly to serve. |
| rateLimit.expensive.burst | string | `null` (unset): the key is left out and the image default applies, `10`. | The most requests a client may spend back-to-back (`rate_limit.expensive.burst`). |
| rateLimit.expensive.perMinute | string | `null` (unset): the key is left out and the image default applies, `30`. | Sustained requests allowed per minute per client key, which is the bucket's refill rate (`rate_limit.expensive.per_minute`). |
| rateLimit.global | object | `{"burst":null,"perMinute":null}` | The per-client limit every request counts against. |
| rateLimit.global.burst | string | `null` (unset): the key is left out and the image default applies, `60`. | The most requests a client may spend back-to-back (`rate_limit.global.burst`). |
| rateLimit.global.perMinute | string | `null` (unset): the key is left out and the image default applies, `300`. | Sustained requests allowed per minute per client key, which is the bucket's refill rate (`rate_limit.global.per_minute`). |
| rateLimit.trustForwardedFor | string | `null` (unset): the key is left out and the image default applies, `false`. | Take the client key from `X-Forwarded-For` or `X-Real-IP`. Enable it **only behind a reverse proxy that overwrites both**; otherwise any client forges a fresh key and bypasses the limiter (`rate_limit.trust_forwarded_for`). |
| reconcileIntervalSecs | string | `null` (unset): the key is left out and the image default applies, `900`. | Interval (seconds) between scheduled reconciliation ticks. `0` disables the loop (`reconcile_interval_secs`). |
| render | object | `{"challengeWaitMs":null,"chromePath":null,"defaultWaitMs":null,"headless":null,"navTimeoutMs":null,"noSandbox":null,"sessionTtlSecs":null,"userAgent":null}` | The headless browser the `render` service drives. |
| render.challengeWaitMs | string | `null` (unset): the key is left out and the image default applies, `5000`. | Extra settle time to let a bot-management challenge clear during `/v1/solve` (ms) (`render.challenge_wait_ms`). |
| render.chromePath | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | Explicit Chrome/Chromium executable path. When `None`, `chromiumoxide` auto-detects (`render.chrome_path`). |
| render.defaultWaitMs | string | `null` (unset): the key is left out and the image default applies, `0`. | Extra settle delay applied after navigation on every `/v1/render` (ms) (`render.default_wait_ms`). |
| render.headless | string | `null` (unset): the key is left out and the image default applies, `true`. | Run the browser headless (the default; set `false` only for local debugging) (`render.headless`). |
| render.navTimeoutMs | string | `null` (unset): the key is left out and the image default applies, `30000`. | Per-navigation time budget handed to the CDP client (ms) (`render.nav_timeout_ms`). |
| render.noSandbox | string | `null` (unset): the key is left out and the image default applies, `false`. | Pass `--no-sandbox`. The binary defaults to sandboxed since v11.3.0; the published image opts back in through `TANKOVAULT_RENDER__NO_SANDBOX=true`, because the user namespaces Chromium's sandbox needs are denied under the `RuntimeDefault` seccomp profile this chart sets. Containment is the unprivileged user, dropped capabilities, read-only root filesystem and network policy instead (`render.no_sandbox`). |
| render.sessionTtlSecs | string | `null` (unset): the key is left out and the image default applies, `900`. | TTL attached to a solved session when acting as a `ChallengeSolver` back-end (s) (`render.session_ttl_secs`). |
| render.userAgent | string | `null` (unset): the key is left out and the image decides; its contract publishes no default. | User-agent override, applied to the page and reported back so a solved `cf_clearance` cookie stays paired with a stable UA (`render.user_agent`). |
| scheduler | object | `{"chapterRollupVerifyIntervalSecs":1200,"failureBackoffMaxSecs":null,"fastIntervalSecs":null,"fullIntervalSecs":null,"mergeSweepIntervalSecs":null,"mergeSweepMaxAutoMerges":null,"mergeSweepPairs":null,"mergeSweepRecheck":null,"mergeSweepRequeue":null,"mergeSweepRotationIntervalSecs":null,"reconcileIntervalSecs":null,"recsysBatch":null,"recsysFullIntervalSecs":null,"recsysIncrementalIntervalSecs":null,"recsysIncrementalMax":null,"runStaleAfterSecs":null,"scanHistoryPruneIntervalSecs":7200,"scanHistoryRetentionDays":14,"seriesBrowseVerifyIntervalSecs":1800,"unreadReconcileIntervalSecs":3600,"unreadUnlockIntervalSecs":300,"watchlistImportResolveIntervalSecs":3600}` | The `scheduler` settings. |
| scheduler.chapterRollupVerifyIntervalSecs | int | `1200` | Seconds between passes that re-count a batch of sources' chapters and rebuild any whose stored console totals disagree. 0 disables (`scheduler.chapter_rollup_verify_interval_secs`). |
| scheduler.failureBackoffMaxSecs | string | `null` (unset): the key is left out and the image default applies, `21600`. | Ceiling on how long a provider whose runs keep failing is skipped by the sweeps. 0 disables the backoff entirely, restoring the unconditional sweep (`scheduler.failure_backoff_max_secs`). |
| scheduler.fastIntervalSecs | string | `null` (unset): the key is left out and the image default applies, `300`. | Seconds between fast-scan sweeps of all active providers. 0 disables (`scheduler.fast_interval_secs`). |
| scheduler.fullIntervalSecs | string | `null` (unset): the key is left out and the image default applies, `0`. | Seconds between full-scan sweeps. 0 disables (full scans are usually on demand) (`scheduler.full_interval_secs`). |
| scheduler.mergeSweepIntervalSecs | string | `null` (unset): the key is left out and the image default applies, `3600`. | Seconds between full duplicate-reconciliation sweeps. 0 disables (`scheduler.merge_sweep_interval_secs`). |
| scheduler.mergeSweepMaxAutoMerges | string | `null` (unset): the key is left out and the image default applies, `200`. | Automatic merges permitted in a single sweep: the only bound on a destructive background action. Without it, a bad threshold or normalization rule could collapse the whole catalogue between two scheduler ticks (`scheduler.merge_sweep_max_auto_merges`). |
| scheduler.mergeSweepPairs | string | `null` (unset): the key is left out and the image default applies, `500`. | Newly-blocked duplicate pairs shortlisted per sweep (`scheduler.merge_sweep_pairs`). |
| scheduler.mergeSweepRecheck | string | `null` (unset): the key is left out and the image default applies, `500`. | Previously-distinct pairs reconsidered per sweep, least-recently-scored first (`scheduler.merge_sweep_recheck`). |
| scheduler.mergeSweepRequeue | string | `null` (unset): the key is left out and the image default applies, `500`. | Open queue rows re-scored per sweep, least-recently-scored first (`scheduler.merge_sweep_requeue`). |
| scheduler.mergeSweepRotationIntervalSecs | string | `null` (unset): the key is left out and the image default applies, `900`. | Seconds between rotation-only sweeps: the open queue and the recheck set, no discovery. 0 disables (`scheduler.merge_sweep_rotation_interval_secs`). |
| scheduler.reconcileIntervalSecs | string | `null` (unset): the key is left out and the image default applies, `300`. | Seconds between passes that reconcile `JetStream` against `scan_tasks`. 0 disables (`scheduler.reconcile_interval_secs`). |
| scheduler.recsysBatch | string | `null` (unset): the key is left out and the image default applies, `512`. | Series per streamed batch in a model build (`scheduler.recsys_batch`). |
| scheduler.recsysFullIntervalSecs | string | `null` (unset): the key is left out and the image default applies, `604800`. | Seconds between full recommendation-model rebuilds. 0 disables (`scheduler.recsys_full_interval_secs`). |
| scheduler.recsysIncrementalIntervalSecs | string | `null` (unset): the key is left out and the image default applies, `900`. | Seconds between incremental recommendation-model builds. 0 disables (`scheduler.recsys_incremental_interval_secs`). |
| scheduler.recsysIncrementalMax | string | `null` (unset): the key is left out and the image default applies, `20000`. | Ceiling on how many series one incremental build may touch (`scheduler.recsys_incremental_max`). |
| scheduler.runStaleAfterSecs | string | `null` (unset): the key is left out and the image default applies, `3600`. | How long an unfinished run keeps suppressing new runs of the same provider and mode (`scheduler.run_stale_after_secs`). |
| scheduler.scanHistoryPruneIntervalSecs | int | `7200` | Seconds between scan-history pruning passes. 0 disables (`scheduler.scan_history_prune_interval_secs`). |
| scheduler.scanHistoryRetentionDays | int | `14` | Days settled scan runs and their tasks are kept. 0 keeps them forever (`scheduler.scan_history_retention_days`). |
| scheduler.seriesBrowseVerifyIntervalSecs | int | `1800` | Seconds between passes that recompute a batch of series' browse keys and repair any whose stored projection disagrees. 0 disables (`scheduler.series_browse_verify_interval_secs`). |
| scheduler.unreadReconcileIntervalSecs | int | `3600` | Seconds between passes that re-verify stored unread figures against the live computation and repair any that drifted. 0 disables (`scheduler.unread_reconcile_interval_secs`). |
| scheduler.unreadUnlockIntervalSecs | int | `300` | Seconds between passes that recompute stored unread figures whose early-access unlock time has passed. 0 disables (`scheduler.unread_unlock_interval_secs`). |
| scheduler.watchlistImportResolveIntervalSecs | int | `3600` | Seconds between passes that retry imported watchlist entries still waiting for their series, attaching each one a scan has since brought into the catalogue. 0 disables (`scheduler.watchlist_import_resolve_interval_secs`). |
| security | object | `{"cors":{"allowCredentials":null,"allowedOrigins":null,"maxAgeSecs":null},"exposeApiDocs":null,"hsts":null,"hstsMaxAgeSecs":null,"maxBodyBytes":null,"requestTimeoutSecs":null,"securityHeaders":null,"trustRequestId":null}` | HTTP hardening shared by every service that serves an API: CORS, HSTS, body and time limits, response headers. |
| security.cors | object | `{"allowCredentials":null,"allowedOrigins":null,"maxAgeSecs":null}` | Cross-origin access. Left unset, no cross-origin request is allowed. |
| security.cors.allowCredentials | string | `null` (unset): the key is left out and the image default applies, `false`. | Allow credentialed cross-origin requests, carrying cookies or `Authorization`. Cannot be combined with a wildcard origin (`security.cors.allow_credentials`). |
| security.cors.allowedOrigins | string | `null` (unset): the key is left out and the image default applies, `[]`. | Exact origins allowed, such as `https://app.example.com`. Empty disables CORS (`security.cors.allowed_origins`). |
| security.cors.maxAgeSecs | string | `null` (unset): the key is left out and the image default applies, `0`. | `Access-Control-Max-Age`, in seconds (`security.cors.max_age_secs`). |
| security.exposeApiDocs | string | `null` (unset): the key is left out and the image default applies, `true`. | Serve the browsable API docs (`/scalar`) and the `OpenAPI` document (`security.expose_api_docs`). |
| security.hsts | string | `null` (unset): the key is left out and the image default applies, `false`. | Emit `Strict-Transport-Security`. Browsers ignore it over plain HTTP (`security.hsts`). |
| security.hstsMaxAgeSecs | string | `null` (unset): the key is left out and the image default applies, `63072000`. | `max-age` for the HSTS header, in seconds. The default is two years, the preload minimum (`security.hsts_max_age_secs`). |
| security.maxBodyBytes | string | `null` (unset): the key is left out and the image default applies, `1048576`. | Reject request bodies larger than this, in bytes, before they are buffered (`security.max_body_bytes`). |
| security.requestTimeoutSecs | string | `null` (unset): the key is left out and the image default applies, `30`. | Abort a request that has not produced a response within this many seconds (`security.request_timeout_secs`). |
| security.securityHeaders | string | `null` (unset): the key is left out and the image default applies, `true`. | Send the baseline set of hardening headers (`X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`, `Cross-Origin-Resource-Policy`) (`security.security_headers`). |
| security.trustRequestId | string | `null` (unset): the key is left out and the image default applies, `false`. | Accept an inbound `X-Request-Id` instead of minting one. Enable it only behind a trusted proxy, since a client-supplied id can poison log correlation (`security.trust_request_id`). |
| serviceAccount | object | `{"annotations":{},"create":true,"name":""}` | ServiceAccount every workload runs under. `create: false` with no `name` means the `default` one. |
| serviceAccount.annotations | object | `{}` | Additional annotations for the service account. |
| serviceAccount.create | bool | `true` | Whether to create a dedicated service account. One account is shared by every workload: nothing in TankoVault talks to the Kubernetes API, so per-service accounts would add objects without reducing any privilege. |
| serviceAccount.name | string | `""` | Custom service account name (auto-generated if empty). |
| services | object | `{"api":{"affinity":{},"autoscaling":{"enabled":false,"maxReplicas":10,"minReplicas":2,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-api","tag":"v17.0.1@sha256:485f816f21b14151c8fab5de943ae669d41dd2ed52d3bf6bc4bc7eec1e46d653"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":2,"resources":{"limits":{"memory":"1Gi"},"requests":{"cpu":"250m","memory":"512Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]},"challengeSolver":{"affinity":{},"autoscaling":{"enabled":false,"maxReplicas":4,"minReplicas":1,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-challenge-solver","tag":"v17.0.1@sha256:5a710ceb04a0e682c06af1e94a90b0a75350335fd14c9f0f3b41c2912866a102"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":1,"resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]},"controlPlane":{"affinity":{},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-control-plane","tag":"v17.0.1@sha256:ecd57d3b4a7ad5ff401f51dbc4a390b1965ba8d3aa17e22cdb5c83a161a7e673"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":1,"resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]},"frontend":{"affinity":{},"autoscaling":{"enabled":false,"maxReplicas":6,"minReplicas":2,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-frontend","tag":"v17.0.1@sha256:4cee38995a39b1149fdd80e55e5b125a01c2bc8173a7baa75700be567fbcf076"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":2,"resources":{"limits":{"memory":"256Mi"},"requests":{"cpu":"50m","memory":"128Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]},"notifier":{"affinity":{},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-notifier","tag":"v17.0.1@sha256:f8176558d2081ff4d722cbc3c4d034e6d1194b07c4360afca6fe62529eb40676"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":1,"resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]},"privacy":{"affinity":{},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-privacy","tag":"v17.0.1@sha256:68ded358689a920fa44c3d4bf5642d5749500ab58230b564db397f973d5fb96e"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":1,"resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]},"render":{"affinity":{},"autoscaling":{"enabled":false,"maxReplicas":4,"minReplicas":1,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null},"config":{},"enabled":false,"homeDir":"/home/nonroot","image":{"repository":"timschoenle/tankovault-render","tag":"v17.0.1@sha256:15f28cf6129c9967e3de36cdac4581464741aa2eebf4e8f2e1273176395accae"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":1,"resources":{"limits":{"memory":"2Gi"},"requests":{"cpu":"250m","memory":"512Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"shmSize":"1Gi","strategy":{},"tolerations":[],"topologySpreadConstraints":[]},"sync":{"affinity":{},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-sync","tag":"v17.0.1@sha256:83af75b2f2e460532caaab04e05fc1cb9f3d7c49456a9f6a0193642fda498b34"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":1,"resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]},"worker":{"affinity":{},"autoscaling":{"enabled":false,"maxReplicas":10,"minReplicas":2,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-worker","tag":"v17.0.1@sha256:5bc2b1b9904b3641ce47aec70152a4a9ed2799621baeb80c6c263609f1eee51a"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":2,"resources":{"limits":{"memory":"1Gi"},"requests":{"cpu":"250m","memory":"512Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]}}` | Per-service settings. Each block is merged over `defaults`, so any key from `defaults` may be repeated here for one service only. |
| services.api | object | `{"affinity":{},"autoscaling":{"enabled":false,"maxReplicas":10,"minReplicas":2,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-api","tag":"v17.0.1@sha256:485f816f21b14151c8fab5de943ae669d41dd2ed52d3bf6bc4bc7eec1e46d653"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":2,"resources":{"limits":{"memory":"1Gi"},"requests":{"cpu":"250m","memory":"512Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]}` | The axum REST edge: authentication, read models, write endpoints, administration and the server-sent scan feed. |
| services.api.affinity | object | `{}` | Explicit affinity rules for this service, overriding `defaults.affinity`. Wins over `podAntiAffinity` when set. |
| services.api.autoscaling | object | `{"enabled":false,"maxReplicas":10,"minReplicas":2,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null}` | HorizontalPodAutoscaler for this service. While it is enabled the Deployment renders no `replicas`, so `replicaCount` is ignored. |
| services.api.autoscaling.enabled | bool | `false` | Enable a HorizontalPodAutoscaler. |
| services.api.autoscaling.maxReplicas | int | `10` | Maximum replicas. |
| services.api.autoscaling.minReplicas | int | `2` | Minimum replicas. |
| services.api.autoscaling.targetCPUUtilizationPercentage | int | `80` | Target average CPU utilisation, percent. |
| services.api.autoscaling.targetMemoryUtilizationPercentage | string | `nil` | Target average memory utilisation, percent. |
| services.api.config | object | `{}` | Service-specific configuration, merged over the global `config` tree. |
| services.api.enabled | bool | `true` | Deploy the API. |
| services.api.image | object | `{"repository":"timschoenle/tankovault-api","tag":"v17.0.1@sha256:485f816f21b14151c8fab5de943ae669d41dd2ed52d3bf6bc4bc7eec1e46d653"}` | Repository and tag for this service. Registry and pull policy come from the top-level `image`. |
| services.api.image.repository | string | `"timschoenle/tankovault-api"` | Image repository. |
| services.api.image.tag | string | `"v17.0.1@sha256:485f816f21b14151c8fab5de943ae669d41dd2ed52d3bf6bc4bc7eec1e46d653"` | Image tag, pinned by digest. |
| services.api.nodeSelector | object | `{}` | Node selector for this service's pods, overriding `defaults.nodeSelector`. |
| services.api.podAntiAffinity | string | `""` | Pod anti-affinity across nodes for this service, overriding `defaults.podAntiAffinity`. Empty defers to the default. `soft` prefers spreading replicas, `hard` requires it. |
| services.api.podDisruptionBudget | object | `{"enabled":false,"maxUnavailable":null,"minAvailable":1}` | PodDisruptionBudget for this service's pods. |
| services.api.podDisruptionBudget.enabled | bool | `false` | Create a PodDisruptionBudget. |
| services.api.podDisruptionBudget.maxUnavailable | string | `nil` | Maximum unavailable pods. |
| services.api.podDisruptionBudget.minAvailable | int | `1` | Minimum available pods during voluntary disruption. |
| services.api.priorityClassName | string | `""` | Priority class for this service's pods, overriding `defaults.priorityClassName`. |
| services.api.replicaCount | int | `2` | Replica count, ignored when autoscaling is enabled. |
| services.api.resources | object | `{"limits":{"memory":"1Gi"},"requests":{"cpu":"250m","memory":"512Mi"}}` | Resource requests and limits. The API terminates every request and holds the recommender's working set, so it is the largest of the services. |
| services.api.resources.limits | object | `{"memory":"1Gi"}` | Resource limits. |
| services.api.resources.limits.memory | string | `"1Gi"` | Maximum allowed memory usage. |
| services.api.resources.requests | object | `{"cpu":"250m","memory":"512Mi"}` | Resource requests. |
| services.api.resources.requests.cpu | string | `"250m"` | Minimum CPU requested. |
| services.api.resources.requests.memory | string | `"512Mi"` | Minimum guaranteed memory allocation. |
| services.api.service | object | `{"annotations":{},"type":"ClusterIP"}` | The Service in front of this deployment. Its port is fixed by the chart, so only the type and the annotations are open. |
| services.api.service.annotations | object | `{}` | Extra Service annotations. |
| services.api.service.type | string | `"ClusterIP"` | Service type. |
| services.api.strategy | object | `{}` | Deployment update strategy for this service, overriding `defaults.strategy`. |
| services.api.tolerations | list | `[]` | Tolerations for this service's pods, overriding `defaults.tolerations`. |
| services.api.topologySpreadConstraints | list | `[]` | Topology spread constraints for this service's pods, overriding `defaults.topologySpreadConstraints`. |
| services.challengeSolver | object | `{"affinity":{},"autoscaling":{"enabled":false,"maxReplicas":4,"minReplicas":1,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-challenge-solver","tag":"v17.0.1@sha256:5a710ceb04a0e682c06af1e94a90b0a75350335fd14c9f0f3b41c2912866a102"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":1,"resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]}` | Modular bot-management bypass tier. Detects Cloudflare, JavaScript and Turnstile interstitials and delegates to a solver backend, TRAWL by default. |
| services.challengeSolver.affinity | object | `{}` | Explicit affinity rules for this service, overriding `defaults.affinity`. Wins over `podAntiAffinity` when set. |
| services.challengeSolver.autoscaling | object | `{"enabled":false,"maxReplicas":4,"minReplicas":1,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null}` | HorizontalPodAutoscaler for this service. While it is enabled the Deployment renders no `replicas`, so `replicaCount` is ignored. |
| services.challengeSolver.autoscaling.enabled | bool | `false` | Enable a HorizontalPodAutoscaler. |
| services.challengeSolver.autoscaling.maxReplicas | int | `4` | Maximum replicas. |
| services.challengeSolver.autoscaling.minReplicas | int | `1` | Minimum replicas. |
| services.challengeSolver.autoscaling.targetCPUUtilizationPercentage | int | `80` | Target average CPU utilisation, percent. |
| services.challengeSolver.autoscaling.targetMemoryUtilizationPercentage | string | `nil` | Target average memory utilisation, percent. |
| services.challengeSolver.config | object | `{}` | Service-specific configuration, merged over the global `config` tree. |
| services.challengeSolver.enabled | bool | `true` | Deploy the challenge solver. |
| services.challengeSolver.image | object | `{"repository":"timschoenle/tankovault-challenge-solver","tag":"v17.0.1@sha256:5a710ceb04a0e682c06af1e94a90b0a75350335fd14c9f0f3b41c2912866a102"}` | Repository and tag for this service. Registry and pull policy come from the top-level `image`. |
| services.challengeSolver.image.repository | string | `"timschoenle/tankovault-challenge-solver"` | Image repository. |
| services.challengeSolver.image.tag | string | `"v17.0.1@sha256:5a710ceb04a0e682c06af1e94a90b0a75350335fd14c9f0f3b41c2912866a102"` | Image tag, pinned by digest. |
| services.challengeSolver.nodeSelector | object | `{}` | Node selector for this service's pods, overriding `defaults.nodeSelector`. |
| services.challengeSolver.podAntiAffinity | string | `""` | Pod anti-affinity across nodes for this service, overriding `defaults.podAntiAffinity`. Empty defers to the default. `soft` prefers spreading replicas, `hard` requires it. |
| services.challengeSolver.podDisruptionBudget | object | `{"enabled":false,"maxUnavailable":null,"minAvailable":1}` | PodDisruptionBudget for this service's pods. |
| services.challengeSolver.podDisruptionBudget.enabled | bool | `false` | Create a PodDisruptionBudget. |
| services.challengeSolver.podDisruptionBudget.maxUnavailable | string | `nil` | Maximum unavailable pods. |
| services.challengeSolver.podDisruptionBudget.minAvailable | int | `1` | Minimum available pods during voluntary disruption. |
| services.challengeSolver.priorityClassName | string | `""` | Priority class for this service's pods, overriding `defaults.priorityClassName`. |
| services.challengeSolver.replicaCount | int | `1` | Replica count, ignored when autoscaling is enabled. |
| services.challengeSolver.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}}` | Resource requests and limits. The solver brokers work to the render tier or to TRAWL; it runs no browser itself. |
| services.challengeSolver.resources.limits | object | `{"memory":"512Mi"}` | Resource limits. |
| services.challengeSolver.resources.limits.memory | string | `"512Mi"` | Maximum allowed memory usage. |
| services.challengeSolver.resources.requests | object | `{"cpu":"100m","memory":"256Mi"}` | Resource requests. |
| services.challengeSolver.resources.requests.cpu | string | `"100m"` | Minimum CPU requested. |
| services.challengeSolver.resources.requests.memory | string | `"256Mi"` | Minimum guaranteed memory allocation. |
| services.challengeSolver.service | object | `{"annotations":{},"type":"ClusterIP"}` | The Service in front of this deployment. Its port is fixed by the chart, so only the type and the annotations are open. |
| services.challengeSolver.service.annotations | object | `{}` | Extra Service annotations. |
| services.challengeSolver.service.type | string | `"ClusterIP"` | Service type. Publishing this service exposes a privileged contract. |
| services.challengeSolver.strategy | object | `{}` | Deployment update strategy for this service, overriding `defaults.strategy`. |
| services.challengeSolver.tolerations | list | `[]` | Tolerations for this service's pods, overriding `defaults.tolerations`. |
| services.challengeSolver.topologySpreadConstraints | list | `[]` | Topology spread constraints for this service's pods, overriding `defaults.topologySpreadConstraints`. |
| services.controlPlane | object | `{"affinity":{},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-control-plane","tag":"v17.0.1@sha256:ecd57d3b4a7ad5ff401f51dbc4a390b1965ba8d3aa17e22cdb5c83a161a7e673"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":1,"resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]}` | The singleton scheduler: run planning, task distribution and provider health. Safe to run with more than one replica — it elects a leader through Redis, and falls open to sole-leader when Redis is absent. |
| services.controlPlane.affinity | object | `{}` | Explicit affinity rules for this service, overriding `defaults.affinity`. Wins over `podAntiAffinity` when set. |
| services.controlPlane.config | object | `{}` | Service-specific configuration, merged over the global `config` tree. |
| services.controlPlane.enabled | bool | `true` | Deploy the control plane. |
| services.controlPlane.image | object | `{"repository":"timschoenle/tankovault-control-plane","tag":"v17.0.1@sha256:ecd57d3b4a7ad5ff401f51dbc4a390b1965ba8d3aa17e22cdb5c83a161a7e673"}` | Repository and tag for this service. Registry and pull policy come from the top-level `image`. |
| services.controlPlane.image.repository | string | `"timschoenle/tankovault-control-plane"` | Image repository. |
| services.controlPlane.image.tag | string | `"v17.0.1@sha256:ecd57d3b4a7ad5ff401f51dbc4a390b1965ba8d3aa17e22cdb5c83a161a7e673"` | Image tag, pinned by digest. |
| services.controlPlane.nodeSelector | object | `{}` | Node selector for this service's pods, overriding `defaults.nodeSelector`. |
| services.controlPlane.podAntiAffinity | string | `""` | Pod anti-affinity across nodes for this service, overriding `defaults.podAntiAffinity`. Empty defers to the default. `soft` prefers spreading replicas, `hard` requires it. |
| services.controlPlane.podDisruptionBudget | object | `{"enabled":false,"maxUnavailable":null,"minAvailable":1}` | PodDisruptionBudget for this service's pods. |
| services.controlPlane.podDisruptionBudget.enabled | bool | `false` | Create a PodDisruptionBudget. |
| services.controlPlane.podDisruptionBudget.maxUnavailable | string | `nil` | Maximum unavailable pods. |
| services.controlPlane.podDisruptionBudget.minAvailable | int | `1` | Minimum available pods during voluntary disruption. |
| services.controlPlane.priorityClassName | string | `""` | Priority class for this service's pods, overriding `defaults.priorityClassName`. |
| services.controlPlane.replicaCount | int | `1` | Replica count. |
| services.controlPlane.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}}` | Resource requests and limits. The control plane schedules work and holds no per-request state. |
| services.controlPlane.resources.limits | object | `{"memory":"512Mi"}` | Resource limits. |
| services.controlPlane.resources.limits.memory | string | `"512Mi"` | Maximum allowed memory usage. |
| services.controlPlane.resources.requests | object | `{"cpu":"100m","memory":"256Mi"}` | Resource requests. |
| services.controlPlane.resources.requests.cpu | string | `"100m"` | Minimum CPU requested. |
| services.controlPlane.resources.requests.memory | string | `"256Mi"` | Minimum guaranteed memory allocation. |
| services.controlPlane.service | object | `{"annotations":{},"type":"ClusterIP"}` | The Service in front of this deployment. Its port is fixed by the chart, so only the type and the annotations are open. |
| services.controlPlane.service.annotations | object | `{}` | Extra Service annotations. |
| services.controlPlane.service.type | string | `"ClusterIP"` | Service type. Publishing this service exposes a privileged contract; the chart refuses anything but `ClusterIP` unless `allowUnsafeExposure` is set. |
| services.controlPlane.strategy | object | `{}` | Deployment update strategy for this service, overriding `defaults.strategy`. |
| services.controlPlane.tolerations | list | `[]` | Tolerations for this service's pods, overriding `defaults.tolerations`. |
| services.controlPlane.topologySpreadConstraints | list | `[]` | Topology spread constraints for this service's pods, overriding `defaults.topologySpreadConstraints`. |
| services.frontend | object | `{"affinity":{},"autoscaling":{"enabled":false,"maxReplicas":6,"minReplicas":2,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-frontend","tag":"v17.0.1@sha256:4cee38995a39b1149fdd80e55e5b125a01c2bc8173a7baa75700be567fbcf076"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":2,"resources":{"limits":{"memory":"256Mi"},"requests":{"cpu":"50m","memory":"128Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]}` | The Dioxus WASM SPA and its axum server. It serves the client and reverse-proxies `/v1/*` to the API, so this single origin is all a browser needs — which is why it is the only service the ingress exposes. |
| services.frontend.affinity | object | `{}` | Explicit affinity rules for this service, overriding `defaults.affinity`. Wins over `podAntiAffinity` when set. |
| services.frontend.autoscaling | object | `{"enabled":false,"maxReplicas":6,"minReplicas":2,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null}` | HorizontalPodAutoscaler for this service. While it is enabled the Deployment renders no `replicas`, so `replicaCount` is ignored. |
| services.frontend.autoscaling.enabled | bool | `false` | Enable a HorizontalPodAutoscaler. |
| services.frontend.autoscaling.maxReplicas | int | `6` | Maximum replicas. |
| services.frontend.autoscaling.minReplicas | int | `2` | Minimum replicas. |
| services.frontend.autoscaling.targetCPUUtilizationPercentage | int | `80` | Target average CPU utilisation, percent. Null disables the CPU metric. |
| services.frontend.autoscaling.targetMemoryUtilizationPercentage | string | `nil` | Target average memory utilisation, percent. Null disables the memory metric. |
| services.frontend.config | object | `{}` | Service-specific configuration, merged over the global `config` tree for this service only. Rendered into this service's own TOML fragment. |
| services.frontend.enabled | bool | `true` | Deploy the frontend. |
| services.frontend.image | object | `{"repository":"timschoenle/tankovault-frontend","tag":"v17.0.1@sha256:4cee38995a39b1149fdd80e55e5b125a01c2bc8173a7baa75700be567fbcf076"}` | Repository and tag for this service. Registry and pull policy come from the top-level `image`. |
| services.frontend.image.repository | string | `"timschoenle/tankovault-frontend"` | Image repository. |
| services.frontend.image.tag | string | `"v17.0.1@sha256:4cee38995a39b1149fdd80e55e5b125a01c2bc8173a7baa75700be567fbcf076"` | Image tag, pinned by digest. |
| services.frontend.nodeSelector | object | `{}` | Node selector for this service's pods, overriding `defaults.nodeSelector`. |
| services.frontend.podAntiAffinity | string | `""` | Pod anti-affinity across nodes for this service, overriding `defaults.podAntiAffinity`. Empty defers to the default. `soft` prefers spreading replicas, `hard` requires it. |
| services.frontend.podDisruptionBudget | object | `{"enabled":false,"maxUnavailable":null,"minAvailable":1}` | PodDisruptionBudget for this service's pods. |
| services.frontend.podDisruptionBudget.enabled | bool | `false` | Create a PodDisruptionBudget. |
| services.frontend.podDisruptionBudget.maxUnavailable | string | `nil` | Maximum unavailable pods. Mutually exclusive with `minAvailable`. |
| services.frontend.podDisruptionBudget.minAvailable | int | `1` | Minimum available pods during voluntary disruption. |
| services.frontend.priorityClassName | string | `""` | Priority class for this service's pods, overriding `defaults.priorityClassName`. |
| services.frontend.replicaCount | int | `2` | Replica count, ignored when autoscaling is enabled. |
| services.frontend.resources | object | `{"limits":{"memory":"256Mi"},"requests":{"cpu":"50m","memory":"128Mi"}}` | Resource requests and limits. The frontend serves static assets and proxies `/v1/*`; it does no work proportional to library size. |
| services.frontend.resources.limits | object | `{"memory":"256Mi"}` | Resource limits. |
| services.frontend.resources.limits.memory | string | `"256Mi"` | Maximum allowed memory usage. |
| services.frontend.resources.requests | object | `{"cpu":"50m","memory":"128Mi"}` | Resource requests. |
| services.frontend.resources.requests.cpu | string | `"50m"` | Minimum CPU requested. |
| services.frontend.resources.requests.memory | string | `"128Mi"` | Minimum guaranteed memory allocation. |
| services.frontend.service | object | `{"annotations":{},"type":"ClusterIP"}` | The Service in front of this deployment. Its port is fixed by the chart, so only the type and the annotations are open. |
| services.frontend.service.annotations | object | `{}` | Extra Service annotations. |
| services.frontend.service.type | string | `"ClusterIP"` | Service type. The frontend is the one service it is safe to publish directly. |
| services.frontend.strategy | object | `{}` | Deployment update strategy for this service, overriding `defaults.strategy`. |
| services.frontend.tolerations | list | `[]` | Tolerations for this service's pods, overriding `defaults.tolerations`. |
| services.frontend.topologySpreadConstraints | list | `[]` | Topology spread constraints for this service's pods, overriding `defaults.topologySpreadConstraints`. |
| services.notifier | object | `{"affinity":{},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-notifier","tag":"v17.0.1@sha256:f8176558d2081ff4d722cbc3c4d034e6d1194b07c4360afca6fe62529eb40676"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":1,"resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]}` | Distributes new-chapter notifications to users over email, Discord and generic webhooks. |
| services.notifier.affinity | object | `{}` | Explicit affinity rules for this service, overriding `defaults.affinity`. Wins over `podAntiAffinity` when set. |
| services.notifier.config | object | `{}` | Service-specific configuration, merged over the global `config` tree. |
| services.notifier.enabled | bool | `true` | Deploy the notifier. |
| services.notifier.image | object | `{"repository":"timschoenle/tankovault-notifier","tag":"v17.0.1@sha256:f8176558d2081ff4d722cbc3c4d034e6d1194b07c4360afca6fe62529eb40676"}` | Repository and tag for this service. Registry and pull policy come from the top-level `image`. |
| services.notifier.image.repository | string | `"timschoenle/tankovault-notifier"` | Image repository. |
| services.notifier.image.tag | string | `"v17.0.1@sha256:f8176558d2081ff4d722cbc3c4d034e6d1194b07c4360afca6fe62529eb40676"` | Image tag, pinned by digest. |
| services.notifier.nodeSelector | object | `{}` | Node selector for this service's pods, overriding `defaults.nodeSelector`. |
| services.notifier.podAntiAffinity | string | `""` | Pod anti-affinity across nodes for this service, overriding `defaults.podAntiAffinity`. Empty defers to the default. `soft` prefers spreading replicas, `hard` requires it. |
| services.notifier.podDisruptionBudget | object | `{"enabled":false,"maxUnavailable":null,"minAvailable":1}` | PodDisruptionBudget for this service's pods. |
| services.notifier.podDisruptionBudget.enabled | bool | `false` | Create a PodDisruptionBudget. |
| services.notifier.podDisruptionBudget.maxUnavailable | string | `nil` | Maximum unavailable pods. |
| services.notifier.podDisruptionBudget.minAvailable | int | `1` | Minimum available pods during voluntary disruption. |
| services.notifier.priorityClassName | string | `""` | Priority class for this service's pods, overriding `defaults.priorityClassName`. |
| services.notifier.replicaCount | int | `1` | Replica count. One by default; upstream runs this tier as a singleton. |
| services.notifier.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}}` | Resource requests and limits. The notifier renders templates and speaks SMTP and HTTP; its footprint is bounded by the outbound queue. |
| services.notifier.resources.limits | object | `{"memory":"512Mi"}` | Resource limits. |
| services.notifier.resources.limits.memory | string | `"512Mi"` | Maximum allowed memory usage. |
| services.notifier.resources.requests | object | `{"cpu":"100m","memory":"256Mi"}` | Resource requests. |
| services.notifier.resources.requests.cpu | string | `"100m"` | Minimum CPU requested. |
| services.notifier.resources.requests.memory | string | `"256Mi"` | Minimum guaranteed memory allocation. |
| services.notifier.service | object | `{"annotations":{},"type":"ClusterIP"}` | The Service in front of this deployment. Its port is fixed by the chart, so only the type and the annotations are open. |
| services.notifier.service.annotations | object | `{}` | Extra Service annotations. |
| services.notifier.service.type | string | `"ClusterIP"` | Service type. |
| services.notifier.strategy | object | `{}` | Deployment update strategy for this service, overriding `defaults.strategy`. |
| services.notifier.tolerations | list | `[]` | Tolerations for this service's pods, overriding `defaults.tolerations`. |
| services.notifier.topologySpreadConstraints | list | `[]` | Topology spread constraints for this service's pods, overriding `defaults.topologySpreadConstraints`. |
| services.privacy | object | `{"affinity":{},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-privacy","tag":"v17.0.1@sha256:68ded358689a920fa44c3d4bf5642d5749500ab58230b564db397f973d5fb96e"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":1,"resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]}` | Runs GDPR export and erasure jobs (TankoVault v12). Connects to PostgreSQL as its own role, to the API's Redis to erase a subject's keys there, and to NATS only to announce a finished export. Serves nothing but its ops listener. |
| services.privacy.affinity | object | `{}` | Explicit affinity rules for this service, overriding `defaults.affinity`. Wins over `podAntiAffinity` when set. |
| services.privacy.config | object | `{}` | Service-specific configuration, merged over the global `config` tree. |
| services.privacy.enabled | bool | `true` | Deploy the privacy service, which runs personal-data export and erasure jobs, the erasure ledger and scheduled restriction lifts. Off leaves `privacy.async_export` and `privacy.async_erasure` jobs queued forever and restriction lifts unapplied. |
| services.privacy.image | object | `{"repository":"timschoenle/tankovault-privacy","tag":"v17.0.1@sha256:68ded358689a920fa44c3d4bf5642d5749500ab58230b564db397f973d5fb96e"}` | Repository and tag for this service. Registry and pull policy come from the top-level `image`. |
| services.privacy.image.repository | string | `"timschoenle/tankovault-privacy"` | Image repository. |
| services.privacy.image.tag | string | `"v17.0.1@sha256:68ded358689a920fa44c3d4bf5642d5749500ab58230b564db397f973d5fb96e"` | Image tag, pinned by digest. |
| services.privacy.nodeSelector | object | `{}` | Node selector for this service's pods, overriding `defaults.nodeSelector`. |
| services.privacy.podAntiAffinity | string | `""` | Pod anti-affinity across nodes for this service, overriding `defaults.podAntiAffinity`. Empty defers to the default. `soft` prefers spreading replicas, `hard` requires it. |
| services.privacy.podDisruptionBudget | object | `{"enabled":false,"maxUnavailable":null,"minAvailable":1}` | PodDisruptionBudget for this service's pods. |
| services.privacy.podDisruptionBudget.enabled | bool | `false` | Create a PodDisruptionBudget. |
| services.privacy.podDisruptionBudget.maxUnavailable | string | `nil` | Maximum unavailable pods. |
| services.privacy.podDisruptionBudget.minAvailable | int | `1` | Minimum available pods during voluntary disruption. |
| services.privacy.priorityClassName | string | `""` | Priority class for this service's pods, overriding `defaults.priorityClassName`. |
| services.privacy.replicaCount | int | `1` | Replica count. Tasks are leased and every sweep is safe on every replica, so it scales; with `privacy.blob.persistence.accessModes: [ReadWriteOnce]` the chart refuses more than one. |
| services.privacy.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}}` | Resource requests and limits. Upstream's compose stack caps it at 512Mi; memory grows with `privacy.concurrency` and `privacy.partBytes`. |
| services.privacy.resources.limits | object | `{"memory":"512Mi"}` | Resource limits. |
| services.privacy.resources.limits.memory | string | `"512Mi"` | Maximum allowed memory usage. |
| services.privacy.resources.requests | object | `{"cpu":"100m","memory":"256Mi"}` | Resource requests. |
| services.privacy.resources.requests.cpu | string | `"100m"` | Minimum CPU requested. |
| services.privacy.resources.requests.memory | string | `"256Mi"` | Minimum guaranteed memory allocation. |
| services.privacy.service | object | `{"annotations":{},"type":"ClusterIP"}` | The Service in front of this deployment. Its port is fixed by the chart, so only the type and the annotations are open. |
| services.privacy.service.annotations | object | `{}` | Extra Service annotations. |
| services.privacy.service.type | string | `"ClusterIP"` | Service type. |
| services.privacy.strategy | object | `{}` | Deployment update strategy for this service, overriding `defaults.strategy`. |
| services.privacy.tolerations | list | `[]` | Tolerations for this service's pods, overriding `defaults.tolerations`. |
| services.privacy.topologySpreadConstraints | list | `[]` | Topology spread constraints for this service's pods, overriding `defaults.topologySpreadConstraints`. |
| services.render | object | `{"affinity":{},"autoscaling":{"enabled":false,"maxReplicas":4,"minReplicas":1,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null},"config":{},"enabled":false,"homeDir":"/home/nonroot","image":{"repository":"timschoenle/tankovault-render","tag":"v17.0.1@sha256:15f28cf6129c9967e3de36cdac4581464741aa2eebf4e8f2e1273176395accae"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":1,"resources":{"limits":{"memory":"2Gi"},"requests":{"cpu":"250m","memory":"512Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"shmSize":"1Gi","strategy":{},"tolerations":[],"topologySpreadConstraints":[]}` | Optional headless-browser tier for JavaScript-rendered pages; doubles as a solver backend. This is the one service not built on `scratch`: it is a Debian base driving a real Chromium, so it needs writable scratch space and a shared-memory volume. |
| services.render.affinity | object | `{}` | Explicit affinity rules for this service, overriding `defaults.affinity`. Wins over `podAntiAffinity` when set. |
| services.render.autoscaling | object | `{"enabled":false,"maxReplicas":4,"minReplicas":1,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null}` | HorizontalPodAutoscaler for this service. While it is enabled the Deployment renders no `replicas`, so `replicaCount` is ignored. |
| services.render.autoscaling.enabled | bool | `false` | Enable a HorizontalPodAutoscaler. |
| services.render.autoscaling.maxReplicas | int | `4` | Maximum replicas. |
| services.render.autoscaling.minReplicas | int | `1` | Minimum replicas. |
| services.render.autoscaling.targetCPUUtilizationPercentage | int | `80` | Target average CPU utilisation, percent. |
| services.render.autoscaling.targetMemoryUtilizationPercentage | string | `nil` | Target average memory utilisation, percent. |
| services.render.config | object | `{}` | Service-specific configuration, merged over the global `config` tree. |
| services.render.enabled | bool | `false` | Deploy the render tier. |
| services.render.homeDir | string | `"/home/nonroot"` | Home directory of the image's nonroot user, mounted as a writable emptyDir. Chromium writes its profile and crashpad database here; when it is not writable the failure surfaces as a misleading `--database is required` error. |
| services.render.image | object | `{"repository":"timschoenle/tankovault-render","tag":"v17.0.1@sha256:15f28cf6129c9967e3de36cdac4581464741aa2eebf4e8f2e1273176395accae"}` | Repository and tag for this service. Registry and pull policy come from the top-level `image`. |
| services.render.image.repository | string | `"timschoenle/tankovault-render"` | Image repository. |
| services.render.image.tag | string | `"v17.0.1@sha256:15f28cf6129c9967e3de36cdac4581464741aa2eebf4e8f2e1273176395accae"` | Image tag, pinned by digest. |
| services.render.nodeSelector | object | `{}` | Node selector for this service's pods, overriding `defaults.nodeSelector`. |
| services.render.podAntiAffinity | string | `""` | Pod anti-affinity across nodes for this service, overriding `defaults.podAntiAffinity`. Empty defers to the default. `soft` prefers spreading replicas, `hard` requires it. |
| services.render.podDisruptionBudget | object | `{"enabled":false,"maxUnavailable":null,"minAvailable":1}` | PodDisruptionBudget for this service's pods. |
| services.render.podDisruptionBudget.enabled | bool | `false` | Create a PodDisruptionBudget. |
| services.render.podDisruptionBudget.maxUnavailable | string | `nil` | Maximum unavailable pods. |
| services.render.podDisruptionBudget.minAvailable | int | `1` | Minimum available pods during voluntary disruption. |
| services.render.priorityClassName | string | `""` | Priority class for this service's pods, overriding `defaults.priorityClassName`. |
| services.render.replicaCount | int | `1` | Replica count, ignored when autoscaling is enabled. |
| services.render.resources | object | `{"limits":{"memory":"2Gi"},"requests":{"cpu":"250m","memory":"512Mi"}}` | Resource requests and limits. Chromium needs far more headroom than the rest of the stack, and the memory limit is what keeps a runaway renderer off the node. |
| services.render.resources.limits | object | `{"memory":"2Gi"}` | Resource limits. |
| services.render.resources.limits.memory | string | `"2Gi"` | Memory limit. |
| services.render.resources.requests | object | `{"cpu":"250m","memory":"512Mi"}` | Resource requests. |
| services.render.resources.requests.cpu | string | `"250m"` | CPU request. |
| services.render.resources.requests.memory | string | `"512Mi"` | Memory request. |
| services.render.service | object | `{"annotations":{},"type":"ClusterIP"}` | The Service in front of this deployment. Its port is fixed by the chart, so only the type and the annotations are open. |
| services.render.service.annotations | object | `{}` | Extra Service annotations. |
| services.render.service.type | string | `"ClusterIP"` | Service type. Publishing this service exposes a privileged contract. |
| services.render.shmSize | string | `"1Gi"` | Size of the `/dev/shm` in-memory volume. Chromium crashes with cryptic renderer failures on the 64Mi Kubernetes default. |
| services.render.strategy | object | `{}` | Deployment update strategy for this service, overriding `defaults.strategy`. |
| services.render.tolerations | list | `[]` | Tolerations for this service's pods, overriding `defaults.tolerations`. |
| services.render.topologySpreadConstraints | list | `[]` | Topology spread constraints for this service's pods, overriding `defaults.topologySpreadConstraints`. |
| services.sync | object | `{"affinity":{},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-sync","tag":"v17.0.1@sha256:83af75b2f2e460532caaab04e05fc1cb9f3d7c49456a9f6a0193642fda498b34"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":1,"resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]}` | Bidirectional AniList integration and metadata enrichment. |
| services.sync.affinity | object | `{}` | Explicit affinity rules for this service, overriding `defaults.affinity`. Wins over `podAntiAffinity` when set. |
| services.sync.config | object | `{}` | Service-specific configuration, merged over the global `config` tree. |
| services.sync.enabled | bool | `true` | Deploy the sync service. Requires the `anilist` credentials. |
| services.sync.image | object | `{"repository":"timschoenle/tankovault-sync","tag":"v17.0.1@sha256:83af75b2f2e460532caaab04e05fc1cb9f3d7c49456a9f6a0193642fda498b34"}` | Repository and tag for this service. Registry and pull policy come from the top-level `image`. |
| services.sync.image.repository | string | `"timschoenle/tankovault-sync"` | Image repository. |
| services.sync.image.tag | string | `"v17.0.1@sha256:83af75b2f2e460532caaab04e05fc1cb9f3d7c49456a9f6a0193642fda498b34"` | Image tag, pinned by digest. |
| services.sync.nodeSelector | object | `{}` | Node selector for this service's pods, overriding `defaults.nodeSelector`. |
| services.sync.podAntiAffinity | string | `""` | Pod anti-affinity across nodes for this service, overriding `defaults.podAntiAffinity`. Empty defers to the default. `soft` prefers spreading replicas, `hard` requires it. |
| services.sync.podDisruptionBudget | object | `{"enabled":false,"maxUnavailable":null,"minAvailable":1}` | PodDisruptionBudget for this service's pods. |
| services.sync.podDisruptionBudget.enabled | bool | `false` | Create a PodDisruptionBudget. |
| services.sync.podDisruptionBudget.maxUnavailable | string | `nil` | Maximum unavailable pods. |
| services.sync.podDisruptionBudget.minAvailable | int | `1` | Minimum available pods during voluntary disruption. |
| services.sync.priorityClassName | string | `""` | Priority class for this service's pods, overriding `defaults.priorityClassName`. |
| services.sync.replicaCount | int | `1` | Replica count. One by default: the reconcile loop is interval-driven and has no leader election, so extra replicas duplicate outbound AniList calls. |
| services.sync.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}}` | Resource requests and limits. Sync reconciles against AniList in batches. |
| services.sync.resources.limits | object | `{"memory":"512Mi"}` | Resource limits. |
| services.sync.resources.limits.memory | string | `"512Mi"` | Maximum allowed memory usage. |
| services.sync.resources.requests | object | `{"cpu":"100m","memory":"256Mi"}` | Resource requests. |
| services.sync.resources.requests.cpu | string | `"100m"` | Minimum CPU requested. |
| services.sync.resources.requests.memory | string | `"256Mi"` | Minimum guaranteed memory allocation. |
| services.sync.service | object | `{"annotations":{},"type":"ClusterIP"}` | The Service in front of this deployment. Its port is fixed by the chart, so only the type and the annotations are open. |
| services.sync.service.annotations | object | `{}` | Extra Service annotations. |
| services.sync.service.type | string | `"ClusterIP"` | Service type. Publishing this service exposes a privileged contract. |
| services.sync.strategy | object | `{}` | Deployment update strategy for this service, overriding `defaults.strategy`. |
| services.sync.tolerations | list | `[]` | Tolerations for this service's pods, overriding `defaults.tolerations`. |
| services.sync.topologySpreadConstraints | list | `[]` | Topology spread constraints for this service's pods, overriding `defaults.topologySpreadConstraints`. |
| services.worker | object | `{"affinity":{},"autoscaling":{"enabled":false,"maxReplicas":10,"minReplicas":2,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null},"config":{},"enabled":true,"image":{"repository":"timschoenle/tankovault-worker","tag":"v17.0.1@sha256:5bc2b1b9904b3641ce47aec70152a4a9ed2799621baeb80c6c263609f1eee51a"},"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","replicaCount":2,"resources":{"limits":{"memory":"1Gi"},"requests":{"cpu":"250m","memory":"512Mi"}},"service":{"annotations":{},"type":"ClusterIP"},"strategy":{},"tolerations":[],"topologySpreadConstraints":[]}` | Fetches and parses provider data through the adapters and upserts chapter and metadata changes. Scales horizontally for free: replicas join one NATS JetStream consumer group. |
| services.worker.affinity | object | `{}` | Explicit affinity rules for this service, overriding `defaults.affinity`. Wins over `podAntiAffinity` when set. |
| services.worker.autoscaling | object | `{"enabled":false,"maxReplicas":10,"minReplicas":2,"targetCPUUtilizationPercentage":80,"targetMemoryUtilizationPercentage":null}` | HorizontalPodAutoscaler for this service. While it is enabled the Deployment renders no `replicas`, so `replicaCount` is ignored. |
| services.worker.autoscaling.enabled | bool | `false` | Enable a HorizontalPodAutoscaler. |
| services.worker.autoscaling.maxReplicas | int | `10` | Maximum replicas. |
| services.worker.autoscaling.minReplicas | int | `2` | Minimum replicas. |
| services.worker.autoscaling.targetCPUUtilizationPercentage | int | `80` | Target average CPU utilisation, percent. |
| services.worker.autoscaling.targetMemoryUtilizationPercentage | string | `nil` | Target average memory utilisation, percent. |
| services.worker.config | object | `{}` | Service-specific configuration, merged over the global `config` tree. |
| services.worker.enabled | bool | `true` | Deploy the worker. |
| services.worker.image | object | `{"repository":"timschoenle/tankovault-worker","tag":"v17.0.1@sha256:5bc2b1b9904b3641ce47aec70152a4a9ed2799621baeb80c6c263609f1eee51a"}` | Repository and tag for this service. Registry and pull policy come from the top-level `image`. |
| services.worker.image.repository | string | `"timschoenle/tankovault-worker"` | Image repository. |
| services.worker.image.tag | string | `"v17.0.1@sha256:5bc2b1b9904b3641ce47aec70152a4a9ed2799621baeb80c6c263609f1eee51a"` | Image tag, pinned by digest. |
| services.worker.nodeSelector | object | `{}` | Node selector for this service's pods, overriding `defaults.nodeSelector`. |
| services.worker.podAntiAffinity | string | `""` | Pod anti-affinity across nodes for this service, overriding `defaults.podAntiAffinity`. Empty defers to the default. `soft` prefers spreading replicas, `hard` requires it. |
| services.worker.podDisruptionBudget | object | `{"enabled":false,"maxUnavailable":null,"minAvailable":1}` | PodDisruptionBudget for this service's pods. |
| services.worker.podDisruptionBudget.enabled | bool | `false` | Create a PodDisruptionBudget. |
| services.worker.podDisruptionBudget.maxUnavailable | string | `nil` | Maximum unavailable pods. |
| services.worker.podDisruptionBudget.minAvailable | int | `1` | Minimum available pods during voluntary disruption. |
| services.worker.priorityClassName | string | `""` | Priority class for this service's pods, overriding `defaults.priorityClassName`. |
| services.worker.replicaCount | int | `2` | Replica count, ignored when autoscaling is enabled. |
| services.worker.resources | object | `{"limits":{"memory":"1Gi"},"requests":{"cpu":"250m","memory":"512Mi"}}` | Resource requests and limits. The worker fetches and parses provider pages, which is the chart's most memory-hungry non-browser tier. |
| services.worker.resources.limits | object | `{"memory":"1Gi"}` | Resource limits. |
| services.worker.resources.limits.memory | string | `"1Gi"` | Maximum allowed memory usage. |
| services.worker.resources.requests | object | `{"cpu":"250m","memory":"512Mi"}` | Resource requests. |
| services.worker.resources.requests.cpu | string | `"250m"` | Minimum CPU requested. |
| services.worker.resources.requests.memory | string | `"512Mi"` | Minimum guaranteed memory allocation. |
| services.worker.service | object | `{"annotations":{},"type":"ClusterIP"}` | The Service in front of this deployment. Its port is fixed by the chart, so only the type and the annotations are open. |
| services.worker.service.annotations | object | `{}` | Extra Service annotations. |
| services.worker.service.type | string | `"ClusterIP"` | Service type. |
| services.worker.strategy | object | `{}` | Deployment update strategy for this service, overriding `defaults.strategy`. |
| services.worker.tolerations | list | `[]` | Tolerations for this service's pods, overriding `defaults.tolerations`. |
| services.worker.topologySpreadConstraints | list | `[]` | Topology spread constraints for this service's pods, overriding `defaults.topologySpreadConstraints`. |
| solver | object | `{"backend":null,"maxTimeoutMs":null,"sessionTtlSecs":null}` | The challenge-solver backend and its timeouts, read by `challengeSolver`. |
| solver.backend | string | `null` (unset): the key is left out and the image default applies, `trawl`. | Back-end selector; only `trawl` is wired today (`solver.backend`). |
| solver.maxTimeoutMs | string | `null` (unset): the key is left out and the image default applies, `60000`. | Ceiling on one solve attempt, in milliseconds. A challenge still standing at the end of it is reported unsolved, which the caller treats as retryable (`solver.max_timeout_ms`). |
| solver.sessionTtlSecs | string | `null` (unset): the key is left out and the image default applies, `900`. | How long *this* deployment caches a solved session for. Independent of TRAWL's own `SESSION_TTL_SECONDS`, which governs the cookie jar it replays internally (`solver.session_ttl_secs`). |
| statementTimeouts | object | `{"adminMaxConnections":5,"adminSecs":60,"interactiveSecs":30}` | The `statement_timeouts` settings. |
| statementTimeouts.adminMaxConnections | int | `5` | Connections the admin pool may hold, on top of `database.max_connections` (`statement_timeouts.admin_max_connections`). |
| statementTimeouts.adminSecs | int | `60` | Seconds one statement may run on a `/v1/admin` route or in the API's background sweeps. `0` removes the ceiling (`statement_timeouts.admin_secs`). |
| statementTimeouts.interactiveSecs | int | `30` | Seconds one statement may run on every non-admin route: `/v1/me`, the public catalogue and sign-in. `0` removes the ceiling (`statement_timeouts.interactive_secs`). |
| telemetry | object | `{"jsonLogs":null,"logFilter":null,"sentry":{"attachStacktraces":true,"breadcrumbLevel":"info","captureLevel":"error","debug":false,"dsn":"","enabled":false,"environment":"","httpTransactions":true,"maxBreadcrumbs":100,"release":"","sampleRate":1,"sendDefaultPii":false,"serverName":"","shutdownTimeoutSecs":2,"spanAttributes":false,"tracesSampleRate":0}}` | Process-level telemetry. Unlike almost everything under `config`, what is set here is installed once as a service boots rather than re-read from the mounted ConfigMap, so a change takes effect on the next restart instead of within the kubelet's refresh interval. `configReload.rolloutOnChange` is what turns a change here into a rollout. |
| telemetry.jsonLogs | string | `null` (unset): the key is left out and the image default applies, `false`. | Emit structured JSON logs, for production, in place of the human-readable format (`telemetry.json_logs`). |
| telemetry.logFilter | string | `null` (unset): the key is left out and the image default applies, `info`. | `tracing` filter directives, such as `info,tankovault=debug`. `RUST_LOG` wins when set (`telemetry.log_filter`). |
| telemetry.sentry | object | `{"attachStacktraces":true,"breadcrumbLevel":"info","captureLevel":"error","debug":false,"dsn":"","enabled":false,"environment":"","httpTransactions":true,"maxBreadcrumbs":100,"release":"","sampleRate":1,"sendDefaultPii":false,"serverName":"","shutdownTimeoutSecs":2,"spanAttributes":false,"tracesSampleRate":0}` | Sentry error reporting and distributed tracing. **Off**, and wholly inert while it is: no client, no panic hook and no layer is installed, and nothing leaves the process.  Switched on, every enabled service is given the same block, and that is deliberate. One reader action is one trace across the whole tier — the id rides the proxy hop the frontend opens to the API, every call the API makes to `control-plane`, `sync` and `worker`, every NATS message the broker delivers, and every solve the worker sends to `challenge-solver` and `render`. A service set differently does not drop out of a trace someone else started, but it is the only place a trace of its own can begin, so the switch belongs to the release rather than to each service. Where one genuinely has to differ, override it through `services.<name>.config.telemetry.sentry.<key>`, which outranks everything here.  Two things this chart deliberately does not do for you. It never reads the DSN, so it cannot open the NetworkPolicies for the ingest host: `frontend`, `control-plane` and `challenge-solver` are granted no egress beyond the cluster at all, and the other five are granted only `networkPolicy.internetCidrs`. Name the ingest endpoint in `networkPolicy.extraEgress`, or in `networkPolicy.cilium.egress.toFQDNs` where a name can be expressed, or events are lost without a word — an SDK that cannot reach its endpoint queues and discards rather than failing anything. And it configures nothing inside Sentry: the project, its quota and its server-side data-scrubbing rules are yours. |
| telemetry.sentry.attachStacktraces | bool | `true` | Attach a stack trace to events that carry none of their own. |
| telemetry.sentry.breadcrumbLevel | string | `"info"` | Least severe `tracing` level kept as a breadcrumb, the trail attached to the next issue. Records at or above `captureLevel` become issues instead. Quote `"off"`. |
| telemetry.sentry.captureLevel | string | `"error"` | Least severe `tracing` level reported as a Sentry issue. Quote `"off"` — unquoted, YAML reads it as the boolean `false`. This and `breadcrumbLevel` both sit *under* the subscriber's own filter, so a record that `config.telemetry.log_filter` drops never reaches Sentry either, whatever is set here. |
| telemetry.sentry.debug | bool | `false` | Print the SDK's own diagnostics to stderr. For proving a DSN works, not for running. |
| telemetry.sentry.dsn | string | `""` | Ingest URL, `https://<key>@<host>/<project>`. A credential — the embedded key is a bearer token for the project's ingest endpoint — so it is delivered as a file in `TANKOVAULT_SECRETS_DIR` under `telemetry__sentry__dsn` and never written into a ConfigMap. Leave it empty and put that key in the Secret named by `existingSecret` to keep it out of `helm get values` entirely. |
| telemetry.sentry.enabled | bool | `false` | Initialise the Sentry client on every enabled service. Off, every other key here is inert. On, a service refuses to boot without a DSN rather than starting with a reporter that reports nowhere, so this and `dsn` are set together. |
| telemetry.sentry.environment | string | `""` | Environment tag on every event. Empty lets the service derive it from `profile`: `production` under `profile: production`, `development` otherwise. |
| telemetry.sentry.httpTransactions | bool | `true` | Record one transaction per request through the shared HTTP stack, named by the matched route (`/v1/series/{id}`) rather than by the URI, so an id in the path does not become a transaction name of its own. Whether a started transaction is kept is `tracesSampleRate`'s decision; this is the switch for a service that should stay out of traces entirely. Probe traffic is outside it either way, as it is outside the metrics middleware. |
| telemetry.sentry.maxBreadcrumbs | int | `100` | How many breadcrumbs one event carries. |
| telemetry.sentry.release | string | `""` | Release tag on every event. Empty uses the version the binary was built from, which is what makes a regression attributable to a deploy — set this only to match a release you create in Sentry under a name of your own. |
| telemetry.sentry.sampleRate | float | `1` | Fraction of captured events actually sent. A blunt volume cap — it drops whole issues, not repetitions of one — so leave it at `1` unless a quota forces otherwise. |
| telemetry.sentry.sendDefaultPii | bool | `false` | Send personally identifying data with every event: the client IP, the resolved user and the whole request header set, `Authorization` and `Cookie` included. **Off, and worth leaving off** — none of it is needed to make a crash report actionable, and Sentry is a third party for the purposes of whatever this deployment publishes under `legal.documents`. It is two controls rather than one, besides: off is also what keeps the HTTP middleware redacting sensitive headers. |
| telemetry.sentry.serverName | string | `""` | Host tag on every event. Empty reports none, which is the right answer here: the value would be one replica's pod name, not anything an operator chose. |
| telemetry.sentry.shutdownTimeoutSecs | int | `2` | How long process exit waits for queued events to drain. It is spent on every pod shutdown, so it is time added to every rollout; keep it short. |
| telemetry.sentry.spanAttributes | bool | `false` | Copy `tracing` span fields onto the Sentry span as attributes. Off: span fields here routinely carry ids and user-supplied titles, and a transaction is retained for longer than a log line. |
| telemetry.sentry.tracesSampleRate | float | `0` | Fraction of traces a service **starts** that are recorded. `0` starts none, which is what makes this feature free to switch on for error reporting alone. It does not take a service out of a trace: a request or a broker message that arrives already sampled is continued whatever this says, so the tier-wide trace survives one service being set differently. `0.05`-`0.2` is an ordinary production figure, and it is worth setting uniformly, because the service that starts a trace is the one whose rate decides whether it exists at all. |
| trawl | object | `{"affinity":{},"browserContentProcesses":null,"browserLaunchTimeoutMs":null,"browserPoolSize":1,"enabled":false,"extraEnv":[],"image":{"repository":"ghcr.io/germondai/trawl","tag":"2.1.0@sha256:d7fedd0172e3f47d1535908c86a90852d63af1ff04cbc4d9a8ab033df4a15b5d"},"minReadySeconds":null,"nodeSelector":{},"podAntiAffinity":"","podDisruptionBudget":{"enabled":false,"maxUnavailable":null,"minAvailable":1},"priorityClassName":"","redis":{"enabled":true,"maxMemory":"96mb","resources":{"limits":{"memory":"128Mi"},"requests":{"cpu":"25m","memory":"64Mi"}},"url":""},"replicaCount":1,"resources":{"limits":{"memory":"2Gi"},"requests":{"cpu":"500m","memory":"1Gi"}},"runAsUser":1000,"shmSize":"1Gi","strategy":{"rollingUpdate":{"maxSurge":0,"maxUnavailable":1},"type":"RollingUpdate"},"tolerations":[],"topologySpreadConstraints":[]}` | Bundled [TRAWL](https://github.com/germondai/trawl), the default backend for the challenge solver. |
| trawl.affinity | object | `{}` | Explicit affinity rules for TRAWL. Wins over `podAntiAffinity` when set. |
| trawl.browserContentProcesses | string | `nil` | Maximum Firefox content processes per browser (`BROWSER_MAX_CONTENT_PROCESSES`). Unset keeps the image default of 2. Each process costs memory, so raise `resources` with it. |
| trawl.browserLaunchTimeoutMs | string | `nil` | How long one browser launch may take, in milliseconds (`BROWSER_LAUNCH_TIMEOUT_MS`). Unset keeps the image default of 90000. Overrunning it is fatal, not retried: the pool fails to initialise and the process exits, so on a node contended enough to slow a cold Firefox past the limit the pod crash-loops and any rollout waiting on it stalls. Raise it on small or oversubscribed nodes. |
| trawl.browserPoolSize | int | `1` | Number of warm browser instances to keep. Each is a full Firefox, so raising this raises `resources` with it. The image's own default is 3, which fits none of the sizes below. |
| trawl.enabled | bool | `false` | Deploy the bundled TRAWL. |
| trawl.extraEnv | list | `[]` | Extra environment variables for the TRAWL container, appended after the chart's own. A name the chart already sets (`HOME`, `BROWSER_POOL_SIZE`, `REDIS_URL`, and `BROWSER_LAUNCH_TIMEOUT_MS` / `BROWSER_MAX_CONTENT_PROCESSES` when their first-class values are set) is refused, because Kubernetes would silently keep whichever entry comes last. |
| trawl.image | object | `{"repository":"ghcr.io/germondai/trawl","tag":"2.1.0@sha256:d7fedd0172e3f47d1535908c86a90852d63af1ff04cbc4d9a8ab033df4a15b5d"}` | Repository and tag for the bundled TRAWL. |
| trawl.image.repository | string | `"ghcr.io/germondai/trawl"` | Image repository. |
| trawl.image.tag | string | `"2.1.0@sha256:d7fedd0172e3f47d1535908c86a90852d63af1ff04cbc4d9a8ab033df4a15b5d"` | Image tag, pinned by digest. Never `latest`: it silently changes the bot-management behaviour the adapters are tuned against. |
| trawl.minReadySeconds | string | `nil` | Seconds a new pod must stay ready before the rollout counts it as available and moves on. Unset by default. `/health` turns 200 as soon as one browser is live, so a short value such as `30` stops a rollout from advancing past a pod that dies right after its first launch. |
| trawl.nodeSelector | object | `{}` | Node selector for TRAWL's pods. Useful for pinning TRAWL's browser pool to nodes with more headroom than the rest of the release. |
| trawl.podAntiAffinity | string | `""` | Pod anti-affinity across nodes for TRAWL. `soft` prefers spreading replicas, `hard` requires it. Both match TRAWL's own pods only, never the other bundled datastores, and from Kubernetes 1.33 only pods of the same revision, so an update is never blocked by the replicas it is replacing. Below 1.33, `hard` with `replicaCount` equal to the node count needs the default non-surging `strategy` to roll at all. |
| trawl.podDisruptionBudget | object | `{"enabled":false,"maxUnavailable":null,"minAvailable":1}` | PodDisruptionBudget for TRAWL's pods, selecting TRAWL alone. Off by default. Enabling it with `replicaCount: 1` is refused: a budget on a single replica blocks every node drain. Set exactly one of `minAvailable` and `maxUnavailable`; the other must be `null`. |
| trawl.priorityClassName | string | `""` | Priority class for TRAWL's pods. |
| trawl.redis | object | `{"enabled":true,"maxMemory":"96mb","resources":{"limits":{"memory":"128Mi"},"requests":{"cpu":"25m","memory":"64Mi"}},"url":""}` | TRAWL's own solved-session cache, which defaults to a Valkey deployed for TRAWL alone. |
| trawl.redis.enabled | bool | `true` | Give TRAWL a Redis for its per-domain solved-session cache. Without one every request re-solves from a cold browser — slower, not broken. |
| trawl.redis.maxMemory | string | `"96mb"` | `maxmemory` of TRAWL's own Valkey. It evicts the least recently used session once full (`allkeys-lru`), so keep it below the memory limit with room for the server itself. |
| trawl.redis.resources | object | `{"limits":{"memory":"128Mi"},"requests":{"cpu":"25m","memory":"64Mi"}}` | Resource requests and limits for TRAWL's own Valkey. Sized like upstream's compose stack (128 MiB); it holds one cookie jar per solved domain. |
| trawl.redis.resources.limits | object | `{"memory":"128Mi"}` | Resource limits. |
| trawl.redis.resources.limits.memory | string | `"128Mi"` | Maximum allowed memory usage. |
| trawl.redis.resources.requests | object | `{"cpu":"25m","memory":"64Mi"}` | Resource requests. |
| trawl.redis.resources.requests.cpu | string | `"25m"` | Minimum CPU requested. |
| trawl.redis.resources.requests.memory | string | `"64Mi"` | Minimum guaranteed memory allocation. |
| trawl.redis.url | string | `""` | Connection URL. Empty deploys a Valkey for TRAWL alone (`<fullname>-trawl-valkey`), reachable by nothing else. Not the one the services use: that holds the API's rate-limit buckets and the control plane's leader lock, which a compromised browser tier must not reach. Pointing this at the shared instance is possible but gives that protection up. |
| trawl.replicaCount | int | `1` | Replica count. TRAWL is stateless — its solved-session cache lives in `redis`, not in the pod — so this scales horizontally without a correctness concern. It does not scale memory for free, though: each replica keeps its own warm browser pool sized by `browserPoolSize`, so raising `replicaCount` multiplies memory cost by `browserPoolSize`, not just by the replica count. |
| trawl.resources | object | `{"limits":{"memory":"2Gi"},"requests":{"cpu":"500m","memory":"1Gi"}}` | Resource requests and limits. A browser tier needs far more headroom than the rest of the stack: each warm Firefox is hundreds of megabytes before it has solved anything. Scale with `browserPoolSize`. |
| trawl.resources.limits | object | `{"memory":"2Gi"}` | Ceiling for the pod. Memory only by default, as everywhere else in this chart, but TRAWL alone also accepts `cpu`. A Firefox pool solving a proof-of-work challenge will saturate every core on the node, starving every other pod scheduled there, and a CPU limit on this container is the only control that bounds it without a namespace-wide LimitRange capping unrelated containers too. The throttling it causes slows solves rather than failing them; pair it with a larger `browserLaunchTimeoutMs`, since a throttled cold start is a slow one. |
| trawl.resources.requests | object | `{"cpu":"500m","memory":"1Gi"}` | What the scheduler reserves for one TRAWL pod at `browserPoolSize: 1`. |
| trawl.runAsUser | int | `1000` | Numeric UID to run as. The upstream image declares no `USER`, so it would run as root and the restricted Pod Security Standard would refuse the pod. Everything the image ships is world-readable, so any non-root UID works. |
| trawl.shmSize | string | `"1Gi"` | Size of the `/dev/shm` in-memory volume. Firefox needs far more shared memory than the 64Mi Kubernetes provides by default, and fails in confusing ways without it. |
| trawl.strategy | object | `{"rollingUpdate":{"maxSurge":0,"maxUnavailable":1},"type":"RollingUpdate"}` | Deployment update strategy, in the shape of a Kubernetes `DeploymentStrategy`. The default replaces one pod at a time and never surges, unlike the Kubernetes 25%/25% default, which at TRAWL's replica counts means one surge pod and nothing unavailable. A surge pod duplicates the most expensive thing in the release — a warm Camoufox pool plus a memory-backed `/dev/shm` — and on a small cluster there is often no node with room for it; under required anti-affinity with one replica per node it can never schedule, and the rollout waits forever. Replacing in place needs no headroom, which is also what makes `podAntiAffinity: hard` safe at any replica count up to the node count. The cost is one replica's capacity during the rollout, and all of it at `replicaCount: 1`. `{type: Recreate}` drops the `rollingUpdate` block by itself. |
| trawl.strategy.rollingUpdate | object | `{"maxSurge":0,"maxUnavailable":1}` | Ignored under `Recreate`. |
| trawl.strategy.rollingUpdate.maxSurge | int | `0` | Pods above `replicaCount` during a rollout, as a count or a percentage. |
| trawl.strategy.rollingUpdate.maxUnavailable | int | `1` | Pods below `replicaCount` during a rollout, as a count or a percentage. |
| trawl.strategy.type | string | `"RollingUpdate"` | `RollingUpdate` or `Recreate`. |
| trawl.tolerations | list | `[]` | Tolerations for TRAWL's pods. |
| trawl.topologySpreadConstraints | list | `[]` | Topology spread constraints for TRAWL's pods. |
| valkey | object | `{"affinity":{},"enabled":false,"image":{"repository":"valkey/valkey","tag":"9.2.2-alpine@sha256:63acba13b60aa26caba528dd1db935fc635607daf043cd49f76162187059784c"},"nodeSelector":{},"podAntiAffinity":"","priorityClassName":"","resources":{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}},"tolerations":[],"topologySpreadConstraints":[]}` | Bundled Valkey, backing the API rate limiter and the control-plane's leader election. Embedded rather than taken as a subchart: the official Valkey chart defines its own `common.image`, and Helm's template namespace is global across dependencies, so it and the `common` library overwrite each other. TankoVault degrades gracefully without Valkey — the rate limiter falls back to per-replica in-memory counters and the scheduler to sole-leader. |
| valkey.affinity | object | `{}` | Explicit affinity rules for Valkey. Wins over `podAntiAffinity` when set. |
| valkey.enabled | bool | `false` | Deploy the bundled Valkey. |
| valkey.image | object | `{"repository":"valkey/valkey","tag":"9.2.2-alpine@sha256:63acba13b60aa26caba528dd1db935fc635607daf043cd49f76162187059784c"}` | Repository and tag for the bundled Valkey. |
| valkey.image.repository | string | `"valkey/valkey"` | Image repository. |
| valkey.image.tag | string | `"9.2.2-alpine@sha256:63acba13b60aa26caba528dd1db935fc635607daf043cd49f76162187059784c"` | Image tag, pinned by digest. |
| valkey.nodeSelector | object | `{}` | Node selector for Valkey's pod. |
| valkey.podAntiAffinity | string | `""` | Pod anti-affinity across nodes for Valkey. `soft` prefers spreading replicas, `hard` requires it. Meaningless at the default `replicaCount: 1`. |
| valkey.priorityClassName | string | `""` | Priority class for Valkey's pod. |
| valkey.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"100m","memory":"256Mi"}}` | Resource requests and limits for the cache container. The cache holds sessions and short-lived derived data, so its footprint is bounded by traffic rather than library size. |
| valkey.resources.limits | object | `{"memory":"512Mi"}` | Resource limits. |
| valkey.resources.limits.memory | string | `"512Mi"` | Maximum allowed memory usage. |
| valkey.resources.requests | object | `{"cpu":"100m","memory":"256Mi"}` | Resource requests. |
| valkey.resources.requests.cpu | string | `"100m"` | Minimum CPU requested. |
| valkey.resources.requests.memory | string | `"256Mi"` | Minimum guaranteed memory allocation. |
| valkey.tolerations | list | `[]` | Tolerations for Valkey's pod. |
| valkey.topologySpreadConstraints | list | `[]` | Topology spread constraints for Valkey's pod. |
| worker | object | `{"maxCatalogPages":null,"maxConcurrentProviders":null,"providerRefreshSecs":null}` | Crawl limits and provider-refresh cadence for `worker`. |
| worker.maxCatalogPages | string | `null` (unset): the key is left out and the image default applies, `20000`. | Catalogue pages one full scan may walk before it stops and warns. A backstop against a paginator that never reports a last page, not a tuning knob: real termination is the adapter's `has_next`, and the default sits well above any catalogue seen so far (`worker.max_catalog_pages`). |
| worker.maxConcurrentProviders | string | `null` (unset): the key is left out and the image default applies, `4`. | How many providers this worker scans at once (`worker.max_concurrent_providers`). |
| worker.providerRefreshSecs | string | `null` (unset): the key is left out and the image default applies, `60`. | How often the round-robin queue re-reads the provider list, in seconds (`worker.provider_refresh_secs`). |

## Source Code

* <https://github.com/TimSchoenle/TankoVault>

## Maintainers

| Name | Email | URL |
| ---- | ------ | --- |
| Tim Schönle | <contact@tim-schoenle.de> |  |

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.16.1](https://github.com/norwoodj/helm-docs/releases/v1.16.1)
