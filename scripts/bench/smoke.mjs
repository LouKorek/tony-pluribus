import { open, settle, close, APP } from './lib.mjs'
const page = await open(process.argv[2] ?? 'owner', process.argv[3] ?? 'phone')
await page.goto(APP + (process.argv[4] ?? '/'))
await settle(page, 1200)
await page.screenshot({ path: '/opt/bench/shots/smoke.png' })
console.log(page.url(), '|', (await page.title()), '| errors:', page.errors.slice(0, 5))
console.log((await page.locator('body').innerText()).slice(0, 400).replace(/\n+/g, ' | '))
await close()
