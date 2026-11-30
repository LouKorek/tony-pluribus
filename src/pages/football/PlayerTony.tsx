import { useEffect, useState } from 'react'
import { Camera, FileText, Flag } from 'lucide-react'
import { Link } from 'react-router-dom'
import { supabase } from '../../lib/supabase'
import { GRADE_LABEL, METRIC_LABEL, POS_LABEL, useFileLinks, type Measurement } from '../../lib/teams'
import { Badge, cx, scrollX } from '../../components/ui'
import { useLatest } from '../../lib/latest'

interface Membership { position: string | null; status: string; team: { id: string; name: string; season: { label: string } } }
interface Ev { grade: string | null; summary: string | null; report_file_id: string | null; season: { label: string } }
interface Att { season: string; team: string; sessions: number; attended: number; with_team: number; other_team: number; at_match: number; selection: number; medical: number; excused: number; unexcused: number; discipline: number; minutes: number }
interface App { season: string; team: string; matches: number; starts: number; sub_on: number; unused: number; minutes: number; goals: number; assists: number; yellow: number; red: number }
interface Nt { callups: number; teams: string[]; days: number; sessions_missed: number; caps: number; minutes: number; goals: number; last: { nt_team: string | null; event: string | null; starts_on: string; ends_on: string | null; guessed: boolean } | null }
const sum = <T,>(rows: T[], f: (r: T) => number) => rows.reduce((a, r) => a + f(r), 0)
const short = (season: string) => season.replace('-20', '/')

/** The player's life at Tony: squads, attendance, matches, tests and evaluations. Shown inside the player card. */
export function PlayerTony({ playerId, photoId }: { playerId: string; photoId?: string | null }) {
  const [teams, setTeams] = useState<Membership[] | null>(null)
  const [meas, setMeas] = useState<Measurement[]>([])
  const [att, setAtt] = useState<Att[]>([])
  const [apps, setApps] = useState<App[]>([])
  const [nt, setNt] = useState<Nt | null>(null)
  const [evs, setEvs] = useState<Ev[]>([])
  const links = useFileLinks([photoId, ...evs.map(e => e.report_file_id)])

  const newest = useLatest()
  useEffect(() => {
    const live = newest()
    Promise.all([
      supabase.from('team_players').select('position, status, team:teams(id, name, season:seasons(label))').eq('player_id', playerId),
      supabase.from('measurements').select('*').eq('player_id', playerId).order('taken_on'),
      supabase.rpc('player_appearances', { p_player: playerId }),
      supabase.rpc('player_attendance', { p_player: playerId }),
      supabase.from('evaluations').select('grade, summary, report_file_id, season:seasons(label)').eq('player_id', playerId),
      supabase.rpc('player_national', { p_player: playerId }),
    ]).then(([t, m, mp, a, e, n]) => {
      if (!live()) return
      setNt((n.data as Nt) ?? null)
      setTeams(((t.data as unknown as Membership[]) ?? []).sort((x, y) => y.team.season.label.localeCompare(x.team.season.label)))
      setMeas((m.data as Measurement[]) ?? [])
      setApps(((mp.data as App[]) ?? []).sort((x, y) => y.season.localeCompare(x.season)))
      setAtt(((a.data as Att[]) ?? []).filter(x => x.sessions + x.selection > 0).sort((x, y) => y.season.localeCompare(x.season)))
      setEvs(((e.data as unknown as Ev[]) ?? []).sort((x, y) => y.season.label.localeCompare(x.season.label)))
    })
  }, [playerId, newest])

  if (!teams || (!teams.length && !meas.length && !evs.length)) return null
  const latest = (metric: Measurement['metric']) => [...meas].reverse().find(x => x.metric === metric)
  const first = (metric: Measurement['metric']) => meas.find(x => x.metric === metric)
  const expected = sum(att, x => x.sessions), came = sum(att, x => x.attended)
  const tiles: [string, string | number, string][] = [
    ['Attendance', expected ? `${Math.round((came / expected) * 100)}%` : '—', `${came} of the ${expected} sessions he was expected at, over all his seasons. Sessions with another Tony team and match days count as attended; days away with the national team are not counted at all.`],
    ['Training min.', sum(att, x => x.minutes).toLocaleString(), 'Minutes of training, all seasons'],
    ['Matches', sum(apps, x => x.matches), `${sum(apps, x => x.starts)} starts · ${sum(apps, x => x.sub_on)} times on from the bench`],
    ['Match min.', sum(apps, x => x.minutes).toLocaleString(), 'Minutes played in matches, where the team keeps an appearance sheet'],
    ['Goals', sum(apps, x => x.goals), `${sum(apps, x => x.assists)} assists`],
    ['Cards', `${sum(apps, x => x.yellow)}/${sum(apps, x => x.red)}`, 'Yellow / red'],
  ]

  return (
    <section>
      <div className="mb-3 flex items-center justify-between">
        <div className="label-caps text-muted">At Tony</div>
        {photoId && links[photoId] && <a href={links[photoId].url} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1 text-xs font-semibold text-royal hover:underline"><Camera size={13} /> Photo</a>}
      </div>
      {teams.length > 0 && (
        <div className="mb-3 flex flex-wrap gap-1.5">
          {teams.map(t => <Badge key={t.team.id} tone={t.status === 'left' ? 'neutral' : 'dark'}>{t.team.season.label.replace('-20', '/')} · {t.team.name}{t.position ? ` · ${POS_LABEL[t.position] ?? t.position}` : ''}{t.status !== 'active' ? ` · ${t.status}` : ''}</Badge>)}
        </div>
      )}
      <div className="grid grid-cols-3 gap-2 text-center sm:grid-cols-6">
        {tiles.map(([l, v, tip]) => (
          <div key={l} title={tip} className="rounded-lg bg-paper px-2 py-2"><div className="font-display text-xl font-semibold leading-none">{v}</div><div className="mt-0.5 text-[10px] font-semibold uppercase tracking-wide text-muted">{l}</div></div>
        ))}
      </div>
      {nt && nt.callups > 0 && (
        <Link to="/national-team" className="mt-3 flex items-center gap-3 rounded-lg bg-ink px-3 py-2.5 text-sm text-white hover:bg-royal">
          <Flag size={16} className="shrink-0 text-neon" />
          <span className="flex-1"><b>Rwanda {nt.teams.join(' · ') || 'national team'}</b> · {nt.callups} call-up{nt.callups > 1 ? 's' : ''} · {nt.days} days away{nt.caps > 0 ? ` · ${nt.caps} appearance${nt.caps > 1 ? 's' : ''}${nt.goals ? `, ${nt.goals} goal${nt.goals > 1 ? 's' : ''}` : ''}` : ''}
            {nt.last && <span className="block text-xs text-white/70">Last: {new Date(nt.last.starts_on + 'T00:00:00').toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric' })}{nt.last.event ? ` · ${nt.last.event}` : ''} · {nt.sessions_missed} Tony sessions missed, not counted against him</span>}</span>
        </Link>
      )}
      {att.length > 0 && (
        <div ref={scrollX} data-pin="" className="scroll-thin mt-3 scroll-x rounded-lg border border-line">
          <table className="w-full text-xs">
            <thead><tr className="bg-paper text-left text-[10px] uppercase tracking-wide text-muted">
              {['Season · team', 'Attendance', 'With the team', 'Other Tony team', 'Match day', 'National team', 'Injured / sick', 'Excused', 'Absent'].map((h, i) => <th key={h} className={cx('whitespace-nowrap px-2.5 py-1.5 font-semibold', i > 0 && 'text-right')}>{h}</th>)}
            </tr></thead>
            <tbody>
              {att.map(x => (
                <tr key={x.season + x.team} className="border-t border-line">
                  <td className="whitespace-nowrap px-2.5 py-1.5 font-semibold">{short(x.season)} · {x.team}</td>
                  <td className="px-2.5 py-1.5 text-right font-semibold">{x.sessions ? `${Math.round((x.attended / x.sessions) * 100)}%` : '—'}<span className="font-normal text-muted"> {x.attended}/{x.sessions}</span></td>
                  {[x.with_team, x.other_team, x.at_match, x.selection, x.medical, x.excused].map((n, i) => <td key={i} className="px-2.5 py-1.5 text-right">{n || '·'}</td>)}
                  <td className={cx('px-2.5 py-1.5 text-right', x.unexcused + x.discipline > 0 && 'font-semibold text-royal')}>{x.unexcused + x.discipline || '·'}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {meas.length > 0 && (
        <div className="mt-3 grid grid-cols-2 gap-2 sm:grid-cols-4">
          {(['sprint_10m', 'sprint_20m', 'weight_kg', 'height_cm'] as const).map(k => {
            const l = latest(k), f = first(k)
            if (!l) return null
            const d = f && f !== l ? Number(l.value) - Number(f.value) : null
            const good = d === null ? null : k.startsWith('sprint') ? d < 0 : d > 0
            return (
              <div key={k} className="rounded-lg border border-line px-3 py-2">
                <div className="text-[10px] font-semibold uppercase tracking-wide text-muted">{METRIC_LABEL[k][0]}</div>
                <div className="font-semibold">{Number(l.value)} {METRIC_LABEL[k][1]}</div>
                {d !== null && <div className={cx('text-xs', k === 'weight_kg' ? 'text-muted' : good ? 'text-good' : 'text-royal')}>{d > 0 ? '+' : ''}{Math.round(d * 100) / 100} since {f!.taken_on?.slice(0, 7)}</div>}
              </div>
            )
          })}
        </div>
      )}
      {evs.length > 0 && (
        <ul className="mt-3 space-y-1.5">
          {evs.map(e => (
            <li key={e.season.label} className="flex items-start gap-2 text-sm">
              {e.grade && <span className={cx('mt-0.5 flex h-6 w-6 shrink-0 items-center justify-center rounded-md text-xs font-bold', GRADE_LABEL[e.grade][1])}>{e.grade}</span>}
              <span className="flex-1"><b>{e.season.label.replace('-20', '/')}</b> · {e.grade ? GRADE_LABEL[e.grade][0] : 'Not graded'}{e.summary ? <span className="block text-muted">{e.summary}</span> : null}</span>
              {e.report_file_id && links[e.report_file_id] && <a href={links[e.report_file_id].url} target="_blank" rel="noreferrer" className="inline-flex shrink-0 items-center gap-1 text-xs font-semibold text-royal hover:underline"><FileText size={13} /> Report</a>}
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}
