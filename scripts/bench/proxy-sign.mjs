import crypto from 'node:crypto'
const SECRET = 'bench-secret-bench-secret-bench-secret-1234'
const b64 = o => Buffer.from(typeof o === 'string' ? o : JSON.stringify(o)).toString('base64url')
export const sign = claims => { const head = b64({ alg: 'HS256', typ: 'JWT' }) + '.' + b64(claims); return head + '.' + crypto.createHmac('sha256', SECRET).update(head).digest('base64url') }
export const FAR = 4102444800 // 2100
export const anonKey = () => sign({ role: 'anon', iss: 'bench', exp: FAR })
export const sessionFor = (id, email) => { const access_token = sign({ sub: id, role: 'authenticated', aud: 'authenticated', email, exp: FAR }); return { access_token, refresh_token: 'bench', token_type: 'bearer', expires_in: 3600 * 24 * 365, expires_at: FAR, user: { id, aud: 'authenticated', role: 'authenticated', email, app_metadata: {}, user_metadata: {}, created_at: '2026-01-01T00:00:00Z' } } }
if (process.argv[2] === 'anon') console.log(anonKey())
