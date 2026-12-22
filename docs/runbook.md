# Runbook: secure-service

Replace the namespace and name if yours differ.

## ServiceDown

**What it means:** Prometheus has not reached a healthy pod for a minute. Users are seeing a full outage.

1. See what is running:

   ```bash
   kubectl -n golden-path-demo get deployment,hpa,pods
   ```

2. Match what you see:

   | You see | Likely cause | Do this |
   | --- | --- | --- |
   | `0/0` ready | Someone scaled it to zero. The autoscaler switches off at zero and Argo CD does not manage the count, so **nothing will fix this for you** | `kubectl -n golden-path-demo scale deployment/secure-service --replicas=2` |
   | `ImagePullBackOff` | Wrong image, or the registry is down | Revert the last change to `developer.yaml` |
   | `CrashLoopBackOff` | The new version fails to start | Read `kubectl -n golden-path-demo logs deployment/secure-service --previous`, then revert |
   | `Pending` | No room in the cluster | Check `kubectl describe pod` and add nodes |
   | No pods, with policy errors in the events | The policy is refusing them | Fix the setting it names. Do not switch the policy off |
   | Pods ready, alert still firing | Monitoring cannot reach them | Check the network policy allows the `observability` namespace |

3. Confirm the alert clears. It should take about a minute.

## ErrorBudgetBurning

**What it means:** the target is 99.5% of requests succeeding, which allows about 3.6 hours of full failure in 30 days. Errors are using that up too quickly.

- **Fast** (critical): a month's allowance would be gone in about two days. Act now.
- **Slow** (warning): it would be gone in about five days. Look at it today.

1. Check whether it started with a release: `argocd app history secure-service`. If it did, revert that change in Git.
2. If not, read the logs for the failing requests, then check anything the service depends on.
3. Afterwards, write down what happened and what would have caught it sooner.
