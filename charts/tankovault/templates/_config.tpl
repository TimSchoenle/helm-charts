{{/*
Endpoints of the datastores, resolved once so every consumer agrees.

Each returns an empty string when the dependency is not configured, which is a supported
state for Redis and NATS — the rate limiter falls back to per-replica counters and the API's
live stream degrades, rather than the service refusing to boot.
*/}}
{{- define "tankovault.redisUrl" -}}
{{- if .Values.valkey.enabled -}}
{{- printf "redis://%s:6379" (include "common.fullname.suffixed" (dict "ctx" . "suffix" "valkey")) -}}
{{- else if not .Values.externalRedis.existingSecret -}}
{{- .Values.externalRedis.url -}}
{{- end -}}
{{- end -}}

{{- define "tankovault.natsUrl" -}}
{{- if .Values.nats.enabled -}}
{{- printf "nats://%s:4222" (include "common.fullname.suffixed" (dict "ctx" . "suffix" "nats")) -}}
{{- else -}}
{{- .Values.externalNats.url -}}
{{- end -}}
{{- end -}}

{{/*
Where the bundled NATS exporter reads from: NATS' monitoring listener, not its client port.

A separate value from `natsUrl` because they are different protocols on different ports — the
services speak the NATS protocol on 4222, the exporter scrapes HTTP on 8222 — and an operator
running an external NATS commonly publishes only one of the two. Empty when neither the bundled
NATS nor an explicit URL is available, which `tankovault.validateValues` refuses rather than
letting an exporter start and fail to connect forever.
*/}}
{{- define "tankovault.natsMonitoringUrl" -}}
{{- if .Values.metrics.natsExporter.url -}}
{{- .Values.metrics.natsExporter.url -}}
{{- else if .Values.nats.enabled -}}
{{- printf "http://%s:8222" (include "common.fullname.suffixed" (dict "ctx" . "suffix" "nats")) -}}
{{- end -}}
{{- end -}}

{{/*
The scope placeholder the rule files carry, and what it is swapped for.

A `PrometheusRule` is not confined to its own namespace: `up{job="api"} == 0` matches an `api`
job in every namespace Prometheus scrapes, so a second release — of this chart or anyone else's —
makes both alert on each other's outages. Every selector in `rules/*.yml` therefore carries
`tankovault_scope=~".*"`, an always-true matcher on a label nothing emits, which
`common.prometheus.rules.*` replaces with a real one. See the note in the library's
`_prometheus.tpl` for why the substitution runs in that direction.

The matcher is empty for `scope: none`, which leaves the placeholder in place — it is already a
no-op, so unscoped rules are the vendored files unchanged.
*/}}
{{- define "tankovault.rules.scopePlaceholder" -}}
tankovault_scope=~".*"
{{- end -}}

{{- define "tankovault.rules.scopeMatcher" -}}
{{- if eq .Values.metrics.prometheusRule.scope "namespace" -}}
{{- printf "namespace=%q" (include "common.namespace" .) -}}
{{- end -}}
{{- end -}}

{{- define "tankovault.trawlUrl" -}}
{{- if .Values.trawl.enabled -}}
{{- printf "http://%s:8191" (include "common.fullname.suffixed" (dict "ctx" . "suffix" "trawl")) -}}
{{- else -}}
{{- .Values.externalTrawl.url -}}
{{- end -}}
{{- end -}}

{{/*
Where the bundled TRAWL keeps its per-domain solved-cookie jar.

An explicit `trawl.redis.url`, else a Valkey of its own (`trawl-valkey.yaml`) — never, by
default, the one the services use: that holds the API's rate-limit buckets and the control
plane's leader lock, which a compromised browser tier must not be able to reach
(TimSchoenle/TankoVault#701). Replaying a solved session instead of re-solving it is the
difference between a sub-second fetch and a cold browser launch, which is why there is one at all.

Empty is a supported state: TRAWL then solves from a cold browser every time.
*/}}
{{- define "tankovault.trawlRedisUrl" -}}
{{- if .Values.trawl.redis.enabled -}}
{{- if .Values.trawl.redis.url -}}
{{- .Values.trawl.redis.url -}}
{{- else if .Values.trawl.enabled -}}
{{- printf "redis://%s:6379" (include "common.fullname.suffixed" (dict "ctx" . "suffix" "trawl-valkey")) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Whether the bundled TRAWL gets the Valkey of its own that `tankovault.trawlRedisUrl` points at.
*/}}
{{- define "tankovault.trawlValkeyEnabled" -}}
{{- if and .Values.trawl.enabled .Values.trawl.redis.enabled (not .Values.trawl.redis.url) -}}true{{- end -}}
{{- end -}}

{{/*
Configuration this chart derives rather than asking the operator to restate.

Returned as a YAML map, merged under the operator's own `config` before being rendered to
TOML. Everything here is either a fact about the topology the chart just built (where each
service listens, where its peers are) or a value that has to agree with the browser-visible
origin — `anilist.redirect_uri`, `email.base_url` and `auth.webauthn_origin` are all bound to
that origin by AniList, by mail clients and by the browser's passkey implementation
respectively, and getting any of them wrong fails only at runtime.

`frontend.cloudflare.*` and `telemetry.sentry.*` are the two blocks emitted only when they are
switched on, rather than always with their defaults. This layer outranks `.Values.config`, so an
always-emitted `false` would silently override the same key written by hand in the raw TOML tree
— and `false` is already what the service defaults to, so there is nothing to state.
*/}}
{{- define "tankovault.derivedConfig" -}}
{{- $ctx := .ctx -}}
{{- $service := .service -}}
{{- $spec := include "tankovault.spec" $service | fromYaml -}}
{{- $external := include "tankovault.externalUrl" $ctx -}}
{{- $redis := include "tankovault.redisUrl" $ctx -}}
bind_addr: {{ printf "0.0.0.0:%v" $spec.port | quote }}
telemetry:
  service_name: {{ $spec.slug | quote }}
  {{- if not (kindIs "invalid" $ctx.Values.telemetry.jsonLogs) }}
  json_logs: {{ $ctx.Values.telemetry.jsonLogs }}
  {{- end }}
  {{- with $ctx.Values.telemetry.logFilter }}
  log_filter: {{ . | quote }}
  {{- end }}
{{- with include "tankovault.sentry.config" $ctx }}
  sentry:
    {{- . | nindent 4 }}
{{- end }}
metrics:
  enabled: {{ $ctx.Values.metrics.enabled }}
  listen: {{ printf "0.0.0.0:%v" $ctx.Values.metrics.port | quote }}
  {{- if not (kindIs "invalid" $ctx.Values.metrics.httpRequests) }}
  http_requests: {{ $ctx.Values.metrics.httpRequests }}
  {{- end }}
  {{- with $ctx.Values.metrics.route }}
  route: {{ . | quote }}
  {{- end }}
{{- /* `nats.url` is a secret key, so it reaches the pod through the Secret: `tankovault.secretSources`. */ -}}
{{- if $spec.needsNats }}
{{- $eventsMaxAge := $ctx.Values.nats.eventsMaxAgeSecs }}
{{- if not (kindIs "invalid" $eventsMaxAge) }}
nats:
  events_max_age_secs: {{ $eventsMaxAge }}
{{- end }}
{{- end }}
{{- with include "tankovault.internalConfig" (dict "ctx" $ctx "service" $service) }}
internal:
  {{- . | nindent 2 }}
{{- end }}
{{- if and $spec.needsRedis $redis }}
redis:
  url: {{ $redis | quote }}
{{- end }}
{{- if has $service (list "api" "challengeSolver" "controlPlane" "render" "sync") }}
{{- $rateLimit := $ctx.Values.rateLimit }}
rate_limit:
  {{- if and $spec.needsRedis $redis }}
  backend: redis
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.rateLimit.enabled) }}
  enabled: {{ $ctx.Values.rateLimit.enabled }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.rateLimit.trustForwardedFor) }}
  trust_forwarded_for: {{ $ctx.Values.rateLimit.trustForwardedFor }}
  {{- end }}
  {{- range $tier := list "auth" "expensive" "global" }}
  {{- $limits := index $rateLimit $tier }}
  {{ $tier }}:
    {{- if not (kindIs "invalid" $limits.burst) }}
    burst: {{ $limits.burst }}
    {{- end }}
    {{- if not (kindIs "invalid" $limits.perMinute) }}
    per_minute: {{ $limits.perMinute }}
    {{- end }}
  {{- end }}
{{- end }}
{{- if eq $service "frontend" }}
{{- $cloudflare := $ctx.Values.cloudflare }}
frontend:
  api_upstream: {{ include "tankovault.url" (dict "ctx" $ctx "service" "api") | quote }}
  {{- if not (kindIs "invalid" $ctx.Values.frontend.connectTimeoutSecs) }}
  connect_timeout_secs: {{ $ctx.Values.frontend.connectTimeoutSecs }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.frontend.hstsMaxAgeSecs) }}
  hsts_max_age_secs: {{ $ctx.Values.frontend.hstsMaxAgeSecs }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.frontend.maxBodyBytes) }}
  max_body_bytes: {{ $ctx.Values.frontend.maxBodyBytes }}
  {{- end }}
  {{- with $ctx.Values.frontend.noticesJsonPath }}
  notices_json_path: {{ . | quote }}
  {{- end }}
  {{- with $ctx.Values.frontend.noticesPath }}
  notices_path: {{ . | quote }}
  {{- end }}
  {{- with $ctx.Values.frontend.staticDir }}
  static_dir: {{ . | quote }}
  {{- end }}
  {{- if or $cloudflare.scriptNonce $cloudflare.turnstile }}
  cloudflare:
    {{- if $cloudflare.scriptNonce }}
    script_nonce: true
    {{- end }}
    {{- if $cloudflare.turnstile }}
    turnstile: true
    {{- end }}
  {{- end }}
{{- end }}
{{- if eq $service "api" }}
{{- if $ctx.Values.services.controlPlane.enabled }}
control_plane_url: {{ include "tankovault.internalUrl" (dict "ctx" $ctx "service" "controlPlane") | quote }}
{{- end }}
{{- if $ctx.Values.services.sync.enabled }}
sync_url: {{ include "tankovault.internalUrl" (dict "ctx" $ctx "service" "sync") | quote }}
{{- end }}
{{- if $ctx.Values.services.worker.enabled }}
worker_url: {{ include "tankovault.internalUrl" (dict "ctx" $ctx "service" "worker") | quote }}
{{- end }}
auth:
  {{- with $external }}
  webauthn_origin: {{ . | quote }}
  {{- end }}
  {{- with include "tankovault.authSession" $ctx | fromYaml }}
  session:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with include "tankovault.authFeed" $ctx | fromYaml }}
  feed:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with include "tankovault.authDpop" $ctx | fromYaml }}
  dpop:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.auth.mfaChallengeTtlMinutes) }}
  mfa_challenge_ttl_minutes: {{ $ctx.Values.auth.mfaChallengeTtlMinutes }}
  {{- end }}
  {{- with $ctx.Values.auth.signingKeyPath }}
  signing_key_path: {{ . | quote }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.auth.signingKeyStageSecs) }}
  signing_key_stage_secs: {{ $ctx.Values.auth.signingKeyStageSecs }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.auth.stepUpMaxTtlMinutes) }}
  step_up_max_ttl_minutes: {{ $ctx.Values.auth.stepUpMaxTtlMinutes }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.auth.stepUpTtlMinutes) }}
  step_up_ttl_minutes: {{ $ctx.Values.auth.stepUpTtlMinutes }}
  {{- end }}
  {{- with $ctx.Values.auth.tokenAudience }}
  token_audience: {{ . | quote }}
  {{- end }}
  {{- with $ctx.Values.auth.tokenIssuer }}
  token_issuer: {{ . | quote }}
  {{- end }}
  {{- with $ctx.Values.auth.tokenNextPublicKey }}
  token_next_public_key: {{ . | quote }}
  {{- end }}
  {{- with $ctx.Values.auth.tokenPreviousPublicKey }}
  token_previous_public_key: {{ . | quote }}
  {{- end }}
  {{- with $ctx.Values.auth.totpIssuer }}
  totp_issuer: {{ . | quote }}
  {{- end }}
  {{- with $ctx.Values.auth.webauthnRpId }}
  webauthn_rp_id: {{ . | quote }}
  {{- end }}
  {{- with $ctx.Values.auth.webauthnRpName }}
  webauthn_rp_name: {{ . | quote }}
  {{- end }}
{{- end }}
{{- if eq $service "worker" }}
worker:
  {{- if $ctx.Values.services.challengeSolver.enabled }}
  challenge_solver_endpoint: {{ include "tankovault.internalUrl" (dict "ctx" $ctx "service" "challengeSolver") | quote }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.worker.maxCatalogPages) }}
  max_catalog_pages: {{ $ctx.Values.worker.maxCatalogPages }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.worker.maxConcurrentProviders) }}
  max_concurrent_providers: {{ $ctx.Values.worker.maxConcurrentProviders }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.worker.providerRefreshSecs) }}
  provider_refresh_secs: {{ $ctx.Values.worker.providerRefreshSecs }}
  {{- end }}
{{- end }}
{{- if eq $service "challengeSolver" }}
solver:
  {{- with include "tankovault.trawlUrl" $ctx }}
  trawl_endpoint: {{ . | quote }}
  {{- end }}
  {{- with $ctx.Values.solver.backend }}
  backend: {{ . | quote }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.solver.maxTimeoutMs) }}
  max_timeout_ms: {{ $ctx.Values.solver.maxTimeoutMs }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.solver.sessionTtlSecs) }}
  session_ttl_secs: {{ $ctx.Values.solver.sessionTtlSecs }}
  {{- end }}
{{- end }}
{{- if eq $service "sync" }}
anilist:
  redirect_uri: {{ default (printf "%s/account/anilist-callback" $external) $ctx.Values.anilist.redirectUri | quote }}
  {{- with $ctx.Values.anilist.defaultConflictPolicy }}
  default_conflict_policy: {{ . | quote }}
  {{- end }}
  {{- with $ctx.Values.anilist.graphqlUrl }}
  graphql_url: {{ . | quote }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.anilist.minRequestIntervalMs) }}
  min_request_interval_ms: {{ $ctx.Values.anilist.minRequestIntervalMs }}
  {{- end }}
  {{- with $ctx.Values.anilist.oauthBase }}
  oauth_base: {{ . | quote }}
  {{- end }}
{{- end }}
{{- if or (eq $service "api") (eq $service "notifier") }}
{{- $email := $ctx.Values.email }}
{{- $baseUrl := default $external $email.baseUrl }}
email:
  {{- with $email.host }}
  host: {{ . | quote }}
  port: {{ $email.port }}
  security: {{ $email.security | quote }}
  {{- end }}
  {{- with $email.from }}
  from: {{ . | quote }}
  {{- end }}
  {{- with $baseUrl }}
  base_url: {{ . | quote }}
  {{- end }}
  {{- with $ctx.Values.email.envelopeFrom }}
  envelope_from: {{ . | quote }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.email.timeoutSecs) }}
  timeout_secs: {{ $ctx.Values.email.timeoutSecs }}
  {{- end }}
{{- end }}
{{- if eq $service "notifier" }}
channels:
  {{- with $ctx.Values.channels.emailTo }}
  email_to:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.channels.timeoutSecs) }}
  timeout_secs: {{ $ctx.Values.channels.timeoutSecs }}
  {{- end }}
{{- end }}
{{- if has $service (list "api" "controlPlane" "notifier" "privacy" "sync" "worker") }}
database:
  {{- include "tankovault.database.config" $ctx | nindent 2 }}
{{- end }}
{{- if has $service (list "api" "sync" "worker") }}
metadata:
  {{- if eq $service "sync" }}
  {{- if not (kindIs "invalid" $ctx.Values.metadata.enrichBatch) }}
  enrich_batch: {{ $ctx.Values.metadata.enrichBatch }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.metadata.enrichEnabled) }}
  enrich_enabled: {{ $ctx.Values.metadata.enrichEnabled }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.metadata.enrichIntervalSecs) }}
  enrich_interval_secs: {{ $ctx.Values.metadata.enrichIntervalSecs }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.metadata.enrichMaxSeries) }}
  enrich_max_series: {{ $ctx.Values.metadata.enrichMaxSeries }}
  {{- end }}
  {{- end }}
  {{- if has $service (list "sync" "worker") }}
  priority:
    {{- with $ctx.Values.metadata.priority.contentType }}
    content_type:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- with $ctx.Values.metadata.priority.cover }}
    cover:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- with $ctx.Values.metadata.priority.default }}
    default:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- with $ctx.Values.metadata.priority.description }}
    description:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- with $ctx.Values.metadata.priority.releaseYear }}
    release_year:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- with $ctx.Values.metadata.priority.status }}
    status:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- with $ctx.Values.metadata.priority.title }}
    title:
      {{- toYaml . | nindent 6 }}
    {{- end }}
  {{- end }}
  tags:
    {{- if has $service (list "api" "worker") }}
    {{- with $ctx.Values.metadata.tags.adultTags }}
    adult_tags:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- end }}
    {{- if has $service (list "sync" "worker") }}
    {{- with $ctx.Values.metadata.tags.blocklist }}
    blocklist:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- if not (kindIs "invalid" $ctx.Values.metadata.tags.useDefaults) }}
    use_defaults: {{ $ctx.Values.metadata.tags.useDefaults }}
    {{- end }}
    {{- end }}
{{- end }}
{{- with include "tankovault.branding.config" (dict "ctx" $ctx "service" $service) }}
branding:
  {{- . | nindent 2 }}
{{- end }}
{{- if eq $service "api" }}
{{- with (include "tankovault.legal.config" $ctx) }}
legal:
  {{- . | nindent 2 }}
{{- end }}
{{- with include "tankovault.statementTimeouts.config" $ctx }}
statement_timeouts:
  {{- . | nindent 2 }}
{{- end }}
{{- end }}
{{- if eq $service "controlPlane" }}
{{- with include "tankovault.scheduler.config" $ctx }}
scheduler:
  {{- . | nindent 2 }}
{{- end }}
{{- end }}
{{- if has $service (list "api" "privacy") }}
audit:
  {{- if not (kindIs "invalid" $ctx.Values.audit.enabled) }}
  enabled: {{ $ctx.Values.audit.enabled }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.audit.recordIp) }}
  record_ip: {{ $ctx.Values.audit.recordIp }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.audit.recordUserAgent) }}
  record_user_agent: {{ $ctx.Values.audit.recordUserAgent }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.audit.retentionDays) }}
  retention_days: {{ $ctx.Values.audit.retentionDays }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.audit.sweepIntervalHours) }}
  sweep_interval_hours: {{ $ctx.Values.audit.sweepIntervalHours }}
  {{- end }}
{{- end }}
{{- if eq $service "worker" }}
chapter_outliers:
  {{- if not (kindIs "invalid" $ctx.Values.chapterOutliers.enabled) }}
  enabled: {{ $ctx.Values.chapterOutliers.enabled }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.chapterOutliers.gapFactor) }}
  gap_factor: {{ $ctx.Values.chapterOutliers.gapFactor }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.chapterOutliers.maxRejectedFraction) }}
  max_rejected_fraction: {{ $ctx.Values.chapterOutliers.maxRejectedFraction }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.chapterOutliers.minBody) }}
  min_body: {{ $ctx.Values.chapterOutliers.minBody }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.chapterOutliers.minGap) }}
  min_gap: {{ $ctx.Values.chapterOutliers.minGap }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.chapterOutliers.minSample) }}
  min_sample: {{ $ctx.Values.chapterOutliers.minSample }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.chapterOutliers.sparseFactor) }}
  sparse_factor: {{ $ctx.Values.chapterOutliers.sparseFactor }}
  {{- end }}
{{- end }}
{{- if eq $service "api" }}
client:
  {{- with $ctx.Values.client.maxVersion }}
  max_version: {{ . | quote }}
  {{- end }}
  {{- with $ctx.Values.client.minVersion }}
  min_version: {{ . | quote }}
  {{- end }}
  {{- with $ctx.Values.client.releaseRepo }}
  release_repo: {{ . | quote }}
  {{- end }}
{{- end }}
{{- if or (eq $service "api") (eq $service "controlPlane") (eq $service "notifier") (eq $service "sync") }}
features:
  {{- if not (kindIs "invalid" $ctx.Values.features.refreshSecs) }}
  refresh_secs: {{ $ctx.Values.features.refreshSecs }}
  {{- end }}
{{- end }}
{{- if or (eq $service "controlPlane") (eq $service "sync") (eq $service "worker") }}
matching:
  {{- if not (kindIs "invalid" $ctx.Values.matching.autoMerge) }}
  auto_merge: {{ $ctx.Values.matching.autoMerge }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.matching.blockAutoMergeOnAuthorConflict) }}
  block_auto_merge_on_author_conflict: {{ $ctx.Values.matching.blockAutoMergeOnAuthorConflict }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.matching.blockAutoMergeOnNumericConflict) }}
  block_auto_merge_on_numeric_conflict: {{ $ctx.Values.matching.blockAutoMergeOnNumericConflict }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.matching.blockAutoMergeOnTypeConflict) }}
  block_auto_merge_on_type_conflict: {{ $ctx.Values.matching.blockAutoMergeOnTypeConflict }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.matching.blockAutoMergeOnYearConflict) }}
  block_auto_merge_on_year_conflict: {{ $ctx.Values.matching.blockAutoMergeOnYearConflict }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.matching.candidateLimit) }}
  candidate_limit: {{ $ctx.Values.matching.candidateLimit }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.matching.high) }}
  high: {{ $ctx.Values.matching.high }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.matching.low) }}
  low: {{ $ctx.Values.matching.low }}
  {{- end }}
  {{- with $ctx.Values.matching.model }}
  model: {{ . | quote }}
  {{- end }}
{{- end }}
{{- if eq $service "sync" }}
{{- if not (kindIs "invalid" $ctx.Values.reconcileIntervalSecs) }}
reconcile_interval_secs: {{ $ctx.Values.reconcileIntervalSecs }}
{{- end }}
{{- end }}
{{- if eq $service "render" }}
render:
  {{- if not (kindIs "invalid" $ctx.Values.render.challengeWaitMs) }}
  challenge_wait_ms: {{ $ctx.Values.render.challengeWaitMs }}
  {{- end }}
  {{- with $ctx.Values.render.chromePath }}
  chrome_path: {{ . | quote }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.render.defaultWaitMs) }}
  default_wait_ms: {{ $ctx.Values.render.defaultWaitMs }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.render.headless) }}
  headless: {{ $ctx.Values.render.headless }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.render.navTimeoutMs) }}
  nav_timeout_ms: {{ $ctx.Values.render.navTimeoutMs }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.render.noSandbox) }}
  no_sandbox: {{ $ctx.Values.render.noSandbox }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.render.sessionTtlSecs) }}
  session_ttl_secs: {{ $ctx.Values.render.sessionTtlSecs }}
  {{- end }}
  {{- with $ctx.Values.render.userAgent }}
  user_agent: {{ . | quote }}
  {{- end }}
{{- end }}
{{- if or (eq $service "api") (eq $service "challengeSolver") (eq $service "controlPlane") (eq $service "notifier") (eq $service "privacy") (eq $service "render") (eq $service "sync") (eq $service "worker") }}
security:
  cors:
    {{- if not (kindIs "invalid" $ctx.Values.security.cors.allowCredentials) }}
    allow_credentials: {{ $ctx.Values.security.cors.allowCredentials }}
    {{- end }}
    {{- with $ctx.Values.security.cors.allowedOrigins }}
    allowed_origins:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- if not (kindIs "invalid" $ctx.Values.security.cors.maxAgeSecs) }}
    max_age_secs: {{ $ctx.Values.security.cors.maxAgeSecs }}
    {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.security.exposeApiDocs) }}
  expose_api_docs: {{ $ctx.Values.security.exposeApiDocs }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.security.hsts) }}
  hsts: {{ $ctx.Values.security.hsts }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.security.hstsMaxAgeSecs) }}
  hsts_max_age_secs: {{ $ctx.Values.security.hstsMaxAgeSecs }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.security.maxBodyBytes) }}
  max_body_bytes: {{ $ctx.Values.security.maxBodyBytes }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.security.requestTimeoutSecs) }}
  request_timeout_secs: {{ $ctx.Values.security.requestTimeoutSecs }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.security.securityHeaders) }}
  security_headers: {{ $ctx.Values.security.securityHeaders }}
  {{- end }}
  {{- if not (kindIs "invalid" $ctx.Values.security.trustRequestId) }}
  trust_request_id: {{ $ctx.Values.security.trustRequestId }}
  {{- end }}
{{- end }}
{{- if has $service (list "api" "privacy") }}
privacy:
  {{- include "tankovault.privacy.config" $ctx | nindent 2 }}
{{- end }}
{{- end -}}

{{/*
The settings `api` and `privacy` must agree on — the blob store and the current key — as one YAML
map: `blob` (keyed like `.Values.privacy.blob`) and `keysCurrent`.

Each service's own `config` block outranks everything the chart derives, so an override written
under only one of them would otherwise point that service at storage or a key the other never
uses: exports `privacy` writes that `api` cannot open. An override of one of these keys under
either service is therefore folded into this map, and so reaches both documents;
`tankovault.validateValues` refuses the two services overriding the same key differently.

`blob.backend` and `blob.root` are not folded: they also decide which volume is mounted where,
which Secret keys are projected and whether `privacy` gets internet egress, all of which read
`.Values.privacy.*`. `tankovault.validateValues` refuses overriding either of them per service.

Args: ctx (root).
*/}}
{{- define "tankovault.privacy.shared" -}}
{{- $privacy := .Values.privacy -}}
{{- $blob := deepCopy $privacy.blob -}}
{{- $s3 := $blob.s3 | default dict -}}
{{- $keysCurrent := $privacy.keys.current -}}
{{- range $service := list "api" "privacy" -}}
{{- $override := dig "config" "privacy" dict (index $.Values.services $service | default dict) -}}
{{- $blobOverride := (kindIs "map" $override.blob) | ternary $override.blob dict -}}
{{- if hasKey $blobOverride "fanout" }}{{ $_ := set $blob "fanout" $blobOverride.fanout }}{{ end -}}
{{- $s3Override := (kindIs "map" $blobOverride.s3) | ternary $blobOverride.s3 dict -}}
{{- range $key, $camel := dict "bucket" "bucket" "endpoint" "endpoint" "path_style" "pathStyle" "prefix" "prefix" "region" "region" -}}
{{- if hasKey $s3Override $key -}}
{{- $_ := set $s3 $camel (index $s3Override $key) -}}
{{- end -}}
{{- end -}}
{{- $keysOverride := (kindIs "map" $override.keys) | ternary $override.keys dict -}}
{{- if hasKey $keysOverride "current" }}{{ $keysCurrent = $keysOverride.current }}{{ end -}}
{{- end -}}
{{- $_ := set $blob "s3" $s3 -}}
{{- toYaml (dict "blob" $blob "keysCurrent" $keysCurrent) -}}
{{- end -}}

{{/*
The `[privacy]` block, identical in the `api` and `privacy` documents.

Upstream has `api` read the same block the `privacy` service does and ignore what it has no use
for, and requires the two to agree on the blob store and the key ring — `privacy` writes what
`api` streams — so the chart renders both from this one define. The secrets (the key ring's keys,
the S3 credentials, the ledger and ticket keys) are not here: they travel the secrets directory.

Every tunable is a `null`-means-unset value; only what is set is written, so the image's own
default applies otherwise. Integers arrive from YAML as floats and are written back as integers.

Args: ctx (root).
*/}}
{{- define "tankovault.privacy.config" -}}
{{- $privacy := .Values.privacy -}}
{{- $shared := include "tankovault.privacy.shared" . | fromYaml -}}
{{- $out := dict -}}
{{- /* section (config) -> camelCase value -> snake_case key, for the plain tunables. */ -}}
{{- $sections := dict
      "archive" (dict "compressionLevel" "compression_level" "compressionMemory" "compression_memory" "encoding" "encoding" "parallelEntries" "parallel_entries" "prefix" "prefix" "volumeMaxBytes" "volume_max_bytes")
      "host" (dict "backupRetentionDays" "backup_retention_days" "eraseBatchRows" "erase_batch_rows" "eraseLockTimeoutMs" "erase_lock_timeout_ms" "ledgerRetentionDays" "ledger_retention_days" "maxAttempts" "max_attempts" "partBytes" "part_bytes" "partRows" "part_rows" "restrictionLiftNoticeDays" "restriction_lift_notice_days" "ticketTtlSecs" "ticket_ttl_secs" "upkeepIntervalSecs" "upkeep_interval_secs")
      "profile" (dict "classes" "classes" "concurrency" "concurrency" "lease" "lease" "maxTaskCost" "max_task_cost")
      "store" (dict "maxDefer" "max_defer" "maxInFlightPerJob" "max_in_flight_per_job" "retryAfterMax" "retry_after_max" "retryBase" "retry_base" "retryMax" "retry_max")
      "sweeper" (dict "batch" "batch" "claimLease" "claim_lease" "drain" "drain" "interval" "interval" "jobRetention" "job_retention" "orphanGrace" "orphan_grace" "tempGrace" "temp_grace")
      "terms" (dict "maxDownloads" "max_downloads" "ttl" "ttl")
      "worker" (dict "blobSweepDelay" "blob_sweep_delay" "blobSweepTimeout" "blob_sweep_timeout" "heavyClass" "heavy_class" "heavyCost" "heavy_cost" "lightClass" "light_class" "pollMax" "poll_max" "pollMin" "poll_min" "reapInterval" "reap_interval" "settleTimeout" "settle_timeout" "shutdownGrace" "shutdown_grace") -}}
{{- range $section, $fields := $sections -}}
{{- $values := index $privacy $section | default dict -}}
{{- $table := dict -}}
{{- range $camel, $snake := $fields -}}
{{- $value := index $values $camel -}}
{{- if not (kindIs "invalid" $value) -}}
{{- if kindIs "float64" $value }}{{ $value = int64 $value }}{{ end -}}
{{- $_ := set $table $snake $value -}}
{{- end -}}
{{- end -}}
{{- if $table }}{{ $_ := set $out $section $table }}{{ end -}}
{{- end -}}
{{- /*
  The blob store. The S3 settings are written whenever they are set, not only under
  `backend = "s3"`: the image reads them only for that backend, and writing them regardless keeps a
  switch of the backend a one-value change rather than a value that silently waits for another.
*/ -}}
{{- $blob := $shared.blob -}}
{{- $blobOut := dict "backend" $blob.backend -}}
{{- if and (ne $blob.backend "s3") $blob.root }}{{ $_ := set $blobOut "root" $blob.root }}{{ end -}}
{{- if not (kindIs "invalid" $blob.fanout) }}{{ $_ := set $blobOut "fanout" $blob.fanout }}{{ end -}}
{{- $s3 := dict -}}
{{- range $camel, $snake := dict "bucket" "bucket" "endpoint" "endpoint" "prefix" "prefix" "region" "region" -}}
{{- with index $blob.s3 $camel }}{{ $_ := set $s3 $snake (toString .) }}{{ end -}}
{{- end -}}
{{- if not (kindIs "invalid" $blob.s3.pathStyle) }}{{ $_ := set $s3 "path_style" $blob.s3.pathStyle }}{{ end -}}
{{- if $s3 }}{{ $_ := set $blobOut "s3" $s3 }}{{ end -}}
{{- $_ := set $out "blob" $blobOut -}}
{{- $_ := set $out "keys" (dict "current" (toString $shared.keysCurrent)) -}}
{{- toYaml $out -}}
{{- end -}}

{{/*
The `[statement_timeouts]` block, or empty when every timeout is left null.

Only `api` reads it: `api.json` is the sole contract declaring these keys. Each field is
`[integer, 'null']` and `0` is a meaningful value on the wire — "remove the ceiling" — so a plain
`with` guard would drop a deliberate `0` along with an unset one; `kindIs "invalid"` tells the two
apart.

Args: ctx (root).
*/}}
{{- define "tankovault.statementTimeouts.config" -}}
{{- $timeouts := .Values.statementTimeouts -}}
{{- if not (kindIs "invalid" $timeouts.adminMaxConnections) }}
admin_max_connections: {{ $timeouts.adminMaxConnections }}
{{- end }}
{{- if not (kindIs "invalid" $timeouts.adminSecs) }}
admin_secs: {{ $timeouts.adminSecs }}
{{- end }}
{{- if not (kindIs "invalid" $timeouts.interactiveSecs) }}
interactive_secs: {{ $timeouts.interactiveSecs }}
{{- end }}
{{- end -}}

{{/*
The `[scheduler]` block, or empty when every key is left null.

Only `control-plane` reads it, for the same reason as `statementTimeouts` above: these are the
keys `control-plane.json` declares and no other document does.

Args: ctx (root).
*/}}
{{- define "tankovault.scheduler.config" -}}
{{- $scheduler := .Values.scheduler -}}
{{- if not (kindIs "invalid" $scheduler.failureBackoffMaxSecs) }}
failure_backoff_max_secs: {{ $scheduler.failureBackoffMaxSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.fastIntervalSecs) }}
fast_interval_secs: {{ $scheduler.fastIntervalSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.fullIntervalSecs) }}
full_interval_secs: {{ $scheduler.fullIntervalSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.mergeSweepIntervalSecs) }}
merge_sweep_interval_secs: {{ $scheduler.mergeSweepIntervalSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.mergeSweepMaxAutoMerges) }}
merge_sweep_max_auto_merges: {{ $scheduler.mergeSweepMaxAutoMerges }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.mergeSweepPairs) }}
merge_sweep_pairs: {{ $scheduler.mergeSweepPairs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.mergeSweepRecheck) }}
merge_sweep_recheck: {{ $scheduler.mergeSweepRecheck }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.mergeSweepRequeue) }}
merge_sweep_requeue: {{ $scheduler.mergeSweepRequeue }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.mergeSweepRotationIntervalSecs) }}
merge_sweep_rotation_interval_secs: {{ $scheduler.mergeSweepRotationIntervalSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.reconcileIntervalSecs) }}
reconcile_interval_secs: {{ $scheduler.reconcileIntervalSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.recsysBatch) }}
recsys_batch: {{ $scheduler.recsysBatch }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.recsysFullIntervalSecs) }}
recsys_full_interval_secs: {{ $scheduler.recsysFullIntervalSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.recsysIncrementalIntervalSecs) }}
recsys_incremental_interval_secs: {{ $scheduler.recsysIncrementalIntervalSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.recsysIncrementalMax) }}
recsys_incremental_max: {{ $scheduler.recsysIncrementalMax }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.runStaleAfterSecs) }}
run_stale_after_secs: {{ $scheduler.runStaleAfterSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.chapterRollupVerifyIntervalSecs) }}
chapter_rollup_verify_interval_secs: {{ $scheduler.chapterRollupVerifyIntervalSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.scanHistoryPruneIntervalSecs) }}
scan_history_prune_interval_secs: {{ $scheduler.scanHistoryPruneIntervalSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.scanHistoryRetentionDays) }}
scan_history_retention_days: {{ $scheduler.scanHistoryRetentionDays }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.seriesBrowseVerifyIntervalSecs) }}
series_browse_verify_interval_secs: {{ $scheduler.seriesBrowseVerifyIntervalSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.unreadReconcileIntervalSecs) }}
unread_reconcile_interval_secs: {{ $scheduler.unreadReconcileIntervalSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.unreadUnlockIntervalSecs) }}
unread_unlock_interval_secs: {{ $scheduler.unreadUnlockIntervalSecs }}
{{- end }}
{{- if not (kindIs "invalid" $scheduler.watchlistImportResolveIntervalSecs) }}
watchlist_import_resolve_interval_secs: {{ $scheduler.watchlistImportResolveIntervalSecs }}
{{- end }}
{{- end -}}

{{/*
Whether Sentry is switched on. Emits "true" or "".

The one predicate the `[telemetry.sentry]` block, the DSN's entry in the chart-managed Secret,
its per-pod projection and the validator all read, so those four can never disagree about
whether this release reports anywhere. Written defensively at both levels: a values file that
empties the block outright (`telemetry: ~`) means "nothing set", not a nil-pointer trace.

Args: ctx (root).
*/}}
{{- define "tankovault.sentry.enabled" -}}
{{- if ((.Values.telemetry | default dict).sentry | default dict).enabled -}}true{{- end -}}
{{- end -}}

{{/*
The `[telemetry.sentry]` block, or empty while Sentry is off.

One block, identical on every service, because a trace is only worth having across the whole
tier: the id is carried on every HTTP hop this chart wires and on every NATS message the broker
delivers, so a service left unconfigured is the one that ends the trace. Per-service divergence
is still reachable — `.Values.services.<name>.config` outranks this layer — it is simply not
what the values surface leads with.

Emitted only when it is switched on, for the reason `derivedConfig` gives above: writing the
block unconditionally would put an `enabled = false` over the same key set by hand in the raw
TOML tree, and off is what the service already defaults to.

The DSN is deliberately absent. It is a credential, so it arrives as `telemetry__sentry__dsn` in
TANKOVAULT_SECRETS_DIR — see `tankovault.secretData` — and never through a ConfigMap, which is
readable by anything that can read the namespace.

The three tag keys are omitted when empty rather than written blank, because for each of them
the service's own default is a value this chart cannot compute: the environment follows
`TANKOVAULT_PROFILE`, the release is the version the binary was built from, and an unset server
name is what keeps a replica's hostname out of every event. The rest are written through as they
stand, defaults included, because those defaults are stable settings an operator reads back out
of the rendered ConfigMap rather than facts about a release this chart does not ship.

The bootstrap Jobs get none of it: `bootstrap`'s contract declares no `telemetry` key at all,
and a step that runs for seconds and exits has nothing a reporter would outlive.

Args: ctx (root).
*/}}
{{- define "tankovault.sentry.config" -}}
{{- $sentry := (.Values.telemetry | default dict).sentry | default dict -}}
{{- if include "tankovault.sentry.enabled" . -}}
{{- $out := dict
      "enabled" true
      "sample_rate" $sentry.sampleRate
      "traces_sample_rate" $sentry.tracesSampleRate
      "capture_level" $sentry.captureLevel
      "breadcrumb_level" $sentry.breadcrumbLevel
      "max_breadcrumbs" $sentry.maxBreadcrumbs
      "attach_stacktraces" $sentry.attachStacktraces
      "send_default_pii" $sentry.sendDefaultPii
      "http_transactions" $sentry.httpTransactions
      "span_attributes" $sentry.spanAttributes
      "shutdown_timeout_secs" $sentry.shutdownTimeoutSecs
      "debug" $sentry.debug -}}
{{- with $sentry.environment }}{{- $_ := set $out "environment" . }}{{- end -}}
{{- with $sentry.release }}{{- $_ := set $out "release" . }}{{- end -}}
{{- with $sentry.serverName }}{{- $_ := set $out "server_name" . }}{{- end -}}
{{- toYaml $out -}}
{{- end -}}
{{- end -}}

{{/*
The `[branding]` block for one service, or empty for a service that reads none of it — which is
also every service on a deployment that kept the shipped identity, since every field of it
defaults upstream.

Three services read this block and each gets only the half it reads. `api` serves the
reader-facing subset unauthenticated at `GET /v1/branding` — the SPA's rail, footer and document
title are built from that response, so the client needs the API and not the values — and stamps
the name into transactional email, the WebAuthn prompt and the TOTP issuer. `frontend` reads the
name and the tagline alone, to rewrite the served app shell's `<title>` and description so a tab
and a link unfurl are named before the WASM bundle boots. `worker` reads the crawler user-agent
and nothing else. Emitting the whole block on all eight would give five services a key they never
open and the other two most of one.

An empty value is omitted rather than written through, because the two are not the same thing
here: an absent key takes the shipped default, an emitted `""` is a wordmark that draws blank.
That is also why the operator-facing values are empty strings rather than the upstream defaults
restated — a default restated here is a value this chart would have to keep in step with a
release it does not ship.

Args: ctx (root), service.
*/}}
{{- define "tankovault.branding.config" -}}
{{- /*
Read through `default dict` at each level, so a values file that empties one of the sub-blocks
outright (`wordmark: ~`) renders as "nothing set" rather than as a nil-pointer trace.
*/ -}}
{{- $branding := .ctx.Values.branding | default dict -}}
{{- $wordmarkValues := $branding.wordmark | default dict -}}
{{- $copyrightValues := $branding.copyright | default dict -}}
{{- $licenceValues := $branding.licence | default dict -}}
{{- $out := dict -}}
{{- if eq .service "worker" -}}
{{- with $branding.botUserAgent }}{{- $_ := set $out "bot_user_agent" . }}{{- end -}}
{{- else if or (eq .service "api") (eq .service "frontend") -}}
{{- with $branding.name }}{{- $_ := set $out "name" . }}{{- end -}}
{{- with $branding.tagline }}{{- $_ := set $out "tagline" . }}{{- end -}}
{{- if eq .service "api" -}}
{{- with $branding.projectUrl }}{{- $_ := set $out "project_url" . }}{{- end -}}
{{- with $branding.releasesUrl }}{{- $_ := set $out "releases_url" . }}{{- end -}}
{{- $wordmark := dict -}}
{{- with $wordmarkValues.lead }}{{- $_ := set $wordmark "lead" . }}{{- end -}}
{{- with $wordmarkValues.accent }}{{- $_ := set $wordmark "accent" . }}{{- end -}}
{{- if $wordmark }}{{- $_ := set $out "wordmark" $wordmark }}{{- end -}}
{{- $copyright := dict -}}
{{- with $copyrightValues.holder }}{{- $_ := set $copyright "holder" . }}{{- end -}}
{{- with $copyrightValues.year }}{{- $_ := set $copyright "year" (toString .) }}{{- end -}}
{{- with $copyrightValues.notice }}{{- $_ := set $copyright "notice" . }}{{- end -}}
{{- if $copyright }}{{- $_ := set $out "copyright" $copyright }}{{- end -}}
{{- $licence := dict -}}
{{- with $licenceValues.name }}{{- $_ := set $licence "name" . }}{{- end -}}
{{- with $licenceValues.url }}{{- $_ := set $licence "url" . }}{{- end -}}
{{- if $licence }}{{- $_ := set $out "licence" $licence }}{{- end -}}
{{- end -}}
{{- end -}}
{{- if $out -}}
{{- toYaml $out -}}
{{- end -}}
{{- end -}}

{{/*
The `[internal]` block for one service, or empty for a service that reads none of it.

Every service but the `frontend` gets one, including `notifier`: it serves no privileged route
and calls no peer, but under `mtls` it presents the same client certificate to the broker, which
is enough of a reason to configure it.

What lands here is only the half that is not a credential. Under `token` that is the identity
mode and the service's own caller name — the tokens themselves arrive as files in
`TANKOVAULT_SECRETS_DIR`, one per peer, and never touch this ConfigMap. Under `mtls` it is the
mode, the three file paths, the caller name where there is one, and one `san` per accepted
caller; there is no secret material in `mtls` beyond the private key cert-manager writes.

The two shapes are mutually exclusive on purpose. A peer entry carrying the credential of the
inactive mode — a token under `mtls`, a SAN under `token` — is refused at boot rather than
ignored, so the template emits one or the other and never both.

Args: ctx (root), service.
*/}}
{{- define "tankovault.internalConfig" -}}
{{- $ctx := .ctx -}}
{{- $service := .service -}}
{{- $spec := include "tankovault.spec" $service | fromYaml -}}
{{- if $spec.internalIdentity -}}
{{- $internal := $ctx.Values.internal -}}
{{- $mtls := eq $internal.identity "mtls" -}}
{{- $peers := include "tankovault.internalPeers" (dict "ctx" $ctx "service" $service) | fromYaml -}}
identity: {{ $internal.identity | quote }}
{{- if $mtls }}
{{- $tls := $internal.tls }}
{{- $certDir := trimSuffix "/" $tls.certDir }}
{{- /*
  The bundle sits in the keypair's own directory when it is the keypair Secret's `ca.crt`, and in
  a directory of its own when it is a separate object — one volume cannot carry two.
*/}}
{{- $caDir := ternary $certDir (trimSuffix "/" $tls.caDir) (eq $tls.ca.source "certificateSecret") }}
tls:
  cert: {{ printf "%s/tls.crt" $certDir | quote }}
  key: {{ printf "%s/tls.key" $certDir | quote }}
  ca: {{ printf "%s/%s" $caDir $tls.ca.key | quote }}
  {{- /*
    Only for a service that actually serves the mTLS listener. `api` and `notifier` hold a
    certificate to present elsewhere and never bind a probe listener, so the key would sit in
    their configuration doing nothing. See `tankovault.servesInternalTls`.
  */}}
  {{- if include "tankovault.servesInternalTls" (dict "ctx" $ctx "service" $service) }}
  probe_listen: {{ include "tankovault.probeListen" $ctx | quote }}
  {{- end }}
{{- end }}
{{- with $spec.internalCaller }}
caller:
  name: {{ . | quote }}
{{- end }}
{{- if and $mtls $peers }}
peers:
  {{- range $peer, $peerService := $peers }}
  {{ $peer }}:
    san: {{ include "tankovault.internalSan" (dict "ctx" $ctx "service" $peerService) | quote }}
  {{- end }}
{{- end }}
{{- end -}}
{{- end -}}

{{/*
The `[legal]` block, or empty when the operator has set nothing under `legal`.

Only `api` gets it: `api` is the one service that reads it, serving the index unauthenticated at
`GET /v1/legal` and each document at `GET /v1/legal/{slug}` — the frontend's footer is built from
that index, so it needs the API, not the files. Emitting the block on the other seven would give
them a configuration key they never read and a file they never open.

Every document field reaches the document as written except `body`, which is the one field left
out here. A body is the text itself, and in `config.toml` it would feed the pod's
`checksum/config` annotation, so correcting a policy would roll the API tier. It travels as a file
in the secrets directory instead — see `tankovault.legal.items` — which the loader merges back
into the same document by key path. A document carrying `url` is a link to something hosted
elsewhere and has no body to move.
*/}}
{{- define "tankovault.legal.config" -}}
{{- $ctx := . -}}
{{- $legal := dict -}}
{{- with $ctx.Values.legal.defaultLocale -}}
{{- $_ := set $legal "default_locale" . -}}
{{- end -}}
{{- $documents := dict -}}
{{- range $slug, $doc := ($ctx.Values.legal.documents | default dict) -}}
{{- $_ := set $documents $slug (omit ($doc | default dict) "body") -}}
{{- end -}}
{{- if $documents -}}
{{- $_ := set $legal "documents" $documents -}}
{{- end -}}
{{- if $legal -}}
{{- toYaml $legal -}}
{{- end -}}
{{- end -}}

{{/*
The inline document bodies, as ConfigMap `data` keyed `<slug>.<locale>.md`. Empty when no
published document carries a `body`, in which case no ConfigMap is created and nothing is
projected.
*/}}
{{- define "tankovault.legal.files" -}}
{{- range $slug, $doc := (.Values.legal.documents | default dict) -}}
{{- range $locale, $body := (($doc | default dict).body | default dict) }}
{{ printf "%s.%s.md" $slug $locale }}: |
  {{- $body | nindent 2 }}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
The projection items that place each body in the secrets directory, as a YAML list of
`key`/`path` pairs over the ConfigMap `tankovault.legal.files` writes.

The path is the configuration path `legal.documents.<slug>.body.<locale>` spelt the way the loader
reads a file name — `__` for each level — so the file supplies exactly the key the operator wrote
under `body`. That is the loader's secrets-directory layer, which the chart already mounts on the
API for its credentials; a ConfigMap source in the same projection lands beside them. The texts
are not secret, but this is the one layer that reads a value out of a file without an environment
variable naming it, and the kubelet refreshes a projected ConfigMap in place, so an edited policy
is picked up without a restart. A new locale or a new document is a new file, which the loader
only watches from the next start.
*/}}
{{- define "tankovault.legal.items" -}}
{{- range $slug, $doc := (.Values.legal.documents | default dict) -}}
{{- range $locale, $_body := (($doc | default dict).body | default dict) }}
- key: {{ printf "%s.%s.md" $slug $locale }}
  path: {{ printf "legal__documents__%s__body__%s" $slug $locale }}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
The complete TOML document for one service.

Rendered as a single file rather than as several fragments merged by the service at runtime.
The service does support a directory of `*.toml` fragments, but relying on that would put the
precedence of a global value against a per-service one in a merge implementation this chart
does not own. Merging here, with `mergeOverwrite`, makes the result auditable in
`kubectl get configmap -o yaml` and identical to what the chart's tests assert.

Precedence, lowest to highest: `.Values.config`, chart-derived wiring,
`.Values.services.<name>.config`.
*/}}
{{- define "tankovault.configToml" -}}
{{- $ctx := .ctx -}}
{{- $service := .service -}}
{{- $derived := include "tankovault.derivedConfig" (dict "ctx" $ctx "service" $service) | fromYaml -}}
{{- $derived = include "tankovault.pruneEmpty" $derived | fromYaml -}}
{{- $svc := (index $ctx.Values.services $service) | default dict -}}
{{- include "tankovault.tomlMerged" (dict "maps" (list $ctx.Values.config $derived $svc.config)) | trim }}
{{- with $ctx.Values.configExtraToml }}

{{ . | trim }}
{{- end }}
{{- end -}}

{{/*
Process-level environment. Deliberately tiny.

`docs/CONFIGURATION.md` §7: a key supplied by both the environment and a file **fails the
boot**, naming the key and both sources. Keeping configuration entirely in files means that
collision is structurally impossible, and it is also what makes reload work — an environment
variable cannot be rotated under a running process. Only the keys that are read before the
layered configuration exists are passed this way; none of them can be file-sourced.

`TANKOVAULT_SECRETS_DIR` is emitted only for a pod that actually mounts the secrets volume.
The directory it names is not optional to the service: a configured secrets directory that
cannot be read is a boot failure naming the path, not an empty layer. A pod projects only its
own `secretKeys`, and `frontend` has none — so pointing it at a directory no volume provides
crash-loops it on `which could not be read: No such file or directory`.

Args: ctx (root), secrets (truthy when the pod mounts the secrets volume).
*/}}
{{- define "tankovault.env" -}}
- name: TANKOVAULT_PROFILE
  value: {{ .ctx.Values.profile | quote }}
- name: TANKOVAULT_CONFIG
  value: {{ .ctx.Values.configReload.configDir | quote }}
{{- if .secrets }}
- name: TANKOVAULT_SECRETS_DIR
  value: {{ .ctx.Values.configReload.secretsDir | quote }}
{{- end }}
{{- end -}}

{{/*
The config and secrets volumes.

The config volume is a plain ConfigMap volume and the secrets volume is a `projected` one, so
the kubelet keeps both up to date in place. Neither may ever be mounted with `subPath`: a
subPath mount is resolved once at container start and never receives updates, which would
silently turn every configuration change back into "restart the pod to pick it up".
*/}}
{{/*
Whether one service's pod carries a secrets volume at all — the single predicate the volume,
its mount and `TANKOVAULT_SECRETS_DIR` all read, so the three can never disagree. Empty when
the service projects no keys; `frontend` is the case that exists today.

Args: ctx (root), service.
*/}}
{{- define "tankovault.hasSecrets" -}}
{{- include "tankovault.secretSources" (dict "ctx" .ctx "service" .service) | trim -}}
{{- end -}}

{{/*
Whether one service's pod carries the internal mTLS material. Emits "true" or "".

The certificate and the trust bundle travel together — a service that presents one but cannot
verify its peer's is not a working half-configuration — so the volume, both mounts and the three
`internal.tls.*` paths all read this one predicate.

Args: ctx (root), service.
*/}}
{{- define "tankovault.hasInternalTls" -}}
{{- $spec := include "tankovault.spec" .service | fromYaml -}}
{{- if and $spec.internalIdentity (eq .ctx.Values.internal.identity "mtls") -}}true{{- end -}}
{{- end -}}

{{/*
Whether one service *serves* mutual TLS on its own listener — as opposed to merely holding a
certificate to present elsewhere. Emits "true" or "".

The distinction is the whole reason the probes need a second port. A service that accepts
privileged callers verifies a client certificate on every connection to its request port, and an
orchestrator probe presents none: the plain `GET /health` is answered with a TLS alert
(`malformed HTTP response "\x15\x03\x03…"`) and the kubelet restarts a replica that is perfectly
healthy. `api` holds a certificate but serves its port to the frontend as ordinary public traffic,
and `notifier` presents one only to the broker, so neither changes anything about its probes.

`internalPeers` is that predicate exactly: it is the list of callers a service accepts, and it is
non-empty on precisely the five services upstream hands a plaintext probe router to.

Args: ctx (root), service.
*/}}
{{- define "tankovault.servesInternalTls" -}}
{{- $spec := include "tankovault.spec" .service | fromYaml -}}
{{- if and $spec.internalPeers (eq .ctx.Values.internal.identity "mtls") -}}true{{- end -}}
{{- end -}}

{{/*
The plaintext address `/health` and `/ready` are served on beside an mTLS listener.

`0.0.0.0` rather than the pod IP for the same reason every other listener in this chart binds the
wildcard: the address is assigned after the container starts, and the kubelet probes whatever it
was given.

Args: ctx (root).
*/}}
{{- define "tankovault.probeListen" -}}
{{- printf "0.0.0.0:%v" .Values.internal.tls.probePort -}}
{{- end -}}

{{- define "tankovault.volumes" -}}
{{- $ctx := .ctx -}}
{{- $service := .service -}}
- name: config
  configMap:
    name: {{ include "tankovault.fullname" (dict "ctx" $ctx "service" $service) }}-config
{{- $sources := include "tankovault.hasSecrets" (dict "ctx" $ctx "service" $service) }}
{{- if $sources }}
- name: secrets
  projected:
    defaultMode: 0400
    sources:
      {{- $sources | nindent 6 }}
{{- end }}
{{- if include "tankovault.hasInternalTls" (dict "ctx" $ctx "service" $service) }}
{{- $tls := $ctx.Values.internal.tls }}
{{- /*
  Never folded into the `secrets` projection: the keypair and the bundle are written by their own
  controllers rather than by this chart, and mounting them separately is what lets the kubelet
  refresh either one in place. No `checksum/` annotation names them for the same reason — the
  services re-read the files every 30s and swap the credential without dropping a connection, so
  a rotation is not a rollout.

  The CA gets a volume only when it is an object of its own. Read from the keypair Secret's own
  `ca.crt` it is already mounted, and a second volume over the same Secret would be a second
  thing to keep in step for no gain.
*/}}
- name: internal-tls
  secret:
    secretName: {{ include "tankovault.internalTlsSecret" (dict "ctx" $ctx "service" $service) }}
    defaultMode: 0400
{{- if ne $tls.ca.source "certificateSecret" }}
- name: internal-ca
  {{- if eq $tls.ca.source "secret" }}
  secret:
    secretName: {{ $tls.ca.name }}
    defaultMode: 0400
  {{- else }}
  configMap:
    name: {{ $tls.ca.name }}
  {{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{- define "tankovault.volumeMounts" -}}
{{- $ctx := .ctx -}}
{{- $service := .service -}}
- name: config
  mountPath: {{ $ctx.Values.configReload.configDir | quote }}
  readOnly: true
{{- if include "tankovault.hasSecrets" (dict "ctx" $ctx "service" $service) }}
- name: secrets
  mountPath: {{ $ctx.Values.configReload.secretsDir | quote }}
  readOnly: true
{{- end }}
{{- if include "tankovault.hasInternalTls" (dict "ctx" $ctx "service" $service) }}
- name: internal-tls
  mountPath: {{ $ctx.Values.internal.tls.certDir | quote }}
  readOnly: true
{{- if ne $ctx.Values.internal.tls.ca.source "certificateSecret" }}
- name: internal-ca
  mountPath: {{ $ctx.Values.internal.tls.caDir | quote }}
  readOnly: true
{{- end }}
{{- end }}
{{- end -}}

{{/*
The `[database]` pool settings, or empty when both are left null.

Shared by `derivedConfig` and `tankovault.bootstrapConfigToml`: every document that opens a pool
declares these two keys, `bootstrap` included, and one define keeps the two renderings identical.

Args: ctx (root).
*/}}
{{- define "tankovault.database.config" -}}
{{- $database := .Values.database -}}
{{- if not (kindIs "invalid" $database.acquireTimeoutSecs) }}
acquire_timeout_secs: {{ $database.acquireTimeoutSecs }}
{{- end }}
{{- if not (kindIs "invalid" $database.maxConnections) }}
max_connections: {{ $database.maxConnections }}
{{- end }}
{{- end -}}

{{/*
A derived map with every null and every empty table removed, as YAML.

Each optional key in `derivedConfig` is emitted only when its value is set, so a table whose keys
are all unset renders as a bare header — `security:` with nothing under it — and parses as null.
Merged as it stands, that null would replace the operator's own `config.security` from the layer
below, and an empty map would leave a bare `[security]` header in the document. Pruning before the
merge makes an unset table mean "nothing to say", which is what it is.

Args: a map.
*/}}
{{- define "tankovault.pruneEmpty" -}}
{{- $out := dict -}}
{{- range $key, $value := . -}}
{{- if kindIs "map" $value -}}
{{- $pruned := include "tankovault.pruneEmpty" $value | fromYaml -}}
{{- if $pruned -}}
{{- $_ := set $out $key $pruned -}}
{{- end -}}
{{- else if not (kindIs "invalid" $value) -}}
{{- $_ := set $out $key $value -}}
{{- end -}}
{{- end -}}
{{- toYaml $out -}}
{{- end -}}

{{/*
`auth.session`, as a YAML map, or nothing when no `auth.session.*` value is set.

The image refuses an `[auth.session]` table that does not name all seven keys (tessera's `Policy`
has no per-field defaults), so a release that sets one gets the other six at the defaults the api
contract publishes for them. Unset entirely, the table is left out and the image applies the same
defaults itself.
*/}}
{{- define "tankovault.authSession" -}}
{{- $session := .Values.auth.session | default dict -}}
{{- $defaults := dict "access_ttl" "30m" "leeway" "30s" "idle" "30d" "absolute" "90d" "rotation_grace" "1m" "revocation_lag" "5s" "cache_cap" 1000000 -}}
{{- $values := dict "access_ttl" $session.accessTtl "leeway" $session.leeway "idle" $session.idle "absolute" $session.absolute "rotation_grace" $session.rotationGrace "revocation_lag" $session.revocationLag "cache_cap" $session.cacheCap -}}
{{- $set := false -}}
{{- range $key, $value := $values -}}
{{- if not (kindIs "invalid" $value) -}}{{- $set = true -}}{{- end -}}
{{- end -}}
{{- if $set -}}
{{- $out := dict -}}
{{- range $key, $default := $defaults -}}
{{- $value := get $values $key -}}
{{- $_ := set $out $key (ternary $default $value (kindIs "invalid" $value)) -}}
{{- end -}}
{{- toYaml $out -}}
{{- end -}}
{{- end -}}

{{/*
`auth.feed`, as a YAML map of the keys that are set. Every key is optional upstream.
*/}}
{{- define "tankovault.authFeed" -}}
{{- $feed := .Values.auth.feed | default dict -}}
{{- $out := dict -}}
{{- range $key, $value := dict "heartbeat" $feed.heartbeat "poll" $feed.poll "reconnect_delay" $feed.reconnectDelay -}}
{{- if not (kindIs "invalid" $value) -}}{{- $_ := set $out $key $value -}}{{- end -}}
{{- end -}}
{{- with $out }}{{ toYaml . }}{{ end -}}
{{- end -}}

{{/*
`auth.dpop`, as a YAML map, or nothing when no `auth.dpop.*` value is set.

Upstream the table is optional, but once present it must name `origin`. Unset, the image takes the
origin from `auth.webauthn_origin` and then `email.base_url`; the chart fills it in the same order
(the external URL is what it writes as `webauthn_origin`), so setting only a window keeps the
origin the release already uses. `tankovault.validateValues` refuses the case where there is none.
*/}}
{{- define "tankovault.authDpop" -}}
{{- $dpop := ternary .Values.auth.dpop dict (kindIs "map" .Values.auth.dpop) -}}
{{- if or (not (kindIs "invalid" $dpop.origin)) (not (kindIs "invalid" $dpop.iatWindow)) (not (kindIs "invalid" $dpop.nonceBucket)) -}}
{{- $out := dict -}}
{{- with include "tankovault.dpopOrigin" . }}{{- $_ := set $out "origin" . -}}{{- end -}}
{{- if not (kindIs "invalid" $dpop.iatWindow) }}{{- $_ := set $out "iat_window" $dpop.iatWindow -}}{{- end -}}
{{- if not (kindIs "invalid" $dpop.nonceBucket) }}{{- $_ := set $out "nonce_bucket" $dpop.nonceBucket -}}{{- end -}}
{{- toYaml $out -}}
{{- end -}}
{{- end -}}

{{- define "tankovault.dpopOrigin" -}}
{{- $dpop := ternary .Values.auth.dpop dict (kindIs "map" .Values.auth.dpop) -}}
{{- default (default ((.Values.email | default dict).baseUrl) (include "tankovault.externalUrl" .)) $dpop.origin -}}
{{- end -}}
