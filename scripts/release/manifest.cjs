require("./workflow.cjs")
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { test } = require('node:test')
const Ajv = require('ajv')
const { Manifest, configSchema, manifestSchema, VERSION } = require('release-please')

const config = JSON.parse(readFileSync('release-please-config.json'))
const previous = { '.': '0.6.0' }
const feature = { message: 'feat: add storage', sha: 'a'.repeat(40) }
const ci = { message: 'ci: update runner', sha: 'b'.repeat(40) }
const chore = { message: 'chore: tidy', sha: 'c'.repeat(40) }
const base = { message: 'chore(main): release 0.6.0', sha: 'd'.repeat(40) }

test('pinned schemas and negative inputs', () => {
  assert.equal(VERSION, '17.13.1')
  const ajv = new Ajv({ strict: false })
  ajv.addFormat('uri-reference', value => URL.canParse(value, 'https://example.invalid'))
  const valid = ajv.compile(configSchema)
  const versions = ajv.compile(manifestSchema)
  assert.ok(valid(config), ajv.errorsText(valid.errors))
  assert.ok(valid({ ...config, 'ignore-pull-request-overrides': true }))
  assert.ok(!valid({ ...config, 'always-update': 'true' }))
  assert.ok(versions(JSON.parse(readFileSync('.release-please-manifest.json'))))
  assert.ok(!versions({ '.': 6 }))
})

// Only the GitHub boundary is fake. Unexpected client methods throw.
async function scenario(history, pulls = {}, settings = config) {
  const writes = []
  const github = {
    repository: { owner: 'example', repo: 'catalog' },
    getFileJson(path, branch) {
      assert.equal(branch, 'main')
      if (path === 'release-please-config.json') return structuredClone(settings)
      assert.equal(path, '.release-please-manifest.json')
      return { ...previous }
    },
    *releaseIterator() { yield { tagName: 'v0.6.0', sha: base.sha } },
    *mergeCommitIterator(branch) {
      assert.equal(branch, 'main')
      for (const commit of [...history, base]) yield { files: ['README.md'], ...commit }
    },
    *pullRequestIterator(branch, state) {
      assert.equal(branch, 'main')
      yield* pulls[state] ?? []
    },
    createPullRequest(pr) {
      writes.push('open')
      return { ...pr, number: 66 }
    },
    updatePullRequest(number, pr, branch) {
      writes.push(['refresh', number, branch, pr.title.toString(), pr.body.toString()])
      return { number }
    },
    createRelease(release) {
      const tagName = release.tag.toString()
      writes.push(['publish', tagName, release.sha])
      return { tagName, sha: release.sha, url: 'https://example.invalid' }
    },
    commentOnIssue() {}, removeIssueLabels() {}, addIssueLabels() {},
  }
  return { manifest: await Manifest.fromManifest(github, 'main'), writes }
}

test('CI and chores alone produce no candidate, fixes bump patch', async () => {
  const quiet = await scenario([ci, chore])
  assert.deepEqual(await quiet.manifest.createPullRequests(), [])
  assert.deepEqual(quiet.writes, [])
  const fix = await scenario([{ ...feature, message: 'fix: restore storage' }])
  const [pr] = await fix.manifest.createPullRequests()
  assert.equal(pr.title, 'chore(main): release 0.6.1')
})

test('same notes on newer main refresh only with always-update', async () => {
  const initial = await scenario([feature])
  const [pr] = await initial.manifest.createPullRequests()
  assert.equal(pr.title, 'chore(main): release 0.7.0')
  assert.match(pr.body, /add storage/)
  assert.deepEqual(initial.writes, ['open'])
  const newer = [ci, chore, feature]
  const open = { OPEN: [pr] }
  const control = await scenario(newer, open, { ...config, 'always-update': false })
  await control.manifest.createPullRequests()
  assert.deepEqual(control.writes, [])
  const current = await scenario(newer, open)
  assert.deepEqual(await current.manifest.createReleases(), [])
  await current.manifest.createPullRequests()
  assert.deepEqual(current.writes, [['refresh', 66, 'main', pr.title, pr.body]])

  // GitHub enforces owner approval outside Release Please.
  const sha = 'e'.repeat(40)
  const merged = await scenario([], { MERGED: [{ ...pr, sha }] })
  const releases = await merged.manifest.createReleases()
  assert.deepEqual(merged.writes, [['publish', 'v0.7.0', sha]])
  assert.deepEqual(releases.map(r => [r.version, r.prNumber]), [['0.7.0', 66]])
})

test('compare mutable PR override with opt-out in memory', async () => {
  const pullRequest = { number: 42, body: 'BEGIN_COMMIT_OVERRIDE\nfeat: injected\nEND_COMMIT_OVERRIDE' }
  for (const ignore of [false, true]) {
    const settings = { ...config, 'ignore-pull-request-overrides': ignore }
    const { manifest } = await scenario([{ ...ci, pullRequest }], {}, settings)
    const prs = await manifest.createPullRequests()
    assert.deepEqual(prs.map(pr => pr.title), ignore ? [] : ['chore(main): release 0.7.0'])
  }
})

test('require immutable publication, approved SHA and successful gh attestation verification', () => {
  const verify = require('./evidence.cjs')
  const tag = 'v0.7.0'
  const sha = 'e'.repeat(40)
  const published = { immutable: true, tag_name: tag, draft: false }
  const fake = (release, commit, valid) => args => {
    if (args[0] === 'api') return args[1].includes('/commits/') ? commit : JSON.stringify(release)
    assert.deepEqual(args, ['release', 'verify', tag, '--repo', 'thejrose1984/atmos-iac-catalog'])
    if (!valid) throw Error('attestation failed')
    return 'verified'
  }
  assert.equal(verify(tag, sha, fake(published, sha, true)), 'verified')
  for (const bad of [{ immutable: false }, { draft: true }, { tag_name: 'v0.7.1' }]) {
    assert.throws(() => verify(tag, sha, fake({ ...published, ...bad }, sha, true)))
  }
  assert.throws(() => verify(tag, sha, fake(published, base.sha, true)))
  assert.throws(() => verify(tag, sha, fake(published, sha, false)), /attestation failed/)
})
