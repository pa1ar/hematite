// Runs the real Worker in workerd with a disposable R2 store. No dependencies.
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { createHash } from 'node:crypto'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import net from 'node:net'
import os from 'node:os'
import { join } from 'node:path'

const here = import.meta.dirname
const data = await mkdtemp(join(os.tmpdir(), 'hematite-sync-'))
const port = await new Promise((done) => {
  const probe = net.createServer().listen(0, '127.0.0.1', () => {
    const { port } = probe.address()
    probe.close(() => done(port))
  })
})
const base = `http://127.0.0.1:${port}`
let child
let token

async function start() {
  child = spawn('bash', [join(here, 'serve.sh'), data, String(port)], { stdio: ['ignore', 'pipe', 'pipe'], detached: true })
  let log = ''
  child.stdout.on('data', (d) => (log += d))
  child.stderr.on('data', (d) => (log += d))
  for (let i = 0; i < 300; i++) {
    try {
      if ((await fetch(`${base}/health`)).ok) {
        token = await readFile(join(data, 'token'), 'utf8')
        return
      }
    } catch {}
    await new Promise((r) => setTimeout(r, 100))
  }
  throw new Error(`The service did not start.\n${log}`)
}
async function stop() {
  const gone = new Promise((r) => child.once('exit', r))
  process.kill(-child.pid, 'SIGTERM')
  await gone
}
const md5 = (s) => createHash('md5').update(s).digest('hex')
const call = (method, path, { body, auth = token, ...headers } = {}) =>
  fetch(base + path, { method, body, headers: { ...(auth ? { authorization: `Bearer ${auth}` } : {}), ...headers } })
const create = { 'if-none-match': '*' }
const over = (version) => ({ 'if-match': `"${version}"` })
const list = async (vault = 'field') => (await (await call('GET', `/v1/${vault}`)).json()).files

try {
  await start()

  // Access
  for (const auth of ['', 'x'.repeat(64), token.slice(0, -1)]) {
    assert.equal((await call('GET', '/v1/field', { auth })).status, 401)
    assert.equal((await call('GET', '/v2/' + 'a'.repeat(64), { auth })).status, 401)
  }

  // The v2 store has no path or deletion API. Ciphertexts and their metadata
  // change atomically, including a race between two edits to the same record.
  const vault = '/v2/' + 'a'.repeat(64)
  const id = 'b'.repeat(64)
  const key = vault + '/' + id
  const opaque = (b) => ({ body: Buffer.alloc(60, b), 'hematite-meta': Buffer.alloc(64, b).toString('base64') })
  assert.equal((await call('GET', vault + '/Journal.md')).status, 404)
  assert.equal((await call('DELETE', key, over('a'.repeat(32)))).status, 405)
  assert.equal((await call('PUT', key, { ...create, body: 'plaintext' })).status, 400)
  assert.equal((await call('PUT', key, opaque(1))).status, 428)
  const sealed = await call('PUT', key, { ...create, ...opaque(1) })
  assert.equal(sealed.status, 200)
  const { version } = await sealed.json()
  const writers = await Promise.all([2, 3].map((n) => call('PUT', key, { ...over(version), ...opaque(n) })))
  assert.deepEqual(writers.map((r) => r.status).sort(), [200, 412])
  const opaqueWinner = opaque(2 + writers.findIndex((r) => r.ok))
  assert.deepEqual(Buffer.from(await (await call('GET', key)).arrayBuffer()), opaqueWinner.body)
  const encrypted = await call('GET', vault)
  assert.deepEqual(await encrypted.json(), {
    api: 2, files: [{ id, version: md5(opaqueWinner.body), meta: opaqueWinner['hematite-meta'] }],
  })
  assert.equal((await call('GET', vault, { 'if-none-match': encrypted.headers.get('etag') })).status, 304)
  assert.equal((await call('GET', '/v1/.sealed')).status, 404)

  // Create, read, and refuse to write without a condition
  const note = '/v1/field/Expeditions/Black%20Lake.md'
  assert.equal((await call('PUT', note, { body: 'One' })).status, 428)
  let r = await call('PUT', note, { body: 'One', ...create, 'hematite-version': md5('One') })
  assert.deepEqual([r.status, (await r.json()).version], [200, md5('One')])
  assert.equal(await (await call('GET', note)).text(), 'One')
  assert.deepEqual(await list(), [{ path: 'Expeditions/Black Lake.md', version: md5('One') }])

  // A retried create reports the version already stored, so a lost reply is harmless
  r = await call('PUT', note, { body: 'One', ...create })
  assert.deepEqual([r.status, (await r.json()).version], [412, md5('One')])

  // Two devices edit the same version at once: exactly one wins
  const race = await Promise.all(['Mac', 'Phone', 'Pad'].map((body) => call('PUT', note, { body, ...over(md5('One')) })))
  assert.deepEqual(race.map((x) => x.status).sort(), [200, 412, 412])
  const winner = (await list())[0].version
  assert.equal(md5(await (await call('GET', note)).text()), winner)

  // Two devices create the same note at once
  const births = await Promise.all(['a', 'b', 'c'].map((body) => call('PUT', '/v1/field/New.md', { body, ...create })))
  assert.deepEqual(births.map((x) => x.status).sort(), [200, 412, 412])

  // Unchanged manifests cost one small reply, even after an edge proxy weakens the tag
  r = await call('GET', '/v1/field')
  const etag = r.headers.get('etag')
  assert.equal((await call('GET', '/v1/field', { 'if-none-match': etag })).status, 304)
  assert.equal((await call('GET', '/v1/field', { 'if-none-match': `W/${etag}` })).status, 304)

  // Deletion is conditional, visible to other devices and reversible by a newer edit
  assert.equal((await call('DELETE', note, over(md5('One')))).status, 412)
  r = await call('DELETE', note, over(winner))
  const grave = (await r.json()).version
  assert.equal((await call('GET', note)).status, 404)
  assert.deepEqual((await list())[0], { path: 'Expeditions/Black Lake.md', version: grave, deleted: true })
  assert.equal((await call('GET', '/v1/field', { 'if-none-match': etag })).status, 200)
  assert.equal((await call('PUT', note, { body: 'Back', ...create })).status, 412)
  assert.equal((await call('PUT', note, { body: 'Back', ...over(grave) })).status, 200)
  assert.equal((await list())[0].deleted, undefined)

  // Integrity, text and size
  assert.equal((await call('PUT', '/v1/field/X.md', { body: 'a', ...create, 'hematite-version': md5('b') })).status, 400)
  assert.equal((await call('PUT', '/v1/field/X.md', { body: new Uint8Array([0xff, 0xfe]), ...create })).status, 415)
  assert.equal((await call('PUT', '/v1/field/X.md', { body: new Uint8Array(8 * 1024 * 1024 + 1), ...create })).status, 413)

  // Paths. Raw sockets, since fetch would normalize them first.
  const raw = (path) => new Promise((done, bad) => {
    const s = net.connect(port, '127.0.0.1', () => s.write(
      `PUT ${path} HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer ${token}\r\nIf-None-Match: *\r\nContent-Length: 1\r\nConnection: close\r\n\r\nx`))
    let out = ''
    s.on('data', (d) => (out += d)).on('end', () => done(Number(out.split(' ')[1]))).on('error', bad)
  })
  for (const path of [
    '/v1/field/../../A.md', '/v1/field/..%2fother%2fA.md', '/v1/field/..%2fA.md', '/v1/field/a%5cb.md', '/v1/field/.git/A.md',
    '/v1/field//A.md', '/v1/field/A.txt', '/v1/field/A%00.md', '/v1/field/A%0a.md', '/v1/field/%ff.md', '/v1/field/e%CC%81.md',
    '/v1/field/' + 'a'.repeat(260) + '.md', '/v1/Field/A.md', '/v1/../A.md',
  ]) assert.ok([400, 404].includes(await raw(path)), path)
  assert.deepEqual((await list()).map((f) => f.path), ['Expeditions/Black Lake.md', 'New.md'])
  // HTTP resolves dot segments before the Worker runs, so this names another vault outright.
  assert.equal(await raw('/v1/field/%2e%2e/other/A.md'), 200)
  assert.deepEqual((await list('other')).map((f) => f.path), ['A.md'])
  assert.equal((await list()).length, 2)
  assert.equal((await call('PUT', '/v1/field/%C3%A9%20%23%3F%25.md', { body: 'é', ...create })).status, 200)

  // A manifest longer than one R2 page
  const count = 1100
  for (let i = 0; i < count; i += 50) {
    const batch = await Promise.all(Array.from({ length: 50 }, (_, k) => call('PUT', `/v1/big/N${i + k}.md`, { body: `${i + k}`, ...create })))
    assert.ok(batch.every((x) => x.status === 200))
  }
  let at = performance.now()
  assert.equal((await list('big')).length, count)
  const manifestMs = performance.now() - at

  // Everything survives a restart
  const before = await list()
  await stop()
  await start()
  assert.deepEqual(await list(), before)
  assert.equal(await (await call('GET', note)).text(), 'Back')
  console.log(JSON.stringify({ ok: true, manifest_1100_ms: Math.round(manifestMs) }))
} finally {
  if (child?.exitCode === null) await stop().catch(() => {})
  await rm(data, { recursive: true, force: true })
}
