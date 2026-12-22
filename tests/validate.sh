#!/usr/bin/env bash
# Checks the chart and policies without a cluster. Needs Helm, the Kyverno CLI,
# promtool and yq.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
chart="${root}/charts/secure-service"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

for tool in helm kyverno promtool yq; do
  command -v "${tool}" >/dev/null || { echo "Install ${tool} first." >&2; exit 1; }
done

# Developer values first, then platform values, in the same order as Argo CD.
render() {
  helm template secure-service "${chart}" --namespace golden-path-demo \
    --values "${root}/gitops/values/secure-service/developer.yaml" "$@" \
    --values "${root}/gitops/values/secure-service/platform.yaml"
}

must_render() {
  local expected="$1"
  grep -qF -- "${expected}" "${work}/rendered.yaml" || { echo "FAIL: chart does not render '${expected}'" >&2; exit 1; }
}

must_reject() {
  local description="$1"
  cat > "${work}/bad.yaml"
  if helm template secure-service "${chart}" --values "${work}/bad.yaml" >/dev/null 2>&1; then
    echo "FAIL: the chart accepted ${description}" >&2
    exit 1
  fi
  echo "OK: refuses ${description}"
}

echo "== Chart"
helm lint --strict "${chart}"
render > "${work}/rendered.yaml"
for expected in 'runAsNonRoot: true' 'type: RuntimeDefault' 'allowPrivilegeEscalation: false' \
  'readOnlyRootFilesystem: true' '- ALL' 'automountServiceAccountToken: false' \
  'livenessProbe:' 'readinessProbe:' 'startupProbe:' 'kind: NetworkPolicy' \
  'kind: HorizontalPodAutoscaler' 'kind: PodDisruptionBudget' 'kind: ServiceMonitor' 'kind: PrometheusRule'; do
  must_render "${expected}"
done
echo "OK: every secure default is present"

echo "== Developers cannot weaken it"
cat > "${work}/override.yaml" <<'EOF'
platform:
  containerSecurityContext:
    runAsNonRoot: false
    runAsUser: 0
    capabilities:
      add: [NET_ADMIN]
EOF
render --values "${work}/override.yaml" > "${work}/overridden.yaml"
diff "${work}/rendered.yaml" "${work}/overridden.yaml"
echo "OK: platform values win over developer values"

must_reject "a security setting under developer values" <<'EOF'
developer:
  containerSecurityContext:
    runAsNonRoot: false
EOF
must_reject "a single replica" <<'EOF'
developer:
  replicas:
    min: 1
EOF
must_reject "running as root" <<'EOF'
platform:
  containerSecurityContext:
    runAsUser: 0
EOF
must_reject "a missing service account" <<'EOF'
platform:
  serviceAccount:
    create: false
    name: ""
EOF

echo "== Admission policy"
NO_COLOR=1 kyverno test "${root}/tests/kyverno" | tee "${work}/policy.txt"
# Kyverno counts a rule that never ran as a pass. Only the four results for the
# system pod should be excluded, so any more means the policy is not being tested.
excluded="$(grep -c Excluded "${work}/policy.txt" || true)"
if [[ "${excluded}" -ne 4 ]]; then
  echo "FAIL: ${excluded} results were excluded, but only 4 should be" >&2
  exit 1
fi
# The chart must pass the policy that it will meet in the cluster.
yq '.metadata.namespace = "golden-path-demo"' "${work}/rendered.yaml" > "${work}/namespaced.yaml"
kyverno apply "${root}/policies/kyverno/require-secure-workloads.yaml" \
  --resource "${work}/namespaced.yaml" --values-file "${root}/tests/kyverno/chart-values.yaml" | tee "${work}/apply.txt"
grep -Eq 'pass: [1-9][0-9]*, fail: 0, warn: 0, error: 0' "${work}/apply.txt"

echo "== Alerts"
yq 'select(.kind == "PrometheusRule") | .spec' "${work}/rendered.yaml" > "${work}/rules.yaml"
cp "${root}/tests/alerts/alerts_test.yaml" "${work}/"
promtool check rules "${work}/rules.yaml"
(cd "${work}" && promtool test rules alerts_test.yaml)
