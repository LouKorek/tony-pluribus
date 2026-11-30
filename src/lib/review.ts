import { useEffect, useState } from 'react'
import { supabase } from './supabase'

/** how many Review items wait for a decision: the menu badge and the Overview read it */
export function useReviewCount() {
  const [n, setN] = useState<{ open: number; urgent: number; by_area: Record<string, number> } | null>(null)
  useEffect(() => {
    const load = () => { supabase.rpc('review_counts').then(({ data }) => setN((data as { open: number; urgent: number; by_area: Record<string, number> }) ?? null)) }
    load()
    window.addEventListener('tonynext:review', load)
    return () => window.removeEventListener('tonynext:review', load)
  }, [])
  return n
}

/** each kind: its heading and one line on what the group is */
export const REVIEW_KIND: Record<string, [string, string]> = {
  selected_not_in_squad: ['Selected at the national final, in no squad', 'Boys the final chose who do not appear in a squad of that season.'],
  squad_no_pathway: ['Squad players with no scouting record', 'Their squad data and their scouting history are not joined, or they came in another way.'],
  no_academy: ['Squad players with no academy of origin', 'The academy credits the coach who raised the player.'],
  birth_date_differs: ['Date of birth: the profile and the document disagree', 'The player\'s own document states another date than his profile.'],
  birth_date_in_document: ['Date of birth missing, and the document has it', 'The date can be taken from the player\'s document.'],
  no_birth_date: ['No date of birth', 'Without it the age group cannot be checked.'],
  too_old_for_team: ['Older than the age group allows', 'A player registered above the age limit of his squad.'],
  document_other_person: ['Documents that name someone else', 'The name on the document shares no word with the player it is filed under.'],
  contract_ended: ['Contracts that have ended', 'The player is still in a squad and the contract on file is over.'],
  contract_ending: ['Contracts ending within 90 days', 'Time to decide on a renewal.'],
  missing_documents: ['Documents a squad is missing', 'Identity documents, agreements and consents not on file.'],
  unknown_attendance_code: ['Attendance codes the system does not know', 'Sessions marked with them are left out of the figures until they have a meaning.'],
  nt_unmatched_name: ['Names in the National Team workbook that fit no player', 'The row is not counted for anyone until the name is placed.'],
  unmatched_name: ['Names in the sheets that fit no player', 'Usually a guest from another age group written by first name.'],
  unexcused_absences: ['Absences without a reason', 'Three or more in the last 30 days.'],
  long_injury: ['Out for long', 'Injured or sick in every recent session.'],
  left_team: ['Left the team', 'The sheet marks them OUT; the reason is not recorded.'],
  selected_not_invited: ['Selected at one stage, missing from the next', 'Chosen at a district camp or a province final, and the next stage\'s list has no row for them.'],
  scouting_duplicate: ['Two scouting records that look like one boy', 'Same name with the same academy, or one record in a final and the other at the district camp.'],
  camp_not_closed: ['Camps not marked completed', 'Their players stay "submitted" in the funnel.'],
  decisions_unpublished: ['Decisions not published', 'Coaches see a decision only after it is published.'],
  matches_incomplete: ['Matches waiting for a report, a score or a date', 'They complete themselves when the report is added to the Talent folder.'],
  files_not_read: ['Files that could not be read', 'Their content is not in the system.'],
  coaches_waiting: ['Coach accounts waiting', 'A coach cannot use the portal until approved.'],
}

export interface ReviewGroup { kind: string; area: string; n: number; urgent: number }
/** What waits for a decision in some areas of Review, grouped by kind, most pressing first. */
export function useReviewGroups(areas: string[]) {
  const [groups, setGroups] = useState<ReviewGroup[] | null>(null)
  const key = areas.join(',')
  useEffect(() => {
    let on = true
    supabase.from('review_items').select('kind, area, severity').eq('status', 'open').in('area', key.split(',')).limit(1000).then(({ data }) => {
      if (!on) return
      const m = new Map<string, ReviewGroup>()
      for (const r of (data as { kind: string; area: string; severity: number }[]) ?? []) {
        const g = m.get(r.kind) ?? { kind: r.kind, area: r.area, n: 0, urgent: 0 }
        g.n += 1; if (r.severity === 1) g.urgent += 1
        m.set(r.kind, g)
      }
      setGroups([...m.values()].sort((a, b) => b.urgent - a.urgent || b.n - a.n))
    })
    return () => { on = false }
  }, [key])
  return groups
}
