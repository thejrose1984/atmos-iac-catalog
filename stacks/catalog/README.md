# Stack catalog

Each component's reusable configuration: its secure defaults, in
`stacks/catalog/<cloud>/<component>.yaml`, such as
[`aws/network.yaml`](aws/network.yaml). The code is in
`components/terraform/<cloud>/<component>/` (ADR 0001, D2).

A deploy stack imports an entry and fills in what only it knows:

```yaml
import:
  - catalog/aws/network
```

| Folder | What it holds |
|---|---|
| `aws/` | the AWS components' entries |
| `k8s/` | the clusters' entries, and `baseline.yaml`, the defaults every cluster shares (D3) |
| `emulator/` | the Floci emulators, images pinned by digest (D7) |

These files are imported, never deployed, so `atmos.yaml` leaves them out of
the top-level stacks.
