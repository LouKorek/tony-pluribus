// Tony Next · doc-reader.
// Reads the players' documents (identity cards, birth certificates, contracts, release letters) and keeps what they
// state: who the document is about, the date of birth, the dates it is valid for. Nothing else is kept, and identity
// numbers are never asked for. Called every minute by the database while documents wait, or by an admin.
// The document goes to the Anthropic API for reading and is not stored anywhere outside SharePoint.
import { createClient } from 'npm:@supabase/supabase-js@2'
import { encodeBase64 } from 'jsr:@std/encoding@1/base64'
import { refusal, type Refusal } from '../_shared/ai.ts'

const HTTP = { ok: 200, unauthorized: 401, forbidden: 403, notAllowed: 405, failed: 500, notConfigured: 503 } as const
const DOCS_PER_CALL = 2          // when the caller does not say; the database asks for four
const MOST_DOCS_PER_CALL = 5     // one call stays well inside the function's time limit
const ANSWER_TOKENS = 1500       // the JSON reply is short; room is left for a long summary
const DOCX_CHARS = 20000         // a contract in Word: the first pages hold the parties and the dates
const ERROR_CHARS = 200
const SAID_CHARS = 120           // enough of a reply without JSON to see what went wrong
const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-cron-token',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
const json = (body: unknown, status: number = HTTP.ok) => new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } })
const TENANT = Deno.env.get('MS_TENANT_ID') ?? 'c2ab5425-6dfd-4dd6-9d7d-cfa8e69b01da'
const CLIENT = Deno.env.get('MS_CLIENT_ID') ?? '4fa18b48-035a-4371-8243-628d55e5436e'
const GRAPH = 'https://graph.microsoft.com/v1.0'
const MODEL = Deno.env.get('ANTHROPIC_DOC_MODEL') ?? 'claude-sonnet-5-5'

const SYSTEM = `You read scanned documents of young football players in Rwanda (in English, French or Kinyarwanda): national identity cards, passports, birth certificates, player contracts and registration agreements, release letters, parental consent forms, medical notes.
Reply with ONE JSON object and nothing else:
{"doc_type": "national_id" | "passport" | "birth_certificate" | "contract" | "registration" | "release_letter" | "consent" | "medical" | "photo" | "other",
 "holder_name": the full name of the PLAYER the document is about, as written (for a contract or consent: the player, not the parent or the club official), or null,
 "birth_date": the player's date of birth as YYYY-MM-DD, or null,
 "issued_on": the date the document was issued or signed, YYYY-MM-DD, or null,
 "expires_on": the expiry date of an identity document or passport, YYYY-MM-DD, or null,
 "starts_on": the start date of a contract or agreement, YYYY-MM-DD, or null,
 "ends_on": the end date of a contract or agreement, YYYY-MM-DD, or null (if it gives a duration such as "three seasons" or "2 years" from a start date, work the end date out),
 "club": for a contract or release letter, the club or organisation that is the other party, or null,
 "summary": one plain sentence saying what the document is,
 "confidence": "high" when the name and dates are clearly legible, "medium" when you had to infer a digit or a word, "low" when the scan is poor or you are unsure,
 "readable": false if nothing at all can be made out, else true}
Kinds: "registration" is a player's registration agreement with an academy or a club (its term is the contract's term: give starts_on and ends_on). "photo" is a picture of a person with no document in it: say so in the summary, leave the other fields null, and keep "readable": true. "other" is any other letter or form: say in the summary what it is.
Rules: dates are day-month-year in Rwanda (05/10/2011 is 5 October 2011). Give a date only if it is written in the document; never guess. Do NOT include identity numbers, passport numbers, phone numbers, addresses or parents' names anywhere in your answer.`

interface Pending { document_id: string; project_id: string; kind: string; item_id: string; name: string; ext: string }

async function graphToken() {
  const tr = await fetch(`https://login.microsoftonline.com/${TENANT}/oauth2/v2.0/token`, {
    method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ client_id: CLIENT, client_secret: Deno.env.get('MS_CLIENT_SECRET')!, scope: 'https://graph.microsoft.com/.default', grant_type: 'client_credentials' }),
  })
  const tok = await tr.json()
  if (!tr.ok) throw new Error(`Microsoft sign-in failed: ${String(tok.error_description ?? tok.error ?? tr.status).split('\r')[0]}`)
  return tok.access_token as string
}

// The text of a Word file: paragraph ends become new lines, every other tag goes.
// Each pattern below works on WordprocessingML, e.g. `<w:p><w:r><w:t>Hello</w:t></w:r></w:p>`.
const PARAGRAPH_END = /<\/w:p>/g   // matches "</w:p>", not "<w:p>"
const TAB = /<w:tab\/>/g           // matches "<w:tab/>", not "<w:t>"
const ANY_TAG = /<[^>]+>/g         // matches "<w:r>" and "</w:t>", not the text between tags
async function docxText(bytes: Uint8Array): Promise<string> {
  const { unzipSync, strFromU8 } = await import('npm:fflate@0.8.2')
  const xml = strFromU8(unzipSync(bytes)['word/document.xml'] ?? new Uint8Array())
  return xml.replace(PARAGRAPH_END, '\n').replace(TAB, '\t').replace(ANY_TAG, '')
    .replaceAll('&amp;', '&').replaceAll('&lt;', '<').replaceAll('&gt;', '>').slice(0, DOCX_CHARS)
}

// "Bearer eyJ…" → "eyJ…" (matches "Bearer abc" and "bearer  abc"; leaves "abc" as it is)
const BEARER_PREFIX = /^Bearer\s+/i
// the first "{ … }" block of the model's reply (matches '{"a":1}' inside 'Here: {"a":1}'; no match for 'none')
const JSON_OBJECT = /\{[\s\S]*\}/

type Db = ReturnType<typeof createClient>

async function whoCalls(req: Request, db: Db): Promise<Response | null> {
  const cron = req.headers.get('x-cron-token')
  if (cron) { // the database's own clock
    const { data: ok } = await db.from('sync_state').select('project_id').eq('cron_token', cron).maybeSingle()
    return ok ? null : json({ error: 'Not allowed' }, HTTP.forbidden)
  }
  const auth = req.headers.get('Authorization') ?? ''
  const { data: { user } } = await db.auth.getUser(auth.replace(BEARER_PREFIX, ''))
  if (!user) return json({ error: 'Please sign in again' }, HTTP.unauthorized)
  const { data: prof } = await db.from('profiles').select('role').eq('id', user.id).maybeSingle()
  const role = (prof as { role?: string } | null)?.role ?? ''
  return ['owner', 'admin'].includes(role) ? null : json({ error: 'Only an admin can start the reading' }, HTTP.forbidden)
}

/** the AI service refused for a reason that is not the document's: the document is left unread, to be read later */
class Paused extends Error { constructor(readonly why: Refusal) { super(why.message) } }

async function readOne(db: Db, d: Pending, tok: string, driveId: string, key: string): Promise<boolean> {
  try {
    const r = await fetch(`${GRAPH}/drives/${driveId}/items/${d.item_id}/content`, { headers: { authorization: `Bearer ${tok}` } })
    if (!r.ok) throw new Error(`SharePoint answered ${r.status} for the file`)
    const bytes = new Uint8Array(await r.arrayBuffer())
    const file = d.ext === 'pdf' ? { type: 'document', source: { type: 'base64', media_type: 'application/pdf', data: encodeBase64(bytes) } }
      : d.ext === 'docx' ? { type: 'text', text: `The document's text:\n\n${await docxText(bytes)}` }
      : { type: 'image', source: { type: 'base64', media_type: d.ext === 'png' ? 'image/png' : 'image/jpeg', data: encodeBase64(bytes) } }
    const ask = { type: 'text', text: `This file is filed as "${d.kind.replace('_', ' ')}". Read it and reply with the JSON object.` }
    const ai = await fetch('https://api.anthropic.com/v1/messages', {
      method: 'POST',
      headers: { 'x-api-key': key, 'anthropic-version': '2023-06-01', 'content-type': 'application/json' },
      body: JSON.stringify({ model: MODEL, max_tokens: ANSWER_TOKENS, system: SYSTEM, messages: [{ role: 'user', content: [file, ask] }] }),
    })
    if (!ai.ok) {
      const said = (await ai.text()).slice(0, ERROR_CHARS)
      const why = refusal(ai.status, said)
      throw why ? new Paused(why) : new Error(`The AI service answered ${ai.status}: ${said}`)
    }
    const out = await ai.json()
    const used = (out.usage ?? {}) as Record<string, number>
    await db.rpc('ai_usage_add', { p_source: 'documents', p_model: MODEL, p_input: used.input_tokens ?? 0, p_cache_write: used.cache_creation_input_tokens ?? 0, p_cache_read: used.cache_read_input_tokens ?? 0, p_output: used.output_tokens ?? 0, p_project: d.project_id })
    const text = (out.content as { type: string; text?: string }[]).filter(b => b.type === 'text').map(b => b.text).join('')
    const found = JSON_OBJECT.exec(text)
    if (!found) {
      const blocks = (out.content as { type: string }[]).map(b => b.type).join(',')
      throw new Error(`The reading gave no result (stopped: ${out.stop_reason}; blocks: ${blocks || 'none'}; said: ${text.slice(0, SAID_CHARS)})`)
    }
    const facts = JSON.parse(found[0])
    await db.rpc('doc_reader_save', { p_document: d.document_id, p: { ...facts, status: facts.readable === false ? 'unreadable' : 'read', model: MODEL } })
    return true
  } catch (e) {
    if (e instanceof Paused) throw e
    await db.rpc('doc_reader_save', { p_document: d.document_id, p: { status: 'error', error: e instanceof Error ? e.message : String(e), model: MODEL } })
    return false
  }
}

Deno.serve(async req => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, HTTP.notAllowed)
  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } })
  try {
    const refused = await whoCalls(req, db)
    if (refused) return refused
    const key = Deno.env.get('ANTHROPIC_API_KEY')
    if (!key) return json({ error: 'not_configured' }, HTTP.notConfigured)

    const asked = Number(((await req.json().catch(() => ({}))) as { limit?: number }).limit)
    const limit = Number.isFinite(asked) && asked > 0 ? Math.min(Math.floor(asked), MOST_DOCS_PER_CALL) : DOCS_PER_CALL
    const { data: pending, error } = await db.rpc('doc_reader_pending', { p_limit: limit })
    if (error) throw new Error(error.message)
    const docs = (pending ?? []) as Pending[]
    if (!docs.length) return json({ read: 0, left: 0 })
    const tok = await graphToken()
    const projects = [...new Set(docs.map(d => d.project_id))]
    const { data: states } = await db.from('sync_state').select('project_id, drive_id').in('project_id', projects)
    const drives = new Map((states ?? []).map(s => [(s as { project_id: string }).project_id, (s as { drive_id: string }).drive_id]))
    // one after the other: two large scans at once would pass the memory limit
    const read = await docs.reduce(async (done, d) => (await done) + ((await readOne(db, d, tok, drives.get(d.project_id) ?? '', key)) ? 1 : 0), Promise.resolve(0))
    const { data: left } = await db.rpc('doc_reader_pending', { p_limit: 1 })
    return json({ read, left: (left as unknown[] | null)?.length ?? 0 })
  } catch (e) {
    if (e instanceof Paused) {
      // nothing is marked as failed; the owner hears once a day when only he can lift it
      if (e.why.reason !== 'busy') await db.rpc('ai_service_refused', { p_reason: e.why.reason })
      return json({ paused: e.why.reason })
    }
    return json({ error: e instanceof Error ? e.message : String(e) }, HTTP.failed)
  }
})
