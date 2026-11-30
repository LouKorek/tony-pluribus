// The parts of the system that are not a screen of their own: menu, panels, lists that open, the chat with an answer, tours, night mode, a phone on its side.
import fs from 'node:fs'
import { open, settle, close, APP, SIZES } from './lib.mjs'
const size = process.argv[2] ?? 'phoneS'
const out = `/opt/bench/shots/extras`; fs.mkdirSync(out, { recursive: true })
const shot = (page, name) => page.screenshot({ path: `${out}/${name}.${size}.png` })
const skipTour = async page => { await page.waitForTimeout(1300); const t = page.locator('[role="dialog"] >> text=/Skip tour|Simbuka/').first(); if (await t.count()) await t.click().catch(() => {}) ; await page.waitForTimeout(200) }
const go = async (page, route) => { await page.goto(APP + route); await settle(page); await skipTour(page) }
const log = []
const step = async (name, fn) => { try { await fn() } catch (e) { log.push(`${name}: ${String(e).slice(0, 160)}`) } }

let page = await open('owner', size)
await step('menu', async () => { await go(page, '/'); await page.click('[aria-label="Open menu"]'); await page.waitForTimeout(300); await shot(page, '01-menu'); await page.locator('[data-tour="project-box"]').last().click(); await page.waitForTimeout(250); await shot(page, '02-menu-season'); await page.keyboard.press('Escape'); await page.evaluate(() => document.querySelector('[data-tour="nav"]').scrollTo(0, 9999)); await page.waitForTimeout(200); await shot(page, '03-menu-bottom'); await page.click('[aria-label="Close menu"]') })
await step('bell', async () => { await go(page, '/'); await page.locator('header [data-tour="bell"]').click(); await page.waitForTimeout(300); await shot(page, '04-bell') })
await step('multiselect', async () => { await go(page, '/scouting/camps'); await page.locator('main button[aria-haspopup="listbox"]').first().click(); await page.waitForTimeout(250); await shot(page, '05-multiselect') })
await step('assistant', async () => {
  await go(page, '/assistant'); await shot(page, '06-assistant-empty')
  await page.fill('textarea', 'כמה שחקנים פעילים יש בכל קבוצה? תציג טבלה וגרף'); await shot(page, '07-assistant-typed')
  await page.click('button[aria-label="Send"]'); await page.waitForTimeout(3500); await settle(page)
  const box = page.locator('[data-tour="chat"] > div').first()
  const h = await box.evaluate(el => el.scrollHeight); const vh = await box.evaluate(el => el.clientHeight)
  let n = 0; for (let y = 0; y < h && n < 8; y += Math.round(vh * 0.9)) { await box.evaluate((el, y) => el.scrollTo(0, y), y); await page.waitForTimeout(200); n += 1; await shot(page, `08-assistant-answer-${n}`) }
  await page.click('button[aria-label="Conversations"]'); await page.waitForTimeout(300); await shot(page, '09-assistant-threads')
})
await step('tour', async () => { await page.goto(APP + '/squads'); await settle(page); await page.waitForTimeout(1500); if (!(await page.locator('text=Skip tour').count())) await page.locator('header [data-tour="help"]').click(); await page.waitForTimeout(500); await shot(page, '10-tour-1'); await page.locator('button:has-text("Next")').click(); await page.waitForTimeout(600); await shot(page, '11-tour-2'); await page.locator('button:has-text("Next")').click(); await page.waitForTimeout(600); await shot(page, '12-tour-3') })
await step('match', async () => { await go(page, '/matches'); await page.locator('main tbody tr').first().click({ position: { x: 40, y: 10 } }); await page.waitForTimeout(500); await shot(page, '13-match'); await page.locator('[role="dialog"] .overflow-y-auto').first().evaluate(el => el.scrollTo(0, 500)); await page.waitForTimeout(200); await shot(page, '14-match-2') })
await step('player', async () => { await go(page, '/scouting/players'); await page.locator('main tbody tr').first().click({ position: { x: 40, y: 10 } }); await page.waitForTimeout(600); await shot(page, '15-player'); await page.locator('[role="dialog"] .overflow-y-auto').first().evaluate(el => el.scrollTo(0, 99999)); await page.waitForTimeout(200); await shot(page, '16-player-end') })
await step('campsheet', async () => { await go(page, '/scouting/camps/1dfcc207-7a6b-d5c8-b717-d5bd78846dc4'); await page.evaluate(() => { const t = document.querySelector('main table.min-w-\\[1280px\\]') ?? [...document.querySelectorAll('main table')].pop(); t.scrollIntoView({ block: 'start' }); window.scrollBy(0, -70) }); await page.waitForTimeout(300); await shot(page, '17-campsheet'); await page.evaluate(() => { const t = [...document.querySelectorAll('main .scroll-x')].pop(); t.scrollLeft = 300 }); await page.waitForTimeout(300); await shot(page, '18-campsheet-scrolled') })
await step('night', async () => { await go(page, '/'); await page.locator('header [data-tour="theme"]').click(); await page.waitForTimeout(300); await shot(page, '19-night-home'); await go(page, '/attendance'); await shot(page, '20-night-attendance'); await go(page, '/assistant'); await shot(page, '21-night-assistant'); await page.locator('header [data-tour="theme"]').click() })
await page.context().close()

page = await open('coach', size)
await step('coach', async () => {
  await go(page, '/team'); await page.locator('[data-tour="squad-list"] button').first().click(); await page.waitForTimeout(500); await shot(page, '22-coach-player'); await page.keyboard.press('Escape')
  await page.locator('[data-tour="add-player"]').click(); await page.waitForTimeout(500); await shot(page, '23-coach-add-player'); await page.locator('[role="dialog"] .overflow-y-auto').first().evaluate(el => el.scrollTo(0, 99999)); await page.waitForTimeout(200); await shot(page, '24-coach-add-player-end'); await page.keyboard.press('Escape')
  await go(page, '/team?tab=training'); await shot(page, '25-coach-training'); const b = page.locator('[data-tour="log-session"]'); if (await b.count()) { await b.click(); await page.waitForTimeout(500); await shot(page, '26-coach-log-session'); await page.keyboard.press('Escape') }
  await go(page, '/team?tab=matches'); await shot(page, '27-coach-matches'); await go(page, '/team?tab=academy'); await shot(page, '28-coach-academy')
  await go(page, '/updates'); await page.locator('[data-tour="notif-settings"]').click(); await page.waitForTimeout(500); await shot(page, '29-coach-notif-settings')
})
await page.context().close()

// a phone on its side
if (size.startsWith('phone')) {
  const s = SIZES[size]; const land = { viewport: { width: s.height, height: s.width } }
  page = await open('owner', size, land)
  await step('landscape', async () => { await go(page, '/'); await shot(page, '30-side-home'); await go(page, '/assistant'); await shot(page, '31-side-assistant'); await go(page, '/finance'); await page.locator('[data-tour="page-actions"] button').first().click(); await page.waitForTimeout(400); await shot(page, '32-side-dialog') })
  await page.context().close()
}
console.log(log.length ? log.join('\n') : 'all parts opened')
await close()
