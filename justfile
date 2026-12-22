# Task runner for this chart repository.
#
# Every gate CI runs is a recipe here, and the workflows invoke these recipes rather than keeping
# their own copy of the logic — so what a pull request is checked with is exactly what `just check`
# runs locally, and neither can drift from the other. Recipes are grouped into the files imported
# below; `just --list` shows them by group.
#
# Prerequisites, per group:
#
#   contracts                   python3 with PyYAML; terrace-contract, for the gates: the
#                               release `cli` in terrace.yaml pins, on PATH or named by
#                               TERRACE_CONTRACT_BIN
#   contracts                   oras and cosign, for `just contracts` alone — the one networked
#                               recipe in the repository, and not part of `just check`
#   deps, docs, render, test    helm (+ `just plugins`), python3 with PyYAML
#   docs                        helm-docs, for `just chart-readmes`
#   lint                        chart-testing (`ct`), kube-linter; ruff, for `just lint-python`
#   maintain                    python3 with PyYAML
#   render                      kubeconform, for `just validate-manifests`
#   test                        docker, for `just test-rules` and `just test-e2e`
#   contracts (sync-config)     helm, OR docker to run it in a container instead — see `resolve_helm`
#
# `just plugins` installs the Helm plugins. The rest are external binaries; a recipe that needs
# one and cannot find it fails saying so rather than skipping the check.

set shell := ["bash", "-euo", "pipefail", "-c"]
set windows-shell := ["bash", "-euo", "pipefail", "-c"]

import 'just/contracts.just'
import 'just/deps.just'
import 'just/docs.just'
import 'just/lint.just'
import 'just/maintain.just'
import 'just/render.just'
import 'just/test.just'

# --------------------------------------------------------------------------------------------
# Paths every recipe agrees on
# --------------------------------------------------------------------------------------------

charts := "charts"
configs := ".github/configs"
scripts := ".github/scripts"

# The library charts under `charts/`, in dependency order: each may depend only on those before it.
# `terrace-helm` is the configuration-contract library other Helm repositories consume; `common`
# depends on it and owns everything else the charts here share.
libraries := "terrace-helm common"

# Test-only consumer of the `common` library chart. It lives outside `charts/` so that
# chart-testing and chart-releaser never see it, which is also why no `charts/*` loop reaches it.
fixture := ".github/testdata/common-fixture"

# API groups an offline render has to be told the target cluster provides. Read by `render-chart`,
# and so by every renderer in the repository — the list cannot drift between the policy scan, the
# manifest validation and the rule tests. See the file's own header for why it is needed.
api_versions := configs / "render-api-versions.txt"

# --------------------------------------------------------------------------------------------
# Pinned toolchain
# --------------------------------------------------------------------------------------------

# `just plugins` installs these and the CI composite action calls that recipe, so a plugin bump is
# a single edit here rather than one per workflow.
#
# Each version is followed by the SHA-256 of that release's linux/amd64 tarball: the CI platform.
# Neither plugin publishes provenance, so Helm 4's signature check has to be turned off (see
# `plugins`), and their install hooks check the binary only against a checksum file from the same
# release. These pins are what ties the binary to a reviewed value: `plugins` checks the tarball
# against them and the installed binary against the one inside it. They are tarball digests rather
# than binary digests because a release publishes those, which is what lets Renovate update a pin
# together with its version (the `with-digest` manager in renovate.json). The helm-unittest version
# keeps its tag's `v` for the same reason: Renovate looks the pinned digest up by release tag.
# renovate: datasource=github-release-attachments depName=helm-unittest/helm-unittest with-digest
helm_unittest_version := "v1.3.0"
helm_unittest_sha256 := "086174ce86e866266a70d1144764a8eac7dc04b9825141df09df0900773b040a"
# renovate: datasource=github-release-attachments depName=dadav/helm-schema with-digest
helm_schema_version := "0.18.1"
helm_schema_sha256 := "243795d00558d1b8867b0acef126bfdaea1c8b03da807dcb2aca73fbe1c79916"

# Helm itself, for `resolve_helm`'s container fallback below. Mirrors the `helm-version` input
# `.github/actions/setup-toolchain/action.yaml` pins for the runner — kept in step by hand, the
# same way `target_branch` further down is kept in step with `ct.yaml`, because the two are read by
# a shell script and a GitHub Action respectively and nothing generates one from the other.
# renovate: datasource=docker depName=alpine/helm
helm_version := "4.3.3"

# The shared contract toolchain, which is what the gates in `just/contracts.just` now are.
#
# It replaces ~2,000 lines of Python here and the pinned `jv` binary that Python delegated JSON
# Schema to. The rules did not move sideways: they moved *up*, into a binary every implementation
# of the contract format shares, so a rule this repository proved against nine charts is the same
# rule a Java service's build runs. See `docs/contract-cli-plan.md` in TimSchoenle/terrace-config.
#
# Its release is pinned by `cli` in `terrace.yaml`, the one place CI reads it from, so the version
# the gates run in CI and the version this repository declares cannot disagree. Locally it comes
# from PATH, or from `TERRACE_CONTRACT_BIN`, which is what makes a chart-side fix testable against
# an unreleased build rather than waiting for a release to prove it. `resolve_contract` below says
# how to install the pinned release when neither is set, and `terrace-contract doctor` reports a
# binary on PATH that is not on the pinned line.

# Where `resolve_helm` writes the Docker-backed `helm` wrapper it falls back to. Relative and
# gitignored: it belongs to this checkout, not to the machine, so two worktrees of this repository
# never fight over it.
helm_docker_cache := ".cache/helm-docker"

# Linter for `.github/scripts`. Pinned as a single binary by release URL, as `kubeconform` is: a
# `pip install` inside a recipe is the difference between a gate that runs on the Git Bash shell
# this repository is developed from and one that does not. ruff ships that way; mypy does not,
# which is why type checking is not part of the gate — see `just/lint.just`.
#
# Pinned rather than floating because a linter is a gate: a new release that adds a rule would
# turn a pull request red for something its author did not write, and the fix would be a version
# bump made under time pressure rather than a considered one.
# `ruff_sha256` is the SHA-256 of the linux/amd64 release tarball CI installs (see ci.yaml). It
# sits here rather than in the workflow so Renovate updates it together with the version.
# renovate: datasource=github-release-attachments depName=astral-sh/ruff with-digest
ruff_version := "0.17.8"
ruff_sha256 := "eb8f0373b712c82e328f85665d1db98ca3442c7e3a7bf6ba64bc9cbaaf94d5d5"

# --------------------------------------------------------------------------------------------
# Defaults for the parameters CI overrides from a matrix
# --------------------------------------------------------------------------------------------

# Highest version in the validate-manifests matrix; also what the immutable-field check pins the
# StatefulSet schema to, and the release every chart's Kubernetes `$ref` names. The references are
# not derived from this value, so `just sync-kube-refs` is what carries a change here into the
# charts — the CI documentation job runs it, and `just check-kube-refs` reports the gap.
# renovate: datasource=github-tags depName=kubernetes/kubernetes extractVersion=^v(?<version>.*)$
kube_version := "1.34.0"

# promtool comes from the official Prometheus image, so there is no binary to pin a checksum for.
# renovate: datasource=docker depName=prom/prometheus
prom_image := "prom/prometheus:v3.7.3"

# The namespace the rendered Prometheus rules are scoped to. Every suite's `scoping_test.yml`
# asserts that series from any other namespace are ignored and names this value, so it is part of
# the contract between `test-rules` and each chart's tests.
rules_namespace := "rules-test"

# Mirrors `remote`/`target-branch` in ct.yaml — keep the two in step.
target_branch := "origin/main"

# The commit of the community CRD catalog every schema in this repository is read at.
#
# Pinned rather than tracking `main` for the reason `kube_version` is pinned: the catalog is a
# third party's branch, and an unpinned reference lets a push there change what CI accepts and
# what an operator's values are validated against, silently and with nothing in this repository
# recording that it moved. `just sync-crd-refs` carries a change here into the charts and the CI
# documentation job runs it, exactly as `sync-kube-refs` does for the Kubernetes references.
#
# Bumping it is a deliberate act: read the catalog's log for the groups below first. Its Gateway
# API schemas track the **experimental** channel, so they accept fields — `rules[].retry`,
# `rules[].sessionPersistence`, `filters[].externalAuth`, `spec.useDefaultGateways` — that a
# standard-channel cluster prunes at apply time. That looseness is inherited rather than chosen;
# it already applied to `kubeconform` before any chart value referenced the catalog.
# renovate: datasource=git-refs depName=https://github.com/datreeio/CRDs-catalog currentValue=main
crd_catalog_ref := "ad3b08c5045129d7bb1eeffd8e61719b2c8dd1e2"

# PodMonitor and the other operator CRDs are not part of the Kubernetes API surface, so their
# schemas come from the community catalog. Held as a variable because the `{{ ... }}` placeholders
# kubeconform expects would otherwise be read as just interpolations.
crd_schemas := 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/' + crd_catalog_ref + '/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'

# --------------------------------------------------------------------------------------------
# Shared shell preamble
# --------------------------------------------------------------------------------------------

# Sets `$python` to an interpreter that actually has PyYAML. CI runners ship `python3`; a Git Bash
# shell on Windows commonly has only `python`, and often also a `python3` on PATH that is the
# Microsoft Store install stub rather than an interpreter. So each candidate is executed rather
# than merely located. Expanded into the recipes that need it.
resolve_python := '''
python=""
for candidate in python3 python; do
  if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c "import yaml" >/dev/null 2>&1; then
    python="$candidate"
    break
  fi
done
if [ -z "$python" ]; then
  echo "error: no working python with PyYAML on PATH (tried python3, python)" >&2
  exit 1
fi
'''

# The contract toolchain, resolved the way `resolve_python` resolves an interpreter: an override
# first, then PATH, and a message naming the fix rather than a skipped gate. A recipe that needs an
# external binary and cannot find it fails saying so — the posture every pinned tool here takes.
resolve_contract := '''
contract="${TERRACE_CONTRACT_BIN:-}"
if [ -z "$contract" ] && command -v terrace-contract >/dev/null 2>&1; then
  contract="terrace-contract"
fi
if [ -z "$contract" ]; then
  echo "error: terrace-contract is not on PATH. It is the shared toolchain the configuration" >&2
  echo "       gates delegate to. Install the release \`cli\` in terrace.yaml pins, from" >&2
  echo "       https://github.com/TimSchoenle/terrace-config/releases (a binary per platform," >&2
  echo "       and a cosign-signed SHA256SUMS to verify it against), or build it:" >&2
  echo "         cargo install --locked --git https://github.com/TimSchoenle/terrace-config \\" >&2
  echo "           --tag terrace-contract-v<version> terrace-contract" >&2
  echo "       TERRACE_CONTRACT_BIN names a local build instead of the one on PATH." >&2
  exit 1
fi
'''

# Resolves `helm` the way `resolve_contract` resolves the contract toolchain: an override
# (`HELM_BIN`) first, then a local `helm` that already carries both pinned plugins — so a
# contributor who has already run `just plugins` sees no change at all — and only then a container,
# because that is the one case this exists for: `just sync-config` should not require installing
# Helm and the `schema`/`unittest` plugins just to write a chart's derived values.
#
# The container is `alpine/helm`, tagged to `helm_version` above, with `helm-schema` and
# `helm-unittest` installed into it at the exact versions `just plugins` installs on a host.
# `helmunittest/helm-unittest` publishes Helm bundled with helm-unittest, but never at a combination
# matching both of this repository's pins at once, so the pair is built here rather than borrowed —
# what runs in the container is the same toolchain `just check` already assumes, not a nearby one.
#
# What is written to `helm_docker_cache` is a wrapper *script*, not a shell function: `sync-config`
# calls back into `just` for `update-snapshots`, which runs as its own process and would not see a
# function defined in this one. `HELM_BIN`, once exported, crosses that boundary as plain
# environment inheritance — the same way `TERRACE_CONTRACT_BIN` does — and `just/test.just`'s
# `update-snapshots` reads it for exactly that reason.
#
# The plugin install runs once per machine, not once per invocation: it lands in a named Docker
# volume the wrapper mounts every time, and skips straight to `exec helm "$@"` once that volume
# already has it. The container runs as root (`-u 0:0`) with `$HOME` pointed at that volume — not
# because anything here needs root, but because it sidesteps guessing which user `alpine/helm` runs
# as, and the container is discarded on exit; the only durable side effect on a Linux host is that
# files it writes under the repository (`values.schema.json`, the snapshot `.snap` files) come back
# root-owned, which `chown` fixes and Docker Desktop's Windows/macOS file sharing does not exhibit
# at all.
resolve_helm := '''
if [ -z "${HELM_BIN:-}" ]; then
  if command -v helm >/dev/null 2>&1 \
    && helm plugin list 2>/dev/null | cut -f1 | grep -qx schema \
    && helm plugin list 2>/dev/null | cut -f1 | grep -qx unittest; then
    export HELM_BIN="helm"
  elif command -v docker >/dev/null 2>&1; then
    mkdir -p "''' + helm_docker_cache + '''"
    wrapper="''' + helm_docker_cache + '''/helm"

    # A static wrapper: the pinned versions travel to it as environment variables rather than
    # being baked into the file, so the file itself needs no per-version rewrite and no escaping
    # of the `$PWD`/`$@`/`$plugins_dir` it evaluates later, at its own run time. `-e NAME` (with no
    # `=value`) forwards the current value of `$NAME` from the wrapper's own environment into the
    # container, which is what carries `HELM_SCHEMA_VERSION` and `HELM_UNITTEST_VERSION` across
    # that boundary; `HELM_DOCKER_IMAGE` is read on the host side, choosing the image `docker run`
    # itself pulls.
    cat > "$wrapper" <<'HELM_WRAPPER_EOF'
#!/usr/bin/env bash
set -euo pipefail

mount="$PWD"
if command -v cygpath >/dev/null 2>&1; then
  mount="$(cygpath -w "$PWD")"
fi

MSYS_NO_PATHCONV=1 docker run --rm -i \
  -u 0:0 \
  -e HOME=/helm-docker-home \
  -e HELM_SCHEMA_VERSION \
  -e HELM_UNITTEST_VERSION \
  -v helm-charts-helm-docker-home:/helm-docker-home \
  -v "${mount}:/repo" -w /repo \
  --entrypoint sh \
  "${HELM_DOCKER_IMAGE:?HELM_DOCKER_IMAGE not set}" \
  -euc '
    plugins_dir="$(helm env HELM_PLUGINS)"
    [ -d "$plugins_dir/helm-schema" ] || helm plugin install https://github.com/dadav/helm-schema --version "$HELM_SCHEMA_VERSION"
    [ -d "$plugins_dir/helm-unittest" ] || helm plugin install https://github.com/helm-unittest/helm-unittest --version "$HELM_UNITTEST_VERSION"
    exec helm "$@"
  ' -- "$@"
HELM_WRAPPER_EOF
    chmod +x "$wrapper"

    export HELM_BIN="$wrapper"
    export HELM_DOCKER_IMAGE="alpine/helm:''' + helm_version + '''"
    export HELM_SCHEMA_VERSION="''' + helm_schema_version + '''"
    export HELM_UNITTEST_VERSION="''' + helm_unittest_version + '''"
    echo "==> no local helm with both the schema and unittest plugins; running helm in a container instead (docker run alpine/helm)" >&2
  else
    echo "error: neither a 'helm' with the schema and unittest plugins, nor 'docker', is on PATH." >&2
    echo "       Run 'just plugins' to install the plugins locally, or install Docker so this can" >&2
    echo "       run helm in a container instead." >&2
    exit 1
  fi
fi
'''

# --------------------------------------------------------------------------------------------
# Entry points
# --------------------------------------------------------------------------------------------

[private]
default:
    @just --list

# Every gate CI runs that does not need a Kubernetes cluster; `just test-install` is the rest.
#
# Ordered by what each stage needs rather than by what CI does first — CI runs these as parallel
# jobs, so the order is free here, and putting the helm-only gates ahead of the ones that want
# `ct` and `kube-linter` means a shell without those still gets everything else checked before it
# stops.
#
# `check-contracts`, `check-kube-refs`, `check-crd-refs` and `check-contract-tests` are not here,
# because the Documentation job repairs what they report: it refreshes and commits on the pull
# request itself, so failing `check` on them would fail a contributor for something the
# automation is about to fix. The contract suites are still gated in CI, by the `tests` step of
# Configuration Contracts, so drift on a fork's pull request, which nothing commits to, still
# fails there; run `just contract-tests` locally and push the result.
[doc("Every gate CI runs that does not need a Kubernetes cluster")]
[group('meta')]
check: deps test validate-manifests check-common-version check-immutable check-config check-contract-coverage check-config-bindings check-config-shapes check-config-readme check-values-docs check-preset-schema test-compare-renders test-bundle-schema-refs lint-python lint lint-policy

# Install the pinned Helm plugins. The CI composite action calls this recipe too, so the versions
# above are the only place they are declared.
[doc("Install the pinned Helm plugins")]
[group('meta')]
plugins:
    #!/usr/bin/env bash
    set -euo pipefail

    # Helm 4 verifies plugin signatures on install by default and neither plugin publishes a
    # provenance file, so verification has to be disabled there. Helm 3 does not know the flag at
    # all and aborts with "unknown flag: --verify". Probe for the flag rather than branching on the
    # version, so this survives the whole version matrix.
    verify_args=()
    if helm plugin install --help | grep -q -- '--verify'; then
      verify_args=(--verify=false)
    fi

    helm plugin install https://github.com/helm-unittest/helm-unittest \
      --version '{{ helm_unittest_version }}' ${verify_args[@]+"${verify_args[@]}"}

    helm plugin install https://github.com/dadav/helm-schema \
      --version '{{ helm_schema_version }}' ${verify_args[@]+"${verify_args[@]}"}

    # The install hooks have already run by now, so this detects a tampered binary rather than
    # preventing its hook from running. That is the property that matters for these jobs: they
    # hold no secrets, and what must not happen is a substituted test runner turning a gate green.
    # Only linux/amd64 is pinned; elsewhere the check is skipped with a note.
    if [ "$(uname -s)" != Linux ] || [ "$(uname -m)" != x86_64 ]; then
      echo "note: plugin binary digests are pinned for linux/amd64 only; not verified on $(uname -s)/$(uname -m)" >&2
      exit 0
    fi
    plugins="$(helm env HELM_PLUGINS)"
    tmp="$(mktemp -d)"
    trap 'rm -rf "${tmp}"' EXIT
    unittest_version='{{ helm_unittest_version }}'
    schema_version='{{ helm_schema_version }}'
    curl -fsSLo "${tmp}/helm-unittest.tgz" \
      "https://github.com/helm-unittest/helm-unittest/releases/download/${unittest_version}/helm-unittest-linux-amd64-${unittest_version#v}.tgz"
    curl -fsSLo "${tmp}/helm-schema.tar.gz" \
      "https://github.com/dadav/helm-schema/releases/download/${schema_version}/helm-schema_${schema_version}_Linux_x86_64.tar.gz"
    {
      echo '{{ helm_unittest_sha256 }}  '"${tmp}/helm-unittest.tgz"
      echo '{{ helm_schema_sha256 }}  '"${tmp}/helm-schema.tar.gz"
    } | sha256sum --check --strict
    tar -xzf "${tmp}/helm-unittest.tgz" -C "${tmp}" untt-linux-amd64
    tar -xzf "${tmp}/helm-schema.tar.gz" -C "${tmp}" helm-schema
    cmp "${tmp}/untt-linux-amd64" "${plugins}/helm-unittest/untt-linux-amd64"
    cmp "${tmp}/helm-schema" "${plugins}/helm-schema/bin/helm-schema"
    echo "plugin binaries match their pinned release tarballs"

# Report the installed toolchain.
[group('meta')]
versions:
    @helm version
    @helm plugin list
