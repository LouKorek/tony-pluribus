// Tony Next · AI assistant: the door.
// Checks who asks, opens the database AS THAT PERSON (their own token, so row-level security applies exactly as on
// the screens) and streams the conversation in core.ts back, step by step.
// The Anthropic key lives in the function secrets (ANTHROPIC_API_KEY), never in the browser.
import { createClient } from 'npm:@supabase/supabase-js@2'
import { answer, type Db, type Sent } from './core.ts'

const HTTP = { ok: 200, bad: 400, unauthorized: 401, forbidden: 403, notAllowed: 405, notConfigured: 503 } as const
const HISTORY_MESSAGES = 16     // earlier messages sent along
const MESSAGE_CHARS = 6000
const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, accept',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
const json = (body: unknown, status: number = HTTP.ok) => new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } })
// "Bearer eyJ…" → "eyJ…" (matches "Bearer abc" and "bearer  abc"; leaves "abc" as it is)
const BEARER_PREFIX = /^Bearer\s+/i

Deno.serve(async req => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, HTTP.notAllowed)
  const key = Deno.env.get('ANTHROPIC_API_KEY')
  if (!key) return json({ error: 'not_configured' }, HTTP.notConfigured)
  const auth = req.headers.get('Authorization') ?? ''
  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } })
  const { data: { user } } = await db.auth.getUser(auth.replace(BEARER_PREFIX, ''))
  if (!user) return json({ error: 'Please sign in again' }, HTTP.unauthorized)
  const { data: allowed } = await db.rpc('can', { p_area: 'assistant', p_level: 1 })
  if (!allowed) return json({ error: 'The assistant is not open for your account' }, HTTP.forbidden)

  const body = await req.json().catch(() => ({}))
  const history = (Array.isArray(body.messages) ? body.messages : []).slice(-HISTORY_MESSAGES)
    .filter((m: { role: string; content: string }) => (m.role === 'user' || m.role === 'assistant') && typeof m.content === 'string' && m.content.trim())
    .map((m: { role: string; content: string }) => ({ role: m.role, content: m.content.slice(0, MESSAGE_CHARS) }))
  if (!history.length || history[history.length - 1].role !== 'user') return json({ error: 'Ask a question' }, HTTP.bad)

  const stream = new ReadableStream({
    async start(controller) {
      const enc = new TextEncoder()
      const send = (e: Sent) => { try { controller.enqueue(enc.encode(`data: ${JSON.stringify(e)}\n\n`)) } catch { /* the person left */ } }
      await answer({ db: db as unknown as Db, key, history, send })
      controller.close()
    },
  })
  return new Response(stream, { headers: { ...cors, 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache', Connection: 'keep-alive' } })
})
