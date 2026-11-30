// Tony Next · workbook parsers for the content sync (stage 19).
// Each parser turns one Excel workbook from the Talent folder into the payload the matching
// talent_apply_* function in Postgres expects. Layouts follow the files the academy keeps today;
// every parser is tolerant to extra rows, moved columns and blank cells, and reports what it could not read.
import * as XLSX from 'npm:xlsx@0.18.5'

type Cell = string | number | boolean | Date | null
type Row = Cell[]
export type Parsed = { payload: Record<string, unknown>; rows: number; notes: string[] }

const MONTHS = ['january', 'february', 'march', 'april', 'may', 'june', 'july', 'august', 'september', 'october', 'november', 'december']
const MONTH_RE = /\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b/i

export function monthIndex(s: string): number | null {
  const m = MONTH_RE.exec(s ?? '')
  if (!m) return null
  const k = m[1].toLowerCase().slice(0, 3)
  return MONTHS.findIndex(x => x.startsWith(k))
}

/** season "2026-2027" from a Talent path */
export function seasonOf(path: string): [number, number] | null {
  const m = /Season (\d{4})-(\d{4})/.exec(path)
  return m ? [Number(m[1]), Number(m[2])] : null
}
/** the calendar year of a month inside a season (Aug–Dec belong to the first year) */
export function yearFor(season: [number, number] | null, month: number, fallback?: number) {
  if (!season) return fallback ?? new Date().getFullYear()
  return month >= 7 ? season[0] : season[1]
}

const pad = (n: number) => String(n).padStart(2, '0')
export const iso = (y: number, m: number, d: number) => `${y}-${pad(m + 1)}-${pad(d)}`
const str = (c: Cell) => (c == null ? '' : c instanceof Date ? c.toISOString() : String(c)).trim()
const num = (c: Cell): number | null => {
  if (c == null || c === '') return null
  if (typeof c === 'number') return Number.isFinite(c) ? c : null
  const s = String(c).replace(/[^\d,.\-]/g, '').replace(',', '.')
  if (!s || s === '-' || s === '.') return null
  const n = Number(s)
  return Number.isFinite(n) ? n : null
}

/** a date from a cell: Date object, Excel serial, dd/mm/yyyy, dd.mm.yy, yyyy-mm-dd, "12th September", "MONDAY 06/07" */
export function toDate(c: Cell, hint?: { year?: number; season?: [number, number] | null }): string | null {
  if (c == null || c === '') return null
  if (c instanceof Date) return isNaN(c.getTime()) ? null : iso(c.getUTCFullYear(), c.getUTCMonth(), c.getUTCDate())
  if (typeof c === 'number') {
    if (c > 20000 && c < 80000) { const d = XLSX.SSF.parse_date_code(c); return d ? iso(d.y, d.m - 1, d.d) : null }
    return null
  }
  const s = String(c).trim()
  let m = /^(\d{4})-(\d{1,2})-(\d{1,2})/.exec(s)
  if (m) return iso(Number(m[1]), Number(m[2]) - 1, Number(m[3]))
  m = /(\d{1,2})[./-](\d{1,2})[./-](\d{2,4})/.exec(s)
  if (m) { const y = m[3].length === 2 ? 2000 + Number(m[3]) : Number(m[3]); return iso(y, Number(m[2]) - 1, Number(m[1])) }
  m = /(\d{1,2})\s*(?:st|nd|rd|th)?\s+([A-Za-z]+)\.?\s*(\d{4})?/i.exec(s)
  if (m) {
    const mi = monthIndex(m[2])
    if (mi != null) { const y = m[3] ? Number(m[3]) : yearFor(hint?.season ?? null, mi, hint?.year); return iso(y, mi, Number(m[1])) }
  }
  m = /(\d{1,2})[./](\d{1,2})(?![./\d])/.exec(s) // "06/07" without a year
  if (m) { const mi = Number(m[2]) - 1; const y = hint?.year ?? yearFor(hint?.season ?? null, mi); return iso(y, mi, Number(m[1])) }
  return null
}

const sheetRows = (wb: XLSX.WorkBook, name: string): Row[] =>
  XLSX.utils.sheet_to_json(wb.Sheets[name], { header: 1, raw: true, defval: null }) as Row[]

const CODES = new Set(['A', 'I', 'JA', 'NT', 'M', 'NS', 'SM', 'SE', 'SC', 'S', 'SI', 'OUT', 'PT', 'PM', 'TM', 'X', 'P', 'L', 'E', 'R', 'T'])
/** does this cell hold a player's name ("SURNAME NAME (POS)")? */
export function isPlayerName(c: Cell) {
  if (typeof c !== 'string') return false
  const s = c.trim()
  if (s.length < 3 || /[=:]/.test(s) || /\d/.test(s.replace(/\(.*\)/, '')) ) return false
  if (/^(total|legend|nr\b|name|player|surname|squad|coach|staff|goalkeeper|defender|midfielder|forward|bench|date|position|number|session|training|match|weight|height|foot|hand|district|goals?|assists?|yc|rc|type|sub|balance|month|week|day)\b/i.test(s)) return false
  if (CODES.has(s.toUpperCase())) return false
  const words = s.replace(/\(.*?\)/g, ' ').trim().split(/\s+/).filter(Boolean)
  // "SURNAME GIVEN NAMES (POS)", or a single given name as the older files write it ("Baraka")
  return words.length >= 2 || s.includes('(') || (words.length === 1 && /^[A-Za-z\u00C0-\u024F'-]{3,}$/.test(words[0]) && !/^[A-Z]{2,4}$/.test(words[0]) && !MONTH_RE.test(words[0]))
}

// ───────── Presence Control ─────────
export function parsePresence(wb: XLSX.WorkBook, path: string): Parsed {
  const season = seasonOf(path)
  const months: Record<string, unknown>[] = []
  const notes: string[] = []
  let n = 0
  const legend = new Map<string, string>() // the sheet's own "code = meaning" rows
  let appearances: Record<string, unknown>[] = []
  for (const name of wb.SheetNames) {
    if (/total\s*match/i.test(name)) { appearances = parseTotalMatch(sheetRows(wb, name)); continue }
    if (/total/i.test(name)) continue
    const rows = sheetRows(wb, name)
    if (rows.length < 3) continue
    for (const r of rows) {
      const a = r[0], b = r[1]
      if (typeof a === 'string' && a.trim() && a.trim().length <= 5 && typeof b === 'string' && b.trim() && !/^\d+$/.test(b.trim())) legend.set(a.trim().toUpperCase(), b.trim())
    }
    // which month: the title cell in the first rows, else the sheet name
    let mi = monthIndex(name)
    let year: number | null = null
    for (const r of rows.slice(0, 3)) for (const c of r) {
      if (typeof c === 'string' && mi == null) mi = monthIndex(c)
      if (typeof c === 'string') { const y = /\b(20\d{2})\b/.exec(c); if (y) year ??= Number(y[1]) }
    }
    if (mi == null) { notes.push(`${name}: no month found`); continue }
    const y = year ?? yearFor(season, mi)
    if (months.some(m => m.month === `${y}-${pad(mi + 1)}`)) { notes.push(`${name}: second sheet for the same month, skipped`); continue }
    // the header row: the one with the most day numbers
    let hdr = -1, best = 0
    for (let i = 0; i < Math.min(rows.length, 6); i++) {
      const cnt = rows[i].filter(c => c != null && (typeof c === 'number' ? c >= 1 && c <= 31 : /^\d{1,2}\s*[A-Za-z]?\s*$/.test(String(c)) || c instanceof Date)).length
      if (cnt > best) { best = cnt; hdr = i }
    }
    if (hdr < 0 || best < 2) { notes.push(`${name}: no day header`); continue }
    // every calendar day has a column; a day with two sessions has two ("15   M" = morning, "15" = afternoon)
    const cols: { col: number; d: number; morning: boolean; filled: number; matches: number }[] = []
    const dayLike = (c: Cell) => c != null && (c instanceof Date || (typeof c === 'number' ? c >= 1 && c <= 31 : /^\d{1,2}\s*[A-Za-z]?\s*$/.test(String(c))))
    const lastDay = new Date(Date.UTC(y, mi + 1, 0)).getUTCDate() // a 31-day template may carry cells past the end of the month
    let startCol = 1 // the day columns start where three day-like cells follow each other (totals columns come before them)
    for (let c = 1; c < rows[hdr].length; c++) if (dayLike(rows[hdr][c]) && dayLike(rows[hdr][c + 1]) && dayLike(rows[hdr][c + 2])) { startCol = c; break }
    rows[hdr].forEach((c, col) => {
      if (col < startCol || c == null) return
      let d: number | null = null, morning = false
      if (c instanceof Date) d = c.getUTCDate()
      else if (typeof c === 'number' && c >= 1 && c <= 31) d = c
      else { const m = /^(\d{1,2})\s*([A-Za-z]*)\s*$/.exec(String(c)); if (m) { d = Number(m[1]); morning = /^m/i.test(m[2]) } }
      if (d != null && d <= lastDay) cols.push({ col, d, morning, filled: 0, matches: 0 })
    })
    const raw: { name: string; cells: { col: number; v: string }[] }[] = []
    for (const r of rows.slice(hdr + 1)) {
      if (!isPlayerName(r[0])) continue
      const cells: { col: number; v: string }[] = []
      for (const k of cols) {
        const c = r[k.col]; if (c == null || c === '') continue
        const v = typeof c === 'number' ? String(Math.round(c)) : str(c).toUpperCase()
        if (!v) continue
        cells.push({ col: k.col, v }); k.filled++; if (v === 'M') k.matches++
      }
      raw.push({ name: str(r[0]), cells })
    }
    // only days that hold something are days of the team; "M" for the squad means a match day
    const kept = cols.filter(k => k.filled > 0)
    const perDay = new Map<number, number>(); for (const k of kept) perDay.set(k.d, (perDay.get(k.d) ?? 0) + 1)
    const seen = new Map<number, number>()
    const index = new Map<number, number>()
    const days = kept.map((k, i) => {
      const seq = (seen.get(k.d) ?? 0) + 1; seen.set(k.d, seq); index.set(k.col, i)
      const two = (perDay.get(k.d) ?? 1) > 1
      return { day: iso(y, mi, k.d), seq, kind: k.matches > 0 && k.matches * 2 >= k.filled ? 'match' : 'training', label: two ? (k.morning || seq === 1 ? 'Morning' : 'Afternoon') : null }
    })
    const out = raw.map(r => ({ name: r.name, cells: r.cells.filter(c => index.has(c.col)).map(c => ({ d: index.get(c.col)!, v: c.v })) }))
    n += out.reduce((a, r) => a + r.cells.length, 0)
    if (out.length) months.push({ month: `${y}-${pad(mi + 1)}`, days, rows: out })
  }
  return { payload: { months, legend: [...legend].map(([code, label]) => ({ code, label })), appearances }, rows: n, notes }
}

/** TOTAL MATCH: one pair of columns per match (status, minutes) under the match's date; S starter, B bench, NS not selected, NT national team… */
function parseTotalMatch(rows: Row[]): Record<string, unknown>[] {
  const dateLike = (c: Cell) => c instanceof Date || (typeof c === 'string' && /^\s*\d{1,2}[./]\d{1,2}[./]\d{2,4}\s*$/.test(c))
  let hdr = -1, best = 0
  for (let i = 0; i < Math.min(rows.length, 4); i++) { const cnt = rows[i].filter(dateLike).length; if (cnt > best) { best = cnt; hdr = i } }
  if (hdr < 0 || best < 1) return []
  const out: Record<string, unknown>[] = []
  rows[hdr].forEach((c, col) => {
    if (!dateLike(c)) return
    const date = toDate(c); if (!date) return
    // a date typed as 05.10 that Excel kept as 10 May: the other reading is offered too, and the match that exists decides
    const [y, m, d] = date.split('-').map(Number)
    const alt = c instanceof Date && d <= 12 && m !== d ? iso(y, d - 1, m) : null
    const list: { n: string; s: string; min: number | null }[] = []
    for (const r of rows.slice(hdr + 1)) {
      const nm = r[0]
      if (typeof nm !== 'string' || !(isPlayerName(nm) || /\(\s*U\s*-?\s*\d\d\s*\)/i.test(nm))) continue
      const st = str(r[col]).toUpperCase(), mn = num(r[col + 1])
      if (!st && !(mn && mn > 0)) continue
      list.push({ n: nm.trim(), s: st, min: mn == null ? null : Math.round(mn) })
    }
    if (list.length) out.push({ date, date_alt: alt, label: str(rows[hdr + 1]?.[col] ?? null).replace(/\s+/g, ' ') || null, rows: list })
  })
  return out
}

// ───────── Speed tests / Weight and height ─────────
function parseMeasures(wb: XLSX.WorkBook, path: string, set: 'speed' | 'weight'): Parsed {
  const season = seasonOf(path)
  const byName = new Map<string, { date: string; metric: string; value: number }[]>()
  const notes: string[] = []
  const profile: { name: string; foot: string | null; district: string | null }[] = []
  let n = 0
  for (const name of wb.SheetNames) {
    const rows = sheetRows(wb, name)
    if (rows.length < 2) continue
    if (set === 'weight' && /foot/i.test(name)) { // the "Foot" sheet: preferred foot, foot size, hand size, district
      const hdr = rows.findIndex(r => r.some(c => typeof c === 'string' && /foot/i.test(c)))
      if (hdr < 0) continue
      const h = rows[hdr].map(c => str(c).toLowerCase())
      const cFoot = h.findIndex(s => /^foot$|preferred|strong/.test(s)), cSize = h.findIndex(s => /foot\s*size|shoe/.test(s)), cHand = h.findIndex(s => /hand/.test(s)), cDist = h.findIndex(s => /district/.test(s))
      const date = toDate(rows[hdr].find(c => c instanceof Date) ?? null) ?? toDate(rows[hdr + 1]?.find(c => c instanceof Date) ?? null)
      for (const r of rows.slice(hdr + 1)) {
        if (!isPlayerName(r[0])) continue
        const foot = str(cFoot >= 0 ? r[cFoot] : null).toLowerCase()
        profile.push({ name: str(r[0]), foot: /^l/.test(foot) ? 'left' : /^r/.test(foot) ? 'right' : /both|two|ambi/.test(foot) ? 'both' : null, district: str(cDist >= 0 ? r[cDist] : null) || null })
        if (date) {
          const list = byName.get(str(r[0])) ?? []
          const sz = num(cSize >= 0 ? r[cSize] : null), hd = num(cHand >= 0 ? r[cHand] : null)
          if (sz != null && sz > 20 && sz < 60) { list.push({ date, metric: 'shoe_size', value: sz }); n++ }
          if (hd != null && hd > 0) { list.push({ date, metric: 'hand_size', value: hd }); n++ }
          byName.set(str(r[0]), list)
        }
      }
      continue
    }
    // header row: the one holding "Date" (or the 10m/Weight labels)
    let hdr = rows.findIndex(r => r.some(c => typeof c === 'string' && /^date/i.test(c.trim())))
    if (hdr < 0) hdr = rows.findIndex(r => r.some(c => typeof c === 'string' && /10\s*m|weight|height/i.test(c)))
    if (hdr < 0) { notes.push(`${name}: no header`); continue }
    const h = rows[hdr]
    // groups: a date column followed by metric columns, repeating
    const groups: { dateCol: number; metrics: { col: number; metric: string }[] }[] = []
    h.forEach((c, col) => {
      const s = str(c).toLowerCase()
      const isDate = c instanceof Date || /^date/.test(s) || (typeof c === 'number' && c > 20000)
      if (isDate) { groups.push({ dateCol: col, metrics: [] }); return }
      const g = groups[groups.length - 1]; if (!g) return
      const metric = set === 'speed'
        ? (/10/.test(s) ? 'sprint_10m' : /20/.test(s) ? 'sprint_20m' : /30/.test(s) ? 'sprint_30m' : null)
        : (/weight|kg/.test(s) ? 'weight_kg' : /height|cm|\bm\b/.test(s) ? 'height_cm' : null)
      if (metric) g.metrics.push({ col, metric })
    })
    if (!groups.length) { notes.push(`${name}: no columns`); continue }
    // the date of each group: a real date in the header, else in the row under it, else the file's season
    const dates = groups.map(g => {
      const hd = toDate(h[g.dateCol], { season })
      if (hd) return hd
      for (const r of rows.slice(hdr + 1, hdr + 3)) { const d = toDate(r[g.dateCol], { season }); if (d) return d }
      return null
    })
    for (const r of rows.slice(hdr + 1)) {
      if (!isPlayerName(r[0])) continue
      const list = byName.get(str(r[0])) ?? []
      groups.forEach((g, gi) => {
        const date = toDate(r[g.dateCol], { season }) ?? dates[gi]
        if (!date) return
        for (const { col, metric } of g.metrics) {
          let v = num(r[col]); if (v == null) continue
          if (metric === 'height_cm' && v < 3) v = Math.round(v * 1000) / 10 // "1,41m" → 141 cm
          if (metric === 'height_cm' && v > 250) v = v / 10 // mm
          if (metric.startsWith('sprint') && (v <= 0 || v > 30)) continue
          list.push({ date, metric, value: v }); n++
        }
      })
      byName.set(str(r[0]), list)
    }
  }
  return { payload: { metric_set: set, rows: [...byName].map(([name, values]) => ({ name, values })), profile }, rows: n, notes }
}
export const parseSpeed = (wb: XLSX.WorkBook, path: string) => parseMeasures(wb, path, 'speed')
export const parseWeight = (wb: XLSX.WorkBook, path: string) => parseMeasures(wb, path, 'weight')

// ───────── Match Control - Stats ─────────
/** one match header: "50 VS L'AVENIR FA U13 (16-0)", "12TH SEPTEMBER", "VS HOPE FTC(5-2)", "1-2 SINA GERARD D2 (H) 9H20" */
export function parseMatchHeader(s: string, season: [number, number] | null) {
  let t = s.replace(/\s+/g, ' ').trim()
  // "12TH SEPTEMBER": a day, not a match number
  const dayMonth = /^(\d{1,2})\s*(?:st|nd|rd|th)?\s+([A-Za-z]+)/i.exec(t)
  if (dayMonth && monthIndex(dayMonth[2]) != null) {
    const date = toDate(t, { season })
    if (date) return { number: null, opponent: null, date, goals_for: null, goals_against: null, venue: null }
  }
  const ord = /^(\d+)\s*(?:st|nd|rd|th)\b/i.exec(t) ?? /^(\d+)\s*(?:vs|v\.)/i.exec(t) ?? /^(\d+)\s*-\s*(?!\d)/.exec(t) // "6 - (A) MARINES U20 (2-1)"; "1-2 SINA" is a score
    ?? /^(\d+)\s*\.\s+(?=\d+\s*[-:]\s*\d+)/.exec(t) // "5. 2-4(MUSANZE U20)"
  let number: number | null = ord ? Number(ord[1]) : null
  if (ord) t = t.slice(ord[0].length).trim()
  const score = /\(\s*(\d+)\s*[-:]\s*(\d+)\s*\)/.exec(t) ?? /(?:^|\s)(\d+)\s*[-:]\s*(\d+)(?=\s|\(|$)/.exec(t)
  if (score) t = t.replace(score[0], ' ')
  t = t.replace(/\(\s*\d+\s*[-:]\s*\d+\s*\)/g, ' ').replace(/\s*\/\s*$/, '') // a second score (penalties) and a stray slash
  const venue = /\((H|A)\)/i.exec(t)?.[1]
  t = t.replace(/\((H|A)\)/ig, ' ').replace(/\b\d{1,2}H\d{0,2}\b/ig, ' ')
  const date = toDate(t, { season })
  let opponent: string | null = null
  const vs = /(?:^|\s)(?:vs|v\.)\s*(.+)$/i.exec(t)
  if (vs) opponent = vs[1]
  else if (!date) opponent = t
  if (opponent) opponent = opponent.trim().replace(/^\((.*)\)$/, '$1').replace(/\s+U\s*-?\d{2}\s*$/i, '').replace(/\s+/g, ' ').trim() || null
  if (opponent && /^(total|goals|assists)/i.test(opponent)) opponent = null
  return { number, opponent, date, goals_for: score ? Number(score[1]) : null, goals_against: score ? Number(score[2]) : null, venue: venue ? (venue.toUpperCase() === 'H' ? 'home' : 'away') : null }
}

export function parseMatchStats(wb: XLSX.WorkBook, path: string): Parsed {
  const season = seasonOf(path)
  const comp = /\/Matches\/([^/]+)\//i.exec(path)?.[1]
  const competition = comp ? comp[0].toUpperCase() + comp.slice(1).toLowerCase() : 'Friendly'
  const matches: Record<string, unknown>[] = []
  const rowsOut: { name: string; stats: { m: number; goals: number; assists: number; yc: number; rc: number }[] }[] = []
  const notes: string[] = []
  let n = 0
  // the sheet of this team: the one named after its age group when there are several (a copy of last season may sit beside it)
  const age = /\bU\s*-?(\d{2})\b/i.exec(path)?.[1]
  const candidates = wb.SheetNames.filter(nm => sheetRows(wb, nm).length >= 3)
  const own = age ? candidates.find(nm => new RegExp('U\\s*-?' + age, 'i').test(nm)) : undefined
  const sheets = own ? [own] : candidates // a competition played in stages has one sheet per stage: all of them, in order
  if (candidates.length > 1) notes.push(`${candidates.length} sheets, read ${sheets.map(x => '"' + x + '"').join(', ')}`)
  for (const name of sheets) {
    const rows = sheetRows(wb, name)
    // header row: match titles; the row under it names Goals / Assists / YC / RC per match
    let hdr = -1
    for (let i = 0; i < Math.min(rows.length, 5); i++) if (rows[i + 1]?.filter(c => typeof c === 'string' && /goal|assist|yc|yellow|rc|red/i.test(c)).length >= 4) { hdr = i; break }
    if (hdr < 0) { notes.push(`${name}: no match header`); continue }
    const sub = rows[hdr + 1]
    const cols: { m: number; col: number; k: 'goals' | 'assists' | 'yc' | 'rc' }[] = []
    let current = -1
    // a block of leftover columns after a wide gap (two empty match groups) is a template remnant, not this competition
    let gap = 0, stop = false
    rows[hdr].forEach((c, col) => {
      if (stop) return
      // an empty header cell counts whether or not the row under it still carries Goals / Assists labels
      if (col > 0 && (c == null || c === '')) gap++; else gap = 0
      if (gap >= 12 && matches.length) { stop = true; return } // three empty match groups: what follows is a remnant of another sheet
      if (c != null && c !== '' && col > 0 && !/^total/i.test(str(c))) {
        const h = c instanceof Date ? { number: null, opponent: null, date: toDate(c), goals_for: null, goals_against: null, venue: null } : parseMatchHeader(str(c), season)
        // a header is a match if it names an opponent or a date (totals columns have neither)
        if (h.opponent || h.date) {
          // a header with neither a number nor a date is identified by its place in the file (the columns run in match order)
          matches.push({ ...h, number: h.number ?? (h.date ? null : matches.length + 1) })
          current = matches.length - 1
        } else current = -1
      }
      if (current < 0 || col === 0) return
      const s = str(sub[col]).toLowerCase()
      const k = /goal/.test(s) ? 'goals' : /assist/.test(s) ? 'assists' : /yellow|^yc/.test(s) ? 'yc' : /red|^rc/.test(s) ? 'rc' : null
      // a match has one column of each kind: a second "Goals" with no header of its own is the totals block that follows the last match
      if (k && cols.some(x => x.m === current && x.k === k)) { current = -1; return }
      if (k) cols.push({ m: current, col, k })
    })
    for (const r of rows.slice(hdr + 2)) {
      if (!isPlayerName(r[0])) continue
      const by = new Map<number, { m: number; goals: number; assists: number; yc: number; rc: number }>()
      for (const { m, col, k } of cols) {
        const v = num(r[col]); if (v == null) continue
        const st = by.get(m) ?? { m, goals: 0, assists: 0, yc: 0, rc: 0 }; st[k] = Math.round(v); by.set(m, st)
      }
      const stats = [...by.values()]
      rowsOut.push({ name: str(r[0]), stats }); n += stats.length
    }
  }
  return { payload: { competition, matches, rows: rowsOut }, rows: n, notes }
}

// ───────── Squad board ─────────
export function parseSquad(wb: XLSX.WorkBook): Parsed {
  const out: { name: string; slot: number }[] = []
  let slot = 0
  for (const name of wb.SheetNames) {
    const rows = sheetRows(wb, name)
    for (const r of rows) for (const c of r) {
      if (!isPlayerName(c)) continue
      const s = str(c)
      if (/\b(U\s*-?\d{2}|squad|season|division)\b/i.test(s)) continue
      slot++; out.push({ name: s, slot })
    }
  }
  return { payload: { rows: out }, rows: out.length, notes: [] }
}

// ───────── Evaluations - Tony EFP ─────────
export function parseEvaluations(wb: XLSX.WorkBook, path: string): Parsed {
  const season = seasonOf(path)
  const label = season ? `${season[0]}-${season[1]}` : null
  const out: { name: string; dob: string | null; grade: string | null; note: string | null }[] = []
  const notes: string[] = []
  for (const name of wb.SheetNames) {
    const rows = sheetRows(wb, name)
    if (rows.length < 2) continue
    let hdr = rows.findIndex(r => r.some(c => typeof c === 'string' && /evaluation|birth/i.test(c)))
    if (hdr < 0) hdr = 0
    const h = rows[hdr].map(c => str(c).toLowerCase())
    const dobCol = h.findIndex(s => /birth|dob/.test(s)), gradeCol = h.findIndex(s => /evaluation|grade/.test(s))
    const noteCol = h.findIndex((s, i) => i > Math.max(dobCol, gradeCol) && /note|comment|remark|observation/.test(s))
    for (const r of rows.slice(hdr + 1)) {
      if (!isPlayerName(r[0])) continue
      const grade = str(r[gradeCol >= 0 ? gradeCol : 2]).toUpperCase().replace(/[^A-D]/g, '').slice(0, 1) || null
      const dob = toDate(r[dobCol >= 0 ? dobCol : 1]) ?? null
      const note = str(r[noteCol >= 0 ? noteCol : 3]) || null
      out.push({ name: str(r[0]), dob, grade, note })
    }
  }
  if (!label) notes.push('no season in the path')
  return { payload: { season: label, rows: out }, rows: out.length, notes }
}

// ───────── Finance ledgers (Finance Momo) ─────────
export function parseFinance(wb: XLSX.WorkBook, path: string): Parsed {
  const file = path.split('/').pop() ?? path
  const account = /andre/i.test(file) ? 'Andre' : /fabio/i.test(file) ? 'Fabio' : /car|gas|fuel/i.test(file) ? 'Car & fuel' : 'TRW MoMo'
  const sheets: { name: string; rows: Record<string, unknown>[] }[] = []
  const notes: string[] = []
  let n = 0
  for (const name of wb.SheetNames) {
    const rows = sheetRows(wb, name)
    const hdr = rows.findIndex(r => r.some(c => typeof c === 'string' && /^date\b/i.test(c.trim())) && r.some(c => typeof c === 'string' && /^(out|in|expense|income|debit|credit)\b/i.test(c.trim())))
    if (hdr < 0) continue // a summary sheet
    const h = rows[hdr].map(c => str(c).toLowerCase())
    const col = (re: RegExp) => h.findIndex(s => re.test(s))
    const cDate = col(/^date/), cOut = col(/^(out|expense|debit)/), cIn = col(/^(in|income|credit)\b/), cDesc = col(/desc/), cType = col(/^type/), cSub = col(/sub\s*-?\s*type/),
      cName = col(/^(name|payee|to|from|beneficiary)/), cInv = col(/invoice|receipt|ref/), cBal = col(/balance/)
    const yy = /\b(\d{2}|20\d{2})\b/.exec(name)?.[1]
    const yFile = /\b(20\d{2})\b/.exec(file)?.[1] ?? /\/(20\d{2})[^/]*\//.exec(path)?.[1]
    const year = yy ? (yy.length === 2 ? 2000 + Number(yy) : Number(yy)) : (yFile ? Number(yFile) : undefined)
    const sheetMonth = monthIndex(name) // a sheet "JAN 26" holds January 2026: a mistyped year or a swapped day/month is corrected to it
    let fixed = 0
    const out: Record<string, unknown>[] = []
    for (const r of rows.slice(hdr + 1)) {
      let date = toDate(r[cDate], { year })
      if (!date) continue
      if (sheetMonth != null && year) {
        const [dy, dm, dd] = date.split('-').map(Number)
        if (dy !== year || dm - 1 !== sheetMonth) {
          const day = dm - 1 !== sheetMonth && dd === sheetMonth + 1 && dm <= 31 ? dm : dd
          const last = new Date(Date.UTC(year, sheetMonth + 1, 0)).getUTCDate()
          date = iso(year, sheetMonth, Math.min(day, last)); fixed++
        }
      }
      const o = num(cOut >= 0 ? r[cOut] : null), i = num(cIn >= 0 ? r[cIn] : null)
      if (o == null && i == null) continue
      const inv = [cInv >= 0 ? r[cInv] : null, cInv >= 0 && /invoice|receipt|ref/.test(h[cInv + 1] ?? '') ? r[cInv + 1] : null].map(str).filter(Boolean).join(' ')
      out.push({ date, out: o ?? 0, in: i ?? 0, description: str(cDesc >= 0 ? r[cDesc] : null) || null, type: str(cType >= 0 ? r[cType] : null) || null,
        subtype: str(cSub >= 0 ? r[cSub] : null) || null, payee: str(cName >= 0 ? r[cName] : null) || null, invoice: inv || null, balance: num(cBal >= 0 ? r[cBal] : null) })
    }
    if (out.length) { sheets.push({ name: name.trim(), rows: out }); n += out.length }
    if (fixed) notes.push(`${name.trim()}: ${fixed} date(s) moved into the month of the sheet`)
  }
  if (!sheets.length) notes.push('no dated rows found')
  return { payload: { file, account, sheets }, rows: n, notes }
}

// ───────── Weekly coordinator reports ─────────
export function parseWeekReport(wb: XLSX.WorkBook, path: string): Parsed {
  const year = Number(/\/(\d{4})\//.exec(path)?.[1] ?? new Date().getFullYear())
  const out: Record<string, unknown>[] = []
  const notes: string[] = []
  for (const name of wb.SheetNames) {
    const rows = sheetRows(wb, name)
    const hdr = rows.findIndex(r => r.some(c => typeof c === 'string' && /activity/i.test(c)) && r.some(c => typeof c === 'string' && /date|time/i.test(c)))
    if (hdr < 0) continue
    const h = rows[hdr].map(c => str(c).toLowerCase())
    const col = (re: RegExp) => h.findIndex(s => re.test(s))
    const cDate = col(/^date/), cLoc = col(/location|place/), cContact = col(/contact/), cTime = col(/^time/), cAct = col(/activity/), cStatus = col(/status/), cFb = col(/feedback|remark/), cStaff = col(/staff|responsible/)
    let day: string | null = null
    for (const r of rows.slice(hdr + 1)) {
      const d = toDate(cDate >= 0 ? r[cDate] : null, { year })
      if (d) day = d
      const activity = str(cAct >= 0 ? r[cAct] : null)
      if (!day || !activity) continue
      out.push({ day, time: str(cTime >= 0 ? r[cTime] : null) || null, location: str(cLoc >= 0 ? r[cLoc] : null) || null, contact: str(cContact >= 0 ? r[cContact] : null) || null,
        activity, status: str(cStatus >= 0 ? r[cStatus] : null) || null, feedback: str(cFb >= 0 ? r[cFb] : null) || null, staff: str(cStaff >= 0 ? r[cStaff] : null) || null })
    }
  }
  if (!out.length) notes.push('no day sheets recognised')
  return { payload: { rows: out }, rows: out.length, notes }
}

// ───────── Word documents ─────────
/** the text of a .docx: table cells separated by " | ", one line per paragraph */
export async function docxText(bytes: Uint8Array): Promise<string> {
  const { unzipSync, strFromU8 } = await import('npm:fflate@0.8.2') // loaded only when a Word file is read
  const files = unzipSync(bytes, { filter: f => f.name === 'word/document.xml' })
  const doc = files['word/document.xml']
  if (!doc) throw new Error('not a Word document')
  const xml = strFromU8(doc)
  return xml.replace(/<w:tab\b[^>]*\/>/g, ' ').replace(/<\/w:tc>/g, ' | ').replace(/<\/w:(p|tr)>/g, '\n').replace(/<[^>]+>/g, '')
    .replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&#(\d+);/g, (_m, n) => String.fromCharCode(Number(n)))
    .replace(/[ \t]+/g, ' ').replace(/\n\s*\n+/g, '\n')
}

// ───────── Match report (PDF) ─────────
/** The date cell of a match report, as people type it: "12.09.2026-09:00", "20 June 2026 (15h00)", "13/june 2026 (11h00)",
 *  "07th November, 207 (02PM)". The year is taken from the season when it is missing or mistyped. A date outside the season
 *  or after today is not a date; `alt` is the same day in the month of the folder the report is filed in, when that differs. */
export function reportDate(cell: string, path: string, today = new Date()): { date: string | null; alt: string | null; kickoff: string | null } {
  const season = seasonOf(path)
  const folderMonth = (() => { const m = /\/\s*\d{0,2}\s*[.\-]?\s*([A-Za-z]{3,})\s*\/[^/]*$/.exec(path); return m ? monthIndex(m[1]) : null })()
  const num = /(\d{1,2})\s*[./-]\s*(\d{1,2})\s*[./-]\s*(\d{2,4})/.exec(cell)
  const txt = num ? null : /(\d{1,2})\s*(?:st|nd|rd|th)?[\s/.,-]*([A-Za-z]{3,})[\s/.,-]*(\d{2,4})?/.exec(cell)
  let day: number | null = null, mon: number | null = null, typed: number | null = null, rest = cell
  if (num) { day = Number(num[1]); mon = Number(num[2]) - 1; typed = Number(num[3].length === 2 ? '20' + num[3] : num[3]); rest = cell.slice(num.index + num[0].length) }
  else if (txt && monthIndex(txt[2]) != null && monthIndex(txt[2])! >= 0) { day = Number(txt[1]); mon = monthIndex(txt[2]); typed = txt[3] ? Number(txt[3].length === 2 ? '20' + txt[3] : txt[3]) : null; rest = cell.slice(txt.index + txt[0].length) }
  const tomorrow = new Date(today.getTime() + 86400000)
  const limit = iso(tomorrow.getUTCFullYear(), tomorrow.getUTCMonth(), tomorrow.getUTCDate())
  const build = (m: number | null): string | null => {
    if (day == null || m == null || m < 0 || m > 11 || day < 1 || day > 31) return null
    const y = season ? yearFor(season, m) : (typed && typed > 2000 && typed < 2100 ? typed : null)
    if (y == null || new Date(Date.UTC(y, m, day)).getUTCDate() !== day) return null
    const d = iso(y, m, day)
    if (season && (d < `${season[0]}-08-01` || d > `${season[1]}-07-31`)) return null
    return d > limit ? null : d
  }
  const date = build(mon)
  const alt = folderMonth != null && folderMonth >= 0 && folderMonth !== mon ? build(folderMonth) : null
  // the hour: "-09:00", "(15h00)", "(02PM)", "11h"
  const h = /(\d{1,2})\s*(?:[:hH]\s*(\d{2}))?\s*(am|pm)?/i.exec(rest.replace(/^[\s,\-(]+/, ''))
  let kickoff: string | null = null
  if (h && (h[2] != null || h[3] != null || /^[\s,\-(]*\d{1,2}\s*[hH]\b/.test(rest))) {
    let hh = Number(h[1]); const ap = h[3]?.toLowerCase()
    if (ap === 'pm' && hh < 12) hh += 12; if (ap === 'am' && hh === 12) hh = 0
    if (hh < 24) kickoff = `${pad(hh)}:${h[2] ?? '00'}`
  }
  return { date, alt, kickoff }
}

/** The header table of a match report: "GAME TONY U20 X Ntwari FA … HALF TIME 2-0 … DATE / HOUR 12.09.2026-09:00 FINAL SCORE 2-0" */
export function parseMatchReport(text: string, path = ''): Parsed {
  const t = text.replace(/[‐-―−]/g, '-').replace(/\s+/g, ' ')
  const notes: string[] = []
  const pair = (label: RegExp) => { const m = new RegExp(label.source + '\\s*:?\\s*(\\d{1,2})\\s*[-:xX]\\s*(\\d{1,2})(?!\\d)', 'i').exec(t); return m ? [Number(m[1]), Number(m[2])] as [number, number] : null }
  let final = pair(/FINAL\s*SCORE/), half = pair(/HALF\s*-?\s*TIME/)
  // the two sides, to know which number is Tony's
  const game = /\bGAME\s*:?\s*(.+?)\s+(?:FIXTURE|VENUE|HALF|DATE)\b/i.exec(t)?.[1] ?? ''
  const sides = game.split(/\s+(?:x|vs\.?|v\.?|-)\s+/i).map(x => x.trim()).filter(Boolean)
  const tonyFirst = sides.length < 2 || /\btony\b/i.test(sides[0]) || !/\btony\b/i.test(sides[1])
  if (!tonyFirst) { if (final) final = [final[1], final[0]]; if (half) half = [half[1], half[0]] }
  const cell = (/DATE\s*\/?\s*HOUR\s*:?\s*(.{0,48})/i.exec(t)?.[1] ?? '').replace(/\s*FINAL\s*SCORE.*$/i, '')
  const when = reportDate(cell, path)
  const venue = /\bVENUE\s*:?\s*(.+?)\s+(?:HALF|DATE|FINAL|FIXTURE)\b/i.exec(t)?.[1]?.trim() || null
  if (!final) notes.push('no final score in the report')
  if (cell.trim() && !when.date) notes.push(`date not read: "${cell.trim().slice(0, 40)}"`)
  return {
    payload: {
      goals_for: final?.[0] ?? null, goals_against: final?.[1] ?? null, ht_for: half?.[0] ?? null, ht_against: half?.[1] ?? null,
      tony_first: sides.length >= 2 ? tonyFirst : null, venue_name: venue && !/^n\/?a$/i.test(venue) ? venue.slice(0, 80) : null,
      date: when.date, date_alt: when.alt, kickoff: when.kickoff,
      // the side that is not Tony, as the report writes it
      opponent: (sides.length >= 2 ? (tonyFirst ? sides[1] : sides[0]) : '').replace(/\s+U\s*-?\d{2}\s*$/i, '').trim().slice(0, 80) || null,
    },
    rows: final ? 1 : 0, notes,
  }
}

// ───────── National Team workbook ─────────
// Two sheets, found by their headings and not by their place: one lists call-ups (Player · National team · Event ·
// From · To · Status · Notes · Link), one lists appearances (Player · Date · National team · Opponent · Competition ·
// Started · Minutes · Goals · Assists · Notes). The order of the columns and extra columns do not matter.
const NT_HEADER_ROWS = 12   // the header sits in the first rows, under a title at most
// each pattern matches a column heading, e.g. "Player name", "From (date)", "National team (U17/U20)"
const NT_COLUMNS: Record<string, RegExp> = {
  player: /^(player|name|full name)/i,                          // "Player", "Name"; not "Team name"
  nt_team: /(national|age group|category|^nt\b|selection)/i,    // "National team", "Age group"
  event: /(event|called for|tournament|camp|reason)/i,          // "Event", "Called for"
  started: /(started|starting|^xi\b)/i,                         // "Started", "Starting XI"; before "From" so "Started" is not a start date
  from: /^(from|start(?!ed|ing)|called on|call.?up date)/i,     // "From", "Start date"; not "Started"
  to: /^(to\b|until|end|back on|return)/i,                      // "To", "Until", "Back on"; not "Total"
  status: /^status/i,
  date: /^(date|match date|played on)/i,
  opponent: /(opponent|against|^vs)/i,
  competition: /(competition)/i,
  minutes: /^min/i,
  goals: /^goals?/i,
  assists: /^assists?/i,
  notes: /^(notes?|comments?|remarks?)/i,
  link: /(link|url|announcement)/i,
}
function ntSheet(rows: Row[]): { cols: Record<string, number>; body: Row[] } | null {
  // the header row names the player and a date: a sentence that starts with "Player" in a notes sheet is not one
  const at = rows.slice(0, NT_HEADER_ROWS).findIndex(r => r.some(c => NT_COLUMNS.player.test(str(c))) && r.some(c => NT_COLUMNS.from.test(str(c)) || NT_COLUMNS.date.test(str(c))))
  if (at < 0) return null
  const cols: Record<string, number> = {}
  rows[at].forEach((c, i) => {
    const h = str(c)
    const key = Object.keys(NT_COLUMNS).find(k => !(k in cols) && NT_COLUMNS[k].test(h))
    if (h && key) cols[key] = i
  })
  return { cols, body: rows.slice(at + 1) }
}
export function parseNational(wb: XLSX.WorkBook): Parsed {
  const notes: string[] = []
  const callups: Record<string, unknown>[] = []
  const appearances: Record<string, unknown>[] = []
  for (const name of wb.SheetNames) {
    const sheet = ntSheet(sheetRows(wb, name))
    if (!sheet) continue
    const { cols, body } = sheet
    const cell = (r: Row, k: string) => (k in cols ? r[cols[k]] ?? null : null)
    const text = (r: Row, k: string) => str(cell(r, k))
    const isAppearances = 'date' in cols && !('from' in cols)
    if (!isAppearances && !('from' in cols)) { notes.push(`Sheet "${name}": no From or Date column, left out`); continue }
    for (const r of body) {
      const player = text(r, 'player')
      if (!player || /^(example|e\.g\.)/i.test(player)) continue
      if (isAppearances) {
        const date = toDate(cell(r, 'date'))
        if (!date) { notes.push(`Sheet "${name}": ${player} has no readable date`); continue }
        appearances.push({ player, date, nt_team: text(r, 'nt_team'), opponent: text(r, 'opponent'), competition: text(r, 'competition') || text(r, 'event'),
          started: text(r, 'started'), minutes: String(num(cell(r, 'minutes')) ?? ''), goals: String(num(cell(r, 'goals')) ?? ''), assists: String(num(cell(r, 'assists')) ?? ''), notes: text(r, 'notes') })
      } else {
        const from = toDate(cell(r, 'from'))
        if (!from) { notes.push(`Sheet "${name}": ${player} has no readable From date`); continue }
        callups.push({ player, nt_team: text(r, 'nt_team'), event: text(r, 'event'), from, to: toDate(cell(r, 'to')) ?? '', status: text(r, 'status'), notes: text(r, 'notes'), link: text(r, 'link') })
      }
    }
  }
  if (!callups.length && !appearances.length) notes.push('No call-ups or appearances found: the sheets need a "Player" column and a "From" or a "Date" column')
  return { payload: { callups, appearances }, rows: callups.length + appearances.length, notes }
}

export function parseWorkbook(kind: string, bytes: Uint8Array, path: string): Parsed {
  const wb = XLSX.read(bytes, { type: 'array', cellDates: true })
  switch (kind) {
    case 'presence': return parsePresence(wb, path)
    case 'speed': return parseSpeed(wb, path)
    case 'weight': return parseWeight(wb, path)
    case 'matchstats': return parseMatchStats(wb, path)
    case 'squad': return parseSquad(wb)
    case 'evaluations': return parseEvaluations(wb, path)
    case 'finance': return parseFinance(wb, path)
    case 'weekreport': return parseWeekReport(wb, path)
    case 'national': return parseNational(wb)
    default: throw new Error(`no parser for ${kind}`)
  }
}
