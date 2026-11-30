// Tony Next · nt-folder.
// Creates the "National Team" folder at the root of the Talent folder in SharePoint and puts the empty workbook in it,
// so the staff have one place for call-up letters and for what the presence sheets cannot say. It never overwrites:
// a folder or a workbook that is already there is left as it is. Called by an admin from Teams › National team.
import { createClient } from 'npm:@supabase/supabase-js@2'
import { decodeBase64 } from 'jsr:@std/encoding@1/base64'
import { WORKBOOK_B64, WORKBOOK_NAME } from './template.ts'

const HTTP = { ok: 200, unauthorized: 401, forbidden: 403, notFound: 404, notAllowed: 405, conflict: 409, failed: 500 } as const
const FOLDER = 'National Team'
const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-cron-token',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
const json = (body: unknown, status: number = HTTP.ok) => new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } })
const TENANT = Deno.env.get('MS_TENANT_ID') ?? 'c2ab5425-6dfd-4dd6-9d7d-cfa8e69b01da'
const CLIENT = Deno.env.get('MS_CLIENT_ID') ?? '4fa18b48-035a-4371-8243-628d55e5436e'
const GRAPH = 'https://graph.microsoft.com/v1.0'
// "Bearer eyJ…" → "eyJ…" (matches "Bearer abc" and "bearer  abc"; leaves "abc" as it is)
const BEARER_PREFIX = /^Bearer\s+/i

type Db = ReturnType<typeof createClient>
interface Item { id: string; webUrl?: string }

async function graphToken() {
  const tr = await fetch(`https://login.microsoftonline.com/${TENANT}/oauth2/v2.0/token`, {
    method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ client_id: CLIENT, client_secret: Deno.env.get('MS_CLIENT_SECRET')!, scope: 'https://graph.microsoft.com/.default', grant_type: 'client_credentials' }),
  })
  const tok = await tr.json()
  if (!tr.ok) throw new Error(`Microsoft sign-in failed: ${String(tok.error_description ?? tok.error ?? tr.status).split('\r')[0]}`)
  return tok.access_token as string
}

/** who may call: the database's own clock, or an owner or admin; answers with the project to work in */
async function whoCalls(req: Request, db: Db): Promise<{ project: string } | Response> {
  const cron = req.headers.get('x-cron-token')
  if (cron) {
    const { data: st } = await db.from('sync_state').select('project_id').eq('cron_token', cron).maybeSingle()
    return st ? { project: (st as { project_id: string }).project_id } : json({ error: 'Not allowed' }, HTTP.forbidden)
  }
  const { data: { user } } = await db.auth.getUser((req.headers.get('Authorization') ?? '').replace(BEARER_PREFIX, ''))
  if (!user) return json({ error: 'Please sign in again' }, HTTP.unauthorized)
  const { data: prof } = await db.from('profiles').select('role, project_id').eq('id', user.id).maybeSingle()
  const p = prof as { role?: string; project_id?: string } | null
  if (!p?.project_id || !['owner', 'admin'].includes(p.role ?? '')) return json({ error: 'Only an admin can create the folder' }, HTTP.forbidden)
  return { project: p.project_id }
}

/** the child of a folder by name, or null when it is not there */
async function child(tok: string, drive: string, parent: string, name: string): Promise<Item | null> {
  const r = await fetch(`${GRAPH}/drives/${drive}/items/${parent}:/${encodeURIComponent(name)}`, { headers: { authorization: `Bearer ${tok}` } })
  if (r.status === HTTP.notFound) return null
  if (!r.ok) throw new Error(`SharePoint answered ${r.status} when looking for "${name}"`)
  return await r.json() as Item
}
const readOnly = (status: number) => status === HTTP.forbidden || status === HTTP.unauthorized

Deno.serve(async req => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, HTTP.notAllowed)
  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } })
  try {
    const who = await whoCalls(req, db)
    if (who instanceof Response) return who
    const { data: st } = await db.from('sync_state').select('drive_id, root_item_id').eq('project_id', who.project).maybeSingle()
    const state = st as { drive_id?: string; root_item_id?: string } | null
    if (!state?.drive_id || !state.root_item_id) return json({ error: 'The Talent folder is not connected yet' }, HTTP.conflict)
    const tok = await graphToken()
    const auth = { authorization: `Bearer ${tok}` }

    let folder = await child(tok, state.drive_id, state.root_item_id, FOLDER)
    const folderWas = folder ? 'exists' : 'created'
    if (!folder) {
      const r = await fetch(`${GRAPH}/drives/${state.drive_id}/items/${state.root_item_id}/children`, {
        method: 'POST', headers: { ...auth, 'content-type': 'application/json' },
        body: JSON.stringify({ name: FOLDER, folder: {}, '@microsoft.graph.conflictBehavior': 'fail' }),
      })
      if (readOnly(r.status)) return json({ error: 'read_only', message: 'The system reads the Talent folder and is not allowed to write to it. Create a folder named "National Team" next to the season folders, and save the workbook in it.' }, HTTP.forbidden)
      if (!r.ok) throw new Error(`SharePoint answered ${r.status} when creating the folder`)
      folder = await r.json() as Item
    }

    const existing = await child(tok, state.drive_id, folder.id, WORKBOOK_NAME)
    let workbook = 'exists'
    if (!existing) {
      const r = await fetch(`${GRAPH}/drives/${state.drive_id}/items/${folder.id}:/${encodeURIComponent(WORKBOOK_NAME)}:/content?@microsoft.graph.conflictBehavior=fail`, {
        method: 'PUT', headers: { ...auth, 'content-type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' }, body: decodeBase64(WORKBOOK_B64),
      })
      if (readOnly(r.status)) return json({ folder: folderWas, error: 'read_only', message: 'The folder is there, and the system is not allowed to put the workbook in it. Download the workbook from this screen and save it in the folder.' }, HTTP.forbidden)
      if (!r.ok) throw new Error(`SharePoint answered ${r.status} when saving the workbook`)
      workbook = 'created'
    }
    return json({ folder: folderWas, workbook, url: folder.webUrl ?? null })
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : String(e) }, HTTP.failed)
  }
})
