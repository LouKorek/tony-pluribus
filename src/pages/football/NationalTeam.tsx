import { useCallback, useEffect, useMemo, useState } from 'react'
import { Link } from 'react-router-dom'
import { Check, Download, FileSpreadsheet, FileText, Flag, FolderSync, Pencil, Plus } from 'lucide-react'
import { supabase, errMsg } from '../../lib/supabase'
import { useAuth, isAdmin } from '../../lib/auth'
import { useFileLinks } from '../../lib/teams'
import { today } from '../../lib/day'
import { Alert, Badge, Button, Card, DeleteButton, Empty, Field, Input, Modal, PageHeader, SearchInput, Segmented, Select, Spinner, Stat, Textarea, cx, scrollX } from '../../components/ui'
import { PlayerDrawer } from '../scouting/Players'

type Status = 'called' | 'joined' | 'withdrawn' | 'standby'
type Source = 'attendance' | 'sheet' | 'manual'
interface Callup {
  id: string; player_id: string; first_name: string; last_name: string; birth_year: number | null
  nt_team: string | null; team_guessed: boolean; event: string | null; starts_on: string; ends_on: string | null; status: Status; source: Source
  sessions_missed: number; matches_missed: number; tony_team: string | null; tony_season: string | null; link: string | null; notes: string | null; caps: number
}
interface Appearance {
  id: string; player_id: string; first_name: string; last_name: string; callup_id: string | null; nt_team: string | null; played_on: string | null
  opponent: string | null; competition: string | null; started: boolean | null; minutes: number | null; goals: number; assists: number; notes: string | null; source: 'sheet' | 'manual'
}
interface NtFile { id: string; name: string; path: string; modified_at: string; ext: string | null }
interface Overview { callups: Callup[]; appearances: Appearance[]; files: NtFile[]; folder: boolean; workbook: { path: string; read_at: string | null; rows: number | null; error: string | null } | null }
interface SquadPlayer { id: string; first_name: string; last_name: string; birth_year: number | null }

const TEAMS = ['U15', 'U17', 'U20', 'U23', 'Senior']
const STATUS_LABEL: Record<Status, string> = { called: 'Called up', joined: 'Joined', withdrawn: 'Withdrawn', standby: 'Standby' }
const SOURCE_LABEL: Record<Source, [string, string]> = {
  attendance: ['Presence sheets', 'Built from the NT days in the presence sheets. Its dates and what he missed follow the sheets; the national team and what it was for are yours to complete.'],
  sheet: ['Workbook', 'A row of the workbook in the National Team folder. Change it there.'],
  manual: ['Entered here', 'Entered on this screen, or its dates were changed here. The sheets only count what he missed.'],
}
const BY_AGE = 'by-age' // the choice that hands the age group back to the guess from the player's age
const DAY_MS = 86_400_000
const RECENT_DAYS = 3 // the sheets are filled a few days late: a call-up whose last NT day is this recent is still running
const pname = (p: { first_name: string; last_name: string }) => (p.last_name && p.last_name !== '—' ? `${p.last_name.toUpperCase()} ${p.first_name}` : p.first_name)
const fmt = (d: string | null) => (d ? new Date(d + 'T00:00:00').toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric' }) : '')
const range = (c: { starts_on: string; ends_on: string | null }) => (c.ends_on && c.ends_on !== c.starts_on ? `${fmt(c.starts_on).replace(/ \d{4}$/, '')} – ${fmt(c.ends_on)}` : fmt(c.starts_on))
const days = (c: { starts_on: string; ends_on: string | null }) => Math.round((Date.parse(c.ends_on ?? c.starts_on) - Date.parse(c.starts_on)) / DAY_MS) + 1
const seasonOf = (d: string) => { const y = Number(d.slice(0, 4)), m = Number(d.slice(5, 7)); const a = m >= 8 ? y : y - 1; return `${a}-${a + 1}` }

export default function NationalTeamPage() {
  const { can } = useAuth()
  const canEdit = can('squads', 2)
  const [data, setData] = useState<Overview | null>(null)
  const [tab, setTab] = useState<'players' | 'callups' | 'appearances' | 'folder'>('players')
  const [team, setTeam] = useState('all')
  const [season, setSeason] = useState('all')
  const [q, setQ] = useState('')
  const [err, setErr] = useState<string | null>(null)
  const [editing, setEditing] = useState<Partial<Callup> | null>(null)
  const [cap, setCap] = useState<Partial<Appearance> | null>(null)
  const [open, setOpen] = useState<string | null>(null)

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('nt_overview')
    if (error) setErr(errMsg(error))
    setData((data as Overview) ?? { callups: [], appearances: [], files: [], folder: false, workbook: null })
  }, [])
  useEffect(() => { load() }, [load])

  const now = today()
  const seasons = useMemo(() => [...new Set((data?.callups ?? []).map(c => seasonOf(c.starts_on)))].sort().reverse(), [data])
  const match = useCallback((x: { first_name: string; last_name: string; nt_team: string | null }, day: string | null) =>
    (team === 'all' || x.nt_team === team) && (season === 'all' || (day !== null && seasonOf(day) === season)) && (!q || pname(x).toLowerCase().includes(q.toLowerCase())), [team, season, q])
  const callups = useMemo(() => (data?.callups ?? []).filter(c => match(c, c.starts_on)), [data, match])
  const appearances = useMemo(() => (data?.appearances ?? []).filter(a => match(a, a.played_on)), [data, match])
  const live = callups.filter(c => c.status !== 'withdrawn')
  const away = live.filter(c => c.starts_on <= now && Date.parse(c.ends_on ?? c.starts_on) >= Date.parse(now) - RECENT_DAYS * DAY_MS)
  const guessed = (data?.callups ?? []).filter(c => c.team_guessed)
  const players = useMemo(() => {
    const m = new Map<string, { id: string; name: string; birth_year: number | null; tony: string | null; teams: Set<string>; callups: number; days: number; sessions: number; matches: number; caps: number; minutes: number; goals: number; last: Callup }>()
    for (const c of live) {
      const p = m.get(c.player_id) ?? { id: c.player_id, name: pname(c), birth_year: c.birth_year, tony: c.tony_team, teams: new Set<string>(), callups: 0, days: 0, sessions: 0, matches: 0, caps: 0, minutes: 0, goals: 0, last: c }
      p.callups += 1; p.days += days(c); p.sessions += c.sessions_missed; p.matches += c.matches_missed
      if (c.nt_team) p.teams.add(c.nt_team + (c.team_guessed ? '?' : ''))
      if (c.starts_on > p.last.starts_on) { p.last = c; p.tony = c.tony_team ?? p.tony }
      m.set(c.player_id, p)
    }
    for (const a of appearances) { const p = m.get(a.player_id); if (p) { p.caps += 1; p.minutes += a.minutes ?? 0; p.goals += a.goals } }
    return [...m.values()].sort((a, b) => b.last.starts_on.localeCompare(a.last.starts_on))
  }, [live, appearances])
  const counts = (t: string) => (data?.callups ?? []).filter(c => t === 'all' || c.nt_team === t).length

  const setCallupTeam = async (c: Callup, t: string) => {
    const { error } = await supabase.from('nt_callups').update(t === BY_AGE ? { team_guessed: true } : { nt_team: t, team_guessed: false }).eq('id', c.id)
    if (error) setErr(errMsg(error)); else load()
  }
  const remove = async (table: 'nt_callups' | 'nt_appearances', id: string) => {
    const { error } = await supabase.from(table).delete().eq('id', id)
    if (error) setErr(errMsg(error)); else load()
  }

  return (
    <div>
      <PageHeader eyebrow="Teams" title="National team"
        description="Tony players called up to Rwanda's national teams: who, for which team, for how long, and what they played. Read from the NT days of the presence sheets and from the workbook in the National Team folder."
        actions={canEdit ? <><Button onClick={() => setCap({ played_on: now })}><Plus size={16} /> Add an appearance</Button><Button variant="primary" onClick={() => setEditing({ starts_on: now, status: 'called' })}><Plus size={16} /> Add a call-up</Button></> : undefined} />
      {err && <div className="mb-4"><Alert>{err}</Alert></div>}

      {!data ? <Spinner /> : (<>
        <div className="mb-5 grid grid-cols-2 gap-3 max-sm:[&>*:first-child]:col-span-2 lg:grid-cols-5" data-tour="nt-stats">
          <Stat label="Players called up" value={players.length} accent sub={season === 'all' ? 'since the records start' : `in ${season.replace('-20', '/')}`} />
          <Stat label="With a national team now" value={away.length} sub={away.length ? away.slice(0, 3).map(c => pname(c).split(' ')[0]).join(', ') + (away.length > 3 ? '…' : '') : 'no one at the moment'} />
          <Stat label="Call-ups" value={live.length} sub={`${live.reduce((s, c) => s + days(c), 0)} days away in all`} />
          <Stat label="Tony sessions missed" value={live.reduce((s, c) => s + c.sessions_missed, 0)} sub="not counted against the player" />
          <Stat label="Appearances" value={appearances.length} sub={appearances.length ? `${appearances.reduce((s, a) => s + a.goals, 0)} goals · ${appearances.reduce((s, a) => s + (a.minutes ?? 0), 0).toLocaleString()} minutes` : 'none recorded yet'} />
        </div>

        {guessed.length > 0 && canEdit && (
          <div className="mb-4 rounded-xl border border-warn/40 bg-warn/5 px-4 py-3 text-sm" data-tour="nt-guess">
            <b>{guessed.length} call-up{guessed.length > 1 ? 's' : ''} with the age group taken from the player's age.</b> The presence sheets say NT and not which national team.
            In the Call-ups tab, confirm the team with one click or pick another. You can change it again at any time, and the dates keep following the sheets.
          </div>
        )}

        <div className="mb-4 flex flex-col gap-2 lg:flex-row lg:items-center" data-tour="nt-filters">
          <Segmented value={tab} onChange={setTab} options={[{ value: 'players', label: 'Players', count: players.length }, { value: 'callups', label: 'Call-ups', count: callups.length }, { value: 'appearances', label: 'Appearances', count: appearances.length }, { value: 'folder', label: 'Folder' }]} />
          {tab !== 'folder' && <>
            <Select className="lg:w-40" value={team} onChange={e => setTeam(e.target.value)} aria-label="National team">
              <option value="all">All teams ({counts('all')})</option>{TEAMS.filter(t => counts(t) > 0).map(t => <option key={t} value={t}>Rwanda {t} ({counts(t)})</option>)}
            </Select>
            <Select className="lg:w-40" value={season} onChange={e => setSeason(e.target.value)} aria-label="Season">
              <option value="all">All seasons</option>{seasons.map(s => <option key={s} value={s}>{s.replace('-20', '/')}</option>)}
            </Select>
            <SearchInput className="lg:ml-auto lg:w-64" value={q} onChange={setQ} placeholder="Find a player" />
          </>}
        </div>

        {tab === 'players' && (
          <Card className="overflow-hidden" data-tour="nt-table">
            {players.length === 0 ? <Empty icon={<Flag size={20} />} title="No call-ups yet">A call-up appears here as soon as a presence sheet marks a player NT, the workbook in the National Team folder lists him, or you add one.</Empty> : (
              <div ref={scrollX} data-pin="" className="scroll-thin scroll-x"><table className="w-full text-sm">
                <thead><tr className="border-b border-line bg-paper/70 text-left text-xs uppercase tracking-wide text-muted">
                  {['Player', 'Tony team', 'National team', 'Call-ups', 'Days away', 'Sessions missed', 'Matches missed', 'Appearances', 'Minutes', 'Goals', 'Last call-up'].map((h, i) => <th key={h} className={cx('whitespace-nowrap px-3 py-2.5 font-semibold', i > 2 && i < 10 && 'text-right')}>{h}</th>)}
                </tr></thead>
                <tbody>{players.map(p => (
                  <tr key={p.id} className="border-b border-line last:border-0 hover:bg-paper/50">
                    <td className="px-3 py-2"><button onClick={() => setOpen(p.id)} className="text-left font-semibold hover:text-royal">{p.name}</button> <span className="text-xs text-faint">{p.birth_year ?? ''}</span></td>
                    <td className="px-3 py-2 text-muted">{p.tony ?? '—'}</td>
                    <td className="px-3 py-2">{[...p.teams].sort().map(t => <span key={t} className="mr-1"><Badge tone={t.endsWith('?') ? 'neutral' : 'dark'}>{t.endsWith('?') ? `${t.slice(0, -1)} · by age` : `Rwanda ${t}`}</Badge></span>)}</td>
                    <td className="px-3 py-2 text-right font-semibold">{p.callups}</td>
                    <td className="px-3 py-2 text-right">{p.days}</td>
                    <td className="px-3 py-2 text-right">{p.sessions || '—'}</td>
                    <td className="px-3 py-2 text-right">{p.matches || '—'}</td>
                    <td className="px-3 py-2 text-right">{p.caps || '—'}</td>
                    <td className="px-3 py-2 text-right">{p.minutes ? p.minutes.toLocaleString() : '—'}</td>
                    <td className="px-3 py-2 text-right">{p.goals || '—'}</td>
                    <td className="whitespace-nowrap px-3 py-2 text-muted">{range(p.last)}{p.last.event ? ` · ${p.last.event}` : ''}</td>
                  </tr>
                ))}</tbody>
              </table></div>
            )}
          </Card>
        )}

        {tab === 'callups' && (
          <Card className="overflow-hidden" data-tour="nt-table">
            {callups.length === 0 ? <Empty icon={<Flag size={20} />} title="No call-ups here">Change the filters, or add a call-up.</Empty> : (
              <div ref={scrollX} data-pin="" className="scroll-thin scroll-x"><table className="w-full text-sm">
                <thead><tr className="border-b border-line bg-paper/70 text-left text-xs uppercase tracking-wide text-muted">
                  {['Player', 'National team', 'Called for', 'Dates', 'Status', 'Missed at Tony', 'From', ''].map(h => <th key={h} className="whitespace-nowrap px-3 py-2.5 font-semibold">{h}</th>)}
                </tr></thead>
                <tbody>{callups.map(c => (
                  <tr key={c.id} className={cx('border-b border-line last:border-0 hover:bg-paper/50', c.status === 'withdrawn' && 'opacity-60')}>
                    <td className="px-3 py-2"><button onClick={() => setOpen(c.player_id)} className="text-left font-semibold hover:text-royal">{pname(c)}</button><div className="text-xs text-muted">{c.tony_team ?? ''}</div></td>
                    <td className="px-3 py-2">
                      {canEdit && c.source !== 'sheet' ? (c.team_guessed ? (
                        <span className="inline-flex flex-wrap items-center gap-1" title="The sheets say NT, not which team. Confirm the one taken from his age, or pick another.">
                          {c.nt_team && <button onClick={() => setCallupTeam(c, c.nt_team ?? '')} className="inline-flex items-center gap-1 rounded-full border border-warn/60 bg-warn/10 px-2 py-0.5 text-xs font-semibold hover:bg-warn hover:text-white"><Check size={12} /> {c.nt_team} by age</button>}
                          <Select className="h-7 w-24 text-xs" value="" onChange={e => e.target.value && setCallupTeam(c, e.target.value)} aria-label="Another national team"><option value="">{c.nt_team ? 'other…' : 'which…'}</option>{TEAMS.filter(t => t !== c.nt_team).map(t => <option key={t}>{t}</option>)}</Select>
                        </span>
                      ) : (
                        <Select className="h-7 w-36 text-xs font-semibold" value={c.nt_team ?? ''} onChange={e => e.target.value && e.target.value !== c.nt_team && setCallupTeam(c, e.target.value)} aria-label="National team" title="Change the national team, or hand it back to the guess from his age">
                          {!c.nt_team && <option value="">Not known</option>}
                          {TEAMS.map(t => <option key={t} value={t}>Rwanda {t}</option>)}
                          <option value={BY_AGE}>Not sure · by his age</option>
                        </Select>
                      )) : c.nt_team ? <Badge tone={c.team_guessed ? 'neutral' : 'dark'}>{c.team_guessed ? `${c.nt_team} · by age` : `Rwanda ${c.nt_team}`}</Badge> : <span className="text-faint">—</span>}
                    </td>
                    <td className="px-3 py-2">{c.event ?? <span className="text-faint">not recorded</span>}{c.link && <a href={c.link} target="_blank" rel="noreferrer" className="ml-2 text-xs font-semibold text-royal hover:underline">announcement</a>}{c.notes && <div className="text-xs text-muted">{c.notes}</div>}</td>
                    <td className="whitespace-nowrap px-3 py-2">{range(c)} <span className="text-xs text-muted">· {days(c)} day{days(c) > 1 ? 's' : ''}</span></td>
                    <td className="px-3 py-2"><Badge tone={c.status === 'joined' ? 'good' : c.status === 'withdrawn' ? 'bad' : c.status === 'standby' ? 'warn' : 'info'}>{STATUS_LABEL[c.status]}</Badge></td>
                    <td className="whitespace-nowrap px-3 py-2 text-muted">{c.sessions_missed || c.matches_missed ? `${c.sessions_missed} session${c.sessions_missed === 1 ? '' : 's'}${c.matches_missed ? ` · ${c.matches_missed} match${c.matches_missed > 1 ? 'es' : ''}` : ''}` : '—'}</td>
                    <td className="px-3 py-2 text-xs text-muted" title={SOURCE_LABEL[c.source][1]}>{SOURCE_LABEL[c.source][0]}</td>
                    <td className="whitespace-nowrap px-3 py-2 text-right">
                      {canEdit && c.source !== 'sheet' && <Button size="sm" variant="ghost" onClick={() => setEditing(c)} aria-label="Edit"><Pencil size={14} /></Button>}
                      {canEdit && c.source === 'manual' && <DeleteButton onConfirm={() => remove('nt_callups', c.id)} />}
                    </td>
                  </tr>
                ))}</tbody>
              </table></div>
            )}
          </Card>
        )}

        {tab === 'appearances' && (
          <Card className="overflow-hidden" data-tour="nt-table">
            {appearances.length === 0 ? <Empty icon={<Flag size={20} />} title="No appearances recorded">The presence sheets show that a player was away, not what he played. Add his matches for Rwanda here, or in the Appearances sheet of the workbook in the National Team folder.</Empty> : (
              <div ref={scrollX} data-pin="" className="scroll-thin scroll-x"><table className="w-full text-sm">
                <thead><tr className="border-b border-line bg-paper/70 text-left text-xs uppercase tracking-wide text-muted">
                  {['Date', 'Player', 'National team', 'Opponent', 'Competition', 'Started', 'Minutes', 'Goals', 'Assists', ''].map((h, i) => <th key={h} className={cx('whitespace-nowrap px-3 py-2.5 font-semibold', i > 5 && i < 9 && 'text-right')}>{h}</th>)}
                </tr></thead>
                <tbody>{appearances.map(a => (
                  <tr key={a.id} className="border-b border-line last:border-0 hover:bg-paper/50">
                    <td className="whitespace-nowrap px-3 py-2">{fmt(a.played_on) || '—'}</td>
                    <td className="px-3 py-2"><button onClick={() => setOpen(a.player_id)} className="text-left font-semibold hover:text-royal">{pname(a)}</button></td>
                    <td className="px-3 py-2">{a.nt_team ? `Rwanda ${a.nt_team}` : '—'}</td>
                    <td className="px-3 py-2">{a.opponent ?? '—'}</td>
                    <td className="px-3 py-2 text-muted">{a.competition ?? '—'}{a.notes && <div className="text-xs">{a.notes}</div>}</td>
                    <td className="px-3 py-2">{a.started === null ? '—' : a.started ? 'Yes' : 'From the bench'}</td>
                    <td className="px-3 py-2 text-right">{a.minutes ?? '—'}</td>
                    <td className="px-3 py-2 text-right font-semibold">{a.goals || '—'}</td>
                    <td className="px-3 py-2 text-right">{a.assists || '—'}</td>
                    <td className="whitespace-nowrap px-3 py-2 text-right">
                      {canEdit && a.source === 'manual' && <><Button size="sm" variant="ghost" onClick={() => setCap(a)} aria-label="Edit"><Pencil size={14} /></Button><DeleteButton onConfirm={() => remove('nt_appearances', a.id)} /></>}
                      {a.source === 'sheet' && <span className="text-xs text-muted" title="A row of the workbook in the National Team folder. Change it there.">Workbook</span>}
                    </td>
                  </tr>
                ))}</tbody>
              </table></div>
            )}
          </Card>
        )}

        {tab === 'folder' && <FolderTab data={data} onError={setErr} onChanged={load} />}
      </>)}

      {editing && <CallupModal row={editing} onClose={() => setEditing(null)} onSaved={() => { setEditing(null); load() }} />}
      {cap && <AppearanceModal row={cap} callups={data?.callups ?? []} onClose={() => setCap(null)} onSaved={() => { setCap(null); load() }} />}
      {open && <PlayerDrawer playerId={open} onClose={() => setOpen(null)} onSaved={load} onOpenOther={setOpen} />}
    </div>
  )
}

/** the synced folder: what the system found there, and the workbook to keep in it */
function FolderTab({ data, onError, onChanged }: { data: Overview; onError: (e: string | null) => void; onChanged: () => void }) {
  const { profile } = useAuth()
  const links = useFileLinks(data.files.map(f => f.id))
  const [busy, setBusy] = useState(false)
  const [making, setMaking] = useState(false)
  const [made, setMade] = useState<string | null>(null)
  // the system creates the folder and puts the empty workbook in it; nothing that is already there is touched
  const create = async () => {
    setMaking(true); onError(null)
    const { data: out, error } = await supabase.functions.invoke('nt-folder', { body: {} })
    const res = (out ?? (error && 'context' in error ? await (error.context as Response).json().catch(() => null) : null)) as { folder?: string; workbook?: string; message?: string; error?: string } | null
    setMaking(false)
    if (res?.workbook) { setMade(`${res.folder === 'created' ? 'The folder was created' : 'The folder was already there'}, and ${res.workbook === 'created' ? 'the workbook is in it now' : 'its workbook was left as it is'}. It appears here after the next sync, in a few minutes.`); onChanged(); return }
    onError(res?.message ?? res?.error ?? (error ? error.message : 'The folder could not be created'))
  }
  const download = async () => {
    setBusy(true)
    try { await downloadWorkbook(data) } catch (e) { onError(e instanceof Error ? e.message : String(e)) }
    setBusy(false)
  }
  const wb = data.workbook
  return (
    <div className="grid gap-4 lg:grid-cols-[1.2fr_1fr]" data-tour="nt-folder">
      <Card className="p-5">
        <div className="flex items-center gap-2"><FolderSync size={18} className="text-royal" /><h2 className="font-display text-xl font-semibold">The National Team folder</h2></div>
        <p className="mt-2 text-sm text-muted">A folder named <b className="text-text">National Team</b> at the root of the Talent folder in SharePoint, next to the season folders. The system reads it with every sync, like the rest of the Talent folder.</p>
        <div className={cx('mt-3 rounded-lg px-3 py-2.5 text-sm', data.folder ? 'bg-good/10' : 'bg-warn/10')}>
          {!data.folder ? <>The folder is not there yet. Create it in SharePoint, download the workbook below and save it in the folder.</>
            : !wb ? <>The folder is there and has no workbook yet. Download the workbook below and save it in the folder.</>
              : wb.error ? <>The workbook was found and could not be read: {wb.error}</>
                : wb.read_at ? <>The workbook was read on {new Date(wb.read_at).toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })}: <b>{wb.rows ?? 0} rows</b>.</>
                  : <>The workbook was found and waits to be read; it takes a few minutes.</>}
        </div>
        {made && <div className="mt-3"><Alert tone="good">{made}</Alert></div>}
        {isAdmin(profile) && (!data.folder || !wb) && !made && <Button variant="dark" className="mt-3" loading={making} onClick={create}><FolderSync size={16} /> Create it in SharePoint for me</Button>}
        <ol className="mt-4 list-decimal space-y-2 pl-5 text-sm">
          <li><b>One workbook</b> with two sheets. <b>Call-ups</b>: Player · National team · Event · From · To · Status · Notes · Link. <b>Appearances</b>: Player · Date · National team · Opponent · Competition · Started · Minutes · Goals · Assists · Notes.</li>
          <li><b>Write the player's name as in the squad list.</b> A name the system cannot place waits in <Link to="/review?area=squads" className="font-semibold text-royal hover:underline">Review</Link> until someone says who it is.</li>
          <li><b>A row in the workbook wins</b> over what the presence sheets showed for the same days, so the workbook is where the event and the national team are written.</li>
          <li><b>Anything else in the folder</b> (the federation's call-up letters, lists, photos) is listed here with a link.</li>
        </ol>
        <Button variant="primary" className="mt-4" loading={busy} onClick={download}><Download size={16} /> Download the workbook</Button>
        <p className="mt-2 text-xs text-muted">It comes filled with the call-ups already known, so nobody types them again: add what each one was for and which national team.</p>
      </Card>
      <Card className="overflow-hidden">
        <div className="border-b border-line bg-paper/70 px-4 py-2.5 text-sm font-semibold">In the folder now · {data.files.length} file{data.files.length === 1 ? '' : 's'}</div>
        {data.files.length === 0 ? <div className="px-4 py-6 text-sm text-muted">Nothing yet.</div> : (
          <ul className="divide-y divide-line">{data.files.map(f => (
            <li key={f.id} className="flex items-center gap-3 px-4 py-2.5 text-sm">
              {/xlsx?|xlsm/i.test(f.ext ?? '') ? <FileSpreadsheet size={16} className="shrink-0 text-good" /> : <FileText size={16} className="shrink-0 text-muted" />}
              <span className="min-w-0 flex-1"><span className="block truncate font-semibold">{f.name}</span><span className="block truncate text-xs text-muted">{f.path.replace(/\/[^/]+$/, '')} · {new Date(f.modified_at).toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric' })}</span></span>
              {links[f.id] && <a href={links[f.id].url} target="_blank" rel="noreferrer" className="shrink-0 text-xs font-semibold text-royal hover:underline">Open</a>}
            </li>))}</ul>
        )}
      </Card>
    </div>
  )
}

/** The workbook for the National Team folder, filled with what is already known. */
async function downloadWorkbook(data: Overview) {
  const ExcelJS = (await import('exceljs')).default
  const wb = new ExcelJS.Workbook()
  const head = (ws: import('exceljs').Worksheet, widths: number[]) => {
    ws.getRow(1).eachCell(c => { c.font = { bold: true, color: { argb: 'FFFFFFFF' }, name: 'Arial', size: 10 }; c.fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: 'FF000000' } }; c.alignment = { vertical: 'middle' } })
    ws.getRow(1).height = 22
    widths.forEach((w, i) => { ws.getColumn(i + 1).width = w })
    ws.views = [{ state: 'frozen', ySplit: 1 }]
  }
  const date = (s: string | null) => (s ? new Date(s + 'T00:00:00Z') : null)
  const c = wb.addWorksheet('Call-ups')
  c.addRow(['Player', 'National team', 'Event', 'From', 'To', 'Status', 'Notes', 'Link'])
  for (const x of [...data.callups].sort((a, b) => a.starts_on.localeCompare(b.starts_on))) {
    c.addRow([pname(x), x.team_guessed ? '' : x.nt_team ?? '', x.event ?? '', date(x.starts_on), date(x.ends_on), STATUS_LABEL[x.status], x.notes ?? (x.team_guessed && x.nt_team ? `Probably ${x.nt_team} by age: write the team in column B` : ''), x.link ?? ''])
  }
  head(c, [30, 16, 34, 13, 13, 14, 44, 30])
  ;[4, 5].forEach(n => { c.getColumn(n).numFmt = 'dd/mm/yyyy' })
  const ROWS_WITH_LISTS = 400
  for (let r = 2; r <= ROWS_WITH_LISTS; r += 1) {
    c.getCell(r, 2).dataValidation = { type: 'list', allowBlank: true, formulae: [`"${TEAMS.join(',')}"`] }
    c.getCell(r, 6).dataValidation = { type: 'list', allowBlank: true, formulae: ['"Called up,Joined,Withdrawn,Standby"'] }
  }
  const a = wb.addWorksheet('Appearances')
  a.addRow(['Player', 'Date', 'National team', 'Opponent', 'Competition', 'Started', 'Minutes', 'Goals', 'Assists', 'Notes'])
  for (const x of data.appearances) a.addRow([pname(x), date(x.played_on), x.nt_team ?? '', x.opponent ?? '', x.competition ?? '', x.started === null ? '' : x.started ? 'Yes' : 'No', x.minutes ?? '', x.goals, x.assists, x.notes ?? ''])
  head(a, [30, 13, 16, 26, 30, 10, 10, 8, 8, 40])
  a.getColumn(2).numFmt = 'dd/mm/yyyy'
  const h = wb.addWorksheet('How to use')
  ;[['How this workbook works'], [''],
    ['Keep this file in the "National Team" folder at the root of the Talent folder. Tony Next reads it with every sync.'],
    ['Call-ups sheet: one row for each time a Tony player is called up. Write his name as it is in the squad list.'],
    ['National team: U15, U17, U20, U23 or Senior. Status: Called up, Joined, Withdrawn or Standby.'],
    ['From and To are dates. Leave To empty while he is still away.'],
    ['Appearances sheet: one row for each match he played for Rwanda.'],
    ['A row here replaces what the presence sheets showed for the same days. Rows you delete here disappear from Tony Next.'],
    ['The columns can be moved and more columns can be added; the headings in row 1 must stay.'],
  ].forEach(r => h.addRow(r))
  h.getColumn(1).width = 120; h.getRow(1).font = { bold: true, size: 14, name: 'Arial' }
  const buf = await wb.xlsx.writeBuffer()
  const el = document.createElement('a')
  el.href = URL.createObjectURL(new Blob([buf], { type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' }))
  el.download = 'National Team - Tony players.xlsx'
  document.body.appendChild(el); el.click(); el.remove()
  setTimeout(() => URL.revokeObjectURL(el.href), 4000)
}

function useSquadPlayers() {
  const [list, setList] = useState<SquadPlayer[]>([])
  useEffect(() => {
    supabase.from('team_players').select('player:players(id, first_name, last_name, birth_year)').limit(2000).then(({ data }) => {
      const m = new Map<string, SquadPlayer>()
      for (const r of (data as unknown as { player: SquadPlayer | null }[]) ?? []) if (r.player) m.set(r.player.id, r.player)
      setList([...m.values()].sort((a, b) => pname(a).localeCompare(pname(b))))
    })
  }, [])
  return list
}

function CallupModal({ row, onClose, onSaved }: { row: Partial<Callup>; onClose: () => void; onSaved: () => void }) {
  const { project } = useAuth()
  const players = useSquadPlayers()
  const guessed = Boolean(row.id && row.team_guessed)
  const [f, setF] = useState({ player_id: row.player_id ?? '', nt_team: guessed ? '' : row.nt_team ?? '', event: row.event ?? '', starts_on: row.starts_on ?? '', ends_on: row.ends_on ?? '', status: row.status ?? 'called', link: row.link ?? '', notes: row.notes ?? '' })
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const set = (k: keyof typeof f, v: string) => setF(x => ({ ...x, [k]: v }))
  const ok = f.player_id && f.starts_on && (!f.ends_on || f.ends_on >= f.starts_on)
  async function save() {
    setBusy(true); setErr(null)
    const said = { event: f.event.trim() || null, status: f.status, link: f.link.trim() || null, notes: f.notes.trim() || null }
    const team = { nt_team: f.nt_team || null, team_guessed: false }
    const dates = { starts_on: f.starts_on, ends_on: f.ends_on || null }
    // an age group still taken from his age stays a guess until one is chosen, and dates left as they were stay with the sheets
    const moved = dates.starts_on !== row.starts_on || dates.ends_on !== (row.ends_on ?? null)
    const { error } = row.id ? await supabase.from('nt_callups').update({ ...said, ...(guessed && !f.nt_team ? {} : team), ...(moved ? dates : {}) }).eq('id', row.id)
      : await supabase.from('nt_callups').insert({ ...said, ...team, ...dates, player_id: f.player_id, project_id: project?.id, source: 'manual' })
    setBusy(false)
    if (error) return setErr(errMsg(error))
    onSaved()
  }
  return (
    <Modal open title={row.id ? `Call-up · ${pname(row as Callup)}` : 'Add a call-up'} onClose={onClose} footer={<><Button variant="ghost" onClick={onClose}>Cancel</Button><Button variant="primary" disabled={!ok} loading={busy} onClick={save}>Save</Button></>}>
      <div className="space-y-4">
        {err && <Alert>{err}</Alert>}
        {row.source === 'attendance' && <Alert tone="info">This call-up was built from the NT days in the presence sheets. What you write here stays. Its dates keep following the sheets, unless you change them here: then they stay as you set them.</Alert>}
        {!row.id && <Field label="Player" required hint="Players who are or were in a Tony squad"><Select value={f.player_id} onChange={e => set('player_id', e.target.value)}><option value="">Choose…</option>{players.map(p => <option key={p.id} value={p.id}>{pname(p)}{p.birth_year ? ` · ${p.birth_year}` : ''}</option>)}</Select></Field>}
        <div className="grid grid-cols-2 gap-3">
          <Field label="National team"><Select value={f.nt_team} onChange={e => set('nt_team', e.target.value)}><option value="">{guessed ? `Not sure (${row.nt_team ?? 'no age'} by his age)` : 'Not known'}</option>{TEAMS.map(t => <option key={t} value={t}>Rwanda {t}</option>)}</Select></Field>
          <Field label="Status"><Select value={f.status} onChange={e => set('status', e.target.value)}>{(Object.keys(STATUS_LABEL) as Status[]).map(s => <option key={s} value={s}>{STATUS_LABEL[s]}</option>)}</Select></Field>
        </div>
        <Field label="Called for" hint="The tournament, qualifier or camp"><Input value={f.event} onChange={e => set('event', e.target.value)} placeholder="CECAFA U17 qualifiers" /></Field>
        <div className="grid grid-cols-2 gap-3">
          <Field label="From" required><Input type="date" value={f.starts_on} onChange={e => set('starts_on', e.target.value)} /></Field>
          <Field label="To" hint="Empty while he is away" error={f.ends_on && f.ends_on < f.starts_on ? 'Before the start' : null}><Input type="date" value={f.ends_on} onChange={e => set('ends_on', e.target.value)} /></Field>
        </div>
        <Field label="Link to the announcement"><Input value={f.link} onChange={e => set('link', e.target.value)} placeholder="https://" /></Field>
        <Field label="Notes"><Textarea rows={2} value={f.notes} onChange={e => set('notes', e.target.value)} /></Field>
      </div>
    </Modal>
  )
}

function AppearanceModal({ row, callups, onClose, onSaved }: { row: Partial<Appearance>; callups: Callup[]; onClose: () => void; onSaved: () => void }) {
  const { project } = useAuth()
  const players = useSquadPlayers()
  const [f, setF] = useState({ player_id: row.player_id ?? '', played_on: row.played_on ?? '', nt_team: row.nt_team ?? '', opponent: row.opponent ?? '', competition: row.competition ?? '', started: row.started === null || row.started === undefined ? '' : row.started ? 'yes' : 'no', minutes: row.minutes?.toString() ?? '', goals: row.goals?.toString() ?? '0', assists: row.assists?.toString() ?? '0', notes: row.notes ?? '' })
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const set = (k: keyof typeof f, v: string) => setF(x => ({ ...x, [k]: v }))
  // the call-up the match belongs to: the one of this player that covers the date
  const callup = callups.find(c => c.player_id === f.player_id && f.played_on && c.starts_on <= f.played_on && (c.ends_on ?? c.starts_on) >= f.played_on)
  async function save() {
    setBusy(true); setErr(null)
    const body = { played_on: f.played_on || null, nt_team: f.nt_team || callup?.nt_team || null, opponent: f.opponent.trim() || null, competition: f.competition.trim() || callup?.event || null, started: f.started === '' ? null : f.started === 'yes',
      minutes: f.minutes === '' ? null : Number(f.minutes), goals: Number(f.goals) || 0, assists: Number(f.assists) || 0, notes: f.notes.trim() || null, callup_id: callup?.id ?? null }
    const { error } = row.id ? await supabase.from('nt_appearances').update(body).eq('id', row.id)
      : await supabase.from('nt_appearances').insert({ ...body, player_id: f.player_id, project_id: project?.id, source: 'manual' })
    setBusy(false)
    if (error) return setErr(errMsg(error))
    onSaved()
  }
  return (
    <Modal open title={row.id ? 'Appearance' : 'Add an appearance'} onClose={onClose} footer={<><Button variant="ghost" onClick={onClose}>Cancel</Button><Button variant="primary" disabled={!f.player_id || !f.played_on} loading={busy} onClick={save}>Save</Button></>}>
      <div className="space-y-4">
        {err && <Alert>{err}</Alert>}
        {!row.id && <Field label="Player" required><Select value={f.player_id} onChange={e => set('player_id', e.target.value)}><option value="">Choose…</option>{players.map(p => <option key={p.id} value={p.id}>{pname(p)}</option>)}</Select></Field>}
        <div className="grid grid-cols-2 gap-3">
          <Field label="Date" required hint={callup ? `Inside his call-up${callup.event ? `: ${callup.event}` : ''}` : undefined}><Input type="date" value={f.played_on} onChange={e => set('played_on', e.target.value)} /></Field>
          <Field label="National team"><Select value={f.nt_team} onChange={e => set('nt_team', e.target.value)}><option value="">{callup?.nt_team ? `As the call-up (${callup.nt_team})` : 'Not known'}</option>{TEAMS.map(t => <option key={t} value={t}>Rwanda {t}</option>)}</Select></Field>
        </div>
        <div className="grid grid-cols-2 gap-3">
          <Field label="Opponent"><Input value={f.opponent} onChange={e => set('opponent', e.target.value)} placeholder="Uganda U17" /></Field>
          <Field label="Competition"><Input value={f.competition} onChange={e => set('competition', e.target.value)} placeholder={callup?.event ?? ''} /></Field>
        </div>
        <div className="grid grid-cols-4 gap-3">
          <Field label="Started"><Select value={f.started} onChange={e => set('started', e.target.value)}><option value="">—</option><option value="yes">Yes</option><option value="no">Bench</option></Select></Field>
          <Field label="Minutes"><Input type="number" min={0} max={130} value={f.minutes} onChange={e => set('minutes', e.target.value)} /></Field>
          <Field label="Goals"><Input type="number" min={0} max={20} value={f.goals} onChange={e => set('goals', e.target.value)} /></Field>
          <Field label="Assists"><Input type="number" min={0} max={20} value={f.assists} onChange={e => set('assists', e.target.value)} /></Field>
        </div>
        <Field label="Notes"><Textarea rows={2} value={f.notes} onChange={e => set('notes', e.target.value)} /></Field>
      </div>
    </Modal>
  )
}
