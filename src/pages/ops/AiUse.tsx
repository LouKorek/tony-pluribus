// What the AI cost since the month began, for the owner and the admins: used, left of the amount they set, and
// where the month is heading. The figures are the system's own count of every request it sent.

import { useCallback, useEffect, useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import { Gauge } from 'lucide-react'
import { errMsg, supabase } from '../../lib/supabase'
import { Alert, Button, Field, Input, Modal, Stat, cx, scrollX } from '../../components/ui'

type Source = 'assistant' | 'documents'
interface Overview {
  since: string | null; today: string
  cycle: { starts: string; ends: string; days_left: number }
  budget: { monthly_usd: number; reset_day: number } | null
  used_usd: number; per_day_usd: number; forecast_usd: number; reached_on: string | null; today_usd: number; previous_usd: number; unpriced: number
  by_source: { source: Source; calls: number; tokens_in: number; tokens_out: number; usd: number; usd_each: number }[]
  by_day: { day: string; usd: number }[]
}

const SOURCE: Record<Source, [string, string]> = { assistant: ['Assistant', 'a question'], documents: ['Reading documents', 'a document'] }
const NEAR = 0.8          // from this share of the month's amount the bar turns to a warning
const FIRST_DAY = 1
const LAST_DAY = 28       // a day every month has
const BAR_HEIGHT = 56
const usd = (v: number, digits = 2) => '$' + v.toLocaleString('en-US', { minimumFractionDigits: digits, maximumFractionDigits: digits })
const day = (iso: string) => new Date(iso + 'T00:00:00').toLocaleDateString('en-GB', { day: 'numeric', month: 'short' })
const tone = (share: number | null) => (share === null ? 'bg-ink' : share >= 1 ? 'bg-danger' : share >= NEAR ? 'bg-warn' : 'bg-ink')

/** The button in the header of the assistant, and the panel it opens. */
export function AiUse() {
  const [data, setData] = useState<Overview | null>(null)
  const [params, setParams] = useSearchParams()
  const [open, setOpen] = useState(params.get('use') === '1')   // the notification about the budget opens the panel
  const load = useCallback(() => { supabase.rpc('ai_usage_overview').then(({ data }) => setData((data as Overview | null) ?? null)) }, [])
  useEffect(() => { load() }, [load])
  const close = () => { setOpen(false); if (params.has('use')) { params.delete('use'); setParams(params, { replace: true }) } }
  const share = data?.budget ? data.used_usd / data.budget.monthly_usd : null
  return (
    <>
      <Button data-tour="ai-use" className="max-sm:px-2.5" aria-label="AI use" onClick={() => { load(); setOpen(true) }}>
        <Gauge size={17} /><span className="hidden sm:inline">AI use</span>{data && <span className="font-normal text-muted">{share !== null ? `${Math.round(share * 100)}%` : usd(data.used_usd)}</span>}
        {share !== null && <span className="hidden h-1.5 w-12 overflow-hidden rounded-full bg-black/10 sm:block"><span className={cx('block h-full', tone(share))} style={{ width: `${Math.min(100, share * 100)}%` }} /></span>}
      </Button>
      {open && data && <Panel data={data} onClose={close} onSaved={load} />}
    </>
  )
}

function Panel({ data, onClose, onSaved }: { data: Overview; onClose: () => void; onSaved: () => void }) {
  const { budget, cycle } = data
  const [amount, setAmount] = useState(budget ? String(budget.monthly_usd) : '')
  const [reset, setReset] = useState(String(budget?.reset_day ?? FIRST_DAY))
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const share = budget ? data.used_usd / budget.monthly_usd : null
  const most = Math.max(...data.by_day.map(d => d.usd), 0)
  const counted = data.since !== null
  const resetDay = Number(reset)
  const valid = amount.trim() === '' || (Number(amount) > 0 && Number.isInteger(resetDay) && resetDay >= FIRST_DAY && resetDay <= LAST_DAY)
  const changed = amount.trim() !== (budget ? String(budget.monthly_usd) : '') || resetDay !== (budget?.reset_day ?? FIRST_DAY)
  async function save() {
    setBusy(true); setErr(null)
    const { error } = await supabase.rpc('ai_budget_set', { p_monthly_usd: amount.trim() === '' ? null : Number(amount), p_reset_day: resetDay })
    setBusy(false)
    if (error) return setErr(errMsg(error))
    onSaved()
  }
  return (
    <Modal open wide title="AI use" onClose={onClose} footer={<Button onClick={onClose}>Close</Button>}>
      <div className="space-y-5">
        <p className="text-sm text-muted">What the assistant and the reading of documents cost since {day(cycle.starts)}. The count starts again on {day(cycle.ends)}, in {cycle.days_left} day{cycle.days_left === 1 ? '' : 's'}.</p>
        {!counted && <Alert tone="info">Nothing was counted yet. The count begins with the next question to the assistant or the next document read.</Alert>}
        <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
          <Stat accent label="Used" value={usd(data.used_usd)} sub={share !== null ? `${Math.round(share * 100)}% of ${usd(budget!.monthly_usd, 0)} · today ${usd(data.today_usd)}` : `today ${usd(data.today_usd)}`} />
          <Stat label="Left" value={budget ? usd(Math.max(0, budget.monthly_usd - data.used_usd)) : '—'} sub={budget ? `until ${day(cycle.ends)}` : 'no amount set for the month'} />
          <Stat label="Heading to" value={usd(data.forecast_usd)} sub={`by ${day(cycle.ends)}, at ${usd(data.per_day_usd)} a day`} />
          <Stat label="Month before" value={data.since && data.since < cycle.starts ? usd(data.previous_usd) : '—'} sub={data.since && data.since < cycle.starts ? 'the whole month' : 'not counted yet'} />
        </div>
        {share !== null && (
          <div>
            <div className="h-2.5 overflow-hidden rounded-full bg-black/10" role="progressbar" aria-valuenow={Math.round(share * 100)} aria-valuemin={0} aria-valuemax={100} aria-label="Share of the month's amount used">
              <div className={cx('h-full rounded-full', tone(share))} style={{ width: `${Math.min(100, share * 100)}%` }} />
            </div>
            {share >= 1 ? <div className="mt-2"><Alert tone="warn">The amount set for the month was passed. Nothing stops: this is the amount you set, not the balance of the AI service.</Alert></div>
              : data.reached_on ? <div className="mt-2"><Alert tone="warn">At this pace the amount set for the month is reached on {day(data.reached_on)}, before the count starts again.</Alert></div>
              : <div className="mt-1.5 text-xs text-muted">At this pace the month ends within the amount you set.</div>}
          </div>
        )}

        {data.by_source.length > 0 && (
          <div ref={scrollX} data-pin="" className="scroll-x scroll-thin rounded-xl border border-line">
            <table className="w-full text-sm">
              <thead><tr className="border-b border-line bg-paper/70 text-left text-xs uppercase tracking-wide text-muted">
                {['What', 'Requests', 'Tokens read', 'Tokens written', 'Cost', 'Each'].map((h, i) => <th key={h} className={cx('whitespace-nowrap px-3 py-2.5 font-semibold', i > 0 && 'text-right')}>{h}</th>)}
              </tr></thead>
              <tbody>{data.by_source.map(s => (
                <tr key={s.source} className="border-b border-line last:border-0">
                  <td className="px-3 py-2 font-semibold">{SOURCE[s.source][0]}</td>
                  <td className="px-3 py-2 text-right tabular-nums">{s.calls.toLocaleString()}</td>
                  <td className="px-3 py-2 text-right tabular-nums">{s.tokens_in.toLocaleString()}</td>
                  <td className="px-3 py-2 text-right tabular-nums">{s.tokens_out.toLocaleString()}</td>
                  <td className="px-3 py-2 text-right font-semibold tabular-nums">{usd(s.usd)}</td>
                  <td className="px-3 py-2 text-right text-muted tabular-nums">{usd(s.usd_each, 3)} {SOURCE[s.source][1]}</td>
                </tr>))}</tbody>
            </table>
          </div>
        )}

        {most > 0 && (
          <div>
            <div className="label-caps mb-1.5 text-muted">Day by day</div>
            <div className="flex items-end gap-0.5" style={{ height: BAR_HEIGHT }}>
              {data.by_day.map(d => <div key={d.day} title={`${day(d.day)}: ${usd(d.usd)}`} className={cx('min-w-0 flex-1 rounded-t', d.usd > 0 ? 'bg-ink' : 'bg-black/10')} style={{ height: Math.max(2, (d.usd / most) * BAR_HEIGHT) }} />)}
            </div>
            <div className="mt-1 flex justify-between text-[11px] text-faint"><span>{day(cycle.starts)}</span><span>{day(data.today)}</span></div>
          </div>
        )}

        <div className="rounded-xl border border-line bg-paper/60 p-4">
          <div className="mb-3 text-sm font-semibold">The amount for a month</div>
          {err && <div className="mb-3"><Alert>{err}</Alert></div>}
          <div className="grid gap-3 sm:grid-cols-[1fr_1fr_auto] sm:items-start">
            <Field label="Amount, in US dollars" hint="For a month. Empty: no amount."><Input type="number" min={0} step="any" inputMode="decimal" value={amount} onChange={e => setAmount(e.target.value)} placeholder="200" /></Field>
            <Field label="The count starts again on day" hint={`Of every month, ${FIRST_DAY} to ${LAST_DAY}`} error={valid ? null : `Between ${FIRST_DAY} and ${LAST_DAY}`}><Input type="number" min={FIRST_DAY} max={LAST_DAY} value={reset} onChange={e => setReset(e.target.value)} /></Field>
            <div className="sm:pt-[27px]"><Button variant="primary" loading={busy} disabled={!valid || !changed} onClick={save}>Save</Button></div>
          </div>
          <p className="mt-3 text-xs text-muted">You hear when 80% of the amount is used and when it is passed. Nothing is stopped.</p>
        </div>

        <p className="text-xs text-muted">
          Counted by Tony Next from every request it sends to the AI service, at the published price of each model{data.since ? `, since ${day(data.since)}` : ''}.
          The balance itself is in the Claude Console, under Billing. Other uses of the same key are not counted here.
          {data.unpriced > 0 && ` ${data.unpriced} request${data.unpriced === 1 ? '' : 's'} used a model with no price listed, so ${data.unpriced === 1 ? 'its' : 'their'} cost is missing.`}
        </p>
      </div>
    </Modal>
  )
}
