import type { Progress } from './data'

/** Today's date (YYYY-MM-DD) in Kigali, where the academies train; n days back with daysAgo. */
export const today = () => new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Kigali' })
export const daysAgo = (n: number) => new Date(Date.parse(`${today()}T00:00:00Z`) - n * 86400000).toISOString().slice(0, 10)

/** The level bar: the next level to reach (the first one when the points are below every level) and how far along it is. */
export function levelBar(p: Progress) {
  const next = p.level ? p.level.next ?? null : p.levels?.[0] ?? null
  const base = p.level?.min_points ?? 0
  const pct = next ? Math.max(0, Math.min(100, Math.round(((p.points - base) / Math.max(1, next.min_points - base)) * 100))) : 100
  return { next, base, pct }
}
