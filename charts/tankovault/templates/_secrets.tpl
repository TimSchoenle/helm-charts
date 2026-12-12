{{/*
A credential the chart generates for itself and then remembers.

`lookup` reads the value back out of the Secret this chart already created, so a `helm upgrade`
never silently rotates a generated credential out from under whatever is already using it: a
rotated database password no longer matches the server it was initialised with, and a rotated
AniList key can no longer open the tokens it sealed. Only a genuine first install generates one.

MUST be called at most once per rendered document — the fallbacks are random, so a second call
in the same document would yield a different value. Everything that needs one therefore goes
through `tankovault.secretData`, which resolves each into a variable exactly once.

The Secret it reads is `tankovault.chartSecretName`, and, while that does not exist yet, the hook
Secret chart versions before 11.0.0 rendered under `tankovault.legacySecretName`.

Note `helm template` has no cluster to look up, so a generated credential renders differently on
every invocation. Every `ci/` and test values file sets them explicitly for that reason.

`firstInstallOnly` narrows that to installs this chart has not created a Secret for yet. It is
for credentials that were optional before they were generated: a release already running without
one must keep running without it, because introducing the value later is not a no-op — the
password pepper invalidates every stored password. An absent key next to an existing Secret is
therefore read as a decision, not as a gap to fill.

Args: ctx, key (the Secret key it is remembered under), fallback (the value to generate),
firstInstallOnly (optional).
*/}}
{{- define "tankovault.rememberedSecret" -}}
{{- $ctx := .ctx -}}
{{- $namespace := include "common.namespace" $ctx -}}
{{- $existing := lookup "v1" "Secret" $namespace (include "tankovault.chartSecretName" $ctx) -}}
{{- if not $existing -}}
{{- /*
  Chart versions before 11.0.0 kept the credentials in a hook Secret named after the release.
  Nothing deletes it on upgrade, so it is read as a fallback: that is what carries every
  generated credential across into the release-managed Secret on the first upgrade.
*/ -}}
{{- $existing = lookup "v1" "Secret" $namespace (include "tankovault.legacySecretName" $ctx) -}}
{{- end -}}
{{- if and $existing $existing.data (hasKey $existing.data .key) -}}
{{- index $existing.data .key | b64dec -}}
{{- else if and .firstInstallOnly $existing -}}
{{- /* The release predates this key and has been running without it. Leave it that way. */ -}}
{{- else -}}
{{- .fallback -}}
{{- end -}}
{{- end -}}

{{/*
The password pepper: whatever the operator set, else generated on a first install and remembered.

Every argon2id hash is peppered with it, so a database leak alone cannot be brute-forced offline
— worth having by default. It is also the one credential whose *appearance* is destructive: a
release that has been storing unpeppered hashes would find every one of them unverifiable the
moment a pepper existed. Hence `firstInstallOnly`: a Secret without the key stays without it, and
only an install that has no Secret at all gets one. The corollary is that losing this Secret
loses every password with it, which is true of the pepper however it was set.
*/}}
{{- define "tankovault.passwordPepper" -}}
{{- if .Values.auth.passwordPepper -}}
{{- .Values.auth.passwordPepper -}}
{{- else -}}
{{- include "tankovault.rememberedSecret" (dict "ctx" . "key" "auth__password_pepper" "fallback" (randAlphaNum 32) "firstInstallOnly" true) -}}
{{- end -}}
{{- end -}}

{{/*
The seeded administrator's password: whatever the operator set, else generated and remembered.

Unlike the other generated credentials this one is meant to be read back — NOTES.txt prints the
`kubectl get secret` line for it — because a human has to type it once. It is still generated
rather than defaulted, since a default administrator password is not a password.
*/}}
{{- define "tankovault.seedAdminPassword" -}}
{{- if .Values.bootstrap.seedAdmin.password -}}
{{- .Values.bootstrap.seedAdmin.password -}}
{{- else if .Values.bootstrap.seedAdmin.enabled -}}
{{- include "tankovault.rememberedSecret" (dict "ctx" . "key" "seed_admin_password" "fallback" (randAlphaNum 24)) -}}
{{- end -}}
{{- end -}}

{{/*
The bundled PostgreSQL password: whatever the operator set, else generated and remembered.
*/}}
{{- define "tankovault.postgresqlPassword" -}}
{{- if .Values.postgresql.auth.password -}}
{{- .Values.postgresql.auth.password -}}
{{- else -}}
{{- include "tankovault.rememberedSecret" (dict "ctx" . "key" "postgresql__password" "fallback" (randAlphaNum 32)) -}}
{{- end -}}
{{- end -}}

{{/*
One caller's internal token: whatever the operator set, else generated and remembered.

Read only when `internal.identity` is `token`. There is one of these per *caller*, not one per
service and not one for the release: holding `api`'s token opens the routes `api` is allowed to
call and nothing else, so a compromised `challenge-solver` — which is only ever a callee — yields
no credential at all.

The value means nothing outside this release and upstream length-checks it at 32 characters in
every profile, so an unset one is generated rather than demanded. Generated only for callers that
are actually deployed; a token for a service nobody enabled is a secret nothing reads.

Args: ctx, caller (a caller name, e.g. `api`).
*/}}
{{- define "tankovault.internalToken" -}}
{{- $explicit := index (.ctx.Values.internal.tokens | default dict) .caller -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else -}}
{{- include "tankovault.rememberedSecret" (dict "ctx" .ctx "key" (include "tankovault.internalTokenKey" .caller) "fallback" (randAlphaNum 48)) -}}
{{- end -}}
{{- end -}}

{{/*
The Secret key one caller's token is stored under.

Deliberately not a configuration path, which every other key in this Secret is. One token is read
by two different services under two different names — the caller reads it as
`internal.caller.token`, each of its callees as `internal.peers.<caller>.token` — and a Secret
key can only be spelled one way. The *projected path* is what has to be the configuration path,
and `tankovault.internalSecretItems` maps this key onto whichever one the reading pod needs.
*/}}
{{- define "tankovault.internalTokenKey" -}}
{{- printf "internal__tokens__%s" . -}}
{{- end -}}

{{/*
The AniList token-encryption key: whatever the operator set, else generated and remembered.

The service requires base64 of exactly 32 bytes, which is what `randAlphaNum 32 | b64enc`
produces. Unlike the client id and secret, which identify an application registered with a third
party, this key is purely local and its only requirement is that it never changes. Generated
only when `sync` is enabled, so a release that never links AniList carries no key for it.
*/}}
{{- define "tankovault.anilistTokenEncryptionKey" -}}
{{- if .Values.anilist.tokenEncryptionKey -}}
{{- .Values.anilist.tokenEncryptionKey -}}
{{- else if .Values.services.sync.enabled -}}
{{- include "tankovault.rememberedSecret" (dict "ctx" . "key" "anilist__token_encryption_key" "fallback" (randAlphaNum 32 | b64enc)) -}}
{{- end -}}
{{- end -}}

{{/*
The MFA secret-encryption key: whatever the operator set, else generated and remembered.

Seals every enrolled TOTP secret at rest, and the service requires base64 of exactly 32 bytes —
what `randAlphaNum 32 | b64enc` produces. A TOTP secret is symmetric, unlike a password hash:
whoever reads the column can mint that account's codes, so a database dump must not be enough on
its own.

Generated rather than left to the operator, because unset does not fail — it disables
authenticator-app enrolment and says so only in a boot log. The account that step lands on is the
seeded administrator, which holds every write permission and so is required to enrol a second
factor before it can administer anything; without this key its only remaining option is a hardware
security key. A `helm install` that quietly demands one is not a working first install.

Only `api` reads it, so only `api` is given it. Like the AniList key it must never change once
enrolments exist: rotating it locks every enrolled account out of its second factor.
*/}}
{{- define "tankovault.mfaEncryptionKey" -}}
{{- if .Values.auth.mfaEncryptionKey -}}
{{- .Values.auth.mfaEncryptionKey -}}
{{- else if .Values.services.api.enabled -}}
{{- include "tankovault.rememberedSecret" (dict "ctx" . "key" "auth__mfa_encryption_key" "fallback" (randAlphaNum 32 | b64enc)) -}}
{{- end -}}
{{- end -}}

{{/*
The access-token signing key: whatever the operator set, else generated and remembered.

TankoVault v13 signs access tokens with Ed25519 and a production profile refuses to start without
the key, so a first install generates one rather than demanding it. `genPrivateKey "ed25519"` writes
PKCS#8 as PEM; the service reads base64 of the DER, which is exactly the PEM body without its
armour and line breaks. Rotating it signs every user out, which is why it is looked up.

Not generated while `auth.signingKeyPath` is set: the service refuses both at once, and the file
is then the operator's to provide. Only `api` reads it.
*/}}
{{- define "tankovault.tokenSigningKey" -}}
{{- if .Values.auth.tokenSigningKey -}}
{{- .Values.auth.tokenSigningKey -}}
{{- else if and .Values.services.api.enabled (not .Values.auth.signingKeyPath) -}}
{{- $pem := genPrivateKey "ed25519" -}}
{{- $der := regexReplaceAll `-----[A-Z ]+-----|\s` $pem "" -}}
{{- include "tankovault.rememberedSecret" (dict "ctx" . "key" "auth__token_signing_key" "fallback" $der) -}}
{{- end -}}
{{- end -}}

{{/*
The DPoP nonce key: whatever the operator set, else generated and remembered.

Every replica derives the same nonces from it, so it must agree across replicas and survive
upgrades; a production profile refuses to start without it. Upstream asks for at least 32 bytes.
Only `api` reads it.
*/}}
{{- define "tankovault.dpopNonceKey" -}}
{{- if .Values.auth.dpopNonceKey -}}
{{- .Values.auth.dpopNonceKey -}}
{{- else if .Values.services.api.enabled -}}
{{- include "tankovault.rememberedSecret" (dict "ctx" . "key" "auth__dpop_nonce_key" "fallback" (randAlphaNum 64)) -}}
{{- end -}}
{{- end -}}

{{/*
Every credential the chart itself manages, as a `key: value` YAML map.

Keys are configuration paths with `__` for nesting and no dots, because that is exactly how
`docs/CONFIGURATION.md` §7 says a file in `TANKOVAULT_SECRETS_DIR` must be named — a `.` in the
name is refused rather than treated as a separator. Empty values are omitted entirely so that
an unset optional credential is absent rather than present-and-blank, which the service treats
differently.
*/}}
{{- define "tankovault.secretData" -}}
{{- $ctx := . -}}
{{- $data := dict -}}
{{- with include "tankovault.passwordPepper" $ctx }}{{- $_ := set $data "auth__password_pepper" . }}{{- end -}}
{{- with include "tankovault.mfaEncryptionKey" $ctx }}{{- $_ := set $data "auth__mfa_encryption_key" . }}{{- end -}}
{{- with include "tankovault.tokenSigningKey" $ctx }}{{- $_ := set $data "auth__token_signing_key" . }}{{- end -}}
{{- with include "tankovault.dpopNonceKey" $ctx }}{{- $_ := set $data "auth__dpop_nonce_key" . }}{{- end -}}
{{- with $ctx.Values.auth.dpopNoncePreviousKey }}{{- $_ := set $data "auth__dpop_nonce_previous_key" . }}{{- end -}}
{{- with $ctx.Values.auth.refreshTokenKey }}{{- $_ := set $data "auth__refresh_token_key" . }}{{- end -}}
{{- with $ctx.Values.auth.refreshTokenPreviousKey }}{{- $_ := set $data "auth__refresh_token_previous_key" . }}{{- end -}}
{{- if eq $ctx.Values.internal.identity "token" -}}
{{- range $caller, $service := (include "tankovault.internalCallers" $ctx | fromYaml) -}}
{{- $_ := set $data (include "tankovault.internalTokenKey" $caller) (include "tankovault.internalToken" (dict "ctx" $ctx "caller" $caller)) -}}
{{- end -}}
{{- end -}}
{{- with $ctx.Values.anilist.clientId }}{{- $_ := set $data "anilist__client_id" . }}{{- end -}}
{{- with $ctx.Values.anilist.clientSecret }}{{- $_ := set $data "anilist__client_secret" . }}{{- end -}}
{{- with include "tankovault.anilistTokenEncryptionKey" $ctx }}{{- $_ := set $data "anilist__token_encryption_key" . }}{{- end -}}
{{- with $ctx.Values.email.username }}{{- $_ := set $data "email__username" . }}{{- end -}}
{{- with $ctx.Values.email.password }}{{- $_ := set $data "email__password" . }}{{- end -}}
{{- with $ctx.Values.channels.discordWebhookUrl }}{{- $_ := set $data "channels__discord_webhook_url" . }}{{- end -}}
{{- with $ctx.Values.channels.webhookUrl }}{{- $_ := set $data "channels__webhook_url" . }}{{- end -}}
{{- if include "tankovault.sentry.enabled" $ctx -}}
{{- with $ctx.Values.telemetry.sentry.dsn }}{{- $_ := set $data "telemetry__sentry__dsn" . }}{{- end -}}
{{- end -}}
{{- with include "tankovault.seedAdminPassword" $ctx }}{{- $_ := set $data "seed_admin_password" . }}{{- end -}}
{{- if $ctx.Values.postgresql.enabled -}}
{{- $password := include "tankovault.postgresqlPassword" $ctx -}}
{{- $auth := $ctx.Values.postgresql.auth -}}
{{- $host := include "common.fullname.suffixed" (dict "ctx" $ctx "suffix" "postgresql") -}}
{{- $_ := set $data "postgresql__password" $password -}}
{{- $_ := set $data "database__url" (printf "postgres://%s:%s@%s:5432/%s" $auth.username $password $host $auth.database) -}}
{{- else if and $ctx.Values.externalDatabase.url (not $ctx.Values.externalDatabase.existingSecret) -}}
{{- $_ := set $data "database__url" $ctx.Values.externalDatabase.url -}}
{{- end -}}
{{- if include "tankovault.natsAuthEnabled" $ctx -}}
{{- /*
  One password per NATS user, and that user's connection URL built from the same value in the
  same pass — the server reads the first, the service the second, and two lookups could disagree
  on a first install, where the fallback is a fresh `randAlphaNum` each time it is reached.

  Generated as a letter followed by alphanumerics. Alphanumeric because it is spliced into the URL
  unescaped; a leading letter because the server re-parses an environment variable's value as a
  config token, and one that reads as a number (`123456`) or a boolean is not a string password —
  the server refuses to start on it. `nats.auth.passwords` overrides each one, which is what a
  renderer without `lookup` (Argo CD) needs to keep them stable.
*/ -}}
{{- $host := include "common.fullname.suffixed" (dict "ctx" $ctx "suffix" "nats") -}}
{{- range $service, $user := include "tankovault.natsUsers" $ctx | fromYaml -}}
{{- $passwordKey := include "tankovault.natsPasswordKey" $user -}}
{{- $password := index $ctx.Values.nats.auth.passwords $service -}}
{{- if not $password -}}
{{- $password = include "tankovault.rememberedSecret" (dict "ctx" $ctx "key" $passwordKey "fallback" (printf "%s%s" (randAlpha 1) (randAlphaNum 47))) -}}
{{- end -}}
{{- $_ := set $data $passwordKey $password -}}
{{- $_ := set $data (include "tankovault.natsUrlKey" $user) (printf "nats://%s:%s@%s:4222" $user $password $host) -}}
{{- end -}}
{{- /*
  The credential-less URL too, though no pod of this chart version projects it: the Secret is a
  hook and `helm rollback` does not re-apply it, so a rollback to a version that reads `nats__url`
  would otherwise find the key gone while its open broker would have accepted it.
*/ -}}
{{- $_ := set $data "nats__url" (include "tankovault.natsUrl" $ctx) -}}
{{- else if not $ctx.Values.externalNats.perServiceSecret -}}
{{- with include "tankovault.natsUrl" $ctx }}{{- $_ := set $data "nats__url" . }}{{- end -}}
{{- end -}}
{{- with include "tankovault.privacySecretData" $ctx | fromYaml -}}
{{- $data = merge $data . -}}
{{- end -}}
{{- toYaml $data -}}
{{- end -}}

{{/*
Whether anything reads the `privacy` keys: the export keys are opened by `api` and sealed by
`privacy`, so either one being on is enough. Emits "true" or "".
*/}}
{{- define "tankovault.privacyKeysNeeded" -}}
{{- if or .Values.services.api.enabled .Values.services.privacy.enabled -}}true{{- end -}}
{{- end -}}

{{/*
The Secret key one export key-ring key is stored under, and the file name it is projected to:
the configuration path `privacy.keys.keys.<id>`, which upstream reads as one entry of the map.

Args: the key id.
*/}}
{{- define "tankovault.privacyRingKey" -}}
{{- printf "privacy__keys__keys__%s" . -}}
{{- end -}}

{{/*
Whether `privacy` connects as its own role, and where that role's URL comes from.

  ""          the shared owner URL (`privacy.database.dedicatedRole=false`)
  secret      `privacy.database.existingSecret`
  value       `privacy.database.url`
  derived     built by the chart from the bundled PostgreSQL or `externalDatabase.url`, or read
              from the global `existingSecret` under the same keys the chart would render

Args: ctx (root).
*/}}
{{- define "tankovault.privacyDbSource" -}}
{{- $db := .Values.privacy.database -}}
{{- if $db.dedicatedRole -}}
{{- if $db.existingSecret -}}secret
{{- else if $db.url -}}value
{{- else -}}derived
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Whether the `ensure-db-role` initContainer runs. `createRole: null` follows the URL's source: the
chart can only set a password it also writes into the URL. Emits "true" or "".

Args: ctx (root).
*/}}
{{- define "tankovault.privacyCreatesRole" -}}
{{- $db := .Values.privacy.database -}}
{{- $source := include "tankovault.privacyDbSource" . -}}
{{- if and .Values.services.privacy.enabled $source -}}
{{- if kindIs "invalid" $db.createRole -}}
{{- if eq $source "derived" -}}true{{- end -}}
{{- else if $db.createRole -}}true{{- end -}}
{{- end -}}
{{- end -}}

{{/*
The role's password: whatever the operator set, else generated and remembered. Alphanumeric,
with a leading letter, because it is spliced into a URL unescaped and passed to `psql` as a
variable.
*/}}
{{- define "tankovault.privacyDbPassword" -}}
{{- if .Values.privacy.database.password -}}
{{- .Values.privacy.database.password -}}
{{- else -}}
{{- include "tankovault.rememberedSecret" (dict "ctx" . "key" "privacy__database__password" "fallback" (printf "%s%s" (randAlpha 1) (randAlphaNum 31))) -}}
{{- end -}}
{{- end -}}

{{/*
The credentials TankoVault's privacy features add, as a `key: value` YAML map merged into
`tankovault.secretData`.

The key ring, the ledger key and the ticket key are generated and remembered like the AniList key:
they are
local, have no meaning an operator could supply better than `rand`, and must never change. The
generated form, `randAlphaNum 32 | b64enc`, is base64 of exactly 32 bytes, which is what both
upstream checks require; it is never all zeroes or one repeated byte, which they refuse.

Args: ctx (root).
*/}}
{{- define "tankovault.privacySecretData" -}}
{{- $ctx := . -}}
{{- $privacy := $ctx.Values.privacy -}}
{{- $data := dict -}}
{{- if include "tankovault.privacyKeysNeeded" $ctx -}}
{{- range $id, $value := $privacy.keys.keys -}}
{{- $key := include "tankovault.privacyRingKey" $id -}}
{{- if not $value -}}
{{- $value = include "tankovault.rememberedSecret" (dict "ctx" $ctx "key" $key "fallback" (randAlphaNum 32 | b64enc)) -}}
{{- end -}}
{{- $_ := set $data $key $value -}}
{{- end -}}
{{- if eq $privacy.blob.backend "s3" -}}
{{- with $privacy.blob.s3.accessKeyId }}{{- $_ := set $data "privacy__blob__s3__access_key_id" . }}{{- end -}}
{{- with $privacy.blob.s3.secretAccessKey }}{{- $_ := set $data "privacy__blob__s3__secret_access_key" . }}{{- end -}}
{{- end -}}
{{- end -}}
{{- if $ctx.Values.services.api.enabled -}}
{{- $ticketKey := $privacy.ticketKey -}}
{{- if not $ticketKey -}}
{{- $ticketKey = include "tankovault.rememberedSecret" (dict "ctx" $ctx "key" "privacy__ticket_key" "fallback" (randAlphaNum 32 | b64enc)) -}}
{{- end -}}
{{- $_ := set $data "privacy__ticket_key" $ticketKey -}}
{{- end -}}
{{- if $ctx.Values.services.privacy.enabled -}}
{{- $ledgerKey := $privacy.ledgerKey -}}
{{- if not $ledgerKey -}}
{{- $ledgerKey = include "tankovault.rememberedSecret" (dict "ctx" $ctx "key" "privacy__ledger_key" "fallback" (randAlphaNum 32 | b64enc)) -}}
{{- end -}}
{{- $_ := set $data "privacy__ledger_key" $ledgerKey -}}
{{- $source := include "tankovault.privacyDbSource" $ctx -}}
{{- if eq $source "value" -}}
{{- $_ := set $data "privacy__database__url" $privacy.database.url -}}
{{- else if eq $source "derived" -}}
{{- $password := include "tankovault.privacyDbPassword" $ctx -}}
{{- $_ := set $data "privacy__database__password" $password -}}
{{- if $ctx.Values.postgresql.enabled -}}
{{- $host := include "common.fullname.suffixed" (dict "ctx" $ctx "suffix" "postgresql") -}}
{{- $_ := set $data "privacy__database__url" (printf "postgres://%s:%s@%s:5432/%s" "tankovault_privacy" $password $host $ctx.Values.postgresql.auth.database) -}}
{{- else if $ctx.Values.externalDatabase.url -}}
{{- $url := urlParse $ctx.Values.externalDatabase.url -}}
{{- $_ := set $url "userinfo" (printf "tankovault_privacy:%s" $password) -}}
{{- $_ := set $data "privacy__database__url" (urlJoin $url) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- toYaml $data -}}
{{- end -}}

{{/*
The `privacy` projections for one workload, as `key`/`path` pairs: the key ring and the S3
credentials for `api` and `privacy`, the ticket key for `api` alone, and the ledger key and the
role's URL for `privacy` alone.

The URL is stored as `privacy__database__url` and projected onto `database__url`, the path the
image reads, so the `privacy` pod never holds the owner's URL — the `migrate` initContainer that
needs it brings its own projection.

Args: ctx (root), service.
*/}}
{{- define "tankovault.privacySecretItems" -}}
{{- $ctx := .ctx -}}
{{- $privacy := $ctx.Values.privacy -}}
{{- if has .service (list "api" "privacy") -}}
{{- range $id, $_ := $privacy.keys.keys }}
- key: {{ include "tankovault.privacyRingKey" $id }}
  path: {{ include "tankovault.privacyRingKey" $id }}
{{- end }}
{{- if eq $privacy.blob.backend "s3" }}
- key: privacy__blob__s3__access_key_id
  path: privacy__blob__s3__access_key_id
- key: privacy__blob__s3__secret_access_key
  path: privacy__blob__s3__secret_access_key
{{- end }}
{{- end -}}
{{- if eq .service "api" }}
- key: privacy__ticket_key
  path: privacy__ticket_key
{{- end -}}
{{- if eq .service "privacy" }}
{{- if has (include "tankovault.privacyDbSource" $ctx) (list "value" "derived") }}
- key: privacy__database__url
  path: database__url
{{- end }}
{{- end -}}
{{- end -}}

{{/*
Whether this chart renders a Secret of its own. An `existingSecret` always wins, so that a
deployment can keep every credential out of `helm get values` entirely.
*/}}
{{- define "tankovault.createSecret" -}}
{{- if not .Values.existingSecret -}}
{{- if include "tankovault.secretData" . | fromYaml -}}true{{- end -}}
{{- end -}}
{{- end -}}

{{/*
The name of the Secret holding the chart-managed credentials.
*/}}
{{- define "tankovault.secretName" -}}
{{- default (include "tankovault.chartSecretName" .) .Values.existingSecret -}}
{{- end -}}

{{/*
The name of the Secret this chart renders, when it renders one.

Not the release's fullname, which is what the credentials Secret was called while it was a Helm
hook (before 11.0.0). Helm refuses to adopt an existing object that lacks its release-ownership
annotations, and a hook object never has them, so turning that Secret into a release resource
under the same name would fail every upgrade with "exists and cannot be imported into the current
release". A new name sidesteps that without a manual step; `tankovault.rememberedSecret` reads the
old one as a fallback.
*/}}
{{- define "tankovault.chartSecretName" -}}
{{- include "common.fullname.suffixed" (dict "ctx" . "suffix" "credentials") -}}
{{- end -}}

{{/*
The name the credentials Secret had before 11.0.0, when it was a `pre-install,pre-upgrade` hook.
Read only, by `tankovault.rememberedSecret`; nothing renders it any more.
*/}}
{{- define "tankovault.legacySecretName" -}}
{{- include "common.fullname" . -}}
{{- end -}}

{{/*
The Secret the `pre-install,pre-upgrade` migration Job reads its database URL from, when the chart
renders one.

The migration hook runs before Helm applies any of the release's own resources, so on a first
install the credentials Secret does not exist yet when the Job starts. A second, hook-only Secret
carrying just the keys the migration reads covers that moment. It is deleted once the hook
succeeds; the credentials Secret itself is never deleted and recreated, so an interrupted upgrade
cannot lose a generated credential.

Empty when there is nothing to render it for: another ordering or mode, an `existingSecret`, or
a database URL that comes from `externalDatabase.existingSecret`.
*/}}
{{- define "tankovault.migrateHookSecret" -}}
{{- if and (eq (include "tankovault.migrateMode" .) "job") (eq .Values.bootstrap.migrate.ordering "helmHook") (include "tankovault.createSecret" .) -}}
{{- if not .Values.externalDatabase.existingSecret -}}
true
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "tankovault.migrateHookSecretName" -}}
{{- include "common.fullname.suffixed" (dict "ctx" . "suffix" "migrate-credentials") -}}
{{- end -}}

{{/*
The internal-token projections for one workload, as `key`/`path` pairs.

Empty under `mtls`, where identification is the client certificate and no token exists at all —
this is the half of "never both credentials at once" that the peer configuration cannot express
on its own.

Each pair maps a stored token onto the configuration path the *reading* service knows it by: its
own token arrives as `internal__caller__token`, and each caller it accepts arrives as
`internal__peers__<caller>__token`. `worker` gets both, being the one service that is a caller
and a callee.

Args: ctx (root), service.
*/}}
{{- define "tankovault.internalSecretItems" -}}
{{- $ctx := .ctx -}}
{{- $spec := include "tankovault.spec" .service | fromYaml -}}
{{- if eq $ctx.Values.internal.identity "token" -}}
{{- $peers := include "tankovault.internalPeers" (dict "ctx" $ctx "service" .service) | fromYaml }}
{{- with $spec.internalCaller }}
- key: {{ include "tankovault.internalTokenKey" . }}
  path: internal__caller__token
{{- end }}
{{- range $peer, $peerService := $peers }}
- key: {{ include "tankovault.internalTokenKey" $peer }}
  path: internal__peers__{{ $peer }}__token
{{- end }}
{{- end -}}
{{- end -}}

{{/*
The projected-volume sources for one workload's credentials.

Each pod receives only the keys its own service reads: `docs/CONFIGURATION.md` lists which
services consume which block, and `tankovault.serviceSpecs` encodes it. A `worker` therefore
never has `auth__token_signing_key` on its filesystem, so compromising the tier that parses untrusted
HTML does not yield the token-signing key.

Every entry is a `key`/`path` pair rather than a bare key, because the two are not always the
same string: the file name in `TANKOVAULT_SECRETS_DIR` is a configuration path and must be, while
the Secret key underneath it is only storage. `database__url` out of an `externalDatabase`
Secret and the internal tokens both rely on that.

`optional: true` covers both a missing Secret and a missing key, which is what makes an
optional credential — an SMTP password, a Discord webhook — simply absent rather than a mount
failure. A genuinely missing *required* credential still fails loudly: the service refuses to
boot and names the key. That is exactly what a Sentry DSN missing from an `existingSecret` does,
which is why `tankovault.validateValues` refuses the combination this chart *can* see: the
switch on with no DSN and no existing Secret to have carried one.

Args: ctx, service (a service key), or `keys` for a caller with its own key list. The internal
and per-service NATS projections are derived from the service and so appear only in the first
form; the bootstrap steps that pass `keys` are not internal peers and speak to NATS not at all.
`secretName` (optional) replaces the chart's Secret as the source of those keys; the migration
hook uses it for `tankovault.migrateHookSecretName`.
*/}}
{{- define "tankovault.secretSources" -}}
{{- $ctx := .ctx -}}
{{- $service := .service -}}
{{- $keys := .keys -}}
{{- $spec := dict -}}
{{- if not $keys -}}
{{- $spec = include "tankovault.spec" $service | fromYaml -}}
{{- $keys = $spec.secretKeys | default list -}}
{{- /*
  `privacy` reads the owner's URL only when it is not given a role of its own; otherwise
  `tankovault.privacySecretItems` projects the role's URL onto the same path.
*/ -}}
{{- if and (eq $service "privacy") (not (include "tankovault.privacyDbSource" $ctx)) -}}
{{- $keys = append $keys "database__url" -}}
{{- end -}}
{{- end -}}
{{- /*
The Sentry DSN is the one credential that is not a static property of a service, so it is
appended here rather than written into `tankovault.serviceSpecs`: every service reads it, but
only while `telemetry.sentry.enabled` is set. That is also what keeps the `frontend` — which
reads no other credential at all — free of a secrets volume, and so of a
`TANKOVAULT_SECRETS_DIR` pointing at a directory nothing mounts, on every release that does not
report to Sentry.

Only in the per-service form. The bootstrap steps arrive with an explicit `keys` list and their
image's contract declares no `telemetry` key of any kind.
*/ -}}
{{- if and $service (include "tankovault.sentry.enabled" $ctx) -}}
{{- $keys = append $keys "telemetry__sentry__dsn" -}}
{{- end -}}
{{- /*
The broker URL is a credential to the image (`nats.url` is a secret key: a URL can carry a
password), so it is projected from the Secret rather than written into `config.toml`. Appended
here for the Sentry DSN's reason: it follows `needsNats`, not a static key list. Left out under
`externalNats.perServiceSecret`, which projects each service's own URL onto the same path below.

Under the bundled NATS's per-service users each service projects its own user's URL instead,
mapped onto the same `nats__url` path, so no pod ever holds another service's broker password.
*/ -}}
{{- $natsAuth := and $spec.needsNats (include "tankovault.natsAuthEnabled" $ctx) -}}
{{- if and $spec.needsNats (not $natsAuth) (not $ctx.Values.externalNats.perServiceSecret) -}}
{{- $keys = append $keys "nats__url" -}}
{{- end -}}
{{- $dbExternal := and (has "database__url" $keys) $ctx.Values.externalDatabase.existingSecret -}}
{{- $redisExternal := and (has "redis__url" $keys) $ctx.Values.externalRedis.existingSecret -}}
{{- $items := list -}}
{{- range $k := $keys -}}
{{- if and (eq $k "database__url") $dbExternal -}}
{{- else if and (eq $k "redis__url") $redisExternal -}}
{{- else -}}
{{- $items = append $items (dict "key" $k "path" $k) -}}
{{- end -}}
{{- end -}}
{{- if $natsAuth -}}
{{- $items = append $items (dict "key" (include "tankovault.natsUrlKey" $spec.slug) "path" "nats__url") -}}
{{- end -}}
{{- if $service -}}
{{- with include "tankovault.privacySecretItems" (dict "ctx" $ctx "service" $service) | fromYamlArray -}}
{{- $items = concat $items . -}}
{{- end -}}
{{- end -}}
{{- if $service -}}
{{- with include "tankovault.internalSecretItems" (dict "ctx" $ctx "service" $service) | fromYamlArray -}}
{{- $items = concat $items . -}}
{{- end -}}
{{- end -}}
{{- if and $items (or $ctx.Values.existingSecret (include "tankovault.createSecret" $ctx)) }}
- secret:
    name: {{ .secretName | default (include "tankovault.secretName" $ctx) }}
    optional: true
    items:
      {{- range $item := $items }}
      - key: {{ $item.key }}
        path: {{ $item.path }}
      {{- end }}
{{- end }}
{{- if and $service (eq $service "api") }}
{{- with include "tankovault.legal.items" $ctx | trim }}
{{- /*
  The operator's legal texts, as files named by their configuration path. Not credentials, but
  the secrets directory is the loader layer that reads a key out of a file name, which is what
  keeps the texts out of `config.toml` and so out of `checksum/config`. Not `optional`: the
  ConfigMap is rendered from the same values in the same release.
*/}}
- configMap:
    name: {{ include "common.fullname.suffixed" (dict "ctx" $ctx "suffix" "legal") }}
    items:
      {{- . | nindent 6 }}
{{- end }}
{{- end }}
{{- if $dbExternal }}
- secret:
    name: {{ $ctx.Values.externalDatabase.existingSecret }}
    items:
      - key: {{ $ctx.Values.externalDatabase.urlKey }}
        path: database__url
{{- end }}
{{- if and (eq $service "privacy") (eq (include "tankovault.privacyDbSource" $ctx) "secret") }}
- secret:
    name: {{ $ctx.Values.privacy.database.existingSecret }}
    items:
      - key: {{ $ctx.Values.privacy.database.urlKey | quote }}
        path: database__url
{{- end }}
{{- if $redisExternal }}
- secret:
    name: {{ $ctx.Values.externalRedis.existingSecret }}
    items:
      - key: {{ $ctx.Values.externalRedis.urlKey }}
        path: redis__url
{{- end }}
{{- if and $spec.needsNats $ctx.Values.externalNats.perServiceSecret }}
{{- /*
  A per-service NATS account, delivered as this service's own connection URL. It carries the
  credential, so it is a Secret key rather than a config value and it replaces the derived
  `nats.url` entirely — supplying both would leave the account a service actually uses depending
  on which layer won. Not `optional`: a pod that silently starts with no broker URL is the
  failure this exists to prevent.
*/}}
- secret:
    name: {{ $ctx.Values.externalNats.perServiceSecret }}
    items:
      - key: {{ $spec.slug }}
        path: nats__url
{{- end }}
{{- end -}}
