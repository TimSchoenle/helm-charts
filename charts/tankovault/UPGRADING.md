# Upgrading the tankovault chart

Migration notes, newest first. Only the versions listed here need anything beyond
`helm upgrade`; everything in between is an image or dependency bump.

Some of them require a manual step that nothing will remind you about:

| Version | Applies to | Step |
|---|---|---|
| [12.0.0](#1200) | **every release** | follow upstream's one-way cut-over: let erasures finish, stop the subject-processing services, delete the blob store's top-level `jobs/` and `ledger/`, upgrade, then run `privacy import-restrictions`; quarantine older backups |
| [12.0.0](#1200) | releases that set any `privacy.*` tunable, `privacy.kek` or `privacy.blob` bucket settings | move them to their new place (table below); the chart refuses the old names |
| [12.0.0](#1200) | releases using `existingSecret` | rename `privacy__kek__keys__<id>` to `privacy__keys__keys__<id>` and `privacy__blob__{access_key_id,secret_access_key}` to `privacy__blob__s3__…`, and add `privacy__ticket_key` |
| [12.0.0](#1200) | releases on Argo CD (no `lookup`) | set `privacy.keys.keys.v1` and `privacy.ticketKey` |
| [11.0.0](#1100) | releases that let the chart render its Secret | keep the old `<fullname>` Secret while a rollback to 10.x may be needed, then delete it; the credentials now live in `<fullname>-credentials` |
| [11.0.0](#1100) | anything outside the chart that reads the chart's Secret by name | point it at `<fullname>-credentials` |
| [11.0.0](#1100) | releases that set `services.*.podDisruptionBudget.enabled` on one replica | set `maxUnavailable: 1` (and `minAvailable: null`), or run two replicas; the chart refuses a budget no eviction can satisfy |
| [10.0.0](#1000) | releases that set `auth.accessTtlMinutes`, `auth.refreshTtlDays`, `auth.dpopOrigin` or `auth.dpopNonceSecs` | move them to `auth.session.accessTtl`, `auth.session.idle`, `auth.dpop.origin` and `auth.dpop.nonceBucket`, as durations; the chart refuses the old names |
| [10.0.0](#1000) | releases that set those keys under `config.auth` or `services.api.config.auth` | move them to the `[auth.session]` / `[auth.dpop]` tables yourself, naming all seven `session` keys; the image no longer reads the old ones |
| [9.0.0](#900) | **every release** | stay on 8.x until it has run for 30 days; v14 refuses the bearer tokens and proofless sessions an earlier upgrade leaves behind |
| [9.0.0](#900) | releases that set `auth.jwtSecret` or `auth.dpop` | remove them; the chart refuses both |
| [8.0.0](#800) | releases that set `auth.cookieSecure` | remove it; the refresh cookie is always `Secure`, so serve the app over HTTPS (plain HTTP works on `localhost` only) |
| [8.0.0](#800) | releases using `existingSecret` | add `auth__token_signing_key` and `auth__dpop_nonce_key` |
| [8.0.0](#800) | releases with no gateway or ingress URL | set `email.baseUrl` or `auth.tokenIssuer` to the public origin; the API refuses to start without one |
| [8.0.0](#800) | releases on Argo CD (no `lookup`) | set `auth.tokenSigningKey` and `auth.dpopNonceKey` |
| [7.0.0](#700) | releases keeping database backups longer than 30 days | set `privacy.backupRetentionDays` to that number of days; it defaults to `30` |
| [7.0.0](#700) | releases sharing an external PostgreSQL cluster with another release | set `privacy.database.createRole=false` on all of them and manage `tankovault_privacy` yourself |
| [7.0.0](#700) | releases using `existingSecret` | add `privacy__kek__keys__v1` and `privacy__ledger_key`, and the `tankovault_privacy` role's `privacy__database__url` and `privacy__database__password`; with the bundled NATS also `nats__password__privacy` and `nats__url__privacy` |
| [7.0.0](#700) | releases with `externalDatabase.existingSecret` | set `privacy.database.existingSecret` (or `privacy.database.url`), or `privacy.database.dedicatedRole=false` |
| [7.0.0](#700) | releases with `externalDatabase.url` whose owner role lacks `CREATEROLE` | create `tankovault_privacy` yourself and set `privacy.database.createRole=false` and `privacy.database.password` |
| [7.0.0](#700) | releases on Argo CD (no `lookup`) | set `privacy.kek.keys.v1`, `privacy.ledgerKey`, `privacy.database.password` and `nats.auth.passwords.privacy` |
| [6.5.0](#650) | releases using `existingSecret` with the bundled NATS | add the per-service `nats__password__*` and `nats__url__*` keys, or set `nats.auth.enabled=false` |
| [6.5.0](#650) | releases with the bundled NATS and `externalNats.perServiceSecret` | drop `externalNats.perServiceSecret`, or set `nats.auth.enabled=false` |
| [6.5.0](#650) | releases with `bootstrap.seedAdmin.enabled=true` | set it to `false` once the administrator exists |
| [6.5.0](#650) | releases rendered by Argo CD with the bundled NATS and no `existingSecret` | set `nats.auth.passwords.*` |
| [6.3.0](#630) | releases using `existingSecret` with the bundled NATS or `externalNats.url` | add `nats__url` to it |
| [6.2.0](#620) | releases with `trawl.replicaCount` above 1 that rely on surge capacity during a rollout | set `trawl.strategy` back to a surging one, or accept one replica fewer while it rolls |
| [6.2.0](#620) | releases that hand-write `trawl.affinity` to spread TRAWL | optionally replace it with `trawl.podAntiAffinity: hard` |
| [6.0.0](#600) | releases that publish legal documents | move `content` to `body`; move `sources` texts into `body`; drop `legal.dir` |
| [5.3.0](#530) | releases on `argoSyncWave` that wave the migration's own dependencies | move them below `argoSyncWaveBase - 1`, not just below the base |
| [5.1.0](#510) | releases that installed the provider presets | pause or delete the `sirenscans` provider row by hand |
| [5.1.0](#510) | releases that override `networkPolicy.internetCidrs` | add `::/0`, or accept that some providers stay unreachable |
| [5.0.0](#500) | releases that set any `resourcesPreset` | replace it with the `resources` block it stood for |
| [4.0.0](#400) | **every release** | replace `internal.token`; the services refuse to boot on it |
| [4.0.0](#400) | releases using `existingSecret` | remove `internal__token`, add the per-caller keys |
| [3.2.0](#320) | releases that set `metadata.priority` under `services.sync.config` | move it to the top-level `config` |
| [3.2.0](#320) | releases using `existingSecret` | add `auth__mfa_encryption_key` to it |
| [3.1.0](#310) | existing releases with `postgresql.enabled=true` | `REINDEX DATABASE` once, after the upgrade |
| [3.1.0](#310) | existing releases with `externalDatabase.*` | install pgvector **before** upgrading |
| [3.0.3](#303) | existing releases with a bundled datastore | delete the StatefulSet with `--cascade=orphan` once |

The values contract is enforced by `values.schema.json`, so a key a new major removed or
renamed fails the render with the offending path named, rather than being silently ignored.

## 12.0.0

**TankoVault v16.0.0: the privacy engine moves to tabula, and its settings with it.** v16 runs
exports, erasure and restriction of processing on [tabula](https://github.com/TimSchoenle/tabula)
1.x and reads its `[privacy]` block as tabula's settings sections plus a `[privacy.host]` section of
its own. Every flat `privacy.*` key the image read before is gone, which is why this is a major.
`api` now reads the same `[privacy]` block as `privacy`, so the chart renders `privacy.*` into both
documents; `api` ignores what it has no use for.

**The upgrade is upstream's one-way cut-over**, not a rolling update: migration `0085_tabula_cut`
drops every export and erasure job, every download ticket and the erasure ledger, and starts the
new engine with an empty blob layout. Follow "Cutting over to tabula (one-way)" in upstream's
`docs/OPERATIONS.md`. In chart terms:

1. Let outstanding erasures finish (`0085` refuses to run while an account is `erasing`), then
   scale `privacy`, `notifier`, `sync`, `control-plane` and `api` to zero.
2. Delete the top-level `jobs/` and `ledger/` prefixes of the blob store: the claim
   `<fullname>-privacy-blobs` (or `privacy.blob.persistence.existingClaim`), or the bucket. The new
   engine writes under two-hex-digit prefixes, so nothing new is caught by this.
3. Move your values (below) and `helm upgrade`. The migration Job applies tabula's migrations and
   `0085`, which first copies every restriction in force into `privacy_restriction_carryover`.
4. Once the services run, import the carried-over restrictions with upstream's
   `xtask privacy import-restrictions`, until `SELECT count(*) FROM privacy_restriction_carryover`
   is 0.
5. Quarantine the database backups taken before the upgrade: the old ledger is gone, so
   `reapply-erasures` cannot erase again the accounts such a backup would bring back.

**What you have to do with your values**, if you set any of these. The chart refuses the old names
at render time rather than ignoring them, since `privacy` accepts unknown keys:

| 11.x value | 12.x value | Example |
|---|---|---|
| `privacy.kek.current` / `privacy.kek.keys.<id>` | `privacy.keys.current` / `privacy.keys.keys.<id>` | |
| `privacy.blob.{bucket,endpoint,pathStyle,prefix,region}` | `privacy.blob.s3.{…}` | |
| `privacy.blob.{accessKeyId,secretAccessKey}` | `privacy.blob.s3.{accessKeyId,secretAccessKey}` | |
| `privacy.blobRoot` | `privacy.blob.root` | |
| `privacy.backupRetentionDays`, `ledgerRetentionDays`, `eraseBatchRows`, `eraseLockTimeoutMs`, `maxAttempts`, `partBytes`, `partRows`, `restrictionLiftNoticeDays`, `ticketTtlSecs` | the same names under `privacy.host` | |
| `privacy.reconcileIntervalSecs` | `privacy.host.upkeepIntervalSecs` | |
| `privacy.classes`, `concurrency`, `maxTaskCost` | the same names under `privacy.profile` | |
| `privacy.leaseSecs: 60` | `privacy.profile.lease` | `"1m"` |
| `privacy.heavyCost` | `privacy.worker.heavyCost` | |
| `privacy.maxInFlightPerJob` | `privacy.store.maxInFlightPerJob` | |
| `privacy.artifactTtlSecs: 604800` | `privacy.terms.ttl` | `"7d"` |
| `privacy.maxDownloads` | `privacy.terms.maxDownloads` | |
| `privacy.sweeperIntervalSecs: 300` | `privacy.sweeper.interval` | `"5m"` |
| `privacy.orphanGraceSecs: 86400` | `privacy.sweeper.orphanGrace` | `"1d"` |

`privacy.host.backupRetentionDays` keeps its `30` default; set it to what your backups keep.

**Credentials.** A release that lets the chart render its Secret needs nothing: on `helm upgrade`
the chart generates and remembers the new entries.

- The key ring moves from `privacy__kek__keys__<id>` to `privacy__keys__keys__<id>`. Under the new
  name nothing is remembered yet, so a fresh key is generated, which is the new key ring the
  cut-over asks for. The old entry is no longer written; nothing it sealed survives `0085`.
- `privacy__ticket_key` is new and required on `api`, which digests download tickets under it. It
  is generated and remembered, and projected into `api` alone.
- The S3 credentials move to `privacy__blob__s3__access_key_id` and
  `privacy__blob__s3__secret_access_key`.
- `privacy__ledger_key` keeps its name and value. Upstream's runbook starts the new ledger under a
  new key; to follow it, remove the entry from the chart's Secret before upgrading and one is
  generated.

With `existingSecret`, make those renames and add `privacy__ticket_key`
(`openssl rand -base64 32`, never the ledger key or the password pepper) before upgrading: `api`
and `privacy` refuse to start without them. On Argo CD (no `lookup`), set `privacy.keys.keys.v1`
and `privacy.ticketKey` explicitly, or every sync generates new ones.

**Raw configuration**: anything written into `config.privacy`, `services.api.config.privacy` or
`services.privacy.config.privacy` in the old shape is passed through and ignored by the image (or
refused, for a table it no longer knows). Rewrite it in the new shape. `blob.backend` and
`blob.root` stay refused per service, as `blob_root` was.

**New, optional:** the rest of tabula's tunables are values now, under `privacy.archive`,
`privacy.blob.fanout`, `privacy.store`, `privacy.sweeper` (including `jobRetention`, default `90d`)
and `privacy.worker`. `privacy.archive.format`, `privacy.delivery.*` and `privacy.keys.dir` are not
surfaced: v16 accepts only the defaults of the first two, and the chart delivers the key ring as
files.

## 11.0.0

**The credentials Secret is a release resource now, under a new name.** Until 10.x the chart's
Secret was a `pre-install,pre-upgrade` hook with `before-hook-creation`, so every `helm upgrade`
deleted it and created it again. An upgrade interrupted between the two — a cancelled CI job, an
admission webhook that was down, an API server blip — left no Secret at all, `helm rollback` did
not bring it back (hooks are not part of a release), and the next upgrade's `lookup` found nothing
to remember. Every generated credential was then generated afresh: the PostgreSQL password, the
password pepper, the MFA and AniList sealing keys, the privacy KEK and ledger key, the NATS
passwords. Data sealed under the old keys and every stored password hash became unrecoverable.

The Secret is now an ordinary release resource called `<fullname>-credentials`. `<fullname>` is
the name the chart gives every object of the release, and the name the old Secret carried:
`fullnameOverride` if set; otherwise, with `<name>` being `nameOverride` or else `tankovault`, the
release name if it already contains `<name>`, else `<release>-<name>`. A `<fullname>` longer than
51 characters is cut to 51 (and a trailing `-` dropped) before `-credentials` is appended, so the
new name stays within 63. A release installed as `tankovault`, as in the quick start, moves from
`tankovault` to `tankovault-credentials`. Rather than working the names out, read them from the
release: `helm get manifest <release> | grep -A3 'kind: Secret'`. The steps below write
`<fullname>` for the old Secret and `<fullname>-credentials` for the new one; substitute what that
command shows. The new Secret is
never deleted and recreated, and it carries `helm.sh/resource-policy: keep`, so `helm uninstall`
leaves it behind together with the bundled PostgreSQL's volume and a reinstall under the same name
reads the same values back. The name had to change: Helm refuses to adopt an existing object that
lacks its release-ownership annotations, and a hook never has them, so keeping the old name would
have failed every upgrade with "exists and cannot be imported into the current release".

**What `helm upgrade` does:** the first render reads every generated credential out of the old
`<fullname>` Secret (it is still there; nothing deletes it) and writes it into the new
one, so nothing rotates. Pods move to the new Secret as they roll; the bundled PostgreSQL restarts
once for the changed reference.

**What you have to do:**

- Keep the old `<fullname>` Secret for as long as a `helm rollback` to 10.x is an option. The
  10.x workloads a rollback restores reference it by name, and a rollback does not run 10.x's
  hook that created it, so without it the restored pods (the bundled PostgreSQL among them) fail
  on a missing Secret. Once you no longer need the rollback, delete it:
  `kubectl -n <namespace> delete secret <fullname>`. If it is already gone and you have to roll
  back, recreate it from the kept credentials first:
  `kubectl -n <namespace> get secret <fullname>-credentials -o json | jq '{apiVersion, kind, type, data, metadata: {name: "<fullname>", namespace: .metadata.namespace}}' | kubectl apply -f -`.
- If anything outside the chart reads the Secret by name — a backup job copying the keys, an
  ExternalSecret push, a script — point it at `<fullname>-credentials`.
- **Argo CD and other renderers without `lookup`** are unaffected in the way they already were:
  nothing is remembered, so set every generated credential explicitly or use `existingSecret`.
  Under `bootstrap.migrate.ordering: argoSyncWave` the Secret takes `argoSyncWaveBase - 1`, the
  wave the bootstrap NetworkPolicy already takes.
- `existingSecret` releases render no Secret and need nothing.

The `pre-install` migration Job (`bootstrap.migrate.mode: job` with `ordering: helmHook`) still has
to run before the release's resources exist, so it reads its database URL from a second, hook-only
Secret, `<fullname>-migrate-credentials`, which carries `database__url` and nothing else
and is deleted once the hook succeeds.

**Disruption budgets on the services are validated.** A service budget is now refused when its
`minAvailable` (default `1`) is at or above a fixed `replicaCount`, since no eviction could ever
satisfy it and every node drain would block on the pod. An explicit `0` for either field is now
rendered as written instead of falling back to `minAvailable: 1`.

**`privacy` prefers `api`'s node on a ReadWriteOnce blob volume.** `api` was already required to
follow `privacy`; a privacy pod rescheduled on its own could land on another node and wait on a
Multi-Attach error. It now carries a preferred podAffinity toward `api`, added only when its own
`affinity` has no `podAffinity`.

## 10.0.0

**TankoVault v15.0.0: session and DPoP settings move into tables.** v15 adopts tessera's
configuration blocks and stops reading the four flat `auth.*` lifetime keys, which is why this is a
major. Nothing changes for a release that never set them: the image defaults are the same.

**What you have to do**, if you set any of these:

| 9.x value | 10.x value | Example |
|---|---|---|
| `auth.accessTtlMinutes: 30` | `auth.session.accessTtl` | `"30m"` |
| `auth.refreshTtlDays: 30` | `auth.session.idle` | `"30d"` |
| `auth.dpopOrigin` | `auth.dpop.origin` | `https://tanko.example.com` |
| `auth.dpopNonceSecs: 120` | `auth.dpop.nonceBucket` | `"120s"` |

The chart refuses the old names at render time rather than ignoring them, since `auth` accepts
unknown keys.

- **`auth.session`**: the image refuses an `[auth.session]` table that does not name all seven of
  its keys. The chart writes all seven as soon as any `auth.session.*` value is set, filling the
  rest with the image defaults. `auth.session.absolute` (default `90d`) is new: a session now ends
  that long after it began, however active.
- **`auth.dpop`**: the table needs an `origin` once it is present. Setting only `iatWindow` or
  `nonceBucket` makes the chart fill the origin from the gateway or ingress URL, then
  `email.baseUrl`, which is where the image would have taken it from; with neither, the render
  fails.
- **Raw configuration**: if you wrote `access_ttl_minutes`, `refresh_ttl_days`, `dpop_origin` or
  `dpop_nonce_secs` into `config.auth` or `services.api.config.auth`, the chart passes that tree
  through unchanged and the image ignores it. Rewrite it in the new shape, naming every
  `[auth.session]` key.

**New, optional:**

- `auth.refreshTokenKey` (Secret key `auth__refresh_token_key`) stores refresh tokens as
  HMAC-SHA-256 digests. Existing sessions survive setting it; keep it stable afterwards.
  `auth.refreshTokenPreviousKey` carries the replaced key during a rotation. Neither is generated.
- `auth.feed.*` tunes the revocation change feed; `auth.session.leeway`, `rotationGrace`,
  `revocationLag` and `cacheCap` tune the session policy.

## 9.0.0

**TankoVault v14.0.0: DPoP for every access token.** v14 drops the legacy path v13 kept open:
bearer tokens and sign-ins without a DPoP proof are refused, and `auth.jwt_secret` and `auth.dpop`
are gone from the image's configuration, which is why this is a major.

**Before you upgrade:** let 8.x (TankoVault v13) run for one idle window, 30 days, first. A session
that has not presented a DPoP proof since the v13 upgrade is still unbound, and v14 refuses it, so
upgrading earlier signs those users out. Coming from 7.x or older, upgrade to 8.x first and wait.

**What a release that lets the chart render its Secret gets on `helm upgrade`:**

- The Secret no longer carries `auth__jwt_secret`, and `api` no longer mounts it. Access tokens
  are signed with `auth.tokenSigningKey` alone, as they have been since 8.0.0.
- `config.toml` no longer carries `auth.dpop`: DPoP is always required.

**What you have to do:**

- **`auth.jwtSecret` and `auth.dpop` are removed**, and the chart refuses either at render time
  rather than ignoring it. Remove them from your values. `auth.dpop: required` is what v14 does
  unconditionally; `optional` has no equivalent. Remove `auth.dpop` from `config.auth` and
  `services.api.config.auth` too, if you set it there: the chart passes that tree through as is.
- **`existingSecret`**: `auth__jwt_secret` is no longer projected into any pod, so it can stay in
  the Secret harmlessly; delete it once the upgrade has rolled out.

## 8.0.0

**TankoVault v13.0.0: sessions through tessera, Ed25519 access tokens and DPoP.** v13 issues and
ends sessions through its new session system, signs access tokens with an Ed25519 key instead of
the JWT secret, and derives DPoP nonces from a key of their own. A production profile refuses to
start without either key, and `auth.cookie_secure` is gone, which is why this is a major.

**What a release that lets the chart render its Secret gets on `helm upgrade`:**

- `auth.tokenSigningKey` and `auth.dpopNonceKey`, generated and remembered like the other
  credentials, and projected into `api` only. The signing key is generated as Ed25519 PKCS#8 and
  delivered as the base64 DER upstream reads. Existing sessions carry over, since v13 adopts
  them, and `auth.jwtSecret` still verifies access tokens minted before the upgrade until they
  expire.
- New optional session settings, all unset by default so the image's defaults apply: `auth.dpop`
  (`optional` or `required`), `auth.dpopOrigin`, `auth.dpopNonceSecs`, `auth.tokenIssuer`,
  `auth.tokenAudience`, the rotation keys `auth.tokenNextPublicKey` and
  `auth.tokenPreviousPublicKey`, and `auth.signingKeyPath` with `auth.signingKeyStageSecs` for a
  key file mounted from elsewhere (cert-manager, for one). `auth.signingKeyPath` replaces
  `auth.tokenSigningKey`, and the chart then generates none.

**What you have to do:**

- **`auth.cookieSecure` is removed.** The refresh cookie is always `Secure` now, and the chart
  refuses the old value at render time. A browser keeps a `Secure` cookie over plain HTTP for `localhost` only, so
  a release served over `http://` on any other host loses its sessions: serve it over HTTPS. The
  chart's plaintext-origin check under `gateway.*` no longer accepts `config.auth.cookie_secure:
  false` as a way out.
- **A public origin is required.** Access tokens carry it as their issuer, and the API refuses to
  start without one. The chart derives it from `gateway.*` or `ingress.*`; a release reached
  through a port-forward or an ingress the chart does not manage has none, so set
  `email.baseUrl` (or `auth.tokenIssuer`) to the origin browsers use. `NOTES.txt` warns when it
  is missing.
- **`existingSecret`**: add both keys, or `api` refuses to start in production:

  ```shell
  kubectl patch secret tankovault-credentials --type merge -p "{\"stringData\":{
    \"auth__token_signing_key\":\"$(openssl genpkey -algorithm ed25519 -outform DER | openssl base64 -A)\",
    \"auth__dpop_nonce_key\":\"$(openssl rand -hex 32)\"}}"
  ```

  During a rotation of the nonce key, `auth__dpop_nonce_previous_key` (or
  `auth.dpopNoncePreviousKey`) carries the key it replaced.
- **Argo CD** renders without `lookup`, so a generated key would change on every sync and sign
  everyone out each time. Set `auth.tokenSigningKey` and `auth.dpopNonceKey` explicitly.

## 7.0.0

**TankoVault v12.1.0: a tenth service, `privacy`, and the keys it shares with `api`.** v12.0.0
moved personal-data export and account erasure onto a job engine run by the new `privacy` service,
and v12.1.0 adds an S3 blob backend, Art. 18/21 restriction of processing and a least-privilege
database role for it. Both `api` and `privacy` refuse to start without the export
key-encryption keys, which is why this is a major.

**What a release that lets the chart render its Secret gets on `helm upgrade`:**

- `services.privacy` (port 8086, ops listener only), on by default. It runs export and erasure jobs
  only once the `privacy.async_export` / `privacy.async_erasure` features are switched on in the
  console, but it also applies scheduled restriction lifts and reconciles the erasure ledger, so
  leave it on.
- `privacy.kek.keys.v1` and `privacy.ledgerKey`, generated and remembered like the AniList key.
  **Back both up**: losing the export key makes sealed volumes undownloadable, losing the ledger
  key stops `reapply-erasures` from recognising erased accounts after a restore.
- The `tankovault_privacy` database role. The `privacy` pod creates it, sets its password and
  grants it from an `ensure-db-role` initContainer (PostgreSQL image, owner's URL) before `migrate`
  runs, on every start; the role's URL is projected onto the pod's `database__url`, so `privacy`
  never holds the owner's credential. With the bundled PostgreSQL this needs nothing. With
  `externalDatabase.url` the owner role needs `CREATEROLE`; otherwise create the role yourself
  (upstream `docs/OPERATIONS.md`, "The privacy service's database role"), set
  `privacy.database.createRole=false` and give its password in `privacy.database.password`.
  `privacy.database.dedicatedRole=false` connects `privacy` as the owner instead.
- A `privacy` user on the bundled NATS (publish `notify.user.>`, nothing else), generated like the
  other four. The broker restarts with the new config.
- `<fullname>-privacy-blobs`, a 5Gi `ReadWriteOnce` claim mounted read-write into `privacy` and
  read-only into `api`, kept on uninstall (`helm.sh/resource-policy: keep`) because it holds the
  erasure ledger. On `ReadWriteOnce` the `api` pods get a required pod affinity to the `privacy`
  pod's node and `privacy` is held to one replica; use
  `privacy.blob.persistence.accessModes=[ReadWriteMany]` or `privacy.blob.backend=s3`
  (`privacy.blob.bucket`, `.endpoint`, `.pathStyle`, `.accessKeyId`, `.secretAccessKey`) to lift
  both. With `s3` the chart mounts nothing and opens internet egress for `privacy`; a bucket inside
  the cluster needs a `networkPolicy.extraEgress` rule. Switching an existing release between
  backends moves nothing; follow upstream's "Moving export storage to S3".

**`privacy.backupRetentionDays`** is required by the image and has no upstream default. The chart
defaults it to `30`, upstream's compose value, so an upgrade does not stop on it — but nothing can
check it against your real backups. Set it to how long they are actually kept;
`privacy.ledgerRetentionDays` (image default 400) must be at least that, and the render refuses
a shorter one.

**One role per PostgreSQL cluster.** `tankovault_privacy` is a cluster-wide role whose name is
fixed upstream. `ensure-db-role` resets its password on every start, so two releases on one
external PostgreSQL cluster would lock each other out. Give them `privacy.database.createRole=false`
and one role with one password managed by you. The bundled PostgreSQL is per release and needs
nothing.

**The blob claim outlives the release.** `<fullname>-privacy-blobs` is kept on `helm uninstall`
because it holds the erasure ledger, and a reinstall under the same release name adopts it with its
contents. It also holds export parts, which are personal data in the clear: delete it by hand
(`kubectl delete pvc <fullname>-privacy-blobs`) when the data must go. Back it up with the
database on the `filesystem` backend; a restore without its `ledger/` cannot erase again the
accounts the restored database brings back.

**`existingSecret`** releases get no chart-rendered Secret; add, before upgrading:

| Key | Read by | Value |
|---|---|---|
| `privacy__kek__keys__<id>` | `api`, `privacy` | `openssl rand -base64 32`, one per id in `privacy.kek.keys` (default `v1`) |
| `privacy__ledger_key` | `privacy` | `openssl rand -base64 32`; never the password pepper |
| `privacy__database__url` | `privacy` | `postgres://tankovault_privacy:<password>@<host>:5432/<db>` |
| `privacy__database__password` | `ensure-db-role` | the same `<password>`, alphanumeric |
| `nats__password__privacy`, `nats__url__privacy` | NATS, `privacy` | as for the other users (see [6.5.0](#650)) |
| `privacy__blob__access_key_id`, `privacy__blob__secret_access_key` | `api`, `privacy` | with `privacy.blob.backend=s3` |

**`internal.tls.source=existingSecrets`** needs `internal.tls.existingSecrets.privacy`: like
`notifier`, `privacy` presents a certificate to NATS.

New `api` settings: `privacy.maxAttempts`, `privacy.ticketTtlSecs`,
`privacy.restrictionLiftNoticeDays`. Everything the `privacy` service reads is under `privacy.*`.

**Reverse proxies:** download tickets travel in the request path
(`/v1/privacy/downloads/<ticket>`). The app redacts them in its own logs; exclude that path from
your Ingress controller's or Gateway's access log, and do not let it buffer those responses to disk.

`helm rollback` to 6.5.x works: the 11.3.0 images ignore the new Secret keys, and the claim is
left in place.

## 6.5.0

**TankoVault v11.3.0's deploy hardening: per-service NATS users, a Valkey of TRAWL's own, and the
administrator seeded before the API opens registration.** It also binds the new
`frontend.hsts_max_age_secs` as `frontend.hstsMaxAgeSecs`, which is unset by default: the frontend
now sends `Strict-Transport-Security: max-age=63072000` on every response. Set it to `0` if the
Ingress or Gateway in front already adds the header.

**Per-service NATS users** (`nats.auth.enabled`, on by default). The bundled NATS now runs from a
config file that gives `api`, `control-plane`, `worker` and `notifier` a user each, limited to the
subjects upstream's `deploy/nats/nats.conf` allows them. The chart generates the four passwords
into its Secret, remembers them across upgrades, and hands each service only its own user's URL.
The upgrade restarts the NATS pod and rolls those four services once. A release that lets the
chart render its Secret needs nothing beyond `helm upgrade`.

A release on **`existingSecret`** with the bundled NATS gets no chart-rendered Secret, so add the
keys to yours before upgrading: `nats__password__api`, `nats__password__control_plane`,
`nats__password__worker`, `nats__password__notifier` (each starting with a letter and otherwise
alphanumeric: the server reads a number-like or boolean-like value as a non-string and refuses to
start), and for each the URL `nats__url__<same suffix>` =
`nats://<user>:<password>@<fullname>-nats:4222` (the bundled NATS Service), where `<user>` is
`api`, `control-plane`, `worker` or `notifier`. The broker refuses to start without
its passwords, and the services refuse to boot naming `nats.url` without their URL. The old
`nats__url` key is no longer read with the bundled NATS. To keep the open broker instead, set
`nats.auth.enabled=false`.

On **Argo CD**, or any renderer without `lookup`, a chart-rendered Secret gets fresh passwords on
every render, which the running broker and the services would disagree about. Set
`nats.auth.passwords.*` or use `existingSecret` there.

`helm rollback` to 6.4.x keeps working: the Secret still carries the credential-less `nats__url`
the older version reads.

`externalNats.perServiceSecret` next to the bundled NATS is now refused: the chart generates those
users, so the Secret's URLs would name credentials the broker does not have.

**TRAWL gets a Valkey of its own.** Its cookie jar used to live in the shared Valkey, which holds
the API's rate-limit buckets and the control plane's leader lock; a compromise of TRAWL's browser
could reach both. With `trawl.redis.url` unset the chart now deploys
`<fullname>-trawl-valkey` (`trawl.redis.resources`, `trawl.redis.maxMemory`), admitted
only from TRAWL, and the shared Valkey stops admitting TRAWL. The previously cached sessions are
not carried over, so the first solve per domain after the upgrade starts from a cold browser.

**`seed-admin` runs in the api pod.** It used to be a `post-install` Job, which ran after the API
was already serving registration: a stranger who registered the configured email or username
first left the install with no administrator. It is now an initContainer of the `api` pod, after
`migrate`, so the API never listens before the administrator exists. The step is create-only and
runs on every api pod start, as upstream's compose stack runs it on every `up`. That has one
consequence: an administrator whose email *and* username are both changed, or who is deleted, is
created afresh with the seeded password on the next api pod start; and if a stranger registers
the administrator's old email or username after a change, `seed-admin` fails and new api pods stall
in Init. **Set `bootstrap.seedAdmin.enabled=false` once the install has its administrator.** With
`services.api.enabled=false` it stays a Job.

## 6.3.0

**The NATS URL moves from `config.toml` into the Secret.**

The image declares `nats.url` a secret key, because a broker URL can carry a password, and
terrace-contract 0.13 refuses to count a secret key that is written into the configuration
document. The chart now writes the URL it derives from `nats` or `externalNats.url` into its
Secret as `nats__url` and projects it into the four services that speak to NATS, as it already did
for `database__url`. The URL itself does not change, so a release that lets the chart render its
Secret needs nothing beyond `helm upgrade`.

A release on **`existingSecret`** gets no chart-rendered Secret, so add the key to yours. It is
the URL the chart used to write: `nats://<release>-tankovault-nats:4222` for the bundled NATS, or
your `externalNats.url`. The pods mount the Secret with `optional: true`, so a missing key is not
a mount failure: control-plane, worker and notifier refuse to boot naming `nats.url`, and the API
starts without its live notification stream.

`externalNats.perServiceSecret` is unchanged and still takes precedence: under it no `nats__url`
is written or projected from the chart's Secret.

## 6.2.0

**TRAWL rolls out and spreads reliably on small clusters.**

The TRAWL Deployment previously set no `strategy`, so Kubernetes applied its 25%/25% default,
which at two replicas rounds to one surge pod and none unavailable. With required anti-affinity
and one TRAWL pod per node, the surge pod had no node to go to, nothing was allowed to go
unavailable, and every chart or image update waited forever. The `hard` shorthand could not be
used to avoid that either: its selector matched every bundled datastore, so a second TRAWL
replica stayed Pending on a cluster with fewer nodes than bundled pods.

This is the one deliberate default change: **`trawl.strategy` now defaults to
`{type: RollingUpdate, rollingUpdate: {maxSurge: 0, maxUnavailable: 1}}`**. A rollout replaces one
pod at a time instead of starting a second browser pool next to the first. A release on
`replicaCount: 1` loses its single replica briefly during each rollout, where it previously
briefly ran two; set `trawl.strategy` explicitly to keep the old behaviour:

```yaml
trawl:
  strategy:
    rollingUpdate:
      maxSurge: 25%
      maxUnavailable: 25%
```

Nothing else changes unless you set it:

| Value | What it does |
|---|---|
| `trawl.podAntiAffinity` | `soft` and `hard` now match TRAWL's own pods only, and from Kubernetes 1.33 only pods of the same revision (`matchLabelKeys: [pod-template-hash]`) |
| `trawl.strategy` | The Deployment's update strategy; `{type: Recreate}` drops the default `rollingUpdate` block by itself |
| `trawl.minReadySeconds` | How long a new pod must stay ready before the rollout moves on. Unset by default |
| `trawl.podDisruptionBudget` | A budget selecting TRAWL alone. Off by default; refused on a single replica |
| `trawl.browserLaunchTimeoutMs` | `BROWSER_LAUNCH_TIMEOUT_MS`. A launch that overruns it exits the process, so raise it on contended nodes |
| `trawl.browserContentProcesses` | `BROWSER_MAX_CONTENT_PROCESSES` |
| `trawl.extraEnv` | Extra variables, appended last. A name the chart sets is refused |
| `trawl.resources.limits.cpu` | Now accepted. TRAWL is the one workload in this chart that takes a CPU limit, because a Firefox pool can saturate every core on its node |

The same anti-affinity scoping applies to `valkey.podAntiAffinity`, which shared the defect.
Rendered output is unchanged for a release that does not set it.

### Replacing a hand-written `trawl.affinity`

If you worked around the old shorthand with an explicit term such as:

```yaml
trawl:
  affinity:
    podAntiAffinity:
      requiredDuringSchedulingIgnoredDuringExecution:
        - labelSelector:
            matchLabels:
              app.kubernetes.io/name: tankovault
              app.kubernetes.io/instance: <release>
              app.kubernetes.io/component: trawl
          matchLabelKeys: [pod-template-hash]
          topologyKey: kubernetes.io/hostname
```

it keeps working unchanged: an explicit `affinity` still replaces the shorthand entirely. On
Kubernetes 1.33 or later it can be replaced by:

```yaml
trawl:
  affinity: {}
  podAntiAffinity: hard
```

which renders the same term. Below 1.33 the shorthand omits `matchLabelKeys`, because an API
server without the field drops it silently. There, the default non-surging `strategy` is what
lets a `hard`-spread TRAWL roll with `replicaCount` equal to the node count. Keep your explicit
term if you depend on `matchLabelKeys` through the beta feature gate.

Either way, the new default `strategy` removes the need for spare room for a surge pod on any
node.

## 6.0.0

**Legal documents follow TankoVault 11's `body` field.**

TankoVault 11 removed `legal.dir` and the per-document `sources` paths: a document's text is now
a configuration value, `legal.documents.<slug>.body.<locale>`, and the service no longer opens a
file by path. The chart follows it, and the values schema refuses the old keys by path.

| Before | Now |
|---|---|
| `legal.documents.<slug>.content.<locale>` | `legal.documents.<slug>.body.<locale>` — same text, renamed |
| `legal.documents.<slug>.sources.<locale>` | Put the text itself under `body`. The service reads no paths any more |
| `legal.dir` | Remove it. There is no directory to point at |

`body` reaches the API as a file in its secrets directory, not through `config.toml`, so an edit
still reloads in place without moving `checksum/config`. The separate `legal` volume and its
mount at `legal.dir` are gone.

Two additions ride along: `legal.defaultLocale`, the locale served when a request matches none,
and `order` on each document, its position in the index.

## 5.9.0

**Per-service node placement, and a replica count for TRAWL.**

`nodeSelector`, `affinity`, `podAntiAffinity`, `tolerations`, `topologySpreadConstraints` and
`priorityClassName` are now settable under each `services.<name>`, and under `trawl` and
`valkey`, falling back to `defaults.*` (services) or rendering with no placement constraint at
all (`trawl`/`valkey`, which have no `defaults` block to fall back to) when left unset. Nothing
sets these anywhere today, so an existing release renders byte-identical.

This is what lets a subset of a release — say `worker` and `trawl` — run on a different node
pool than the rest, without moving the whole release:

```yaml
services:
  worker:
    nodeSelector:
      kubernetes.io/arch: arm64
trawl:
  nodeSelector:
    kubernetes.io/arch: arm64
```

`trawl.replicaCount` is also new (default `1`). TRAWL is stateless — its solved-session cache
lives in `redis`, not in the pod — so scaling it is correctness-safe, but each replica keeps its
own warm browser pool sized by `browserPoolSize`: memory cost scales by `replicaCount *
browserPoolSize`, not by `replicaCount` alone.

## 5.4.0

**Sentry error reporting and end-to-end tracing, off by default and inert while it is off.**

This release moves the images to TankoVault 8.5.0, which can report errors, panics and
distributed traces to Sentry, and surfaces that as `telemetry.sentry.*`. Off, nothing about a
rendered release changes: no key in any ConfigMap, no volume, no environment variable — and in
the image, no client, no panic hook and no layer is installed, so nothing leaves the process.

```yaml
telemetry:
  sentry:
    enabled: true
    dsn: https://<key>@<host>/<project>
    tracesSampleRate: 0.1
```

The switch belongs to the release rather than to each service, because one reader action is one
trace across the whole tier: the id rides the proxy hop the frontend opens to the API, every call
the API makes to `control-plane`, `sync` and `worker`, every NATS message the broker delivers,
and every solve the worker sends to `challenge-solver` and `render`. A service left unconfigured
is where that trace stops. Where one genuinely has to differ — a tier that should start no traces
of its own — `services.<name>.config.telemetry.sentry.<key>` is the highest-precedence layer and
overrides a single key on a single service.

### What to change

Nothing, on any release. Everything below applies only once you switch it on.

- **Open the egress.** This chart never reads the DSN, so it cannot open a hole for the ingest
  host, and three of the eight services — `frontend`, `control-plane`, `challenge-solver` — are
  granted no egress beyond the cluster at all. Under `networkPolicy.enabled` those three send
  nothing and the other five only reach what `networkPolicy.internetCidrs` allows. Name the
  ingest endpoint in `networkPolicy.extraEgress`, or in `networkPolicy.cilium.egress.toFQDNs`
  where a hostname can be expressed. **Getting this wrong is silent**: an SDK that cannot reach
  its endpoint queues events and then discards them; nothing fails, nothing logs, and the project
  simply stays empty.
- **Using `existingSecret`?** Add `telemetry__sentry__dsn` to it and leave `telemetry.sentry.dsn`
  empty. The chart projects the key whenever the switch is on and treats naming an existing
  Secret as the answer to "where is the DSN"; a key that is not actually in there is a boot
  failure naming it, on every service at once.
- **Expect the `frontend` pod to change shape.** It reads no other credential, so today it
  carries no secrets volume and no `TANKOVAULT_SECRETS_DIR`. Switching Sentry on gives it both.
- **It is a restart, not a reload.** `telemetry.*` is one of the two carve-outs from this chart's
  in-place configuration reload — the client is built once at boot. Roll the Deployments, or set
  `configReload.rolloutOnChange: true` so the chart does it.
- **`sendDefaultPii` stays off.** On, every event carries the client IP, the resolved user and
  the unredacted request headers — `Authorization` and `Cookie` included — to a third party, and
  it is also what stops the HTTP middleware redacting sensitive headers. If this deployment
  publishes a privacy policy under `legal.documents`, that policy is what the setting has to
  agree with.

### The two keys with no chart default

`telemetry.sentry.environment` and `telemetry.sentry.release` are empty, and empty is not the
same as unset-and-defaulted here. The service derives the environment from `TANKOVAULT_PROFILE`
and the release from the version the binary was built from, and the second is what makes a
regression attributable to a deploy — so leaving them empty is usually right, and the chart
writes neither key rather than writing a blank one. `serverName` behaves the same way and reports
nothing, which keeps a replica's hostname out of every event.

## 5.3.0

**The bootstrap Jobs were the one thing in this chart no network policy selected, so under a
default-deny that is not this chart's they ran with no allow rules at all.**

`bootstrap migrate`, `seed-admin` and `seed-providers` are Jobs — no Service, no Deployment — and
`tankovault.netpol.plan` emitted one policy per service and one per bundled datastore. These are
neither. `bootstrap` appeared in the plan exactly once, as an *ingress peer* on the bundled
PostgreSQL: admitted at the database, granted no egress of its own.

That costs nothing for as long as an unselected pod is an unrestricted pod. It stops being free
the moment something *else* covers the namespace — a `CiliumClusterwideNetworkPolicy` selecting
every endpoint outside `kube-system` is the usual one. The Jobs then run with zero allow rules and
the migration dies on its first lookup:

```
error communicating with database: failed to lookup address information: Try again
```

`Try again` is `EAI_AGAIN`: a DNS timeout, not `NXDOMAIN`. Nothing in it names a policy, so the
Job burns `backoffLimit` and the failure reads as a database outage. The **bundled** database
fails the same way, not only the external one — PostgreSQL admitting `bootstrap` on the ingress
side is worth nothing while bootstrap cannot resolve the host it is admitted to.

This release emits `<release>-tankovault-bootstrap` whenever a bootstrap Job actually renders:
`bootstrap.migrate.mode` resolving to `job`, or either seed step enabled. It grants DNS, plus the
bundled PostgreSQL on 5432 when `postgresql.enabled`, and nothing else.

### What to change

Nothing, on any release. The policy is additive: no existing object changes, and it renders only
when `networkPolicy.enabled` is already set.

- **Your database is outside the cluster.** No new value. `networkPolicy.extraEgress` (and
  `networkPolicy.cilium.extraEgress`) is appended to every policy this chart renders, so the rule
  you already wrote for the services now reaches these Jobs too. Emitting the policy is the whole
  of the fix — there is deliberately no `bootstrap.database.*` knob to keep in step with it.
- **You audit policy objects.** One new object per release, two under the default
  `bootstrap.migrate.ordering: helmHook` — see below. Both carry
  `app.kubernetes.io/component: bootstrap`.
- **You use `networkPolicy.extraIngress`.** It is not added to the bootstrap policy, which claims
  the egress direction only: those Jobs listen on nothing, and claiming ingress would invent a
  denial out of an object written only to let them out. Under Cilium the object carries no
  `ingress:` key and states `enableDefaultDeny: {ingress: false}`; in the portable dialect
  `policyTypes` names just `Egress`. The service policies are unchanged and still claim both.

### Getting it applied before the Job, which is a separate problem

- **`ordering: helmHook`** (the default). The migration is a `pre-install,pre-upgrade` hook, and
  Helm applies every hook of an event before any of the release's own manifests — so a plain
  policy resource does not exist yet when the Job runs, and the fix would not apply at all in the
  default ordering. A second copy, `<release>-tankovault-bootstrap-hook`, is rendered as the same
  hook at weight `-10` (the Job is `-5`) and deleted once the event succeeds. Safe rather than a
  second race: Helm runs every hook in an event to completion before applying any
  `hook-succeeded` deletion.
- **`ordering: argoSyncWave`.** The plain policy takes `bootstrap.migrate.argoSyncWaveBase` minus
  one. Argo CD orders resources inside a wave by kind from a fixed list that `Job` is on and a
  policy object is not, and unlisted kinds sort last — so the same wave would apply the policy
  after the pod it protects. If you give anything the migration depends on an explicit wave, it
  now needs to sit below the policy's, not just below the Job's.

The seed steps need neither. They are `post-install`, which runs after the release's manifests.

## 5.1.0

**Internet egress is dual-stack, because some provider origins only answer over IPv6.**

`networkPolicy.internetCidrs` now defaults to `["0.0.0.0/0", "::/0"]`, and the private-range
carve-outs are chosen per address family instead of coming from one shared list.

A handful of provider origins answer an IPv4 client with a bare nginx `404` on every route and
serve the same request normally over IPv6. TankoVault 7.3.0 resolves IPv6-first in response, which
only helps if the pods have a v6 address *and* the egress policy permits it — otherwise the fetch
is denied by policy, and a policy drop surfaces as a connect timeout that names nothing.

The v6 carve-outs are `fc00::/7`, `fe80::/10`, `::ffff:0:0/96` and the four NAT64 well-known-prefix
images of the v4 private ranges. The last five exist because `::ffff:169.254.169.254` and
`64:ff9b::a9fe:a9fe` are both the cloud metadata endpoint, and the v4 excepts do not cover either.
Public IPv4 over NAT64 is unaffected.

### What to change

Nothing, on a default release: the new rule permits egress the pods could not previously make, and
it matches no traffic at all on a single-stack cluster.

Two cases need attention:

- **You override `networkPolicy.internetCidrs`.** Your value is taken as written, so a v4-only
  list keeps those providers failing. Add `::/0`:

  ```yaml
  networkPolicy:
    internetCidrs:
      - 0.0.0.0/0
      - ::/0
  ```

  Omit it deliberately if you do not want IPv6 egress. Nothing else breaks.

- **You audit egress policy.** The worker, sync, notifier, render and the bundled TRAWL each gain
  an `::/0` `ipBlock` (or `toCIDRSet` entry under Cilium). `networkPolicy.cilium.egress.toFQDNs`
  is unchanged and still replaces the CIDR rule outright — it covers both families already, since
  Cilium enforces an FQDN rule against the addresses its DNS proxy saw returned, AAAA included.

Getting an IPv6 address onto the pods is the cluster's dual-stack configuration and outside this
chart. Without it the stack runs exactly as before.

### Also in this release: `sirenscans` is retired

TankoVault 7.3.0 drops the `sirenscans` preset — its origin answers a bare nginx `404` on every
route through a fully solved real browser, while a sibling install answers normally, which is a
dead origin rather than a block. `witchscans` moved platform and keeps its slug, so nothing has to
be done for that one.

Retiring a preset deliberately leaves any *installed* provider row alone, so on a release that ran
with `bootstrap.seedProviders.enabled=true` the row survives the upgrade and keeps being
scheduled. **Pause or delete it by hand in the admin console.** Nothing will remind you, and its
tasks will keep failing until you do.

## 5.0.0

**Resource t-shirt sizes are gone. Every workload states its requests and limits outright.**

`resourcesPreset` is removed from `defaults`, from every entry under `services`, from
`bootstrap`, from `postgresql`, `valkey`, `nats` and from `metrics.natsExporter`. `resources` is
the only knob left, and it now ships with the numbers each preset used to expand to — so a
release that never overrode a preset gets byte-identical pods and needs no change at all.

A preset was a word that meant something different in every chart, and reading the library was
the only way to find out what `medium` actually reserved. The values file now says it.

### What to change

Only a release that set a preset explicitly. Substitute the block it stood for:

| Preset | requests | limits |
|---|---|---|
| `nano` | `cpu: 10m`, `memory: 32Mi` | `memory: 64Mi` |
| `micro` | `cpu: 25m`, `memory: 64Mi` | `memory: 128Mi` |
| `small` | `cpu: 50m`, `memory: 128Mi` | `memory: 256Mi` |
| `medium` | `cpu: 100m`, `memory: 256Mi` | `memory: 512Mi` |
| `large` | `cpu: 250m`, `memory: 512Mi` | `memory: 1Gi` |

```yaml
# Before
services:
  api:
    resourcesPreset: large

# After
services:
  api:
    resources:
      requests:
        cpu: 250m
        memory: 512Mi
      limits:
        memory: 1Gi
```

No preset ever set a CPU limit, and the defaults still do not: a CPU limit cannot protect the
node the way a memory limit does — it only throttles the workload that owns it once it is hit.
Set `resources.limits.cpu` if you want one.

`services.<name>.resources` is merged over `defaults.resources`, so a service that differs in one
number states only that number.

**`networkPolicy.cilium.enableDefaultDeny` is new**, defaulting to `true` — which is what the
policies already stated unconditionally, so this changes nothing unless you set it to `false`.
`networkPolicy.extraIngress` and `networkPolicy.extraEgress` now render through the chart's
template renderer, so `{{ ... }}` inside them is evaluated rather than emitted literally. Rules
that contained no Go template syntax are unaffected.

## 4.0.0

**The shared internal token is gone, and it does not fail gracefully.**

`TANKOVAULT_INTERNAL__TOKEN` — one value, byte-identical on every service — is **refused at boot**
by app 4.0.0, in every profile, with an error naming its replacements. There is no dual-accept
window. A release upgraded to this app version while still carrying the shared token does not
weaken, degrade or fall back: every service that receives it stops.

That single value used to open every privileged route on every service, so any one compromised
pod yielded the credential for all of them. Each caller now has its own, and each callee carries a
compiled-in table of which callers may reach which routes. Exactly two services make privileged
calls:

| Service | Calls | Called by |
|---|---|---|
| `api` | control-plane, sync, worker | — (public edge) |
| `worker` | challenge-solver, render | api |
| `control-plane`, `sync` | — | api |
| `challenge-solver`, `render` | — | worker |
| `notifier`, `frontend` | — | — |

`worker` is the only service that is both.

### What to change

The chart fails the render if `internal.token` is set, with the migration path in the message —
so a values file carrying it cannot reach a cluster. Pick a mode:

```yaml
# The default. cert-manager issues one certificate per service and renews them; the CA is read
# from the `ca.crt` key it writes into each Secret, so this is the whole configuration.
internal:
  identity: mtls
  tls:
    certManager:
      issuerRef:
        name: internal-ca
        kind: ClusterIssuer
```

```yaml
# The same mode from certificates you already have. No cert-manager, no controller, no CRDs.
internal:
  identity: mtls
  tls:
    source: existingSecrets
    existingSecrets:
      api: tankovault-api-tls
      controlPlane: tankovault-control-plane-tls
      worker: tankovault-worker-tls
      notifier: tankovault-notifier-tls
      sync: tankovault-sync-tls
      challengeSolver: tankovault-challenge-solver-tls
      render: tankovault-render-tls
```

```yaml
# No CA required. The chart generates one token per caller and remembers both across upgrades.
internal:
  identity: token
```

Nothing else moves. Both modes authorise identically — only identification differs — so no route,
no permission and no `config` key changes with the mode.

> [!WARNING]
> **`existingSecret` releases get no render-time warning.** The chart never reads that Secret's
> contents, so it cannot see a stale `internal__token` in it and the break surfaces as every pod
> failing to boot at once. Remove that key. Under `identity: token` add `internal__tokens__api`
> and `internal__tokens__worker` in its place — those two are keyed by caller rather than by
> configuration path, because one token is read as `internal.caller.token` by the caller and as
> `internal.peers.<caller>.token` by each of its callees, and the projection maps each key onto
> the path the reading pod expects. Under `mtls` no internal credential is needed at all.

### Under `mtls`, the upstream URLs become `https://`

The chart derives them, so there is nothing to set — but it is worth knowing why the render
changes. `control_plane_url`, `sync_url`, `worker_url` and `worker.challenge_solver_endpoint`
follow `internal.identity`, because upstream refuses to boot on a plaintext peer URL in that mode:
the connection would be accepted, offer no client certificate and encrypt nothing, while the
peer's own configuration still says it requires both.

The frontend's `api_upstream` stays `http://`. That hop is a reverse-proxied public request rather
than an internal call, and the frontend holds no certificate in either mode.

The probes stay plaintext too. `/health` and `/ready` are mounted outside the authenticated stack
and stay on a plain listener under `mtls`, because a kubelet probe presents no client certificate.

### Prerequisites `mtls` adds

- **An internal PKI**, in one of two shapes. `source: certManager` (the default) needs
  cert-manager and an issuer named by `internal.tls.certManager.issuerRef`; the chart refuses to
  render without the `cert-manager.io/v1` API rather than producing Certificates the API server
  rejects. `source: existingSecrets` needs no controller at all — one `kubernetes.io/tls` Secret
  per service, never one shared by two, each valid for the Service name its peers dial. Renewal is
  then yours to arrange, which is why cert-manager is the recommended source.
- **A CA every service can verify peers against.** By default this is the `ca.crt` key of the
  keypair Secret each pod already mounts, so there is nothing extra to install.
  `internal.tls.ca.source=configMap` reads a trust-manager `Bundle` instead — the more robust
  setup, and the only option when your issuer does not populate `ca.crt`.
  `internal.tls.ca.bundle.create` renders the Bundle if your cluster has no cluster-wide one; it
  is off by default because a Bundle is cluster-scoped and two releases would fight over the name.
- **A TLS-enabled NATS.** Under `mtls` each service presents the same client certificate to the
  broker and requires TLS on that connection. The bundled `nats` serves plaintext only, so
  `nats.enabled=true` with `identity: mtls` is refused at render time. Use `externalNats.url`, or
  stay on `identity: token` for the bundled evaluation stack.

`identity: token` needs none of these, which is why it exists.

### NetworkPolicies are tightened to the same graph

Two ingress edges are removed, because nothing ever used them: `worker` no longer admits
`control-plane`, and `render` no longer admits `challenge-solver`. Neither had a matching egress
rule on the other side, so no traffic is affected — and `render` and `challenge-solver` both fetch
caller-supplied URLs, which makes "exactly one caller" worth being exact about. The
frontend-to-`api` edge stays: it is the public request path, not an internal call.

### Per-service NATS accounts

`externalNats.perServiceSecret` names a Secret holding one NATS URL per service slug, projected
into each pod as `nats__url` in place of the derived one. This is how a broker is told that
`notifier` may not publish scan tasks — the accounts themselves are NATS server configuration, and
the services can only present what you give them here.

## 3.5.0

**"Why is this scan slow" becomes a metric.** Nothing to do, and no values changed: the chart's
rules and the scan-pipeline dashboard grow a section that reads three metrics app 3.7.0 already
emits — `scan_stage_duration_seconds`, `scan_task_pace_wait_seconds` and
`provider_pace_wait_seconds`. A release already on appVersion 3.7.0 starts populating the new
panels on the next scrape; one on anything older sees them empty, exactly as the backlog row is
empty without the NATS exporter.

Five recording rules and two alerts come with it. Both alerts are `severity: info`, because
neither is an outage — they are the two halves of a diagnosis that `scan_task_duration_seconds`
alone could not make:

| Alert | Says | Remedy |
|---|---|---|
| `TankoVaultScanPaceBound` | over 80% of a provider's task time is spent waiting for permission to send | raise `politeness.rps` or lower `crawl_delay_ms` for that provider, or accept the duration — no code change will help |
| `TankoVaultScanIngestBound` | over half of a provider's stage time is `series_ingest`, and the crawl budget is not the reason | the database, not the provider; a newly added provider's first full scan is the benign case |

If you route `severity: info` to a channel anyone reads, expect `TankoVaultScanPaceBound` to fire
on any provider you have deliberately configured to be crawled slowly. That is the alert being
correct rather than noisy, but it is a standing condition, not an event — silence it per provider
rather than raising the threshold, which would only move the line.

## 3.4.0

**Gateway API exposure and a Cilium policy engine.** Nothing to do: both are opt-in, both default
off, and a release that changes neither renders byte-identically to 3.3.6 apart from the chart
version label.

### `gateway.*`

`ingress` and `gateway` are independent switches, so there is no migration window to schedule —
turn `gateway` on while the Ingress is still serving, cut DNS over, then turn `ingress` off. What
this chart owns is the `HTTPRoute`; the `Gateway` belongs to whoever runs the cluster, and
`gateway.parentRefs` names it.

| Ingress | Gateway API |
|---|---|
| `ingress.className` | `gateway.parentRefs` — the Gateway, not the class |
| `ingress.host` | `gateway.host` |
| `ingress.path` / `ingress.pathType` | `gateway.path`, or `gateway.filters` for anything richer |
| `ingress.tls.enabled` | `gateway.tls.enabled` |
| `ingress.tls.secretName` | the Gateway listener's `certificateRefs` — theirs, unless `gateway.create` |
| `ingress.url` | `gateway.url` (takes precedence over `ingress.url`) |
| `ingress.api.*` | `gateway.api.*` |
| an `ssl-redirect` annotation | `gateway.httpsRedirect.enabled` |
| a `proxy-read-timeout` annotation | `gateway.timeouts` |

> [!IMPORTANT]
> `gateway.tls.enabled` is what the derived external URL takes its scheme from — the same job
> `ingress.tls.enabled` does — and it applies even when the Gateway is somebody else's, because it
> states that the hostname is served over HTTPS, not that this chart terminates it. Leaving it off
> while the application's `auth.cookie_secure` is true yields an `http://` origin, a session
> cookie that is never sent back, and a login that lands straight back on the sign-in page. The
> chart now refuses that combination at render time.

The NetworkPolicies follow on their own: the frontend admits the Gateway's data plane when
`gateway.enabled` is set, the API when `gateway.api.enabled` is, and the peer is derived from
`gateway.parentRefs`.

### `networkPolicy.engine`

`kubernetes` (the default, and what every existing release already renders), `cilium`, or `both`
for a CNI migration. The twelve per-service policies are now rendered from one derived topology
that both dialects read, so they cannot describe different graphs — and the portable output is
unchanged from 3.3.6.

The reason to switch is the internet rules. `worker`, `sync`, `notifier`, `render` and the bundled
TRAWL need outbound access, and `networking.k8s.io/v1` can only say that as `0.0.0.0/0` minus
RFC1918 and the metadata endpoint. `networkPolicy.cilium.egress.toFQDNs` replaces it with the
hosts those tiers actually talk to. Note it *replaces* rather than adds: emitting both would leave
the broad rule in place.

## 3.3.0

**`appVersion` moves to 3.3.0**, and with it the nine image digests.

Nothing to do. No value is renamed or removed, no default changes, and a release that is not
behind Cloudflare renders byte-identically to 3.2.0 on the new images. Upstream 3.3.0 also adds
catalogue bulk-delete and purge to the admin console, and accepts a security key at the
confirm-it-is-you prompt; neither needs anything from this chart.

### `cloudflare.scriptNonce` and `cloudflare.turnstile`

The frontend hashes every inline script in the SPA shell at startup and serves the result as its
`script-src`. Cloudflare's bot products — Bot Fight Mode, JavaScript Detections, the challenge
platform — inject their own inline `<script>` *at the edge*, after that hash was taken, so the
policy refuses it and the detection silently never runs. Nothing upstream can fix that from
inside the process, so TankoVault added two opt-ins and this chart exposes them as a top-level
`cloudflare` block:

```yaml
cloudflare:
  scriptNonce: true
  turnstile: false
```

They render into the frontend's own TOML as `[frontend.cloudflare]` and reach no other service —
the frontend is the only tier that assembles a Content-Security-Policy. Setting either while
`services.frontend.enabled=false` now fails the render rather than accepting a flag nothing
serves.

Both default off, which is the state every existing release is already in. Turn them on only if
you really are behind Cloudflare, and read
[Running behind Cloudflare](README.md#running-behind-cloudflare) first — in particular that
Rocket Loader must be off for the hostname (it breaks the SPA outright, with or without these
flags) and that the app shell must not sit behind an edge cache while `scriptNonce` is on.

## 3.2.0

**`appVersion` moves to 3.2.0**, and with it the nine image digests.

Chart versions 3.1.1 through 3.1.10 carried TankoVault from 1.3.0 to 3.1.0 — fifteen releases and
two majors — by repinning those digests and nothing else. That is correct for a chart whose
`config` is a free-form TOML tree: every key those releases added was already settable, and no
default changed under anyone. It also means none of it was written down, and three of the changes
alter what a running deployment does. **No value is renamed or removed here**, and the schema
migrations run themselves; what follows is the part no migration can tell you.

### Adult content is now gated, and it was gated by chart 3.1.9

TankoVault 3.0.0 excludes any series flagged adult from Discover, from search and from the
recommender unless the `catalogue.adult_content` feature flag is on *and* the reader has opted in
with an age attestation. The flag ships **off**, so a release that was serving such series stopped
when its images moved to `v3.0.0` — which chart 3.1.9 did, without saying so. If your Discover
counts fell around that upgrade, this is why.

Nothing needs undoing, and the chart still exposes no value for the flag on purpose. See
[Adult content is gated off](README.md#adult-content-is-gated-off-and-this-chart-does-not-open-it)
for how the classifier decides, and for `metadata.tags.adult_tags` if your providers use terms the
shipped set does not cover.

### `metadata.priority` is read by the worker now, not only by sync

Two writers put metadata on a series row — the worker's catalogue scan and sync's enrichment pass
— and as of TankoVault 1.3.3 both read `metadata.priority`. Before that only sync did, which made
the priority ineffective in practice: the scan runs far more often, so every enriched description
was overwritten by the next scrape and `content_type`/`status` reverted to the `unknown` the
adapters hardcode.

**If you set `metadata.priority` under `services.sync.config`, move it to the top-level `config`**
so the worker gets it too. Nothing fails if you do not — the worker falls back to the shipped
default of AniList before the adapters, which is also what the key usually says — but the override
you wrote will not be the one that wins. The section also gained `content_type`, `status` and
`release_year` lists, and a sibling `metadata.tags` guard over which scraped "genres" are allowed
to become tags at all; both are documented under
[Metadata authority and the tag guard](README.md#metadata-authority-and-the-tag-guard).

### Worker crawl concurrency is visible

TankoVault 3.1.0 added `worker.max_concurrent_providers`, defaulting to 4, and a
`scan_tasks_inflight` gauge to go with it.

- **One recording rule is added**, `namespace_job:scan_tasks_inflight:avg`, to the existing
  `tankovault-scan-recording` group. `metrics.prometheusRule` still produces 21 groups. No alert:
  neither a saturated worker nor an idle one is a fault, and the cap is a configuration value
  Prometheus cannot see, so any threshold would be a guess.
- **The scan-pipeline dashboard's *Active provider lanes* panel is renamed** to *Providers in
  flight, and lanes with work* and plots the new series beside the 30-minute lane count. No new
  ConfigMap key and no new `GrafanaDashboard`.
- **Raise `database.max_connections` if you raise the cap.** It is 16 per replica and the pool is
  not sized from the concurrency; a scan that cannot acquire a connection times out and reads like
  a database fault. See
  [Crawl concurrency and the connection pool](README.md#crawl-concurrency-and-the-connection-pool).

### Two-factor authentication arrives with app 3.2.0

TankoVault gained MFA — authenticator apps, security keys, recovery codes and step-up prompts —
in [288ace0](https://github.com/TimSchoenle/TankoVault/commit/288ace009fef068d7188d263406d0c95a52cfceb),
released as app 3.2.0 and pinned here. **This is the change in this version most likely to
surprise an operator**, because it can lock an administrator out of the console on first sign-in
rather than at upgrade time.

- **`auth.mfaEncryptionKey` is new**, and generated when `services.api` is enabled, so a default
  install needs nothing. It is projected into `api` only, and **must never change once anyone has
  enrolled** — a TOTP secret is symmetric, so rotating the key locks every enrolled account out of
  its second factor. Back it up alongside `auth.passwordPepper`.
- **If you use `existingSecret`, add `auth__mfa_encryption_key` to it** — base64 of exactly 32
  bytes, `openssl rand -base64 32`. The chart generates nothing when `existingSecret` is set, and a
  missing key disables authenticator-app enrolment rather than failing, which is the harder failure
  to notice.
- **A second factor is required for administrators by the authorization path, not a feature flag.**
  Any account holding an administrative permission — which the seeded administrator does, all of
  them — must enrol before it can administer anything. There is nothing to switch off, and this is
  why the chart generates the key rather than leaving it to be discovered: without it, a hardware
  security key is that account's only route into the console.
- **`accounts.mfa_required` ships off** and is the flag that extends the requirement to every
  account. Turning it on confines everyone without a second factor to the enrolment surface.
- `auth.totp_issuer`, `auth.step_up_ttl_minutes` and `auth.mfa_challenge_ttl_minutes` are ordinary
  `config` keys with working defaults; see
  [Two-factor authentication](README.md#two-factor-authentication).

Migration `0043` renames `user_passkeys` to `user_webauthn_credentials` and gives each row a
`purpose`, so a passkey and a security key cannot be the same authenticator — existing passkeys are
backfilled as first-factor credentials and keep working. It runs with the rest of this upgrade;
nothing is required of you.

### The rest

- **The installer's first account now holds `system.superuser`**, a grant that answers every
  permission check including capabilities added by later releases. `bootstrap.seedAdmin` claims it
  only while that account is the only one in the database; migration `0042` grants it retroactively
  to the earliest account holding `users.permissions`, so an existing deployment's owner already
  has it and a deployment with no such holder gets none. It cannot be granted from the permission
  editor, and a permission edit that omits it leaves it alone rather than revoking it. The seed
  Job's log says which of the two happened.
- **Notification preferences gate delivery** as of TankoVault 2.0.0, and readers who never touched
  them get the shipped defaults — which do *not* notify on series they marked `dropped` or
  `completed`. Every other kind and status stays on. Chapters of one series also coalesce into a
  single unread row instead of one row each; existing history is left ungrouped rather than
  rewritten.
- **Four automatic-merge guards are settable** under `config.matching`, all on by default, so the
  duplicate sweep queues a suspicious pair for review instead of merging it. This is only a
  documentation change here — the guards have been on since TankoVault 1.4.x. See
  [Automatic-merge guards](README.md#automatic-merge-guards).

## 3.1.0

This version moves to TankoVault 1.3.0, which adds the recommender. Two things need reading
before you upgrade an existing release, one for each kind of database.

**On an external database**, install pgvector first — see
[Recommendations need pgvector](README.md#recommendations-need-pgvector). Migration `0027` will
not run without it, and there is nothing a chart can do to detect that ahead of time.

### `postgresql.enabled=true`: REINDEX once, after the upgrade

**This is a required step for any existing release running the bundled database, and nothing
will tell you if you skip it.** Fresh installs are unaffected.

Getting pgvector meant moving the bundled image from Alpine to Debian, and those two sort text
differently under the same `en_US.utf8` locale name — musl compares by byte, glibc compares
linguistically:

| | `ORDER BY t` |
|---|---|
| `postgres:18-alpine` (musl) | `A, B, _z, a, a-b, ab, b` |
| `pgvector/pgvector:pg18` (glibc) | `a, A, a-b, ab, b, B, _z` |

Every btree index on a `text` or `varchar` column was built under the first ordering and is not
valid under the second. The consequence is silent, and it is wrong answers rather than errors:
an index scan can skip rows that are really there, and a unique index can stop rejecting
duplicates. Verified with `amcheck` against a data directory carried across the two images —
`bt_index_check` reports `item order invariant violated` immediately after the swap.

PostgreSQL issues **no warning**. It warns on a collation change only when the database records
a collation version to compare against, and a cluster initialised by the Alpine image records
none (`pg_database.datcollversion` is null).

The whole fix is one command, run once, after the new image is serving:

```shell
kubectl -n <namespace> exec -it <release>-tankovault-postgresql-0 -- \
  psql -U tankovault -d tankovault -c 'REINDEX DATABASE tankovault;'
```

`REINDEX DATABASE` takes locks on each index as it rebuilds it, so run it in a window where a
pause is acceptable, or use `REINDEX DATABASE CONCURRENTLY` to trade speed for staying online.
The chart prints this instruction in its upgrade notes too, and deliberately does not run it
for you: on a large catalogue it is a long operation with real locking behaviour, and that is
an operator's decision to schedule.

### The rest of 3.1.0

- **`appVersion` is 1.3.0** and all nine service images are repinned to their `v1.3.0` digests.
  The upgrade order is the one the chart already enforces — the migration runs ahead of the
  rollout — and the migration is the step that needs pgvector.
- **The bundled PostgreSQL image changed** from `postgres:18-alpine` to `pgvector/pgvector:pg18`,
  as above. If you pinned `postgresql.image.*` yourself, move it to an image that has pgvector.
- **On a capacity-constrained cluster, set `defaults.strategy.rollingUpdate.maxSurge: 0` for the
  upgrade.** Every chart-version bump rewrites the `helm.sh/chart` and `app.kubernetes.io/version`
  pod labels, so an upgrade rolls every workload — the bundled datastores included, which means
  the database pod is deleted and recreated. The default rollout asks for its replacement pods
  before retiring the old ones, and if the surge takes the CPU the database just released,
  nothing recovers: no service passes a readiness probe without the database, so no old pod is
  ever retired and the capacity never comes back. `maxSurge: 0` retires before it replaces. This
  is not new in 3.1.0 — it applies to any version bump with the bundled datastores on tight
  nodes — but it is worth knowing before an upgrade that also has a REINDEX after it.
- **Two alerts are added**, `TankoVaultRecsysBuildFailing` and `TankoVaultRecsysShelvesEmpty`, with
  seven recording rules behind them under `tankovault-recsys-recording`. `metrics.prometheusRule`
  therefore produces 21 groups where it produced 19.
- **The scan-pipeline dashboard gains a `Recommendations` row.** No new ConfigMap key and no new
  `GrafanaDashboard`; the existing `tankovault-scan-pipeline.json` grew five panels.
- **Nothing is switched on by this chart.** The recommender is gated on the
  `catalogue.recommendations` feature flag in the admin console, and its build cadence has
  working defaults — see [Build cadence and cost](README.md#build-cadence-and-cost). With the
  flag off nothing builds and nothing is served, so the new rules evaluate against no data and
  stay dark rather than firing.

## 3.0.3

**Read this before upgrading any release that runs a bundled datastore with persistence.** The
fix in this version is complete for new installs and requires one manual step for existing ones.

Until 3.0.3 the chart stamped the full label set — including `helm.sh/chart` and
`app.kubernetes.io/version` — onto the `volumeClaimTemplates` of the bundled NATS and
PostgreSQL StatefulSets. That block is part of the StatefulSet **spec**, which Kubernetes
refuses to update for any field other than `replicas`, `ordinals`, `template`,
`updateStrategy`, `revisionHistoryLimit`, `persistentVolumeClaimRetentionPolicy` and
`minReadySeconds`. Both of those labels move on every release, so any version bump of this
chart made the next in-place upgrade fail:

```
StatefulSet.apps "tankovault-nats" is invalid: spec: Forbidden: updates to statefulset spec
for fields other than 'replicas', 'ordinals', 'template', 'updateStrategy',
'revisionHistoryLimit', 'persistentVolumeClaimRetentionPolicy' and 'minReadySeconds' are
forbidden
```

The claim templates now carry only labels that are stable for the lifetime of a release
(`name`, `instance`, `managed-by`, `component`), so this cannot recur.

**It does not repair an existing install.** The StatefulSet already running still carries the
old labels, and the corrected render still differs from them — so the upgrade is rejected on
exactly the same field until the object is recreated once:

```shell
kubectl delete statefulset <release>-nats -n <namespace> --cascade=orphan
```

Repeat for `<release>-postgresql` if the bundled database is in use. If you are unsure of the
names:

```shell
kubectl get statefulset -n <namespace> -l app.kubernetes.io/instance=<release>
```

Then upgrade as usual. This is safe, and it is worth knowing exactly why rather than having to
reason it out under a failing sync:

- **The data survives.** The chart sets no `persistentVolumeClaimRetentionPolicy`, so it
  defaults to `Retain`/`Retain` and the PVCs carry no owner reference to the StatefulSet. The
  JetStream and PostgreSQL volumes are untouched however the StatefulSet is deleted.
- **The service stays up.** `--cascade=orphan` deletes only the StatefulSet object; the pod
  keeps running throughout.
- **No second pod appears.** The recreated StatefulSet's selector is `name`/`instance`/
  `component` only and is unchanged between versions, so it adopts the orphaned pod rather
  than starting a rival. It then rolls it once to pick up the new image — which the upgrade
  was going to do anyway.

Argo CD users: perform the delete manually, then sync. Do not add the StatefulSet to a
`Replace=true` sync policy — that would delete the pod along with it.

### `nameOverride` on the bundled datastores

Also fixed here, and unrelated to the above. The bundled datastores rendered their selector and
their pod template against two different contexts, so under `nameOverride` the two disagreed on
`app.kubernetes.io/name` and the API server rejected the workload outright with "`selector` does
not match template `labels`". `nameOverride` broke the bundled NATS, PostgreSQL, Valkey, TRAWL
and NATS exporter rather than renaming them. If you were affected you will not have a running
release to upgrade — install normally.

## 3.0.2

Three corrections to the rules 3.0.0 introduced, all found by evaluating them against synthetic
series rather than only checking that they parse.

- **`TankoVaultLatencyCritical` could never fire.** It compared p99 against `> 10`, and
  `histogram_quantile` cannot return a value above the highest finite bucket — a service whose
  every request takes a minute reports exactly `10`. The threshold is now `>= 10`.
- **`namespace_consumer:events_queue_depth:current` is renamed to
  `namespace_consumer_name:events_queue_depth:current`**, because it groups by `consumer_name` and
  a recorded series' level prefix is meant to be its label set. If you referenced the old name in a
  query of your own, update it; nothing inside the chart still does.
- **`TankoVaultWorkerTargetsAbsent`'s runbook** no longer interpolates `{{ $labels.namespace }}`.
  `absent()` builds its series from equality matchers only, so under
  `metrics.prometheusRule.scope=none` that label does not exist and the runbook rendered a
  `kubectl -n  ...` command with a hole in it.

## 3.0.0

The observability surface was rebuilt for Kubernetes. Nothing outside `metrics.*` changed, and a
release that does not enable metrics is unaffected.

**The alerting and recording rules are new.** The previous set was carried over from a
docker-compose stack and large parts of it could never fire in a cluster: readiness came from a
blackbox exporter this chart does not deploy, the replica count aggregated every scrape job in the
cluster, the JetStream queue-depth series had no producer, and the runbooks gave
`docker compose logs` commands.

- **Recorded series are renamed.** Every rule now aggregates by `namespace` as well as `job`, and
  the names say so: `job:http_requests:rate5m` is now `namespace_job:http_requests:rate5m`, and so
  on for all of them. Without namespace in the aggregation the recorded series lose the label and
  nothing downstream can be scoped. Saved Grafana queries and any downstream rules of your own
  need updating.
- **Alerts removed:** `TankoVaultReadinessProberDown` (no prober any more),
  `TankoVaultWorkerFleetIncomplete` (hardcoded compose's `replicas: 2`; use
  `KubeDeploymentReplicasMismatch`), `TankoVaultPrometheusRuleEvaluationFailing` (use
  `PrometheusRuleFailures`).
- **Alerts added:** `TankoVaultDependencyDown`, `TankoVaultVersionSkew`,
  `TankoVaultAuthFailureSurge`, `TankoVaultDatabasePoolSaturated`,
  `TankoVaultProviderFetchFailing`, `TankoVaultProviderThrottlingHeavily`,
  `TankoVaultScanTasksFailing`, `TankoVaultNoSchedulerLeader`, `TankoVaultSplitBrainScheduler`,
  `TankoVaultChaptersAllRejected`, `TankoVaultNotificationDeliveryFailing`,
  `TankoVaultNotificationEventsFailing`, `TankoVaultSseEventsUndeliverable`,
  `TankoVaultAniListRateLimited`.
- **`metrics.prometheusRule.scope` is new and defaults to `namespace`**, which rewrites every
  expression to match only this release's series. Set it to `none` to keep the previous
  cluster-wide behaviour.
- **The dashboards no longer pin a datasource UID.** The old one referenced
  `tankovault-prometheus`, a name provisioned by upstream's compose stack and absent from every
  cluster; both dashboards now expose a `Data source` picker and a `Namespace` picker. A second
  dashboard, `tankovault-scan-pipeline`, is added, so `metrics.dashboard.enabled` now produces two
  ConfigMap keys and, on the operator path, two `GrafanaDashboard` resources.
- **`metrics.natsExporter` is new**, off by default. The queue-depth alerts and the pipeline
  dashboard's backlog row need it.

## 2.0.0

TankoVault 1.0.0 replaced FlareSolverr with [TRAWL](https://github.com/germondai/trawl) as its
solver back-end, and this chart follows. The rename is mechanical:

| 1.x | 2.0.0 |
|---|---|
| `flaresolverr.enabled` | `trawl.enabled` |
| `flaresolverr.image.*` | `trawl.image.*` (now `ghcr.io/germondai/trawl`) |
| `flaresolverr.runAsUser` | `trawl.runAsUser` |
| `flaresolverr.shmSize` | `trawl.shmSize` |
| `flaresolverr.resourcesPreset` | `trawl.resources` (no preset fits a browser tier) |
| `externalFlaresolverr.url` | `externalTrawl.url` |
| — | `trawl.browserPoolSize`, `trawl.redis.*` (new) |

There is no compatibility shim: the old keys are rejected by `values.schema.json`, so an upgrade
that missed one fails at render rather than quietly dropping the solver.

Order matters in one direction only. TRAWL serves FlareSolverr's `/v1` API as well as its own, so
a TankoVault 0.4.x release keeps working once the container behind `externalTrawl.url` is swapped;
the reverse is not true. The chart emits `solver.trawl_endpoint`, which only TankoVault 1.0.0 and
later read — upgrade the application first, or in the same step.
