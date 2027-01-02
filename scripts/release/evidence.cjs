// Read-only post-publication check. Tests inject a fake gh at this boundary.
const assert = require('node:assert/strict')
const { execFileSync } = require('node:child_process')

function verify(tag, sha, gh = args => execFileSync('gh', args, { encoding: 'utf8' })) {
  assert.match(tag, /^v\d+\.\d+\.\d+$/)
  assert.match(sha, /^[a-f0-9]{40}$/)
  const repo = 'thejrose1984/atmos-iac-catalog'
  const release = JSON.parse(gh(['api', `repos/${repo}/releases/tags/${tag}`]))
  assert.equal(release.immutable, true)
  assert.equal(release.tag_name, tag)
  assert.equal(release.draft, false)
  assert.equal(gh(['api', `repos/${repo}/commits/${tag}`, '--jq', '.sha']).trim(), sha)
  return gh(['release', 'verify', tag, '--repo', repo])
}

if (require.main === module) console.log(verify(process.argv[2], process.argv[3]))
module.exports = verify
