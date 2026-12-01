import { useCallback, useEffect, useMemo, useState, type ReactNode } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { ArrowRight, Check, ChevronDown, X, ChevronRight, CircleAlert, FileText, ListChecks, RefreshCcw, RotateCcw, UserRound } from 'lucide-react'
import { supabase } from '../lib/supabase'
import { useAuth, isAdmin } from '../lib/auth'
import { useRefData } from '../lib/scouting'
import { useFileLinks } from '../lib/teams'
import { Alert, Badge, Button, Card, Empty, Input, PageHeader, SearchInput, Segmented, Select, Spinner, Stat, PHONE, cx, scrollX, useMedia } from '../components/ui'
import { PlayerDrawer } from './scouting/Players'
import { REVIEW_KIND as KIND } from '../lib/review'

type Area = 'pathway' | 'profile' | 'documents' | 'squads' | 'scouting' | 'system'
interface Cand { id: string; name: string; birth_year?: number | null; academy?: string | null; stage?: string | null; season?: string | null; selected?: boolean; team?: string | null }
interface Side { id: string; name: string; birth_year: number | null; academy: string | null; camps: string | null }
export interface ReviewItem {
  id: string; kind: string; key: string; area: Area; severity: 1 | 2 | 3; player_id: string | null; team_id: string | null; camp_id: string | null
  title: string; why: string; advice: string | null; data: Record<string, unknown>; status: 'open' | 'done' | 'dismissed' | 'gone'
  first_seen: string; decided_at: string | null; decision: string | null; decision_note: string | null; admin_only: boolean
}

const AREA_LABEL: Record<Area, string> = { pathway: 'Pathway', profile: 'Profiles', documents: 'Documents', squads: 'Squads', scouting: 'Scouting', system: 'System' }
const ROUTES: [string, string][] = [['before_records', 'In the squads before the scouting records start'], ['trial', 'Came through a trial'], ['transfer', 'Came from another club'], ['other', 'Another way']]
const CLASSES: [string, string][] = [['present', 'Attended (a team activity)'], ['match', 'At a match'], ['selection', 'Away with the national team or an invited camp'], ['medical', 'Injured or sick'], ['excused', 'Excused (school, family)'], ['unexcused', 'Absent without a reason'], ['discipline', 'Suspended or excluded'], ['not_expected', 'Not expected that day']]
const DECISION: Record<string, string> = { nt_link_name: 'Name placed', join: 'Records joined', route: 'Way in recorded', did_not_join: 'Did not join', set_academy: 'Academy set', use_document: 'Date taken from the document', set_birth_year: 'Year of birth corrected', same_person: 'Confirmed as his document', set_code: 'Code given a meaning', link_name: 'Name linked to a player', left_reason: 'Reason recorded', noted: 'Noted', dismiss: 'Not an issue', 'resolved by itself': 'Resolved by itself' }
const when = (s: string | null) => (s ? new Date(s).toLocaleDateString('en-GB', { day: 'numeric', month: 'short' }) : '')

export default function ReviewPage() {
  const { profile, can } = useAuth()
  const admin = isAdmin(profile)
  const canDecide = admin || can('players', 2) || can('squads', 2) || can('camps', 2)
  const [items, setItems] = useState<ReviewItem[] | null>(null)
  const [view, setView] = useState<'open' | 'decided'>('open')
  const [area, setArea] = useState<Area | 'all'>('all')
  const [q, setQ] = useState('')
  const [shut, setShut] = useState<Record<string, boolean>>({})
  const [more, setMore] = useState<Record<string, number>>({})
  const phone = useMedia(PHONE)
  // A long screen is no help on a phone: there a group opens when asked, and shows a handful at a time.
  const OPEN_UP_TO = phone ? 3 : 12
  const PAGE = phone ? 6 : 30
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [openPlayer, setOpenPlayer] = useState<string | null>(null)
  const [docs, setDocs] = useState<{ to_read: number; read: number; unreadable: number; failed: number; refiled?: number } | null>(null)
  const [looked, setLooked] = useState<string | null>(null)
  // a notification opens one item (?item=), a link from another screen opens one area (?area=)
  const [params, setParams] = useSearchParams()
  const only = params.get('item')
  useEffect(() => { const a = params.get('area') as Area | null; if (a && a in AREA_LABEL) setArea(a) }, [params])

  const load = useCallback(async () => {
    const qy = supabase.from('review_items').select('*')
    const { data, error } = await (view === 'open' ? qy.eq('status', 'open').order('severity').order('first_seen', { ascending: false }).limit(1000)
      : qy.neq('status', 'open').order('decided_at', { ascending: false }).limit(200))
    if (error) setError(error.message)
    setItems((data as ReviewItem[]) ?? [])
    supabase.from('review_state').select('scanned_at').maybeSingle().then(({ data: st }) => setLooked((st as { scanned_at: string | null } | null)?.scanned_at ?? null))
  }, [view])
  useEffect(() => { setItems(null); load() }, [load])
  useEffect(() => { if (admin) supabase.rpc('doc_reader_status').then(({ data }) => setDocs(data as typeof docs)) }, [admin])

  const refresh = async () => {
    setBusy(true); setError(null)
    const { error } = await supabase.rpc('review_refresh')
    if (error) setError(error.message)
    await load(); setBusy(false)
  }
  const decide = async (it: ReviewItem, action: string, payload: Record<string, unknown> = {}) => {
    setError(null)
    const { error } = await supabase.rpc('review_decide', { p_item: it.id, p_action: action, p_payload: payload })
    if (error) { setError(error.message); return false }
    setItems(list => (list ?? []).filter(x => x.id !== it.id))
    window.dispatchEvent(new Event('tonynext:review'))
    return true
  }

  const shown = useMemo(() => (items ?? []).filter(i => only ? i.id === only : (area === 'all' || i.area === area) && (!q || `${i.title} ${i.why}`.toLowerCase().includes(q.toLowerCase()))), [items, area, q, only])
  const groups = useMemo(() => {
    const m = new Map<string, ReviewItem[]>()
    for (const i of shown) m.set(i.kind, [...(m.get(i.kind) ?? []), i])
    return [...m.entries()].sort((a, b) => Math.min(...a[1].map(x => x.severity)) - Math.min(...b[1].map(x => x.severity)) || b[1].length - a[1].length)
  }, [shown])
  const count = (a: Area | 'all') => (items ?? []).filter(i => a === 'all' || i.area === a).length
  const urgent = (items ?? []).filter(i => i.severity === 1).length
  const fileIds = useMemo(() => shown.map(i => i.data.file_id as string | undefined), [shown])
  const links = useFileLinks(fileIds)

  return (
    <div>
      <PageHeader eyebrow="System" title="Review"
        description="What does not add up, said plainly, with what the system would do about it. Decide once: a decision is remembered, and an item comes back only when its facts change."
        actions={<Button onClick={refresh} loading={busy}><RefreshCcw size={15} /> Look again</Button>} />
      {error && <div className="mb-4"><Alert>{error}</Alert></div>}

      <div className="mb-5 grid gap-3 sm:grid-cols-2 lg:grid-cols-4" data-tour="review-stats">
        <Stat label={view === 'open' ? 'Waiting for a decision' : 'Decided'} value={items ? items.length : '…'} accent />
        <Stat label="Act now" value={view === 'open' ? urgent : '—'} sub="ages, contracts, selected boys not in a squad" />
        <Stat label="Pathway" value={view === 'open' ? count('pathway') : '—'} sub="scouting ↔ finals ↔ squads" />
        {docs ? <Stat label="Documents read" value={`${docs.read + docs.unreadable} / ${docs.to_read}`} sub={docs.to_read > docs.read + docs.unreadable + docs.failed ? 'reading goes on in the background' : [docs.unreadable ? `${docs.unreadable} could not be read` : 'all read', docs.refiled ? `${docs.refiled} moved to the kind they are` : ''].filter(Boolean).join(' · ')} />
          : <Stat label="Profiles and squads" value={view === 'open' ? count('profile') + count('squads') : '—'} />}
      </div>

      <div className="mb-4 flex flex-col gap-2 lg:flex-row lg:items-center" data-tour="review-filters">
        <Segmented value={view} onChange={setView} options={[{ value: 'open', label: 'To decide' }, { value: 'decided', label: 'Decided' }]} />
        <div ref={scrollX} className="scroll-thin scroll-x min-w-0 [&>div]:max-w-none [&>div]:flex-nowrap"><Segmented value={area} onChange={setArea} options={[{ value: 'all', label: 'All', count: count('all') }, ...(Object.keys(AREA_LABEL) as Area[]).filter(a => count(a) > 0).map(a => ({ value: a, label: AREA_LABEL[a], count: count(a) }))]} /></div>
        <SearchInput className="lg:ml-auto lg:w-64" value={q} onChange={setQ} placeholder="Find a name" />
      </div>
      {only && <div className="mb-3 flex items-center gap-2 text-sm"><span className="text-muted">Showing the one item you opened.</span><button onClick={() => setParams({})} className="inline-flex items-center gap-1 font-semibold text-royal hover:underline"><X size={14} /> Show everything</button></div>}

      {!items ? <Spinner /> : shown.length === 0 ? (
        <Card><Empty icon={<ListChecks size={20} />} title={view === 'open' ? 'Nothing waits for a decision' : 'No decisions yet'}>{only ? 'This item is already decided, or it resolved by itself.' : view === 'open' ? 'The system looks again every hour, and tells you every morning what is new.' : ''}</Empty></Card>
      ) : view === 'decided' ? (
        <Card className="divide-y divide-line">
          {shown.map(i => (
            <div key={i.id} className="flex flex-col gap-1 px-4 py-3 sm:flex-row sm:items-center sm:gap-4">
              <div className="min-w-0 flex-1"><div className="truncate text-sm font-semibold">{i.title}</div>
                <div className="text-xs text-muted">{DECISION[i.decision ?? ''] ?? i.decision ?? ''}{i.decision_note ? ` · “${i.decision_note}”` : ''} · {when(i.decided_at)}</div></div>
              {canDecide && i.status !== 'gone' && <Button size="sm" variant="ghost" onClick={() => decide(i, 'reopen')}><RotateCcw size={14} /> Reopen</Button>}
            </div>
          ))}
        </Card>
      ) : (
        <div className="space-y-4" data-tour="review-groups">
          {groups.map(([kind, list]) => {
            const closed = shut[kind] ?? (!only && list.length > OPEN_UP_TO)
            const upTo = more[kind] ?? PAGE
            return (
              <Card key={kind} className="overflow-hidden">
                <button onClick={() => setShut(s => ({ ...s, [kind]: !closed }))} className="flex w-full items-center gap-3 px-4 py-3 text-left hover:bg-paper/60">
                  {closed ? <ChevronRight size={16} className="text-muted" /> : <ChevronDown size={16} className="text-muted" />}
                  <span className={cx('h-2.5 w-2.5 shrink-0 rounded-full', list.some(x => x.severity === 1) ? 'bg-danger' : list.some(x => x.severity === 2) ? 'bg-warn' : 'bg-black/25')} />
                  <span className="min-w-0 flex-1"><span className="font-display text-lg font-semibold leading-tight">{KIND[kind]?.[0] ?? kind}</span>
                    <span className="block text-sm text-muted sm:truncate">{KIND[kind]?.[1] ?? ''}</span></span>
                  <span className="rounded-full bg-ink px-2.5 py-0.5 text-xs font-bold text-white">{list.length}</span>
                </button>
                {!closed && (
                  <div className="divide-y divide-line border-t border-line">
                    {kind === 'squad_no_pathway' && canDecide && <BulkRoute list={list} decide={decide} />}
                    {list.slice(0, upTo).map(i => <Item key={i.id} it={i} canDecide={canDecide} decide={decide} openPlayer={setOpenPlayer} doc={links[(i.data.file_id as string) ?? '']} />)}
                    {list.length > upTo && <button onClick={() => setMore(m => ({ ...m, [kind]: upTo + PAGE }))} className="w-full px-4 py-3 text-sm font-semibold text-royal hover:bg-paper/60">Show {Math.min(PAGE, list.length - upTo)} more · {list.length - upTo} left</button>}
                  </div>
                )}
              </Card>
            )
          })}
        </div>
      )}
      {looked && <p className="mt-4 text-xs text-faint">Last looked {new Date(looked).toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })}. The system looks again every hour; “Look again” does it now.</p>}
      {openPlayer && <PlayerDrawer playerId={openPlayer} onClose={() => setOpenPlayer(null)} onSaved={refresh} onOpenOther={setOpenPlayer} />}
    </div>
  )
}

type Decide = (it: ReviewItem, action: string, payload?: Record<string, unknown>) => Promise<boolean>

/** many squad players came in the same way: set it for all the ones with no scouting record that fits */
function BulkRoute({ list, decide }: { list: ReviewItem[]; decide: Decide }) {
  const none = list.filter(i => !(i.data.candidates as Cand[] | undefined)?.length)
  const [route, setRoute] = useState('')
  const [busy, setBusy] = useState(false)
  if (none.length < 3) return null
  const go = async () => { setBusy(true); for (const i of none) await decide(i, 'route', { route }); setBusy(false) }
  return (
    <div className="flex flex-col gap-2 bg-paper/50 px-4 py-3 text-sm sm:flex-row sm:items-center">
      <span className="flex-1">{none.length} of them have no scouting record that fits by name. If they came in the same way, say it once:</span>
      <Select value={route} onChange={e => setRoute(e.target.value)} className="sm:w-80"><option value="">Choose how they came in…</option>{ROUTES.map(([v, l]) => <option key={v} value={v}>{l}</option>)}</Select>
      <Button size="sm" variant="primary" disabled={!route} loading={busy} onClick={go}>Set for all {none.length}</Button>
    </div>
  )
}

function Item({ it, canDecide, decide, openPlayer, doc }: { it: ReviewItem; canDecide: boolean; decide: Decide; openPlayer: (id: string) => void; doc?: { url: string; name: string } }) {
  const [busy, setBusy] = useState<string | null>(null)
  const act = async (action: string, payload: Record<string, unknown> = {}) => { setBusy(action + JSON.stringify(payload)); await decide(it, action, payload); setBusy(null) }
  return (
    <div className="px-4 py-4">
      <div className="flex items-start gap-3">
        <span className={cx('mt-1.5 h-2 w-2 shrink-0 rounded-full', it.severity === 1 ? 'bg-danger' : it.severity === 2 ? 'bg-warn' : 'bg-black/25')} />
        <div className="min-w-0 flex-1">
          <div className="flex flex-wrap items-center gap-2"><span className="font-semibold">{it.title}</span>{it.severity === 1 && <Badge tone="bad">Act now</Badge>}<span className="text-xs text-faint">since {when(it.first_seen)}</span></div>
          <p className="mt-1 text-sm text-muted">{it.why}</p>
          {it.advice && <p className="mt-2 flex gap-2 rounded-lg bg-info-soft px-3 py-2 text-sm text-text"><CircleAlert size={15} className="mt-0.5 shrink-0 text-info" /><span><b>What the system suggests: </b>{it.advice}</span></p>}
          <Evidence it={it} />
          <div className="mt-3 flex flex-wrap items-center gap-2">
            {canDecide && <Actions it={it} act={act} busy={busy} />}
            {it.player_id && <Button size="sm" variant="ghost" onClick={() => openPlayer(it.player_id!)}><UserRound size={14} /> Open the player</Button>}
            {doc && <a href={doc.url} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1.5 text-sm font-semibold text-royal hover:underline"><FileText size={14} /> Open the document</a>}
            {it.camp_id && <Link to={`/scouting/camps/${it.camp_id}`} className="inline-flex items-center gap-1 text-sm font-semibold text-royal hover:underline">Open the camp sheet <ArrowRight size={14} /></Link>}
            {it.kind === 'matches_incomplete' && <Link to="/matches" className="inline-flex items-center gap-1 text-sm font-semibold text-royal hover:underline">Open Matches <ArrowRight size={14} /></Link>}
            {it.kind === 'files_not_read' && <Link to="/sync" className="inline-flex items-center gap-1 text-sm font-semibold text-royal hover:underline">Open Sync Center <ArrowRight size={14} /></Link>}
            {it.kind === 'coaches_waiting' && <Link to="/users" className="inline-flex items-center gap-1 text-sm font-semibold text-royal hover:underline">Open Users <ArrowRight size={14} /></Link>}
            {it.kind === 'missing_documents' && <Link to="/player-files" className="inline-flex items-center gap-1 text-sm font-semibold text-royal hover:underline">Open Player files <ArrowRight size={14} /></Link>}
          </div>
        </div>
      </div>
    </div>
  )
}

/** the facts behind an item, where a sentence is not enough */
function Evidence({ it }: { it: ReviewItem }) {
  const d = it.data
  if (it.kind === 'scouting_duplicate') {
    const sides = [d.a, d.b] as Side[]
    return <div className="mt-2 grid gap-2 sm:grid-cols-2">{sides.map((s, n) => (
      <div key={s.id} className="rounded-lg border border-line px-3 py-2 text-sm"><div className="label-caps text-muted">Record {n === 0 ? 'A' : 'B'}</div>
        <div className="font-semibold">{s.name} <span className="font-normal text-muted">· born {s.birth_year ?? '?'}</span></div><div className="text-muted">{s.academy ?? 'No academy'}</div><div className="text-xs text-muted">{s.camps ?? 'No camps'}</div></div>))}</div>
  }
  if (it.kind === 'missing_documents') {
    const rows: [string, string[]][] = [['No identity document', d.no_identity as string[]], ['No registration agreement', d.no_agreement as string[]], ['No parental consent', d.no_consent as string[]]]
    return <div className="mt-2 space-y-1 text-sm">{rows.filter(r => r[1]?.length).map(([l, names]) => <div key={l}><span className="font-semibold">{l} ({names.length}): </span><span className="text-muted">{names.join(', ')}</span></div>)}</div>
  }
  return null
}

function Actions({ it, act, busy }: { it: ReviewItem; act: (a: string, p?: Record<string, unknown>) => void; busy: string | null }) {
  const ref = useRefData()
  const d = it.data
  const cands = (d.candidates as Cand[] | undefined) ?? []
  const [route, setRoute] = useState('')
  const [note, setNote] = useState('')
  const [pick, setPick] = useState('')
  const [year, setYear] = useState(String(d.birth_year ?? ''))
  const dismiss = (label = 'Not an issue') => <Button size="sm" variant="ghost" loading={busy?.startsWith('dismiss')} onClick={() => act('dismiss', note ? { note } : {})}>{label}</Button>
  const candRows = (action: string, label: string): ReactNode => cands.length > 0 && (
    <div className="w-full space-y-1.5">{cands.map(c => (
      <div key={c.id} className="flex flex-col gap-2 rounded-lg border border-line px-3 py-2 text-sm sm:flex-row sm:items-center">
        <div className="min-w-0 flex-1"><span className="font-semibold">{c.name}</span>{c.birth_year ? <span className="text-muted"> · born {c.birth_year}</span> : null}
          <div className="text-xs text-muted">{[c.academy, c.team, c.stage ? `${c.stage.replace('_', ' ')} ${c.season ?? ''}` : null, c.selected ? 'selected at the national final' : null].filter(Boolean).join(' · ')}</div></div>
        <Button size="sm" variant={c.selected || cands.length === 1 ? 'primary' : 'secondary'} loading={busy === action + JSON.stringify({ player: c.id })} onClick={() => act(action, { player: c.id })}><Check size={14} /> {label}</Button>
      </div>))}</div>
  )
  switch (it.kind) {
    case 'squad_no_pathway': return (<>
      {candRows('join', 'Same boy: join the records')}
      <Select value={route} onChange={e => setRoute(e.target.value)} className="w-72"><option value="">He came in another way…</option>{ROUTES.map(([v, l]) => <option key={v} value={v}>{l}</option>)}</Select>
      {route && <Input value={note} onChange={e => setNote(e.target.value)} placeholder="A note (which club, which trial)" className="w-64" />}
      {route && <Button size="sm" variant="primary" loading={busy?.startsWith('route')} onClick={() => act('route', { route, note })}>Save</Button>}
    </>)
    case 'selected_not_in_squad': return (<>
      {candRows('join', 'It is him: join the records')}
      <Input value={note} onChange={e => setNote(e.target.value)} placeholder="Why he did not join" className="w-64" />
      <Button size="sm" disabled={!note.trim()} loading={busy?.startsWith('did_not_join')} onClick={() => act('did_not_join', { note })}>He did not join</Button>
    </>)
    case 'no_academy': return (<>
      <Select value={pick} onChange={e => setPick(e.target.value)} className="w-72"><option value="">Choose his academy…</option>{ref.academies.map(a => <option key={a.id} value={a.id}>{a.name}</option>)}</Select>
      <Button size="sm" variant="primary" disabled={!pick} loading={busy?.startsWith('set_academy')} onClick={() => act('set_academy', { academy: pick })}>Save</Button>
      {dismiss('He had no academy')}
    </>)
    case 'birth_date_in_document': case 'birth_date_differs': return (<>
      <Button size="sm" variant="primary" loading={busy?.startsWith('use_document')} onClick={() => act('use_document')}><Check size={14} /> Use the document's date</Button>
      {dismiss(it.kind === 'birth_date_differs' ? 'The profile is right' : 'Leave it empty')}
    </>)
    case 'document_other_person': return (<>
      <Button size="sm" variant="primary" loading={busy?.startsWith('same_person')} onClick={() => act('same_person')}>It is his document</Button>{dismiss('I will move the file')}
    </>)
    case 'too_old_for_team': return (<>
      <Input value={year} onChange={e => setYear(e.target.value)} className="w-24" inputMode="numeric" />
      <Button size="sm" variant="primary" disabled={!/^\d{4}$/.test(year) || year === String(d.birth_year)} loading={busy?.startsWith('set_birth_year')} onClick={() => act('set_birth_year', { birth_year: Number(year) })}>Correct the year</Button>
      {dismiss('He is cleared to play there')}
    </>)
    case 'unknown_attendance_code': return (<>
      <Input value={note} onChange={e => setNote(e.target.value)} placeholder={(d.label as string) ?? 'What it means'} className="w-56" />
      <Select value={pick} onChange={e => setPick(e.target.value)} className="w-72"><option value="">How it counts…</option>{CLASSES.map(([v, l]) => <option key={v} value={v}>{l}</option>)}</Select>
      <Button size="sm" variant="primary" disabled={!pick} loading={busy?.startsWith('set_code')} onClick={() => act('set_code', { class: pick, label: note })}>Save</Button>
    </>)
    case 'unmatched_name': return (<>
      <Select value={pick} onChange={e => setPick(e.target.value)} className="w-72"><option value="">Who is it…</option>{cands.map(c => <option key={c.id} value={c.id}>{c.name}</option>)}</Select>
      <Button size="sm" variant="primary" disabled={!pick} loading={busy?.startsWith('link_name')} onClick={() => act('link_name', { player: pick })}>It is him</Button>{dismiss('Leave it out')}
    </>)
    case 'nt_unmatched_name': return (<>
      <Select value={pick} onChange={e => setPick(e.target.value)} className="w-72"><option value="">Who is it…</option>{cands.map(c => <option key={c.id} value={c.id}>{c.name}</option>)}</Select>
      <Button size="sm" variant="primary" disabled={!pick} loading={busy?.startsWith('nt_link_name')} onClick={() => act('nt_link_name', { player: pick })}>It is him</Button>
      <Link to="/national-team" className="inline-flex items-center gap-1 text-sm font-semibold text-royal hover:underline">Open National team <ArrowRight size={14} /></Link>
    </>)
    case 'left_team': return (<>
      <Input value={note} onChange={e => setNote(e.target.value)} placeholder="Why he left" className="w-72" />
      <Button size="sm" variant="primary" disabled={!note.trim()} loading={busy?.startsWith('left_reason')} onClick={() => act('left_reason', { note })}>Record</Button>
    </>)
    case 'scouting_duplicate': return (<>
      <Button size="sm" variant="primary" loading={busy === 'join' + JSON.stringify({ keep: (d.a as Side).id })} onClick={() => act('join', { keep: (d.a as Side).id })}>One boy: keep record A</Button>
      <Button size="sm" loading={busy === 'join' + JSON.stringify({ keep: (d.b as Side).id })} onClick={() => act('join', { keep: (d.b as Side).id })}>One boy: keep record B</Button>
      {dismiss('Two different boys')}
    </>)
    case 'selected_not_invited': return (<>
      <Input value={note} onChange={e => setNote(e.target.value)} placeholder="Why (left out, injured, could not come…)" className="w-72" />
      <Button size="sm" variant="primary" disabled={!note.trim()} loading={busy?.startsWith('noted')} onClick={() => act('noted', { note })}>It was a decision</Button>
      {typeof d.next_camp_id === 'string' && <Link to={`/scouting/camps/${d.next_camp_id}`} className="inline-flex items-center gap-1 text-sm font-semibold text-royal hover:underline">Open {String(d.next ?? 'the next stage')} to add him <ArrowRight size={14} /></Link>}
    </>)
    case 'contract_ending': case 'contract_ended': case 'unexcused_absences': case 'long_injury': case 'missing_documents':
      return <Button size="sm" loading={busy?.startsWith('noted')} onClick={() => act('noted')}><Check size={14} /> Noted, it is being handled</Button>
    case 'camp_not_closed': case 'decisions_unpublished': case 'matches_incomplete': case 'files_not_read': case 'coaches_waiting': return null
    default: return dismiss()
  }
}
