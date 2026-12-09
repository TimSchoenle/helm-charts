# Upgrading the discord-alertmanager chart

Migration notes, newest first. Only the versions listed here need anything beyond
`helm upgrade`; everything in between is an image or dependency bump. The chart is still `0.x`,
so a breaking change moves the minor version.

| Version | Applies to | Step |
|---|---|---|
| [0.5.0](#050) | releases with `podDisruptionBudget.enabled=true` and `minAvailable` at or above `replicaCount` | set `minAvailable: null` (the budget becomes `maxUnavailable: 1`) or run more replicas |
| [0.5.0](#050) | releases with a `nameOverride` and alerting rules of their own that copied the chart's `job` matcher | match `job` exactly, as the chart's rules now do |

## 0.5.0

**The PodDisruptionBudget is validated.** A budget whose `minAvailable` is at or above a fixed
`replicaCount` (no autoscaling) is now refused at render time: no eviction can ever satisfy it,
so every node drain that reaches the pod blocks until someone deletes it by hand. With the
defaults (`minAvailable: 1`, `replicaCount: 1`) that is every release that enabled the budget
without touching anything else, so `helm upgrade` on such a release fails with the reason named.
Set `podDisruptionBudget.minAvailable: null`, which renders `maxUnavailable: 1`, or raise
`replicaCount`.

The other budget changes need nothing from you: a budget carrying both fields is refused by the
chart rather than by the API server; with both `null` the chart renders `maxUnavailable: 1`, as
before; `maxUnavailable` now defaults to `null`; and an explicit `0` is rendered as written.

**The alerting rules follow `nameOverride`.** The ServiceMonitor sets `job` to the chart name or
`nameOverride`, while the rules matched `job=~".*discord-alertmanager.*"`, so under an override
the Down alert matched nothing and `DiscordAlertmanagerAbsent` fired for as long as the release
ran. Under an override the rules now match `job` exactly; without one they are unchanged.
