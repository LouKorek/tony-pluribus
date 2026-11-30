// When the AI service refuses a request, the reason is rarely the question or the document: the account is out of
// credit, the key was replaced, or the service is busy. This tells the three apart, with words a person can act on.

export type Refusal = { reason: 'credit' | 'key' | 'busy'; message: string }

const HTTP_UNAUTHORIZED = 401
const HTTP_PAYMENT = 402
const HTTP_FORBIDDEN = 403
const HTTP_TOO_MANY = 429
const HTTP_SERVER = 500
// what the service writes when the money is the reason, whatever status it answers with
const MONEY = /credit balance|billing|usage limits?|spend(ing)? limit/i

const MESSAGE: Record<Refusal['reason'], string> = {
  credit: 'The AI service is out of credit, or reached the spending limit set for it, so the assistant and the reading of documents are paused. The owner adds credit in the Claude Console, under Billing. Everything else in Tony Next works as usual.',
  key: 'The AI service no longer accepts its key, so the assistant and the reading of documents are paused until the owner sets a new key. Everything else in Tony Next works as usual.',
  busy: 'The AI service is busy right now. Ask again in a minute.',
}

/** the reason behind a refused request, or null when the request itself was the problem */
export function refusal(status: number, body: string): Refusal | null {
  const reason = status === HTTP_PAYMENT || MONEY.test(body) ? 'credit'
    : status === HTTP_UNAUTHORIZED || status === HTTP_FORBIDDEN ? 'key'
    : status === HTTP_TOO_MANY || status >= HTTP_SERVER ? 'busy'
    : null
  return reason ? { reason, message: MESSAGE[reason] } : null
}
