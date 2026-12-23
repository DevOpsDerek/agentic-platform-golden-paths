---
description: Check each week that the runbook still matches the alerts.
on:
  schedule: weekly on tuesday
  workflow_dispatch:
if: vars.AGENTS_ENABLED == 'true'
permissions:
  contents: read
engine: copilot
timeout-minutes: 15
inlined-imports: true
imports:
  - uses: DevOpsDerek/workflows/.github/workflows/shared/agentic/runbook-check.md@4129127596b5214154445017f398f0bae96ff173
    with:
      alerts: charts/secure-service/templates/monitoring.yaml
      runbook: docs/runbook.md
tools:
  github:
    toolsets: [repos]
    allowed: [get_file_contents]
---

Follow the imported runbook-check instructions.

The alert rules are a Helm template. Read `gitops/values/secure-service/platform.yaml`
and `charts/secure-service/values.yaml` for the target and other values they use.

The number of copies has a trap: the autoscaler stops working at zero, and Argo CD
does not manage the count. The runbook says so on purpose, and it is still true while
the chart leaves `replicas` out of the Deployment.
