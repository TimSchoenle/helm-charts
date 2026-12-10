{{/*
The configuration this chart derives from its own first-class values, as the tree the image
reads.

Optional settings are guarded rather than written empty. To the loader an empty value is a
*supplied* value, so writing one would configure the setting blank rather than leaving the binary
on its compiled default — which is what an operator who set nothing meant. A string, list or map
is guarded by `with`; a number or a boolean by `kindIs "invalid"`, because `0` and `false` are
settings in their own right and `with` would drop them.

Two tables are written only behind a switch, because the table's mere presence is the setting:
`[metrics]` makes the server bind the scrape listener and `[requests]` makes it serve the HTTP
request API. Every key inside either has a default, so without `metrics.enabled` and
`requests.enabled` both listeners would always be on.

The credentials never appear here. The four `SecretString` keys, the blob stores' access keys and
the key ring go to the Secret under the file names `tabula.secretData` lists.
*/}}
{{- define "tabula.derivedConfig" -}}
archive:
  {{- if not (kindIs "invalid" .Values.archive.compressionLevel) }}
  compression_level: {{ .Values.archive.compressionLevel }}
  {{- end }}
  {{- if not (kindIs "invalid" .Values.archive.compressionMemory) }}
  compression_memory: {{ .Values.archive.compressionMemory }}
  {{- end }}
  {{- with .Values.archive.encoding }}
  encoding: {{ . | quote }}
  {{- end }}
  {{- with .Values.archive.format }}
  format: {{ . | quote }}
  {{- end }}
  {{- if not (kindIs "invalid" .Values.archive.parallelEntries) }}
  parallel_entries: {{ .Values.archive.parallelEntries }}
  {{- end }}
  prefix: {{ .Values.archive.prefix | quote }}
  volume_max_bytes: {{ .Values.archive.volumeMaxBytes }}
auth:
  {{- with .Values.auth.audience }}
  audience: {{ . | quote }}
  {{- end }}
  {{- with .Values.auth.bearerTokenPath }}
  bearer_token_path: {{ . | quote }}
  {{- end }}
  {{- with .Values.auth.caPath }}
  ca_path: {{ . | quote }}
  {{- end }}
  issuer: {{ .Values.auth.issuer | quote }}
  {{- with .Values.auth.jwksUri }}
  jwks_uri: {{ . | quote }}
  {{- end }}
  {{- with .Values.auth.timeout }}
  timeout: {{ . | quote }}
  {{- end }}
  {{- if not (kindIs "invalid" .Values.auth.tokenReview) }}
  token_review: {{ .Values.auth.tokenReview }}
  {{- end }}
{{- with (include "tabula.blobsConfig" . | fromYaml) }}
blobs:
  {{- toYaml . | nindent 2 }}
{{- end }}
engine:
  {{- with .Values.engine.gone }}
  gone: {{ . | quote }}
  {{- end }}
  {{- with .Values.engine.goneAfter }}
  gone_after: {{ . | quote }}
  {{- end }}
  profile:
    classes:
      {{- toYaml .Values.engine.profile.classes | nindent 6 }}
    concurrency: {{ .Values.engine.profile.concurrency }}
    lease: {{ .Values.engine.profile.lease | quote }}
    max_task_cost: {{ .Values.engine.profile.maxTaskCost }}
  {{- with .Values.engine.refresh }}
  refresh: {{ . | quote }}
  {{- end }}
  runtime:
    {{- with .Values.engine.runtime.blobSweepDelay }}
    blob_sweep_delay: {{ . | quote }}
    {{- end }}
    {{- with .Values.engine.runtime.blobSweepTimeout }}
    blob_sweep_timeout: {{ . | quote }}
    {{- end }}
    heavy_class: {{ .Values.engine.runtime.heavyClass | quote }}
    heavy_cost: {{ .Values.engine.runtime.heavyCost }}
    light_class: {{ .Values.engine.runtime.lightClass | quote }}
    {{- with .Values.engine.runtime.pollMax }}
    poll_max: {{ . | quote }}
    {{- end }}
    {{- with .Values.engine.runtime.pollMin }}
    poll_min: {{ . | quote }}
    {{- end }}
    {{- with .Values.engine.runtime.reapInterval }}
    reap_interval: {{ . | quote }}
    {{- end }}
    {{- with .Values.engine.runtime.settleTimeout }}
    settle_timeout: {{ . | quote }}
    {{- end }}
    {{- with .Values.engine.runtime.shutdownGrace }}
    shutdown_grace: {{ . | quote }}
    {{- end }}
{{- if or .Values.keys.current .Values.keys.dir }}
keys:
  {{- with .Values.keys.current }}
  current: {{ . | quote }}
  {{- end }}
  {{- with .Values.keys.dir }}
  dir: {{ . | quote }}
  {{- end }}
{{- end }}
{{- if not (kindIs "invalid" .Values.maxConnections) }}
max_connections: {{ .Values.maxConnections }}
{{- end }}
{{- if .Values.metrics.enabled }}
metrics:
  {{- with .Values.metrics.listen }}
  listen: {{ . | quote }}
  {{- end }}
{{- end }}
{{- if not (kindIs "invalid" .Values.migrate) }}
migrate: {{ .Values.migrate }}
{{- end }}
{{- if or .Values.placement.deliverable.stores .Values.placement.part.stores .Values.placement.regions .Values.placement.stores }}
placement:
  {{- if .Values.placement.deliverable.stores }}
  deliverable:
    {{- with .Values.placement.deliverable.stores }}
    stores:
      {{- toYaml . | nindent 6 }}
    {{- end }}
  {{- end }}
  {{- if .Values.placement.part.stores }}
  part:
    {{- with .Values.placement.part.stores }}
    stores:
      {{- toYaml . | nindent 6 }}
    {{- end }}
  {{- end }}
  {{- with .Values.placement.regions }}
  regions:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .Values.placement.stores }}
  stores:
    {{- toYaml . | nindent 4 }}
  {{- end }}
{{- end }}
{{- if .Values.requests.enabled }}
requests:
  {{- if or .Values.requests.delivery.channel .Values.requests.delivery.redirectTtl }}
  delivery:
    {{- with .Values.requests.delivery.channel }}
    channel: {{ . | quote }}
    {{- end }}
    {{- with .Values.requests.delivery.redirectTtl }}
    redirect_ttl: {{ . | quote }}
    {{- end }}
  {{- end }}
  {{- with .Values.requests.hosts }}
  hosts:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .Values.requests.listen }}
  listen: {{ . | quote }}
  {{- end }}
  {{- if not (kindIs "invalid" .Values.requests.maxAttempts) }}
  max_attempts: {{ .Values.requests.maxAttempts }}
  {{- end }}
  {{- with .Values.requests.singletonClass }}
  singleton_class: {{ . | quote }}
  {{- end }}
  {{- with .Values.requests.ticketTtl }}
  ticket_ttl: {{ . | quote }}
  {{- end }}
{{- end }}
{{- if or .Values.store.maxDefer (not (kindIs "invalid" .Values.store.maxInFlightPerJob)) .Values.store.retryAfterMax .Values.store.retryBase .Values.store.retryMax }}
store:
  {{- with .Values.store.maxDefer }}
  max_defer: {{ . | quote }}
  {{- end }}
  {{- if not (kindIs "invalid" .Values.store.maxInFlightPerJob) }}
  max_in_flight_per_job: {{ .Values.store.maxInFlightPerJob }}
  {{- end }}
  {{- with .Values.store.retryAfterMax }}
  retry_after_max: {{ . | quote }}
  {{- end }}
  {{- with .Values.store.retryBase }}
  retry_base: {{ . | quote }}
  {{- end }}
  {{- with .Values.store.retryMax }}
  retry_max: {{ . | quote }}
  {{- end }}
{{- end }}
sweeper:
  {{- if not (kindIs "invalid" .Values.sweeper.batch) }}
  batch: {{ .Values.sweeper.batch }}
  {{- end }}
  {{- with .Values.sweeper.claimLease }}
  claim_lease: {{ . | quote }}
  {{- end }}
  {{- with .Values.sweeper.drain }}
  drain: {{ . | quote }}
  {{- end }}
  interval: {{ .Values.sweeper.interval | quote }}
  {{- with .Values.sweeper.jobRetention }}
  job_retention: {{ . | quote }}
  {{- end }}
  orphan_grace: {{ .Values.sweeper.orphanGrace | quote }}
  {{- with .Values.sweeper.tempGrace }}
  temp_grace: {{ . | quote }}
  {{- end }}
{{- if or .Values.tasks.lease .Values.tasks.listen (not (kindIs "invalid" .Values.tasks.maxClaim)) (not (kindIs "invalid" .Values.tasks.maxPartBytes)) .Values.tasks.maxWait }}
tasks:
  {{- with .Values.tasks.lease }}
  lease: {{ . | quote }}
  {{- end }}
  {{- with .Values.tasks.listen }}
  listen: {{ . | quote }}
  {{- end }}
  {{- if not (kindIs "invalid" .Values.tasks.maxClaim) }}
  max_claim: {{ .Values.tasks.maxClaim }}
  {{- end }}
  {{- if not (kindIs "invalid" .Values.tasks.maxPartBytes) }}
  max_part_bytes: {{ .Values.tasks.maxPartBytes }}
  {{- end }}
  {{- with .Values.tasks.maxWait }}
  max_wait: {{ . | quote }}
  {{- end }}
{{- end }}
{{- if or .Values.telemetry.logFormat .Values.telemetry.logLevel }}
telemetry:
  {{- with .Values.telemetry.logFormat }}
  log_format: {{ . | quote }}
  {{- end }}
  {{- with .Values.telemetry.logLevel }}
  log_level: {{ . | quote }}
  {{- end }}
{{- end }}
terms:
  max_downloads: {{ .Values.terms.maxDownloads }}
  ttl: {{ .Values.terms.ttl | quote }}
{{- with .Values.workers }}
workers:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/*
The blob credential fields, by backend. These are the fields the contract marks `writeOnly`
inside `blobs`: a store's access keys, which must not reach a ConfigMap.
*/}}
{{- define "tabula.blobCredentialFields" -}}
s3:
  - access_key_id
  - secret_access_key
azure:
  - access_key
gcs:
  - service_account_key
{{- end -}}

{{/*
`blobs` as it goes into the configuration document: every store as written, minus its
credential fields, which `tabula.secretData` delivers as files instead.

`blobs` is `structured` in the contract, so the map as a whole has no secrets-directory file. Its
entries do, one per leaf: the loader merges `blobs__<id>__s3__secret_access_key` into
`blobs.<id>.s3.secret_access_key` exactly as it merges the document, which is the shape
`keys.keys.<id>` takes below and `tankovault`'s `privacy.kek.keys` takes already.
*/}}
{{- define "tabula.blobsConfig" -}}
{{- $fields := include "tabula.blobCredentialFields" . | fromYaml -}}
{{- $out := dict -}}
{{- range $id, $store := (.Values.blobs | default dict) -}}
{{- $copy := deepCopy ($store | default dict) -}}
{{- range $backend, $names := $fields -}}
{{- $section := get $copy $backend -}}
{{- if kindIs "map" $section -}}
{{- range $names -}}
{{- $_ := unset $section . -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $_ := set $out $id $copy -}}
{{- end -}}
{{- toYaml $out -}}
{{- end -}}

{{/*
The configuration that actually reaches the image: the derived tree with the operator's own
`config` tree merged over it, so `config` can both extend and override the values above.

Not included: `configExtraToml`, which is emitted verbatim and never parsed.
*/}}
{{- define "tabula.effectiveConfig" -}}
{{- $derived := include "tabula.derivedConfig" . | fromYaml -}}
{{- toYaml (mergeOverwrite $derived (deepCopy (.Values.config | default dict))) -}}
{{- end -}}

{{/*
The complete configuration document: the effective tree, then the verbatim escape hatch.
*/}}
{{- define "tabula.configToml" -}}
{{- $config := include "tabula.effectiveConfig" . | fromYaml -}}
{{- include "common.configToml" (dict "ctx" . "maps" (list $config)) -}}
{{- end -}}

{{/*
The credentials this chart manages, each keyed by the file name the loader reads it from: a
configuration path with `__` for nesting and no dots, because a `.` in the name is refused
rather than treated as a separator.

Every key is listed even when its value is empty. `common.fileConfig.secretData` drops the empty
ones from the chart's own Secret, and under `existingSecret` the full list is what the pod
projects, each item optional, because the chart cannot see inside a Secret it did not write.

Two maps contribute one file per entry rather than one file for the map, because the contract
types both `structured` and so gives the map itself no secrets-directory file: `keys.keys.<id>`
as `keys__keys__<id>`, and each blob store's access keys as `blobs__<id>__<backend>__<field>`.
The loader merges each file into the map at the path its name spells. Under `existingSecret` the
ids still come from `values.yaml`: list each key id with an empty value, and each credential field
of each store, so the pod knows which files to project.

`requests__ticket_key` is listed only with `requests.enabled`. Supplying any key of `[requests]`,
from any layer, makes the table present, and its presence alone is what turns the HTTP request
API on.
*/}}
{{- define "tabula.secretData" -}}
database_url: {{ include "tabula.databaseUrl" . | quote }}
ledger_key: {{ .Values.ledgerKey | quote }}
{{- if .Values.requests.enabled }}
requests__ticket_key: {{ .Values.requests.ticketKey | quote }}
{{- end }}
tasks__lease_token_key: {{ .Values.tasks.leaseTokenKey | quote }}
{{- range $id, $key := (.Values.keys.keys | default dict) }}
{{ printf "keys__keys__%s" $id | quote }}: {{ $key | default "" | quote }}
{{- end }}
{{- $fields := include "tabula.blobCredentialFields" . | fromYaml }}
{{- range $id, $store := (.Values.blobs | default dict) }}
{{- range $backend, $names := $fields }}
{{- $section := get ($store | default dict) $backend }}
{{- if kindIs "map" $section }}
{{- range $field := $names }}
{{- if hasKey $section $field }}
{{ printf "blobs__%s__%s__%s" $id $backend $field | quote }}: {{ get $section $field | default "" | quote }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
The bundled PostgreSQL's object name, shared by its Secret, Service and StatefulSet.
*/}}
{{- define "tabula.postgresql.fullname" -}}
{{- include "common.fullname.suffixed" (dict "ctx" . "suffix" "postgresql") -}}
{{- end -}}

{{/*
The job store's URL: `databaseUrl` as written, or — with `postgresql.enabled` and no URL — one
built for the bundled server. The password is query-escaped, because a generated or hand-picked
one can carry `@`, `/` or `:`, each of which would end a different part of the URL. `urlquery`
writes a space as `+`, which the driver reads back as a literal plus, so every `+` it leaves is
turned into `%20`; a literal plus is already `%2B` by then.
*/}}
{{- define "tabula.databaseUrl" -}}
{{- if .Values.databaseUrl -}}
{{- .Values.databaseUrl -}}
{{- else if .Values.postgresql.enabled -}}
{{- $pg := .Values.postgresql -}}
{{- printf "postgres://%s:%s@%s.%s.svc:5432/%s" (urlquery $pg.auth.username | replace "+" "%20") (urlquery $pg.auth.password | replace "+" "%20") (include "tabula.postgresql.fullname" .) (include "common.namespace" .) $pg.auth.database -}}
{{- end -}}
{{- end -}}

{{/*
The secret file names this pod projects, as a YAML list. Parse with `fromYamlArray`.
*/}}
{{- define "tabula.secretKeys" -}}
{{- $data := include "tabula.secretData" . | fromYaml -}}
{{- include "common.fileConfig.secretKeys" (dict "ctx" . "data" $data) -}}
{{- end -}}

{{/*
The port a listener actually binds, taken from its `listen` key rather than from a second value.

`tasks.listen`, `requests.listen` and `metrics.listen` are the image's own keys and the only
thing that decides where the process listens. A separate `containerPort` value would be a second
spelling of the same fact, and the failure it produces is silent: the Service, the probes and the
NetworkPolicy would agree with each other and disagree with the process. The port is the part
after the last `:`, which is right for `[::]:50051` as well as for `0.0.0.0:50051`.

The address is read from the effective tree, so a `config.<section>.listen` override moves the
container port with the process. An override that is not a socket address at all is left to the
server, which refuses it at boot, and the port falls back to the chart value: the round-trip
suite writes a placeholder there, and it has to render.

Arguments: `ctx`, `key` (the value's name under `.Values`, for the message), `section` (the
table the key lives in), `listen` (the chart value) and `default` (the image's own default, used
when the value is empty).
*/}}
{{- define "tabula.listenPort" -}}
{{- with (include "tabula.listenPortError" (dict "key" .key "listen" (.listen | default .default) "default" .default)) -}}
{{- fail (printf "\n\nVALUES VALIDATION FAILED for chart %q:\n%s\n" $.ctx.Chart.Name .) -}}
{{- end -}}
{{- regexReplaceAll "^.*:" (include "tabula.effectiveListen" .) "" -}}
{{- end -}}

{{/*
The address a listener binds in the document the server reads: `config.<section>.listen` when it
is a socket address, otherwise the chart value or the image default. Same arguments as
`tabula.listenPort`.
*/}}
{{- define "tabula.effectiveListen" -}}
{{- $value := .listen | default .default -}}
{{- $config := include "tabula.effectiveConfig" .ctx | fromYaml -}}
{{- $section := get $config .section | default dict -}}
{{- $raw := "" -}}
{{- if kindIs "map" $section -}}
{{- $raw = get $section "listen" | default "" | toString -}}
{{- end -}}
{{- if and $raw (not (include "tabula.listenPortError" (dict "key" .key "listen" $raw "default" .default))) -}}
{{- $value = $raw -}}
{{- end -}}
{{- $value -}}
{{- end -}}

{{/*
The complaint about a `listen` value, or nothing. Returned rather than raised so
`tabula.validateValues` can fold it in with every other message; `tabula.listenPort` raises it
directly as well, because it is reached from `service.yaml`, which does not run the validator.

A value is `host:port` with a port from 1 to 65535: a host name or IPv4 address, or an IPv6
address in brackets. A bare port is refused, because the server parses a socket address.
*/}}
{{- define "tabula.listenPortError" -}}
{{- $listen := .listen | default .default | toString -}}
{{- $port := regexReplaceAll "^.*:" $listen "" -}}
{{- if not (regexMatch "^(\\[[0-9A-Fa-f:.]+\\]|[A-Za-z0-9.-]+):[0-9]{1,5}$" $listen) -}}
{{- printf "  - %s (%q) is not `host:port`. Write it like `%s` (an IPv6 address goes in brackets, `[::]:%s`); the Service, the probes and the NetworkPolicy take the container port from it." .key $listen .default (regexReplaceAll "^.*:" .default "") -}}
{{- else if or (lt (atoi $port) 1) (gt (atoi $port) 65535) -}}
{{- printf "  - %s (%q) names port %s, outside 1-65535." .key $listen $port -}}
{{- else if hasPrefix "[" $listen -}}
{{- $ipv6 := regexReplaceAll "^\\[(.*)\\]:[0-9]+$" $listen "${1}" -}}
{{- if not (include "tabula.validIPv6" $ipv6) -}}
{{- printf "  - %s (%q) brackets %q, which is not an IPv6 address." .key $listen $ipv6 -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  "true" when the argument is an IPv6 address in text form, nothing otherwise: one `::` at most,
  eight groups of up to four hex digits without one and fewer with it, and an IPv4 tail counted
  as two groups. RE2 has no lookahead to say this in one pattern.
*/ -}}
{{- define "tabula.validIPv6" -}}
{{- $addr := . | toString -}}
{{- $ok := and (regexMatch "^[0-9A-Fa-f:.]+$" $addr) (not (contains ":::" $addr)) (le (len (regexFindAll "::" $addr -1)) 1) -}}
{{- if or (regexMatch "^:[^:]" $addr) (regexMatch "[^:]:$" $addr) -}}
{{- $ok = false -}}
{{- end -}}
{{- $groups := 0 -}}
{{- $parts := list -}}
{{- range splitList ":" $addr -}}
{{- if . -}}
{{- $parts = append $parts . -}}
{{- end -}}
{{- end -}}
{{- range $i, $part := $parts -}}
{{- if regexMatch "^[0-9A-Fa-f]{1,4}$" $part -}}
{{- $groups = add1 $groups -}}
{{- else if and (eq $i (sub (len $parts) 1)) (regexMatch "^((25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\\.){3}(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])$" $part) -}}
{{- $groups = add $groups 2 -}}
{{- else -}}
{{- $ok = false -}}
{{- end -}}
{{- end -}}
{{- if contains "::" $addr -}}
{{- if gt $groups 7 -}}{{- $ok = false -}}{{- end -}}
{{- else if ne $groups 8 -}}
{{- $ok = false -}}
{{- end -}}
{{- if $ok -}}true{{- end -}}
{{- end -}}
{{- end -}}

{{- define "tabula.tasksPort" -}}
{{- include "tabula.listenPort" (dict "ctx" . "key" "tasks.listen" "section" "tasks" "listen" .Values.tasks.listen "default" "0.0.0.0:50051") -}}
{{- end -}}

{{- define "tabula.requestsPort" -}}
{{- include "tabula.listenPort" (dict "ctx" . "key" "requests.listen" "section" "requests" "listen" .Values.requests.listen "default" "0.0.0.0:8080") -}}
{{- end -}}

{{- define "tabula.metricsPort" -}}
{{- include "tabula.listenPort" (dict "ctx" . "key" "metrics.listen" "section" "metrics" "listen" .Values.metrics.listen "default" "0.0.0.0:9090") -}}
{{- end -}}

{{/*
Whether the TokenReview fallback is on in the document the server reads, as "true" or nothing.
Taken from the effective tree, so `config.auth.token_review` is checked against the token mount
and gets its ClusterRoleBinding exactly like `auth.tokenReview`.
*/}}
{{- define "tabula.tokenReview" -}}
{{- $auth := get (include "tabula.effectiveConfig" . | fromYaml) "auth" | default dict -}}
{{- if and (kindIs "map" $auth) (get $auth "token_review") -}}true{{- end -}}
{{- end -}}

{{/*
The container ports, as a YAML list: `grpc` always, `http` and `metrics` only when their
listener is switched on, so no port is declared that nothing listens on.
*/}}
{{- define "tabula.containerPorts" -}}
- name: grpc
  containerPort: {{ include "tabula.tasksPort" . }}
  protocol: TCP
{{- if .Values.requests.enabled }}
- name: http
  containerPort: {{ include "tabula.requestsPort" . }}
  protocol: TCP
{{- end }}
{{- if .Values.metrics.enabled }}
- name: metrics
  containerPort: {{ include "tabula.metricsPort" . }}
  protocol: TCP
{{- end }}
{{- end -}}

{{- define "tabula.validateValues" -}}
{{- $messages := list -}}

{{- with (include "tabula.listenPortError" (dict "key" "tasks.listen" "listen" .Values.tasks.listen "default" "0.0.0.0:50051")) -}}
{{- $messages = append $messages . -}}
{{- end -}}
{{- if .Values.requests.enabled -}}
{{- with (include "tabula.listenPortError" (dict "key" "requests.listen" "listen" .Values.requests.listen "default" "0.0.0.0:8080")) -}}
{{- $messages = append $messages . -}}
{{- end -}}
{{- end -}}
{{- if .Values.metrics.enabled -}}
{{- with (include "tabula.listenPortError" (dict "key" "metrics.listen" "listen" .Values.metrics.listen "default" "0.0.0.0:9090")) -}}
{{- $messages = append $messages . -}}
{{- end -}}
{{- end -}}

{{- /*
  The settings the server needs before it binds anything. Each of these is a boot failure the
  contract already calls required, so the release would be a CrashLoopBackOff rather than a
  degraded feature; catching them here moves the failure from the rollout to `helm install`.
  The credentials are checked only without `existingSecret`, whose contents the chart cannot see.
*/ -}}
{{- if not .Values.existingSecret -}}
{{- if not (include "tabula.databaseUrl" .) -}}
{{- $messages = append $messages "  - databaseUrl is not set. The job store is opened during startup, so this is a CrashLoopBackOff. Set `databaseUrl`, or put `database_url` in the Secret named by `existingSecret`." -}}
{{- end -}}
{{- if not .Values.tasks.leaseTokenKey -}}
{{- $messages = append $messages "  - tasks.leaseTokenKey is not set. It seals every lease token and has no default. Set it to 32 bytes of standard base64 (`openssl rand -base64 32`), the same on every replica, or put `tasks__lease_token_key` in the Secret named by `existingSecret`." -}}
{{- end -}}
{{- end -}}
{{- if .Values.postgresql.enabled -}}
{{- if not .Values.postgresql.auth.password -}}
{{- $messages = append $messages "  - postgresql.enabled is set but postgresql.auth.password is empty. The bundled server refuses to initialise without a password. Set `postgresql.auth.password`." -}}
{{- end -}}
{{- if .Values.databaseUrl -}}
{{- $messages = append $messages "  - postgresql.enabled and databaseUrl are both set. The configured URL wins and the bundled server would run with nothing connected to it, which is only noticed when the wrong database turns out to be empty. Remove one of them." -}}
{{- end -}}
{{- end -}}
{{- if not .Values.auth.issuer -}}
{{- $messages = append $messages "  - auth.issuer is not set. Every remote worker authenticates with a token from this issuer, and the server refuses to start without one. In Kubernetes it is the API server's service-account issuer (`kubectl get --raw /.well-known/openid-configuration`)." -}}
{{- end -}}
{{- if not .Values.blobs -}}
{{- $messages = append $messages "  - blobs is empty. The export parts and volumes have nowhere to go, and the server refuses to start without at least one store. Add one, e.g. `blobs.main: {backend: s3, s3: {bucket: ..., region: ...}}`." -}}
{{- end -}}

{{- /*
  The key ring: exactly one of a mounted directory (`keys.dir`) and inline keys (`keys.keys`), and
  inline keys need `keys.current`. `KeyRingSettings` refuses every other combination at boot.
*/ -}}
{{- $ring := .Values.keys.keys | default dict -}}
{{- if and .Values.keys.dir $ring -}}
{{- $messages = append $messages "  - keys.dir and keys.keys are both set. The server reads its key ring from exactly one of them and refuses to start otherwise. Keep one." -}}
{{- else if and (not .Values.keys.dir) (not $ring) -}}
{{- $messages = append $messages "  - Neither keys.keys nor keys.dir is set. The server wraps every export's data key with the key ring and refuses to start without one. Set `keys.keys.<id>` to 32 bytes of standard base64 and `keys.current` to that id (under `existingSecret`, list the id with an empty value and put `keys__keys__<id>` in the Secret), or mount a ring and set `keys.dir`." -}}
{{- else if $ring -}}
{{- if not .Values.keys.current -}}
{{- $messages = append $messages "  - keys.keys is set but keys.current is not. `current` names the key that wraps new data keys, and the server refuses a ring without it." -}}
{{- else if not (hasKey $ring (toString .Values.keys.current)) -}}
{{- $messages = append $messages (printf "  - keys.current (%q) is not one of the ids in keys.keys (%s). The server only reads the keys listed there and refuses a ring whose current key is missing. Under `existingSecret`, list the id with an empty value." (toString .Values.keys.current) (join ", " (keys $ring | sortAlpha))) -}}
{{- end -}}
{{- end -}}

{{- /*
  Key ring and blob store ids become part of a secrets-directory file name
  (`keys__keys__<id>`, `blobs__<id>__s3__secret_access_key`), where `__` is the nesting separator
  and a `.` is refused outright. An id is letters, digits, `-` and single `_`.
*/ -}}
{{- $ids := dict "keys.keys" (keys $ring) "blobs" (keys (.Values.blobs | default dict)) -}}
{{- range $where, $list := $ids -}}
{{- range $id := $list -}}
{{- if or (not (regexMatch "^[A-Za-z0-9-]+(_[A-Za-z0-9-]+)*$" $id)) -}}
{{- $messages = append $messages (printf "  - %s id %q cannot be a secrets-directory file name. Use letters, digits, `-` and single `_` only: a `.` is refused by the loader and `__` would read as nesting." $where $id) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  The engine's own classes, which the server cross-checks at boot: the light and heavy classes
  and the request API's singleton class must each be one the engine claims, or no worker would
  ever plan the jobs. Checked against the chart's values rather than the effective tree, so a
  deliberate override through `config` is left to the server.
*/ -}}
{{- $classes := .Values.engine.profile.classes | default list -}}
{{- range $key, $class := (dict "engine.runtime.lightClass" .Values.engine.runtime.lightClass "engine.runtime.heavyClass" .Values.engine.runtime.heavyClass) -}}
{{- if and $class (not (has $class $classes)) -}}
{{- $messages = append $messages (printf "  - %s (%q) is not one of engine.profile.classes (%s). No worker would claim the partitions it is given." $key $class (join ", " $classes)) -}}
{{- end -}}
{{- end -}}
{{- if .Values.requests.enabled -}}
{{- with .Values.requests.singletonClass -}}
{{- if not (has . $classes) -}}
{{- $messages = append $messages (printf "  - requests.singletonClass (%q) is not one of engine.profile.classes (%s). The server refuses to start, because no worker would plan the requested jobs." . (join ", " $classes)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- if and .Values.requests.enabled (not .Values.requests.hosts) -}}
{{- $messages = append $messages "  - requests.enabled is set but requests.hosts is empty. The request API serves only the host backends named there, and the server refuses to start without at least one. Add one, e.g. `requests.hosts.billing: {tenants: [acme]}`." -}}
{{- end -}}

{{- /*
  The archive cross-check `ArchiveConfig::new` makes at boot: a volume holds at least four parts
  of the largest size a remote extract may upload. Read from the effective tree, so a
  `config.archive.volume_max_bytes` or `config.tasks.max_part_bytes` override is checked too.
*/ -}}
{{- $effective := include "tabula.effectiveConfig" . | fromYaml -}}
{{- $effTasks := get $effective "tasks" | default dict -}}
{{- $effArchive := get $effective "archive" | default dict -}}
{{- $part := 67108864 | int64 -}}
{{- if and (kindIs "map" $effTasks) (get $effTasks "max_part_bytes") -}}
{{- $part = get $effTasks "max_part_bytes" | int64 -}}
{{- end -}}
{{- $volume := 1073741824 | int64 -}}
{{- if and (kindIs "map" $effArchive) (get $effArchive "volume_max_bytes") -}}
{{- $volume = get $effArchive "volume_max_bytes" | int64 -}}
{{- end -}}
{{- if lt $volume (mul $part 4) -}}
{{- $messages = append $messages (printf "  - archive.volume_max_bytes (%d) is below four parts of tasks.max_part_bytes (%d), so at least %d. The server refuses to start otherwise. Set through archive.volumeMaxBytes and tasks.maxPartBytes, or their keys under `config`." $volume $part (mul $part 4)) -}}
{{- end -}}

{{- /*
  Two listeners on one port collide unless both name distinct, specific addresses: the server
  binds them one after another and stops when a bind fails. Compared on the effective addresses,
  so a `config.<section>.listen` override is checked too. A listener counts when its switch is
  on or when `config` writes its table anyway: the server binds whatever table it is given.
*/ -}}
{{- $binds := list (list "tasks.listen" (include "tabula.effectiveListen" (dict "ctx" . "section" "tasks" "key" "tasks.listen" "listen" .Values.tasks.listen "default" "0.0.0.0:50051"))) -}}
{{- if or .Values.requests.enabled (kindIs "map" (get $effective "requests")) -}}
{{- $binds = append $binds (list "requests.listen" (include "tabula.effectiveListen" (dict "ctx" . "section" "requests" "key" "requests.listen" "listen" .Values.requests.listen "default" "0.0.0.0:8080"))) -}}
{{- end -}}
{{- if or .Values.metrics.enabled (kindIs "map" (get $effective "metrics")) -}}
{{- $binds = append $binds (list "metrics.listen" (include "tabula.effectiveListen" (dict "ctx" . "section" "metrics" "key" "metrics.listen" "listen" .Values.metrics.listen "default" "0.0.0.0:9090"))) -}}
{{- end -}}
{{- $wildcards := list "0.0.0.0" "[::]" -}}
{{- range $i, $a := $binds -}}
{{- range $j, $b := $binds -}}
{{- if lt $i $j -}}
{{- $hostA := regexReplaceAll ":[0-9]*$" (index $a 1 | toString) "" -}}
{{- $hostB := regexReplaceAll ":[0-9]*$" (index $b 1 | toString) "" -}}
{{- $portA := regexReplaceAll "^.*:" (index $a 1 | toString) "" -}}
{{- $portB := regexReplaceAll "^.*:" (index $b 1 | toString) "" -}}
{{- if and (eq $portA $portB) (or (eq $hostA $hostB) (has $hostA $wildcards) (has $hostB $wildcards)) -}}
{{- $messages = append $messages (printf "  - %s (%q) and %s (%q) bind the same port. The second bind fails and the server stops; give each listener its own port." (index $a 0) (index $a 1) (index $b 0) (index $b 1)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  Credentials that `config` or `configExtraToml` would carry into the ConfigMap. The server would
  read them, but they would sit in plain text in an object far more widely readable than a
  Secret, so they are refused here, before anything is written.
*/ -}}
{{- $raw := .Values.config | default dict -}}
{{- $leaks := list -}}
{{- range $path := list "database_url" "ledger_key" "tasks.lease_token_key" "requests.ticket_key" "keys.keys" -}}
{{- $node := $raw -}}
{{- $found := true -}}
{{- range $seg := splitList "." $path -}}
{{- if and $found (kindIs "map" $node) (hasKey $node $seg) -}}
{{- $node = get $node $seg -}}
{{- else -}}
{{- $found = false -}}
{{- end -}}
{{- end -}}
{{- if $found -}}
{{- $leaks = append $leaks (printf "config.%s" $path) -}}
{{- end -}}
{{- end -}}
{{- $fields := include "tabula.blobCredentialFields" . | fromYaml -}}
{{- $rawBlobs := get $raw "blobs" | default dict -}}
{{- if kindIs "map" $rawBlobs -}}
{{- range $id, $store := $rawBlobs -}}
{{- range $backend, $names := $fields -}}
{{- $section := dict -}}
{{- if kindIs "map" $store -}}
{{- $section = get $store $backend -}}
{{- end -}}
{{- if kindIs "map" $section -}}
{{- range $field := $names -}}
{{- if hasKey $section $field -}}
{{- $leaks = append $leaks (printf "config.blobs.%s.%s.%s" $id $backend $field) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if regexMatch "(?m)(^|[\\s{,.])[\"']?(database_url|ledger_key|lease_token_key|ticket_key|access_key_id|secret_access_key|access_key|service_account_key)[\"']?\\s*=|(^|[\\s\\[{,])[\"']?keys[\"']?\\s*\\.\\s*[\"']?keys[\"']?(\\s|[.\\]=]|$)|^\\s*[\"']?keys[\"']?\\s*=" (.Values.configExtraToml | default "") -}}
{{- $leaks = append $leaks "configExtraToml" -}}
{{- end -}}
{{- with $leaks -}}
{{- $messages = append $messages (printf "  - %s would put a credential into the ConfigMap. Set it through the chart's own value (`databaseUrl`, `ledgerKey`, `tasks.leaseTokenKey`, `requests.ticketKey`, `keys.keys`, a store's credential fields under `blobs`) or in the Secret named by `existingSecret`, which reach the pod as files." (join ", " .)) -}}
{{- end -}}

{{- /*
  `auth.tokenReview` calls the API server with the pod's own ServiceAccount token, which this chart
  does not mount by default.
*/ -}}
{{- if and (include "tabula.tokenReview" .) (not .Values.automountServiceAccountToken) -}}
{{- $messages = append $messages "  - auth.tokenReview is set while automountServiceAccountToken is false. The TokenReview fallback calls the API server with the pod's own ServiceAccount token, so without the token every fallback fails. Set `automountServiceAccountToken: true`." -}}
{{- end -}}

{{- /*
  The observability objects, each against the switch that decides whether it has anything to read.
*/ -}}
{{- if and .Values.metrics.serviceMonitor.enabled (not .Values.metrics.enabled) -}}
{{- $messages = append $messages "  - metrics.serviceMonitor.enabled is set while metrics.enabled is false. The scrape listener is not bound at all in that case, so the ServiceMonitor would scrape nothing. Set `metrics.enabled: true`, or turn the ServiceMonitor off." -}}
{{- end -}}
{{- if .Values.metrics.serviceMonitor.enabled -}}
{{- with (include "common.prometheus.operatorErrors" (dict "ctx" $ "feature" "metrics.serviceMonitor.enabled")) -}}
{{- $messages = append $messages (printf "  - %s" .) -}}
{{- end -}}
{{- end -}}

{{- /*
  The PodDisruptionBudget, against the two ways it fails: an object the API server refuses, and
  one it accepts that blocks every node drain.
*/ -}}
{{- $pdb := .Values.podDisruptionBudget | default dict -}}
{{- if $pdb.enabled -}}
{{- $min := $pdb.minAvailable -}}
{{- $max := $pdb.maxUnavailable -}}
{{- if and (not (kindIs "invalid" $min)) (not (kindIs "invalid" $max)) -}}
{{- $messages = append $messages "  - podDisruptionBudget sets both minAvailable and maxUnavailable, and the API server refuses a budget carrying both. Set the one you do not want to `null`." -}}
{{- else if and (not (kindIs "invalid" $min)) (not (kindIs "string" $min)) (not .Values.autoscaling.enabled) (gt (int $min) 0) (gt (int .Values.replicaCount) 0) (ge (int $min) (int .Values.replicaCount)) -}}
{{- $messages = append $messages (printf "  - podDisruptionBudget.minAvailable is %d with replicaCount=%d, so no eviction can ever satisfy it and every node drain that reaches the pod blocks until someone deletes it by hand. Set `maxUnavailable: 1` and `minAvailable: null` instead, run more replicas, or leave the budget off." (int $min) (int .Values.replicaCount)) -}}
{{- end -}}
{{- end -}}

{{- if $messages -}}
{{- fail (printf "\n\nVALUES VALIDATION FAILED for chart %q:\n%s\n" .Chart.Name (join "\n" $messages)) -}}
{{- end -}}
{{- end -}}
