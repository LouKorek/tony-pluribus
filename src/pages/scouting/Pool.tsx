import { useEffect, useMemo, useState } from 'react'
import { Link } from 'react-router-dom'
import { ArrowRight, Sparkles, X } from 'lucide-react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../lib/auth'
import { useRefData, useSeasonGroups, POOL_LABEL, ageGroupFor, type PoolStatus } from '../../lib/scouting'
import { Card, Empty, MultiSelect, PageHeader, SearchInput, Segmented, Spinner, cx, scrollX } from '../../components/ui'
import { PlayerDrawer } from './Players'

/** One player of the season: where he stands and how each stage ended for him. */
interface PoolPlayer {
  id: string; first: string; last: string; birthYear: number | null; academyId: string | null; districtId: string | null; positions: string | null
  status: PoolStatus; district: Outcome; province: Outcome; national: Outcome; back: boolean
}
/** 1 selected · 2 see again · 3 not selected · 4 absent · 5 no decision yet · null did not take part */
type Outcome = 1 | 2 | 3 | 4 | 5 | null
type Raw = [string, string, string, number | null, string | null, string | null, string | null, PoolStatus, Outcome, Outcome, Outcome, boolean]
interface Pool {
  players: PoolPlayer[]
  stages: { total: number; new: number; returning: number; district: number; district_selected: number; province: number; province_selected: number; national: number; selected: number; joined: number; squad: number }
  gaps: Record<GapKey, number>
}
type GapKey = 'district_selected_no_province' | 'province_selected_no_national' | 'province_without_district' | 'national_without_province'

const OUTCOME = ['', 'selected', 'see again', 'not selected', 'absent', 'no decision yet']
const CARDS_SHOWN = 300

const COLUMNS: { key: PoolStatus; title: string; hint: string; stage?: 'district' | 'province' | 'national' }[] = [
  { key: 'submitted', title: 'Submitted', hint: 'Waiting for a district camp' },
  { key: 'observed', title: 'District camp', hint: 'Seen at a district camp, went no further', stage: 'district' },
  { key: 'province_final', title: 'Province final', hint: 'Reached a province final, went no further', stage: 'province' },
  { key: 'national_final', title: 'National final', hint: 'On the national final list, no decision recorded', stage: 'national' },
  { key: 'not_selected', title: 'Not selected', hint: 'Not selected at the national final' },
  { key: 'see_again', title: 'See again', hint: 'Watch again next season' },
  { key: 'selected', title: 'Selected', hint: 'Selected for Tony, not in a squad yet' },
  { key: 'tony_squad', title: 'Tony squad', hint: 'In a Tony squad this season' },
]

const GAPS: { key: GapKey; text: (n: number) => string; why: string; test: (p: PoolPlayer) => boolean }[] = [
  { key: 'district_selected_no_province', text: n => `${n} selected at a district camp, not on a province final list`,
    why: 'Selected at a district camp, and no province final or national final has a row for them. Left out on purpose, written under another spelling at the final, or missed.',
    test: p => p.district === 1 && p.province === null && p.national === null },
  { key: 'province_selected_no_national', text: n => `${n} selected at a province final, not on the national final list`,
    why: 'Selected at a province final, and the national final has no row for them. Left out on purpose, written under another spelling, or missed.',
    test: p => p.province === 1 && p.national === null },
  { key: 'province_without_district', text: n => `${n} at a province final with no district camp on record`,
    why: 'They appear at a province final and no district camp of this season lists them. Usually the same boy written two ways (Review lists the likely pairs), or a player invited straight to the final.',
    test: p => p.province !== null && p.district === null },
  { key: 'national_without_province', text: n => `${n} at the national final with no province final on record`,
    why: 'They appear at the national final and no province final lists them. Usually invited directly, or the same boy written two ways.',
    test: p => p.national !== null && p.province === null },
]

const name = (p: PoolPlayer) => (p.last && p.last !== '—' ? `${p.last.toUpperCase()} ${p.first}` : p.first)
const unpack = (r: Raw): PoolPlayer => ({ id: r[0], first: r[1], last: r[2], birthYear: r[3], academyId: r[4], districtId: r[5], positions: r[6], status: r[7], district: r[8], province: r[9], national: r[10], back: r[11] })

export default function PoolPage() {
  const { viewSeason } = useAuth()
  const ref = useRefData()
  const groups = useSeasonGroups(viewSeason?.id) ?? ref.groups
  const [pool, setPool] = useState<Pool | null>(null)
  const [group, setGroup] = useState<string[]>([])
  const [region, setRegion] = useState<string[]>([])
  const [who, setWho] = useState<'all' | 'new' | 'back'>('all')
  const [gap, setGap] = useState<GapKey | null>(null)
  const [q, setQ] = useState('')
  const [open, setOpen] = useState<string | null>(null)

  const load = () => {
    if (!viewSeason) return
    supabase.rpc('season_pool', { p_season: viewSeason.id }).then(({ data }) => {
      const d = data as (Omit<Pool, 'players'> & { players: Raw[] }) | null
      setPool(d ? { ...d, players: d.players.map(unpack) } : { players: [], stages: { total: 0, new: 0, returning: 0, district: 0, district_selected: 0, province: 0, province_selected: 0, national: 0, selected: 0, joined: 0, squad: 0 }, gaps: { district_selected_no_province: 0, province_selected_no_national: 0, province_without_district: 0, national_without_province: 0 } })
    })
  }
  useEffect(() => { setPool(null); setGap(null); load() }, [viewSeason]) // eslint-disable-line react-hooks/exhaustive-deps

  const activeGap = GAPS.find(g => g.key === gap)
  const list = useMemo(() => (pool?.players ?? []).filter(p =>
    (!group.length || group.includes(ageGroupFor(p.birthYear, groups) ?? '')) &&
    (!region.length || region.includes(ref.district(p.districtId ?? ref.academy(p.academyId)?.district_id)?.region_id ?? '')) &&
    (who === 'all' || (who === 'back') === p.back) &&
    (!activeGap || activeGap.test(p)) &&
    (!q || name(p).toLowerCase().includes(q.toLowerCase()) || `${p.first} ${p.last}`.toLowerCase().includes(q.toLowerCase()))), [pool, group, region, who, activeGap, q, ref, groups])

  const st = pool?.stages
  const filtered = !!(group.length || region.length || who !== 'all' || gap || q)
  const steps = st ? [
    { label: 'At district camps', v: st.district, sub: `${st.district_selected.toLocaleString()} selected` },
    { label: 'At province finals', v: st.province, sub: `${st.province_selected.toLocaleString()} selected` },
    { label: 'At the national final', v: st.national, sub: `${st.selected.toLocaleString()} selected` },
    { label: 'Selected for Tony', v: st.selected, sub: st.selected ? `${st.joined} of them in a squad${st.selected > st.joined ? `, ${st.selected - st.joined} not yet` : ''}` : 'no decisions yet', strong: true },
  ] : []
  const empties = COLUMNS.filter(c => !(pool?.players ?? []).some(p => p.status === c.key))

  return (
    <div>
      <PageHeader eyebrow={`Scouting ${viewSeason?.label ?? ''}`} title="Potential pool"
        description="Every player in this season's scouting, by where he stands today. Each player is in one column, so the columns add up to the season's total." />

      {!pool ? <Spinner /> : pool.players.length === 0 ? (
        <Card><Empty icon={<Sparkles size={20} />} title="The pool is empty">Players join the pool as soon as they are submitted to, or added in, a camp of this season.</Empty></Card>
      ) : (<>
        <Card className="mb-4 p-4" data-tour="pool-sum">
          <div className="flex flex-col gap-4 lg:flex-row lg:items-center">
            <div className="lg:w-64">
              <div className="font-display text-4xl font-semibold leading-none tabular-nums">{st!.total.toLocaleString()}</div>
              <div className="mt-1 text-sm text-muted">players this season</div>
              <div className="mt-2 flex h-2 overflow-hidden rounded-full bg-black/5" title={`${st!.new} new · ${st!.returning} back from an earlier season`}>
                <div className="bg-ink" style={{ width: `${(st!.new / Math.max(1, st!.total)) * 100}%` }} /><div className="bg-neon" style={{ width: `${(st!.returning / Math.max(1, st!.total)) * 100}%` }} />
              </div>
              <div className="mt-1.5 text-xs text-muted"><b className="text-text">{st!.new.toLocaleString()}</b> new · <b className="text-text">{st!.returning.toLocaleString()}</b> back from an earlier season</div>
            </div>
            <div className="grid flex-1 grid-cols-2 gap-2 sm:grid-cols-4">
              {steps.map((s, i) => (
                <div key={s.label} className={cx('relative rounded-lg px-3 py-2.5', s.strong ? 'bg-ink text-white' : 'bg-paper')}>
                  <div className={cx('text-[11px] font-semibold uppercase tracking-wide', s.strong ? 'text-neon' : 'text-muted')}>{s.label}</div>
                  <div className="font-display text-2xl font-semibold tabular-nums">{s.v.toLocaleString()}</div>
                  <div className={cx('text-xs', s.strong ? 'text-white/70' : 'text-muted')}>{s.sub}</div>
                  {i < steps.length - 1 && <ArrowRight size={14} className="absolute -right-2.5 top-1/2 z-10 hidden -translate-y-1/2 rounded-full bg-card text-faint sm:block" />}
                </div>
              ))}
            </div>
          </div>
          <p className="mt-3 text-xs text-muted">These four numbers count everyone who <b>took part</b> in a stage, the same count as the Camps and Finals pages. The columns below show where each player <b>stands today</b>: a boy who went on to the national final is no longer in the Province final column.</p>
        </Card>

        {GAPS.some(g => pool.gaps[g.key] > 0) && (
          <div className="mb-4 rounded-xl border border-warn/40 bg-warn/5 p-3" data-tour="pool-gaps">
            <div className="flex flex-wrap items-center gap-2">
              <span className="text-sm font-semibold">Between the stages</span>
              {GAPS.filter(g => pool.gaps[g.key] > 0).map(g => (
                <button key={g.key} onClick={() => setGap(gap === g.key ? null : g.key)}
                  className={cx('rounded-full border px-3 py-1 text-xs font-semibold transition-colors', gap === g.key ? 'border-ink bg-ink text-white' : 'border-line bg-card hover:border-ink')}>{g.text(pool.gaps[g.key])}</button>
              ))}
              {gap && <button onClick={() => setGap(null)} className="inline-flex items-center gap-1 text-xs font-semibold text-muted hover:text-text"><X size={13} /> Show everyone</button>}
            </div>
            <p className="mt-2 text-xs text-muted">{activeGap ? activeGap.why : 'Places where one stage’s list does not follow from the stage before. Click one to see the players.'} {(gap === 'district_selected_no_province' || gap === 'province_selected_no_national') && <Link to="/review" className="font-semibold text-royal hover:underline">Each of them waits for a decision in Review.</Link>}{(gap === 'province_without_district' || gap === 'national_without_province') && <Link to="/review" className="font-semibold text-royal hover:underline">Review lists the likely doubles.</Link>}</p>
          </div>
        )}

        <div className="mb-4 flex flex-col gap-2 lg:flex-row lg:items-center" data-tour="filters">
          <MultiSelect className="lg:w-48" placeholder="All ages" value={group} onChange={setGroup} options={groups.map(g => ({ value: g.code, label: `${g.code} · ${g.birth_year_from}–${g.birth_year_to}` }))} />
          <MultiSelect className="lg:w-52" placeholder="All provinces" value={region} onChange={setRegion} options={ref.regions.map(r => ({ value: r.id, label: r.name }))} />
          <Segmented value={who} onChange={setWho} options={[{ value: 'all', label: 'Everyone' }, { value: 'new', label: 'New this season' }, { value: 'back', label: 'Back from an earlier season' }]} />
          <SearchInput className="lg:ml-auto lg:w-64" value={q} onChange={setQ} placeholder="Find a player" />
        </div>
        {filtered && <div className="mb-2 text-sm text-muted"><b className="text-text">{list.length.toLocaleString()}</b> of {st!.total.toLocaleString()} players match</div>}

        <div ref={scrollX} className="scroll-thin -mx-4 flex gap-3 scroll-x px-4 pb-3 sm:-mx-8 sm:px-8" data-tour="columns">
          {COLUMNS.filter(c => !empties.includes(c)).map(col => {
            const items = list.filter(p => p.status === col.key)
            const stage = col.stage
            const split = stage ? [1, 2, 3, 4, 5].map(o => [o, items.filter(p => p[stage] === o).length] as const).filter(([, n]) => n > 0) : []
            const good = col.key === 'selected' || col.key === 'tony_squad'
            return (
              <div key={col.key} className="flex w-64 shrink-0 flex-col rounded-xl bg-black/[.04]">
                <div className="px-3 pb-2 pt-3">
                  <div className="flex items-center justify-between">
                    <span className={cx('font-display text-base font-semibold', good && 'text-good')}>{col.title}</span>
                    <span className={cx('rounded-full px-2 text-xs font-bold', good ? 'bg-good text-white' : 'bg-black/10 text-muted')}>{items.length.toLocaleString()}</span>
                  </div>
                  <div className="text-xs text-muted">{col.hint}</div>
                  {split.length > 1 && <div className="mt-1 text-[11px] text-faint">{split.map(([o, n]) => `${n.toLocaleString()} ${OUTCOME[o]}`).join(' · ')}</div>}
                </div>
                <div className="scroll-thin max-h-[58vh] flex-1 space-y-1.5 overflow-y-auto px-2 pb-2">
                  {items.slice(0, CARDS_SHOWN).map(p => {
                    const here = stage ? p[stage] : null
                    return (
                      <button key={p.id} onClick={() => setOpen(p.id)} className="w-full rounded-lg border border-line bg-card px-2.5 py-2 text-left hover:border-ink">
                        <div className="flex items-center justify-between gap-2"><span className="truncate text-sm font-semibold">{name(p)}</span><span className="shrink-0 text-xs text-muted">{ageGroupFor(p.birthYear, groups) ?? p.birthYear}</span></div>
                        <div className="truncate text-xs text-muted">{ref.academy(p.academyId)?.name ?? 'No academy'}{p.positions ? ` · ${p.positions}` : ''}</div>
                        {(p.back || here === 1 || here === 4) && <div className="mt-1 flex flex-wrap gap-1">
                          {p.back && <span className="rounded bg-neon px-1 text-[10px] font-bold text-ink" title="He was also in the camps of an earlier season">BACK</span>}
                          {here === 1 && <span className="rounded bg-warn px-1 text-[10px] font-bold text-white" title="Selected at this stage and not on the next stage's list">SELECTED, WENT NO FURTHER</span>}
                          {here === 4 && <span className="rounded bg-black/10 px-1 text-[10px] font-bold text-muted">ABSENT</span>}
                        </div>}
                      </button>
                    )
                  })}
                  {items.length > CARDS_SHOWN && <div className="px-2 py-1 text-xs text-muted">+{(items.length - CARDS_SHOWN).toLocaleString()} more. Narrow the filters to see them.</div>}
                  {items.length === 0 && <div className="px-2 py-3 text-center text-xs text-faint">No one here{filtered ? ' with these filters' : ''}</div>}
                </div>
              </div>
            )
          })}
        </div>
        {empties.length > 0 && <p className="mt-1 text-xs text-faint">Not shown because no one is there: {empties.map(c => POOL_LABEL[c.key] ?? c.title).join(', ')}.</p>}
      </>)}
      {open && <PlayerDrawer playerId={open} onClose={() => setOpen(null)} onSaved={load} onOpenOther={setOpen} />}
    </div>
  )
}
