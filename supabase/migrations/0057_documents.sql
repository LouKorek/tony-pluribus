-- 0057 · What the players' documents say
--
-- Identity cards, birth certificates, contracts and release letters sit in Players Documents as scans. Until now the
-- system knew only that a file exists. A document is now read once (and again when the file changes): who it is about,
-- the date of birth, the dates it is valid for. The facts are kept here, next to the document, for the owner and
-- admins only. Review compares them with the player's profile, and a contract's end date feeds the reminders.
-- Never kept: identity or passport numbers, parents' names, addresses.

create table if not exists public.document_facts (
  document_id uuid primary key references public.player_documents(id) on delete cascade,
  player_id uuid not null references public.players(id) on delete cascade,
  file_modified_at timestamptz,
  doc_type text,          -- national_id | passport | birth_certificate | contract | release_letter | consent | registration | medical | other
  holder_name text,       -- the person the document is about, as written
  birth_date date,
  issued_on date,
  expires_on date,        -- an identity document's own expiry
  starts_on date,
  ends_on date,           -- a contract's or an agreement's end
  club text,              -- the other party of a contract or a release
  summary text,           -- one line: what the document is
  confidence text check (confidence in ('high', 'medium', 'low')),
  status text not null default 'read' check (status in ('read', 'unreadable', 'unsupported', 'error')),
  error text,
  attempts int not null default 0,
  model text,
  read_at timestamptz not null default now()
);
comment on table public.document_facts is 'What a player''s document says, read by the doc-reader function: holder, date of birth, validity dates. Owner and admins only. Identity numbers are never kept.';
create index if not exists document_facts_player on public.document_facts(player_id);
alter table public.document_facts enable row level security;
drop policy if exists document_facts_admin on public.document_facts;
create policy document_facts_admin on public.document_facts for select to authenticated
  using ((select public.is_admin()) and exists (select 1 from public.players p where p.id = player_id and p.project_id = (select public.my_project())));
grant select on public.document_facts to authenticated;

-- which documents are read: the ones that state facts about the player
create or replace function public.doc_reader_kinds() returns text[] language sql immutable as $$
  select array['id', 'birth_certificate', 'contract', 'release', 'parental_consent', 'medical']
$$;

-- the next documents to read (called by the doc-reader function with the service key)
create or replace function public.doc_reader_pending(p_limit int default 2)
returns table(document_id uuid, player_id uuid, project_id uuid, kind text, item_id text, name text, ext text, size bigint, modified_at timestamptz)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
begin
  -- formats that cannot be read are settled at once, so they do not block the queue
  insert into public.document_facts(document_id, player_id, file_modified_at, status, error)
  select d.id, d.player_id, f.modified_at, 'unsupported',
         case when f.size > 15000000 then 'The file is larger than 15 MB' else 'The format .' || coalesce(f.ext, '?') || ' cannot be read; a PDF, JPG or PNG can' end
    from public.player_documents d join public.talent_files f on f.id = d.file_id
   where d.kind = any(public.doc_reader_kinds())
     and (lower(coalesce(f.ext, '')) not in ('pdf', 'jpg', 'jpeg', 'png', 'docx') or f.size > 15000000)
     and not exists (select 1 from public.document_facts x where x.document_id = d.id)
  on conflict (document_id) do nothing;
  return query
  select d.id, d.player_id, p.project_id, d.kind, f.item_id, f.name, lower(f.ext), f.size, f.modified_at
    from public.player_documents d
    join public.talent_files f on f.id = d.file_id
    join public.players p on p.id = d.player_id
    left join public.document_facts x on x.document_id = d.id
   where d.kind = any(public.doc_reader_kinds()) and f.item_id is not null and p.merged_into is null
     and lower(coalesce(f.ext, '')) in ('pdf', 'jpg', 'jpeg', 'png', 'docx') and f.size <= 15000000
     and (x.document_id is null
          or (x.status in ('read', 'unreadable') and x.file_modified_at is distinct from f.modified_at)
          or (x.status = 'error' and x.attempts < 3 and x.read_at < now() - interval '30 minutes'))
   order by (d.kind = 'contract') desc, (d.kind in ('id', 'birth_certificate')) desc, f.size
   limit greatest(1, least(coalesce(p_limit, 2), 5));
end $$;
revoke execute on function public.doc_reader_pending(int) from public, anon, authenticated;

create or replace function public.doc_reader_save(p_document uuid, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare d public.player_documents; f public.talent_files; v_status text := coalesce(nullif(p->>'status', ''), 'read'); v_end date; v_was text := coalesce(current_setting('pluribus.system', true), '');
  v_iso constant text := '^\d{4}-\d{2}-\d{2}$';
begin
  select * into d from public.player_documents where id = p_document;
  if d.id is null then return; end if;
  select * into f from public.talent_files where id = d.file_id;
  insert into public.document_facts(document_id, player_id, file_modified_at, doc_type, holder_name, birth_date, issued_on, expires_on, starts_on, ends_on, club, summary, confidence, status, error, attempts, model, read_at)
  values (d.id, d.player_id, f.modified_at, nullif(p->>'doc_type', ''), nullif(left(p->>'holder_name', 120), ''),
          case when p->>'birth_date' ~ v_iso then (p->>'birth_date')::date end,
          case when p->>'issued_on' ~ v_iso then (p->>'issued_on')::date end,
          case when p->>'expires_on' ~ v_iso then (p->>'expires_on')::date end,
          case when p->>'starts_on' ~ v_iso then (p->>'starts_on')::date end,
          case when p->>'ends_on' ~ v_iso then (p->>'ends_on')::date end,
          nullif(left(p->>'club', 120), ''), nullif(left(p->>'summary', 300), ''),
          case when p->>'confidence' in ('high', 'medium', 'low') then p->>'confidence' end,
          v_status, nullif(left(p->>'error', 300), ''), case when v_status = 'error' then 1 else 0 end, nullif(p->>'model', ''), now())
  on conflict (document_id) do update set
    file_modified_at = excluded.file_modified_at, doc_type = excluded.doc_type, holder_name = excluded.holder_name, birth_date = excluded.birth_date,
    issued_on = excluded.issued_on, expires_on = excluded.expires_on, starts_on = excluded.starts_on, ends_on = excluded.ends_on, club = excluded.club,
    summary = excluded.summary, confidence = excluded.confidence, status = excluded.status, error = excluded.error,
    attempts = case when excluded.status = 'error' then public.document_facts.attempts + 1 else 0 end, model = excluded.model, read_at = now();
  -- the date the reminders use: a contract's end, an identity document's expiry
  if v_status = 'read' then
    v_end := case when p->>'ends_on' ~ v_iso then (p->>'ends_on')::date when p->>'expires_on' ~ v_iso then (p->>'expires_on')::date end;
    if v_end is not null and d.expires_on is distinct from v_end then
      perform set_config('pluribus.system', 'on', true);
      update public.player_documents set expires_on = v_end where id = d.id;
      perform set_config('pluribus.system', v_was, true);
    end if;
  end if;
end $$;
revoke execute on function public.doc_reader_save(uuid, jsonb) from public, anon, authenticated;

-- how far the reading is (Review and Sync Center show it)
create or replace function public.doc_reader_status() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when not public.is_admin() then null else jsonb_build_object(
    'to_read', (select count(*) from public.player_documents d join public.players p on p.id = d.player_id
                 where p.project_id = public.my_project() and d.kind = any(public.doc_reader_kinds())),
    'read', (select count(*) from public.document_facts x join public.players p on p.id = x.player_id where p.project_id = public.my_project() and x.status = 'read'),
    'unreadable', (select count(*) from public.document_facts x join public.players p on p.id = x.player_id where p.project_id = public.my_project() and x.status in ('unreadable', 'unsupported')),
    'failed', (select count(*) from public.document_facts x join public.players p on p.id = x.player_id where p.project_id = public.my_project() and x.status = 'error'),
    'last_read', (select max(x.read_at) from public.document_facts x join public.players p on p.id = x.player_id where p.project_id = public.my_project())) end
$$;
grant execute on function public.doc_reader_status() to authenticated;

-- every two minutes, while documents wait
create or replace function public.doc_tick() returns void
language plpgsql security definer set search_path = public as $$
declare t text;
begin
  select cron_token into t from public.sync_state limit 1;
  if t is null then return; end if;
  if not exists (select 1 from public.doc_reader_pending(1)) then return; end if;
  perform net.http_post(
    url := 'https://lppabwdwltbcjynwdflz.supabase.co/functions/v1/doc-reader',
    headers := jsonb_build_object('content-type', 'application/json', 'x-cron-token', t),
    body := '{}'::jsonb,
    timeout_milliseconds := 110000);
end $$;
revoke execute on function public.doc_tick() from public, anon, authenticated;

do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'tonynext-doc-reader';
    perform cron.schedule('tonynext-doc-reader', '*/2 * * * *', 'select public.doc_tick()');
  end if;
end $$;
