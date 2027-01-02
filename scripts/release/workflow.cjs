const assert = require('node:assert/strict')
const fs = require('node:fs')
const YAML = require('yaml')

const workflow = YAML.parse(fs.readFileSync('.github/workflows/release-please.yml', 'utf8'))
assert.deepEqual(workflow.permissions, {})
assert.deepEqual(Object.keys(workflow.jobs), ['release'])
const job = workflow.jobs.release
assert.equal(job.if, "github.ref == 'refs/heads/main'")
assert.equal(job.permissions, undefined)
assert.equal(job.steps.length, 2)
const [app, release] = job.steps
assert.deepEqual(app, {
  id: 'app-token',
  uses: 'actions/create-github-app-token@acaece7d8da19e4b5d04e168913c70a76932682e',
  with: {
    'client-id': '${{ vars.RELEASE_APP_CLIENT_ID }}',
    'private-key': '${{ secrets.RELEASE_APP_PRIVATE_KEY }}',
    'permission-contents': 'write',
    'permission-pull-requests': 'write',
  },
})
assert.deepEqual(release, {
  uses: 'googleapis/release-please-action@27f1e904f8f8f51ba798e71484ab92895a74d0dc',
  with: {
    token: '${{ steps.app-token.outputs.token }}',
    'config-file': 'release-please-config.json',
    'manifest-file': '.release-please-manifest.json',
  },
})
module.exports = { app, release }
