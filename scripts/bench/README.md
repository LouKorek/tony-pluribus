# The bench

A copy of Tony Next that runs on one machine with invented people, used to look at every screen on every size of
device before a change goes live. Nothing here is part of the application and nothing here touches the live data.

## What it is

- **Database** — a local Postgres with every migration applied in number order (`setup.sh`), the tests' base rows
  (`seed.sql`, with `shim.sql` standing in for what Supabase provides), a stand-in for `auth` (`auth.sql`) and
  invented activity (`people.sql`): provinces, districts, 64 academies, 820 players, camps, squads with attendance,
  matches, documents, finance, review items, notifications, an assistant conversation.
- **API** — PostgREST 12 on port 3001 (`postgrest.conf`), and `proxy.mjs` on port 54321, which speaks the paths the
  app expects from Supabase: `/rest/v1` goes to PostgREST, `/auth/v1` and `/functions/v1/assistant` get canned
  answers (the assistant answers with figures, a table, two charts and text).
- **App** — the real build, pointed at the proxy (`build.sh`), served by `static.mjs` on port 4173.

## Running it

The scripts expect to live in `/opt/bench`, the repository in `/home/claude/tony-pluribus`, and a Postgres data
directory in `/tmp/pg/data` (socket `/tmp/pg`, port 5544) with `seed.sql` and `shim.sql` copied to `/tmp/pg/`.
A PostgREST binary goes to `/opt/bench/postgrest`.

```
cp -r scripts/bench/. /opt/bench/      # once
bash /opt/bench/setup.sh               # build the database (6 seconds); run again to reset the data
bash /opt/bench/build.sh               # build the app for the bench; run after every code change
bash /opt/bench/start.sh               # start the servers
```

Sign-in is not typed: the scripts place a session for one of three invented users (owner, staff, coach).

## The checks

| Script | What it does |
|---|---|
| `scan.mjs [filter] [sizes]` | Opens all 42 screens at 360, 390, 768 and 1366 pixels. Measures sideways scroll, parts wider than the screen, touch targets under 40px (check boxes under 24), text under 11.5px, fields that make an iPhone zoom (under 16px), cut text and errors. Keeps a picture of each and `shots/scan/report.json`. |
| `dialogs.mjs [size]` | Opens every form and card a screen can open and measures each the same way. It skips buttons that change data. |
| `extras.mjs [size]` | The parts that are not a screen: the menu, the bell, a list that opens, the chat with an answer, a tour, night mode, a phone on its side, the coach's windows. |
| `sheet.py`, `sheet2.py` | Put the pictures side by side for reading. |

A full-page picture of a long screen is taken without touch emulation (the browser resizes the window for it), so
controls look smaller there than on a phone. The measures are taken before that and are right.

## What "clean" means

On the three touch sizes: no sideways scroll, no part wider than the screen, no touch target under 40px, no text
under 11.5px, no zooming field, no error. The rules that make it so are in `src/index.css` under "Every device".
