const MONTH_LENGTH = 'YYYY-MM'.length

/** Today's date (YYYY-MM-DD) in Rwanda, whatever the browser's time zone. */
export const today = () => new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Kigali' })
/** This month (YYYY-MM) in Rwanda. */
export const thisMonth = () => today().slice(0, MONTH_LENGTH)
