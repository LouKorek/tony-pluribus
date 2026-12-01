-- 0066 · "Documents read 403 / 384": the two numbers counted different sets.
--
-- The total counted the documents filed today under a kind the reader reads. The "read" count counted every
-- document the reader has read. A document that was read and then moved to the kind it really is (a face photo
-- filed as a contract becomes "photo", a letter becomes "other" - doc_reader_refile) left the total and stayed in
-- "read", so more were read than there were to read.
--
-- Now both numbers are counted over one set: every document the reader is to read or has read. "refiled" says
-- how many of those were moved to another kind after reading. Safe to run again.

create or replace function public.doc_reader_status() returns jsonb
language sql stable security definer set search_path = public as $$
  with docs as (
    select d.id, x.status, x.read_at,
           d.kind = any(public.doc_reader_kinds()) as in_kinds
      from public.player_documents d
      join public.players p on p.id = d.player_id
      left join public.document_facts x on x.document_id = d.id
     where p.project_id = public.my_project()
       and (d.kind = any(public.doc_reader_kinds()) or x.document_id is not null)
  )
  select case when not public.is_admin() then null else (
    select jsonb_build_object(
      'to_read', count(*),
      'read', count(*) filter (where status = 'read'),
      'unreadable', count(*) filter (where status in ('unreadable', 'unsupported')),
      'failed', count(*) filter (where status = 'error'),
      'refiled', count(*) filter (where status = 'read' and not in_kinds),
      'last_read', max(read_at))
      from docs) end
$$;
grant execute on function public.doc_reader_status() to authenticated;
comment on function public.doc_reader_status() is 'How far the reading of player documents is. All counts are over one set: documents the reader is to read or has read; refiled = read and then moved to the kind they really are.';
