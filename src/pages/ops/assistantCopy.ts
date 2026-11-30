// What an answer of the assistant becomes when it leaves the screen.
// A chat (WhatsApp, Telegram, a text message) gets plain words: bold is one star on each side, there are no tables,
// so a table goes out as one line per row. A document or a mail gets a real table and real links. A chart goes out
// as a picture. One copy puts both the chat form and the document form on the clipboard; the place it is pasted
// into takes the one it understands.

import type { Cell } from '../insights/reports'

export type Row = Record<string, Cell>
export interface TableBlock { type: 'table'; id: string; title: string; note: string | null; columns: { key: string; label: string; align?: 'left' | 'right' }[]; rows: Row[]; more: boolean; cut?: number }
export interface ChartBlock { type: 'chart'; id: string; title: string; note: string | null; kind: 'bar' | 'line' | 'rank'; labels: string[]; series: { label: string; values: number[] }[] }
export interface FiguresBlock { type: 'figures'; id: string; title: string | null; items: { label: string; value: string; hint: string | null }[] }
export type Block = TableBlock | ChartBlock | FiguresBlock

const ROWS_IN_CHAT = 40        // rows of a table written out for a chat; a longer one is said to continue
const PICTURE = { width: 720, pad: 20, title: 20, note: 13, noteLine: 17, noteLines: 2, small: 12, scale: 2, titleChars: 60, noteChars: 92 }
const INK = '#111111'
const GREY = '#666666'
const RTL = /[֐-ࣿ]/  // Hebrew and Arabic letters: the line starts at the right

// **bold**, `code`, [label](target): a target is a route (/squads), a player card (player:<id>) or a web address
export const INLINE = /(\*\*[^*]+\*\*|`[^`]+`|\[[^\]]+\]\([^)\s]+\))/g
export const LINK = /^\[([^\]]+)\]\(([^)\s]+)\)$/        // "[Squads](/squads)" → label, target
export const LIST_ITEM = /^\s*([-*•]|\d+[.)])\s+/          // "- item", "2. item"
const NUMBERED = /^\s*(\d+)[.)]\s+/
export const HEADING = /^#{1,4}\s+/                        // "### Title"

export interface Part { kind: 'heading' | 'bullets' | 'steps' | 'text'; lines: string[] }
/** An answer as its parts, in order: a heading, a list of bullets, numbered steps, or a paragraph. A list may follow a heading or a sentence with no empty line between them. */
export function partsOf(markdown: string): Part[] {
  const parts: Part[] = []
  let open: Part | null = null
  markdown.split('\n').forEach(raw => {
    const line = raw.trimEnd()
    if (!line.trim()) { open = null; return }
    if (HEADING.test(line)) { parts.push({ kind: 'heading', lines: [line.replace(HEADING, '')] }); open = null; return }
    const kind: Part['kind'] = NUMBERED.test(line) ? 'steps' : LIST_ITEM.test(line) ? 'bullets' : 'text'
    if (!open || open.kind !== kind) { open = { kind, lines: [] }; parts.push(open) }
    open.lines.push(kind === 'text' ? line : line.replace(LIST_ITEM, ''))
  })
  return parts
}

export const fmt = (v: Cell | undefined): string => (typeof v === 'number' ? v.toLocaleString('en-GB', { maximumFractionDigits: 2 }) : v ?? '')
const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
const cut = (s: string, n: number) => (s.length > n ? s.slice(0, n - 1) + '…' : s)
const star = (s: string) => (s.trim() ? `*${s.trim()}*` : '')
/** words laid out on lines of at most `width` characters; what does not fit on `most` lines ends with … */
function wrap(s: string, width: number, most: number): string[] {
  const lines = s.trim().split(/\s+/).reduce<string[]>((done, word) => {
    const last = done[done.length - 1]
    return last !== undefined && (last + ' ' + word).length <= width ? [...done.slice(0, -1), last + ' ' + word] : [...done, word]
  }, [])
  return lines.length <= most ? lines : [...lines.slice(0, most - 1), cut(lines.slice(most - 1).join(' '), width)]
}

// ───────── for a chat ─────────
const chatInline = (s: string) => s.split(INLINE).map(p => {
  if (p.startsWith('**')) return star(p.slice(2, -2))
  const m = LINK.exec(p)
  if (!m) return p
  const [, label, to] = m
  return /^https?:/.test(to) ? `${label}: ${to}` : label
}).join('')

/** the words of an answer as a chat shows them */
export function chatText(markdown: string): string {
  return markdown.split('\n').map(line => {
    if (HEADING.test(line)) return star(chatInline(line.replace(HEADING, '')).replace(/\*/g, ''))
    if (NUMBERED.test(line)) return chatInline(line.replace(NUMBERED, '$1. '))
    if (LIST_ITEM.test(line)) return '- ' + chatInline(line.replace(LIST_ITEM, ''))
    return chatInline(line)
  }).join('\n').replace(/\n{3,}/g, '\n\n').trim()
}

const heading = (title: string | null, note: string | null) => [title ? star(title) : '', note ? `_${note.trim()}_` : ''].filter(Boolean).join('\n')

function tableChat(block: TableBlock, rows: Row[]): string {
  const [first, ...rest] = block.columns
  const line = (r: Row) => {
    const name = fmt(r[first.key]) || '—'
    const said = rest.map(c => ({ label: c.label, value: fmt(r[c.key]) })).filter(x => x.value !== '')
    if (!said.length) return name
    return rest.length === 1 ? `${name}: ${said[0].value}` : `${star(name)} · ${said.map(x => `${x.label}: ${x.value}`).join(' · ')}`
  }
  const left = rows.length + (block.cut ?? 0) - Math.min(rows.length, ROWS_IN_CHAT)
  return [heading(block.title, block.note), rows.slice(0, ROWS_IN_CHAT).map(line).join('\n'),
    left > 0 ? `… and ${left.toLocaleString()} more rows. The full table is in Tony Next, as Excel or PDF.` : ''].filter(Boolean).join('\n\n')
}

const chartRows = (block: ChartBlock) => block.labels.map((l, i) => ({ label: l, values: block.series.map(s => s.values[i] ?? 0) }))
const chartChat = (block: ChartBlock) => [heading(block.title, block.note),
  chartRows(block).map(r => `${r.label}: ${block.series.length === 1 ? fmt(r.values[0]) : block.series.map((s, i) => `${s.label} ${fmt(r.values[i])}`).join(' · ')}`).join('\n')].filter(Boolean).join('\n\n')

const figuresChat = (block: FiguresBlock) => [heading(block.title, null),
  block.items.map(i => `${i.label}: ${star(i.value)}${i.hint ? ` (${i.hint})` : ''}`).join('\n')].filter(Boolean).join('\n')

export const blockChat = (b: Block, rows?: Row[]): string => (b.type === 'table' ? tableChat(b, rows ?? b.rows) : b.type === 'chart' ? chartChat(b) : figuresChat(b))

// ───────── for a document or a mail ─────────
const htmlInline = (s: string, origin: string) => s.split(INLINE).map(p => {
  if (p.startsWith('**')) return `<b>${esc(p.slice(2, -2))}</b>`
  if (p.startsWith('`')) return `<code>${esc(p.slice(1, -1))}</code>`
  const m = LINK.exec(p)
  if (!m) return esc(p)
  const [, label, to] = m
  if (to.startsWith('player:')) return `<b>${esc(label)}</b>`
  return `<a href="${esc(to.startsWith('/') ? origin + to : to)}">${esc(label)}</a>`
}).join('')

export function richHtml(markdown: string, origin: string): string {
  return partsOf(markdown).map(p => {
    const lines = p.lines.map(l => htmlInline(l, origin))
    if (p.kind === 'heading') return `<h3>${lines[0]}</h3>`
    if (p.kind === 'text') return `<p>${lines.join('<br>')}</p>`
    const tag = p.kind === 'steps' ? 'ol' : 'ul'
    return `<${tag}>${lines.map(l => `<li>${l}</li>`).join('')}</${tag}>`
  }).join('')
}

const TABLE = 'border="1" cellpadding="5" cellspacing="0" style="border-collapse:collapse;border-color:#cccccc;font-size:13px"'
const caption = (title: string | null, note: string | null) => `${title ? `<p><b>${esc(title)}</b>${note ? `<br><i>${esc(note)}</i>` : ''}</p>` : ''}`
const tableHtml = (block: TableBlock, rows: Row[]) => `${caption(block.title, block.note)}<table ${TABLE}><thead><tr>${block.columns.map(c => `<th align="${c.align ?? 'left'}">${esc(c.label)}</th>`).join('')}</tr></thead><tbody>${
  rows.map(r => `<tr>${block.columns.map(c => `<td align="${c.align ?? 'left'}">${esc(fmt(r[c.key]))}</td>`).join('')}</tr>`).join('')}</tbody></table>`
const chartHtml = (block: ChartBlock) => `${caption(block.title, block.note)}<table ${TABLE}><thead><tr><th></th>${block.series.map(s => `<th align="right">${esc(s.label)}</th>`).join('')}</tr></thead><tbody>${
  chartRows(block).map(r => `<tr><td>${esc(r.label)}</td>${r.values.map(v => `<td align="right">${esc(fmt(v))}</td>`).join('')}</tr>`).join('')}</tbody></table>`
const figuresHtml = (block: FiguresBlock) => `${caption(block.title, null)}<table ${TABLE}><tbody>${
  block.items.map(i => `<tr><td>${esc(i.label)}</td><td align="right"><b>${esc(i.value)}</b></td><td>${esc(i.hint ?? '')}</td></tr>`).join('')}</tbody></table>`

export const blockHtml = (b: Block, rows?: Row[]): string => (b.type === 'table' ? tableHtml(b, rows ?? b.rows) : b.type === 'chart' ? chartHtml(b) : figuresHtml(b))

/** a whole answer: its words, then everything it showed, in the order shown */
export const answerChat = (text: string, blocks: Block[]) => [chatText(text), ...blocks.map(b => blockChat(b))].filter(Boolean).join('\n\n')
export const answerHtml = (text: string, blocks: Block[], origin: string) => richHtml(text, origin) + blocks.map(b => blockHtml(b)).join('<br>')

// ───────── the clipboard ─────────
/** both forms at once; a browser that cannot hold two takes the chat form */
export async function copyBoth(chat: string, html: string): Promise<void> {
  if (typeof ClipboardItem !== 'undefined' && navigator.clipboard?.write) {
    try {
      await navigator.clipboard.write([new ClipboardItem({ 'text/plain': new Blob([chat], { type: 'text/plain' }), 'text/html': new Blob([`<div>${html}</div>`], { type: 'text/html' }) })])
      return
    } catch { /* the plain form below */ }
  }
  await navigator.clipboard.writeText(chat)
}

// ───────── a chart as a picture ─────────
/** the chart on the screen, with its title, its note and its legend, as a picture that stands on its own */
export function chartPicture(svg: SVGSVGElement, block: ChartBlock, colors: string[]): { markup: string; width: number; height: number } {
  const { width, pad } = PICTURE
  const box = svg.viewBox.baseVal
  const inner = width - pad * 2
  const chartHeight = Math.round((inner * box.height) / box.width)
  const rtl = RTL.test(block.title)
  const text = (s: string, y: number, size: number, fill: string, weight = 400) =>
    `<text x="${rtl ? width - pad : pad}" y="${y}" font-size="${size}" font-weight="${weight}" fill="${fill}"${rtl ? ' direction="rtl"' : ''}>${esc(s)}</text>`
  const notes = block.note ? wrap(block.note, PICTURE.noteChars, PICTURE.noteLines) : []
  const top = pad + PICTURE.title + notes.length * PICTURE.noteLine + 14
  const legend = block.series.length > 1
  const legendY = top + chartHeight + 20
  const height = legendY + (legend ? 22 : 0) + PICTURE.small + pad - 6
  const drawing = svg.cloneNode(true) as SVGSVGElement
  drawing.removeAttribute('class')
  Object.entries({ x: pad, y: top, width: inner, height: chartHeight }).forEach(([k, v]) => drawing.setAttribute(k, String(v)))
  let at = pad
  const keys = legend ? block.series.map((s, i) => {
    const mark = `<rect x="${at}" y="${legendY - 9}" width="10" height="10" rx="2" fill="${colors[i % colors.length]}"/><text x="${at + 15}" y="${legendY}" font-size="${PICTURE.small}" fill="${GREY}">${esc(s.label)}</text>`
    at += 15 + s.label.length * 7 + 18
    return mark
  }).join('') : ''
  const day = new Date().toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric' })
  const markup = `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" font-family="system-ui, -apple-system, 'Segoe UI', Roboto, Arial, sans-serif" style="color:${INK}">`
    + `<rect width="${width}" height="${height}" fill="#ffffff"/>`
    + text(cut(block.title, PICTURE.titleChars), pad + PICTURE.title - 3, PICTURE.title, INK, 700)
    + notes.map((line, i) => text(line, pad + PICTURE.title + 4 + (i + 1) * PICTURE.noteLine, PICTURE.note, GREY)).join('')
    + new XMLSerializer().serializeToString(drawing) + keys
    + `<text x="${width - pad}" y="${height - pad + 6}" font-size="${PICTURE.small}" fill="${GREY}" text-anchor="end">Tony Next · ${day}</text></svg>`
  return { markup, width, height }
}

export async function pictureBlob({ markup, width, height }: { markup: string; width: number; height: number }): Promise<Blob> {
  const img = new Image()
  await new Promise<void>((ok, no) => { img.onload = () => ok(); img.onerror = () => no(new Error('The picture could not be drawn')); img.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(markup) })
  const canvas = document.createElement('canvas')
  canvas.width = width * PICTURE.scale; canvas.height = height * PICTURE.scale
  canvas.getContext('2d')?.drawImage(img, 0, 0, canvas.width, canvas.height)
  return new Promise<Blob>((ok, no) => canvas.toBlob(b => (b ? ok(b) : no(new Error('The picture could not be made'))), 'image/png'))
}

const pictureFile = (blob: Blob, title: string) => new File([blob], `${title.replace(/[\\/:*?"<>|]+/g, ' ').trim().slice(0, 60) || 'chart'}.png`, { type: 'image/png' })

export function savePicture(blob: Blob, title: string): void {
  const a = document.createElement('a')
  a.href = URL.createObjectURL(blob); a.download = pictureFile(blob, title).name
  a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 1000)
}

/** on the clipboard as a picture; where the browser cannot, the picture is saved as a file. True when it was copied. */
export async function copyPicture(make: () => Promise<Blob>, title: string): Promise<boolean> {
  if (typeof ClipboardItem !== 'undefined' && navigator.clipboard?.write) {
    try { await navigator.clipboard.write([new ClipboardItem({ 'image/png': make() })]); return true } catch { /* saved as a file below */ }
  }
  savePicture(await make(), title)
  return false
}

export const canSharePicture = (): boolean => typeof navigator.share === 'function' && typeof navigator.canShare === 'function'
  && navigator.canShare({ files: [new File([], 'chart.png', { type: 'image/png' })] })

/** the phone's share sheet (WhatsApp, mail...) */
export async function sharePicture(blob: Blob, title: string): Promise<void> {
  try { await navigator.share({ files: [pictureFile(blob, title)], title }) } catch (e) { if (!(e instanceof DOMException && e.name === 'AbortError')) throw e }
}
