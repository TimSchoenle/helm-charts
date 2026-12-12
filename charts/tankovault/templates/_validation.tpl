{{/*
Fail fast, and report every problem at once.

These are the misconfigurations that either cannot be expressed in the JSON schema (they are
relationships between values, not shapes) or that the schema would only catch after a partial
rollout. Each message names the value to change, because the alternative is an operator
reading a Rust panic or, worse, a stack that starts cleanly and misbehaves later — a wrong
pepper produces an administrator account that can never log in, and a `memory` rate-limit
backend across replicas silently multiplies every limit by the replica count.
*/}}
{{- define "tankovault.validateValues" -}}
{{- $ctx := . -}}
{{- $errors := list -}}
{{- $managed := not $ctx.Values.existingSecret -}}

{{- /*
Chart-managed credentials. A credential that means nothing outside this release is generated when
left empty rather than demanded (see `tankovault.rememberedSecret` and its callers), so the only
thing left to check is a value the operator did supply. With an existingSecret the chart neither
sees nor generates any of them, and the values here are unused, so it says nothing about them.
*/ -}}
{{- if $managed -}}
{{- if and $ctx.Values.auth.dpopNonceKey (lt (len $ctx.Values.auth.dpopNonceKey) 32) -}}
{{- $errors = append $errors (printf "auth.dpopNonceKey must be at least 32 bytes (got %d). Shorter values are refused at boot in every profile; `openssl rand -hex 32`." (len $ctx.Values.auth.dpopNonceKey)) -}}
{{- end -}}
{{- if and $ctx.Values.auth.tokenSigningKey $ctx.Values.auth.signingKeyPath -}}
{{- $errors = append $errors "auth.tokenSigningKey and auth.signingKeyPath are both set. The API refuses to start with both: the file replaces the key, so set one." -}}
{{- end -}}
{{- if and $ctx.Values.auth.dpopNoncePreviousKey (lt (len $ctx.Values.auth.dpopNoncePreviousKey) 32) -}}
{{- $errors = append $errors (printf "auth.dpopNoncePreviousKey must be at least 32 bytes (got %d), like the key it was." (len $ctx.Values.auth.dpopNoncePreviousKey)) -}}
{{- end -}}
{{- if and $ctx.Values.auth.refreshTokenKey (lt (len $ctx.Values.auth.refreshTokenKey) 32) -}}
{{- $errors = append $errors (printf "auth.refreshTokenKey must be at least 32 bytes (got %d). Shorter values are refused at boot; `openssl rand -hex 32`." (len $ctx.Values.auth.refreshTokenKey)) -}}
{{- end -}}
{{- if and $ctx.Values.auth.refreshTokenPreviousKey (lt (len $ctx.Values.auth.refreshTokenPreviousKey) 32) -}}
{{- $errors = append $errors (printf "auth.refreshTokenPreviousKey must be at least 32 bytes (got %d), like the key it was." (len $ctx.Values.auth.refreshTokenPreviousKey)) -}}
{{- end -}}
{{- end -}}
{{- if hasKey $ctx.Values.auth "jwtSecret" -}}
{{- $errors = append $errors "auth.jwtSecret no longer exists: since TankoVault v14 every access token is an Ed25519 token signed with auth.tokenSigningKey, and the HS256 secret that verified tokens minted before v13 is gone. Remove the value. See UPGRADING.md#900." -}}
{{- end -}}
{{- if and (hasKey $ctx.Values.auth "dpop") (not (kindIs "map" $ctx.Values.auth.dpop)) (not (kindIs "invalid" $ctx.Values.auth.dpop)) -}}
{{- $errors = append $errors "auth.dpop is no longer a mode: since TankoVault v14 every access token requires a DPoP proof, which is what `required` meant. Since chart 10.0.0 auth.dpop is the table of DPoP settings (origin, iatWindow, nonceBucket); remove the string. See UPGRADING.md#900." -}}
{{- end -}}
{{- range $old, $new := dict "accessTtlMinutes" "auth.session.accessTtl (a duration: 30 becomes \"30m\")" "refreshTtlDays" "auth.session.idle (a duration: 30 becomes \"30d\")" "dpopOrigin" "auth.dpop.origin" "dpopNonceSecs" "auth.dpop.nonceBucket (a duration: 120 becomes \"120s\")" -}}
{{- if hasKey $ctx.Values.auth $old -}}
{{- $errors = append $errors (printf "auth.%s no longer exists: TankoVault v15 stopped reading it. Use %s instead. See UPGRADING.md#1000." $old $new) -}}
{{- end -}}
{{- end -}}
{{- if and (include "tankovault.authDpop" $ctx) (not (include "tankovault.dpopOrigin" $ctx)) -}}
{{- $errors = append $errors "auth.dpop.iatWindow or auth.dpop.nonceBucket is set, but there is no origin to write beside them: the API refuses an [auth.dpop] table without one. Set auth.dpop.origin, or a gateway/ingress URL or email.baseUrl the chart can take it from." -}}
{{- end -}}
{{- if hasKey $ctx.Values.auth "cookieSecure" -}}
{{- $errors = append $errors "auth.cookieSecure no longer exists: since TankoVault v13 the refresh cookie is always Secure, so a browser returns it over HTTPS (or plain HTTP on localhost) only. Remove the value and serve the app over HTTPS. See UPGRADING.md#800." -}}
{{- end -}}
{{- /*
  The flat privacy values TankoVault v16 stopped reading when its privacy block became tabula's
  sections. `privacy` allows unknown keys, so without this an old value would be dropped silently.
*/ -}}
{{- $privacyMoved := dict
      "artifactTtlSecs" "privacy.terms.ttl (a duration: 604800 becomes \"7d\")"
      "backupRetentionDays" "privacy.host.backupRetentionDays"
      "blobRoot" "privacy.blob.root"
      "classes" "privacy.profile.classes"
      "concurrency" "privacy.profile.concurrency"
      "eraseBatchRows" "privacy.host.eraseBatchRows"
      "eraseLockTimeoutMs" "privacy.host.eraseLockTimeoutMs"
      "heavyCost" "privacy.worker.heavyCost"
      "kek" "privacy.keys (kek.current becomes keys.current, kek.keys becomes keys.keys)"
      "leaseSecs" "privacy.profile.lease (a duration: 60 becomes \"1m\")"
      "ledgerRetentionDays" "privacy.host.ledgerRetentionDays"
      "maxAttempts" "privacy.host.maxAttempts"
      "maxDownloads" "privacy.terms.maxDownloads"
      "maxInFlightPerJob" "privacy.store.maxInFlightPerJob"
      "maxTaskCost" "privacy.profile.maxTaskCost"
      "orphanGraceSecs" "privacy.sweeper.orphanGrace (a duration: 86400 becomes \"1d\")"
      "partBytes" "privacy.host.partBytes"
      "partRows" "privacy.host.partRows"
      "reconcileIntervalSecs" "privacy.host.upkeepIntervalSecs"
      "restrictionLiftNoticeDays" "privacy.host.restrictionLiftNoticeDays"
      "sweeperIntervalSecs" "privacy.sweeper.interval (a duration: 300 becomes \"5m\")"
      "ticketTtlSecs" "privacy.host.ticketTtlSecs" -}}
{{- range $old, $new := $privacyMoved -}}
{{- if hasKey $ctx.Values.privacy $old -}}
{{- $errors = append $errors (printf "privacy.%s no longer exists: TankoVault v16 stopped reading it. Use %s instead. See UPGRADING.md#1200." $old $new) -}}
{{- end -}}
{{- end -}}
{{- range $old, $new := dict "accessKeyId" "privacy.blob.s3.accessKeyId" "bucket" "privacy.blob.s3.bucket" "endpoint" "privacy.blob.s3.endpoint" "pathStyle" "privacy.blob.s3.pathStyle" "prefix" "privacy.blob.s3.prefix" "region" "privacy.blob.s3.region" "secretAccessKey" "privacy.blob.s3.secretAccessKey" -}}
{{- if hasKey $ctx.Values.privacy.blob $old -}}
{{- $errors = append $errors (printf "privacy.blob.%s no longer exists: TankoVault v16 reads the bucket settings from [privacy.blob.s3]. Use %s instead. See UPGRADING.md#1200." $old $new) -}}
{{- end -}}
{{- end -}}
{{- if and $ctx.Values.auth.signingKeyPath (or $ctx.Values.auth.tokenNextPublicKey $ctx.Values.auth.tokenPreviousPublicKey) -}}
{{- $errors = append $errors "auth.signingKeyPath is set together with auth.tokenNextPublicKey or auth.tokenPreviousPublicKey. The API refuses that combination: a key file rotates by itself, so the staged public keys are for an inline auth.tokenSigningKey only." -}}
{{- end -}}
{{- if $managed -}}
{{- range $caller, $token := ($ctx.Values.internal.tokens | default dict) -}}
{{- if and $token (lt (len $token) 32) -}}
{{- $errors = append $errors (printf "internal.tokens.%s must be at least 32 characters (got %d). Upstream length-checks it in every profile; `openssl rand -hex 32`." $caller (len $token)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
Inter-service authentication.

`internal.token` is gone rather than deprecated, and this is the message an operator who still
sets it gets. The shared token is refused *at boot* upstream, with no dual-accept window, so a
release that carried the value through would not degrade — every service would fail to start at
once. Failing the render instead moves that from a fleet-wide CrashLoopBackOff to a message
naming the two values that replace it.
*/ -}}
{{- if $ctx.Values.internal.token -}}
{{- $errors = append $errors "internal.token no longer exists. Inter-service authentication is per caller: each of `api` and `worker` carries its own credential, and every callee names the callers it accepts. Set `internal.identity=mtls` (the default) and point `internal.tls.issuerRef` at a cert-manager issuer, or set `internal.identity=token` and leave `internal.tokens` empty for the chart to generate one per caller. Upstream refuses the shared token at boot in every profile — there is no dual-accept window — so a release still carrying it does not degrade, it stops. See UPGRADING.md#400." -}}
{{- end -}}

{{- $internal := $ctx.Values.internal -}}
{{- if eq $internal.identity "mtls" -}}
{{- $tls := $internal.tls -}}

{{- /*
Where the keypairs come from. cert-manager is the default and the recommended path — it renews on
its own and requests exactly the names the peer configuration expects — but it is not the only
one, so each source is checked for what only it can get wrong.
*/ -}}
{{- if eq $tls.source "certManager" -}}
{{- if not $tls.certManager.issuerRef.name -}}
{{- $errors = append $errors "internal.tls.source=certManager needs internal.tls.certManager.issuerRef.name: it names the Issuer or ClusterIssuer that signs each service's certificate, and there is no default to fall back on. Set `internal.tls.source=existingSecrets` to supply the keypairs yourself, or `internal.identity=token` on a cluster with no PKI at all." -}}
{{- end -}}
{{- if not (include "common.capabilities.apiVersions.has" (dict "ctx" $ctx "api" "cert-manager.io/v1")) -}}
{{- $errors = append $errors "internal.tls.source=certManager is set, but the cluster registers no `cert-manager.io/v1` API. Install cert-manager first, or pass `--api-versions cert-manager.io/v1` if you are rendering offline with `helm template`. Rendering regardless would produce Certificates the API server rejects, and pods waiting forever on a Secret nothing writes. `internal.tls.source=existingSecrets` needs no controller." -}}
{{- end -}}
{{- else -}}
{{- /*
Supplied keypairs. Two things can be wrong and both are silent at render time otherwise: a service
with no Secret named, which mounts a volume that never appears, and two services sharing one,
which is an identity collapse — whoever holds that certificate can speak as either of them, and
the whole point of per-caller identity is that they cannot.
*/ -}}
{{- $missing := list -}}
{{- $byName := dict -}}
{{- $shared := list -}}
{{- $specs := include "tankovault.serviceSpecs" $ctx | fromYaml -}}
{{- range $service, $spec := $specs -}}
{{- if and $spec.internalIdentity (index $ctx.Values.services $service).enabled -}}
{{- $secret := index ($tls.existingSecrets | default dict) $service -}}
{{- if not $secret -}}
{{- $missing = append $missing (printf "internal.tls.existingSecrets.%s" $service) -}}
{{- else if hasKey $byName $secret -}}
{{- $shared = append $shared (printf "%s and %s both name %q" (index $byName $secret) $service $secret) -}}
{{- else -}}
{{- $_ := set $byName $secret $service -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if $missing -}}
{{- $errors = append $errors (printf "internal.tls.source=existingSecrets, but no Secret is named for %s. Every enabled service but the frontend presents a certificate — `notifier` included, which presents one to NATS — and a pod whose Secret does not exist waits on the volume forever. Name one per service, or use `internal.tls.source=certManager` to have cert-manager issue them." (join ", " $missing)) -}}
{{- end -}}
{{- if $shared -}}
{{- $errors = append $errors (printf "internal.tls.existingSecrets gives one Secret to more than one service: %s. A service is identified by the SANs on the certificate it presents, so sharing one lets either service speak as the other and every per-caller distinction collapses. Issue one certificate per service." (join "; " $shared)) -}}
{{- end -}}
{{- end -}}

{{- /* Where the CA comes from. `certificateSecret` needs nothing else; the other two name an object. */ -}}
{{- if ne $tls.ca.source "certificateSecret" -}}
{{- if not $tls.ca.name -}}
{{- $errors = append $errors (printf "internal.tls.ca.source=%s needs internal.tls.ca.name. It is the %s every pod mounts as its CA, and without it a service can present a certificate but verify nobody's." $tls.ca.source (ternary "Secret" "ConfigMap" (eq $tls.ca.source "secret"))) -}}
{{- end -}}
{{- end -}}
{{- if $tls.ca.bundle.create -}}
{{- if ne $tls.ca.source "configMap" -}}
{{- $errors = append $errors (printf "internal.tls.ca.bundle.create is set while internal.tls.ca.source is %q. A trust-manager Bundle produces a ConfigMap, so the two only make sense together: set `internal.tls.ca.source=configMap` to mount what the Bundle writes, or turn the Bundle off." $tls.ca.source) -}}
{{- end -}}
{{- if not $tls.ca.bundle.sources -}}
{{- $errors = append $errors "internal.tls.ca.bundle.create is set but internal.tls.ca.bundle.sources is empty, so the Bundle would distribute an empty CA and every peer verification would fail. Name the Secret or ConfigMap holding your CA certificate — for a cert-manager CA ClusterIssuer that is the Secret its `spec.ca.secretName` points at, in cert-manager's namespace." -}}
{{- end -}}
{{- if not (include "common.capabilities.apiVersions.has" (dict "ctx" $ctx "api" "trust.cert-manager.io/v1alpha1")) -}}
{{- $errors = append $errors "internal.tls.ca.bundle.create is set, but the cluster registers no `trust.cert-manager.io/v1alpha1` API. Install trust-manager, pass `--api-versions trust.cert-manager.io/v1alpha1` when rendering offline, or set `create=false` and point `internal.tls.ca.name` at a ConfigMap that already carries the CA." -}}
{{- end -}}
{{- end -}}

{{- /* A SAN override that names no service is a typo that would otherwise do nothing at all. */ -}}
{{- range $service, $san := ($tls.sans | default dict) -}}
{{- if not (hasKey (include "tankovault.serviceSpecs" $ctx | fromYaml) $service) -}}
{{- $errors = append $errors (printf "internal.tls.sans.%s names no service. The keys are service keys as they appear under `services.<name>` (`api`, `controlPlane`, `challengeSolver`, ...), not slugs." $service) -}}
{{- end -}}
{{- end -}}

{{- /*
The plaintext probe port. It is a third listener inside a pod that already binds two, and a
collision is not a render-time error anywhere else — it is a container that binds one of them,
fails on the second with `Address already in use`, and restarts forever.
*/ -}}
{{- $probePort := $tls.probePort -}}
{{- if eq ($probePort | toString) ($ctx.Values.metrics.port | toString) -}}
{{- $errors = append $errors (printf "internal.tls.probePort and metrics.port are both %v. They are two listeners in the same pod, so the second to bind fails with `Address already in use` and the container restarts forever. Move one of them." $probePort) -}}
{{- end -}}
{{- range $service, $spec := (include "tankovault.serviceSpecs" $ctx | fromYaml) -}}
{{- if and (include "tankovault.servesInternalTls" (dict "ctx" $ctx "service" $service)) (index $ctx.Values.services $service).enabled (eq ($probePort | toString) ($spec.port | toString)) -}}
{{- $errors = append $errors (printf "internal.tls.probePort is %v, which is also the port %s serves its requests on. The probe listener is a second socket in the same pod and cannot share it." $probePort $spec.slug) -}}
{{- end -}}
{{- end -}}

{{- $setTokens := list -}}
{{- range $caller, $token := ($internal.tokens | default dict) -}}
{{- if $token -}}{{- $setTokens = append $setTokens (printf "internal.tokens.%s" $caller) -}}{{- end -}}
{{- end -}}
{{- if $setTokens -}}
{{- $errors = append $errors (printf "%s %s set while internal.identity=mtls, where callers are identified by their certificate's DNS SAN and no token is read by anything. The chart neither writes nor projects these values, so they would sit in the release meaning nothing. Clear them, or set internal.identity=token." (join " and " $setTokens) (ternary "are" "is" (gt (len $setTokens) 1))) -}}
{{- end -}}
{{- if $ctx.Values.nats.enabled -}}
{{- $errors = append $errors "internal.identity=mtls and nats.enabled=true cannot be combined. Under mtls a service presents its client certificate to the broker as well and requires TLS on that connection, and the bundled NATS serves plaintext only — every service that uses it would fail to connect. Point `externalNats.url` at a TLS-enabled broker, or use `internal.identity=token` for the bundled evaluation stack." -}}
{{- end -}}
{{- end -}}

{{- /* Exactly one database source. */ -}}
{{- $dbSources := list -}}
{{- if $ctx.Values.postgresql.enabled -}}{{- $dbSources = append $dbSources "postgresql.enabled" -}}{{- end -}}
{{- if $ctx.Values.externalDatabase.url -}}{{- $dbSources = append $dbSources "externalDatabase.url" -}}{{- end -}}
{{- if $ctx.Values.externalDatabase.existingSecret -}}{{- $dbSources = append $dbSources "externalDatabase.existingSecret" -}}{{- end -}}
{{- if gt (len $dbSources) 1 -}}
{{- $errors = append $errors (printf "exactly one database source may be set, but %s are all configured." (join ", " $dbSources)) -}}
{{- else if and (eq (len $dbSources) 0) $managed -}}
{{- $errors = append $errors "no database configured. Set `postgresql.enabled=true` for the bundled single-instance PostgreSQL, or point `externalDatabase.url` / `externalDatabase.existingSecret` at your own." -}}
{{- end -}}

{{- /*
The AniList application credentials are issued by a third party and cannot be invented here.
The token-encryption key can — it is purely local — so an unset one is generated rather than
rejected; see `tankovault.anilistTokenEncryptionKey`.
*/ -}}
{{- if and $ctx.Values.services.sync.enabled $managed -}}
{{- $anilist := $ctx.Values.anilist -}}
{{- $missing := list -}}
{{- if not $anilist.clientId -}}{{- $missing = append $missing "anilist.clientId" -}}{{- end -}}
{{- if not $anilist.clientSecret -}}{{- $missing = append $missing "anilist.clientSecret" -}}{{- end -}}
{{- if $missing -}}
{{- $errors = append $errors (printf "services.sync.enabled requires the AniList application credentials; missing: %s. Register an application at https://anilist.co/settings/developer, or set services.sync.enabled=false." (join ", " $missing)) -}}
{{- end -}}
{{- end -}}

{{- /* The redirect URI has to resolve to something, and it must be the frontend's. */ -}}
{{- if and $ctx.Values.services.sync.enabled (not $ctx.Values.anilist.redirectUri) (not (include "tankovault.externalUrl" $ctx)) -}}
{{- $errors = append $errors "services.sync.enabled needs a callback URL: either enable the ingress (so it can be derived) or set `anilist.redirectUri`. It must point at the frontend's /account/anilist-callback, not at the API." -}}
{{- end -}}

{{- /*
An unset seed password is generated and printed by NOTES.txt; with an existingSecret the chart
cannot generate one, so the Secret must already carry `seed_admin_password`.
*/ -}}

{{- /* The challenge solver is useless without a backend to delegate to. */ -}}
{{- if and $ctx.Values.services.challengeSolver.enabled (not (include "tankovault.trawlUrl" $ctx)) -}}
{{- $errors = append $errors "services.challengeSolver.enabled requires a solver backend: set `trawl.enabled=true` or point `externalTrawl.url` at one." -}}
{{- end -}}

{{- /*
TRAWL's rollout and disruption settings. Each refusal here is a configuration the API server would
either reject or accept and then never act on: a budget on one replica blocks every node drain,
a strategy that may neither surge nor go unavailable can replace nothing, and an `extraEnv` entry
naming a variable the chart sets would silently win by position.
*/ -}}
{{- /*
The same single-replica refusal for the services' own budgets. `minAvailable` (the default, at
1) at or above a fixed replica count can never be satisfied by an eviction, so a node drain
blocks on that pod. Only integer budgets are checked, and not under autoscaling, where the
replica count is not the chart's to know. A service scaled to zero, or a `minAvailable: 0`,
has nothing to block.
*/ -}}
{{- range $service, $spec := (include "tankovault.serviceSpecs" $ctx | fromYaml) -}}
{{- $svc := include "tankovault.serviceValues" (dict "ctx" $ctx "service" $service) | fromYaml -}}
{{- $pdb := $svc.podDisruptionBudget | default dict -}}
{{- if and $svc.enabled $pdb.enabled (not (and $svc.autoscaling $svc.autoscaling.enabled)) (kindIs "invalid" $pdb.maxUnavailable) -}}
{{- $min := ternary 1 $pdb.minAvailable (kindIs "invalid" $pdb.minAvailable) -}}
{{- if and (or (kindIs "int" $min) (kindIs "int64" $min) (kindIs "float64" $min)) (gt (int $min) 0) (gt (int $svc.replicaCount) 0) (ge (int $min) (int $svc.replicaCount)) -}}
{{- $errors = append $errors (printf "services.%s.podDisruptionBudget allows no disruption: minAvailable=%d with replicaCount=%d, so no eviction can ever satisfy it and every node drain that reaches the pod blocks until someone deletes it by hand. Run more replicas, set maxUnavailable instead, or leave the budget off." $service (int $min) (int $svc.replicaCount)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- $trawl := $ctx.Values.trawl -}}
{{- if $trawl.enabled -}}
{{- $pdb := $trawl.podDisruptionBudget | default dict -}}
{{- if $pdb.enabled -}}
{{- if lt (int $trawl.replicaCount) 2 -}}
{{- $errors = append $errors (printf "trawl.podDisruptionBudget.enabled is set with trawl.replicaCount=%d. A budget on a single replica can never be satisfied by an eviction, so every node drain that reaches the TRAWL pod blocks until someone deletes it by hand. Run at least two replicas, or leave the budget off." (int $trawl.replicaCount)) -}}
{{- end -}}
{{- if and (not (kindIs "invalid" $pdb.minAvailable)) (not (kindIs "invalid" $pdb.maxUnavailable)) -}}
{{- $errors = append $errors "trawl.podDisruptionBudget sets both minAvailable and maxUnavailable, and the API server refuses a budget carrying both. Set the one you do not want to `null`." -}}
{{- end -}}
{{- end -}}
{{- $rolling := dig "rollingUpdate" dict ($trawl.strategy | default dict) -}}
{{- $zero := list "0" "0%" -}}
{{- if and (ne (toString (dig "type" "RollingUpdate" ($trawl.strategy | default dict))) "Recreate") (has (toString (dig "maxSurge" "25%" $rolling)) $zero) (has (toString (dig "maxUnavailable" "25%" $rolling)) $zero) -}}
{{- $errors = append $errors "trawl.strategy.rollingUpdate sets both maxSurge and maxUnavailable to 0, so a rolling update could neither add a pod nor remove one. The API server refuses it; keep `maxUnavailable: 1` (the default), or allow a surge if the nodes have room for a second browser pool." -}}
{{- end -}}
{{- $managed := list "HOME" "BROWSER_POOL_SIZE" "REDIS_URL" -}}
{{- if $trawl.browserLaunchTimeoutMs -}}
{{- $managed = append $managed "BROWSER_LAUNCH_TIMEOUT_MS" -}}
{{- end -}}
{{- if $trawl.browserContentProcesses -}}
{{- $managed = append $managed "BROWSER_MAX_CONTENT_PROCESSES" -}}
{{- end -}}
{{- range $entry := $trawl.extraEnv | default list -}}
{{- if has $entry.name $managed -}}
{{- $errors = append $errors (printf "trawl.extraEnv sets %s, which the chart already sets on the TRAWL container. Kubernetes keeps the last of two entries with one name, so this would silently replace the chart's value; use the first-class setting instead (%s are managed)." $entry.name (join ", " $managed)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /* Publishing a privileged service is a security defect, not a preference. */ -}}
{{- if not $ctx.Values.allowUnsafeExposure -}}
{{- range $service := list "controlPlane" "sync" "render" "challengeSolver" -}}
{{- $values := index $ctx.Values.services $service -}}
{{- if and $values.enabled $values.service (ne $values.service.type "ClusterIP") -}}
{{- $errors = append $errors (printf "services.%s.service.type is %q. control-plane, sync, render and challenge-solver expose privileged contracts and upstream publishes none of them; reaching them directly bypasses the frontend proxy and the rate limiter. Set it back to ClusterIP, or set allowUnsafeExposure=true if you genuinely mean it." $service $values.service.type) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
A worker with nothing to talk to will start and then do nothing useful. `perServiceSecret` counts
as a source: it delivers one URL per service out of a Secret this chart never reads, which is the
whole point of it, so there is nothing here to check beyond its presence.
*/ -}}
{{- $nats := or (include "tankovault.natsUrl" $ctx) $ctx.Values.externalNats.perServiceSecret -}}
{{- if and $ctx.Values.services.worker.enabled (not $nats) -}}
{{- $errors = append $errors "services.worker.enabled requires NATS JetStream: set `nats.enabled=true`, point `externalNats.url` at one, or supply per-service URLs through `externalNats.perServiceSecret`. The worker consumes its scan tasks from a JetStream work queue." -}}
{{- end -}}
{{- if and $ctx.Values.services.controlPlane.enabled (not $nats) -}}
{{- $errors = append $errors "services.controlPlane.enabled requires NATS JetStream: set `nats.enabled=true`, point `externalNats.url` at one, or supply per-service URLs through `externalNats.perServiceSecret`." -}}
{{- end -}}
{{- /*
The bundled NATS's per-service users are generated by this chart, so a per-service Secret next to
them could only hold URLs the broker does not know: whichever source won, some service would be
refused with an authorization violation.
*/ -}}
{{- if and (include "tankovault.natsAuthEnabled" $ctx) $ctx.Values.externalNats.perServiceSecret -}}
{{- $errors = append $errors "externalNats.perServiceSecret cannot be combined with the bundled NATS's per-service users (nats.enabled=true, nats.auth.enabled=true): the chart generates those users and their URLs itself, so the Secret's URLs would name credentials the broker does not have. Drop externalNats.perServiceSecret, or set nats.auth.enabled=false." -}}
{{- end -}}

{{- /*
Legal documents. The service refuses to boot on a document that carries both a `body` and a `url`,
or neither, so these are caught here where the message can name the slug rather than at container
start. The slug and locale checks are this chart's own: a body travels as a file named
`legal__documents__<slug>__body__<locale>`, in which `__` is the nesting separator and `.` is
refused outright, so a slug or locale carrying either would supply a different key than the one
written, or none. The API is the only reader; publishing documents without it is a no-op that
would otherwise look like a working configuration.
*/ -}}
{{- range $slug, $doc := ($ctx.Values.legal.documents | default dict) -}}
{{- $doc = $doc | default dict -}}
{{- if and $doc.body $doc.url -}}
{{- $errors = append $errors (printf "legal.documents.%s sets both body and url, but a document is either served or linked. The service refuses to boot on a document that sets both." $slug) -}}
{{- else if not (or $doc.body $doc.url) -}}
{{- $errors = append $errors (printf "legal.documents.%s publishes no body. Set `body` (the text per locale) or `url` (a document hosted elsewhere)." $slug) -}}
{{- end -}}
{{- if not (regexMatch "^[a-z0-9][a-z0-9_-]{0,63}$" $slug) -}}
{{- $errors = append $errors (printf "legal.documents.%s: a slug is lowercase letters, digits, `_` and `-`, at most 64 characters, starting with a letter or a digit." $slug) -}}
{{- else if and $doc.body (contains "__" $slug) -}}
{{- $errors = append $errors (printf "legal.documents.%s: a slug with a body cannot contain `__`. The body is delivered as a file named by its configuration path, where `__` separates levels." $slug) -}}
{{- end -}}
{{- range $locale, $_body := ($doc.body | default dict) -}}
{{- if not (regexMatch "^[A-Za-z0-9]+([-_][A-Za-z0-9]+)*$" $locale) -}}
{{- $errors = append $errors (printf "legal.documents.%s.body.%s: a locale is a language tag such as `en` or `de-AT`." $slug $locale) -}}
{{- end -}}
{{- end -}}
{{- if and $doc.url (not (regexMatch "^https?://" $doc.url)) -}}
{{- $errors = append $errors (printf "legal.documents.%s.url is %q. Only absolute http(s) URLs are accepted." $slug $doc.url) -}}
{{- end -}}
{{- end -}}
{{- if and $ctx.Values.legal.documents (not $ctx.Values.services.api.enabled) -}}
{{- $errors = append $errors "legal.documents are configured but services.api.enabled=false. The API is the only service that reads them and the only one that serves them, so nothing would publish these documents. Enable the api, or remove the documents." -}}
{{- end -}}

{{- /*
Branding. Nothing here is required — every field defaults upstream and the shipped identity is a
complete one — so what is checked is only the settings that would render something no reader ever
sees, which is the failure mode a rebranded deployment discovers from a screenshot weeks later.

Read through `default dict` at each level: a values file that empties one of these sub-blocks
outright (`wordmark: ~`) is a strange thing to write but a legal one, and it must produce the same
"nothing set" as an untouched block rather than a nil-pointer trace from the validator whose whole
job is to keep operators away from those.
*/ -}}
{{- $branding := $ctx.Values.branding | default dict -}}
{{- $wordmark := $branding.wordmark | default dict -}}
{{- $copyright := $branding.copyright | default dict -}}
{{- $licence := $branding.licence | default dict -}}
{{- if and $wordmark.accent (not $wordmark.lead) -}}
{{- $errors = append $errors "branding.wordmark.accent is set without branding.wordmark.lead. The accent half is only ever drawn beside a lead half; on its own it is ignored and the lockup falls back to `branding.name` drawn as one word, so this renders none of what you asked for. Set both halves, or neither." -}}
{{- end -}}
{{- $dead := list -}}
{{- if $copyright.holder -}}{{- $dead = append $dead "branding.copyright.holder" -}}{{- end -}}
{{- if $copyright.year -}}{{- $dead = append $dead "branding.copyright.year" -}}{{- end -}}
{{- if and $copyright.notice $dead -}}
{{- $errors = append $errors (printf "branding.copyright.notice is set alongside %s. The notice is printed verbatim and outranks both fields as well as the catalogue's translation of the line, so %s would sit in the release meaning nothing. Keep the notice for a line that `© {year} {holder}` cannot express, or clear it and let the two fields build one." (join " and " $dead) (ternary "they" "it" (gt (len $dead) 1))) -}}
{{- end -}}
{{- range $key, $url := (dict "branding.licence.url" $licence.url "branding.projectUrl" $branding.projectUrl "branding.releasesUrl" $branding.releasesUrl) -}}
{{- if and $url (not (regexMatch "^https?://" $url)) -}}
{{- $errors = append $errors (printf "%s is %q. Only absolute http(s) URLs are accepted — a scheme-less or relative value is resolved by the browser against this deployment's own origin, so the footer link lands back on the app rather than where you meant." $key $url) -}}
{{- end -}}
{{- end -}}
{{- if and $branding.botUserAgent (not $ctx.Values.services.worker.enabled) -}}
{{- $errors = append $errors "branding.botUserAgent is set but services.worker.enabled=false. The worker is the only service that makes provider requests, so nothing in this release would send that user-agent. Enable the worker, or clear the value." -}}
{{- end -}}

{{- /*
The Cloudflare CSP concessions. Only the frontend assembles a Content-Security-Policy, so with
that service disabled these flags reach no reader at all — and an operator who set them believes
their edge-injected scripts are admitted when nothing is serving the header.
*/ -}}
{{- if not $ctx.Values.services.frontend.enabled -}}
{{- $flags := list -}}
{{- if $ctx.Values.cloudflare.scriptNonce -}}{{- $flags = append $flags "cloudflare.scriptNonce" -}}{{- end -}}
{{- if $ctx.Values.cloudflare.turnstile -}}{{- $flags = append $flags "cloudflare.turnstile" -}}{{- end -}}
{{- if $flags -}}
{{- $plural := gt (len $flags) 1 -}}
{{- $errors = append $errors (printf "%s %s set while services.frontend.enabled=false. The frontend is the only service that assembles a Content-Security-Policy, so nothing would apply what you set here. Enable the frontend, or turn %s off." (join " and " $flags) (ternary "are" "is" $plural) (ternary "them" "it" $plural)) -}}
{{- end -}}
{{- end -}}

{{- /*
Grafana dashboards. The rules are the library's, because the value contract and the CRD it
depends on are — messages are collected rather than raised there so they land in this one report
alongside everything else. Prefixed here, since the library cannot know which key path the
consuming chart exposed them under.
*/ -}}
{{- $dashboard := $ctx.Values.metrics.dashboard -}}
{{- if and $dashboard.enabled (not $ctx.Values.metrics.enabled) -}}
{{- $errors = append $errors "metrics.dashboard.enabled has no effect while metrics.enabled=false: nothing scrapes the services, so the dashboard would render against an empty datasource. Enable metrics, or turn the dashboard off." -}}
{{- end -}}
{{- $dashboardErrors := include "common.grafana.dashboard.errors" (dict "ctx" $ctx "values" $dashboard) -}}
{{- if $dashboardErrors -}}
{{- range splitList "\n" $dashboardErrors -}}
{{- $errors = append $errors (printf "under `metrics.dashboard`, %s" .) -}}
{{- end -}}
{{- end -}}

{{- /*
Prometheus Operator objects. Same contract as the dashboards: a missing CRD is refused here
rather than silently dropped, so an operator who forgot to install the Prometheus Operator finds
out now instead of discovering an unmonitored release weeks later.
*/ -}}
{{- if and $ctx.Values.metrics.enabled $ctx.Values.metrics.serviceMonitor.enabled -}}
{{- with (include "common.prometheus.operatorErrors" (dict "ctx" $ctx "feature" "metrics.serviceMonitor.enabled")) -}}
{{- $errors = append $errors . -}}
{{- end -}}
{{- end -}}
{{- if $ctx.Values.metrics.enabled -}}
{{- $ruleErrors := include "common.prometheus.rules.errors" (dict
      "ctx" $ctx
      "values" $ctx.Values.metrics.prometheusRule
      "feature" "metrics.prometheusRule.enabled"
      "scopePlaceholder" (include "tankovault.rules.scopePlaceholder" $ctx)
      "scopeMatcher" (include "tankovault.rules.scopeMatcher" $ctx)) -}}
{{- if $ruleErrors -}}
{{- range splitList "\n" $ruleErrors -}}
{{- $errors = append $errors . -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if and $ctx.Values.metrics.prometheusRule.enabled (not $ctx.Values.metrics.enabled) -}}
{{- $errors = append $errors "metrics.prometheusRule.enabled has no effect while metrics.enabled=false: no service exposes a scrape port, so every rule would evaluate against no data and the `up`-based alerts would fire immediately. Enable metrics, or turn the rules off." -}}
{{- end -}}
{{- if and $ctx.Values.metrics.serviceMonitor.enabled (not $ctx.Values.metrics.enabled) -}}
{{- $errors = append $errors "metrics.serviceMonitor.enabled has no effect while metrics.enabled=false: the Services carry no metrics port for the ServiceMonitor to select. Enable metrics, or turn the ServiceMonitors off." -}}
{{- end -}}

{{- /*
The NATS exporter. It reads NATS' *monitoring* listener, which is a different port and a
different protocol from the client URL the services use, so an external NATS that publishes only
4222 leaves it with nothing to scrape — a state that shows up as a pod retrying a connection
forever rather than as an error, which is why it is refused here.
*/ -}}
{{- if $ctx.Values.metrics.natsExporter.enabled -}}
{{- if not $ctx.Values.metrics.enabled -}}
{{- $errors = append $errors "metrics.natsExporter.enabled has no effect while metrics.enabled=false: nothing would scrape the exporter. Enable metrics, or turn the exporter off." -}}
{{- end -}}
{{- if not (include "tankovault.natsMonitoringUrl" $ctx) -}}
{{- $errors = append $errors "metrics.natsExporter.enabled needs a NATS monitoring endpoint, and none could be resolved. The exporter reads NATS' HTTP monitoring listener (`-m 8222`), not the client port, so `externalNats.url` does not supply one: set `metrics.natsExporter.url` to something like `http://nats.example.com:8222`, or enable the bundled NATS." -}}
{{- end -}}
{{- end -}}

{{- /*
Sentry.

Both halves of "a reporter that reports nowhere is worse than none". Upstream refuses to boot
when the switch is on and no DSN resolves, and that refusal lands on every pod in the release at
once — so the case this chart can see offline is caught before the rollout rather than after it.
It cannot see inside an `existingSecret`, so naming one is taken as the answer.

The converse is the ordinary dead-value check this chart applies to `branding.botUserAgent` and
the Cloudflare flags: a DSN set while the switch is off is neither projected into any pod nor
written into the Secret, so it would sit in the release meaning nothing.
*/ -}}
{{- $sentry := ($ctx.Values.telemetry | default dict).sentry | default dict -}}
{{- if and $sentry.enabled (not $sentry.dsn) (not $ctx.Values.existingSecret) -}}
{{- $errors = append $errors "telemetry.sentry.enabled is set but no DSN is available. Every service refuses to boot rather than installing a client that reports nowhere, so this is the whole release crash-looping, not a degraded feature. Set `telemetry.sentry.dsn`, or put `telemetry__sentry__dsn` in the Secret named by `existingSecret`." -}}
{{- end -}}
{{- if and (not $sentry.enabled) $sentry.dsn -}}
{{- $errors = append $errors "telemetry.sentry.dsn is set while telemetry.sentry.enabled is false. No client is installed, so the DSN is neither projected into any pod nor written into the Secret and would sit in the release meaning nothing — and a DSN is a credential to leave lying around. Set `telemetry.sentry.enabled=true`, or clear the DSN." -}}
{{- end -}}

{{- /*
Gateway API exposure. Checked here rather than in `templates/httproute.yaml` for the reason every
other check is here: one message naming everything wrong beats one `helm template` run per
mistake. The CRD guard is the library's, so this chart and the four that use
`common.gateway.routes` refuse an absent Gateway API in exactly the same words.

`gateway.*` and `ingress.*` are independent switches and both may be on — that is the migration
window, not a mistake — so nothing here objects to the pair.
*/ -}}
{{- $gateway := $ctx.Values.gateway -}}
{{- if or $gateway.enabled $gateway.api.enabled -}}
{{- with (include "common.gateway.crdErrors" (dict "ctx" $ctx "feature" "gateway.enabled")) -}}
{{- $errors = append $errors . -}}
{{- end -}}
{{- if and (not $gateway.parentRefs) (not $gateway.create) -}}
{{- $errors = append $errors "gateway is enabled but gateway.parentRefs is empty and gateway.create is false, so the routes would name no Gateway to attach to. An HTTPRoute without a parent is accepted by the API server and then does nothing at all — no listener ever programs it, and the failure is invisible until somebody tries the hostname. Either name the Gateway your cluster operator runs, or set gateway.create to have this chart render one." -}}
{{- end -}}
{{- range $i, $ref := $gateway.parentRefs | default list -}}
{{- if not $ref.name -}}
{{- $errors = append $errors (printf "gateway.parentRefs[%d] has no `name`. A parent reference is resolved by name; there is no default." $i) -}}
{{- end -}}
{{- end -}}
{{- if and $gateway.enabled (not $gateway.host) -}}
{{- $errors = append $errors "gateway.enabled is set but gateway.host is empty. An HTTPRoute with no hostnames matches every hostname its listener accepts, which on a shared Gateway means this release silently takes over traffic meant for other applications." -}}
{{- end -}}
{{- if and $gateway.api.enabled (not $gateway.api.host) -}}
{{- $errors = append $errors "gateway.api.enabled is set but gateway.api.host is empty. The API route needs its own hostname — that is the entire point of publishing it separately." -}}
{{- end -}}
{{- if and $gateway.api.enabled $gateway.enabled (eq $gateway.api.host $gateway.host) -}}
{{- $errors = append $errors "gateway.api.host and gateway.host name the same hostname. Two routes claiming one hostname on one Gateway is resolved by Gateway API's own precedence rules, not by intent, and the loser is silently ignored. The frontend already proxies /v1/* — publish the API separately only when it needs an origin of its own." -}}
{{- end -}}
{{- if and $gateway.create (not $gateway.gatewayClassName) -}}
{{- $errors = append $errors "gateway.create is set but gateway.gatewayClassName is empty. The class is what selects the implementation that programs the Gateway (`cilium`, `istio`, `envoy-gateway`, ...); a Gateway without one is never reconciled." -}}
{{- end -}}
{{- if and $gateway.create $gateway.tls.enabled (not $gateway.tls.certificateRefs) (not $gateway.listeners) -}}
{{- $errors = append $errors "gateway.create and gateway.tls.enabled are set but gateway.tls.certificateRefs is empty. A `Terminate` listener needs a certificate to terminate with; unlike an Ingress there is no convention by which one is looked up from the hostname." -}}
{{- end -}}
{{- if and $gateway.httpsRedirect.enabled $gateway.create (not $gateway.tls.enabled) (not $gateway.listeners) -}}
{{- $errors = append $errors "gateway.httpsRedirect.enabled is set but the Gateway this chart creates terminates no TLS, so the redirect would send every client to a port that refuses the connection." -}}
{{- end -}}
{{- /*
The scheme of the derived external URL comes from `gateway.tls.enabled`. Since TankoVault v13 the
refresh cookie is always `Secure`, and a cookie marked Secure is never sent back over plain HTTP —
so an http:// origin produces a login that appears to succeed and lands straight back on the
sign-in page, with nothing in any log to say why. `localhost` is the exception browsers make, and
the one case where a plaintext origin is genuinely fine. There is no setting to turn it off.
*/ -}}
{{- if and $gateway.enabled $gateway.host (not $gateway.tls.enabled) (not $gateway.url) (ne $gateway.host "localhost") -}}
{{- $errors = append $errors "gateway.enabled is set without gateway.tls.enabled and without gateway.url, so the derived origin is http:// — and the refresh cookie is always Secure, so it is never sent back and every login lands straight back on the sign-in page. Set gateway.tls.enabled when the Gateway terminates TLS for this hostname (it does not have to be a Gateway this chart creates), or set gateway.url if TLS terminates on a proxy in front of it. Plain HTTP works on localhost only." -}}
{{- end -}}
{{- end -}}

{{- /*
TankoVault's privacy features (tabula since v16). Each of these is a refusal at boot upstream, or a pod that can
never be scheduled; failing the render names the value instead.
*/ -}}
{{- $privacy := $ctx.Values.privacy -}}
{{- if or $ctx.Values.services.api.enabled $ctx.Values.services.privacy.enabled -}}
{{- /*
  The current key as both services will read it: `privacy.keys.current`, or an override of it under
  either service's `config`, which `tankovault.privacy.shared` carries into both documents. Only
  `privacy.keys.keys` is projected, so it is the effective id that has to name one of them.
*/ -}}
{{- $keysCurrent := (include "tankovault.privacy.shared" $ctx | fromYaml).keysCurrent -}}
{{- $keyId := "^[a-z0-9]+([_-][a-z0-9]+)*$" -}}
{{- $ring := $privacy.keys.keys | default dict -}}
{{- range $id := prepend (keys $ring | sortAlpha) $keysCurrent -}}
{{- if not (regexMatch $keyId (toString $id)) -}}
{{- $errors = append $errors (printf "privacy.keys key id %q is not lowercase letters and digits joined by single underscores or hyphens. The id is part of the file name `privacy__keys__keys__<id>` the key is delivered under, where `__` separates nesting levels, so an id containing it, or any other character, never reaches the service as that id." $id) -}}
{{- end -}}
{{- end -}}
{{- if not (hasKey $ring (toString $keysCurrent)) -}}
{{- $errors = append $errors (printf "The current export key is %q (privacy.keys.current, or an override of it under services.api.config or services.privacy.config), but privacy.keys.keys has no entry by that id, so neither service is given it. `api` and `privacy` refuse to start without the current key; add it to privacy.keys.keys (an empty value is generated)." $keysCurrent) -}}
{{- end -}}
{{- if $managed -}}
{{- range $id, $value := $ring -}}
{{- if and $value (ne (len (b64dec $value)) 32) -}}
{{- $errors = append $errors (printf "privacy.keys.keys.%s must be base64 of exactly 32 bytes (`openssl rand -base64 32`); upstream refuses anything else at boot." $id) -}}
{{- end -}}
{{- end -}}
{{- if and $ctx.Values.services.api.enabled $privacy.ticketKey (lt (len (b64dec $privacy.ticketKey)) 32) -}}
{{- $errors = append $errors "privacy.ticketKey must be base64 of at least 32 bytes (`openssl rand -base64 32`), and never the ledger key or the password pepper." -}}
{{- end -}}
{{- end -}}
{{- $apiOverride := dig "config" "privacy" dict ($ctx.Values.services.api | default dict) -}}
{{- $privacyOverride := dig "config" "privacy" dict ($ctx.Values.services.privacy | default dict) -}}
{{- range $service, $override := dict "api" $apiOverride "privacy" $privacyOverride -}}
{{- $blobOverride := (kindIs "map" $override.blob) | ternary $override.blob dict -}}
{{- if or (hasKey $blobOverride "root") (hasKey $blobOverride "backend") -}}
{{- $errors = append $errors (printf "services.%s.config.privacy sets blob.backend or blob.root. Those two also decide the blob volume, its mount path, the S3 credentials projected and privacy's egress, which follow privacy.blob.backend and privacy.blob.root; set them there instead." $service) -}}
{{- end -}}
{{- end -}}
{{- range $path := list "blob.fanout" "blob.s3.bucket" "blob.s3.endpoint" "blob.s3.path_style" "blob.s3.prefix" "blob.s3.region" "keys.current" -}}
{{- $a := "<unset>" -}}
{{- $b := "<unset>" -}}
{{- $apiNode := $apiOverride -}}
{{- $privacyNode := $privacyOverride -}}
{{- $segments := splitList "." $path -}}
{{- range $i, $segment := $segments -}}
{{- $last := eq (add1 $i) (len $segments) -}}
{{- if and (kindIs "map" $apiNode) (hasKey $apiNode $segment) -}}
{{- if $last }}{{ $a = toString (index $apiNode $segment) }}{{ else }}{{ $apiNode = index $apiNode $segment }}{{ end -}}
{{- else -}}
{{- $apiNode = dict -}}
{{- end -}}
{{- if and (kindIs "map" $privacyNode) (hasKey $privacyNode $segment) -}}
{{- if $last }}{{ $b = toString (index $privacyNode $segment) }}{{ else }}{{ $privacyNode = index $privacyNode $segment }}{{ end -}}
{{- else -}}
{{- $privacyNode = dict -}}
{{- end -}}
{{- end -}}
{{- if and (ne $a "<unset>") (ne $b "<unset>") (ne $a $b) -}}
{{- $errors = append $errors (printf "services.api.config.privacy.%s and services.privacy.config.privacy.%s disagree (%s vs %s). `privacy` writes what `api` serves, so the two must read the same blob store and current key; set it once under `privacy.*` instead." $path $path $a $b) -}}
{{- end -}}
{{- end -}}
{{- if eq $privacy.blob.backend "s3" -}}
{{- if not $privacy.blob.s3.bucket -}}
{{- $errors = append $errors "privacy.blob.backend=s3 needs privacy.blob.s3.bucket. The bucket must already exist; neither service creates it." -}}
{{- end -}}
{{- if and $managed (or (not $privacy.blob.s3.accessKeyId) (not $privacy.blob.s3.secretAccessKey)) -}}
{{- $errors = append $errors "privacy.blob.backend=s3 needs privacy.blob.s3.accessKeyId and privacy.blob.s3.secretAccessKey (or both keys in `existingSecret`). Upstream refuses to start without them." -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if $ctx.Values.services.privacy.enabled -}}
{{- $host := $privacy.host | default dict -}}
{{- if kindIs "invalid" $host.backupRetentionDays -}}
{{- $errors = append $errors "privacy.host.backupRetentionDays is required: the privacy service refuses to start without it, because only you know how long your database backups are kept. Set it to that number of days." -}}
{{- else if lt (int64 (ternary 400 $host.ledgerRetentionDays (kindIs "invalid" $host.ledgerRetentionDays))) (int64 $host.backupRetentionDays) -}}
{{- $errors = append $errors "privacy.host.ledgerRetentionDays (the image defaults it to 400 when unset) must be at least privacy.host.backupRetentionDays: no backup that could bring an erased account back may outlive the ledger entry that erases it again. Upstream refuses this at boot; raise privacy.host.ledgerRetentionDays." -}}
{{- end -}}
{{- if and $managed $privacy.ledgerKey (lt (len (b64dec $privacy.ledgerKey)) 32) -}}
{{- $errors = append $errors "privacy.ledgerKey must be base64 of at least 32 bytes (`openssl rand -base64 32`), and never the password pepper." -}}
{{- end -}}
{{- $db := $privacy.database -}}
{{- $source := include "tankovault.privacyDbSource" $ctx -}}
{{- if and $db.createRole (has $source (list "value" "secret")) -}}
{{- $errors = append $errors "privacy.database.createRole is set together with privacy.database.url or privacy.database.existingSecret. The chart can only set a password it also writes into the URL; manage that role yourself and leave createRole unset, or drop the URL to let the chart build one." -}}
{{- end -}}
{{- if and (eq $source "derived") $managed (not $ctx.Values.postgresql.enabled) (not $ctx.Values.externalDatabase.url) -}}
{{- $errors = append $errors "privacy.database.dedicatedRole is on, but the database URL is in externalDatabase.existingSecret, so the chart cannot derive the `tankovault_privacy` role's URL from it. Set privacy.database.url or privacy.database.existingSecret, or privacy.database.dedicatedRole=false to connect as the owner." -}}
{{- end -}}
{{- if and $db.password (not (regexMatch "^[A-Za-z0-9]+$" $db.password)) -}}
{{- $errors = append $errors "privacy.database.password must be alphanumeric: it is spliced into the connection URL unescaped." -}}
{{- end -}}
{{- if include "tankovault.privacyBlobOnVolume" $ctx -}}
{{- $modes := $privacy.blob.persistence.accessModes -}}
{{- if and (has "ReadWriteOncePod" $modes) $ctx.Values.services.api.enabled -}}
{{- $errors = append $errors "privacy.blob.persistence.accessModes includes ReadWriteOncePod, but `api` and `privacy` both mount the blob volume. Use ReadWriteOnce (both pods are then scheduled onto one node) or ReadWriteMany, or privacy.blob.backend=s3." -}}
{{- end -}}
{{- if include "tankovault.privacyBlobSingleNode" $ctx -}}
{{- $svc := $ctx.Values.services.privacy -}}
{{- if and $ctx.Values.services.api.enabled (eq (int $svc.replicaCount) 0) (not (and $svc.autoscaling $svc.autoscaling.enabled)) -}}
{{- $errors = append $errors "services.privacy.replicaCount is 0 on a ReadWriteOnce blob volume, but `api` pods are required to run on the privacy pod's node to share it, so they would stay Pending. Set services.privacy.enabled=false to stop the service (`api` then mounts no blob volume), or use privacy.blob.persistence.accessModes=[ReadWriteMany] or privacy.blob.backend=s3." -}}
{{- end -}}
{{- if or (gt (int $svc.replicaCount) 1) (and $svc.autoscaling $svc.autoscaling.enabled) -}}
{{- $errors = append $errors "services.privacy runs more than one replica on a ReadWriteOnce blob volume. Its replicas would all have to share one node with `api`; use privacy.blob.persistence.accessModes=[ReadWriteMany] or privacy.blob.backend=s3 to scale it." -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- if $errors -}}
{{- fail (printf "\n\nTankoVault chart configuration is invalid:\n\n  - %s\n" (join "\n  - " $errors)) -}}
{{- end -}}
{{- end -}}
