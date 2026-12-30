# EKS Auto Mode compute and storage

Import `catalog/k8s/eks-auto-mode`, `catalog/aws/eks-snapshot-controller`
and `catalog/k8s/eks` in one stack. Use the same AWS region for the
cluster and the controller. Apply `aws/network` and `aws/eks` first.
The component reads the private subnet IDs, cluster security group, node
role and disk key from EKS state. A missing customer-managed disk key
prevents rendering (D17).

Use the pinned Helm, Helmfile, jq and OPA on PATH. This command checks
both releases against the offline fixture.

```sh
./scripts/test-eks-auto-mode.sh --render
```

## Bootstrap in an adopter deployment

Use a kubeconfig for the private cluster created by this stack. Compare
the current API endpoint with the `aws/eks` output before syncing. The
stack supplies state and kubeconfig selects the target. Preserve existing
settings if migrating ownership of the `kube-system/amazon-vpc-cni`
ConfigMap. Helm refuses an existing unmanaged object.

Check `kubectl get storageclass` first. Resolve any other default before
installing `catalog-gp3`. Existing bound claims keep their storage class.
The new default uses Auto Mode's EBS driver with the NodeClass disk key
and waits for a consumer to select the volume's zone. Changes to the key
require a new StorageClass and a migration plan for existing volumes.

Set `STACK` to your stack name. Run the first release separately on a new
cluster. The add-on needs a schedulable pool, and the snapshot class needs
the CRDs that the add-on provides.

```bash
set -euo pipefail
component=k8s/eks-auto-mode
base='--selector name=eks-auto-mode'
atmos helmfile template "$component" -s "$STACK" --global-options "$base" |
  ./scripts/policy.sh eks-storage "$STACK"
atmos helmfile sync "$component" -s "$STACK" --global-options "$base"
kubectl wait --for=condition=Ready nodeclass.eks.amazonaws.com/catalog --timeout=5m
kubectl wait --for=condition=Ready nodepool.karpenter.sh/catalog-system nodepool.karpenter.sh/catalog-general --timeout=5m
atmos terraform plan aws/eks-snapshot-controller -s "$STACK"
atmos terraform apply aws/eks-snapshot-controller -s "$STACK"
kubectl wait --for=condition=Established crd/volumesnapshotclasses.snapshot.storage.k8s.io --timeout=5m
atmos helmfile sync "$component" -s "$STACK" --global-options '--selector name=eks-snapshot-class'
```

EKS selects the compatible default add-on version at creation. Review it
when upgrading the cluster. Once the CRDs exist, an unfiltered Helmfile
sync manages both releases. During teardown, remove snapshots and PVCs
while their controllers are available. Remove the snapshot class release
before the controller and the pools last.

## Scheduling and isolation

The system pool reserves capacity for pods tolerating CriticalAddonsOnly.
The general pool accepts ordinary workloads. Both use on-demand Linux amd64
instances and the same NodeClass with 80 GiB encrypted ephemeral disks.
DefaultAllow enables standard network policy enforcement with event logs.
Pods remain unrestricted until selected by a NetworkPolicy. Namespace
default-deny policies belong to ADR 0001 step 6.

## First deployment checks

The default Floci EKS mock has no Kubernetes API. The separate
[isolated job](../../../../docs/ci-emulators.md#isolated-eks-on-floci) checks
the first release with a server-side dry run against Floci's k3s cluster.
In an adopter cluster, check both NodePools and the NodeClass report Ready,
schedule a workload, and verify its node's subnet, security group and EBS
key. Confirm a deny policy blocks a test client, an explicit allow restores
access and the agent records the events. Verify the controller ConfigMap
survives reconciliation.

Verify the controller is running in `kube-system`. Bind a PVC with a test
pod, confirm the volume uses the disk key, then create a VolumeSnapshot
using `catalog-ebs`. Wait for `readyToUse` and restore to another PVC.
The class is labelled for Velero. Its `Delete` policy removes the backing
snapshot when the VolumeSnapshot is deleted. Regional snapshots alone
do not provide cross-region recovery.
