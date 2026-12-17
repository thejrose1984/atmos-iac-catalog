# Security policy

## Supported versions

Only the latest release gets security fixes. Adopters take the catalog by
release tag, or by merging a release into their fork, so a fix reaches you
when you move to the release that carries it.

## Reporting a vulnerability

Report it privately through GitHub's
[private vulnerability reporting](https://github.com/thejrose1984/atmos-iac-catalog/security/advisories/new),
not in a public issue or pull request.

Include what's affected (a component, policy, workflow or document), how to
reproduce it, and what an attacker could do with it. You'll get an
acknowledgement within a week.

A confirmed vulnerability is fixed in a patch release and published as a
GitHub security advisory, crediting you unless you'd rather not be named.

## Scope

In scope: anything in this repository, including the components, the OPA
policies and Gatekeeper constraints, the workflows, and the defaults the
catalog ships.

Out of scope: an adopter's own deployment, and vulnerabilities in upstream
projects the catalog uses (report those upstream; we'll pick up the fix).
The catalog never deploys to a real cloud, so there are no live systems to
test.
