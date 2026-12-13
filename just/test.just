# Test suites.

# Every suite that needs neither a Kubernetes cluster nor a chart-specific driver.
[group('test')]
test: test-unit test-library test-rules

# `helm unittest` over one chart, or over every chart that has a tests/ directory.
#
# Every suite file runs as its own `helm unittest -f` process, `jobs` of them at a time (default:
# one per CPU). helm-unittest renders on one core and the suites used to run one after another,
# which took 12 minutes in CI, half of it tankovault's 25 suites. A process per suite costs little:
# tankovault's suites add up to 450 seconds run one by one against 420 for the chart in a single
# run, and four at a time finished the chart in 2 minutes against 7.
[group('test')]
test-unit chart='' jobs='':
    #!/usr/bin/env bash
    set -euo pipefail

    if [ -n '{{ chart }}' ]; then
      just _unittest-suites '{{ jobs }}' '{{ charts }}/{{ chart }}'
      exit 0
    fi

    dirs=()
    for dir in {{ charts }}/*/; do
      if [ -d "${dir}tests" ]; then
        dirs+=("${dir%/}")
      else
        echo "==> no tests for ${dir%/}, skipping"
      fi
    done
    just _unittest-suites '{{ jobs }}' "${dirs[@]}"

# Run every `tests/*_test.yaml` suite of the given charts in parallel, `jobs` at a time.
#
# Each suite's output is held until it finishes and then printed in a fixed order, chart by chart
# and suite by suite, so a log reads the same however the work was scheduled. Every suite runs
# even after one fails, and the failures are listed again at the end. Chart paths are split on
# whitespace, which no chart directory here contains.
[private]
_unittest-suites jobs +dirs:
    #!/usr/bin/env bash
    set -euo pipefail

    jobs='{{ jobs }}'
    if [ -z "$jobs" ]; then
      jobs="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"
    fi

    logs="$(mktemp -d)"
    trap 'rm -rf "$logs"' EXIT

    tasks=()
    for dir in {{ dirs }}; do
      for suite in "$dir"/tests/*_test.yaml; do
        [ -e "$suite" ] || continue
        tasks+=("${dir}|tests/$(basename "$suite")")
      done
    done
    if [ "${#tasks[@]}" -eq 0 ]; then
      echo "==> no test suites under {{ dirs }}"
      exit 0
    fi

    echo "==> ${#tasks[@]} suites, ${jobs} at a time"
    printf '%s\0' "${tasks[@]}" | xargs -0 -n1 -P "$jobs" bash -c '
      dir="${2%%|*}"
      suite="${2#*|}"
      log="$1/$(printf "%s" "$2" | tr "/|" "__").log"
      helm unittest -f "$suite" "$dir" >"$log" 2>&1 || touch "${log}.failed"
    ' _ "$logs"

    failed=()
    for task in "${tasks[@]}"; do
      log="$logs/$(printf '%s' "$task" | tr '/|' '__').log"
      echo "==> unit tests: ${task%%|*} ${task#*|}"
      cat "$log"
      if [ -e "${log}.failed" ]; then
        failed+=("${task%%|*}/${task#*|}")
      fi
    done

    if [ "${#failed[@]}" -gt 0 ]; then
      echo "==> ${#failed[@]} of ${#tasks[@]} suites failed:" >&2
      printf '      %s\n' "${failed[@]}" >&2
      exit 1
    fi
    echo "==> all ${#tasks[@]} suites passed"

# Rewrite the committed rendered-manifest snapshots from what the charts render now.
#
# A snapshot suite asserts the whole rendered object, so *any* change to what a chart emits fails
# it — which is the point, and which makes it the artefact most easily forgotten after a change
# that was correct. A new configuration key reaching `config.toml` is exactly that: the ConfigMap
# gains a line, three snapshot cases fail, and nothing else in the repository is wrong. Measured
# on `discord-alertmanager`, whose pull request went red on this alone after every other generated
# file had been brought up to date.
#
# Deliberately does not touch `charts/*/charts/`. Rebuilding a chart's dependencies during a
# `helm unittest -u` run empties the committed `.snap` in silence — the suite renders against a
# half-extracted tree and writes *that* down — so this recipe assumes `just deps` has already run
# and never runs it itself.
#
# Read the diff. A snapshot is a record of what a chart renders, and `-u` accepts whatever it
# renders today, including a regression. `just test-unit` is what asserts it afterwards.
#
# `helm` is `${HELM_BIN:-helm}` rather than the bare binary so that `just sync-config` — the one
# caller that cannot assume Helm and the `unittest` plugin are installed — can point this at the
# containerized wrapper `resolve_helm` writes by exporting `HELM_BIN` before calling back in here.
# Every other caller leaves `HELM_BIN` unset and gets exactly the local `helm` it always did.
[doc("Rewrite the committed rendered-manifest snapshots from what the charts render now")]
[group('test')]
update-snapshots chart='':
    #!/usr/bin/env bash
    set -euo pipefail

    if [ -n '{{ chart }}' ]; then
      "${HELM_BIN:-helm}" unittest -u '{{ charts }}/{{ chart }}'
      exit 0
    fi

    for dir in {{ charts }}/*/; do
      if [ -d "${dir}tests" ]; then
        echo "==> snapshots: ${dir%/}"
        "${HELM_BIN:-helm}" unittest -u "${dir%/}"
      fi
    done

# A library chart renders nothing on its own, so `charts/common` cannot be tested directly. This
# fixture instantiates every partial it ships.
[doc("helm unittest the fixture that instantiates every partial the common library ships")]
[group('test')]
test-library jobs='':
    just _unittest-suites '{{ jobs }}' '{{ fixture }}'

# Evaluate every chart's Prometheus rules against synthetic series with promtool.
#
# `helm unittest` can prove a chart emits a PrometheusRule; it cannot prove the PromQL inside it is
# correct, and a rule that is syntactically valid but silently matches nothing is the failure mode
# this gate exists to catch. So the rules are run: fed fabricated series and checked for whether
# each alert fires when it should and stays quiet when it should not.
#
# Two forms are checked per chart, because a chart ships one and installs the other:
#
#   raw       `charts/<chart>/rules/*.yml` as committed, carrying the scope placeholder. This is
#             what a reader edits.
#   rendered  the PrometheusRule as `helm template` produces it, with the placeholder replaced by a
#             real `namespace="..."` matcher. This is what a cluster evaluates, and it is a
#             different string — so validating only the raw form leaves the substitution untested.
#
# Charts are discovered, not listed: any chart with a `rules/` directory is picked up, and the
# static audit fails the run if one grows rules without a matching suite at
# `charts/<chart>/rules-tests/`.
[doc("Evaluate every chart's Prometheus rules against synthetic series with promtool")]
[group('test')]
test-rules chart='':
    #!/usr/bin/env bash
    set -euo pipefail
    {{ resolve_python }}

    # The static audit covers every chart at once, including those with dashboards but no rules.
    echo "==> auditing rules, runbooks, dashboards and test coverage"
    "$python" {{ scripts }}/audit-observability.py --charts {{ charts }}

    staging="$(mktemp -d)"
    trap 'rm -rf "$staging"' EXIT

    found=0
    for dir in {{ charts }}/*/; do
      name="$(basename "$dir")"
      if [ -n '{{ chart }}' ] && [ "$name" != '{{ chart }}' ]; then
        continue
      fi
      compgen -G "${dir}rules/*.yml" >/dev/null || continue
      found=1

      suite="${dir}rules-tests"
      work="${staging}/${name}"
      mkdir -p "$work"

      echo "==> ${name}: staging rules"
      cp "${dir}"rules/*.yml "$work/"

      # How to render *this* chart with its rules enabled is the chart's business: which values
      # switch the PrometheusRule on, and which credentials a validator insists on before it will
      # render at all, differ per chart. The suite supplies them, so nothing chart-specific lives
      # here.
      render_values=""
      if [ -f "${suite}/render-values.yaml" ]; then
        render_values="${suite}/render-values.yaml"
      fi

      just render-chart "$name" "${work}/rendered-manifest.yaml" \
        '{{ rules_namespace }}' "$render_values"

      "$python" {{ scripts }}/extract-prometheus-rules.py \
        --manifest "${work}/rendered-manifest.yaml" \
        --output "${work}/rendered.rules.yml" \
        --render-values "${suite}/render-values.yaml"

      cp "$suite"/*_test.yml "$work/"

      rule_files=()
      for file in "${dir}"rules/*.yml; do rule_files+=("$(basename "$file")"); done
      test_files=()
      for file in "$suite"/*_test.yml; do test_files+=("$(basename "$file")"); done

      # The Prometheus image runs as `nobody`, while `mktemp -d` creates a directory only its owner
      # can enter. Docker Desktop's bind mounts ignore unix permissions, so this is invisible on
      # Windows and macOS and fails on a Linux CI runner with `permission denied`.
      chmod -R a+rX "$work"

      # Docker needs a native path for the bind mount. Under Git Bash the staging directory is an
      # MSYS path (`/tmp/...`) that the daemon cannot resolve, so it is translated; on Linux
      # `cygpath` is absent and the path is already correct.
      mount="$work"
      if command -v cygpath >/dev/null 2>&1; then
        mount="$(cygpath -w "$work")"
      fi

      echo "==> ${name}: checking rule syntax, committed and rendered"
      MSYS_NO_PATHCONV=1 docker run --rm --entrypoint /bin/promtool \
        -v "${mount}:/w" -w /w '{{ prom_image }}' \
        check rules rendered.rules.yml "${rule_files[@]}"

      echo "==> ${name}: evaluating rules against synthetic series"
      MSYS_NO_PATHCONV=1 docker run --rm --entrypoint /bin/promtool \
        -v "${mount}:/w" -w /w '{{ prom_image }}' \
        test rules "${test_files[@]}"
    done

    if [ "$found" -eq 0 ]; then
      echo "==> no chart ships Prometheus rules; nothing to evaluate"
    fi

# Run one end-to-end driver: a chart's own programs, or its release as a whole, against the real
# application.
#
# Every other gate renders a chart and inspects the result. This one runs what the chart renders
# against the images `values.yaml` pins, which is the only way to test the parts of a chart that
# are a program rather than a manifest, or the compatibility between images it pins side by side —
# and so it is per-chart by nature. A driver lives at `.github/scripts/e2e/<driver>.sh`, named
# after its chart, with a suffix when one chart has several (`paperless-ngx-tika`), so CI can run
# each as its own job. Charts without one are covered by the render, lint, unit-test and install
# gates and need nothing here.
[doc("Run one end-to-end driver, e.g. `paperless-ngx` or `paperless-ngx-tika`, against the real application")]
[group('test')]
test-e2e driver:
    bash {{ scripts }}/e2e/{{ driver }}.sh

# chart-testing install & upgrade for one chart, or every chart that changed. Needs a Kubernetes
# cluster.
#
# `--upgrade` is what makes this an upgrade test rather than only an install test: for every changed
# chart, `ct` first installs the revision on the target branch and then upgrades it in place to the
# revision under test. That is the only check here that exercises a live object being patched, so it
# is the one that can see the whole class of immutable-field rejections — on any kind, not just the
# StatefulSet spec `just check-immutable` diffs. It skips charts whose major version was bumped,
# where a breaking change is declared rather than accidental.
#
# The old revision's ci/ values files drive the install, and the same paths are then used for the
# upgrade. `--skip-missing-values` skips the ones the new revision renamed or removed, which would
# otherwise fail with nothing to upgrade with.
#
# A chart added by the branch has no revision on the target branch to upgrade *from*, and `ct` does
# not exempt that case the way it exempts a major-version bump: it checks the previous revision out
# and builds the chart's dependencies there before it ever notices the chart is new, so the whole
# run dies on a directory that was never supposed to exist. The changed charts are therefore
# partitioned by whether they exist on the target branch, and only the pre-existing ones are put
# through `--upgrade`; new charts get a plain install, which is the entire test that is meaningful
# for them.
#
# `chart` restricts this to a single chart, so CI can fan a matrix out per changed chart instead of
# installing every one of them, one at a time, inside a single job. Left empty it still installs
# everything that changed, for a local run of the whole gate.
[doc("chart-testing install & upgrade for one chart, or every changed chart; needs a Kubernetes cluster")]
[group('test')]
test-install chart='':
    #!/usr/bin/env bash
    set -euo pipefail

    charts=()
    if [ -n '{{ chart }}' ]; then
      charts=('{{ chart }}')
    else
      while read -r c; do
        [ -n "$c" ] || continue
        charts+=("$c")
      done < <(ct list-changed --config {{ configs }}/ct.yaml)
    fi

    existing=()
    added=()
    for c in "${charts[@]}"; do
      if git cat-file -e "{{ target_branch }}:${c}/Chart.yaml" 2>/dev/null; then
        existing+=("$c")
      else
        added+=("$c")
      fi
    done

    if [ "${#existing[@]}" -gt 0 ]; then
      names="$(IFS=,; echo "${existing[*]}")"
      echo "==> install & upgrade: ${names}"
      # The wrapper failing makes ct skip the upgrade test, not fail, so an empty list fails here.
      [ -n '{{ libraries }}' ] || { echo "error: \`libraries\` is empty; ct's previous revision cannot be built" >&2; exit 1; }
      # ct builds the previous revision's dependencies itself and cannot build the libraries'
      # own; the wrapper does. Without it the old revision fails to render and ct skips the
      # upgrade test while still passing. See the wrapper's header.
      PATH="{{ justfile_directory() }}/{{ scripts }}/ct-helm:${PATH}" CT_LIBRARIES='{{ libraries }}' \
        ct install --config {{ configs }}/ct.yaml --upgrade --skip-missing-values --charts "$names"
    fi

    if [ "${#added[@]}" -gt 0 ]; then
      names="$(IFS=,; echo "${added[*]}")"
      echo "==> install (new chart, no previous revision): ${names}"
      ct install --config {{ configs }}/ct.yaml --charts "$names"
    fi

    if [ "${#existing[@]}" -eq 0 ] && [ "${#added[@]}" -eq 0 ]; then
      echo "==> no chart changed against {{ target_branch }}; nothing to install"
    fi
