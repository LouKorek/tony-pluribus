import { open, settle, close, APP } from './lib.mjs'
const [who, route, size = 'phoneS'] = process.argv.slice(2)
const page = await open(who, size); await page.goto(APP + route); await settle(page); await page.waitForTimeout(1500)
console.log(JSON.stringify(page.errors.slice(0, 5)))
await page.screenshot({ path: '/opt/bench/shots/one.png' }); await close()
