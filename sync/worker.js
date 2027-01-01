// Hematite sync. The whole service: bearer token, conditional writes, one R2 bucket.
// v2 stores opaque records. Only the clients know paths, contents and tombstones.
// v1 remains available for explicitly unencrypted pairings. See docs/sync.md.

const MAX_NOTE = 8 * 1024 * 1024
const VAULT = /^[a-z0-9][a-z0-9-]{0,62}$/
const VERSION = /^[0-9a-f]{32}$/
const ID = /^[0-9a-f]{64}$/
const encoder = new TextEncoder()

const json = (status, body, headers = {}) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json', 'cache-control': 'no-store', ...headers },
  })
const fail = (status, error, extra = {}) => json(status, { error, ...extra })
const hex = (buffer) => [...new Uint8Array(buffer)].map((b) => b.toString(16).padStart(2, '0')).join('')

// Compare digests so neither the length nor a shared prefix of the token leaks.
async function authorized(request, env) {
  const given = /^Bearer (.+)$/.exec(request.headers.get('authorization') ?? '')?.[1] ?? ''
  const [a, b] = await Promise.all(
    [given, env.SYNC_TOKEN].map((s) => crypto.subtle.digest('SHA-256', encoder.encode(s))),
  )
  return crypto.subtle.timingSafeEqual(a, b)
}

// The same rules as valid_path in engine/model.blood, so every stored path is
// writable on both devices.
export function validPath(path) {
  return (
    path.endsWith('.md') &&
    path === path.normalize('NFC') &&
    encoder.encode(path).length <= 900 &&
    !/[\u0000-\u001f\u007f\\]/.test(path) &&
    path.split('/').every((part) => part && !part.startsWith('.') && encoder.encode(part).length <= 255)
  )
}

// Cloudflare may weaken an ETag when it compresses a response.
const tag = (value) => (value ?? '').trim().replace(/^W\//, '').replaceAll('"', '')

async function manifest(request, env, vault, sealed = false) {
  const files = []
  let cursor
  do {
    const page = await env.NOTES.list({ prefix: `${vault}/`, cursor, include: ['customMetadata'] })
    for (const o of page.objects) {
      const id = o.key.slice(vault.length + 1)
      if (sealed) {
        files.push({ id, version: o.etag, meta: o.customMetadata?.meta })
      } else {
        const file = { path: id, version: o.etag }
        if (o.customMetadata?.deleted) file.deleted = true
        files.push(file)
      }
    }
    cursor = page.truncated ? page.cursor : undefined
  } while (cursor)
  const body = JSON.stringify(sealed ? { api: 2, files } : { files })
  const etag = hex(await crypto.subtle.digest('SHA-256', encoder.encode(body))).slice(0, 32)
  const headers = { etag: `"${etag}"`, 'content-type': 'application/json', 'cache-control': 'no-store' }
  if (tag(request.headers.get('if-none-match')) === etag) return new Response(null, { status: 304, headers })
  return new Response(body, { headers })
}

// If-Match replaces a known version. If-None-Match: * creates. Nothing overwrites blindly.
function condition(request) {
  const match = tag(request.headers.get('if-match'))
  if (VERSION.test(match)) return { etagMatches: match }
  if (request.headers.get('if-none-match')?.trim() === '*') return new Headers({ 'if-none-match': '*' })
  return null
}

async function store(env, key, body, options) {
  const saved = await env.NOTES.put(key, body, options)
  if (saved) return json(200, { version: saved.etag })
  const current = await env.NOTES.head(key)
  return fail(412, 'The note changed on the server.', {
    version: current?.etag ?? null,
    deleted: Boolean(current?.customMetadata?.deleted),
  })
}

// A single conditional R2 put commits the sealed metadata and body together.
// This prefix cannot be addressed as a v1 vault. A deletion is another sealed PUT.
async function encrypted(request, env, vault, rest) {
  if (!ID.test(vault ?? '') || rest.length > 1) return fail(404, 'Invalid vault or object ID.')
  const prefix = `.sealed/${vault}`
  if (!rest.length) {
    return request.method === 'GET' ? manifest(request, env, prefix, true) : fail(405, 'Use GET.')
  }
  if (!ID.test(rest[0])) return fail(404, 'Invalid object ID.')
  const key = `${prefix}/${rest[0]}`
  if (request.method === 'GET') {
    const obj = await env.NOTES.get(key)
    if (!obj) return fail(404, 'Missing object.')
    return new Response(obj.body, {
      headers: {
        etag: `"${obj.etag}"`,
        'content-type': 'application/octet-stream',
        'x-content-type-options': 'nosniff',
        'cache-control': 'no-store',
      },
    })
  }
  if (request.method !== 'PUT') return fail(405, 'Use GET or PUT.')
  const onlyIf = condition(request)
  if (!onlyIf) return fail(428, 'A version is required.')
  const meta = request.headers.get('hematite-meta') ?? ''
  if (meta.length < 48 || meta.length > 2048 || meta.length % 4 || !/^[A-Za-z0-9+/]+={0,2}$/.test(meta)) {
    return fail(400, 'Invalid sealed metadata.')
  }
  // 12-byte nonce and 16-byte authentication tag, including for an empty note.
  const max = MAX_NOTE + 28
  if (Number(request.headers.get('content-length')) > max) return fail(413, 'Object too large.')
  const body = await request.arrayBuffer()
  if (body.byteLength > max) return fail(413, 'Object too large.')
  if (body.byteLength < 28) return fail(400, 'Incomplete sealed object.')
  return store(env, key, body, { onlyIf, customMetadata: { meta } })
}

async function handle(request, env) {
  const url = new URL(request.url)
  if (url.pathname === '/health') return json(200, { ok: true, service: 'hematite-sync', api: 1, encrypted: 2 })
  if ((env.SYNC_TOKEN ?? '').length < 32) return fail(500, 'Set SYNC_TOKEN to at least 32 characters.')
  if (!(await authorized(request, env))) {
    return fail(401, 'Wrong or missing token.')
  }

  const [, api, vault, ...rest] = url.pathname.split('/')
  if (api === 'v2') return encrypted(request, env, vault, rest)
  if (api !== 'v1' || !VAULT.test(vault ?? '')) return fail(404, 'Use /v1/{vault} or /v1/{vault}/{path}.')
  if (rest.length === 0) {
    return request.method === 'GET' ? manifest(request, env, vault) : fail(405, 'A vault only supports GET.')
  }

  let path
  try {
    path = rest.map(decodeURIComponent).join('/')
  } catch {
    return fail(400, 'Invalid path encoding.')
  }
  // An encoded slash would smuggle an extra segment past the client's own view of the path.
  if (/%2f/i.test(url.pathname) || !validPath(path)) return fail(400, 'Use a relative .md path inside the vault.')
  const key = `${vault}/${path}`

  if (request.method === 'GET') {
    const note = await env.NOTES.get(key)
    if (!note || note.customMetadata?.deleted) return fail(404, 'No such note.')
    return new Response(note.body, {
      headers: {
        etag: `"${note.etag}"`,
        'hematite-version': note.etag,
        'content-type': 'text/markdown; charset=utf-8',
        'x-content-type-options': 'nosniff',
        'cache-control': 'no-store',
      },
    })
  }

  if (request.method === 'PUT' || request.method === 'DELETE') {
    const onlyIf = condition(request)
    if (!onlyIf) return fail(428, 'Send If-Match with the known version, or If-None-Match: * to create.')
    if (request.method === 'DELETE') {
      // A tombstone keeps deletion conditional, and tells it apart from lost storage.
      const body = JSON.stringify({ deleted: new Date().toISOString(), id: crypto.randomUUID() })
      return store(env, key, body, { onlyIf, customMetadata: { deleted: '1' } })
    }
    if (Number(request.headers.get('content-length') ?? 0) > MAX_NOTE) return fail(413, 'Notes stop at 8 MiB.')
    const bytes = await request.arrayBuffer()
    if (bytes.byteLength > MAX_NOTE) return fail(413, 'Notes stop at 8 MiB.')
    const claimed = request.headers.get('hematite-version')
    const actual = hex(await crypto.subtle.digest('MD5', bytes))
    if (claimed && claimed !== actual) return fail(400, 'The note arrived damaged. Send it again.')
    try {
      new TextDecoder('utf-8', { fatal: true }).decode(bytes)
    } catch {
      return fail(415, 'Notes must be UTF-8 text.')
    }
    return store(env, key, bytes, { onlyIf, md5: actual })
  }
  return fail(405, 'Use GET, PUT or DELETE.')
}

export default {
  async fetch(request, env) {
    try {
      return await handle(request, env)
    } catch (error) {
      // R2 allows one write per second to the same note. Clients retry on the next run.
      console.error(error?.message ?? 'Unknown failure')
      return fail(503, 'Storage is unavailable. Try again.')
    }
  },
}
