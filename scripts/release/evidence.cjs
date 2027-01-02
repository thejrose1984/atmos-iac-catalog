// Read-only post-publication check. Tests inject a fake gh at this boundary.
const assert = require('node:assert/strict')
const { execFileSync } = require('node:child_process')

// A bare revision can resolve a branch with the same name as the tag.
function tagCommit(tag, api) {
  const ref = api(`git/ref/tags/${tag}`)
  assert.equal(ref.ref, `refs/tags/${tag}`)
  let target = ref.object
  const seen = new Set()
  while (target?.type === 'tag') {
    assert.match(target.sha, /^[a-f0-9]{40}$/)
    assert.ok(!seen.has(target.sha) && seen.size < 16, 'cyclic or excessive tag chain')
    seen.add(target.sha)
    const annotated = api(`git/tags/${target.sha}`)
    assert.equal(annotated.sha, target.sha)
    target = annotated.object
  }
  assert.equal(target?.type, 'commit', 'tag must resolve to a commit')
  return target.sha
}

function verify(tag, sha, run = execFileSync) {
  const gh = args => run('gh', args, {
    encoding: 'utf8',
    env: { ...process.env, GH_HOST: 'github.com' },
  })
  assert.match(tag, /^v\d+\.\d+\.\d+$/)
  assert.match(sha, /^[a-f0-9]{40}$/)
  const repo = 'thejrose1984/atmos-iac-catalog'
  const api = path => JSON.parse(gh(['api', `repos/${repo}/${path}`]))
  const release = api(`releases/tags/${tag}`)
  assert.equal(release.immutable, true)
  assert.equal(release.tag_name, tag)
  assert.equal(release.draft, false)
  assert.equal(tagCommit(tag, api), sha, 'tag differs from approved commit')
  return gh(['release', 'verify', tag, '--repo', repo])
}

if (require.main === module) console.log(verify(process.argv[2], process.argv[3]))
module.exports = verify
