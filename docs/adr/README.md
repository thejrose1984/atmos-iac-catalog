# Architecture decision records

Significant, hard-to-reverse decisions about this catalog are recorded here, one
file per decision: `NNNN-short-title.md`, numbered in order. An ADR is not
edited after it is accepted. To change a decision, write a new ADR that
supersedes the old one, and set the old one's status to *Superseded by NNNN*.

An ADR can keep the runs and checks behind it in `NNNN-evidence.md`. That
file is append-only: a later run gets a new dated entry instead of changing
an old one.

Statuses: **Proposed** → **Accepted** | **Rejected**, then **Superseded**.

| ADR | Title | Status |
|---|---|---|
| [0001](0001-multi-cloud-secure-kubernetes.md) | Multi-cloud secure Kubernetes on catalog-owned IaC, Atmos-driven, with OPA-enforced SOC 2 and optional CIS Level 1 | Accepted |
| [0002](0002-retire-organization-tier.md) | Retire the AWS Organization components | Accepted |
