import type { TourMap } from './tour'

/** Which tour belongs to the screen at this address. */
export function staffTourKey(path: string): string | null {
  if (path === '/') return 'overview'
  if (/^\/scouting\/camps\/[^/]+$/.test(path)) return 'camp-sheet'
  const map: Record<string, string> = {
    '/scouting': 'scouting-home', '/scouting/plan': 'plan', '/scouting/academies': 'academies', '/scouting/camps': 'camps',
    '/scouting/finals': 'finals', '/scouting/players': 'players', '/scouting/pool': 'pool', '/scouting/coaches': 'coaches',
    '/dashboards': 'dashboards', '/reports': 'reports', '/files': 'files', '/review': 'review', '/national-team': 'national-team', '/squads': 'squads', '/attendance': 'attendance', '/physical': 'physical', '/training': 'training', '/matches': 'matches', '/evaluations': 'evaluations', '/player-files': 'player-files', '/staff-reports': 'staff-reports', '/finance': 'finance', '/partners': 'partners', '/transfers': 'transfers', '/club-portal': 'club-portal', '/assistant': 'assistant', '/sync': 'sync', '/users': 'users', '/settings': 'settings', '/notifications': 'notifications',
  }
  return map[path] ?? null
}

export const STAFF_TOURS: TourMap = {
  overview: [
    { title: 'Welcome to Tony Next', body: 'This is the home of the Tony programme. Every screen has a short tour like this one the first time you open it. You can skip it at any step.' },
    { target: 'nav', title: 'The menu', body: 'Everything lives here, grouped by area. Items marked "Soon" are already planned and open in a later stage of the build.' },
    { target: 'project-box', title: 'Project and season', body: 'The project (country) you work in and the scouting season the screens show. Click it to look at an earlier season, or to switch to another project you belong to.' },
    { target: 'overview-stats', title: 'At a glance', body: 'The season, the academy register, players and camps planned. The numbers update as the staff work.' },
    { target: 'help', title: 'Need the tour again?', body: 'Press the "?" button on any screen to replay the tour of that screen.' },
    { target: 'theme', title: 'Day and night', body: 'Switch between the light and the dark look. The choice stays on this device.' },
    { title: 'Works without network', body: 'Tony Next keeps a copy of what you have seen on this device. With no network, screens show the last saved copy and anything you save (camp sheet marks, bookings, decisions) waits in an outbox and is sent when the network is back. A pill at the bottom of the menu shows what is waiting.' },
  ],
  'scouting-home': [
    { target: 'funnel', title: 'Season funnel', body: 'How many players were submitted, seen at district camps, invited to the province finals and selected at the national final.' },
    { target: 'season-who', title: 'New and returning', body: 'How many of this season\'s players are new, and how many were already in the camps of an earlier season, with how far they had come then.' },
    { target: 'attention', title: 'Needs attention', body: 'Open items that block the season: camps without results, coaches waiting for approval, doubtful ages and districts with no camp yet. Click a line to go there.' },
    { target: 'next-camps', title: 'Next camps', body: 'The coming camps. Click one to open its sheet.' },
  ],
  plan: [
    { target: 'page-actions', title: 'Plan a camp', body: 'Create a district camp, a province final or the national final.' },
    { target: 'coverage', title: 'District coverage', body: 'Each district turns dark once it has a camp. Aim to cover all 30.' },
    { target: 'weeks', title: 'Weekend by weekend', body: 'The whole season laid out by weekend. Use "Add" on a weekend to plan a camp on that date, or click a camp to open it.' },
  ],
  academies: [
    { target: 'academy-stats', title: 'The register', body: 'Active academies, how many the scouts visited this season, players seen and selected, as recorded in the Talent folder.' },
    { target: 'filters', title: 'Find academies', body: 'Search by name, contact or district, and filter by province, district or visit status.' },
    { target: 'season', title: 'Season', body: 'Switch the season to see the visits and results of earlier years.' },
    { target: 'main table', title: 'Open an academy', body: 'Click a row to edit its details, set its status in the programme (registered, observed, partner, official), see what the coach keeps up to date, its scouting history, and open the portal its coach sees.' },
    { target: 'page-actions', title: 'New academy', body: 'Add an academy that is not in the register yet.' },
  ],
  camps: [
    { target: 'tabs', title: 'All camps of the season', body: 'Filter by stage: district camps, province finals or the national final.' },
    { target: 'search', title: 'Search', body: 'Find a camp by name, district or staff.' },
    { target: 'main table', title: 'Open a camp', body: 'Each row shows players, attendance and selections. Click it to open the camp sheet.' },
    { target: 'page-actions', title: 'New camp', body: 'Plan a new camp here or on the Plan board.' },
  ],
  'camp-sheet': [
    { target: 'camp-stats', title: 'Camp numbers', body: 'Players, attendance, graded players and decisions update as you type.' },
    { target: 'camp-days', title: 'Days and academies', body: 'Split the camp into days and give each academy its day and report time. The coach gets a notification, confirms in the portal, and you mark the academy as arrived on the day.' },
    { target: 'add-player', title: 'Add players', body: 'Players submitted by coaches appear by themselves. Add walk-ins here: find an existing player or create a new one.' },
    { target: 'main table', title: 'The sheet', body: 'Enter attendance, sprint and jump results, the OBS grade, the decision and comments. Everything saves as you go. "Message to coach" is what the academy coach reads.' },
    { target: 'promote', title: 'Next stage', body: 'Invite the selected players to the next stage. Their coaches get the invitation in the portal.' },
    { target: 'publish', title: 'Publish results', body: 'Decisions stay inside the staff until you publish. Publishing sends each coach the result and your message.' },
  ],
  finals: [
    { target: 'final-cards', title: 'The finals', body: 'One card per province final and the national final. Click a card to open its sheet, or plan it if it is missing.' },
    { target: 'finals-note', title: 'Finals and the pool', body: 'A card counts everyone on that final\'s list. The line below says how many of the selected players are already in a Tony squad.' },
    { target: 'national', title: 'National result', body: 'The final lists by age group: selected, see again and absences, the same as the sheets in the Talent folder.' },
  ],
  players: [
    { target: 'filters', title: 'Find a player', body: 'Search by name and filter by pathway status, age group or province.' },
    { target: 'main table', title: 'One card per child', body: 'Click a player to see the full pathway, edit details, add staff notes or merge a duplicate.' },
    { target: 'page-actions', title: 'New player', body: 'Add a player directly, for example a talent found outside an academy.' },
  ],
  pool: [
    { target: 'pool-sum', title: 'The season in one line', body: 'The season\'s players, new and returning, and how many took part in each stage. These are the same counts as the Camps and Finals pages.' },
    { target: 'pool-gaps', title: 'Between the stages', body: 'Where one stage\'s list does not follow from the stage before: selected and missing from the next list, or at a final with no camp before it. Click one to see the players.' },
    { target: 'filters', title: 'Filters', body: 'Narrow the pool by age group, province or name, or show only the players who are new this season or only those who came back.' },
    { target: 'columns', title: 'Where each player stands', body: 'Every player is in exactly one column: the furthest point he reached. The columns add up to the season\'s total. Players move by themselves as camps record their results.' },
  ],
  dashboards: [
    { target: 'season', title: 'Season', body: 'Choose the scouting season to analyse.' },
    { target: 'kpis', title: 'Key numbers', body: 'Coverage of academies and districts, and how many players reached each stage.' },
    { target: 'regions', title: 'By province', body: 'Compare the five provinces from submissions to selections.' },
    { target: 'history', title: 'Season against season', body: 'Visits, players seen and selected in every season the system knows, including the history from the Talent folder.' },
    { target: 'print', title: 'Print', body: 'Print the dashboard or save it as a PDF for a meeting.' },
  ],
  reports: [
    { target: 'report-list', title: 'Ready reports', body: 'Choose a report. Each one is built from live data.' },
    { target: 'report-filters', title: 'Filters', body: 'Set the season, camp, province or academy the report should cover.' },
    { target: 'report-export', title: 'Excel or PDF', body: 'Download an Excel file formatted for printing, or open the print version and save it as PDF.' },
    { target: 'report-preview', title: 'Preview', body: 'Check the report here before you download it.' },
  ],
  files: [
    { target: 'file-stats', title: 'The Talent folder', body: 'Every folder and file of the shared Talent folder of the project, with the date of the last change.' },
    { target: 'crumbs', title: 'Where you are', body: 'The path of the folder you are in. Click a part of it to go back up.' },
    { target: 'search', title: 'Search', body: 'Find any file in the whole folder by part of its name.' },
    { target: 'file-list', title: 'Open a file', body: 'Click a folder to open it, or a file to open it in SharePoint. Finance, contracts and personal documents are shown to admins only.' },
  ],
  squads: [
    { target: 'team-season', title: 'Season', body: 'Choose the season. The running season opens first.' },
    { target: 'team-tabs', title: 'Teams', body: 'Every Tony team of that season. The same choice carries over to attendance, tests, training and matches.' },
    { target: 'team-synced', title: 'Read from the sheets', body: 'The sheets of this team in the Talent folder are read into the screen. What you change here stays and gets a small dot while it differs from the sheet; click the dot to see what the sheet says or to go back to it.' },
    { target: 'squad-stats', title: 'The squad in numbers', body: 'Players, training sessions, attendance and goals of the season.' },
    { target: 'squad-table', title: 'The players', body: 'Attendance counts the sessions a player was expected at: hover it to see what it is made of. The small tags show sessions with another Tony team, days with the national team and absences without a reason. Matches are real appearances, with starts in brackets. Then minutes, goals, the latest speed and body tests and the evaluation of each player. Click a name for the full player card.' },
    { target: 'page-actions', title: 'Add players', body: 'Add several players to the squad at once, for example the ones selected at the national final.' },
  ],
  review: [
    { title: 'Review', body: 'One place for everything that does not add up: a squad player with no scouting record, a document that states another date of birth, a contract about to end, a name nobody can place. The system looks every hour.' },
    { target: 'review-stats', title: 'What waits', body: 'How many items wait for a decision, how many are urgent, and how far the reading of the players\' documents is.' },
    { target: 'review-filters', title: 'To decide and decided', body: 'Filter by area, search a name, or look at what was already decided and reopen it.' },
    { target: 'review-groups', title: 'Each item explains itself', body: 'What was found, why it matters and what the system suggests. Decide with one click. A decision is remembered: the item comes back only if its facts change. A group opens when you press its title, and a long group shows a few items at a time with "Show more" under them.' },
    { target: 'page-actions', title: 'Look again', body: 'Runs the check now instead of waiting for the next hour.' },
  ],
  'national-team': [
    { title: 'National team', body: 'Tony players called up to Rwanda\'s national teams. Nobody types the list: every NT day in the presence sheets becomes part of a call-up.' },
    { target: 'nt-stats', title: 'At a glance', body: 'How many players were called up, who is away now, and how many Tony sessions they missed. Those sessions are never counted against the player.' },
    { target: 'nt-guess', title: 'Which national team', body: 'The sheets say NT and not which team, so the age group is first taken from the player\'s age. Confirm it with one click in the Call-ups tab, or pick another. It can be changed again at any time.' },
    { target: 'nt-filters', title: 'Players, call-ups, appearances, folder', body: 'By player, call-up by call-up, his matches for Rwanda, and the synced National Team folder with its workbook.' },
    { target: 'nt-table', title: 'The list', body: 'Click a name for the full player card. Edit a call-up to write what it was for.' },
    { target: 'page-actions', title: 'Add by hand', body: 'Add a call-up the sheets do not show yet, or a match a player played for Rwanda.' },
  ],
  attendance: [
    { target: 'att-month', title: 'Month', body: 'Move between the months of the season.' },
    { target: 'att-grid', title: 'Who trained', body: 'Minutes per player and day, or a code like Absent, Injured or Match. Click a cell to change it. Click a day at the top to mark everyone, or tick some players first to mark only them.' },
    { target: 'att-legend', title: 'Codes', body: 'Every code the Presence Control sheets use, read from the legends printed in the sheets. Hover a code to see how it counts: training with another Tony team and match days count as attended, days with the national team are left out, an empty cell means the player was not expected.' },
  ],
  physical: [
    { target: 'tabs', title: 'Test type', body: 'Speed, weight and height, foot, jump and endurance.' },
    { target: 'tests-table', title: 'Results by date', body: 'One column per test date. Type a value and leave the cell to save it. The last column shows the change since the first test.' },
  ],
  training: [
    { target: 'plans', title: 'Session plans', body: 'Every training session by month, with its microcycle and the plan from the Talent folder. Press the name of a month to close or open it; on a phone the newest month is the one that starts open.' },
  ],
  matches: [
    { target: 'match-record', title: 'Record', body: 'Played, won, drawn, lost and goals, for the competitions you pick.' },
    { target: 'match-list', title: 'Every match', body: 'Click a match to see or enter the line-up, minutes, goals, assists and cards. The PDF or Word link is the match report from the Talent folder.' },
  ],
  evaluations: [
    { target: 'eval-matrix', title: 'Potential and performance', body: 'A: potential and performance · B: potential · C: performance · D: neither. Filter by team or birth year.' },
    { target: 'eval-table', title: 'Grade and summary', body: 'Give each player a grade and a short summary. The individual reports from the folder open from here.' },
  ],
  'player-files': [
    { target: 'files-grid', title: 'Documents per player', body: 'One column per document. Green: the file is in the Talent folder (click to open it). Red: still missing. Tick "Only players with something missing" to get the to-do list.' },
    { target: 'files-grid', title: 'Link a document', body: 'Use "Add" on a player to find the file in the Talent folder and link it as a birth certificate, consent, medical and so on.' },
  ],
  'staff-reports': [
    { target: 'week', title: 'Week by week', body: 'The coordinator report of one week. Move back to see every earlier week from the Reports folder.' },
    { target: 'days', title: 'Day by day', body: 'Every activity with its place, contact, staff and feedback. Click one to edit it, or use "Add activity".' },
  ],
  finance: [
    { target: 'fin-month', title: 'Month', body: 'Choose a month, or all months. Next to it, pick one or several accounts and types.' },
    { target: 'fin-totals', title: 'Totals', body: 'Spent, received and how many entries have a receipt, for what you filtered.' },
    { target: 'fin-table', title: 'Entries', body: 'Every payment with its receipt from the Finance folder. Click an entry to correct it.' },
  ],
  partners: [
    { target: 'partner-filters', title: 'Filter', body: 'Pick one or several kinds (club, federation, school, sponsor…) and statuses.' },
    { target: 'partner-grid', title: 'A partner', body: 'Click a partner for its people, the player moves with it and the log of every call and meeting.' },
  ],
  transfers: [
    { target: 'move-view', title: 'Board or list', body: 'The board shows each move in its stage: open, in progress, agreed, completed. The list shows everything in one table.' },
    { target: 'move-board', title: 'A move', body: 'Click a move to update its stage, dates, amount and notes. "New move" can open the same move for several players at once.' },
  ],
  'club-portal': [
    { target: 'page-actions', title: 'Share players with a club', body: 'Create a list, pick the players and choose what the club sees: matches and goals, speed and size.' },
    { target: 'showcases', title: 'The link', body: 'Copy the link and send it. The club opens it without signing in. Switch it off or set an end date at any time; you see how many times it was opened.' },
  ],
  assistant: [
    { title: 'An analyst at your side', body: 'The assistant knows the programme\'s data and this application. It reads only what you may see and never changes anything.' },
    { target: 'suggestions', title: 'Four kinds of help', body: 'Keep ahead (what needs attention, contradictions, contracts), reports you download as Excel or PDF, questions about why a number is what it is, and how to do something in Tony Next. Click one to try, or write your own in any language.' },
    { target: 'ask', title: 'Ask', body: 'Write a question, ask for a report ("as a table"), or ask how to do something. On a computer Enter sends and Shift+Enter starts a new line; on a phone Enter starts a new line and the button sends. While it works you see each step it takes.' },
    { target: 'chat', title: 'The answer', body: 'A short answer first, then key figures, tables you can sort and download, charts, and links: a player\'s name opens his card, a screen name takes you there. Buttons under the answer offer the next questions. Copy takes an answer, a table or a chart elsewhere: the text is ready for WhatsApp, a table pastes as a table into a document or a mail, a chart is copied as a picture.' },
    { target: 'page-actions', title: 'Your conversations', body: 'Conversations are kept for you only. Reopen one to go on where you stopped, or start a new one.' },
    { target: 'ai-use', title: 'What the AI costs', body: 'For the owner and the admins: what the assistant and the reading of documents cost since the month began, what is left of the amount you set, and where the month is heading. You hear at 80% and when the amount is passed.' },
  ],
  sync: [
    { target: 'sync-status', title: 'Connection', body: 'Whether Tony Next is connected to the SharePoint Talent folder, and when it last read it.' },
    { target: 'page-actions', title: 'Sync now', body: '"Sync now" reads only what changed since the last run. "Full scan" reads the whole folder again and removes what no longer exists.' },
    { target: 'sync-content', title: 'Content inside the files', body: 'Every run also reads the workbooks that changed (squads, presence, tests, match stats, evaluations, finance, weekly reports) and links plans, reports, photos and documents. "Reconcile content now" reads everything that is still pending; "Re-read all workbooks" starts from scratch.' },
    { target: 'sync-names', title: 'Names that fit more than one player', body: 'When a file writes a player by a first name or nickname that fits several players, it waits here. Pick the player it is, or say it is a different player; the choice is remembered.' },
    { target: 'sync-runs', title: 'History', body: 'Every run with what changed, or the reason it failed.' },
  ],
  users: [
    { target: 'tabs', title: 'Accounts', body: 'Coaches who sign up through the link wait under "pending" until you approve them.' },
    { target: 'main table', title: 'Manage a user', body: 'Edit the role and academy, lock an account, send a new invite link or set a password, open "Access" to choose what the user sees and can change, or use "View as" to see the system exactly as that user does.' },
    { target: 'page-actions', title: 'New user', body: 'Create an account and copy its invite link: the person opens it, chooses a password and is in. The link works for 7 days.' },
    { target: 'join-link', title: 'Coach join link', body: 'The sign-up link of this project for academy coaches, with a QR code you can print and hang at the academies.' },
  ],
  notifications: [
    { target: 'notif-tabs', title: 'Inbox and settings', body: 'The inbox lists everything the system told you. "My settings" decides what reaches you and where; admins also set the defaults for the whole project.' },
    { target: 'notif-list', title: 'Open a notification', body: 'Tap one to jump to the screen it is about: a camp sheet, a coach waiting for approval, Sync Center. Unread ones are highlighted.' },
    { target: 'bell', title: 'The bell', body: 'The bell at the bottom of the menu shows what is new and opens the latest notifications from any screen.' },
  ],
  coaches: [
    { target: 'coach-stats', title: 'The coaches', body: 'How many coaches are active, how many opened the portal this week, how many log training, and how many you have reviewed.' },
    { target: 'tabs', title: 'Coaches and leaderboard', body: 'The list of coaches, or the national leaderboard of academies by season points. Coaches see the same board for their province, with names.' },
    { target: 'filters', title: 'Find a coach', body: 'Search, filter by province or programme status, and sort by points, activity or review.' },
    { target: 'main table', title: 'Open a coach', body: 'Click a row: points and level, badges, training logged, portal visits, your reviews, a bonus or deduction, and a personal message. Reviews stay with the staff unless you share one with the coach.' },
  ],
  settings: [
    { target: 'project', title: 'Project', body: 'The project details and the link to the shared Talent folder.' },
    { target: 'seasons', title: 'Seasons', body: 'Which season is being scouted and which one is running.' },
    { target: 'age-groups', title: 'Age groups', body: 'The birth years of each age group for the scouting season. Camps and pools use them everywhere.' },
    { target: 'brand', title: 'Brand and partner', body: 'Tony is the brand everywhere. The partner of this project appears only where you tick: certificates, reports and shared pages.' },
    { target: 'points', title: 'Points and levels', body: 'What each action earns the coach, the daily or weekly caps, and the points each level needs. Change a value and it applies from the next award.' },
    { target: 'locale', title: 'Country words', body: 'What this country calls its geography levels, and the currency. Screens, filters and the coach portal use these words.' },
    { target: 'languages', title: 'Coach portal languages', body: 'The languages coaches can switch between. Add a language and set the wording text by text; English stays the fallback.' },
    { target: 'projects', title: 'Projects', body: 'Owners open Tony Next in another country from here: a new project with its own season, geography and users. Data never crosses between projects.' },
    { target: 'geo', title: 'Geography', body: 'The provinces and districts of this project. Add more with one line per province.' },
  ],
}
