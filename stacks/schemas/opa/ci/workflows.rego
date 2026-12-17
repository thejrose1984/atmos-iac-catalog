# Workflow rule (ADR 0001, D7; docs/ci-emulators.md). CI never touches a real
# cloud, never merges, and every workflow runs with the least it needs.
#
# Input, one workflow at a time (scripts/check-workflows.sh builds it):
#   {
#     "path":        ".github/workflows/<name>.yml",
#     "content":     "<the file's text>",
#     "live_deploy": ["<paths listed in .github/live-deploy-workflows.yaml>"]
#   }
# The file is parsed here, so path-based exceptions match the real path.
# `deny` is the set of violations; an empty set passes. The exceptions file
# can't waive this rule.

# METADATA
# scope: package
# title: Workflow rule
# custom:
#   controls: [CC8.1, change-control]
package ci.workflows

import rego.v1

wf := yaml.unmarshal(input.content)

name := regex.replace(input.path, `^.*/`, "")

live_deploy if input.path in object.get(input, "live_deploy", [])

jobs := object.get(wf, "jobs", {})

# --- Exceptions, each matched by workflow path (D10) ------------------------

# ai.yml: the review-pr job posts comments; the resolve-comments job resolves
# the bot's own threads, which GitHub refuses without contents: write.
allowed_write(job, scope) if {
	name == "ai.yml"
	job == "review-pr"
	scope == "pull-requests"
}

allowed_write(job, scope) if {
	name == "ai.yml"
	job == "resolve-comments"
	scope in {"contents", "pull-requests"}
}

# Jobs that open tracking issues: upstream-drift (D5) and the scanner's
# daily run on main (D10).
issue_writers := {"upstream-drift.yml", "scan.yml"}

allowed_write(_, "issues") if name in issue_writers

# A fork's listed deploy workflows may request OIDC tokens (D7).
allowed_write(_, "id-token") if live_deploy

app_token_workflows := {"release-please.yml"}

# --- Permissions -------------------------------------------------------------

deny contains msg if {
	not "permissions" in object.keys(wf)
	msg := sprintf("%s: no top-level permissions block; add one (permissions: {} or read scopes)", [input.path])
}

# permission blocks: [job name or "<top>", block]
blocks contains ["<top>", wf.permissions] if "permissions" in object.keys(wf)

blocks contains [job, def.permissions] if {
	some job, def in jobs
	"permissions" in object.keys(def)
}

deny contains msg if {
	some [job, block] in blocks
	block == "write-all"
	msg := sprintf("%s: %s grants write-all", [input.path, job])
}

deny contains msg if {
	some [job, block] in blocks
	is_object(block)
	some scope, level in block
	level == "write"
	not allowed_write(job, scope)
	msg := sprintf("%s: %s grants %s: write, which no exception allows (D7, D10)", [input.path, job, scope])
}

# --- Triggers ----------------------------------------------------------------

triggers contains t if {
	is_string(wf.on)
	t := wf.on
}

triggers contains t if {
	is_array(wf.on)
	some t in wf.on
}

triggers contains t if {
	is_object(wf.on)
	some t, _ in wf.on
}

deny contains msg if {
	"pull_request_target" in triggers
	msg := sprintf("%s: triggers on pull_request_target, which runs fork code with this repo's secrets", [input.path])
}

# --- Steps and actions -------------------------------------------------------

steps contains [job, step] if {
	some job, def in jobs
	some step in object.get(def, "steps", [])
}

# Every `uses:`: steps, and jobs that call reusable workflows.
uses contains [job, ref] if {
	some [job, step] in steps
	ref := step.uses
}

uses contains [job, ref] if {
	some job, def in jobs
	ref := def.uses
}

deny contains msg if {
	some [job, ref] in uses
	not startswith(ref, "./")
	not startswith(ref, "docker://")
	not regex.match(`@[0-9a-f]{40}$`, ref)
	msg := sprintf("%s: %s uses %s; pin actions by full commit SHA (D7)", [input.path, job, ref])
}

deny contains msg if {
	some [job, ref] in uses
	startswith(ref, "docker://")
	not regex.match(`@sha256:[0-9a-f]{64}$`, ref)
	msg := sprintf("%s: %s uses %s; pin images by digest (D16)", [input.path, job, ref])
}

# Every other image a workflow names: job containers, service containers, an
# `image` input to a step (the local setup-atmos action takes one) and matrix
# values that feed those. An expression (`${{ matrix.image }}`) is checked
# where its value is written.
images contains [job, ref] if {
	some job, def in jobs
	c := object.get(def, "container", null)
	is_string(c)
	ref := c
}

images contains [job, ref] if {
	some job, def in jobs
	ref := object.get(def, "container", {}).image
}

images contains [job, ref] if {
	some job, def in jobs
	some svc in object.get(def, "services", {})
	ref := svc.image
}

images contains [job, ref] if {
	some [job, step] in steps
	ref := object.get(step, "with", {}).image
}

images contains [job, ref] if {
	some job, def in jobs
	some entry in object.get(object.get(object.get(def, "strategy", {}), "matrix", {}), "include", [])
	ref := entry.image
}

deny contains msg if {
	some [job, ref] in images
	is_string(ref)
	not contains(ref, "${{")
	not regex.match(`@sha256:[0-9a-f]{64}$`, ref)
	msg := sprintf("%s: %s uses image %s; pin images by digest (D16)", [input.path, job, ref])
}

cloud_login_actions := {
	"aws-actions/configure-aws-credentials",
	"azure/login",
	"google-github-actions/auth",
}

deny contains msg if {
	some [job, ref] in uses
	action := lower(split(ref, "@")[0])
	action in cloud_login_actions
	not live_deploy
	msg := sprintf("%s: %s logs in to a cloud with %s; CI runs on emulators only (D7)", [input.path, job, action])
}

deny contains msg if {
	some [job, ref] in uses
	split(ref, "@")[0] == "actions/create-github-app-token"
	not name in app_token_workflows
	msg := sprintf("%s: %s mints a GitHub App token; only release-please.yml may (D10)", [input.path, job])
}

deny contains msg if {
	some [job, ref] in uses
	regex.match(`(?i)auto-?merge`, ref)
	msg := sprintf("%s: %s uses an auto-merge action (%s); no workflow merges (D10)", [input.path, job, ref])
}

# --- Text checks (scripts, expressions) --------------------------------------

merge_patterns := [
	`gh\s+pr\s+merge`,
	`enablePullRequestAutoMerge`,
	`mergePullRequest`,
	`/pulls/[^/\s]+/merge`,
]

deny contains msg if {
	some p in merge_patterns
	regex.match(p, input.content)
	msg := sprintf("%s: merges a PR or turns on auto-merge (matched %q); no workflow merges (D10)", [input.path, p])
}

cred_prefix := `(AWS|ARM|AZURE|GOOGLE|GCP|CLOUDSDK)_[A-Za-z0-9_]*`

deny contains msg if {
	some m in regex.find_n(sprintf(`(secrets|vars)\.%s`, [cred_prefix]), input.content, -1)
	msg := sprintf("%s: reads %s, named like a cloud credential (D7)", [input.path, m])
}

deny contains msg if {
	some m in regex.find_n(sprintf(`(secrets|vars)\[\s*['"]%s['"]\s*\]`, [cred_prefix]), input.content, -1)
	msg := sprintf("%s: reads %s, named like a cloud credential (D7)", [input.path, m])
}

deny contains msg if {
	regex.match(`toJSON\(\s*(secrets|vars)\s*\)`, input.content)
	msg := sprintf("%s: serializes every secret or variable with toJSON (D7)", [input.path])
}

# --- Cloud endpoints point only at a local emulator -------------------------

endpoint_var := `^(AWS_ENDPOINT_URL(_[A-Z0-9_]+)?|ARM_METADATA_HOSTNAME|ARM_ENDPOINT|AZURE_[A-Z_]*ENDPOINT[A-Z_]*|GOOGLE_[A-Z_]*_CUSTOM_ENDPOINT|CLOUDSDK_API_ENDPOINT_OVERRIDES_[A-Z_]+)$`

local_endpoint := `^(https?://)?(localhost|127\.0\.0\.1|\[::1\]|host\.docker\.internal|floci(-az|-gcp)?|([a-z0-9-]+\.)*localhost\.floci\.io)(:[0-9]+)?(/.*)?$`

env_blocks contains ["<top>", wf.env] if is_object(object.get(wf, "env", null))

env_blocks contains [job, def.env] if {
	some job, def in jobs
	is_object(object.get(def, "env", null))
}

env_blocks contains [job, step.env] if {
	some [job, step] in steps
	is_object(object.get(step, "env", null))
}

deny contains msg if {
	some [job, env] in env_blocks
	some k, v in env
	regex.match(endpoint_var, k)
	not regex.match(local_endpoint, sprintf("%v", [v]))
	msg := sprintf("%s: %s sets %s=%v; cloud endpoints may point only at a local emulator (D7)", [input.path, job, k, v])
}

# `export AWS_ENDPOINT_URL=...` or `AWS_ENDPOINT_URL=... cmd` inside a script.
deny contains msg if {
	some [job, step] in steps
	is_string(object.get(step, "run", null))
	some m in regex.find_all_string_submatch_n(`\b(AWS_ENDPOINT_URL(?:_[A-Z0-9_]+)?|ARM_METADATA_HOSTNAME|ARM_ENDPOINT)=["']?([^"'\s;]+)`, step.run, -1)
	not regex.match(local_endpoint, m[2])
	msg := sprintf("%s: %s sets %s=%s in a script; cloud endpoints may point only at a local emulator (D7)", [input.path, job, m[1], m[2]])
}
