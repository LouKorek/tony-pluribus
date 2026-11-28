// Tony Next · SharePoint sync (stage 6) + content sync (stage 19).
// Reads the changes in the shared Talent folder through Microsoft Graph (delta query) and keeps the
// talent_files index up to date: new, changed, renamed, moved and deleted files and folders.
// Then it links files to rows (training plans, match reports, individual reports, photos, documents) and reads
// every workbook that changed (squads, presence, speed tests, weight and height, match stats, evaluations,
// finance ledgers, weekly staff reports) and the header of every match report (score, half time, venue, kick-off)
// so that the screens always mirror the files.
// Who may run it: an active owner/admin from the Sync Center, or the scheduled job (pg_cron, every 15 minutes).
// Secrets: MS_CLIENT_SECRET (set by the owner in Supabase). The tenant and app ids below are not secret.
import { createClient } from 'npm:@supabase/supabase-js@2'
import * as XLSX from 'npm:xlsx@0.18.5'
import { docxText, parseMatchReport, parseWorkbook } from './parsers.ts'

const TENANT = Deno.env.get('MS_TENANT_ID') ?? 'c2ab5425-6dfd-4dd6-9d7d-cfa8e69b01da'
const CLIENT = Deno.env.get('MS_CLIENT_ID') ?? '4fa18b48-035a-4371-8243-628d55e5436e'
const SITE = 'tonyrw212.sharepoint.com:/sites/TonyRW'
const FOLDER = 'Talent'
const GRAPH = 'https://graph.microsoft.com/v1.0'

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
// loaded only by a call that reads a PDF: the library costs CPU to start and a worker has two seconds
const pdfText = async (bytes: Uint8Array) => {
  const { extractText, getDocumentProxy } = await import('npm:unpdf@2.2.3')
  return (await extractText(await getDocumentProxy(bytes), { mergePages: true })).text
}
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } })

async function appToken(secret: string) {
  const tr = await fetch(`https://login.microsoftonline.com/${TENANT}/oauth2/v2.0/token`, {
    method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ client_id: CLIENT, client_secret: secret, scope: 'https://graph.microsoft.com/.default', grant_type: 'client_credentials' }),
  })
  const tok = await tr.json()
  if (!tr.ok) {
    const d = String(tok.error_description ?? tok.error ?? tr.status)
    throw new Error(/AADSTS7000229|AADSTS65001|AADSTS700016/.test(d) ? 'Waiting for the TonyRW admin to approve the Tony Next sync app (the approval link has not been accepted yet).'
      : /AADSTS7000215|AADSTS7000222/.test(d) ? 'The Microsoft secret saved in Supabase is wrong or expired. Create a new client secret and paste it as MS_CLIENT_SECRET.'
      : `Microsoft sign-in failed: ${d.split('\r')[0]}`)
  }
  return tok as { access_token: string }
}

Deno.serve(async req => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405)
  const url = Deno.env.get('SUPABASE_URL')!, service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  const db = createClient(url, service, { auth: { persistSession: false } })

  // who is asking: the scheduled job (token kept in the database) or a signed-in admin
  const jwt = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '')
  const cronToken = req.headers.get('x-cron-token')
  let userId: string | null = null
  let scheduled = false
  if (cronToken) {
    const { data: ok } = await db.from('sync_state').select('project_id').eq('cron_token', cronToken).maybeSingle()
    if (!ok) return json({ error: 'Not allowed' }, 403)
    scheduled = true
  } else if (!(jwt && jwt === service)) {
    const { data: { user } } = await db.auth.getUser(jwt)
    if (!user) return json({ error: 'Please sign in again' }, 401)
    const { data: me } = await db.from('profiles').select('role, status').eq('id', user.id).maybeSingle()
    if (!me || !['owner', 'admin'].includes(me.role) || me.status !== 'active') return json({ error: 'Only admins can run the sync' }, 403)
    userId = user.id
  }
  const secret = Deno.env.get('MS_CLIENT_SECRET')
  if (!secret) return json({ error: 'not_configured', message: 'The Microsoft secret is not set yet.' }, 503)

  const body = await req.json().catch(() => ({}))
  const { data: project } = await db.from('projects').select('id').not('sharepoint_root', 'is', null).order('created_at').limit(1).maybeSingle()
  const projectId = project?.id
  if (!projectId) return json({ error: 'No project is linked to SharePoint' }, 500)

  const { data: state } = await db.from('sync_state').select('*').eq('project_id', projectId).maybeSingle()

  // peek: an admin looks at the sheets of one workbook (used to design and check the parsers); not a sync run
  if (body.peek) {
    if (!userId) return json({ error: 'Not allowed' }, 403)
    const { data: f } = await db.from('talent_files').select('item_id, path').eq('id', body.peek).maybeSingle()
    if (!f?.item_id || !state?.drive_id) return json({ error: 'file not found' }, 404)
    try {
      const tok = await appToken(secret)
      const r = await fetch(`${GRAPH}/drives/${state.drive_id}/items/${f.item_id}/content`, { headers: { authorization: `Bearer ${tok.access_token}` } })
      if (!r.ok) return json({ error: `download ${r.status}` }, 502)
      const bytes = new Uint8Array(await r.arrayBuffer())
      if (/\.pdf$/i.test(f.path)) { const text = await pdfText(bytes); return json({ ok: true, path: f.path, text: text.slice(0, body.chars ?? 1500), parsed: parseMatchReport(text, f.path) }) }
      if (/\.docx$/i.test(f.path)) { const text = await docxText(bytes); return json({ ok: true, path: f.path, text: text.slice(0, body.chars ?? 1500), parsed: parseMatchReport(text.replace(/\|/g, ' '), f.path) }) }
      if (body.parse) { // what the parser makes of it, without applying
        const { data: kind } = await db.rpc('talent_content_kind', { p_path: f.path, p_ext: f.path.split('.').pop()?.toLowerCase() })
        const parsed = parseWorkbook(String(body.parse === true ? kind : body.parse), bytes, f.path)
        return json({ ok: true, path: f.path, kind, ...parsed })
      }
      const wb = XLSX.read(bytes, { type: 'array', cellDates: true })
      const sheets: Record<string, unknown> = {}
      for (const n of wb.SheetNames) {
        const rows = XLSX.utils.sheet_to_json(wb.Sheets[n], { header: 1, raw: true, defval: null }) as unknown[][]
        sheets[n] = { total_rows: rows.length, rows: rows.slice(body.from ?? 0, (body.from ?? 0) + (body.rows ?? 25)).map(r => r.slice(0, body.cols ?? 40)) }
      }
      return json({ ok: true, path: f.path, sheets })
    } catch (e) { return json({ error: e instanceof Error ? e.message : String(e) }, 502) }
  }

  const full = body.full === true || !state?.delta_link
  // never two runs at the same time; a run that stopped without a word (the worker ran out of CPU) is closed after two minutes
  await db.from('sync_runs').update({ status: 'error', error: 'The run stopped before it finished (the sync worker ran out of compute time)', finished_at: new Date().toISOString() })
    .eq('project_id', projectId).eq('status', 'running').lt('started_at', new Date(Date.now() - 2 * 60_000).toISOString())
  const { data: busy } = await db.from('sync_runs').select('id').eq('project_id', projectId).eq('status', 'running').gt('started_at', new Date(Date.now() - 2 * 60_000).toISOString()).limit(1)
  if (busy?.length) return json({ error: 'A sync is already running. Try again in a minute.' }, 409)
  const { data: run } = await db.from('sync_runs').insert({ project_id: projectId, full_scan: full, triggered_by: userId, scheduled }).select('id, started_at').single()
  const finish = async (patch: Record<string, unknown>) => {
    await db.from('sync_runs').update({ ...patch, finished_at: new Date().toISOString() }).eq('id', run!.id)
  }

  try {
    // 1. app token
    const tok = await appToken(secret)
    const g = async (u: string) => {
      const r = await fetch(u.startsWith('http') ? u : GRAPH + u, { headers: { authorization: `Bearer ${tok.access_token}` } })
      const j = await r.json().catch(() => ({}))
      if (r.status === 410) return { resync: true }
      if (!r.ok) throw new Error(r.status === 403 || r.status === 401 ? 'Microsoft refused access to the TonyRW site: the TonyRW admin has not approved the Tony Next sync app yet.' : `Graph ${r.status}: ${j.error?.message ?? ''}`)
      return j
    }

    // 2. where is the Talent folder
    let driveId = state?.drive_id, rootId = state?.root_item_id
    if (!driveId || !rootId) {
      const site = await g(`/sites/${SITE}`)
      const drive = await g(`/sites/${site.id}/drive`)
      const folder = await g(`/drives/${drive.id}/root:/${encodeURIComponent(FOLDER)}`)
      driveId = drive.id; rootId = folder.id
    }

    // 3. read the changes page by page
    const select = 'id,name,parentReference,file,folder,size,lastModifiedDateTime,deleted,sharepointIds,root'
    let next: string | null = full ? `/drives/${driveId}/items/${rootId}/delta?$select=${select}` : state!.delta_link
    let deltaLink: string | null = null, changed = 0, deleted = 0, skipped = 0
    const prefix = new RegExp(`^/drives/[^/]+/root:/${FOLDER.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}/?`, 'i')
    while (next) {
      const page = await g(next)
      if ((page as { resync?: boolean }).resync) { // the saved position expired: start over with a full scan
        await db.from('sync_state').upsert({ project_id: projectId, delta_link: null })
        next = `/drives/${driveId}/items/${rootId}/delta?$select=${select}`; continue
      }
      const items = [], gone: string[] = []
      for (const it of page.value ?? []) {
        if (it.id === rootId || it.root) continue
        if (it.deleted) { gone.push(it.id); continue }
        const parentPath = decodeURIComponent(String(it.parentReference?.path ?? ''))
        if (!prefix.test(parentPath + '/')) continue // outside the Talent folder
        const parent = (parentPath + '/').replace(prefix, '').replace(/\/$/, '')
        // the SharePoint UniqueId is the key the rest of Tony Next links to; never invent one
        const uid = it.sharepointIds?.listItemUniqueId
        if (!uid) { skipped++; continue }
        const isFolder = !!it.folder
        const ext = !isFolder && it.name.includes('.') ? it.name.split('.').pop().toLowerCase() : null
        items.push({ id: uid, item_id: it.id, path: parent ? `${parent}/${it.name}` : it.name, parent, name: it.name, is_folder: isFolder, ext, size: isFolder ? null : it.size ?? null, modified_at: it.lastModifiedDateTime ?? null })
      }
      for (let i = 0; i < Math.max(items.length, 1); i += 400) {
        const { data: n, error } = await db.rpc('talent_sync_apply', { p_project: projectId, p_items: items.slice(i, i + 400), p_deleted: i === 0 ? gone : [] })
        if (error) throw new Error(error.message)
        changed += Number(n ?? 0)
      }
      deleted += gone.length
      next = page['@odata.nextLink'] ?? null
      deltaLink = page['@odata.deltaLink'] ?? deltaLink
    }
    if (full && !skipped) { const { data: n } = await db.rpc('talent_sync_prune', { p_project: projectId, p_before: run!.started_at }); deleted += Number(n ?? 0) }
    // the index is up to date: save the position before the (longer) content phase
    const now = new Date().toISOString()
    await db.from('sync_state').upsert({ project_id: projectId, drive_id: driveId, root_item_id: rootId, delta_link: deltaLink, last_run_at: now, last_ok_at: now, last_status: 'ok', last_error: null })

    // 4. content: files that only link to rows (plans, match reports, individual reports, photos, documents)
    const { data: linked, error: linkErr } = await db.rpc('link_talent_content', { p_project: projectId })
    if (linkErr) throw new Error(`link: ${linkErr.message}`)

    // 5. content: workbooks that changed since they were last read (squads, presence, tests, stats, evaluations, finance, weekly reports)
    // a worker has two seconds of CPU per call and reading one workbook takes most of it: one workbook per call,
    // committed on its own; the Sync Center (and the schedule) call again while work is pending
    // a match report (a small PDF) costs a fraction of a workbook: four of them fit in one call
    const budgetMs = 15_000
    const limit = 8
    const started = Date.now()
    const content = { read: 0, failed: 0, rows: 0, pending: 0, files: [] as { path: string; rows?: number; error?: string; notes?: string[] }[] }
    const { data: pending, error: pendErr } = await db.rpc('talent_content_pending', { p_project: projectId, p_limit: limit })
    if (pendErr) throw new Error(`pending: ${pendErr.message}`)
    const queue = (pending ?? []) as { id: string; item_id: string; path: string; kind: string }[]
    let weight = 0
    for (const f of queue) {
      if (Date.now() - started > budgetMs) break
      const cost = f.kind === 'matchreport' ? 2 : 8
      if (weight && weight + cost > 8) break
      weight += cost
      try {
        const r = await fetch(`${GRAPH}/drives/${driveId}/items/${f.item_id}/content`, { headers: { authorization: `Bearer ${tok.access_token}` } })
        if (!r.ok) throw new Error(`download ${r.status}`)
        const bytes = new Uint8Array(await r.arrayBuffer())
        const parsed = f.kind === 'matchreport'
          ? parseMatchReport(/\.docx$/i.test(f.path) ? (await docxText(bytes)).replace(/\|/g, ' ') : await pdfText(bytes), f.path)
          : parseWorkbook(f.kind, bytes, f.path)
        const { data: n, error } = await db.rpc('talent_apply', { p_file: f.id, p_kind: f.kind, p: parsed.payload })
        if (error) throw new Error(error.message)
        content.read++; content.rows += Number(n ?? 0)
        content.files.push({ path: f.path, rows: Number(n ?? 0), notes: parsed.notes.length ? parsed.notes : undefined })
      } catch (e) {
        const msg = e instanceof Error ? e.message : String(e)
        await db.rpc('talent_content_failed', { p_file: f.id, p_kind: f.kind, p_error: msg })
        content.failed++; content.files.push({ path: f.path, error: msg })
      }
    }
    // membership and photos may depend on players the workbooks just created
    if (content.read) await db.rpc('link_talent_content', { p_project: projectId })
    const { data: left } = await db.rpc('talent_content_pending', { p_project: projectId, p_limit: 1000 })
    content.pending = Array.isArray(left) ? left.length : 0

    const note = [skipped ? `${skipped} items came without a SharePoint id and were left as they were` : null, content.failed ? `${content.failed} workbook(s) could not be read` : null].filter(Boolean).join('; ')
    await finish({ status: 'ok', changed, deleted, error: note || null })
    return json({ ok: true, full, changed, deleted, skipped, linked, content })
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e)
    await db.from('sync_state').upsert({ project_id: projectId, last_run_at: new Date().toISOString(), last_status: 'error', last_error: msg })
    await finish({ status: 'error', error: msg })
    return json({ error: msg }, 502)
  }
})

