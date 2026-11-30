import { useEffect, useMemo, useRef, useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import { Camera, CalendarCheck, ImageOff, MapPin, Package, Pencil, Plus, Printer, Share2, Swords, Trash2, Trophy, Users, UsersRound } from 'lucide-react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../lib/auth'
import { Bolts, Logo, usePartner, useTagline } from '../../lib/brand'
import { POSITIONS } from '../../lib/scouting'
import { Alert, Badge, Button, Card, Drawer, Empty, Field, Input, Modal, SearchInput, Select, Textarea, cx, printArea } from '../../components/ui'
import { STAGE_T, useFmt, useServerError, useT } from './i18n'
import { FOCUS, MATCH_KINDS, STAFF_ROLES, groupOf, uploadPhoto, useCoach, type Equipment, type Focus, type JourneyItem, type LogItem, type Match, type MatchKind, type MyAcademy, type Session, type SquadPlayer, type StaffMember, type StaffRole } from './data'
import { today as kigaliToday } from './day'
import { Avatar, JourneyBadge, PendingDot, ScreenTitle, SubTabs, lastItem, name } from './shared'
import { EQUIPMENT_GROUPS, customCode, equipmentName, isCustom } from '../../lib/equipment'

type Tab = 'players' | 'training' | 'matches' | 'academy'

export default function TeamScreen() {
  const { t } = useT()
  const { squad, sessions, matches, academy, preview } = useCoach()
  const [params, setParams] = useSearchParams()
  const tab = (params.get('tab') as Tab) || 'players'
  const setTab = (v: Tab) => setParams(p => { const n = new URLSearchParams(p); n.set('tab', v); n.delete('player'); n.delete('add'); return n }, { replace: true })
  const [editing, setEditing] = useState<SquadPlayer | 'new' | null>(params.get('add') ? 'new' : null)
  const [logging, setLogging] = useState<Session | 'new' | null>(null)
  const [matching, setMatching] = useState<Match | 'new' | null>(null)
  const active = squad.filter(p => p.active ?? p.squad_status === 'active').length
  const action = preview ? null
    : tab === 'players' ? <Button data-tour="add-player" variant="primary" onClick={() => setEditing('new')}><Plus size={16} />{t('addPlayer')}</Button>
    : tab === 'training' ? <Button data-tour="log-session" variant="primary" onClick={() => setLogging('new')}><Plus size={16} />{t('logSession')}</Button>
    : tab === 'matches' ? <Button data-tour="log-match" variant="primary" onClick={() => setMatching('new')}><Plus size={16} />{t('logMatch')}</Button>
    : null
  return (
    <div>
      <ScreenTitle title={t('team')} eyebrow={academy?.name} action={action} />
      <SubTabs id="team-tabs" value={tab} onChange={setTab} items={[['players', t('players'), active], ['training', t('training'), sessions.length], ['matches', t('matches'), matches.length], ['academy', t('academy')]]} />
      {tab === 'players' && <PlayersPanel onEdit={setEditing} />}
      {tab === 'training' && <TrainingPanel onEdit={setLogging} />}
      {tab === 'matches' && <MatchesPanel onEdit={setMatching} />}
      {tab === 'academy' && <AcademyPanel />}
      {editing && <PlayerForm player={editing === 'new' ? null : editing} onClose={() => { setEditing(null); if (params.get('add')) setParams(p => { const n = new URLSearchParams(p); n.delete('add'); return n }, { replace: true }) }} />}
      {logging && <SessionForm session={logging === 'new' ? null : logging} onClose={() => setLogging(null)} />}
      {matching && <MatchForm match={matching === 'new' ? null : matching} onClose={() => setMatching(null)} />}
    </div>
  )
}

/* ───────────────────────── Players ───────────────────────── */

function PlayersPanel({ onEdit }: { onEdit: (p: SquadPlayer) => void }) {
  const { t } = useT()
  const { squad, groups } = useCoach()
  const [params, setParams] = useSearchParams()
  const [q, setQ] = useState('')
  const openId = params.get('player')
  const open = squad.find(p => p.id === openId) ?? null
  const setOpen = (id: string | null) => setParams(p => { const n = new URLSearchParams(p); if (id) n.set('player', id); else n.delete('player'); return n }, { replace: true })
  const list = useMemo(() => { const s = q.trim().toLowerCase(); return squad.filter(p => !s || name(p).toLowerCase().includes(s)) }, [squad, q])
  const incomplete = squad.filter(p => p.squad_status === 'active' && !p.photo_path).length

  return (
    <div>
      {squad.length > 6 && <SearchInput value={q} onChange={setQ} placeholder={t('search')} className="mb-3" />}
      {incomplete > 0 && squad.length > 0 && <p className="mb-3 text-sm text-muted">{t('completeProfiles')}: <b className="text-text">{incomplete}</b> · {t('profileIncomplete')}</p>}
      {squad.length === 0 ? (
        <Card><Empty icon={<Users size={20} />} title={t('emptySquad')}>{t('emptySquadHint')}</Empty></Card>
      ) : (
        <Card className="divide-y divide-line" data-tour="squad-list">
          {list.map(p => {
            const g = groupOf(p.birth_year, groups)
            return (
              <button key={p.id} onClick={() => setOpen(p.id)} className={cx('flex w-full items-center gap-3 px-4 py-3 text-left hover:bg-paper', p.squad_status !== 'active' && 'opacity-60')}>
                <Avatar player={p} />
                <span className="min-w-0 flex-1">
                  <span className="flex items-center gap-1.5"><span className="truncate font-semibold">{name(p)}</span>{p.shirt_no != null && <span className="rounded bg-paper px-1 text-[11px] font-bold text-muted">#{p.shirt_no}</span>}{p.pending && <PendingDot />}</span>
                  <span className="block truncate text-sm text-muted">
                    {p.birth_year}{' '}
                    {g ? <span className="font-semibold text-text">· {g}</span> : groups.length > 0 && <span className="text-warn">· {t('outsideAge')}</span>}
                    {p.positions && <span> · {p.positions}</span>}
                  </span>
                </span>
                {p.squad_status !== 'active' ? <Badge tone="neutral">{p.squad_status === 'left' ? t('statusLeft') : t('statusUnavailable')}</Badge> : <JourneyBadge item={lastItem(p)} />}
              </button>
            )
          })}
        </Card>
      )}
      <PlayerDrawer player={open} onClose={() => setOpen(null)} onEdit={onEdit} />
    </div>
  )
}

function PhotoPicker({ url, onFile, onClear, label, busy, round = true }: { url: string | null; onFile: (f: File) => void; onClear?: () => void; label: string; busy?: boolean; round?: boolean }) {
  const { t } = useT()
  const input = useRef<HTMLInputElement>(null)
  return (
    <div className="flex items-center gap-3">
      <button type="button" onClick={() => input.current?.click()} disabled={busy}
        className={cx('relative flex shrink-0 items-center justify-center overflow-hidden border-2 border-dashed border-line-2 bg-paper text-muted hover:border-text/40', round ? 'h-20 w-20 rounded-full' : 'h-20 w-28 rounded-lg')}>
        {url ? <img src={url} alt="" className="h-full w-full object-cover" /> : <Camera size={22} />}
        {busy && <span className="absolute inset-0 flex items-center justify-center bg-white/70 text-xs font-semibold">…</span>}
      </button>
      <div className="text-sm">
        <div className="font-semibold">{label}</div>
        <div className="mt-1 flex gap-3">
          <button type="button" onClick={() => input.current?.click()} className="font-semibold text-royal">{url ? t('changePhoto') : t('addPhoto')}</button>
          {url && onClear && <button type="button" onClick={onClear} className="text-muted hover:text-danger">{t('removePhoto')}</button>}
        </div>
      </div>
      <input ref={input} type="file" accept="image/*" capture="environment" className="hidden" onChange={e => { const f = e.target.files?.[0]; if (f) onFile(f); e.target.value = '' }} />
    </div>
  )
}

function PlayerForm({ player, onClose }: { player: SquadPlayer | null; onClose: () => void }) {
  const { t } = useT()
  const serr = useServerError()
  const { reload, academy, photoUrl } = useCoach()
  const [f, setF] = useState({
    first_name: player?.first_name ?? '', last_name: player?.last_name ?? '', birth_year: player?.birth_year ? String(player.birth_year) : '',
    birth_date: player?.birth_date ?? '', positions: player?.positions ?? '', preferred_foot: player?.preferred_foot ?? '',
    guardian_name: player?.guardian_name ?? '', guardian_phone: player?.guardian_phone ?? '', guardian_consent: player?.guardian_consent ?? false,
    coach_notes: player?.coach_notes ?? '', shirt_no: player?.shirt_no != null ? String(player.shirt_no) : '', height_cm: player?.height_cm != null ? String(player.height_cm) : '',
    weight_kg: player?.weight_kg != null ? String(player.weight_kg) : '', school: player?.school ?? '', sector: player?.sector ?? '', joined_year: player?.joined_year ? String(player.joined_year) : '',
    squad_status: player?.squad_status ?? 'active', photo_path: player?.photo_path ?? '',
  })
  const [localPhoto, setLocalPhoto] = useState<string | null>(null)
  const [pendingFile, setPendingFile] = useState<File | null>(null)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const set = (k: keyof typeof f, v: string | boolean) => setF(s => ({ ...s, [k]: v }))
  const pos = f.positions ? f.positions.split(',').map(s => s.trim()).filter(Boolean) : []
  const togglePos = (p: string) => set('positions', (pos.includes(p) ? pos.filter(x => x !== p) : [...pos, p]).join(', '))

  async function save() {
    setErr(null)
    if (!f.first_name.trim() || !f.last_name.trim() || !/^\d{4}$/.test(f.birth_year)) { setErr(`${t('firstName')}, ${t('lastName')}, ${t('birthYear')}`); return }
    setBusy(true)
    try {
      let photo_path = f.photo_path
      const payload = { ...f, birth_year: f.birth_date ? f.birth_date.slice(0, 4) : f.birth_year }
      // the phone chooses the id of a new player, so the photo can be named after it even without network
      const id = player?.id ?? crypto.randomUUID()
      const { error } = await supabase.rpc('coach_save_player', { p_id: id, p: { ...payload, photo_path } })
      if (error) throw error
      if (pendingFile && academy) {
        photo_path = await uploadPhoto(academy.id, pendingFile, 'player', id)
        const { error: e2 } = await supabase.rpc('coach_save_player', { p_id: id, p: { ...payload, photo_path } })
        if (e2) throw e2
      }
      await reload(); onClose()
    } catch (e) { setErr((e as Error).message?.includes('upload') || (e as { statusCode?: string }).statusCode ? t('uploadFailed') : serr(e)) }
    setBusy(false)
  }

  return (
    <Modal open onClose={onClose} title={player ? t('editPlayer') : t('addPlayer')}
      footer={<><Button variant="ghost" onClick={onClose}>{t('cancel')}</Button><Button variant="primary" loading={busy} onClick={save}>{t('save')}</Button></>}>
      <div className="space-y-4">
        {err && <Alert>{err}</Alert>}
        <PhotoPicker url={localPhoto ?? photoUrl(f.photo_path || null)} label={t('photo')} busy={busy}
          onFile={file => { setPendingFile(file); setLocalPhoto(URL.createObjectURL(file)) }}
          onClear={() => { setPendingFile(null); setLocalPhoto(null); set('photo_path', '') }} />
        <div className="grid grid-cols-2 gap-3">
          <Field label={t('firstName')} required><Input value={f.first_name} onChange={e => set('first_name', e.target.value)} autoFocus={!player} /></Field>
          <Field label={t('lastName')} required><Input value={f.last_name} onChange={e => set('last_name', e.target.value)} /></Field>
          <Field label={t('birthYear')} required><Input inputMode="numeric" maxLength={4} value={f.birth_year} onChange={e => set('birth_year', e.target.value.replace(/\D/g, ''))} placeholder="2014" /></Field>
          <Field label={`${t('birthDate')} (${t('optional')})`}><Input type="date" value={f.birth_date} onChange={e => set('birth_date', e.target.value)} /></Field>
        </div>
        <div>
          <div className="mb-1.5 text-[13px] font-semibold">{t('positions')}</div>
          <div className="flex flex-wrap gap-1.5">
            {POSITIONS.map(p => (
              <button key={p} type="button" onClick={() => togglePos(p)} aria-pressed={pos.includes(p)}
                className={cx('h-8 min-w-11 rounded-md border px-2 text-sm font-semibold', pos.includes(p) ? 'border-ink bg-ink text-neon' : 'border-line-2 bg-card text-muted hover:text-text')}>{p}</button>
            ))}
          </div>
        </div>
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
          <Field label={t('foot')}>
            <div className="flex gap-1">
              {(['left', 'right', 'both'] as const).map(o => (
                <button key={o} type="button" onClick={() => set('preferred_foot', f.preferred_foot === o ? '' : o)} aria-pressed={f.preferred_foot === o}
                  className={cx('h-10 flex-1 rounded-md border text-xs font-semibold', f.preferred_foot === o ? 'border-ink bg-ink text-neon' : 'border-line-2 bg-card text-muted hover:text-text')}>{t(o)}</button>
              ))}
            </div>
          </Field>
          <Field label={t('shirtNo')}><Input inputMode="numeric" maxLength={2} value={f.shirt_no} onChange={e => set('shirt_no', e.target.value.replace(/\D/g, ''))} /></Field>
          <Field label={t('height')}><Input inputMode="decimal" value={f.height_cm} onChange={e => set('height_cm', e.target.value.replace(/[^\d.]/g, ''))} placeholder="152" /></Field>
          <Field label={t('weight')}><Input inputMode="decimal" value={f.weight_kg} onChange={e => set('weight_kg', e.target.value.replace(/[^\d.]/g, ''))} placeholder="42" /></Field>
        </div>
        <div className="grid grid-cols-2 gap-3">
          <Field label={`${t('school')} (${t('optional')})`}><Input value={f.school} onChange={e => set('school', e.target.value)} /></Field>
          <Field label={`${t('sector')} (${t('optional')})`}><Input value={f.sector} onChange={e => set('sector', e.target.value)} /></Field>
          <Field label={t('joinedYear')}><Input inputMode="numeric" maxLength={4} value={f.joined_year} onChange={e => set('joined_year', e.target.value.replace(/\D/g, ''))} placeholder={String(new Date().getFullYear())} /></Field>
          {player && <Field label={t('squadStatus')}>
            <Select value={f.squad_status} onChange={e => set('squad_status', e.target.value)}>
              <option value="active">{t('statusActive')}</option><option value="unavailable">{t('statusUnavailable')}</option><option value="left">{t('statusLeft')}</option>
            </Select>
          </Field>}
        </div>
        <div className="rounded-lg border border-line bg-paper/60 p-3">
          <div className="text-[13px] font-semibold">{t('guardian')} <span className="font-normal text-muted">({t('optional')})</span></div>
          <div className="mt-0.5 text-xs text-muted">{t('guardianHint')}</div>
          <div className="mt-3 grid grid-cols-1 gap-3 sm:grid-cols-2">
            <Field label={t('guardianName')}><Input value={f.guardian_name} onChange={e => set('guardian_name', e.target.value)} /></Field>
            <Field label={t('guardianPhone')}><Input type="tel" inputMode="tel" value={f.guardian_phone} onChange={e => set('guardian_phone', e.target.value)} placeholder="07…" /></Field>
          </div>
          <label className="mt-3 flex items-start gap-2 text-sm">
            <input type="checkbox" checked={f.guardian_consent} onChange={e => set('guardian_consent', e.target.checked)} className="mt-0.5 h-4 w-4 accent-royal" />
            {t('guardianConsent')}
          </label>
        </div>
        <Field label={`${t('notes')} (${t('optional')})`}><Textarea rows={2} value={f.coach_notes} onChange={e => set('coach_notes', e.target.value)} /></Field>
      </div>
    </Modal>
  )
}

const KINDS: [LogItem['kind'], string][] = [['note', 'noteKindNote'], ['match', 'noteKindMatch'], ['absent', 'noteKindAbsent'], ['injury', 'noteKindInjury']]

function PlayerDrawer({ player, onClose, onEdit }: { player: SquadPlayer | null; onClose: () => void; onEdit: (p: SquadPlayer) => void }) {
  const F = useFmt()
  const { t, pick } = useT()
  const serr = useServerError()
  const { groups, reload, preview, photoUrl } = useCoach()
  const [confirm, setConfirm] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const [cert, setCert] = useState<JourneyItem | null>(null)
  const [note, setNote] = useState('')
  const [kind, setKind] = useState<LogItem['kind']>('note')
  const [busy, setBusy] = useState(false)
  useEffect(() => { setConfirm(false); setErr(null); setNote('') }, [player?.id])
  if (!player) return <Drawer open={false} onClose={onClose} title=""><span /></Drawer>
  const g = groupOf(player.birth_year, groups)
  const url = photoUrl(player.photo_path)

  async function remove() {
    const { error } = await supabase.rpc('coach_remove_player', { p_id: player!.id })
    if (error) { setErr(serr(error)); setConfirm(false); return }
    await reload(); onClose()
  }
  async function addNote() {
    if (!note.trim()) return
    setBusy(true); setErr(null)
    const { error } = await supabase.rpc('coach_log_player', { p_player: player!.id, p_kind: kind, p_text: note })
    setBusy(false)
    if (error) return setErr(serr(error))
    setNote(''); await reload()
  }
  async function delNote(id: string) { await supabase.rpc('coach_delete_log', { p_id: id }); await reload() }

  return (
    <Drawer open onClose={onClose} width={540}
      title={name(player)}
      subtitle={<span>{player.birth_year}{g ? ` · ${g}` : ''}{player.positions ? ` · ${player.positions}` : ''}{player.shirt_no != null ? ` · #${player.shirt_no}` : ''}</span>}
      footer={preview ? undefined :
        <div className="flex w-full items-center justify-between gap-2">
          {player.journey.length === 0 ? (confirm
            ? <div className="flex items-center gap-2"><span className="text-sm">{t('removeConfirm')}</span><Button size="sm" variant="danger" onClick={remove}>{t('yesRemove')}</Button></div>
            : <Button size="sm" variant="ghost" onClick={() => setConfirm(true)}>{t('remove')}</Button>) : <span />}
          <Button variant="primary" onClick={() => onEdit(player)}>{t('edit')}</Button>
        </div>
      }>
      {err && <div className="mb-4"><Alert>{err}</Alert></div>}

      <div className="flex items-center gap-4">
        {url ? <img src={url} alt="" className="h-24 w-24 rounded-xl object-cover" /> : <div className="flex h-24 w-24 items-center justify-center rounded-xl bg-paper text-faint"><ImageOff size={22} /></div>}
        <div className="grid flex-1 grid-cols-3 gap-2 text-center">
          <div className="rounded-lg bg-paper p-2"><div className="font-display text-2xl font-semibold leading-none">{player.height_cm ?? '—'}</div><div className="mt-1 text-[10px] font-semibold uppercase tracking-wide text-muted">cm</div></div>
          <div className="rounded-lg bg-paper p-2"><div className="font-display text-2xl font-semibold leading-none">{player.weight_kg ?? '—'}</div><div className="mt-1 text-[10px] font-semibold uppercase tracking-wide text-muted">kg</div></div>
          <div className="rounded-lg bg-paper p-2"><div className="font-display text-2xl font-semibold leading-none">{player.sessions}</div><div className="mt-1 text-[10px] font-semibold uppercase tracking-wide text-muted">{t('sessionsLast90')}</div></div>
        </div>
      </div>
      {player.squad_status !== 'active' && <div className="mt-3"><Badge tone="neutral">{player.squad_status === 'left' ? t('statusLeft') : t('statusUnavailable')}</Badge></div>}

      <h3 className="label-caps mb-3 mt-6 text-muted">{t('journey')}</h3>
      {player.journey.length === 0 ? <p className="text-sm text-muted">{t('noJourney')}</p> : (
        <ol className="relative ml-2 border-l-2 border-line">
          {player.journey.map(j => (
            <li key={j.id} className="relative mb-5 pl-5 last:mb-0">
              <span className={cx('absolute -left-[7px] top-1 h-3 w-3 rounded-full border-2 border-card',
                j.decision === 'selected' ? 'bg-good' : j.decision === 'see_again' ? 'bg-warn' : j.decision ? 'bg-faint' : 'bg-ink')} />
              <div className="label-caps text-[11px] text-muted">{pick(STAGE_T[j.stage])} · {j.starts_on ? F.range(j.starts_on, j.ends_on) : t('dateTbc')}</div>
              <div className="font-semibold">{j.camp}</div>
              {j.venue && <div className="text-sm text-muted">{j.venue}</div>}
              <div className="mt-1.5 flex flex-wrap items-center gap-1.5">
                <JourneyBadge item={j} />
                {!j.decision && ['attended'].includes(j.status) && <span className="text-xs text-muted">{t('waitingResult')}</span>}
              </div>
              {j.absence_reason && <div className="mt-1 text-sm text-muted">{t('reason')}: {j.absence_reason}</div>}
              {j.message && (
                <div className="mt-2 rounded-lg border border-line bg-paper px-3 py-2 text-sm">
                  <div className="label-caps mb-0.5 text-[10px] text-royal">{t('messageFromStaff')}</div>
                  {j.message}
                </div>
              )}
              {j.decision === 'selected' && <Button size="sm" className="mt-2" onClick={() => setCert(j)}><Trophy size={14} />{t('certificate')}</Button>}
            </li>
          ))}
        </ol>
      )}

      <h3 className="label-caps mb-2 mt-7 text-muted">{t('playerLog')}</h3>
      {!preview && (
        <div className="mb-3 rounded-lg border border-line bg-paper/60 p-3">
          <div className="mb-2 flex flex-wrap gap-1">
            {KINDS.map(([k, l]) => <button key={k} type="button" onClick={() => setKind(k)} aria-pressed={kind === k} className={cx('h-7 rounded-md border px-2 text-xs font-semibold', kind === k ? 'border-ink bg-ink text-neon' : 'border-line-2 bg-card text-muted')}>{t(l as 'noteKindNote')}</button>)}
          </div>
          <div className="flex gap-2">
            <Input value={note} onChange={e => setNote(e.target.value)} placeholder={t('addNote')} onKeyDown={e => { if (e.key === 'Enter') addNote() }} />
            <Button variant="primary" size="md" loading={busy} disabled={!note.trim()} onClick={addNote}><Plus size={15} /></Button>
          </div>
        </div>
      )}
      {player.log.length === 0 ? <p className="text-sm text-muted">{t('noLog')}</p> : (
        <ul className="divide-y divide-line rounded-lg border border-line">
          {player.log.map(l => (
            <li key={l.id} className="flex items-start gap-2 px-3 py-2 text-sm">
              <Badge tone={l.kind === 'match' ? 'info' : l.kind === 'absent' || l.kind === 'injury' ? 'warn' : 'neutral'}>{t(KINDS.find(k => k[0] === l.kind)?.[1] as 'noteKindNote' ?? 'noteKindNote')}</Badge>
              <span className="min-w-0 flex-1"><span className="block">{l.text}</span><span className="text-xs text-faint">{F.date(l.at.slice(0, 10))}</span></span>
              {!preview && <button onClick={() => delNote(l.id)} className="rounded p-1 text-faint hover:text-danger" aria-label={t('deleteNote')}><Trash2 size={13} /></button>}
            </li>
          ))}
        </ul>
      )}

      <h3 className="label-caps mb-2 mt-7 text-muted">{t('details')}</h3>
      <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-sm">
        <dt className="text-muted">{t('birthDate')}</dt><dd>{player.birth_date ? F.date(player.birth_date) : '—'}</dd>
        <dt className="text-muted">{t('foot')}</dt><dd>{player.preferred_foot ? t(player.preferred_foot) : '—'}</dd>
        <dt className="text-muted">{t('school')}</dt><dd>{player.school || '—'}</dd>
        <dt className="text-muted">{t('sector')}</dt><dd>{player.sector || '—'}</dd>
        <dt className="text-muted">{t('joinedYear')}</dt><dd>{player.joined_year ?? '—'}</dd>
        <dt className="text-muted">{t('measured')}</dt><dd>{player.measured_on ? F.date(player.measured_on) : '—'}</dd>
        <dt className="text-muted">{t('guardianName')}</dt><dd>{player.guardian_name || '—'}</dd>
        <dt className="text-muted">{t('guardianPhone')}</dt><dd>{player.guardian_phone ? <a className="text-royal" href={`tel:${player.guardian_phone}`}>{player.guardian_phone}</a> : '—'}</dd>
        <dt className="text-muted">{t('notes')}</dt><dd className="whitespace-pre-wrap">{player.coach_notes || '—'}</dd>
      </dl>

      {cert && <Certificate player={player} item={cert} onClose={() => setCert(null)} />}
    </Drawer>
  )
}

export function Certificate({ player, item, onClose }: { player: SquadPlayer; item: JourneyItem; onClose: () => void }) {
  const F = useFmt()
  const { t, pick } = useT()
  const { academy } = useCoach()
  const { project } = useAuth()
  const partner = usePartner('certificates')
  const tagline = useTagline()
  const programme = project?.name ?? 'Tony'
  const stage = pick(STAGE_T[item.stage])
  const text = `${name(player)} (${academy?.name ?? ''}) ${t('certShareText')} ${stage}: ${item.camp}. ${programme}${partner ? ' × ' + partner.name : ''}.`
  const canShare = typeof navigator !== 'undefined' && !!navigator.share
  return (
    <Modal open onClose={onClose} title={t('certificate')} wide
      footer={<>
        {canShare && <Button onClick={() => navigator.share({ title: t('certificate'), text }).catch(() => {})}><Share2 size={15} />{t('share')}</Button>}
        <Button variant="primary" onClick={printArea}><Printer size={15} />{t('print')}</Button>
      </>}>
      <div className="print-area relative overflow-hidden rounded-2xl bg-ink p-6 text-white sm:p-9">
        <Bolts className="absolute inset-0 h-full w-full" width={800} height={600} stroke="rgba(255,255,255,.1)" />
        <div className="relative flex items-center justify-between">
          <div className="flex items-center gap-3">
            <Logo variant="wordmark" color="neon" className="h-5" />
            {partner?.logo && <><span className="h-6 w-px bg-white/20" /><img src={partner.logo} alt={partner.name} className="h-9 w-9" /></>}
          </div>
          <div className="label-caps text-[11px] text-white/50">{programme}</div>
        </div>
        <div className="relative mt-10 label-caps text-neon">{t('certTitle')}</div>
        <div className="relative mt-2 font-display text-[44px] font-semibold leading-[.95] sm:text-[56px]">{name(player)}</div>
        <div className="relative mt-3 text-[15px] text-white/75">{academy?.name}{academy?.district ? ` · ${academy.district}` : ''}</div>
        <div className="relative mt-8 border-t border-white/15 pt-5 text-[15px] leading-relaxed text-white/85">
          {t('certBefore') ? t('certBefore') + ' ' : ''}<b className="text-neon">{t('certSelectedWord')}</b> {t('certAfter')} {stage.toLowerCase()}
          <div className="font-semibold text-white">{item.camp}{item.starts_on ? ` · ${F.range(item.starts_on, item.ends_on)}` : ''}</div>
        </div>
        <div className="relative mt-8 flex items-end justify-between gap-4 text-xs text-white/50">
          <span>{tagline}{partner ? <><br />{t('certPartner')} {partner.name}</> : <><br />{programme}</>}</span>
          <Logo variant="emblem" color="neon" className="h-10 opacity-90" />
        </div>
      </div>
    </Modal>
  )
}

/* ───────────────────────── Training ───────────────────────── */

const FOCUS_T: Record<Focus, 'fTechnical' | 'fTactical' | 'fPhysical' | 'fGoalkeeping' | 'fGames' | 'fSetPieces' | 'fMental' | 'fRecovery'> = { technical: 'fTechnical', tactical: 'fTactical', physical: 'fPhysical', goalkeeping: 'fGoalkeeping', games: 'fGames', set_pieces: 'fSetPieces', mental: 'fMental', recovery: 'fRecovery' }
const KIND_T: Record<MatchKind, 'kInternal' | 'kFriendly' | 'kLeague' | 'kCup' | 'kTournament' | 'kTony'> = { internal: 'kInternal', friendly: 'kFriendly', league: 'kLeague', cup: 'kCup', tournament: 'kTournament', tony: 'kTony' }
const ROLE_T: Record<StaffRole, 'rHeadCoach' | 'rAssistant' | 'rGkCoach' | 'rFitness' | 'rPhysio' | 'rManager' | 'rVolunteer' | 'rOther'> = { head_coach: 'rHeadCoach', assistant: 'rAssistant', gk_coach: 'rGkCoach', fitness: 'rFitness', physio: 'rPhysio', manager: 'rManager', volunteer: 'rVolunteer', other: 'rOther' }

function TrainingPanel({ onEdit }: { onEdit: (s: Session) => void }) {
  const F = useFmt()
  const { t } = useT()
  const { sessions, squad, preview, reload } = useCoach()
  const active = squad.filter(p => p.active ?? p.squad_status === 'active').length
  const [del, setDel] = useState<string | null>(null)
  async function remove(id: string) { await supabase.rpc('coach_delete_session', { p_id: id }); setDel(null); await reload() }
  const topicLabel = (s: Session) => (s.focus?.length ? s.focus.map(f => (FOCUS_T[f] ? t(FOCUS_T[f]) : f)).join(' · ') : s.topic ?? '')
  if (sessions.length === 0) return <Card><Empty icon={<CalendarCheck size={20} />} title={t('noSessions')}>{t('noSessionsHint')}</Empty></Card>
  return (
    <Card className="divide-y divide-line" data-tour="sessions">
      {sessions.map(s => (
        <div key={s.id} className="flex items-center gap-3 px-4 py-3">
          <div className="w-12 shrink-0 text-center"><div className="font-display text-xl font-semibold leading-none">{new Date(s.held_on + 'T00:00:00').getDate()}</div><div className="text-[10px] font-semibold uppercase text-muted">{F.month(s.held_on)}</div></div>
          <button className="min-w-0 flex-1 text-left" onClick={() => !preview && onEdit(s)} disabled={preview}>
            <div className="flex items-center gap-1.5"><span className="truncate font-semibold">{topicLabel(s) || t('training')}{s.duration_min ? <span className="font-normal text-muted"> · {s.duration_min} {t('minutesShort')}</span> : ''}{s.intensity === 'hard' ? <span className="font-normal text-danger"> · {t('intHard')}</span> : s.intensity === 'light' ? <span className="font-normal text-muted"> · {t('intLight')}</span> : ''}</span>{s.pending && <PendingDot />}</div>
            <div className="text-sm text-muted">{s.present}/{active} {t('present')}{s.notes ? ` · ${s.notes}` : ''}</div>
          </button>
          <div className="h-1.5 w-16 shrink-0 overflow-hidden rounded-full bg-black/8"><div className="h-full bg-grass" style={{ width: `${active ? Math.min(100, Math.round((s.present / active) * 100)) : 0}%` }} /></div>
          {!preview && (del === s.id
            ? <Button size="sm" variant="danger" onClick={() => remove(s.id)}>{t('deleteSession')}</Button>
            : <button onClick={() => setDel(s.id)} className="rounded p-1.5 text-faint hover:text-danger" aria-label={t('deleteSession')}><Trash2 size={14} /></button>)}
        </div>
      ))}
    </Card>
  )
}

function SessionForm({ session, onClose }: { session: Session | null; onClose: () => void }) {
  const { t } = useT()
  const serr = useServerError()
  const { squad, reload } = useCoach()
  const active = squad.filter(p => p.squad_status === 'active')
  const today = kigaliToday()
  const [f, setF] = useState({ held_on: session?.held_on ?? today, topic: session?.topic ?? '', duration_min: session?.duration_min ? String(session.duration_min) : '90', notes: session?.notes ?? '', intensity: session?.intensity ?? 'normal' })
  const [focus, setFocus] = useState<Focus[]>(session?.focus ?? ['technical'])
  const toggleFocus = (x: Focus) => setFocus(fs => (fs.includes(x) ? fs.filter(y => y !== x) : [...fs, x]))
  const [present, setPresent] = useState<Set<string>>(new Set(session?.players ?? active.map(p => p.id)))
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const toggle = (id: string) => setPresent(s => { const n = new Set(s); if (n.has(id)) n.delete(id); else n.add(id); return n })
  async function save() {
    setBusy(true); setErr(null)
    if (!focus.length) { setBusy(false); return setErr(t('focusHint')) }
    const { error } = await supabase.rpc('coach_save_session', { p_id: session?.id ?? crypto.randomUUID(), p: { ...f, focus, topic: focus.map(x => t(FOCUS_T[x])).join(', '), players: [...present] } })
    setBusy(false)
    if (error) return setErr(serr(error))
    await reload(); onClose()
  }
  return (
    <Modal open onClose={onClose} title={session ? t('editSession') : t('logSession')}
      footer={<><Button variant="ghost" onClick={onClose}>{t('cancel')}</Button><Button variant="primary" loading={busy} onClick={save}>{t('save')}</Button></>}>
      <div className="space-y-4">
        {err && <Alert>{err}</Alert>}
        <div className="grid grid-cols-2 gap-3">
          <Field label={t('sessionDay')} required><Input type="date" max={today} value={f.held_on} onChange={e => setF({ ...f, held_on: e.target.value })} /></Field>
          <Field label={t('duration')}><Input inputMode="numeric" value={f.duration_min} onChange={e => setF({ ...f, duration_min: e.target.value.replace(/\D/g, '') })} /></Field>
        </div>
        <div>
          <div className="mb-1.5 flex items-baseline justify-between"><span className="text-[13px] font-semibold">{t('focus')}</span><span className="text-xs text-muted">{t('focusHint')}</span></div>
          <div className="flex flex-wrap gap-1.5" data-tour="focus">
            {FOCUS.map(k => <button key={k} type="button" onClick={() => toggleFocus(k)} aria-pressed={focus.includes(k)} className={cx('h-8 rounded-md border px-3 text-sm font-semibold', focus.includes(k) ? 'border-ink bg-ink text-neon' : 'border-line-2 bg-card text-muted hover:text-text')}>{t(FOCUS_T[k])}</button>)}
          </div>
        </div>
        <div>
          <div className="mb-1.5 text-[13px] font-semibold">{t('intensity')}</div>
          <div className="flex gap-1.5">
            {(['light', 'normal', 'hard'] as const).map(k => <button key={k} type="button" onClick={() => setF({ ...f, intensity: k })} aria-pressed={f.intensity === k} className={cx('h-8 rounded-md border px-3 text-sm font-semibold', f.intensity === k ? 'border-ink bg-ink text-neon' : 'border-line-2 bg-card text-muted hover:text-text')}>{t(k === 'light' ? 'intLight' : k === 'normal' ? 'intNormal' : 'intHard')}</button>)}
          </div>
        </div>
        <div>
          <div className="mb-1.5 flex items-center justify-between"><span className="text-[13px] font-semibold">{t('attendance')} · {present.size}/{active.length}</span>
            <button type="button" className="text-xs font-semibold text-royal" onClick={() => setPresent(present.size === active.length ? new Set() : new Set(active.map(p => p.id)))}>{present.size === active.length ? t('clear') : t('selectAll')}</button></div>
          <ul className="grid max-h-72 grid-cols-1 gap-1 overflow-y-auto sm:grid-cols-2">
            {active.map(p => (
              <li key={p.id}>
                <label className={cx('flex cursor-pointer items-center gap-2 rounded-lg border px-2 py-1.5 text-sm', present.has(p.id) ? 'border-ink bg-ink/5' : 'border-line')}>
                  <input type="checkbox" className="h-4 w-4 accent-royal" checked={present.has(p.id)} onChange={() => toggle(p.id)} />
                  <Avatar player={p} size={26} /><span className="truncate font-medium">{name(p)}</span>
                </label>
              </li>
            ))}
          </ul>
        </div>
        <Field label={`${t('notes')} (${t('optional')})`}><Textarea rows={2} value={f.notes} onChange={e => setF({ ...f, notes: e.target.value })} /></Field>
      </div>
    </Modal>
  )
}

/* ───────────────────────── Matches ───────────────────────── */

function MatchesPanel({ onEdit }: { onEdit: (m: Match) => void }) {
  const F = useFmt()
  const { t } = useT()
  const { matches, squad, reload, preview } = useCoach()
  const [del, setDel] = useState<string | null>(null)
  const byId = new Map(squad.map(p => [p.id, p]))
  async function remove(id: string) { await supabase.rpc('coach_delete_match', { p_id: id }); setDel(null); await reload() }
  if (matches.length === 0) return <Card><Empty icon={<Swords size={20} />} title={t('noMatches')}>{t('noMatchesHint')}</Empty></Card>
  const tone = (m: Match) => m.goals_for == null || m.goals_against == null ? 'bg-black/8 text-muted' : m.goals_for > m.goals_against ? 'bg-grass text-white' : m.goals_for < m.goals_against ? 'bg-danger-soft text-danger' : 'bg-platinum/40 text-text'
  return (
    <Card className="divide-y divide-line" data-tour="matches">
      {matches.map(m => {
        const scorers = m.players.filter(x => x.goals > 0).map(x => `${byId.get(x.player_id)?.first_name ?? '?'} ${x.goals > 1 ? `×${x.goals}` : ''}`.trim())
        return (
          <div key={m.id} className="flex items-center gap-3 px-4 py-3">
            <div className="w-12 shrink-0 text-center"><div className="font-display text-xl font-semibold leading-none">{new Date(m.played_on + 'T00:00:00').getDate()}</div><div className="text-[10px] font-semibold uppercase text-muted">{F.month(m.played_on)}</div></div>
            <button className="min-w-0 flex-1 text-left" onClick={() => !preview && onEdit(m)} disabled={preview}>
              <div className="flex flex-wrap items-center gap-x-1.5 gap-y-0.5"><span className="min-w-0 break-words font-semibold">{m.opponent || t(KIND_T[m.kind])}</span><Badge tone={m.kind === 'internal' ? 'neutral' : m.kind === 'friendly' ? 'info' : 'neon'}>{t(KIND_T[m.kind])}</Badge>{m.pending && <PendingDot />}</div>
              <div className="truncate text-sm text-muted">{[m.age_group, m.venue ? t(m.venue === 'home' ? 'vHome' : m.venue === 'away' ? 'vAway' : 'vNeutral') : null, `${m.players.length} ${t('players').toLowerCase()}`, scorers.length ? scorers.join(', ') : null].filter(Boolean).join(' · ')}</div>
            </button>
            <span className={cx('shrink-0 rounded-md px-2 py-1 font-display text-base font-semibold tabular-nums', tone(m))}>{m.goals_for ?? '–'}:{m.goals_against ?? '–'}</span>
            {!preview && (del === m.id
              ? <Button size="sm" variant="danger" onClick={() => remove(m.id)}>{t('deleteMatch')}</Button>
              : <button onClick={() => setDel(m.id)} className="rounded p-1.5 text-faint hover:text-danger" aria-label={t('deleteMatch')}><Trash2 size={14} /></button>)}
          </div>
        )
      })}
    </Card>
  )
}

function MatchForm({ match, onClose }: { match: Match | null; onClose: () => void }) {
  const { t } = useT()
  const serr = useServerError()
  const { squad, groups, reload } = useCoach()
  const active = squad.filter(p => p.squad_status === 'active')
  const today = kigaliToday()
  const [f, setF] = useState({ played_on: match?.played_on ?? today, kind: (match?.kind ?? 'friendly') as MatchKind, opponent: match?.opponent ?? '', venue: match?.venue ?? 'home', age_group: match?.age_group ?? '', goals_for: match?.goals_for != null ? String(match.goals_for) : '', goals_against: match?.goals_against != null ? String(match.goals_against) : '', notes: match?.notes ?? '' })
  const [played, setPlayed] = useState<Map<string, number>>(new Map((match?.players ?? []).map(x => [x.player_id, x.goals])))
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const toggle = (id: string) => setPlayed(m => { const n = new Map(m); if (n.has(id)) n.delete(id); else n.set(id, 0); return n })
  const goal = (id: string, d: number) => setPlayed(m => { const n = new Map(m); n.set(id, Math.max(0, (n.get(id) ?? 0) + d)); return n })
  const goalsSum = [...played.values()].reduce((a, b) => a + b, 0)
  async function save() {
    setBusy(true); setErr(null)
    const { error } = await supabase.rpc('coach_save_match', { p_id: match?.id ?? crypto.randomUUID(), p: { ...f, players: [...played].map(([player_id, goals]) => ({ player_id, goals })) } })
    setBusy(false)
    if (error) return setErr(serr(error))
    await reload(); onClose()
  }
  return (
    <Modal open onClose={onClose} title={match ? t('editMatch') : t('logMatch')}
      footer={<><Button variant="ghost" onClick={onClose}>{t('cancel')}</Button><Button variant="primary" loading={busy} onClick={save}>{t('save')}</Button></>}>
      <div className="space-y-4">
        {err && <Alert>{err}</Alert>}
        <div>
          <div className="mb-1.5 text-[13px] font-semibold">{t('matchKind')}</div>
          <div className="flex flex-wrap gap-1.5" data-tour="match-kind">
            {MATCH_KINDS.map(k => <button key={k} type="button" onClick={() => setF({ ...f, kind: k })} aria-pressed={f.kind === k} className={cx('h-8 rounded-md border px-3 text-sm font-semibold', f.kind === k ? 'border-ink bg-ink text-neon' : 'border-line-2 bg-card text-muted hover:text-text')}>{t(KIND_T[k])}</button>)}
          </div>
        </div>
        <div className="grid grid-cols-2 gap-3">
          <Field label={t('matchDay')} required><Input type="date" max={today} value={f.played_on} onChange={e => setF({ ...f, played_on: e.target.value })} /></Field>
          <Field label={t('ageGroupPlayed')}><Select value={f.age_group} onChange={e => setF({ ...f, age_group: e.target.value })}><option value="">—</option>{(groups.length ? groups.map(g => g.code) : ['U11', 'U13', 'U15', 'U17']).map(g => <option key={g} value={g}>{g}</option>)}</Select></Field>
          <Field label={t('opponent')}><Input value={f.opponent} onChange={e => setF({ ...f, opponent: e.target.value })} /></Field>
          <Field label={t('matchVenue')}><Select value={f.venue ?? 'home'} onChange={e => setF({ ...f, venue: e.target.value as 'home' | 'away' | 'neutral' })}><option value="home">{t('vHome')}</option><option value="away">{t('vAway')}</option><option value="neutral">{t('vNeutral')}</option></Select></Field>
        </div>
        <div>
          <div className="mb-1.5 text-[13px] font-semibold">{t('score')}</div>
          <div className="flex items-center gap-2">
            <Input inputMode="numeric" value={f.goals_for} placeholder={t('scoreUs')} onChange={e => setF({ ...f, goals_for: e.target.value.replace(/\D/g, '') })} className="w-20 text-center" />
            <span className="font-display text-xl font-semibold">:</span>
            <Input inputMode="numeric" value={f.goals_against} placeholder={t('scoreThem')} onChange={e => setF({ ...f, goals_against: e.target.value.replace(/\D/g, '') })} className="w-20 text-center" />
            {goalsSum > 0 && f.goals_for && goalsSum > Number(f.goals_for) && <span className="text-xs text-warn">{goalsSum} {t('goalsBy')} &gt; {f.goals_for}</span>}
          </div>
        </div>
        <div>
          <div className="mb-1.5 flex items-center justify-between"><span className="text-[13px] font-semibold">{t('whoPlayed')} · {played.size}/{active.length}</span>
            <button type="button" className="text-xs font-semibold text-royal" onClick={() => setPlayed(played.size === active.length ? new Map() : new Map(active.map(p => [p.id, played.get(p.id) ?? 0])))}>{played.size === active.length ? t('clear') : t('selectAll')}</button></div>
          <ul className="grid max-h-72 grid-cols-1 gap-1 overflow-y-auto sm:grid-cols-2">
            {active.map(p => (
              <li key={p.id}>
                <div className={cx('flex items-center gap-2 rounded-lg border px-2 py-1.5 text-sm', played.has(p.id) ? 'border-ink bg-ink/5' : 'border-line')}>
                  <input type="checkbox" className="h-4 w-4 accent-royal" checked={played.has(p.id)} onChange={() => toggle(p.id)} />
                  <Avatar player={p} size={26} /><span className="min-w-0 flex-1 truncate font-medium">{name(p)}</span>
                  {played.has(p.id) && (
                    <span className="flex items-center gap-1 text-xs">
                      <button type="button" onClick={() => goal(p.id, -1)} className="h-6 w-6 rounded border border-line-2 font-bold">−</button>
                      <span className="w-6 text-center font-semibold">{played.get(p.id) ?? 0}⚽</span>
                      <button type="button" onClick={() => goal(p.id, 1)} className="h-6 w-6 rounded border border-line-2 font-bold">+</button>
                    </span>
                  )}
                </div>
              </li>
            ))}
          </ul>
        </div>
        <Field label={`${t('notes')} (${t('optional')})`}><Textarea rows={2} value={f.notes} onChange={e => setF({ ...f, notes: e.target.value })} /></Field>
      </div>
    </Modal>
  )
}

/* ───────────────────────── Staff and equipment ───────────────────────── */

function StaffCard() {
  const { t } = useT()
  const { academy, reload, preview } = useCoach()
  const [editing, setEditing] = useState<StaffMember | 'new' | null>(null)
  const [del, setDel] = useState<string | null>(null)
  async function remove(id: string) { await supabase.rpc('coach_delete_staff', { p_id: id }); setDel(null); await reload() }
  const staff = academy?.staff ?? []
  return (
    <Card className="p-4" data-tour="academy-staff">
      <div className="flex items-start justify-between gap-3">
        <div><div className="flex items-center gap-1.5 font-semibold"><UsersRound size={16} />{t('staffTitle')}</div><p className="mt-0.5 text-sm text-muted">{t('staffHint')}</p></div>
        {!preview && <Button size="sm" variant="primary" onClick={() => setEditing('new')}><Plus size={14} />{t('addStaff')}</Button>}
      </div>
      {staff.length === 0 ? <p className="mt-3 text-sm text-faint">{t('noStaff')}</p> : (
        <ul className="mt-3 divide-y divide-line">
          {staff.map(m => (
            <li key={m.id} className={cx('flex items-center gap-3 py-2', !m.active && 'opacity-60')}>
              <span className="flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-ink font-display text-sm font-semibold uppercase text-neon">{m.name.trim().split(/\s+/).map(w => w[0]).slice(0, 2).join('')}</span>
              <span className="min-w-0 flex-1">
                <span className="flex items-center gap-1.5"><span className="truncate font-semibold">{m.name}</span>{m.pending && <PendingDot />}</span>
                <span className="block truncate text-sm text-muted">{t(ROLE_T[m.role])}{m.phone ? ` · ${m.phone}` : ''}{m.since_year ? ` · ${t('sinceYear')} ${m.since_year}` : ''}</span>
              </span>
              {!preview && (del === m.id
                ? <Button size="sm" variant="danger" onClick={() => remove(m.id)}>{t('remove')}</Button>
                : <><button onClick={() => setEditing(m)} className="rounded p-1.5 text-faint hover:text-text" aria-label={t('edit')}><Pencil size={14} /></button><button onClick={() => setDel(m.id)} className="rounded p-1.5 text-faint hover:text-danger" aria-label={t('remove')}><Trash2 size={14} /></button></>)}
            </li>
          ))}
        </ul>
      )}
      {editing && <StaffForm member={editing === 'new' ? null : editing} onClose={() => setEditing(null)} />}
    </Card>
  )
}

function StaffForm({ member, onClose }: { member: StaffMember | null; onClose: () => void }) {
  const { t } = useT()
  const serr = useServerError()
  const { reload } = useCoach()
  const [f, setF] = useState({ name: member?.name ?? '', role: (member?.role ?? 'assistant') as StaffRole, phone: member?.phone ?? '', since_year: member?.since_year ? String(member.since_year) : '', active: member?.active ?? true, notes: member?.notes ?? '' })
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  async function save() {
    if (!f.name.trim()) return setErr(t('staffTitle'))
    setBusy(true); setErr(null)
    const { error } = await supabase.rpc('coach_save_staff', { p_id: member?.id ?? crypto.randomUUID(), p: f })
    setBusy(false)
    if (error) return setErr(serr(error))
    await reload(); onClose()
  }
  return (
    <Modal open onClose={onClose} title={member ? t('editStaff') : t('addStaff')}
      footer={<><Button variant="ghost" onClick={onClose}>{t('cancel')}</Button><Button variant="primary" loading={busy} onClick={save}>{t('save')}</Button></>}>
      <div className="space-y-3">
        {err && <Alert>{err}</Alert>}
        <Field label={t('firstName') + ' / ' + t('lastName')} required><Input value={f.name} onChange={e => setF({ ...f, name: e.target.value })} /></Field>
        <div>
          <div className="mb-1.5 text-[13px] font-semibold">{t('role')}</div>
          <div className="flex flex-wrap gap-1.5">
            {STAFF_ROLES.map(r => <button key={r} type="button" onClick={() => setF({ ...f, role: r })} aria-pressed={f.role === r} className={cx('h-8 rounded-md border px-3 text-sm font-semibold', f.role === r ? 'border-ink bg-ink text-neon' : 'border-line-2 bg-card text-muted hover:text-text')}>{t(ROLE_T[r])}</button>)}
          </div>
        </div>
        <div className="grid grid-cols-2 gap-3">
          <Field label={t('phone')}><Input type="tel" value={f.phone} onChange={e => setF({ ...f, phone: e.target.value })} placeholder="07…" /></Field>
          <Field label={t('sinceYear')}><Input inputMode="numeric" value={f.since_year} onChange={e => setF({ ...f, since_year: e.target.value.replace(/\D/g, '').slice(0, 4) })} placeholder="2022" /></Field>
        </div>
        {member && <label className="flex items-center gap-2 text-sm"><input type="checkbox" className="h-4 w-4 accent-ink" checked={f.active} onChange={e => setF({ ...f, active: e.target.checked })} />{t('stillActive')}</label>}
        <Field label={`${t('notes')} (${t('optional')})`}><Textarea rows={2} value={f.notes} onChange={e => setF({ ...f, notes: e.target.value })} /></Field>
      </div>
    </Modal>
  )
}

function EqCounter({ value, onChange, disabled, cls, label }: { value: number; onChange: (v: number) => void; disabled: boolean; cls: string; label: string }) {
  return (
    <div className={cx('flex items-center rounded-md border', cls)}>
      <button type="button" disabled={disabled} onClick={() => onChange(value - 1)} className="h-8 w-7 text-base font-bold leading-none disabled:opacity-40" aria-label="−">−</button>
      <input inputMode="numeric" disabled={disabled} value={value} onChange={e => onChange(parseInt(e.target.value.replace(/\D/g, ''), 10) || 0)} onFocus={e => e.target.select()}
        className="h-8 w-9 bg-transparent text-center text-sm font-semibold outline-none" aria-label={label} />
      <button type="button" disabled={disabled} onClick={() => onChange(value + 1)} className="h-8 w-7 text-base font-bold leading-none disabled:opacity-40" aria-label="+">+</button>
    </div>
  )
}

function EquipmentCard() {
  const F = useFmt()
  const { t, lang } = useT()
  const serr = useServerError()
  const { academy, reload, preview } = useCoach()
  const base = useMemo(() => academy?.equipment ?? [], [academy])
  const [rows, setRows] = useState<Equipment[]>(base)
  const [removed, setRemoved] = useState<string[]>([])
  const [dirty, setDirty] = useState(false)
  const [picking, setPicking] = useState(false)
  const [busy, setBusy] = useState(false)
  const [msg, setMsg] = useState<{ tone: 'good' | 'bad'; text: string } | null>(null)
  useEffect(() => { if (dirty) return; setRows(base); setRemoved([]) }, [base, dirty])
  const L = lang === 'rw' ? 'rw' : 'en'
  const set = (item: string, k: 'good' | 'worn' | 'needed', v: number) => { setRows(rs => rs.map(r => (r.item === item ? { ...r, [k]: Math.max(0, Math.min(999, v)) } : r))); setDirty(true) }
  const add = (codes: { code: string; label?: string }[]) => {
    setRows(rs => [...rs, ...codes.filter(c => !rs.some(r => r.item === c.code)).map(c => ({ item: c.code, label: c.label ?? null, good: 1, worn: 0, needed: 0, quantity: 1, condition: 'good' as const, notes: null, updated_at: null }))])
    setRemoved(x => x.filter(c => !codes.some(d => d.code === c))); setDirty(true); setPicking(false)
  }
  const remove = (item: string) => { setRows(rs => rs.filter(r => r.item !== item)); if (base.some(r => r.item === item)) setRemoved(x => [...x, item]); setDirty(true) }
  async function save() {
    setBusy(true); setMsg(null)
    const payload = [...rows.map(r => ({ item: r.item, label: r.label, good: r.good, worn: r.worn, needed: r.needed, notes: r.notes })), ...removed.map(item => ({ item, remove: true }))]
    const { error } = await supabase.rpc('coach_save_equipment', { p: payload })
    setBusy(false)
    if (error) return setMsg({ tone: 'bad', text: serr(error) })
    setDirty(false); await reload(); setMsg({ tone: 'good', text: t('done') })
  }
  const have = rows.reduce((a, r) => a + r.good + r.worn, 0), need = rows.reduce((a, r) => a + r.needed, 0)
  return (
    <Card className="p-4" data-tour="academy-equipment">
      <div className="flex items-start justify-between gap-3">
        <div><div className="flex items-center gap-1.5 font-semibold"><Package size={16} />{t('equipmentTitle')}</div><p className="mt-0.5 text-sm text-muted">{t('equipmentHint')}</p>
          <p className="mt-0.5 text-xs text-faint">{academy?.equipment_updated_at ? `${t('lastCounted')}: ${F.date(academy.equipment_updated_at.slice(0, 10), false)} · ` : ''}{have} {t('eqHave')}{need > 0 ? ` · ${need} ${t('eqNeeded')}` : ''}</p></div>
        {!preview && <div className="flex shrink-0 flex-col gap-1.5 sm:flex-row"><Button size="sm" onClick={() => setPicking(true)}><Plus size={14} />{t('addEquipment')}</Button><Button size="sm" variant="primary" loading={busy} disabled={!dirty} onClick={save}>{t('saveEquipment')}</Button></div>}
      </div>
      {msg && <div className="mt-2"><Alert tone={msg.tone}>{msg.text}</Alert></div>}
      {rows.length === 0 ? <p className="mt-3 text-sm text-faint">{t('noEquipment')}</p> : (<>
        <div className="mt-3 grid grid-cols-[1fr_auto_auto_auto_auto] items-center gap-x-2 text-[10px] font-semibold uppercase tracking-wide text-muted">
          <span /><span className="w-[92px] text-center text-grass">{t('cGood')}</span><span className="w-[92px] text-center text-warn">{t('cWorn')}</span><span className="w-[92px] text-center text-royal">{t('cNeeded')}</span><span className="w-6" />
        </div>
        <ul className="divide-y divide-line">
          {rows.map(r => (
            <li key={r.item} className="grid grid-cols-[1fr_auto_auto_auto_auto] items-center gap-x-2 py-1.5 text-sm">
              <span className="min-w-0 truncate font-medium">{equipmentName(r.item, L, r.label)}{isCustom(r.item) && <span className="ml-1 text-[10px] text-faint">✎</span>}{r.good + r.worn > 0 && <span className="ml-1 text-xs text-muted">· {r.good + r.worn}</span>}</span>
              <EqCounter value={r.good} onChange={v => set(r.item, 'good', v)} disabled={preview} cls={r.good > 0 ? 'border-grass/50 bg-good-soft/40' : 'border-line-2'} label={t('cGood')} />
              <EqCounter value={r.worn} onChange={v => set(r.item, 'worn', v)} disabled={preview} cls={r.worn > 0 ? 'border-warn/50 bg-warn-soft/40' : 'border-line-2'} label={t('cWorn')} />
              <EqCounter value={r.needed} onChange={v => set(r.item, 'needed', v)} disabled={preview} cls={r.needed > 0 ? 'border-royal/50 bg-royal-soft/40' : 'border-line-2'} label={t('cNeeded')} />
              {!preview ? <button type="button" onClick={() => remove(r.item)} className="rounded p-1 text-faint hover:text-danger" aria-label={t('remove')}><Trash2 size={13} /></button> : <span className="w-6" />}
            </li>
          ))}
        </ul>
      </>)}
      {picking && <EquipmentPicker have={rows.map(r => r.item)} onAdd={add} onClose={() => setPicking(false)} />}
    </Card>
  )
}

function EquipmentPicker({ have, onAdd, onClose }: { have: string[]; onAdd: (codes: { code: string; label?: string }[]) => void; onClose: () => void }) {
  const { t, lang } = useT()
  const L = lang === 'rw' ? 'rw' : 'en'
  const [q, setQ] = useState('')
  const [picked, setPicked] = useState<Set<string>>(new Set())
  const [custom, setCustom] = useState('')
  const toggle = (c: string) => setPicked(s => { const n = new Set(s); if (n.has(c)) n.delete(c); else n.add(c); return n })
  const needle = q.trim().toLowerCase()
  const groups = EQUIPMENT_GROUPS.map(g => ({ ...g, items: g.items.filter(i => !needle || i.en.toLowerCase().includes(needle) || i.rw.toLowerCase().includes(needle)) })).filter(g => g.items.length)
  const done = () => {
    const list: { code: string; label?: string }[] = [...picked].map(code => ({ code }))
    if (custom.trim()) list.push({ code: customCode(custom), label: custom.trim() })
    if (list.length) onAdd(list); else onClose()
  }
  return (
    <Modal open onClose={onClose} title={t('addEquipment')}
      footer={<><Button variant="ghost" onClick={onClose}>{t('cancel')}</Button><Button variant="primary" disabled={!picked.size && !custom.trim()} onClick={done}>{t('addSelected')}{picked.size + (custom.trim() ? 1 : 0) > 0 ? ` (${picked.size + (custom.trim() ? 1 : 0)})` : ''}</Button></>}>
      <SearchInput value={q} onChange={setQ} placeholder={t('searchEquipment')} className="mb-3" />
      <div className="max-h-[55vh] space-y-3 overflow-y-auto pr-1">
        {groups.map(g => (
          <div key={g.code}>
            <div className="label-caps mb-1.5 text-muted">{L === 'rw' ? g.rw : g.en}</div>
            <div className="flex flex-wrap gap-1.5">
              {g.items.map(i => { const on = picked.has(i.code), has = have.includes(i.code); return (
                <button key={i.code} type="button" disabled={has} onClick={() => toggle(i.code)} aria-pressed={on}
                  className={cx('h-8 rounded-md border px-3 text-sm font-semibold', has ? 'border-line bg-paper text-faint line-through' : on ? 'border-ink bg-ink text-neon' : 'border-line-2 bg-card text-muted hover:text-text')}>{L === 'rw' ? i.rw : i.en}</button>
              ) })}
            </div>
          </div>
        ))}
        {!groups.length && <p className="text-sm text-faint">{t('noEquipmentMatch')}</p>}
      </div>
      <div className="mt-3 border-t border-line pt-3">
        <Field label={t('somethingElse')} hint={t('somethingElseHint')}><Input value={custom} onChange={e => setCustom(e.target.value)} maxLength={60} placeholder={t('somethingElsePh')} /></Field>
      </div>
    </Modal>
  )
}

/* ───────────────────────── Academy ───────────────────────── *//* ───────────────────────── Academy ───────────────────────── */

const DAYS: [string, 'mon' | 'tue' | 'wed' | 'thu' | 'fri' | 'sat' | 'sun'][] = [['Mon', 'mon'], ['Tue', 'tue'], ['Wed', 'wed'], ['Thu', 'thu'], ['Fri', 'fri'], ['Sat', 'sat'], ['Sun', 'sun']]

export function ProgrammeStatusCard({ academy, compact }: { academy: MyAcademy; compact?: boolean }) {
  const { t } = useT()
  const s = academy.programme_status
  const tone = s === 'official' ? 'good' : s === 'partner' ? 'info' : s === 'observed' ? 'neon' : 'neutral'
  return (
    <Card className={cx('p-4', !compact && 'border-ink bg-ink text-white')} data-tour="programme-status">
      <div className={cx('label-caps text-[11px]', compact ? 'text-muted' : 'text-neon')}>{t('programmeStatus')}</div>
      <div className="mt-1.5 flex items-center gap-2"><Badge tone={tone}>{t(`st_${s}` as 'st_registered')}</Badge></div>
      <p className={cx('mt-2 text-sm', compact ? 'text-muted' : 'text-white/75')}>{t(`st_${s}_hint` as 'st_registered_hint')}</p>
    </Card>
  )
}

const academyForm = (a: MyAcademy | null) => ({ contact_name: a?.contact_name ?? '', contact_phone: a?.contact_phone ?? '', venue: a?.venue ?? '', training_days: a?.training_days ?? [], training_time: a?.training_time ?? '', players_count: a?.players_count != null ? String(a.players_count) : '', age_groups: a?.age_groups ?? [], photo_path: a?.photo_path ?? '' })

function AcademyPanel() {
  const { t } = useT()
  const serr = useServerError()
  const { academy, groups, reload, preview, photoUrl } = useCoach()
  const [f, setF] = useState(() => academyForm(academy))
  const [touched, setTouched] = useState(false)
  const [seen, setSeen] = useState(academy)
  const [localPhoto, setLocalPhoto] = useState<string | null>(null)
  const [pendingFile, setPendingFile] = useState<File | null>(null)
  const [busy, setBusy] = useState(false)
  const [msg, setMsg] = useState<{ tone: 'good' | 'bad'; text: string } | null>(null)
  if (academy !== seen) { setSeen(academy); if (!touched && !pendingFile) setF(academyForm(academy)) }
  if (!academy) return null
  const edit = (p: Partial<typeof f>) => { setF(s => ({ ...s, ...p })); setTouched(true) }
  const toggle = (k: 'training_days' | 'age_groups', v: string) => edit({ [k]: f[k].includes(v) ? f[k].filter(x => x !== v) : [...f[k], v] })
  async function save() {
    setBusy(true); setMsg(null)
    try {
      let photo_path = f.photo_path
      if (pendingFile) photo_path = await uploadPhoto(academy!.id, pendingFile, 'academy', academy!.id)
      const { error } = await supabase.rpc('coach_save_academy', { p: { ...f, photo_path } })
      if (error) throw error
      setPendingFile(null); setTouched(false); await reload(); setMsg({ tone: 'good', text: t('done') })
    } catch (e) { setMsg({ tone: 'bad', text: serr(e) }) }
    setBusy(false)
  }
  return (
    <div className="space-y-4">
      <ProgrammeStatusCard academy={academy} />
      <Card className="p-4" data-tour="academy-profile">
        <div className="flex items-start justify-between gap-3">
          <div><div className="font-semibold">{t('academyProfile')}</div><p className="mt-0.5 text-sm text-muted">{t('academyProfileHint')}</p></div>
          {!preview && <Button variant="primary" size="sm" loading={busy} onClick={save}>{t('save')}</Button>}
        </div>
        <div className="mt-2 flex items-center gap-1.5 text-sm text-muted"><MapPin size={14} /> {academy.name}{academy.district ? ` · ${academy.district}` : ''}{academy.region ? ` · ${academy.region}` : ''}</div>
        <div className="mt-4 space-y-4">
          <PhotoPicker round={false} url={localPhoto ?? photoUrl(f.photo_path || null)} label={t('teamPhoto')} busy={busy}
            onFile={file => { setPendingFile(file); setLocalPhoto(URL.createObjectURL(file)) }} onClear={() => { setPendingFile(null); setLocalPhoto(null); edit({ photo_path: '' }) }} />
          <Field label={t('venue')}><Input value={f.venue} onChange={e => edit({ venue: e.target.value })} disabled={preview} /></Field>
          <div>
            <div className="mb-1.5 text-[13px] font-semibold">{t('trainingDays')}</div>
            <div className="flex flex-wrap gap-1.5">{DAYS.map(([k, l]) => <button key={k} type="button" disabled={preview} onClick={() => toggle('training_days', k)} aria-pressed={f.training_days.includes(k)} className={cx('h-9 w-12 rounded-md border text-sm font-semibold', f.training_days.includes(k) ? 'border-ink bg-ink text-neon' : 'border-line-2 bg-card text-muted hover:text-text')}>{t(l)}</button>)}</div>
          </div>
          <div className="grid grid-cols-2 gap-3">
            <Field label={t('trainingTime')}><Input value={f.training_time} onChange={e => edit({ training_time: e.target.value })} placeholder="16:00" disabled={preview} /></Field>
            <Field label={t('playersCount')}><Input inputMode="numeric" value={f.players_count} onChange={e => edit({ players_count: e.target.value.replace(/\D/g, '') })} disabled={preview} /></Field>
          </div>
          <div>
            <div className="mb-1.5 text-[13px] font-semibold">{t('ageGroupsLabel')}</div>
            <div className="flex flex-wrap gap-1.5">{(groups.length ? groups.map(g => g.code) : ['U11', 'U13', 'U15', 'U17']).map(g => <button key={g} type="button" disabled={preview} onClick={() => toggle('age_groups', g)} aria-pressed={f.age_groups.includes(g)} className={cx('h-9 rounded-md border px-3 text-sm font-semibold', f.age_groups.includes(g) ? 'border-ink bg-ink text-neon' : 'border-line-2 bg-card text-muted hover:text-text')}>{g}</button>)}</div>
          </div>
          <Field label={t('contactPhone')}><Input type="tel" value={f.contact_phone} onChange={e => edit({ contact_phone: e.target.value })} placeholder="07…" disabled={preview} /></Field>
          {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}
        </div>
      </Card>
      <StaffCard />
      <EquipmentCard />
    </div>
  )
}
