# Upgrading the cloudflare-access-webhook-redirect chart

Migration notes, newest first. Only the versions listed here need anything beyond
`helm upgrade`; everything in between is an image or dependency bump.

| Version | Applies to | Step |
|---|---|---|
| [7.0.0](#700) | releases with `podDisruptionBudget.enabled=true` and `minAvailable` at or above `replicaCount` | set `minAvailable: null` (the budget becomes `maxUnavailable: 1`) or run more replicas |

## 7.0.0

**The PodDisruptionBudget is validated.** A budget whose `minAvailable` is at or above a fixed
`replicaCount` (no autoscaling) is now refused at render time: no eviction can ever satisfy it,
so every node drain that reaches the pod blocks until someone deletes it by hand. With the
defaults (`minAvailable: 1`, `replicaCount: 1`) that is every release that enabled the budget
without touching anything else, so `helm upgrade` on such a release fails with the reason named.
Set `podDisruptionBudget.minAvailable: null`, which renders `maxUnavailable: 1`, or raise
`replicaCount`.

The other changes need nothing from you:

- A budget carrying both `minAvailable` and `maxUnavailable` is refused by the chart with a
  message, where the API server refused it before.
- With both fields `null` the chart renders `maxUnavailable: 1`, which is what a values file that
  nulled `minAvailable` got before, when `maxUnavailable` defaulted to `1`. The default for
  `maxUnavailable` is now `null`, so `--set podDisruptionBudget.enabled=true` alone no longer
  renders a budget with both fields.
- An explicit `0` for either field is rendered as written instead of being dropped.
