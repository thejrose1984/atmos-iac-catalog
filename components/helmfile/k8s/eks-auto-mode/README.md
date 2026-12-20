# EKS Auto Mode compute

Import `catalog/k8s/eks-auto-mode` alongside `catalog/k8s/eks`. Apply
`aws/network` and `aws/eks` first. The component reads the private subnet
IDs, cluster security group, node role and disk key from EKS state. A missing
customer-managed disk key prevents rendering (D17).

Use the pinned Helm, Helmfile and jq on PATH. To check the manifests offline:

```sh
atmos helmfile template k8s/eks-auto-mode -s ci-use1-test
```

For an adopter deployment, select the intended private cluster in kubeconfig
and verify the current context before running
`atmos helmfile sync k8s/eks-auto-mode -s <stack>`. The stack supplies state,
while kubeconfig determines the target. Check ownership of the
`kube-system/amazon-vpc-cni` ConfigMap first. Helm will refuse an existing
unmanaged object. Preserve any existing settings when migrating ownership.

The system pool reserves capacity for pods tolerating CriticalAddonsOnly.
The general pool accepts ordinary workloads. Both use on-demand Linux amd64
instances and the same NodeClass with 80 GiB encrypted ephemeral disks.
DefaultAllow enables standard network policy enforcement with event logs.
Pods remain unrestricted until selected by a NetworkPolicy. Namespace
default-deny policies belong to ADR 0001 step 6.

## First deployment checks

Floci runs k3s without the EKS controllers. Render only on the fixture.
In an adopter cluster, check both NodePools and the NodeClass report Ready,
schedule a workload, and verify its node's subnet, security group and EBS
key. Confirm a deny policy blocks a test client, an explicit allow restores
access and the agent records the events. Verify the controller ConfigMap
survives reconciliation. Snapshot support follows node provisioning in 3d.2.
