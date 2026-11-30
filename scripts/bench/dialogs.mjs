// Opens every window a screen can open (forms, cards, menus) and keeps a picture and a measure of each.
import fs from 'node:fs'
import { open, settle, close, APP, SIZES } from './lib.mjs'
const camp = '1dfcc207-7a6b-d5c8-b717-d5bd78846dc4'
const STAFF = ['/', '/review', '/assistant', '/scouting', '/scouting/plan', '/scouting/academies', '/scouting/camps', `/scouting/camps/${camp}`, '/scouting/finals', '/scouting/players', '/scouting/pool', '/scouting/coaches',
  '/squads', '/attendance', '/training', '/matches', '/physical', '/evaluations', '/national-team', '/player-files', '/staff-reports', '/finance', '/partners', '/transfers', '/club-portal',
  '/dashboards', '/reports', '/notifications', '/files', '/sync', '/users', '/settings']
const COACH = ['/', '/team', '/squad', '/schedule', '/camps', '/progress', '/updates']
const size = process.argv[2] ?? 'phone'
const only = process.argv[3] ? process.argv[3].split(',') : null
const outDir = process.argv[4] ?? `/opt/bench/shots/dialogs`
fs.mkdirSync(outDir, { recursive: true })
const SKIP = /switch|make current|set as|activate|archive|restore|^.{0,2}$|^\W*\d+\W*$|look again|delete|remove|sign out|sync now|reconcile|re-read|full scan|publish|save|approve|reject|lock|unlock|export|download|print|copy|share|send|skip|next|back|done|mark all|install|select all|clear/i
const measureDialog = (vw) => {
  const d = [...document.querySelectorAll('[role="dialog"][aria-modal="true"]')].pop()
  if (!d) return null
  const vh = window.innerHeight
  const panel = d.matches('.fixed') ? ([...d.children].find(c => !c.className.toString().includes('absolute inset-0') && c.getBoundingClientRect().height > 60) ?? d) : d
  const r = panel.getBoundingClientRect()
  const seen = el => { const b = el.getBoundingClientRect(); return b.width > 0 && b.height > 0 }
  const tapp = [...d.querySelectorAll('button, a[href], input:not([type=hidden]), select, textarea')].filter(seen)
  const small = tapp.filter(el => { const b = el.getBoundingClientRect(); const box = el.matches('input[type=checkbox],input[type=radio]'); return box ? b.height < 20 : (b.height < 40 || b.width < 40) })
  const off = tapp.filter(el => { const b = el.getBoundingClientRect(); return b.right > vw + 1 || b.left < -1 })
  const zoom = tapp.filter(el => el.matches('input:not([type=checkbox]):not([type=radio]),select,textarea') && parseFloat(getComputedStyle(el).fontSize) < 16)
  return { title: d.getAttribute('aria-label') || d.querySelector('h2')?.innerText || '', w: Math.round(r.width), h: Math.round(r.height), top: Math.round(r.top), bottom: Math.round(vh - r.bottom), small: small.length, smallEx: [...new Set(small.map(e => (e.innerText || e.getAttribute('aria-label') || e.tagName).trim().slice(0, 24)))].slice(0, 5), off: off.length, zoom: zoom.length, sideways: Math.max(0, document.documentElement.scrollWidth - vw) }
}
const rows = []
for (const [who, routes] of [['owner', STAFF], ['coach', COACH]]) {
  const page = await open(who, size)
  for (const route of routes) {
    const key = `${who}${route === '/' ? '/home' : route}`.replace(/\//g, '_').replace(camp, 'id')
    if (only && !only.some(o => key.includes(o))) continue
    await page.goto(APP + route).catch(() => {}); await settle(page)
    // a tour that starts by itself is closed first (and photographed once)
    const closeTour = async (shot) => { const t = page.locator('[role="dialog"][aria-modal="true"] >> text=/Skip tour|Simbuka/').first(); if (await t.count()) { if (shot) { await page.screenshot({ path: `${outDir}/${key}.tour.${size}.png` }); rows.push({ key, opener: 'tour', ...(await page.evaluate(measureDialog, SIZES[size].width)) }) } await t.click().catch(() => {}); await page.waitForTimeout(150) } }
    await page.waitForTimeout(1200); await closeTour(true)
    const labels = await page.evaluate(() => {
      const seen = el => { const b = el.getBoundingClientRect(); return b.width > 0 && b.height > 0 }
      const btns = [...document.querySelectorAll('main button, main [role="button"]')].filter(seen)
      const out = []; const have = new Set()
      btns.forEach((b, i) => { const t = (b.innerText || b.getAttribute('aria-label') || b.getAttribute('title') || '').trim().replace(/\s+/g, ' ').slice(0, 40); const sig = t || b.className.toString().slice(0, 30); const inRow = !!b.closest('tbody, li, [data-row]'); if (b.closest('td') && /h-7|h-8/.test(b.className)) return; const card = !inRow && (b.innerText || '').length > 28 && b.className.toString().includes('text-left'); const k = inRow || card ? 'row:' + b.className.toString().replace(/bg-\S+|text-\S+/g, '').slice(0, 60) : sig.replace(/\d+/g, '#'); if (have.has(k)) return; have.add(k); out.push({ i, t, inRow }) })
      const rowsEl = [...document.querySelectorAll('main tbody tr')].filter(seen)
      return { btns: out.slice(0, 40), hasRow: rowsEl.length > 0 }
    })
    let n = 0
    const tryOpen = async (label, act) => {
      await act().catch(() => {})
      await page.waitForTimeout(450)
      const m = await page.evaluate(measureDialog, SIZES[size].width).catch(() => null)
      if (m) {
        n += 1
        await page.screenshot({ path: `${outDir}/${key}.${String(n).padStart(2, '0')}.${size}.png` })
        rows.push({ key, opener: label, n, ...m })
        // scroll the window to its end and look again: is the last button reachable?
        await page.keyboard.press('Escape'); await page.waitForTimeout(250)
        if (await page.evaluate(() => !!document.querySelector('[role="dialog"][aria-modal="true"]'))) { await page.goto(APP + route).catch(() => {}); await settle(page); await page.waitForTimeout(900); await closeTour(false) }
      } else if (page.url() !== APP + route) { await page.goto(APP + route).catch(() => {}); await settle(page); await page.waitForTimeout(900); await closeTour(false) }
    }
    for (const b of labels.btns) {
      if (SKIP.test(b.t)) continue
      await tryOpen(b.t || '(icon)', () => page.locator('main button, main [role="button"]').filter({ visible: true }).nth(b.i).click({ timeout: 1500 }))
    }
    if (labels.hasRow) await tryOpen('row', () => page.locator('main tbody tr').first().click({ timeout: 1500, position: { x: 60, y: 12 } }))
  }
  await page.context().close()
}
fs.writeFileSync(`${outDir}/report.json`, JSON.stringify(rows, null, 1))
console.log(`windows opened: ${rows.length}`)
for (const r of rows) console.log(`${r.key} | ${r.opener} | "${(r.title||'').slice(0,30)}" ${r.w}x${r.h} top ${r.top} | small ${r.small} ${JSON.stringify(r.smallEx)} | off ${r.off} | zoom ${r.zoom} | sideways ${r.sideways}`)
await close()
