// Opens every screen at every size, measures what a person would trip over, and keeps a picture of each.
import fs from 'node:fs'
import { open, settle, close, APP, SIZES } from './lib.mjs'
const camp = '1dfcc207-7a6b-d5c8-b717-d5bd78846dc4'
const STAFF = ['/', '/review', '/assistant', '/scouting', '/scouting/plan', '/scouting/academies', '/scouting/camps', `/scouting/camps/${camp}`, '/scouting/finals', '/scouting/players', '/scouting/pool', '/scouting/coaches',
  '/squads', '/attendance', '/training', '/matches', '/physical', '/evaluations', '/national-team', '/player-files', '/staff-reports', '/finance', '/partners', '/transfers', '/club-portal',
  '/dashboards', '/reports', '/notifications', '/files', '/sync', '/users', '/settings']
const COACH = ['/', '/team', '/squad', '/schedule', '/camps', '/progress', '/updates']
const PUBLIC = ['/login', '/signup', '/join/p1']
const only = process.argv[2] ? process.argv[2].split(',') : null
const sizes = (process.argv[3] ?? 'phoneS,phone,tablet,desktop').split(',')
const outDir = process.argv[4] ?? '/opt/bench/shots/scan'
fs.mkdirSync(outDir, { recursive: true })

const measure = (vw) => {
  const seen = el => { const r = el.getBoundingClientRect(); const s = getComputedStyle(el); return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none' && Number(s.opacity) > 0.05 }
  const scrollsSideways = el => { for (let p = el.parentElement; p; p = p.parentElement) { const s = getComputedStyle(p); if (/(auto|scroll)/.test(s.overflowX) && p.scrollWidth > p.clientWidth + 1) return true; if (s.overflowX === 'hidden' && p !== document.body && p !== document.documentElement) return true } return false }
  const name = el => `${el.tagName.toLowerCase()}${el.getAttribute('data-tour') ? `[${el.getAttribute('data-tour')}]` : ''} "${(el.innerText || el.getAttribute('aria-label') || el.getAttribute('placeholder') || '').trim().replace(/\s+/g, ' ').slice(0, 40)}"`
  const all = [...document.querySelectorAll('body *')].filter(seen)
  const wide = all.filter(el => { const r = el.getBoundingClientRect(); return (r.right > vw + 1 || r.left < -1) && !scrollsSideways(el) && r.width < 3000 })
  const outer = wide.filter(el => !wide.includes(el.parentElement))
  const tappable = all.filter(el => el.matches('button, a[href], [role="button"], input:not([type="hidden"]), select, textarea, summary, label[for]'))
  const small = tappable.filter(el => { const r = el.getBoundingClientRect(); const inText = el.tagName === 'A' && getComputedStyle(el).display === 'inline'; const box = el.matches("input[type=checkbox],input[type=radio]"); return !inText && (box ? r.height < 24 : (r.height < 40 || r.width < 40)) && !el.closest('[data-tour-overlay]') })
  const tiny = all.filter(el => [...el.childNodes].some(n => n.nodeType === 3 && n.textContent.trim().length > 1) && parseFloat(getComputedStyle(el).fontSize) < 11.5)
  const zoom = all.filter(el => el.matches('input:not([type="checkbox"]):not([type="radio"]):not([type="range"]):not([type="file"]), select, textarea') && parseFloat(getComputedStyle(el).fontSize) < 16)
  const cut = all.filter(el => el.children.length === 0 && el.scrollWidth > el.clientWidth + 2 && getComputedStyle(el).overflow === 'hidden' && getComputedStyle(el).textOverflow !== 'ellipsis' && (el.innerText || '').trim().length > 3)
  return { sideways: Math.max(0, document.documentElement.scrollWidth - vw), wide: outer.length, wideEx: outer.slice(0, 4).map(name), small: small.length, smallSig: small.map(el => { const r = el.getBoundingClientRect(); return `${el.tagName.toLowerCase()}${el.type && el.tagName==='INPUT' ? ':'+el.type : ''} ${Math.round(r.width)}x${Math.round(r.height)} .${(el.className && el.className.baseVal === undefined ? el.className : '').toString().split(/\s+/).filter(c => /^(h-|w-|p-|px-|py-|text-|min-|size-)/.test(c)).join('.')}` }), smallEx: [...new Set(small.map(name))].slice(0, 6), tiny: tiny.length, tinyEx: [...new Set(tiny.map(name))].slice(0, 4), zoom: zoom.length, zoomEx: [...new Set(zoom.map(name))].slice(0, 3), cut: cut.length, cutEx: cut.slice(0, 3).map(name), height: document.documentElement.scrollHeight }
}

const rows = []
for (const [who, routes] of [['owner', STAFF], ['coach', COACH], [null, PUBLIC]]) {
  for (const size of sizes) {
    const page = await open(who, size)
    for (const route of routes) {
      const key = `${who ?? 'public'}${route === '/' ? '/home' : route}`.replace(/\//g, '_').replace(camp, 'id')
      if (only && !only.some(o => key.includes(o))) continue
      page.errors.length = 0
      await page.goto(APP + route).catch(() => {})
      await settle(page)
      const m = await page.evaluate(measure, SIZES[size].width).catch(e => ({ error: String(e) }))
      await page.screenshot({ path: `${outDir}/${key}.${size}.png`, fullPage: size !== 'desktop', clip: undefined }).catch(() => {})
      rows.push({ key, size, ...m, errors: page.errors.slice(0, 3) })
    }
    await page.context().close()
  }
}
fs.writeFileSync(`${outDir}/report.json`, JSON.stringify(rows, null, 1))
const touch = rows.filter(r => r.size !== 'desktop')
console.log(`screens×sizes: ${rows.length} | sideways scroll: ${rows.filter(r => r.sideways > 1).length} | with wide parts: ${rows.filter(r => r.wide).length} | touch screens with small targets: ${touch.filter(r => r.small).length} (${touch.reduce((s, r) => s + r.small, 0)} targets) | tiny text: ${rows.filter(r => r.tiny).length} | zooming fields: ${touch.filter(r => r.zoom).length} | errors: ${rows.filter(r => r.errors?.length).length}`)
await close()
