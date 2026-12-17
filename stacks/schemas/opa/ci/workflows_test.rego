package ci.workflows_test

import rego.v1

import data.ci.workflows

# A workflow that passes every rule.
good := `name: ok
on: pull_request
permissions:
  contents: read
jobs:
  build:
    runs-on: ubuntu-latest
    env:
      AWS_ACCESS_KEY_ID: test
      AWS_ENDPOINT_URL: http://localhost:4566
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - uses: ./.github/actions/local
      - run: AWS_ENDPOINT_URL=http://floci:4566 make plan
`

deny_for(content) := d if {
	d := workflows.deny with input as {"path": ".github/workflows/x.yml", "content": content}
}

deny_at(path, content) := d if {
	d := workflows.deny with input as {"path": path, "content": content}
}

denied(content, fragment) if {
	some msg in deny_for(content)
	contains(msg, fragment)
}

test_good_passes if {
	count(deny_for(good)) == 0
}

test_missing_permissions if {
	denied(
		`on: push
jobs: {}
`,
		"no top-level permissions",
	)
}

test_write_all if {
	denied(
		`on: push
permissions: write-all
jobs: {}
`,
		"write-all",
	)
}

test_job_write_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    permissions:
      contents: write
    steps: []
`,
		"contents: write",
	)
}

test_id_token_denied if {
	denied(
		`on: push
permissions:
  id-token: write
jobs: {}
`,
		"id-token: write",
	)
}

test_id_token_allowed_for_listed_deploy_workflow if {
	content := `on: push
permissions:
  id-token: write
jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - uses: aws-actions/configure-aws-credentials@0123456789abcdef0123456789abcdef01234567
`
	count(workflows.deny) == 0 with input as {
		"path": ".github/workflows/deploy.yml",
		"content": content,
		"live_deploy": [".github/workflows/deploy.yml"],
	}
}

ai_review := `on: pull_request
permissions: {}
jobs:
  review-pr:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      pull-requests: write
    steps: []
  resolve-comments:
    runs-on: ubuntu-latest
    permissions:
      contents: write
      pull-requests: write
    steps: []
`

test_ai_review_exceptions_allowed if {
	count(deny_at(".github/workflows/ai.yml", ai_review)) == 0
}

test_ai_review_exceptions_only_by_path if {
	count(deny_at(".github/workflows/other.yml", ai_review)) == 3
}

test_ai_review_contents_write_only_on_resolve if {
	content := replace(ai_review, "      contents: read\n", "      contents: write\n")
	some msg in deny_at(".github/workflows/ai.yml", content)
	contains(msg, "review-pr grants contents: write")
}

test_ai_review_top_level_write_denied if {
	content := replace(ai_review, "permissions: {}\n", "permissions:\n  pull-requests: write\n")
	some msg in deny_at(".github/workflows/ai.yml", content)
	contains(msg, "<top> grants pull-requests: write")
}

issues := `on: schedule
permissions:
  contents: read
  issues: write
jobs: {}
`

test_issue_writers_allowed if {
	count(deny_at(".github/workflows/upstream-drift.yml", issues)) == 0
	count(deny_at(".github/workflows/scan.yml", issues)) == 0
}

test_issue_write_denied_elsewhere if {
	some msg in deny_at(".github/workflows/validate.yml", issues)
	contains(msg, "issues: write")
}

test_pull_request_target_string if {
	denied(
		`on: pull_request_target
permissions: {}
jobs: {}
`,
		"pull_request_target",
	)
}

test_pull_request_target_list if {
	denied(
		`on: [push, pull_request_target]
permissions: {}
jobs: {}
`,
		"pull_request_target",
	)
}

test_pull_request_target_map if {
	denied(
		`on:
  pull_request_target:
    types: [opened]
permissions: {}
jobs: {}
`,
		"pull_request_target",
	)
}

test_tag_ref_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
`,
		"pin actions by full commit SHA",
	)
}

test_short_sha_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e
`,
		"pin actions by full commit SHA",
	)
}

test_reusable_workflow_tag_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    uses: org/repo/.github/workflows/x.yml@main
`,
		"pin actions by full commit SHA",
	)
}

test_docker_tag_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: docker://alpine:3
`,
		"pin images by digest",
	)
}

test_docker_digest_allowed if {
	count(deny_for(`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: docker://alpine@sha256:0000000000000000000000000000000000000000000000000000000000000000
`)) == 0
}

test_container_tag_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    container: ghcr.io/cloudposse/atmos:1.235.1
    steps:
      - run: atmos version
`,
		"pin images by digest",
	)
}

test_container_image_tag_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    container:
      image: ghcr.io/cloudposse/atmos:1.235.1
    services:
      db:
        image: postgres@sha256:0000000000000000000000000000000000000000000000000000000000000000
    steps:
      - run: atmos version
`,
		"pin images by digest",
	)
}

test_service_tag_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    services:
      db:
        image: postgres:17
    steps:
      - run: true
`,
		"pin images by digest",
	)
}

test_step_image_input_tag_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: ./.github/actions/setup-atmos
        with:
          image: ghcr.io/cloudposse/atmos:1.235.1
`,
		"pin images by digest",
	)
}

test_matrix_image_tag_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        atmos: ["1.235.1"]
        include:
          - atmos: "1.235.1"
            image: ghcr.io/cloudposse/atmos:1.235.1
    steps:
      - uses: ./.github/actions/setup-atmos
        with:
          image: ${{ matrix.image }}
`,
		"pin images by digest",
	)
}

test_images_by_digest_allowed if {
	count(deny_for(`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    container:
      image: ghcr.io/cloudposse/atmos:1.235.1@sha256:0000000000000000000000000000000000000000000000000000000000000000
    strategy:
      matrix:
        include:
          - image: ghcr.io/cloudposse/atmos:1.235.0@sha256:0000000000000000000000000000000000000000000000000000000000000000
    steps:
      - uses: ./.github/actions/setup-atmos
        with:
          image: ${{ matrix.image }}
      - uses: ./.github/actions/setup-atmos
        with:
          image: ghcr.io/cloudposse/atmos:1.235.1@sha256:0000000000000000000000000000000000000000000000000000000000000000
`)) == 0
}

test_cloud_login_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: google-github-actions/auth@0123456789abcdef0123456789abcdef01234567
`,
		"logs in to a cloud",
	)
}

app_token := `on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/create-github-app-token@f418cff399f7aef4c2f0ad47e25ca7a6abbdd6fc
`

test_app_token_allowed_in_release_please if {
	count(deny_at(".github/workflows/release-please.yml", app_token)) == 0
}

test_app_token_denied_elsewhere if {
	denied(app_token, "mints a GitHub App token")
}

test_automerge_action_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - uses: pascalgn/automerge-action@0123456789abcdef0123456789abcdef01234567
`,
		"auto-merge action",
	)
}

test_gh_pr_merge_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: gh pr merge 1 --squash
`,
		"merges a PR",
	)
}

test_graphql_automerge_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: gh api graphql -f query='mutation { enablePullRequestAutoMerge(input: {}) { clientMutationId } }'
`,
		"merges a PR",
	)
}

test_rest_merge_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: gh api -X PUT repos/o/r/pulls/1/merge
`,
		"merges a PR",
	)
}

test_cloud_secret_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    env:
      KEY: ${{ secrets.AWS_SECRET_ACCESS_KEY }}
    steps: []
`,
		"named like a cloud credential",
	)
}

test_cloud_var_bracket_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    env:
      SUB: ${{ vars['ARM_SUBSCRIPTION_ID'] }}
    steps: []
`,
		"named like a cloud credential",
	)
}

test_tojson_secrets_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    env:
      ALL: ${{ toJSON(secrets) }}
    steps: []
`,
		"toJSON",
	)
}

test_other_secret_allowed if {
	count(deny_for(`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    env:
      T: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
    steps: []
`)) == 0
}

test_remote_endpoint_env_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: make plan
        env:
          AWS_ENDPOINT_URL: https://s3.amazonaws.com
`,
		"cloud endpoints may point only at a local emulator",
	)
}

test_remote_endpoint_script_denied if {
	denied(
		`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: export ARM_METADATA_HOSTNAME=management.azure.com
`,
		"in a script",
	)
}

test_floci_hosts_allowed if {
	count(deny_for(`on: push
permissions: {}
jobs:
  a:
    runs-on: ubuntu-latest
    env:
      ARM_METADATA_HOSTNAME: localhost.floci.io:4577
      AWS_ENDPOINT_URL_S3: http://127.0.0.1:4566
    steps:
      - run: export AWS_ENDPOINT_URL=http://floci-az:4577
`)) == 0
}

test_ai_review_resolve_only_listed_scopes if {
	content := replace(ai_review, "      contents: write\n", "      contents: write\n      actions: write\n")
	some msg in deny_at(".github/workflows/ai.yml", content)
	contains(msg, "resolve-comments grants actions: write")
}
