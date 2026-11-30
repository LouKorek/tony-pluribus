import { today as todayInRwanda } from '../../lib/day'
import { useEffect, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { AlertTriangle, ArrowRight, CalendarClock, ClipboardList } from 'lucide-react'
import { supabase } from '../../lib/supabase'
import { useAuth, isAdmin } from '../../lib/auth'
import { useRefData, STAGE_SHORT, fmtRange } from '../../lib/scouting'
import { Badge, Card, PageHeader, Spinner } from '../../components/ui'
import { useCamps, stageTone } from './Camps'
import { REVIEW_KIND, useReviewGroups } from '../../lib/review'

interface Overview { players: number; new: number; returning: number; returning_district_only: number; returning_reached_province: number; returning_reached_national: number; has_earlier_season: boolean; selected: number; selected_in_squad: number; academies: number }
interface Funnel { submitted: number; seen: number; district_selected: number; province: number; province_selected: number; national: number; national_selected: number; see_again: number; by_group: Record<string, number> }

export default function ScoutingHome() {
  const { viewSeason, profile } = useAuth()
  const ref = useRefData()
  const nav = useNavigate()
  const { camps, stats } = useCamps()
  const [f, setF] = useState<Funnel | null>(null)
  const [todo, setTodo] = useState({ doubtful: 0, pending: 0 })
  const [ov, setOv] = useState<Overview | null>(null)
  const review = useReviewGroups(['scouting', 'pathway'])

  useEffect(() => {
    if (!viewSeason) return
    supabase.rpc('season_funnel', { p_season: viewSeason.id }).then(({ data }) => setF(data as Funnel))
    supabase.rpc('season_overview', { p_season: viewSeason.id }).then(({ data }) => setOv(data as Overview))
    Promise.all([
      supabase.from('players').select('id', { count: 'exact', head: true }).eq('age_status', 'doubtful').is('merged_into', null),
      isAdmin(profile) ? supabase.from('profiles').select('id', { count: 'exact', head: true }).eq('status', 'pending') : Promise.resolve({ count: 0 }),
    ]).then(([d, p]) => setTodo({ doubtful: d.count ?? 0, pending: p.count ?? 0 }))
  }, [viewSeason, profile])

  const today = todayInRwanda()
  const upcoming = (camps ?? []).filter(c => c.status !== 'cancelled' && c.starts_on && c.starts_on >= today).slice(0, 6)
  const needResults = (camps ?? []).filter(c => c.status !== 'cancelled' && c.starts_on && (c.ends_on ?? c.starts_on) < today && !['completed', 'published'].includes(c.status))
  const covered = new Set((camps ?? []).filter(c => c.stage === 'district' && c.status !== 'cancelled').map(c => c.district_id))
  const uncovered = ref.districts.filter(d => !covered.has(d.id))

  const steps = f ? [
    { label: 'Submitted to district camps', v: f.submitted },
    { label: 'Seen at district camps', v: f.seen },
    { label: 'Selected at district camps', v: f.district_selected },
    { label: 'At province finals', v: f.province },
    { label: 'At the national final', v: f.national },
    { label: 'Selected for Tony', v: f.national_selected, strong: true },
  ] : []
  const max = Math.max(1, ...steps.map(s => s.v))

  return (
    <div>
      <PageHeader eyebrow={`Scouting ${viewSeason?.label ?? ''}`} title="Scouting home" description="Where the season stands: the funnel, the next camps, and what needs attention." />

      <div className="grid gap-6 lg:grid-cols-[1.35fr_1fr]">
        <Card className="p-5" data-tour="funnel">
          <div className="flex items-baseline justify-between">
            <div className="label-caps text-muted">Season funnel · players</div>
            {f && Object.keys(f.by_group).length > 0 && <div className="text-xs text-muted">{Object.entries(f.by_group).sort().map(([g, n]) => `${g} ${n}`).join(' · ')}</div>}
          </div>
          {!f ? <Spinner /> : (
            <div className="mt-4 space-y-2.5">
              {steps.map((s, i) => (
                <div key={s.label} className="grid grid-cols-[minmax(0,190px)_1fr_auto] items-center gap-3">
                  <div className={`truncate text-sm ${s.strong ? 'font-semibold' : 'text-muted'}`}>{s.label}</div>
                  <div className="h-6 rounded bg-black/[.04]">
                    <div className={`h-6 rounded ${s.strong ? 'bg-royal' : 'bg-ink'}`} style={{ width: `${Math.max(s.v ? 1.5 : 0, (s.v / max) * 100)}%`, opacity: s.strong ? 1 : 1 - i * 0.12 }} />
                  </div>
                  <div className="w-14 text-right font-display text-xl font-semibold tabular-nums">{s.v.toLocaleString()}</div>
                </div>
              ))}
              {f.see_again > 0 && <div className="pt-1 text-sm text-muted">{f.see_again} more marked “see again”.</div>}
              {f.submitted === 0 && <p className="pt-2 text-sm text-muted">No players in camps yet. The funnel fills as camps take place.</p>}
            </div>
          )}
          {ov && ov.players > 0 && (
            <div className="mt-5 border-t border-line pt-4" data-tour="season-who">
              <div className="label-caps text-muted">Who they are</div>
              <div className="mt-2 flex h-2.5 overflow-hidden rounded-full bg-black/5">
                <div className="bg-ink" style={{ width: `${(ov.new / ov.players) * 100}%` }} /><div className="bg-neon" style={{ width: `${(ov.returning / ov.players) * 100}%` }} />
              </div>
              <div className="mt-2 grid gap-x-6 gap-y-1 text-sm sm:grid-cols-2">
                <div><span className="mr-1.5 inline-block h-2 w-2 rounded-full bg-ink" /><b className="font-display text-lg tabular-nums">{ov.new.toLocaleString()}</b> <span className="text-muted">new this season</span></div>
                <div><span className="mr-1.5 inline-block h-2 w-2 rounded-full bg-neon" /><b className="font-display text-lg tabular-nums">{ov.returning.toLocaleString()}</b> <span className="text-muted">{ov.has_earlier_season ? 'back from an earlier season' : 'back (this is the first season on record)'}</span></div>
              </div>
              {ov.returning > 0 && <p className="mt-1.5 text-xs text-muted">Of those who came back: {[[ov.returning_reached_national, 'had reached the national final'], [ov.returning_reached_province, 'a province final'], [ov.returning_district_only, 'were seen at a district camp only']].filter(([n]) => (n as number) > 0).map(([n, t]) => `${n} ${t}`).join(', ')}. The Potential pool can show only them.</p>}
              <p className="mt-1 text-xs text-muted">{ov.players.toLocaleString()} players from {ov.academies} academies{ov.selected > 0 ? ` · ${ov.selected} selected for Tony, ${ov.selected_in_squad} of them already in a squad` : ''}.</p>
            </div>
          )}
        </Card>

        <Card data-tour="attention" className="p-5">
          <div className="label-caps text-muted">Needs attention</div>
          <ul className="mt-3 space-y-2 text-sm">
            {needResults.length > 0 && <Todo icon={<ClipboardList size={16} />} to="/scouting/camps" text={`${needResults.length} past camp${needResults.length > 1 ? 's' : ''} not marked completed`} why="Their players stay “submitted” in the funnel until the camp is marked completed." />}
            {todo.pending > 0 && <Todo icon={<AlertTriangle size={16} />} to="/users" text={`${todo.pending} coach account${todo.pending > 1 ? 's' : ''} waiting for approval`} why="A coach cannot submit players until his account is approved." />}
            {todo.doubtful > 0 && <Todo icon={<AlertTriangle size={16} />} to="/scouting/players" text={`${todo.doubtful} player${todo.doubtful > 1 ? 's' : ''} with a doubtful age`} why="A scout marked the age as doubtful. Ask for a birth certificate before the next stage." />}
            {uncovered.length > 0 && <Todo icon={<CalendarClock size={16} />} to="/scouting/plan" text={`${uncovered.length} of ${ref.districts.length} districts have no camp planned`} why="A district without a camp sends no players into this season's funnel." />}
            {(review ?? []).filter(g => !['camp_not_closed'].includes(g.kind)).map(g => (
              <Todo key={g.kind} icon={<AlertTriangle size={16} />} to={`/review?area=${g.area}`} urgent={g.urgent > 0}
                text={`${g.n} · ${REVIEW_KIND[g.kind]?.[0] ?? g.kind}`} why={`${REVIEW_KIND[g.kind]?.[1] ?? ''} Review explains each one and suggests what to do.`} />
            ))}
            {!needResults.length && !todo.pending && !todo.doubtful && !uncovered.length && !(review ?? []).length && <li className="text-muted">Nothing waiting.</li>}
          </ul>
        </Card>
      </div>

      <div className="mt-6" data-tour="next-camps">
        <div className="mb-2 flex items-center justify-between">
          <div className="label-caps text-muted">Next camps</div>
          <Link to="/scouting/plan" className="inline-flex items-center text-sm font-semibold text-royal hover:underline">Open the plan</Link>
        </div>
        {!camps ? <Spinner /> : upcoming.length === 0 ? (
          <Card className="p-5 text-sm text-muted">No upcoming camps. Plan the season on the <Link to="/scouting/plan" className="font-semibold text-royal">Plan</Link> board.</Card>
        ) : (
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
            {upcoming.map(c => (
              <button key={c.id} onClick={() => nav(`/scouting/camps/${c.id}`)} className="rounded-xl border border-line bg-card p-4 text-left hover:border-ink">
                <div className="flex items-center justify-between"><span className="text-sm font-semibold">{fmtRange(c.starts_on, c.ends_on)}</span><Badge tone={stageTone(c.stage)}>{STAGE_SHORT[c.stage]}</Badge></div>
                <div className="mt-1 font-display text-lg font-semibold leading-tight">{c.name}</div>
                <div className="mt-1 text-xs text-muted">{c.venue ?? 'Venue to be set'}{c.staff ? ` · ${c.staff}` : ''}</div>
                <div className="mt-2 text-sm"><b>{stats[c.id]?.total ?? 0}</b> <span className="text-muted">players so far</span></div>
              </button>
            ))}
          </div>
        )}
      </div>
    </div>
  )
}

function Todo({ icon, text, to, why, urgent }: { icon: React.ReactNode; text: string; to: string; why?: string; urgent?: boolean }) {
  return (
    <li>
      <Link to={to} className="flex items-start gap-2.5 rounded-lg border border-line px-3 py-2.5 hover:border-ink">
        <span className={urgent ? 'mt-0.5 text-danger' : 'mt-0.5 text-warn'}>{icon}</span>
        <span className="flex-1"><span className="font-semibold">{text}</span>{why && <span className="block text-xs text-muted">{why}</span>}</span>
        <ArrowRight size={15} className="mt-0.5 text-faint" />
      </Link>
    </li>
  )
}
