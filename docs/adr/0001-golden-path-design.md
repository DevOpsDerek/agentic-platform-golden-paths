# ADR 0001: How the golden path is built

- **Status:** accepted
- **Date:** 2026-12-22

## Context

Teams want to ship a service without learning every Kubernetes security setting. The platform team wants those settings right every time, without reviewing every change by hand.

## Decisions

1. **Two sets of values, one small and one owned by the platform.** Platform values are applied last, so they always win. The chart rejects any setting it does not recognise.
2. **Enforce the same rules in the cluster.** The chart makes the safe way easy, and the policy makes the unsafe way fail, including for anyone who does not use the chart.
3. **Teams opt in by namespace.** Networking and storage components need privileges this policy refuses. Applying it to the whole cluster would stop them starting.
4. **At least two copies, always.** One copy means every node upgrade is an outage, so the chart refuses it.
5. **Alert on errors that users see,** measured against a target, rather than on CPU or memory. Two time windows stop brief blips paging anyone.

## Consequences

- A team with unusual needs must ask for a change to the golden path. That is a conversation worth having, and it improves the path for everyone.
- When the autoscaler sets the number of copies, Argo CD no longer does. If someone scales to zero, nothing puts it back. The `ServiceDown` alert exists because of this, and the lab rehearses it.
- Outgoing traffic is limited to DNS. A service that calls a database or an API needs a rule adding.

## Alternatives considered

- **A policy alone:** it tells teams what is wrong, but leaves them to work out what is right.
- **A chart alone:** easy to bypass.
