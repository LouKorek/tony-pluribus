-- 0052 · Descriptions on the tables added on 28.11.2026 (applied from the cloud through the Supabase connector)
comment on table public.manual_edits is 'Values a person changed on a Teams screen that differ from the sheet (0049). value = what the person set, file_value = what the sheet says, removed = the row as it was when removed here (0050).';
comment on table public.match_docs is 'What each Word match report of season 2024-2025 says, and the match it was given to (0047-0050).';
