{{/*
Whether the export blob store is a volume this chart mounts. Emits "true" or "".

Only with `privacy.blob.backend: filesystem` and the `privacy` service on: that service is the
only writer, and without it there is nothing for `api` to read.
*/}}
{{- define "tankovault.privacyBlobOnVolume" -}}
{{- if and .Values.services.privacy.enabled (eq .Values.privacy.blob.backend "filesystem") -}}true{{- end -}}
{{- end -}}

{{/*
The claim the blob volume is backed by: the operator's, or the one `pvc-privacy.yaml` creates.
*/}}
{{- define "tankovault.privacyBlobClaim" -}}
{{- default (include "common.fullname.suffixed" (dict "ctx" . "suffix" "privacy-blobs")) .Values.privacy.blob.persistence.existingClaim -}}
{{- end -}}

{{/*
Whether `api` and `privacy` have to share a node to share the claim: a `ReadWriteOnce` volume
attaches to one node at a time, and both pods mount it. Emits "true" or "".
*/}}
{{- define "tankovault.privacyBlobSingleNode" -}}
{{- if and (include "tankovault.privacyBlobOnVolume" .) (not (has "ReadWriteMany" .Values.privacy.blob.persistence.accessModes)) -}}true{{- end -}}
{{- end -}}

{{/*
The blob volume for one workload, as a YAML list: `privacy` writes it, `api` reads it, and no
other pod mounts it, because parts on it are personal data in the clear. Read-only on `api` at the
volume source as well as at the mount, so the claim itself is attached read-only there.

Args: ctx (root), service.
*/}}
{{- define "tankovault.privacyBlobVolume" -}}
{{- if and (has .service (list "api" "privacy")) (include "tankovault.privacyBlobOnVolume" .ctx) }}
- name: privacy-blobs
  persistentVolumeClaim:
    claimName: {{ include "tankovault.privacyBlobClaim" .ctx }}
    {{- if eq .service "api" }}
    readOnly: true
    {{- end }}
{{- end -}}
{{- end -}}

{{- define "tankovault.privacyBlobVolumeMount" -}}
{{- if and (has .service (list "api" "privacy")) (include "tankovault.privacyBlobOnVolume" .ctx) }}
- name: privacy-blobs
  mountPath: {{ .ctx.Values.privacy.blob.root | quote }}
  readOnly: {{ eq .service "api" }}
{{- end -}}
{{- end -}}

{{/*
The `privacy` pod's affinity toward `api` on a single-node blob volume, or empty.

The other half of `tankovault.apiPrivacyAffinity`. That one is required and pins `api` to the
privacy pod's node; without this, a privacy pod rescheduled on its own (an eviction, a node drain
that reaches it first) is placed with no regard for where the `api` pods already hold the volume
attached, and on another node it waits in `ContainerCreating` on a Multi-Attach error for as long
as they run. Preferred rather than required: two required terms pointing at each other leave the
first of the two pods unschedulable when neither is running, which is every fresh install.

Same rule as for `api`: added to what `common.affinity` renders, and only while the operator's
own affinity has no `podAffinity`.

Args: ctx (root), values (the privacy service's scoped values tree, names already forced).
*/}}
{{- define "tankovault.privacyApiAffinity" -}}
{{- $ctx := .ctx -}}
{{- if and $ctx.Values.services.api.enabled (include "tankovault.privacyBlobSingleNode" $ctx) -}}
{{- $scoped := dict "Values" .values "Chart" $ctx.Chart "Release" $ctx.Release "Capabilities" $ctx.Capabilities "Template" $ctx.Template "Files" $ctx.Files -}}
{{- $affinity := include "common.affinity" $scoped | fromYaml | default dict -}}
{{- if not (hasKey $affinity "podAffinity") -}}
{{- $_ := set $affinity "podAffinity" (dict "preferredDuringSchedulingIgnoredDuringExecution" (list (dict
      "weight" 100
      "podAffinityTerm" (dict
        "labelSelector" (dict "matchLabels" (dict
          "app.kubernetes.io/name" (include "tankovault.name" (dict "ctx" $ctx "service" "api"))
          "app.kubernetes.io/instance" $ctx.Release.Name))
        "topologyKey" "kubernetes.io/hostname")))) -}}
{{- toYaml $affinity -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
The `api` pod's affinity when it has to follow `privacy` onto its node, or empty.

Added to whatever `common.affinity` would render from the service's values — the anti-affinity
shorthand included — rather than replacing it, and only when the operator's own affinity carries
no `podAffinity` of its own: an operator who wrote one has made the placement decision.

Args: ctx (root), values (the api's scoped values tree, names already forced).
*/}}
{{- define "tankovault.apiPrivacyAffinity" -}}
{{- $ctx := .ctx -}}
{{- if and $ctx.Values.services.api.enabled (include "tankovault.privacyBlobSingleNode" $ctx) -}}
{{- $scoped := dict "Values" .values "Chart" $ctx.Chart "Release" $ctx.Release "Capabilities" $ctx.Capabilities "Template" $ctx.Template "Files" $ctx.Files -}}
{{- $affinity := include "common.affinity" $scoped | fromYaml | default dict -}}
{{- if not (hasKey $affinity "podAffinity") -}}
{{- $_ := set $affinity "podAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" (list (dict
      "labelSelector" (dict "matchLabels" (dict
        "app.kubernetes.io/name" (include "tankovault.name" (dict "ctx" $ctx "service" "privacy"))
        "app.kubernetes.io/instance" $ctx.Release.Name))
      "topologyKey" "kubernetes.io/hostname"))) -}}
{{- toYaml $affinity -}}
{{- end -}}
{{- end -}}
{{- end -}}
