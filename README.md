# Platform golden paths

[![Golden path](https://github.com/DevOpsDerek/platform-golden-paths/actions/workflows/golden-path.yml/badge.svg)](https://github.com/DevOpsDerek/platform-golden-paths/actions/workflows/golden-path.yml)

A golden path is the easy, supported way to run something. This one runs a web service on Kubernetes. A team supplies an image and a few settings. Security, scaling, availability and alerts are already done.

## What a team writes

This is the whole file:

```yaml
developer:
  replicas:
    min: 2
    max: 5
  image:
    repository: ghcr.io/stefanprodan/podinfo
    tag: "7.1.0"
    digest: ""
  servicePort: 9898
```

## What they get

| Included | What it does |
| --- | --- |
| **Locked-down containers** | No root, no extra privileges, read-only file system |
| **Network policy** | Only the same namespace and monitoring can call the service |
| **Autoscaling** | Two to ten copies, based on load |
| **Safe upgrades** | New pods must be ready before old ones stop, and node maintenance takes one at a time |
| **Alerts** | Pages for an outage or a fast rise in errors, and warns about a slow one, each with a [runbook](docs/runbook.md) |
| **Admission policy** | The cluster refuses anything that skips the rules, even outside this chart |

A setting the team is not meant to change is rejected before it reaches the cluster.

## How it fits together

```mermaid
flowchart LR
    team[Team values] --> chart
    platform[Platform values] -->|always win| chart[Helm chart]
    chart -->|Argo CD| admit{Kyverno policy}
    admit -->|meets the rules| run[Running service]
    admit -->|does not| refuse[Refused]
    run --> alerts[Alerts and runbook]
```

To see it running with Argo CD, Prometheus and a rehearsed outage, use the [local platform lab](https://github.com/DevOpsDerek/kind-argocd-platform-lab).

## How it is tested

Every pull request:

- renders the chart, checks each default is present, and tries to weaken it
- runs the policy against pods that each break one rule
- replays healthy and failing traffic through the alerts
- installs it on a real cluster, then proves that an unsafe pod is refused and an outside caller is blocked

```bash
make validate                 # the chart's promises, needs only Helm
kyverno test tests/kyverno    # the policy, needs the Kyverno CLI
./tests/e2e/run.sh            # needs a kind cluster with Kyverno installed
```

The policy and alert tests run through my [shared Kubernetes workflow](https://github.com/DevOpsDerek/workflows/blob/main/docs/catalog.md#check-kubernetes). An optional [agent workflow](.github/workflows/runbook-check.md) can compare the alerts with the runbook each week and open an issue if they disagree. It is off by default and cannot change anything.

## Use it in your cluster

1. Fork this repository and change the repository address in `gitops/argocd/`.
2. Create the namespace and opt it in to the policy:

   ```bash
   kubectl create namespace golden-path-demo
   kubectl label namespace golden-path-demo platform/golden-path=enforced
   kubectl apply -f policies/kyverno/require-secure-workloads.yaml
   ```

3. Apply the Argo CD project, then the application:

   ```bash
   kubectl apply -f gitops/argocd/secure-service-project.yaml
   kubectl apply -f gitops/argocd/secure-service.yaml
   ```

You need Argo CD, Kyverno, a metrics server and the Prometheus Operator. Without the last one, set `platform.monitoring.enabled` to `false`.

For production, set `image.digest` so that what runs cannot change underneath you.

## Who owns what

| File | Owner |
| --- | --- |
| `gitops/values/secure-service/developer.yaml` | The service team |
| `gitops/values/secure-service/platform.yaml`, the chart and the policy | The platform team, through [CODEOWNERS](.github/CODEOWNERS) |

[Why it works this way](docs/adr/0001-golden-path-design.md) · [Runbook](docs/runbook.md)

## Licence

[MIT](LICENSE)
