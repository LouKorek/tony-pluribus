import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import { createPortal } from 'react-dom'
import { supabase, errMsg } from './supabase'
import { useLatest } from './latest'
import { Button, cx } from '../components/ui'

export type EditEntity = 'attendance' | 'team_day' | 'team_player' | 'measurement' | 'match' | 'match_player' | 'evaluation'
export type EditValue = Record<string, unknown>
/** One value a person changed on a team screen that differs from the sheet right now. */
export interface ManualEdit {
  id: string; team_id: string | null; entity: EditEntity; key: Record<string, string | number | null>
  /** what the person set; null: the person removed the row here */
  value: EditValue | null
  fields: string[] | null
  /** what the sheet says; null: the sheet has no such row (added here) */
  file_value: EditValue | null
  edited_by: string | null; edited_at: string
}
type KeyPart = Record<string, string | number | null | undefined>

const PAGE = 1000
const MAX_ROWS = 20000
type Page = (from: number) => PromiseLike<{ data: unknown; error: unknown }>
/** Reads a scope page by page: a team that is run from these screens can hold more edits than one request returns. */
async function readAll(page: Page, from = 0): Promise<ManualEdit[]> {
  const { data, error } = await page(from)
  const got = error ? [] : (data as ManualEdit[] | null) ?? [] // the marks are a hint: the screen works without them
  if (got.length < PAGE || from + PAGE >= MAX_ROWS) return got
  return [...got, ...await readAll(page, from + PAGE)]
}
const str = (v: unknown) => String(v ?? '')
const sig = (names: string[], o: Record<string, unknown>) => names.map(n => str(o[n])).join('|')

/**
 * The values of a team (and, with `seasonId`, the evaluations of a season) that differ from the sheet.
 * `find` matches on the key fields you pass, compared as text; `list` gives every edit of one kind.
 */
export function useManualEdits(teamId: string | undefined, opts?: { seasonId?: string }) {
  const seasonId = opts?.seasonId
  const [rows, setRows] = useState<ManualEdit[]>([])
  const latest = useLatest()
  const reload = useCallback(async () => {
    if (!teamId && !seasonId) { latest(); setRows([]); return }
    const live = latest()
    const scopes: Page[] = [
      ...(teamId ? [(from: number) => supabase.from('manual_edits').select('*').eq('team_id', teamId).order('id').range(from, from + PAGE - 1)] : []),
      ...(seasonId ? [(from: number) => supabase.from('manual_edits').select('*').eq('entity', 'evaluation').eq('key->>season', seasonId).order('id').range(from, from + PAGE - 1)] : []),
    ]
    const lists = await Promise.all(scopes.map(s => readAll(s)))
    if (!live()) return
    setRows([...new Map(lists.flat().map(r => [r.id, r] as const)).values()]) // an evaluation can be in both scopes
  }, [teamId, seasonId, latest])
  useEffect(() => { setRows([]); reload() }, [reload])

  return useMemo(() => {
    const by = rows.reduce((m, r) => { const l = m.get(r.entity); if (l) l.push(r); else m.set(r.entity, [r]); return m }, new Map<EditEntity, ManualEdit[]>())
    // one lookup table per set of key fields asked for, built the first time it is needed
    const index = new Map<string, Map<string, ManualEdit>>()
    const none: ManualEdit[] = []
    const list = (entity: EditEntity) => by.get(entity) ?? none
    const find = (entity: EditEntity, keyPart: KeyPart): ManualEdit | undefined => {
      const all = by.get(entity)
      if (!all) return undefined
      const names = Object.keys(keyPart).sort()
      const ik = `${entity}|${names.join(',')}`
      const m = index.get(ik) ?? new Map(all.map(r => [sig(names, r.key), r] as const))
      index.set(ik, m)
      return m.get(sig(names, keyPart))
    }
    return { find, list, reload }
  }, [rows, reload])
}

/** The fields the person changed that differ from the sheet. Empty when the row was added or removed as a whole. */
export function changedFields(e: ManualEdit): string[] {
  const { value, file_value } = e
  if (!value || !file_value) return []
  return (e.fields ?? Object.keys({ ...file_value, ...value })).filter(f => str(value[f]) !== str(file_value[f]))
}

/** "Changed here. The sheet says 60." / "Added here. Not in the sheet." / "Removed here. The sheet says 60." */
export function editSentence(e: ManualEdit, describe: (v: EditValue) => string) {
  if (!e.file_value) return 'Added here. Not in the sheet.'
  return `${e.value ? 'Changed' : 'Removed'} here. The sheet says ${describe(e.file_value)}.`
}

/** Drops the edit and brings back what the sheet says. Returns the error text, or null when it worked. */
export async function revertEdit(id: string): Promise<string | null> {
  const { error } = await supabase.rpc('manual_edit_revert', { p_id: id })
  return error ? errMsg(error) : null
}

export function RevertButton({ edit, onReverted, label = "Use the sheet's value" }: { edit: ManualEdit; onReverted: () => void; label?: string }) {
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  async function run() {
    setBusy(true); setErr(null)
    const e = await revertEdit(edit.id)
    setBusy(false)
    if (e) return setErr(e)
    onReverted()
  }
  return (
    <div className="mt-2">
      <Button size="sm" loading={busy} onClick={run}>{label}</Button>
      {err && <p role="alert" className="mt-1.5 font-medium text-danger">{err}</p>}
    </div>
  )
}

// the panel that opens from the dot: its width, the room it needs below the dot, and its distance from the dot and the window edge
const PANEL_W = 248
const PANEL_ROOM = 190
const PANEL_GAP = 4
const PANEL_EDGE = 8

/** Where the dot sits. All but `inline` are taken out of the flow, so the cell keeps its size. */
const PLACE = {
  corner: 'absolute right-0 top-0',                     // top corner of a `relative` cell
  after: 'absolute left-full -top-1',                   // just after a `relative` value, like a superscript
  gutter: 'absolute left-0 top-1/2 -translate-y-1/2',   // left padding of a `relative` cell: marks the row
  inline: 'relative shrink-0',                          // a flex item after the text
}
export type DotPlace = keyof typeof PLACE

/**
 * The quiet dot on a value that differs from the sheet. The sentence is its tooltip; when the user may edit,
 * a click opens a small panel (your `children`) anchored to the dot. Escape or a click outside closes it.
 */
export function EditDot({ title, canEdit, place = 'corner', children }: { title: string; canEdit: boolean; place?: DotPlace; children: (close: () => void) => ReactNode }) {
  const [pos, setPos] = useState<{ left: number; top?: number; bottom?: number } | null>(null)
  const btn = useRef<HTMLButtonElement>(null)
  const pop = useRef<HTMLDivElement>(null)
  const close = useCallback(() => setPos(null), [])
  useEffect(() => {
    if (!pos) return
    pop.current?.focus({ preventScroll: true })
    const inside = (t: EventTarget | null) => t instanceof Node && (!!pop.current?.contains(t) || !!btn.current?.contains(t))
    const down = (e: MouseEvent) => { if (!inside(e.target)) close() }
    const key = (e: KeyboardEvent) => { if (e.key === 'Escape') { close(); btn.current?.focus() } }
    const moved = (e: Event) => { if (!inside(e.target)) close() } // the panel is fixed: it would stay behind when the table scrolls
    document.addEventListener('mousedown', down); document.addEventListener('keydown', key)
    window.addEventListener('scroll', moved, true); window.addEventListener('resize', close)
    return () => {
      document.removeEventListener('mousedown', down); document.removeEventListener('keydown', key)
      window.removeEventListener('scroll', moved, true); window.removeEventListener('resize', close)
    }
  }, [pos, close])

  const dot = <span aria-hidden="true" className="block h-1.5 w-1.5 rounded-full bg-royal ring-1 ring-card" />
  if (!canEdit) return <span role="img" aria-label={title} title={title} className={cx(PLACE[place], 'p-1 opacity-70')}>{dot}</span>
  const toggle = () => {
    if (pos || !btn.current) return close()
    const r = btn.current.getBoundingClientRect()
    const left = Math.max(PANEL_EDGE, Math.min(r.left - PANEL_EDGE, window.innerWidth - PANEL_W - PANEL_EDGE))
    setPos(r.bottom + PANEL_ROOM > window.innerHeight ? { left, bottom: window.innerHeight - r.top + PANEL_GAP } : { left, top: r.bottom + PANEL_GAP })
  }
  return (
    <>
      <button ref={btn} type="button" title={title} aria-label={title} aria-haspopup="dialog" aria-expanded={!!pos}
        onClick={e => { e.stopPropagation(); toggle() }}
        className={cx(PLACE[place], 'cursor-pointer rounded-full p-1 opacity-70 transition-opacity hover:opacity-100 focus-visible:opacity-100', pos && 'opacity-100')}>{dot}</button>
      {pos && createPortal(
        <div ref={pop} role="dialog" aria-label="What the sheet says" tabIndex={-1} onClick={e => e.stopPropagation()} style={{ ...pos, width: PANEL_W }}
          className="scroll-thin fixed z-50 max-h-[60vh] overflow-y-auto rounded-xl border border-line bg-card p-3 text-left text-xs text-text shadow-2xl focus:outline-none">
          {children(close)}
        </div>, document.body)}
    </>
  )
}

/**
 * Marks one value that differs from the sheet: a dot with the sentence as tooltip and, for people who may edit,
 * a panel with "Use the sheet's value". `describe` turns the sheet's value into short text ("60", "3–1", "position GK").
 * `note` adds one line to the panel, for example when the button puts back more than the value the dot sits on.
 */
export function EditedMark({ edit, describe, onReverted, canEdit, place, note }: {
  edit: ManualEdit; describe: (v: EditValue) => string; onReverted: () => void; canEdit: boolean; place?: DotPlace; note?: string
}) {
  const text = editSentence(edit, describe)
  const more = note ?? (edit.file_value ? null : 'The sheet has none, so the button removes it here.')
  return (
    <EditDot title={text} canEdit={canEdit} place={place}>{close => (<>
      <p>{text}</p>
      {more && <p className="mt-1 text-muted">{more}</p>}
      <RevertButton edit={edit} onReverted={() => { close(); onReverted() }} />
    </>)}</EditDot>
  )
}

/**
 * One quiet line under a table for rows removed here that the sheet still has, each with "Put back".
 * Putting back restores the whole row as it was, with what hung under it (scorers, attendance).
 */
export function RemovedLine({ items, canEdit, onReverted }: { items: { edit: ManualEdit; label: string }[]; canEdit: boolean; onReverted: () => void }) {
  const [busy, setBusy] = useState<string | null>(null)
  const [err, setErr] = useState<string | null>(null)
  if (!items.length) return null
  async function putBack(e: ManualEdit) {
    setBusy(e.id); setErr(null)
    const m = await revertEdit(e.id)
    setBusy(null)
    if (m) return setErr(m)
    onReverted()
  }
  return (
    <p className="mt-2 text-xs text-muted">
      Removed here, still in the sheet:{' '}
      {items.map(({ edit, label }, i) => (
        <span key={edit.id}>{i > 0 && ', '}{label}
          {canEdit && <> <button type="button" disabled={busy === edit.id} onClick={() => putBack(edit)} className="font-semibold text-royal hover:underline disabled:opacity-50">Put back</button></>}
        </span>
      ))}
      {err && <span role="alert" className="ml-2 font-medium text-danger">{err}</span>}
    </p>
  )
}
