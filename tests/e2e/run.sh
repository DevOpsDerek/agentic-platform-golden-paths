#!/usr/bin/env bash
# Installs the golden path on a throwaway cluster and proves its promises hold.
# Uses the current kubectl context, so only run it against a test cluster.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
namespace=golden-path-demo
failed=0

context="$(kubectl config current-context)"
[[ "${context}" == kind-* ]] || { echo "Refusing to run: '${context}' is not a kind cluster." >&2; exit 1; }

pass() { echo "OK: $1"; }
fail() { echo "FAIL: $1"; failed=1; }

kubectl create namespace "${namespace}" --dry-run=client -o yaml | kubectl apply -f -
kubectl label namespace "${namespace}" platform/golden-path=enforced --overwrite
kubectl apply -f "${root}/policies/kyverno/require-secure-workloads.yaml"
kubectl wait clusterpolicy/require-secure-workloads --for=condition=Ready --timeout=120s

echo "== The service runs under the policy"
helm upgrade --install secure-service "${root}/charts/secure-service" --namespace "${namespace}" \
  --values "${root}/gitops/values/secure-service/developer.yaml" \
  --values "${root}/gitops/values/secure-service/platform.yaml" \
  --set platform.monitoring.enabled=false --wait --timeout 5m
for _ in $(seq 1 30); do
  ready="$(kubectl -n "${namespace}" get deployment secure-service -o jsonpath='{.status.readyReplicas}')"
  [[ "${ready:-0}" -ge 2 ]] && break
  sleep 5
done
if [[ "${ready:-0}" -ge 2 ]]; then pass "the autoscaler keeps at least two replicas"; else fail "only ${ready:-0} replicas are ready"; fi

echo "== Unsafe pods are refused"
if kubectl -n "${namespace}" apply --dry-run=server -f "${root}/tests/kyverno/noncompliant-pod.yaml" >/tmp/refused.txt 2>&1; then
  fail "an unsafe pod was accepted"
elif grep -q require-secure-workloads /tmp/refused.txt; then
  pass "an unsafe pod is refused by the policy"
else
  cat /tmp/refused.txt
  fail "an unsafe pod was refused, but not by the policy"
fi

echo "== Only allowed callers can reach it"
# A pod that meets the policy and makes one request.
call_from() {
  local from="$1"
  kubectl -n "${from}" delete pod caller --ignore-not-found --wait >/dev/null
  kubectl -n "${from}" apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: caller
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  securityContext: { runAsNonRoot: true, runAsUser: 10001, seccompProfile: { type: RuntimeDefault } }
  containers:
    - name: caller
      image: ghcr.io/stefanprodan/podinfo:7.1.0
      command: [curl, -fsS, --max-time, "10", "http://secure-service.${namespace}.svc.cluster.local:9898/healthz"]
      securityContext:
        runAsNonRoot: true
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities: { drop: [ALL] }
        seccompProfile: { type: RuntimeDefault }
      resources:
        requests: { cpu: 10m, memory: 16Mi }
        limits: { cpu: 100m, memory: 64Mi }
EOF
  local phase=""
  for _ in $(seq 1 45); do
    phase="$(kubectl -n "${from}" get pod caller -o jsonpath='{.status.phase}')"
    [[ "${phase}" == Succeeded || "${phase}" == Failed ]] && break
    sleep 2
  done
  echo "${phase}"
}
kubectl create namespace outsider --dry-run=client -o yaml | kubectl apply -f - >/dev/null
inside="$(call_from "${namespace}")"
outside="$(call_from outsider)"
if [[ "${inside}" == Succeeded ]]; then pass "a pod in the same namespace can call it"; else fail "a pod in the same namespace could not call it (${inside})"; fi
if [[ "${outside}" == Failed ]]; then pass "a pod in another namespace cannot"; else fail "a pod in another namespace was not blocked (${outside})"; fi

echo "== Draining a node leaves one pod running"
allowed="$(kubectl -n "${namespace}" get pdb secure-service -o jsonpath='{.status.disruptionsAllowed}')"
if [[ "${allowed}" == 1 ]]; then pass "at most one pod can be evicted at a time"; else fail "disruption budget allows ${allowed}"; fi

exit "${failed}"
