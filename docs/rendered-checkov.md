# Advisory checks on rendered Kubernetes objects

Run `atmos catalog checkov` from the repository root. Both pinned Atmos
versions run it independently in validate CI. Tool and wheel installation need
network access before the scan. The offline fixture needs no cloud
account, cluster, Helm repository, or Prisma credentials.

The typed Starlark step captures stdout from one
`atmos helmfile template k8s/eks-auto-mode -s ci-use1-test`. No selector
means both releases. Helmfile evaluates the fixture values through
`values.yaml.gotmpl` and the chart. The pilot checks the inventory of
one-line JSON objects in the YAML stream and gives the original stream
to Checkov with only the Kubernetes framework enabled. The existing
render lint independently checks the values against the stack.

## Pinned scanner distribution

The [floor](https://github.com/thejrose1984/atmos-iac-catalog/actions/runs/52986639224/job/164058674321)
and [use](https://github.com/thejrose1984/atmos-iac-catalog/actions/runs/52986639224/job/164058674403)
runners both received HTTP 404 installing the Aqua package for 3.4.20
(`checkov_linux_X86_64.zip`). Under the proposed D5 exception
`checkov-wheel-install` (expires 2027-01-29), Atmos installs pinned uv.
Before rendering, uv uses local CPython 3.12 on Linux x86_64 to install
only hash-verified wheels into the temporary directory. The toolchain
watches uv and the drift job compares the scanner pin with PyPI.
Return to the direct Aqua dependency once its archive works on both pins.

To update [the lock](../scripts/atmos/checkov.txt), resolve the exact
Checkov version with `uv pip compile --generate-hashes --only-binary :all:`
on the runner platform. Retain the SHA-256 for each selected wheel, including
dependencies. Review package and hash changes and verify a fresh install
through this command on both pins. Other Python ABIs and platforms are
outside the pilot and may fail installation.

## Why a typed step

Checked the following paths at both
[1.235.0](https://github.com/cloudposse/atmos/tree/v1.235.0) and
[1.235.1](https://github.com/cloudposse/atmos/tree/v1.235.1).

- [The Checkov kind](https://github.com/cloudposse/atmos/blob/v1.235.1/pkg/hooks/kinds/checkov/kind.go#L26-L40)
  scans the component directory, soft-fails and writes SARIF. For Helmfile
  that directory contains source templates.
- [Ordinary Helmfile execution](https://github.com/cloudposse/atmos/blob/v1.235.0/internal/exec/helmfile.go#L499-L525)
  passes combined stdout and stderr to the after callback. The
  [hook command](https://github.com/cloudposse/atmos/blob/v1.235.1/pkg/hooks/command_engine.go#L686-L710)
  exports paths for the hook's own output and inherits process stdin
  (line 267). It supplies no rendered manifest file. Replacing the scanner
  arguments alone cannot give it the original clean stream.

Move to a native hook when both pins can hand off a private, stdout-only
render once, validate coverage and safely report incomplete scans. The
shared report helper echoes subprocess output, so this step uses Atmos
CI summaries and annotations directly. It captures both streams, isolates
the component copy, generated values and scan files in a private temporary
directory and defers cleanup. Only counts and validated rule IDs reach CI.
No report artifacts or uploads. The scanner gets an isolated environment,
with downloads, external module fetching and results upload disabled.

## Reading the results

The six-object baseline has one passing check, `CKV_K8S_21` on the
ConfigMap outside the default namespace. Zero failures does not establish
coverage of NodeClass, two NodePools, StorageClass or VolumeSnapshotClass.
Keep the existing storage policy, Gatekeeper, Trivy and isolated EKS tests.

A separate synthetic privileged Pod must trigger `CKV_K8S_16`. It is never
deployed or counted as a fixture finding. Empty input and malformed trailing
data exercise the parser on every run. A missing tool, failed render,
unexpected inventory, scanner error, skipped checks, parse errors or no
checks means **incomplete**. Inspect the install and command steps even
when the advisory job is allowed to fail. Actual policy findings are
reported without failing the command.

Before requiring any rule, add representative workload releases and paired
compliant and violating renders for each candidate, starting with
`CKV_K8S_16`. Verify stable results on both pins, account for unsupported
kinds, review false positives and agree on ownership and expiring exceptions.
A required gate must fail on incomplete input or execution as well.

## Separate Terraform triage

The independent AWS source benchmark on `08e1bfb` with PyPI Checkov
3.4.20 reported 121 passes, nine failures and one test fixture parse
error. Trivy config reported three LOW findings. These counts use different
rule sets. Reproduce and isolate the fixture parse error, compare each
finding by resource and intent with Trivy and plan policy, then review
actionable gaps separately. No Terraform hook, suppression or gate change.
