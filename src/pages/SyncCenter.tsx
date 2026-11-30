import { useCallback, useEffect, useState } from 'react'
import { CheckCircle2, CircleAlert, Clock, FileSpreadsheet, RefreshCcw, Users } from 'lucide-react'
import { supabase } from '../lib/supabase'
import { useAuth } from '../lib/auth'
import { Alert, Badge, Button, Card, Modal, PageHeader, Stat, scrollX } from '../components/ui'

interface State { last_run_at: string | null; last_ok_at: string | null; last_status: string | null; last_error: string | null; delta_link: string | null }
interface Run { id: string; started_at: string; finished_at: string | null; status: 'running' | 'ok' | 'error'; full_scan: boolean; scheduled?: boolean; changed: number; deleted: number; error: string | null }
interface ContentStats {
  kinds: { kind: string; files: number; read: number; stale: number; errors: number; last: string | null }[]
  errors: { path: string; error: string; attempts: number }[]
  linked: { plans: number; reports: number; evaluations: number; photos: number; documents: number }
}
interface ContentResult { read: number; failed: number; rows: number; pending: number; files: { path: string; rows?: number; error?: string; notes?: string[] }[] }
const KIND_LABEL: Record<string, string> = { presence: 'Presence control', speed: 'Speed tests', weight: 'Weight and height', matchstats: 'Match stats', squad: 'Squad boards', evaluations: 'Evaluations', finance: 'Finance ledgers', weekreport: 'Weekly staff reports', matchreport: 'Match reports (score, half time)' }
const when = (s: string | null) => s ? new Date(s).toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' }) : '—'

interface Candidate { id: string; name: string; teams: string | null }
interface OpenName { player_id: string; name: string; teams: string | null; candidates: Candidate[] }

/** Names in the files that fit more than one player: the system joins a record only when one player fits; these wait for a person. */
function OpenNames() {
  const { can } = useAuth()
  const canEdit = can('players', 2)
  const [rows, setRows] = useState<OpenName[] | null>(null)
  const [ask, setAsk] = useState<{ row: OpenName; into: Candidate | null } | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('tony_identity_open')
    if (error) setError(error.message); else setRows((data as OpenName[]) ?? [])
  }, [])
  useEffect(() => { load() }, [load])
  async function decide() {
    if (!ask) return
    setBusy(true); setError(null)
    const { error } = ask.into
      ? await supabase.rpc('merge_players', { p_keep: ask.into.id, p_drop: ask.row.player_id })
      : await supabase.rpc('tony_identity_keep', { p_player: ask.row.player_id })
    setBusy(false)
    if (error) { setError(error.message); return }
    setAsk(null); load()
  }
  if (!rows?.length && !error) return null
  return (
    <Card data-tour="sync-names" className="mb-5 overflow-hidden">
      <div className="border-b border-line bg-paper/70 px-4 py-2.5">
        <div className="flex items-center gap-2 text-xs font-semibold text-muted"><Users size={14} /> Names that fit more than one player <Badge tone="warn">{rows?.length ?? 0}</Badge></div>
        <div className="text-xs text-muted">The files sometimes write a player by his first name or nickname. When exactly one player fits, the records are joined automatically; these fit several, so a person decides. Joining moves everything the record holds (attendance, tests, matches, evaluations) to the chosen player.</div>
      </div>
      {error && <div className="p-3"><Alert tone="bad">{error}</Alert></div>}
      <ul className="divide-y divide-line">{rows?.map(r => (
        <li key={r.player_id} className="flex flex-wrap items-center gap-x-3 gap-y-2 px-4 py-2.5 text-sm">
          <div className="w-56"><div className="font-semibold">{r.name}</div><div className="text-xs text-muted">{r.teams ?? 'No squad'}</div></div>
          <div className="flex flex-1 flex-wrap gap-2">
            {r.candidates.map(c => (
              <button key={c.id} disabled={!canEdit} onClick={() => setAsk({ row: r, into: c })} title={c.teams ?? undefined}
                className="rounded-lg border border-line-2 bg-card px-2.5 py-1 text-left text-xs hover:border-royal hover:text-royal disabled:opacity-60">
                <span className="font-semibold">{c.name}</span>{c.teams && <span className="ml-1.5 text-muted">{c.teams}</span>}
              </button>
            ))}
            <button disabled={!canEdit} onClick={() => setAsk({ row: r, into: null })} className="rounded-lg border border-dashed border-line-2 px-2.5 py-1 text-xs text-muted hover:border-text hover:text-text disabled:opacity-60">A different player</button>
          </div>
        </li>
      ))}</ul>
      <Modal open={!!ask} onClose={() => setAsk(null)} title={ask?.into ? 'Join the two records' : 'Keep as a separate player'}
        footer={<><Button variant="ghost" onClick={() => setAsk(null)}>Cancel</Button><Button variant="primary" loading={busy} onClick={decide}>{ask?.into ? 'Join' : 'Keep separate'}</Button></>}>
        {ask && (ask.into
          ? <p className="text-sm">“{ask.row.name}”{ask.row.teams ? ` (${ask.row.teams})` : ''} is <b>{ask.into.name}</b>. Everything recorded under “{ask.row.name}” moves to {ask.into.name}, and the files that write him this way will find him from now on. This cannot be undone.</p>
          : <p className="text-sm">“{ask.row.name}”{ask.row.teams ? ` (${ask.row.teams})` : ''} is none of the players listed. The record stays as it is and will not be asked about again.</p>)}
      </Modal>
    </Card>
  )
}

export default function SyncCenterPage() {
  const [state, setState] = useState<State | null>(null)
  const [runs, setRuns] = useState<Run[]>([])
  const [stats, setStats] = useState<{ files: number; folders: number } | null>(null)
  const [content, setContent] = useState<ContentStats | null>(null)
  const [result, setResult] = useState<ContentResult | null>(null)
  const [busy, setBusy] = useState(false)
  const [msg, setMsg] = useState<{ tone: 'good' | 'bad' | 'info'; text: string } | null>(null)

  const load = useCallback(async () => {
    const [s, r, t, c] = await Promise.all([
      supabase.from('sync_state').select('last_run_at, last_ok_at, last_status, last_error, delta_link').maybeSingle(),
      supabase.from('sync_runs').select('*').order('started_at', { ascending: false }).limit(20),
      supabase.rpc('talent_folder_stats'),
      supabase.rpc('talent_content_stats'),
    ])
    setState((s.data as State) ?? null); setRuns((r.data as Run[]) ?? []); setStats(t.data as { files: number; folders: number }); setContent((c.data as ContentStats) ?? null)
  }, [])
  useEffect(() => { load() }, [load])

  async function run(opts: { full?: boolean; content?: boolean }) {
    setBusy(true); setMsg(null); setResult(null)
    // a content run reads a few workbooks per call (the sync worker has little CPU) and is called again while files are pending
    const total: ContentResult = { read: 0, failed: 0, rows: 0, pending: 0, files: [] }
    let changed = 0, deleted = 0, full = false, text: string | undefined
    for (let i = 0; i < 400; i++) {
      const { data, error } = await supabase.functions.invoke('sharepoint-sync', { body: i === 0 ? opts : { content: true } })
      text = (data as { error?: string; message?: string } | null)?.error
      if (error) { try { const j = await (error as { context?: Response }).context?.json(); text = j?.message ?? j?.error } catch { /* */ } text ??= error.message }
      if (text) break
      const d = data as { changed: number; deleted: number; full: boolean; content?: ContentResult }
      changed += d.changed; deleted += d.deleted; full ||= d.full
      const c = d.content
      if (c) { total.read += c.read; total.failed += c.failed; total.rows += c.rows; total.pending = c.pending; total.files.push(...c.files); setResult({ ...total, files: [...total.files] }) }
      setMsg({ tone: 'info', text: `Reading the files… ${total.read} file${total.read === 1 ? '' : 's'} read, ${c?.pending ?? 0} pending.` })
      if (!opts.content || !c || c.pending === 0 || (c.read === 0 && c.failed === 0)) break
    }
    setBusy(false)
    if (text) setMsg({ tone: text === 'not_configured' || /^Waiting/.test(text) ? 'info' : 'bad', text: /not_configured|secret is not set/i.test(text) ? 'The Microsoft secret is not set yet. Once the owner pastes MS_CLIENT_SECRET into Supabase, run the sync again.' : text })
    else {
      const tail = ` Content: ${total.read} workbook${total.read === 1 ? '' : 's'} read (${total.rows.toLocaleString()} rows)${total.failed ? `, ${total.failed} failed` : ''}${total.pending ? `, ${total.pending} still pending (the schedule reads one every minute)` : ''}.`
      setMsg({ tone: total.failed ? 'info' : 'good', text: `${full ? 'Full scan done' : 'Up to date'}: ${changed} new or changed, ${deleted} removed.${tail}` })
    }
    load()
  }
  async function reread() {
    if (!confirm('Read every workbook in the Talent folder again? Existing content from the files is replaced by what the files hold now.')) return
    await supabase.rpc('talent_content_reset')
    await run({ content: true })
  }

  const ok = state?.last_status === 'ok'
  const waiting = !ok && /^Waiting for the TonyRW admin/.test(state?.last_error ?? '')
  return (
    <div>
      <PageHeader eyebrow="System" title="Sync Center" description="Tony Next reads the shared Talent folder in SharePoint through the Tony Next sync app. Every change there (new files, renames, moves, deletions) reaches the Files screen and the links across the system."
        actions={<><Button onClick={() => run({ full: true })} disabled={busy}>Full scan</Button><Button variant="primary" loading={busy} onClick={() => run({})}><RefreshCcw size={15} /> Sync now</Button></>} />
      <div data-tour="sync-status" className="mb-5 grid grid-cols-2 gap-3 lg:grid-cols-4">
        <Stat accent label="Status" value={!state ? 'Not connected' : ok ? 'Connected' : waiting ? 'Waiting' : 'Error'} sub={state?.last_ok_at ? `Last good sync ${when(state.last_ok_at)}` : 'Waiting for Microsoft approval'} />
        <Stat label="Last run" value={when(state?.last_run_at ?? null)} sub="Runs on its own every 15 minutes" />
        <Stat label="Files" value={stats?.files?.toLocaleString() ?? '—'} sub="in the Talent folder index" />
        <Stat label="Folders" value={stats?.folders?.toLocaleString() ?? '—'} />
      </div>
      {msg && <div className="mb-4"><Alert tone={msg.tone}>{msg.text}</Alert></div>}
      {state?.last_status === 'error' && state.last_error && !msg && <div className="mb-4"><Alert tone={waiting ? 'info' : 'bad'}>{state.last_error}</Alert></div>}

      <Card data-tour="sync-content" className="mb-5 overflow-hidden">
        <div className="flex flex-wrap items-center justify-between gap-2 border-b border-line bg-paper/70 px-4 py-2.5">
          <div>
            <div className="text-xs font-semibold text-muted">Content inside the files</div>
            <div className="text-xs text-muted">Squads, presence, tests, match stats, evaluations, finance and weekly reports come from the workbooks, and the score of a match from its report; plans, photos and documents are linked by name. The files are the source of truth: what is in them is what the screens show.</div>
          </div>
          <div className="flex flex-wrap gap-2">
            <Button onClick={reread} disabled={busy}>Re-read all workbooks</Button>
            <Button variant="primary" loading={busy} onClick={() => run({ content: true })}><FileSpreadsheet size={15} /> Reconcile content now</Button>
          </div>
        </div>
        {!content ? <p className="px-4 py-6 text-center text-sm text-muted">Loading…</p> : (
          <div className="grid gap-0 lg:grid-cols-[1fr_auto]">
            <div ref={scrollX} data-pin="" className="scroll-x scroll-thin"><table className="w-full min-w-[520px] text-sm">
              <thead><tr className="text-left text-xs text-muted"><th className="px-4 py-2 font-medium">Workbooks</th><th className="px-2 py-2 text-right font-medium">Files</th><th className="px-2 py-2 text-right font-medium">Read</th><th className="px-2 py-2 text-right font-medium">Pending</th><th className="px-2 py-2 text-right font-medium">Errors</th><th className="px-4 py-2 font-medium">Last read</th></tr></thead>
              <tbody className="divide-y divide-line">
                {content.kinds.map(k => (
                  <tr key={k.kind}>
                    <td className="px-4 py-1.5">{KIND_LABEL[k.kind] ?? k.kind}</td>
                    <td className="px-2 py-1.5 text-right tabular-nums">{k.files}</td>
                    <td className="px-2 py-1.5 text-right tabular-nums">{k.read}</td>
                    <td className="px-2 py-1.5 text-right tabular-nums">{k.stale ? <Badge tone="warn">{k.stale}</Badge> : <span className="text-muted">0</span>}</td>
                    <td className="px-2 py-1.5 text-right tabular-nums">{k.errors ? <Badge tone="bad">{k.errors}</Badge> : <span className="text-muted">0</span>}</td>
                    <td className="px-4 py-1.5 text-muted">{when(k.last)}</td>
                  </tr>
                ))}
                {!content.kinds.length && <tr><td colSpan={6} className="px-4 py-4 text-center text-muted">No workbook recognised in the index yet.</td></tr>}
              </tbody>
            </table></div>
            <div className="grid grid-cols-5 gap-3 border-t border-line p-4 lg:grid-cols-1 lg:border-l lg:border-t-0">
              {([['plans', 'Training plans'], ['reports', 'Match reports'], ['evaluations', 'Individual reports'], ['photos', 'Player photos'], ['documents', 'Player documents']] as const).map(([k, l]) => (
                <div key={k}><div className="text-lg font-semibold tabular-nums">{content.linked[k]}</div><div className="text-xs text-muted">{l} linked</div></div>
              ))}
            </div>
          </div>
        )}
        {!!content?.errors.length && (
          <ul className="divide-y divide-line border-t border-line bg-danger/5 text-xs">{content.errors.map(e => (
            <li key={e.path} className="flex flex-wrap gap-x-3 px-4 py-1.5"><span className="font-medium">{e.path}</span><span className="text-danger">{e.error}</span><span className="text-muted">attempt {e.attempts} of 5</span></li>
          ))}</ul>
        )}
        {result && result.files.length > 0 && (
          <details className="border-t border-line text-xs">
            <summary className="cursor-pointer px-4 py-2 text-muted">What this run read ({result.files.length} files)</summary>
            <ul className="divide-y divide-line">{result.files.map(f => (
              <li key={f.path} className="flex flex-wrap gap-x-3 px-4 py-1.5"><span className="font-medium">{f.path}</span>{f.error ? <span className="text-danger">{f.error}</span> : <span className="text-muted">{f.rows} rows</span>}{f.notes?.map(n => <span key={n} className="text-warn">{n}</span>)}</li>
            ))}</ul>
          </details>
        )}
      </Card>

      <OpenNames />

      <Card data-tour="sync-runs" className="overflow-hidden">
        <div className="border-b border-line bg-paper/70 px-4 py-2.5 text-xs font-semibold text-muted">Recent runs</div>
        {!runs.length ? <p className="px-4 py-6 text-center text-sm text-muted">No sync has run yet.</p> : (
          <ul className="divide-y divide-line">{runs.map(r => (
            <li key={r.id} className="flex flex-wrap items-center gap-x-4 gap-y-1 px-4 py-2.5 text-sm">
              {r.status === 'ok' ? <CheckCircle2 size={16} className="text-good" /> : r.status === 'error' ? <CircleAlert size={16} className="text-danger" /> : <Clock size={16} className="text-warn" />}
              <span className="w-36 text-muted">{when(r.started_at)}</span>
              <span className="flex w-40 gap-1.5">{r.full_scan && <Badge>Full scan</Badge>}{r.scheduled && <Badge tone="info">Automatic</Badge>}{!r.full_scan && !r.scheduled && <Badge>Manual</Badge>}</span>
              <span>{r.status === 'error' ? <span className="text-danger">{r.error}</span> : r.status === 'running' ? 'Running…' : `${r.changed} new or changed · ${r.deleted} removed`}</span>
            </li>
          ))}</ul>
        )}
      </Card>
    </div>
  )
}
