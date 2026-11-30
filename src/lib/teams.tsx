import { useCallback, useEffect, useMemo, useState, type ReactNode } from 'react'
import { supabase, type Season } from './supabase'
import { useAuth } from './auth'
import { Select, cx } from '../components/ui'
import { useLatest } from './latest'

export interface Team { id: string; season_id: string; name: string; age_group: string | null; competitions: string | null; folder: string | null; sort: number }
export interface TeamPlayer { id: string; team_id: string; player_id: string; position: string | null; slot: number | null; shirt: number | null; status: 'active' | 'injured' | 'loan' | 'left'; notes: string | null
  player: { id: string; first_name: string; last_name: string; birth_year: number | null; birth_date: string | null; photo_file_id: string | null; academy_id: string | null } }
export interface TeamDay { id: string; team_id: string; day: string; seq: number; kind: 'training' | 'match' | 'test' | 'meeting' | 'video' | 'rest'; minutes: number | null; label: string | null }
export interface Mark { day_id: string; player_id: string; minutes: number | null; code: string | null }
export interface Measurement { id: string; player_id: string; team_id: string | null; taken_on: string | null; metric: Metric; value: number; note: string | null }
export type Metric = 'sprint_10m' | 'sprint_20m' | 'sprint_30m' | 'weight_kg' | 'height_cm' | 'foot_cm' | 'shoe_size' | 'hand_size' | 'cj_cm' | 'yoyo_m' | 'other'
export interface Match { id: string; team_id: string; number: number | null; played_on: string | null; competition: string; opponent: string; venue: 'home' | 'away' | 'neutral' | null; goals_for: number | null; goals_against: number | null; notes: string | null; report_file_id: string | null; ht_for?: number | null; ht_against?: number | null; kickoff?: string | null; venue_name?: string | null }
export interface MatchPlayer { match_id: string; player_id: string; minutes: number | null; goals: number; assists: number; yellow: number; red: number; started: boolean | null }
export interface TrainingPlan { id: string; team_id: string; number: number | null; day: string | null; month: string | null; microcycle: string | null; objective: string | null; notes: string | null; file_id: string | null }
export interface Evaluation { id: string; player_id: string; season_id: string; grade: 'A' | 'B' | 'C' | 'D' | null; potential: number | null; performance: number | null; summary: string | null; report_file_id: string | null }

export const POS_LABEL: Record<string, string> = { GK: 'Goalkeeper', D: 'Defender', M: 'Midfielder', F: 'Forward' }
export const POS_ORDER = ['GK', 'D', 'M', 'F']
export const CODE_LABEL: Record<string, string> = {
  A: 'Absent', I: 'Injured', JA: 'Justified absence', M: 'Match', SM: 'School match', S: 'Suspended', SI: 'Sick', PT: 'Physical tests', TM: 'Team meeting', '*': 'Video analysis',
}

/** How a code in the presence sheets counts. The same classes as the database's attendance_class(). */
export type AttClass = 'present' | 'other_team' | 'match' | 'selection' | 'medical' | 'excused' | 'unexcused' | 'discipline' | 'not_expected' | 'unknown'
export interface AttCode { code: string; label: string; class: AttClass; sort: number }
export const ATT_CLASS: Record<AttClass, { label: string; tone: string; counts: string }> = {
  present: { label: 'With the team', tone: 'bg-info-soft text-info', counts: 'Counts as attended' },
  other_team: { label: 'With another Tony team', tone: 'bg-info text-white', counts: 'Counts as attended' },
  match: { label: 'Match day', tone: 'bg-ink text-neon', counts: 'Counts as attended' },
  selection: { label: 'National team or selection', tone: 'bg-neon text-ink', counts: 'Not counted: he was not expected at training' },
  medical: { label: 'Injured or sick', tone: 'bg-warn text-white', counts: 'Counts as missed, with a reason' },
  excused: { label: 'Excused', tone: 'bg-black/15 text-text', counts: 'Counts as missed, with a reason' },
  unexcused: { label: 'Absent', tone: 'bg-danger text-white', counts: 'Counts as missed, without a reason' },
  discipline: { label: 'Suspended or excluded', tone: 'bg-royal text-white', counts: 'Counts as missed' },
  not_expected: { label: 'Not expected', tone: 'bg-black/5 text-muted', counts: 'Not counted' },
  unknown: { label: 'Code not known yet', tone: 'border border-dashed border-warn text-warn', counts: 'Not counted until someone says what it means (Review)' },
}
const ATTENDED: AttClass[] = ['present', 'other_team', 'match']
const EXPECTED: AttClass[] = [...ATTENDED, 'medical', 'excused', 'unexcused', 'discipline']
// the key a code is filed under: "u-20" → "U20", "si2" → "SI", "*9" → "*" (matches "NT1"; leaves "U17" as it is)
const TRAILING_DIGITS = /\d+$/
const TEAM_CODE = /^U-?(\d\d)$/
export const codeKey = (raw: string | null | undefined) => {
  const c = (raw ?? '').trim().toUpperCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '')
  if (!c) return null
  const team = TEAM_CODE.exec(c)
  if (team) return `U${team[1]}`
  return c.startsWith('*') ? '*' : c.replace(TRAILING_DIGITS, '') || c
}

/** The project's attendance codes, as the sheets' own legends define them. */
export function useAttendanceCodes() {
  const [codes, setCodes] = useState<AttCode[]>([])
  useEffect(() => {
    let on = true
    supabase.from('attendance_codes').select('code, label, class, sort').order('sort').then(({ data }) => { if (on) setCodes((data as AttCode[]) ?? []) })
    return () => { on = false }
  }, [])
  return useMemo(() => {
    const by = new Map(codes.map(c => [c.code, c]))
    const classOf = (code: string | null | undefined, minutes?: number | null): AttClass | null => {
      if ((minutes ?? 0) > 0) return 'present'
      const k = codeKey(code)
      if (!k) return null
      return TEAM_CODE.test(k) ? 'other_team' : by.get(k)?.class ?? 'unknown'
    }
    const labelOf = (code: string) => { const k = codeKey(code) ?? code; return TEAM_CODE.test(k) ? `With the ${k}` : by.get(k)?.label ?? CODE_LABEL[k] ?? 'Not known yet' }
    const toneOf = (code: string) => ATT_CLASS[classOf(code) ?? 'unknown'].tone
    const tipOf = (code: string) => `${labelOf(code)} · ${ATT_CLASS[classOf(code) ?? 'unknown'].counts}`
    return { codes, classOf, labelOf, toneOf, tipOf, attended: (c: AttClass | null) => !!c && ATTENDED.includes(c), expected: (c: AttClass | null) => !!c && EXPECTED.includes(c) }
  }, [codes])
}
export const METRIC_LABEL: Record<Metric, [string, string]> = {
  sprint_10m: ['Sprint 10 m', 's'], sprint_20m: ['Sprint 20 m', 's'], sprint_30m: ['Sprint 30 m', 's'], weight_kg: ['Weight', 'kg'], height_cm: ['Height', 'cm'], foot_cm: ['Foot length', 'cm'], shoe_size: ['Foot size', 'EU'], hand_size: ['Hand size', ''],
  cj_cm: ['Counter jump', 'cm'], yoyo_m: ['Yo-yo test', 'm'], other: ['Other', ''],
}
export const GRADE_LABEL: Record<string, [string, string]> = {
  A: ['Potential and performance', 'bg-good text-white'], B: ['Potential, less performance', 'bg-info text-white'],
  C: ['Performance, less potential', 'bg-warn text-white'], D: ['Less potential, less performance', 'bg-black/15 text-text'],
}
export const pname = (p: { first_name: string; last_name: string }) => (p.last_name && p.last_name !== '—' ? `${p.last_name.toUpperCase()} ${p.first_name}` : p.first_name)

/** The season the team screens show. Defaults to the running (operational) season. */
export function useTeamSeason() {
  const { seasons } = useAuth()
  const [id, setId] = useState<string | null>(() => { try { return sessionStorage.getItem('tonynext.teamSeason') } catch { return null } })
  const season: Season | null = seasons.find(s => s.id === id) ?? seasons.find(s => s.is_current_operational) ?? seasons[seasons.length - 1] ?? null
  const set = (v: string) => { setId(v); try { sessionStorage.setItem('tonynext.teamSeason', v) } catch { /* storage blocked */ } }
  return { season, setSeason: set, seasons }
}

/** Teams of a season and the one picked (kept in the address so a link opens the same team). */
export function useTeams(seasonId: string | undefined) {
  const [teams, setTeams] = useState<Team[] | null>(null)
  const [teamId, setTeamId] = useState<string | null>(() => { try { return sessionStorage.getItem('tonynext.team') } catch { return null } })
  const latest = useLatest()
  useEffect(() => {
    if (!seasonId) return
    const live = latest()
    setTeams(null)
    const load = async () => {
      const { data } = await supabase.from('teams').select('*').eq('season_id', seasonId).order('sort')
      if (live()) setTeams((data as Team[]) ?? [])
    }
    load()
  }, [seasonId, latest])
  const team = useMemo(() => teams?.find(t => t.id === teamId) ?? teams?.[0] ?? null, [teams, teamId])
  const pick = useCallback((id: string) => { setTeamId(id); try { sessionStorage.setItem('tonynext.team', id) } catch { /* storage blocked */ } }, [])
  return { teams, team, pick }
}

export function useRoster(teamId: string | undefined) {
  const [roster, setRoster] = useState<TeamPlayer[] | null>(null)
  const latest = useLatest()
  const load = useCallback(async () => {
    if (!teamId) return
    const live = latest()
    const { data } = await supabase.from('team_players').select('*, player:players(id, first_name, last_name, birth_year, birth_date, photo_file_id, academy_id)').eq('team_id', teamId)
    if (!live()) return
    const list = ((data as TeamPlayer[]) ?? []).sort((a, b) => POS_ORDER.indexOf(a.position ?? 'Z') - POS_ORDER.indexOf(b.position ?? 'Z') || pname(a.player).localeCompare(pname(b.player)))
    setRoster(list)
  }, [teamId, latest])
  useEffect(() => { setRoster(null); load() }, [load])
  return { roster, reload: load }
}

/** Season select + team tabs, shared by all team screens. */
export function TeamBar({ seasonId, onSeason, seasons, teams, teamId, onTeam, extra }: {
  seasonId: string | undefined; onSeason: (id: string) => void; seasons: Season[]; teams: Team[] | null; teamId: string | undefined; onTeam: (id: string) => void; extra?: ReactNode
}) {
  const synced = teams?.find(t => t.id === teamId)?.folder
  return (
    <>
    <div className={cx('flex flex-col gap-2 lg:flex-row lg:items-center', synced ? 'mb-2' : 'mb-5')}>
      <Select data-tour="team-season" className="lg:w-56" value={seasonId ?? ''} onChange={e => onSeason(e.target.value)} aria-label="Season">
        {[...seasons].reverse().map(s => <option key={s.id} value={s.id}>Season {s.label}{s.is_current_operational ? ' (now)' : ''}</option>)}
      </Select>
      <div data-tour="team-tabs" className="inline-flex flex-wrap gap-1 rounded-lg bg-black/5 p-1">
        {teams?.length ? teams.map(t => (
          <button key={t.id} onClick={() => onTeam(t.id)}
            className={cx('rounded-md px-3 py-1.5 text-sm font-semibold', t.id === teamId ? 'bg-ink text-white shadow-sm' : 'text-muted hover:text-text')}>{t.name}</button>
        )) : <span className="px-3 py-1.5 text-sm text-muted">{teams ? 'No teams this season' : 'Loading…'}</span>}
      </div>
      {extra && <div className="flex flex-wrap gap-2 lg:ml-auto">{extra}</div>}
    </div>
    {synced && <p data-tour="team-synced" className="mb-4 text-xs text-muted" title={synced}>This team is read from its sheets in the Talent folder. A value changed here stays, and is marked with a dot while it differs from the sheet.</p>}
    </>
  )
}

export function fileUrl(root: string | null | undefined, path: string, ext?: string | null) {
  return encodeURI(`${root ?? ''}/${path}`) + (['xlsx', 'xls', 'docx', 'doc', 'pptx', 'ppt'].includes(ext ?? '') ? '?web=1' : '')
}

/** Resolves Talent file ids (photos, reports, plans) to links that open in SharePoint. */
export function useFileLinks(ids: (string | null | undefined)[]) {
  const { project } = useAuth()
  const key = ids.filter(Boolean).sort().join(',')
  const [map, setMap] = useState<Record<string, { url: string; name: string; ext: string | null }>>({})
  useEffect(() => {
    const list = key ? key.split(',') : []
    if (!list.length) { setMap({}); return }
    supabase.from('talent_files').select('id, path, name, ext').in('id', list.slice(0, 400)).then(({ data }) => {
      setMap(Object.fromEntries(((data as { id: string; path: string; name: string; ext: string | null }[]) ?? []).map(f => [f.id, { url: fileUrl(project?.sharepoint_root, f.path, f.ext), name: f.name, ext: f.ext }])))
    })
  }, [key, project?.sharepoint_root])
  return map
}
