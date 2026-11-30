// The stand-in for the hosted backend, for the test bench only: the data API is the real open-source server in
// front of a local database with invented data; sign-in, storage and the AI function answer with canned replies.
import http from 'node:http'
import crypto from 'node:crypto'

const SECRET = 'bench-secret-bench-secret-bench-secret-1234'
const PORT = 54321
const API = { host: '127.0.0.1', port: 3001 }
const b64 = o => Buffer.from(typeof o === 'string' ? o : JSON.stringify(o)).toString('base64url')
export const sign = claims => { const head = b64({ alg: 'HS256', typ: 'JWT' }) + '.' + b64(claims); return head + '.' + crypto.createHmac('sha256', SECRET).update(head).digest('base64url') }
const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*', 'access-control-expose-headers': '*' }
const json = (res, code, body) => { res.writeHead(code, { ...cors, 'content-type': 'application/json' }); res.end(JSON.stringify(body)) }
const claimsOf = req => { try { return JSON.parse(Buffer.from((req.headers.authorization ?? '').split('.')[1], 'base64url').toString()) } catch { return {} } }
const userOf = c => ({ id: c.sub, aud: 'authenticated', role: 'authenticated', email: c.email ?? 'user@bench', app_metadata: {}, user_metadata: {}, created_at: '2026-01-01T00:00:00Z' })

const assistant = res => {
  res.writeHead(200, { ...cors, 'content-type': 'text/event-stream' })
  const send = e => res.write(`data: ${JSON.stringify(e)}\n\n`)
  const names = ['Fabrice IRADUKUNDA', 'Mutagoma Sept KARASIRA', 'Jean Claude DUSHIME', 'Djibril ISHIMWE', 'Cedrick NGABOYISHEMA', 'Cedric MUTANGWA', 'Huzayifa MUGISHA', 'Fabrice TUYIZERE']
  send({ status: 'Reading the squads' }); send({ status: 'Counting attendance' })
  send({ figures: { id: 'f1', title: 'U17 · this season', items: [{ label: 'Players', value: '21', hint: 'none out at the moment' }, { label: 'Attendance', value: '97%', hint: '1,935 of 2,002 sessions' }, { label: 'Training days', value: '98', hint: '1 Sep – 30 Nov 2026' }, { label: 'W-D-L', value: '5-0-6', hint: '11 matches with a result' }, { label: 'Goals', value: '28:25', hint: null }, { label: 'Unexcused', value: '0', hint: '38 medical' }] } })
  send({ table: { id: 't2', title: 'Top scorers · all squads · 2026-2027', note: 'Goals in matches with a report', more: false, columns: [{ key: 'p', label: 'Player' }, { key: 't', label: 'Team' }, { key: 'g', label: 'Goals', align: 'right' }, { key: 'a', label: 'Assists', align: 'right' }, { key: 'm', label: 'Matches', align: 'right' }, { key: 'min', label: 'Minutes', align: 'right' }], rows: names.map((p, i) => ({ p, t: i % 2 ? 'U20 · 2nd Division' : 'U17', g: 24 - i * 2, a: i, m: 16 - i, min: 992 - i * 31 })) } })
  send({ chart: { id: 'c3', title: 'Attendance by squad · 2026-2027', note: 'Sessions attended out of sessions expected', kind: 'bar', labels: ['U13', 'U15', 'U17', 'U20 · 2nd Division'], series: [{ label: 'Attendance %', values: [97, 94, 97, 90] }] } })
  send({ chart: { id: 'c4', title: 'Most match minutes · all squads', note: null, kind: 'rank', labels: names.map((n, i) => `${n} (${i % 2 ? 'U20 · 2nd Division' : 'U17'})`), series: [{ label: 'Minutes', values: names.map((_, i) => 992 - i * 31) }] } })
  send({ answer: 'Attendance in the U17 squad is very high, **97%**, with no unexcused absence. Results are less good: **5 wins and 6 defeats** in the 11 matches with a recorded result.\n\n### Worth a look\n- **Three U17 matches have no result recorded** (14, 21 and 22 Nov 2026), so the record covers 11 of 14 matches.\n- [Fabrice IRADUKUNDA](player:00000000-0000-0000-0000-000000000001) started 13 of his 14 appearances. See [Squads](/squads).\n\n### How to add the missing results\n1. Open [Matches](/matches) and choose the U17 team.\n2. Open the match of 14 Nov and write the result.\n3. Save.', followups: ['Show me the full U17 squad list with attendance', 'Which U17 players are close to the U20 age?', 'How many matches did U17 play this season?'], usage: { queries: 4, seconds: 24, model: 'bench' } })
  res.end()
}

http.createServer((req, res) => {
  const url = new URL(req.url, 'http://x')
  if (url.pathname.startsWith('/rest/v1')) {
    const out = http.request({ ...API, method: req.method, path: url.pathname.slice('/rest/v1'.length) + url.search || '/', headers: { ...req.headers, host: 'localhost' } }, r => { res.writeHead(r.statusCode, r.headers); r.pipe(res) })
    out.on('error', e => json(res, 502, { message: String(e) }))
    req.pipe(out); return
  }
  if (req.method === 'OPTIONS') { res.writeHead(204, cors); res.end(); return }
  const c = claimsOf(req)
  if (url.pathname === '/auth/v1/user') return json(res, c.sub ? 200 : 401, c.sub ? userOf(c) : { message: 'no session' })
  if (url.pathname === '/auth/v1/token') return json(res, 400, { error: 'bench: sign in is not part of the bench' })
  if (url.pathname.startsWith('/auth/v1')) return json(res, 200, {})
  if (url.pathname === '/functions/v1/assistant') return void setTimeout(() => assistant(res), 600)
  if (url.pathname.startsWith('/functions/v1')) return json(res, 200, { ok: true, bench: true })
  if (url.pathname.startsWith('/storage/v1/object/sign')) return json(res, 400, { error: 'not found' })
  json(res, 404, { message: 'not in the bench' })
}).listen(PORT, '127.0.0.1')
