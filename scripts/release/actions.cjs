// Each invocation gets a clean process, a disposable RSA key and fake runner files.
const assert = require('node:assert/strict')
const { generateKeyPairSync, createHash } = require('node:crypto')
const fs = require('node:fs')
const path = require('node:path')
const { runMain } = require('node:module')
const YAML = require('yaml')
const [name, mode] = process.argv.slice(2)
function diagnostic(details) {
  const message = JSON.stringify({ name, mode, node: process.version, ...details })
  fs.writeSync(2, '::error::' + message.replaceAll('%', '%25') + '\n')
}
process.on('uncaughtExceptionMonitor', error => {
  diagnostic({ failure: error.code, at: error.stack.match(/actions\.cjs:\d+:\d+/)?.[0] })
})
const step = require('./workflow.cjs')[name]
const dir = path.join(process.env.HOME, name)
const read = file => fs.readFileSync(path.join(dir, file), 'utf8')
assert.equal(read('pin'), step.uses.split('@')[1])
const { inputs, outputs = {}, runs } = YAML.parse(read('action.yml'))
assert.equal(runs.using, 'node24')
for (const key of Object.keys(step.with)) assert.ok(Object.hasOwn(inputs, key), key)
if (name === 'release') {
  const lock = JSON.parse(read('package-lock.json'))
  assert.equal(lock.packages['node_modules/release-please'].version, require('release-please').VERSION)
  // Dynamic per-path outputs are not necessarily declared in metadata.
  for (const key of ['releases_created', 'prs_created']) assert.ok(read(runs.main).includes(key), key)
} else {
  for (const key of ['token', 'installation-id']) assert.ok(Object.hasOwn(outputs, key), key)
}
console.log(name, mode, runs.main, createHash('sha256').update(read(runs.main)).digest('hex'))

const env = process.env
Object.assign(env, {
  GITHUB_ACTIONS: 'true', GITHUB_ACTION: name, GITHUB_WORKSPACE: env.HOME,
  GITHUB_REPOSITORY: 'example/catalog', GITHUB_REPOSITORY_OWNER: 'example',
  GITHUB_REF: 'refs/heads/main', GITHUB_API_URL: 'https://api.github.com',
  GITHUB_SERVER_URL: 'https://github.com', GITHUB_GRAPHQL_URL: 'https://api.github.com/graphql',
})
for (const key of ['GITHUB_OUTPUT', 'GITHUB_STATE']) {
  env[key] = path.join(env.HOME, key)
  fs.writeFileSync(env[key], '')
}
for (const [key, spec] of Object.entries(inputs)) {
  const defaults = {
    'github-api-url': env.GITHUB_API_URL,
    'github-graphql-url': env.GITHUB_GRAPHQL_URL,
    'repo-url': env.GITHUB_REPOSITORY,
  }
  const value = step.with[key] ?? defaults[key] ?? spec.default
  if (value != null && !String(value).includes('${{')) env['INPUT_' + key.toUpperCase()] = value
}
if (name === 'app') {
  env['INPUT_CLIENT-ID'] = 'Iv1.0000000000000000'
  if (mode !== 'missing') {
    env['INPUT_PRIVATE-KEY'] = generateKeyPairSync('rsa', { modulusLength: 2048 })
      .privateKey.export({ type: 'pkcs1', format: 'pem' })
  }
} else if (mode !== 'missing') {
  env.INPUT_TOKEN = 'dummy-token'
}

const calls = []
const installation = 'GET /repos/example/catalog/installation'
const mint = 'POST /app/installations/42/access_tokens'
global.fetch = async (input, init) => {
  const url = new URL(input.url ?? input)
  const route = (init?.method ?? input.method ?? 'GET') + ' ' + url.pathname
  calls.push(route)
  assert.equal(url.origin, 'https://api.github.com')
  if (route === installation) return Response.json({ id: 42 })
  if (route === mint) {
    const body = init?.body ? JSON.parse(init.body) : await input.json()
    assert.deepEqual(body.repositories, ['catalog'])
    assert.deepEqual(body.permissions, { contents: 'write', pull_requests: 'write' })
    if (mode === 'success') {
      return Response.json({ token: 'dummy-token', expires_at: '2099-01-01T00:00:00Z' })
    }
  }
  return Response.json({ message: 'Resource not accessible by integration' }, { status: 403 })
}

// Never forward runner commands (including add-mask) to a real Actions runner.
let log = ''
process.stdout.write = process.stderr.write = chunk => { log += chunk; return true }
process.on('exit', code => {
  const output = fs.readFileSync(env.GITHUB_OUTPUT, 'utf8')
  try {
    if (mode === 'success') {
      assert.equal(code, 0)
      assert.deepEqual(calls, [installation, mint])
      assert.match(output, /^token<<[^\n]+\ndummy-token\n/m)
      assert.match(output, /^installation-id<<[^\n]+\n42\n/m)
    } else {
      assert.notEqual(code, 0)
      assert.equal(output, '')
      if (mode === 'missing') {
        assert.deepEqual(calls, [])
        assert.match(log, name === 'app' ? /private-key/i : /token/i)
      } else {
        assert.match(log, /Resource not accessible by integration/)
        assert.ok(calls.length)
        if (name === 'app') {
          assert.ok(calls.includes(mint))
          assert.ok(calls.every(route => [installation, mint].includes(route)))
        } else {
          assert.ok(calls.every(route => route.startsWith('GET /repos/example/catalog')))
        }
      }
    }
    process.exitCode = 0
  } catch (error) {
    // Report only known error categories. Never echo captured runner output.
    const hints = ['private-key', 'token', '403', 'Resource not accessible', 'ERR_ACCESS_DENIED',
      'fetch failed', 'required', 'invalid', 'ENOENT', 'client-id', 'Unexpected', 'TypeError', 'Invalid URL', 'Cannot', 'authentication', 'Bad credentials', 'not found', 'HttpError', 'GitHub', 'required parameter', 'not defined', 'undefined', 'Invalid key', 'repository', 'app-id']
    diagnostic({ code, calls, output: output.length, hints: hints.filter(h => log.includes(h)),
      at: error.stack.match(/actions\.cjs:\d+:\d+/)?.[0] })
    process.exitCode = 1
  }
})
// The release bundle guards execution with a main-module check.
process.argv = [process.execPath, path.join(dir, runs.main)]
runMain(process.argv[1])
