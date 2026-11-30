import { createRequire } from 'node:module'
const { chromium } = createRequire(import.meta.url)('playwright')
import { sessionFor } from './proxy-sign.mjs'
export const USERS = { owner: ['00000000-0000-0000-0000-0000000000c1', 'owner@x'], staff: ['00000000-0000-0000-0000-0000000000c2', 'staff@x'], coach: ['00000000-0000-0000-0000-0000000000c4', 'coach@x'] }
export const SIZES = { phoneS: { width: 360, height: 740 }, phone: { width: 390, height: 844 }, tablet: { width: 768, height: 1024 }, desktop: { width: 1366, height: 800 } }
export const APP = 'http://localhost:4173'
let browser
export async function open(user, size, extra = {}) {
  browser ??= await chromium.launch()
  const touch = size !== 'desktop'
  const ctx = await browser.newContext({ viewport: SIZES[size], deviceScaleFactor: 1, isMobile: touch, hasTouch: touch, serviceWorkers: 'block', ...extra })
  if (user) { const s = JSON.stringify(sessionFor(...USERS[user])); await ctx.addInitScript(v => { try { localStorage.setItem('sb-localhost-auth-token', v) } catch {} }, s) }
  const page = await ctx.newPage()
  page.errors = []
  page.on('pageerror', e => page.errors.push(String(e).slice(0, 200)))
  page.on('console', m => { if (m.type() === 'error' && !/websocket|WebSocket|realtime|favicon|Failed to load resource/.test(m.text())) page.errors.push(m.text().slice(0, 200)) })
  return page
}
/** the screen has its data: no spinner, and the network has been quiet for a moment */
export async function settle(page, ms = 500) {
  await page.waitForLoadState('domcontentloaded')
  for (let i = 0; i < 30; i++) { if (!(await page.locator('[data-loading]').count())) break; await page.waitForTimeout(250) }
  await page.waitForLoadState('networkidle', { timeout: 6000 }).catch(() => {})
  await page.waitForTimeout(ms)
}
export const close = () => browser?.close()
