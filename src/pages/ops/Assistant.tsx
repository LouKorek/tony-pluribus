import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type FormEvent, type ReactNode } from 'react'
import { Link } from 'react-router-dom'
import { ArrowDown, ArrowUp, Bot, Check, Copy, FileSpreadsheet, History, Plus, Printer, Send, Share2, Sparkles, Square, Trash2 } from 'lucide-react'
import { supabase, SUPABASE_KEY, SUPABASE_URL } from '../../lib/supabase'
import { useAuth, isAdmin } from '../../lib/auth'
import { Alert, Button, Card, Modal, PHONE, Stat, TOUCH, cx, scrollX, useMedia } from '../../components/ui'
import { PlayerDrawer } from '../scouting/Players'
import { AiUse } from './AiUse'
import { downloadExcel, openPrint, type ExportBrand } from '../insights/export'
import type { ReportData } from '../insights/reports'
import { INLINE, LINK, answerChat, answerHtml, blockChat, blockHtml, canSharePicture, chartPicture, copyBoth, copyPicture, fmt, partsOf, pictureBlob, sharePicture, type Block, type ChartBlock, type FiguresBlock, type TableBlock } from './assistantCopy'

interface Usage { queries: number; seconds: number; model: string }
interface Msg { role: 'user' | 'assistant'; content: string; blocks?: Block[]; followups?: string[]; usage?: Usage }
interface Thread { id: string; title: string; updated_at: string }
interface Sent { status?: string; table?: Omit<TableBlock, 'type'>; chart?: Omit<ChartBlock, 'type'>; figures?: Omit<FiguresBlock, 'type'>; answer?: string; followups?: string[]; error?: string; usage?: Usage }

const STARTERS: { group: string; items: string[] }[] = [
  { group: 'Keep me ahead', items: ['Brief me: what needs my attention this week, in order of importance?', 'Find contradictions and gaps in the squad players\' profiles.', 'Which contracts and agreements end in the next six months?'] },
  { group: 'Reports', items: ['Attendance report for every squad this season, as a table I can download.', 'How many of this season\'s scouted players are new and how many came back, by province?', 'Top scorers and most minutes across all squads this season, with a chart.'] },
  { group: 'Understand', items: ['Why does the Potential pool show fewer players at the province final than the Finals page?', 'Which academies sent the most players to the finals over the last two seasons?', 'Who is with the national team, and what did they miss here?'] },
  { group: 'How do I…', items: ['How do I add the players selected at the national final to a squad?', 'How do I record a national team call-up?', 'How do I give a coach access to the portal?'] },
]
const ROWS_SHOWN = 25
const ROWS_KEPT = 300        // rows of a table kept with the conversation; the full table is built again on request
const TITLE_CHARS = 70
const SERIES_COLORS = ['var(--color-ink, #000)', 'var(--color-royal, #004179)', 'var(--color-good, #006144)', 'var(--color-warn, #b45309)']
const CHART = { width: 640, narrow: 300, labelRoom: 36, flatRoom: 56, valueRoom: 18, height: 240, left: 44, bottom: 46, top: 20, right: 8, ticks: 4, labelChars: 12, barGap: 0.25, barMax: 64, flatUpTo: 8, charWidth: 6, valuesUpTo: 16 }
const TICK_STEPS = [1, 2, 2.5, 5, 10]  // an axis ends on a round number: 97 becomes 100, in steps of 25
const RANK = { row: 26, label: 250, labelShare: 0.44, charWidth: 6.6, value: 64, pad: 8, bar: 16 }  // a ranking: one horizontal bar a row, its full label beside it
const COPIED_MS = 1800

/** What the server needs of an earlier answer: its words, and which tables it showed. */
const forServer = (m: Msg) => ({ role: m.role, content: m.content + (m.blocks?.length ? '\n' + m.blocks.map(b => `[shown to the person: ${b.type} "${b.title ?? ''}"${b.type === 'table' ? `, ${b.rows.length + (b.cut ?? 0)} rows, columns: ${b.columns.map(c => c.label).join(', ')}` : ''}]`).join('\n') : '') })

// ───────── text ─────────
function Rich({ text, onPlayer }: { text: string; onPlayer: (id: string) => void }) {
  const inline = (s: string): ReactNode[] => s.split(INLINE).map((p, i) => {
    if (p.startsWith('**')) return <b key={i}>{p.slice(2, -2)}</b>
    if (p.startsWith('`')) return <code key={i} className="rounded bg-black/10 px-1 text-[0.9em]">{p.slice(1, -1)}</code>
    const m = LINK.exec(p)
    if (!m) return p
    const [, label, to] = m
    if (to.startsWith('player:')) return <button key={i} onClick={() => onPlayer(to.slice('player:'.length))} className="font-semibold text-royal underline decoration-royal/30 underline-offset-2 hover:decoration-royal">{label}</button>
    if (to.startsWith('/')) return <Link key={i} to={to} className="font-semibold text-royal underline decoration-royal/30 underline-offset-2 hover:decoration-royal">{label}</Link>
    return <a key={i} href={to} target="_blank" rel="noreferrer" className="font-semibold text-royal underline">{label}</a>
  })
  return <>{partsOf(text).map((p, i) => {
    if (p.kind === 'heading') return <div key={i} className="mb-1 mt-3 font-display text-base font-semibold first:mt-1">{inline(p.lines[0])}</div>
    if (p.kind === 'text') return <p key={i} className="my-1.5 whitespace-pre-line">{inline(p.lines.join('\n'))}</p>
    const items = p.lines.map((l, j) => <li key={j}>{inline(l)}</li>)
    return p.kind === 'steps' ? <ol key={i} className="my-1.5 list-decimal space-y-1 ps-5">{items}</ol> : <ul key={i} className="my-1.5 list-disc space-y-1 ps-5">{items}</ul>
  })}</>
}

// ───────── taking an answer elsewhere ─────────
/** Copies, and says so for a moment. `run` may answer with other words to show, as "Saved as a file". */
function CopyButton({ label = 'Copy', run, small }: { label?: string; run: () => Promise<string | void>; small?: boolean }) {
  const [said, setSaid] = useState<string | null>(null)
  const go = async () => {
    try { setSaid((await run()) ?? 'Copied') } catch { setSaid('Could not copy') }
    setTimeout(() => setSaid(null), COPIED_MS)
  }
  const inside = <>{said && said !== 'Could not copy' ? <Check size={small ? 12 : 14} /> : <Copy size={small ? 12 : 14} />} {said ?? label}</>
  return small ? <button onClick={go} className="inline-flex items-center gap-1 rounded px-1.5 py-1 text-xs font-semibold text-muted hover:bg-black/5 hover:text-text">{inside}</button> : <Button size="sm" onClick={go}>{inside}</Button>
}

// ───────── a table the person can sort and take away ─────────
function TableView({ block, brand, onPlayer }: { block: TableBlock; brand: ExportBrand; onPlayer: (id: string) => void }) {
  const [sort, setSort] = useState<{ key: string; up: boolean } | null>(null)
  const [all, setAll] = useState(false)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const rows = useMemo(() => {
    if (!sort) return block.rows
    const sign = sort.up ? 1 : -1
    return [...block.rows].sort((a, b) => {
      const x = a[sort.key], y = b[sort.key]
      if (x === null || x === undefined) return 1
      if (y === null || y === undefined) return -1
      return (typeof x === 'number' && typeof y === 'number' ? x - y : String(x).localeCompare(String(y), undefined, { numeric: true })) * sign
    })
  }, [block.rows, sort])
  const report = (): ReportData => ({
    title: block.title, subtitle: block.note ?? '', fileName: block.title,
    columns: block.columns.map(c => ({ key: c.key, label: c.label, align: c.align, width: Math.min(46, Math.max(10, c.label.length + 2, ...block.rows.slice(0, 200).map(r => String(r[c.key] ?? '').length + 2))) })),
    sections: [{ rows: rows.map(r => Object.fromEntries(block.columns.map(c => [c.key, r[c.key] ?? null]))) }],
  })
  const excel = async () => { setBusy(true); setErr(null); try { await downloadExcel(report(), brand) } catch (e) { setErr(e instanceof Error ? e.message : String(e)) } setBusy(false) }
  const pdf = () => { if (!openPrint(report(), brand)) setErr('The browser blocked the print window. Allow pop-ups for this site and try again.') }
  const shown = all ? rows : rows.slice(0, ROWS_SHOWN)
  return (
    <div className="my-3 overflow-hidden rounded-xl border border-line bg-card" dir="ltr">
      <div className="flex flex-wrap items-center gap-2 border-b border-line bg-paper/70 px-3 py-2">
        <div className="min-w-0 flex-1 basis-full sm:basis-0"><div className="font-display text-base font-semibold sm:truncate" dir="auto">{block.title}</div>
          <div className="text-xs text-muted" dir="auto">{(block.rows.length + (block.cut ?? 0)).toLocaleString()} rows{block.more ? ' (there are more: narrow the question)' : ''}{block.note ? ` · ${block.note}` : ''}</div></div>
        <CopyButton run={() => copyBoth(blockChat(block, rows), blockHtml(block, rows))} />
        <Button size="sm" loading={busy} onClick={excel}><FileSpreadsheet size={14} /> Excel</Button>
        <Button size="sm" onClick={pdf}><Printer size={14} /> PDF</Button>
      </div>
      {err && <div className="px-3 pt-2"><Alert>{err}</Alert></div>}
      {block.cut ? <div className="px-3 pt-2 text-xs text-muted">Only the first {block.rows.length} rows were kept with this conversation. Ask again for the full table.</div> : null}
      <div ref={scrollX} className="scroll-x scroll-thin max-h-[420px] overflow-y-auto">
        <table className="w-full text-sm">
          <thead className="sticky top-0 bg-card"><tr>{block.columns.map(c => (
            <th key={c.key} className={cx('cursor-pointer select-none whitespace-nowrap border-b border-line px-3 py-2.5 text-xs font-semibold uppercase tracking-wide text-muted hover:text-text', c.align === 'right' ? 'text-right' : 'text-left')}
              onClick={() => setSort(s => (s?.key === c.key ? (s.up ? { key: c.key, up: false } : null) : { key: c.key, up: true }))}>
              {c.label}{sort?.key === c.key && (sort.up ? <ArrowUp size={11} className="ml-1 inline" /> : <ArrowDown size={11} className="ml-1 inline" />)}
            </th>))}</tr></thead>
          <tbody>{shown.map((r, i) => (
            <tr key={i} className="border-b border-line last:border-0 hover:bg-paper/50">{block.columns.map((c, j) => (
              <td key={c.key} className={cx('px-3 py-1.5', c.align === 'right' && 'text-right tabular-nums')} dir="auto">
                {j === 0 && typeof r.player_id === 'string' ? <button onClick={() => onPlayer(r.player_id as string)} className="tap-auto -my-1.5 py-1.5 text-left font-semibold hover:text-royal">{fmt(r[c.key])}</button> : fmt(r[c.key])}
              </td>))}</tr>))}</tbody>
        </table>
      </div>
      {rows.length > ROWS_SHOWN && <button onClick={() => setAll(a => !a)} className="w-full border-t border-line py-2 text-[13px] font-semibold text-royal hover:bg-paper/60">{all ? 'Show fewer' : `Show all ${rows.length.toLocaleString()} rows`}</button>}
    </div>
  )
}

// ───────── a small chart ─────────
function ChartView({ block }: { block: ChartBlock }) {
  const drawing = useRef<SVGSVGElement>(null)
  const frame = useRef<HTMLDivElement>(null)
  const [room, setRoom] = useState<number>(CHART.width)
  // The chart is drawn for the room it has: on a phone it is narrower, so its text stays the size of text.
  useLayoutEffect(() => {
    const el = frame.current
    if (!el) return
    const fit = () => setRoom(el.clientWidth)
    fit()
    const ro = new ResizeObserver(fit); ro.observe(el)
    return () => ro.disconnect()
  }, [])
  const { left, bottom, top, right, ticks } = CHART
  const width = Math.round(Math.min(CHART.width, Math.max(CHART.narrow, room)))
  const rank = block.kind === 'rank'
  const rankLabel = Math.min(RANK.label, Math.round(width * RANK.labelShare))
  const rankChars = Math.floor(rankLabel / RANK.charWidth)
  const n = block.labels.length
  const height = rank ? RANK.pad * 2 + n * RANK.row : CHART.height
  const w = width - left - right, h = height - top - bottom
  const most = Math.max(1, ...block.series.flatMap(s => s.values))
  const power = 10 ** Math.floor(Math.log10(most / ticks))
  const max = rank ? most : (TICK_STEPS.map(m => m * power).find(t => t >= most / ticks) ?? 10 * power) * ticks
  const step = w / Math.max(1, n)
  const y = (v: number) => top + h - (v / max) * h
  const every = Math.ceil(n / Math.max(3, Math.floor(w / CHART.labelRoom)))
  const flat = n <= CHART.flatUpTo && step >= CHART.flatRoom        // few labels with room: written straight, under their bar
  const chars = flat ? Math.max(CHART.labelChars, Math.floor(step / CHART.charWidth)) : CHART.labelChars
  const bw = Math.min((step * (1 - CHART.barGap)) / block.series.length, CHART.barMax)
  const values = n * block.series.length <= CHART.valuesUpTo && (block.kind !== 'bar' || bw >= CHART.valueRoom)   // few marks with room: each carries its figure
  const barX = (i: number, si: number) => left + i * step + (step - bw * block.series.length) / 2 + si * bw
  const picture = () => { if (!drawing.current) throw new Error('No chart'); return pictureBlob(chartPicture(drawing.current, block, SERIES_COLORS)) }
  return (
    <div ref={frame} className="my-3 rounded-xl border border-line bg-card p-3" dir="ltr">
      <div className="flex flex-wrap items-start gap-2">
        <div className="min-w-0 flex-1 basis-full sm:basis-0"><div className="font-display text-base font-semibold" dir="auto">{block.title}</div>
          {block.note && <div className="text-xs text-muted" dir="auto">{block.note}</div>}</div>
        <CopyButton label="Copy picture" run={async () => ((await copyPicture(picture, block.title)) ? undefined : 'Saved as a file')} />
        {canSharePicture() && <Button size="sm" onClick={async () => sharePicture(await picture(), block.title)}><Share2 size={14} /> Share</Button>}
      </div>
      <svg ref={drawing} viewBox={`0 0 ${width} ${height}`} className="mt-2 w-full" role="img" aria-label={block.title}>
        {rank ? block.labels.map((l, i) => {
          const v = block.series[0]?.values[i] ?? 0
          const bar = (v / max) * (width - rankLabel - RANK.value)
          const at = RANK.pad + i * RANK.row
          return (
            <g key={i}>
              <text x={rankLabel - 8} y={at + 17} textAnchor="end" fontSize={12} fill="currentColor">{l.length > rankChars ? l.slice(0, rankChars - 1) + '…' : l}</text>
              <rect x={rankLabel} y={at + (RANK.row - RANK.bar) / 2} width={Math.max(2, bar)} height={RANK.bar} rx={3} fill={SERIES_COLORS[0]}><title>{`${l}: ${v.toLocaleString()}`}</title></rect>
              <text x={rankLabel + Math.max(2, bar) + 6} y={at + 17} fontSize={12} fontWeight={600} fill="currentColor">{v.toLocaleString()}</text>
            </g>
          )
        }) : <>
          {Array.from({ length: ticks + 1 }, (_, i) => (max / ticks) * i).map(t => (
            <g key={t}><line x1={left} x2={width - right} y1={y(t)} y2={y(t)} stroke="currentColor" opacity={0.08} />
              <text x={left - 6} y={y(t) + 3} textAnchor="end" fontSize={10} fill="currentColor" opacity={0.55}>{t.toLocaleString('en-GB', { maximumFractionDigits: 2 })}</text></g>))}
          {block.kind === 'bar' ? block.series.map((s, si) => s.values.map((v, i) => (
            <g key={`${si}-${i}`}>
              <rect x={barX(i, si)} y={y(v)} width={Math.max(1, bw - 1)} height={top + h - y(v)} rx={2} fill={SERIES_COLORS[si % SERIES_COLORS.length]}><title>{`${block.labels[i]} · ${s.label}: ${v.toLocaleString()}`}</title></rect>
              {values && <text x={barX(i, si) + (bw - 1) / 2} y={y(v) - 4} textAnchor="middle" fontSize={10} fontWeight={600} fill="currentColor">{v.toLocaleString('en-GB', { maximumFractionDigits: 2 })}</text>}
            </g>
          ))) : block.series.map((s, si) => (
            <g key={si}><polyline fill="none" stroke={SERIES_COLORS[si % SERIES_COLORS.length]} strokeWidth={2} points={s.values.map((v, i) => `${left + i * step + step / 2},${y(v)}`).join(' ')} />
              {s.values.map((v, i) => <g key={i}><circle cx={left + i * step + step / 2} cy={y(v)} r={3} fill={SERIES_COLORS[si % SERIES_COLORS.length]}><title>{`${block.labels[i]} · ${s.label}: ${v.toLocaleString()}`}</title></circle>
                {values && <text x={left + i * step + step / 2} y={y(v) - 7} textAnchor="middle" fontSize={10} fontWeight={600} fill="currentColor">{v.toLocaleString('en-GB', { maximumFractionDigits: 2 })}</text>}</g>)}</g>))}
          {block.labels.map((l, i) => i % every === 0 && (
            <text key={i} x={left + i * step + step / 2} y={height - bottom + 14} textAnchor={flat ? 'middle' : 'end'} fontSize={10} fill="currentColor" opacity={0.7} transform={flat ? undefined : `rotate(-30 ${left + i * step + step / 2} ${height - bottom + 14})`}>{l.length > chars ? l.slice(0, chars - 1) + '…' : l}</text>))}
        </>}
      </svg>
      {block.series.length > 1 && !rank && <div className="mt-1 flex flex-wrap gap-3 text-xs text-muted">{block.series.map((s, si) => <span key={s.label} className="flex items-center gap-1.5"><span className="h-2.5 w-2.5 rounded-sm" style={{ background: SERIES_COLORS[si % SERIES_COLORS.length] }} />{s.label}</span>)}</div>}
    </div>
  )
}

// ───────── the few figures that matter ─────────
function FiguresView({ block }: { block: FiguresBlock }) {
  return (
    <div className="my-3">
      <div className="mb-1.5 flex items-center gap-2"><div className="min-w-0 flex-1 font-display text-base font-semibold" dir="auto">{block.title}</div>
        <CopyButton small run={() => copyBoth(blockChat(block), blockHtml(block))} /></div>
      <div className="grid grid-cols-2 gap-2 sm:grid-cols-3" dir="auto">{block.items.map(i => <Stat key={i.label} label={i.label} value={i.value} sub={i.hint ?? undefined} />)}</div>
    </div>
  )
}

function BlockView({ block, brand, onPlayer }: { block: Block; brand: ExportBrand; onPlayer: (id: string) => void }) {
  if (block.type === 'table') return <TableView block={block} brand={brand} onPlayer={onPlayer} />
  return block.type === 'chart' ? <ChartView block={block} /> : <FiguresView block={block} />
}

export default function AssistantPage() {
  const { profile, project } = useAuth()
  const [msgs, setMsgs] = useState<Msg[]>([])
  const [threads, setThreads] = useState<Thread[]>([])
  const [threadId, setThreadId] = useState<string | null>(null)
  const [draft, setDraft] = useState('')
  const [busy, setBusy] = useState(false)
  const [steps, setSteps] = useState<string[]>([])
  const [live, setLive] = useState<Block[]>([])
  const [err, setErr] = useState<string | null>(null)
  const [setup, setSetup] = useState(false)
  const [showThreads, setShowThreads] = useState(false)
  const [player, setPlayer] = useState<string | null>(null)
  const [usage, setUsage] = useState<{ questions: number; people: number; tokens_in: number; tokens_out: number } | null>(null)
  const abort = useRef<AbortController | null>(null)
  const end = useRef<HTMLDivElement>(null)
  const box = useRef<HTMLTextAreaElement>(null)
  const phone = useMedia(PHONE)
  const touch = useMedia(TOUCH)
  // the box grows with what is typed, up to a few lines
  useLayoutEffect(() => { const el = box.current; if (!el) return; el.style.height = 'auto'; el.style.height = Math.min(el.scrollHeight + 2, 160) + 'px' }, [draft])
  const brand: ExportBrand = useMemo(() => ({ projectLine: project?.name ? `Tony Next · ${project.name}` : 'Tony Next' }), [project?.name])
  // follow the conversation as it grows; the opening screen stays at its top
  useEffect(() => { if (msgs.length || busy) end.current?.scrollIntoView({ behavior: 'smooth', block: 'end' }) }, [msgs, busy, steps.length, live.length])

  const loadThreads = useCallback(() => {
    supabase.from('assistant_threads').select('id, title, updated_at').order('updated_at', { ascending: false }).limit(30).then(({ data }) => setThreads((data as Thread[]) ?? []))
  }, [])
  useEffect(() => { loadThreads() }, [loadThreads])
  useEffect(() => { if (isAdmin(profile)) supabase.rpc('assistant_usage', { p_days: 30 }).then(({ data }) => setUsage(data as typeof usage)) }, [profile]) // eslint-disable-line react-hooks/exhaustive-deps

  const openThread = async (id: string) => {
    const { data } = await supabase.from('assistant_threads').select('messages').eq('id', id).maybeSingle()
    setMsgs(((data as { messages: Msg[] } | null)?.messages) ?? []); setThreadId(id); setErr(null); setShowThreads(false)
  }
  const fresh = () => { abort.current?.abort(); setMsgs([]); setThreadId(null); setErr(null); setSteps([]); setLive([]); setBusy(false) }
  const removeThread = async (id: string) => { await supabase.from('assistant_threads').delete().eq('id', id); if (id === threadId) fresh(); loadThreads() }
  // long tables are kept short with the conversation: the answer stays, the full table is built again on request
  const keep = (list: Msg[]): Msg[] => list.map(m => ({ ...m, blocks: m.blocks?.map(b => (b.type === 'table' && b.rows.length > ROWS_KEPT ? { ...b, rows: b.rows.slice(0, ROWS_KEPT), cut: b.rows.length - ROWS_KEPT } : b)) }))
  const save = async (list: Msg[], id: string | null) => {
    const body = { messages: keep(list), updated_at: new Date().toISOString() }
    if (id) { await supabase.from('assistant_threads').update(body).eq('id', id); loadThreads(); return }
    const { data } = await supabase.from('assistant_threads').insert({ ...body, title: list[0].content.slice(0, TITLE_CHARS) }).select('id').maybeSingle()
    setThreadId((data as { id: string } | null)?.id ?? null); loadThreads()
  }

  async function ask(text: string) {
    const q = text.trim()
    if (!q || busy) return
    const next: Msg[] = [...msgs, { role: 'user', content: q }]
    setMsgs(next); setDraft(''); setBusy(true); setErr(null); setSteps([]); setLive([])
    const ctl = new AbortController(); abort.current = ctl
    const blocks: Block[] = []
    let done: Msg | null = null
    try {
      const { data: s } = await supabase.auth.getSession()
      const r = await fetch(`${SUPABASE_URL}/functions/v1/assistant`, {
        method: 'POST', signal: ctl.signal,
        headers: { 'content-type': 'application/json', accept: 'text/event-stream', apikey: SUPABASE_KEY, authorization: `Bearer ${s.session?.access_token ?? ''}` },
        body: JSON.stringify({ messages: next.map(forServer) }),
      })
      if (!r.ok || !r.body) {
        const body = await r.json().catch(() => null) as { error?: string } | null
        if (r.status === 404 || body?.error === 'not_configured') { setSetup(true); setMsgs(msgs); setBusy(false); return }
        throw new Error(body?.error ?? `The assistant answered ${r.status}`)
      }
      const reader = r.body.getReader()
      const dec = new TextDecoder()
      let buf = ''
      for (;;) {
        const { value, done: over } = await reader.read()
        if (over) break
        buf += dec.decode(value, { stream: true })
        const parts = buf.split('\n\n')
        buf = parts.pop() ?? ''
        for (const part of parts) {
          if (!part.startsWith('data: ')) continue
          const e = JSON.parse(part.slice('data: '.length)) as Sent
          if (e.status && e.status !== '…') setSteps(x => [...x, e.status!])
          if (e.table) { blocks.push({ type: 'table', ...e.table }); setLive([...blocks]) }
          if (e.chart) { blocks.push({ type: 'chart', ...e.chart }); setLive([...blocks]) }
          if (e.figures) { blocks.push({ type: 'figures', ...e.figures }); setLive([...blocks]) }
          if (e.error) throw new Error(e.error)
          if (e.answer !== undefined) done = { role: 'assistant', content: e.answer, blocks: [...blocks], followups: e.followups ?? [], usage: e.usage }
        }
      }
      if (!done) throw new Error('The answer was cut off. Ask again.')
      const all = [...next, done]
      setMsgs(all); save(all, threadId)
    } catch (e) {
      if (!ctl.signal.aborted) setErr(e instanceof Error ? e.message : String(e))
      else if (blocks.length) setMsgs([...next, { role: 'assistant', content: 'Stopped.', blocks }])
    }
    setBusy(false); setSteps([]); setLive([])
  }
  const submit = (e: FormEvent) => { e.preventDefault(); ask(draft) }

  const threadList = (
    <>
      <div className="scroll-thin flex-1 overflow-y-auto">
        {threads.length === 0 ? <div className="px-3 py-4 text-sm text-muted">None yet. They are kept here, for you only.</div> : threads.map(t => (
          <div key={t.id} className={cx('group flex items-center gap-1 border-b border-line py-1 pl-3 pr-1 text-sm hover:bg-paper/60', t.id === threadId && 'bg-neon-soft')}>
            <button onClick={() => { openThread(t.id); if (phone) setShowThreads(false) }} className="min-w-0 flex-1 py-1 text-left"><span className="line-clamp-2" dir="auto">{t.title}</span><span className="text-xs text-muted">{new Date(t.updated_at).toLocaleDateString('en-GB', { day: 'numeric', month: 'short' })}</span></button>
            <button onClick={() => removeThread(t.id)} className="shrink-0 rounded p-1.5 text-faint opacity-0 hover:bg-black/5 hover:text-danger focus-visible:opacity-100 group-hover:opacity-100 pointer-coarse:opacity-100" aria-label="Delete this conversation" title="Delete"><Trash2 size={15} className="mx-auto" /></button>
          </div>))}
      </div>
      {usage && <div className="border-t border-line px-3 py-2 text-xs text-muted">Last 30 days: {usage.questions} questions by {usage.people} {usage.people === 1 ? 'person' : 'people'} · {Math.round((usage.tokens_in + usage.tokens_out) / 1000).toLocaleString()}k tokens</div>}
    </>
  )

  // On a phone the conversation is the screen: a one-line header, the chat to the bottom edge, the box always in reach.
  return (
    <div className="-mb-8 flex h-[calc(100dvh-3.5rem-1.25rem-var(--safe-top))] min-h-[420px] flex-col sm:mb-0 sm:h-[calc(100dvh-9rem)] sm:min-h-[560px] lg:h-[calc(100dvh-5.5rem)]">
      <div className="mb-3 flex items-center justify-between gap-2 sm:mb-6 sm:items-end">
        <div data-tour="page-header" className="min-w-0">
          <div className="label-caps mb-1 hidden text-royal sm:block">Tony Next</div>
          <h1 className="truncate font-display text-2xl font-semibold leading-none tracking-tight text-text sm:text-[34px]">AI assistant</h1>
          <p className="mt-2 hidden max-w-2xl text-[15px] text-muted sm:block">An analyst that knows the programme's data and this application. Ask in any language. It reads what you may see, nothing more, and never changes anything.</p>
        </div>
        <div data-tour="page-actions" className="flex shrink-0 items-center gap-1 sm:gap-2">
          {isAdmin(profile) && <AiUse />}
          <Button variant="ghost" className="max-sm:px-2.5" onClick={() => setShowThreads(s => !s)} aria-label="Conversations" aria-expanded={showThreads}><History size={17} /><span className="hidden sm:inline">Conversations</span>{threads.length ? <span className="sm:before:content-['('] sm:after:content-[')']">{threads.length}</span> : null}</Button>
          {msgs.length > 0 && <Button className="max-sm:px-2.5" onClick={fresh} aria-label="New conversation"><Plus size={17} /><span className="hidden sm:inline">New</span></Button>}
        </div>
      </div>
      {setup && (
        <div className="mb-4"><Alert tone="info">
          <b>The assistant is not switched on yet.</b>{isAdmin(profile) ? <> It needs a key from Anthropic: in Supabase open <i>Edge Functions → Secrets</i> and add <code>ANTHROPIC_API_KEY</code>.</> : <> Ask an admin to switch it on.</>}
        </Alert></div>
      )}
      <div className="flex min-h-0 flex-1 gap-4">
        {showThreads && !phone && (
          <Card className="flex w-72 shrink-0 flex-col overflow-hidden" data-tour="threads">
            <div className="border-b border-line bg-paper/70 px-3 py-2 text-sm font-semibold">Your conversations</div>
            {threadList}
          </Card>
        )}
        <Card data-tour="chat" className="flex min-h-0 min-w-0 flex-1 flex-col max-sm:-mx-4 max-sm:rounded-none max-sm:border-x-0 max-sm:border-b-0">
          <div className="scroll-thin flex-1 space-y-4 overflow-y-auto overscroll-contain p-4 sm:p-5">
            {!msgs.length ? (
              <div className="mx-auto max-w-3xl sm:py-4">
                <div className="text-center">
                  <span className="mx-auto flex h-10 w-10 items-center justify-center rounded-full bg-neon text-ink sm:h-12 sm:w-12"><Sparkles size={22} /></span>
                  <div className="mt-2 font-display text-2xl font-semibold sm:mt-3">What do you want to know?</div>
                  <p className="mx-auto mt-1 max-w-xl text-sm text-muted">Questions, reports you can download as Excel or PDF, charts, what deserves your attention, and how to do anything in Tony Next.</p>
                </div>
                <div data-tour="suggestions" className="mt-6 grid gap-4 sm:grid-cols-2">
                  {STARTERS.map(g => (
                    <div key={g.group}><div className="label-caps mb-1.5 text-muted">{g.group}</div>
                      <div className="space-y-1.5">{g.items.map(s => <button key={s} onClick={() => ask(s)} className="block w-full rounded-lg border border-line bg-paper/60 px-3 py-2 text-left text-sm hover:border-ink/40 hover:bg-paper">{s}</button>)}</div></div>))}
                </div>
              </div>
            ) : msgs.map((m, i) => (
              <div key={i} className={cx('flex gap-3', m.role === 'user' && 'justify-end')}>
                {m.role === 'assistant' && <span className="mt-0.5 hidden h-7 w-7 shrink-0 items-center justify-center rounded-full bg-ink text-neon sm:flex"><Bot size={15} /></span>}
                {m.role === 'user' ? <div className="max-w-[85%] rounded-2xl bg-ink px-4 py-2.5 text-[15px] text-white sm:text-sm" dir="auto"><span className="whitespace-pre-line break-words">{m.content}</span></div> : (
                  <div className="min-w-0 flex-1 text-[15px] sm:text-sm">
                    {m.content && <div className="rounded-2xl bg-paper px-4 py-2.5" dir="auto"><Rich text={m.content} onPlayer={setPlayer} /></div>}
                    {m.blocks?.map(b => <BlockView key={b.id} block={b} brand={brand} onPlayer={setPlayer} />)}
                    <div className="mt-1.5 flex flex-wrap items-center gap-2">
                      {i === msgs.length - 1 && !busy && m.followups?.map(f => <button key={f} onClick={() => ask(f)} dir="auto" className="rounded-full border border-line bg-card px-3 py-1 text-xs font-semibold hover:border-ink">{f}</button>)}
                      {(m.content || m.blocks?.length) && <CopyButton small label={m.blocks?.length ? 'Copy all' : 'Copy'} run={() => copyBoth(answerChat(m.content, m.blocks ?? []), answerHtml(m.content, m.blocks ?? [], window.location.origin))} />}
                      {m.usage && <span className="text-[11px] text-faint">{m.usage.queries} {m.usage.queries === 1 ? 'query' : 'queries'} · {m.usage.seconds}s</span>}
                    </div>
                  </div>
                )}
              </div>
            ))}
            {busy && (
              <div className="flex gap-3"><span className="hidden h-7 w-7 shrink-0 items-center justify-center rounded-full bg-ink text-neon sm:flex"><Bot size={15} /></span>
                <div className="min-w-0 flex-1 text-sm">
                  <div className="rounded-2xl bg-paper px-4 py-3 text-muted">
                    {steps.slice(0, -1).map((s, i) => <div key={i} className="flex items-center gap-2 text-xs" dir="auto"><Check size={12} className="shrink-0 text-good" />{s}</div>)}
                    <div className="animate-pulse" dir="auto">{steps[steps.length - 1] ?? 'Thinking about the question'}…</div>
                  </div>
                  {live.map(b => <BlockView key={b.id} block={b} brand={brand} onPlayer={setPlayer} />)}
                </div>
              </div>
            )}
            {err && <Alert>{err}</Alert>}
            <div ref={end} />
          </div>
          <form data-tour="ask" onSubmit={submit} className="flex items-end gap-2 border-t border-line px-3 pt-3 pb-[max(.75rem,var(--safe-bottom))] sm:pb-3">
            {/* on a keyboard Enter sends and Shift+Enter breaks the line; on a touch screen Enter breaks the line and the button sends */}
            <textarea ref={box} rows={1} dir="auto" value={draft} onChange={e => setDraft(e.target.value)} enterKeyHint={touch ? 'enter' : 'send'}
              onKeyDown={e => { if (e.key === 'Enter' && !e.shiftKey && !touch && !e.nativeEvent.isComposing) { e.preventDefault(); ask(draft) } }}
              aria-label="Your question" placeholder={phone ? 'Ask anything…' : 'Ask a question, ask for a report, or ask how to do something…'}
              className="max-h-40 min-h-10 flex-1 resize-none rounded-lg border border-line-2 bg-card px-3 py-2 text-sm leading-snug outline-none focus:border-ink focus:ring-2 focus:ring-neon/70" />
            {busy ? <Button type="button" className="shrink-0 px-0 max-sm:w-11 sm:px-4" onClick={() => abort.current?.abort()} aria-label="Stop"><Square size={16} /></Button>
              : <Button variant="primary" type="submit" className="shrink-0 px-0 max-sm:w-11 sm:px-4" disabled={!draft.trim()} aria-label="Send"><Send size={17} /></Button>}
          </form>
        </Card>
      </div>
      {phone && <Modal open={showThreads} onClose={() => setShowThreads(false)} title="Your conversations"><div className="-mx-5 -my-5 flex max-h-[70dvh] flex-col" data-tour="threads">{threadList}</div></Modal>}
      {player && <PlayerDrawer playerId={player} onClose={() => setPlayer(null)} onOpenOther={setPlayer} />}
    </div>
  )
}
