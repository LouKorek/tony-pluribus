import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { ArrowRight, CheckCircle2, Circle, Clock } from 'lucide-react'
import { supabase, type AgeGroup } from '../lib/supabase'
import { useAuth, isAdmin } from '../lib/auth'
import { useTagline } from '../lib/brand'
import { BUILD_STAGE, STAGE_NAME } from '../lib/nav'
import { Card, PageHeader, Stat } from '../components/ui'

interface Counts { users: number; pending: number; academies: number; players: number; camps: number }

export default function Overview() {
  const { profile, project, scoutingSeason } = useAuth()
  const tagline = useTagline()
  const [c, setC] = useState<Counts | null>(null)
  const [groups, setGroups] = useState<AgeGroup[]>([])
  const admin = isAdmin(profile)

  useEffect(() => {
    const head = { count: 'exact' as const, head: true }
    Promise.all([
      admin ? supabase.from('profiles').select('id', head) : Promise.resolve({ count: 0 }),
      admin ? supabase.from('profiles').select('id', head).eq('status', 'pending') : Promise.resolve({ count: 0 }),
      supabase.from('academies').select('id', head).eq('is_active', true),
      supabase.from('players').select('id', head).is('merged_into', null),
      scoutingSeason ? supabase.from('camps').select('id', head).eq('season_id', scoutingSeason.id) : Promise.resolve({ count: 0 }),
    ]).then(([u, p, a, pl, ca]) => setC({ users: u.count ?? 0, pending: p.count ?? 0, academies: a.count ?? 0, players: pl.count ?? 0, camps: ca.count ?? 0 }))
    if (scoutingSeason) supabase.from('age_groups').select('*').eq('season_id', scoutingSeason.id).order('sort').then(({ data }) => setGroups((data as AgeGroup[]) ?? []))
  }, [admin, scoutingSeason])

  const first = (profile?.full_name || profile?.username || '').split(' ')[0]
  const hour = new Date().getHours()
  const greet = hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening'

  const stages = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18]
  return (
    <div>
      <PageHeader eyebrow={`${project?.name ?? ''} · ${tagline}`} title={`${greet}, ${first}`} description={`Scouting season ${scoutingSeason?.label ?? ''}. District camps, provincial finals and the national final all live here.`} />

      {admin && c && c.pending > 0 && (
        <Link to="/users" className="mb-6 flex items-center gap-3 rounded-xl border border-warn/30 bg-warn-soft px-4 py-3 text-warn hover:border-warn/60">
          <Clock size={18} />
          <span className="font-semibold">{c.pending} coach{c.pending > 1 ? 'es' : ''} waiting for approval</span>
          <ArrowRight size={16} className="ml-auto" />
        </Link>
      )}

      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4" data-tour="overview-stats">
        <Stat accent label="Scouting season" value={scoutingSeason?.label.replace('-20', '/') ?? '—'} sub={groups.map(g => `${g.code} ${g.birth_year_from}–${g.birth_year_to}`).join(' · ')} />
        <Stat label="Academies" value={c?.academies ?? '—'} sub="Active in the academy register" />
        <Stat label="Players" value={c?.players ?? '—'} sub="Across all seasons" />
        <Stat label="Camps" value={c?.camps ?? '—'} sub={`Planned for ${scoutingSeason?.label ?? ''}`} />
      </div>

      <div className="mt-8 grid gap-6 lg:grid-cols-[1.4fr_1fr]">
        <Card className="p-5">
          <div className="label-caps text-muted">The 2027/28 pathway</div>
          <div className="mt-4 grid grid-cols-4 gap-2">
            {[
              ['District camps', 'Academies submit players, scouts test and grade'],
              ['Province finals', 'Best of each province, five finals'],
              ['National final', 'Selected, see again, absent'],
              ['Tony squads', 'U13 · U15 · U17 · U20'],
            ].map(([t, d], i) => (
              <div key={t} className="relative">
                <div className={`h-1.5 rounded-full ${i === 3 ? 'bg-neon' : 'bg-ink'}`} style={{ opacity: 1 - i * 0.15 }} />
                <div className="mt-3 font-display text-base font-semibold leading-tight">{t}</div>
                <div className="mt-1 text-xs leading-snug text-muted">{d}</div>
              </div>
            ))}
          </div>
        </Card>

        <Card data-tour="build" className="p-5">
          <div className="label-caps text-muted">Build progress</div>
          <ul className="mt-3 space-y-2.5">
            {stages.map(s => {
              const done = s <= BUILD_STAGE
              const name = s === 1 ? 'Foundations: login, users, menu' : s === 2 ? 'Scouting: plan, academies, camps, finals, players' : s === 3 ? 'Coach portal: squad, submissions, invitations, results' : s === 4 ? 'Dashboards, reports (Excel/PDF), guided tours' : s === 5 ? 'History 2025/26 and 2026/27, Talent folder' : s === 6 ? 'Live sync with the SharePoint Talent folder (every 15 minutes)' : s === 7 ? 'Squads, attendance, physical tests' : s === 8 ? 'Training, matches, evaluations' : s === 9 ? 'Player files' : s === 10 ? 'Staff reports, finance, club & partners' : s === 11 ? 'Transfer desk, club portal, AI assistant' : s === 12 ? 'Tony brand, invite links, join link' : s === 13 ? 'Notifications: inbox, settings, push' : s === 14 ? 'Coach portal 2.0: team, training, academy, camp days' : s === 15 ? 'Points, levels, badges, leaderboards, coach reviews' : s === 16 ? 'Offline: works without network, syncs later' : s === 17 ? 'Global: more countries and projects' : s === 18 ? 'Academy life: training focus, matches, staff, equipment, tiered badges' : STAGE_NAME[s]
              return (
                <li key={s} className="flex items-center gap-2.5 text-sm">
                  {done ? <CheckCircle2 size={17} className="text-good" /> : <Circle size={17} className="text-line-2" />}
                  <span className={done ? 'font-semibold' : 'text-muted'}>{name}</span>
                  
                </li>
              )
            })}
          </ul>
        </Card>
      </div>
    </div>
  )
}
