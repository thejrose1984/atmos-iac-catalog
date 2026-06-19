# Deployable stacks

Top-level stacks that compose `catalog/*` imports into concrete
tenant/environment/stage configurations (per `name_pattern` in `atmos.yaml`).
`atmos validate stacks` and CI operate on whatever lives here.

Empty for now — this is a source catalog, not a live deployment. The directory
is kept so the structure (and `included_paths: deploy/**/*`) is explicit and
ready for the first stack.
