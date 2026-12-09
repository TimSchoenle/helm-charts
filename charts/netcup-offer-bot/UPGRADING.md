# Upgrading the netcup-offer-bot chart

Migration notes, newest first. Only the versions listed here need anything beyond
`helm upgrade`; everything in between is an image or dependency bump.

| Version | Applies to | Step |
|---|---|---|
| [7.0.0](#700) | releases with `replicaCount` above 1 on a ReadWriteOnce data volume | go back to one replica, or move the data to a ReadWriteMany volume |

## 7.0.0

**More than one replica on a ReadWriteOnce data volume is refused.** A second pod cannot attach
a ReadWriteOnce claim on another node; it waits in `ContainerCreating` on a Multi-Attach error for
as long as the first one runs. Such a release used to install and then never finish rolling out;
`helm upgrade` now fails with the reason named instead.

For a claim the chart creates, the mode is `persistence.data.accessMode`. For an `existingClaim`
it is the claim's own `spec.accessModes`, read from the cluster during the render; where that read
finds nothing (`helm template`, `--dry-run=client`, a claim that does not exist yet) the render
goes through, since the chart cannot know the mode. Set `replicaCount: 1`, or use
`persistence.data.accessMode: ReadWriteMany` (or an `existingClaim` that offers it). A release with
`persistence.data.enabled=false` is not affected.
