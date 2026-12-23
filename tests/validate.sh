#!/usr/bin/env bash
# Checks what the chart promises: every secure default is present, and developers
# cannot weaken one. Needs only Helm. The policies and alerts are tested in CI by the
# shared Kubernetes workflow.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
chart="${root}/charts/secure-service"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

command -v helm >/dev/null || { echo "Install Helm first." >&2; exit 1; }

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
