# Components

Terraform / OpenTofu **root modules** live here — one directory per component
(e.g. `components/terraform/vpc/`). Following the Single Responsibility
Principle, each component is the smallest reusable unit of infrastructure.

This catalog currently has **no components** — it is scaffolding. Components are
added either by:

- **Authoring** a new root module directly here, or
- **Vendoring** a canonical upstream module via `atmos vendor pull`
  (see [`../../docs/vendoring.md`](../../docs/vendoring.md)).

Components are kept engine-agnostic. CI validates each one under **both**
OpenTofu and Terraform automatically once it exists — no workflow changes needed.
