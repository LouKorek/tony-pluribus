-- 0059 · The pool that adds up, reminders that come from Review, and documents filed where they belong
--
-- 1. season_pool(): every player of a scouting season with the outcome at each stage, so the Potential pool shows
--    all of them (the columns add up to the season's total), says who is new and who came back, and names the gaps
--    between one stage's "selected" and the next stage's list.
-- 2. Review looks again every hour and once a day tells the staff what is new: a contract about to end, absences
--    without a reason, a long injury, a selected player who has not joined, and one line for everything else.
-- 3. The document reader also reads registration agreements, files a photo as a photo and a misfiled document under
--    what it really is, and reads four documents a minute.
-- Safe to run twice.

-- 0070 was written and applied before this file and created this table. On a database built from nothing the
-- files run in the order of their numbers, so the table is made here too.
create table if not exists public.notification_once (key text primary key, sent_at timestamptz not null default now());
alter table public.notification_once enable row level security;

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if;
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

-- ───────── 1 · the season's pool ─────────
-- One row per player: [id, first name, last name, birth year, academy, district, positions, where he stands,
--   district outcome, province final outcome, national final outcome, came back from an earlier season]
-- An outcome is 1 selected · 2 see again · 3 not selected · 4 absent · 5 no decision yet · null did not take part.
create or replace function public.season_pool(p_season uuid) returns jsonb
language sql stable set search_path = public as $$
  with me as (select s.label, s.project_id from public.seasons s where s.id = p_season),
  x as (
    select cp.player_id,
           min(o.rank) filter (where c.stage = 'district') d,
           min(o.rank) filter (where c.stage = 'province_final') p,
           min(o.rank) filter (where c.stage = 'national_final') n,
           bool_or(cp.status in ('attended', 'absent') or cp.decision is not null or cp.obs is not null) seen
      from public.camp_participants cp join public.camps c on c.id = cp.camp_id
     cross join lateral (select case when cp.decision = 'selected' then 1 when cp.decision = 'see_again' then 2 when cp.decision = 'not_selected' then 3
                                     when cp.status in ('absent', 'declined') then 4 else 5 end as rank) o
     where c.season_id = p_season and cp.status <> 'removed'
     group by cp.player_id
  ), earlier as (
    select distinct cp.player_id from public.camp_participants cp join public.camps c on c.id = cp.camp_id join public.seasons s on s.id = c.season_id
     where s.project_id = (select project_id from me) and s.label < (select label from me) and cp.status <> 'removed'
  ), r as (
    select p.id, p.first_name, p.last_name, p.birth_year, p.academy_id, p.district_id, p.positions, x.d, x.p, x.n, x.seen,
           (e.player_id is not null) back,
           exists (select 1 from public.team_players tp join public.teams t on t.id = tp.team_id where tp.player_id = p.id and t.season_id = p_season) squad
      from public.players p join x on x.player_id = p.id left join earlier e on e.player_id = p.id
     where p.merged_into is null
  )
  select jsonb_build_object(
    'players', coalesce(jsonb_agg(jsonb_build_array(id, first_name, last_name, birth_year, academy_id, district_id, positions,
        case when squad then 'tony_squad' when n = 1 then 'selected' when n = 2 then 'see_again' when n = 3 then 'not_selected'
             when n is not null then 'national_final' when p is not null then 'province_final' when seen then 'observed' else 'submitted' end,
        d, p, n, back) order by last_name, first_name), '[]'::jsonb),
    'stages', jsonb_build_object(
        'total', count(*), 'new', count(*) filter (where not back), 'returning', count(*) filter (where back),
        'district', count(*) filter (where d is not null), 'district_selected', count(*) filter (where d = 1),
        'province', count(*) filter (where p is not null), 'province_selected', count(*) filter (where p = 1),
        'national', count(*) filter (where n is not null), 'selected', count(*) filter (where n = 1),
        'joined', count(*) filter (where n = 1 and squad), 'squad', count(*) filter (where squad)),
    'gaps', jsonb_build_object(
        'district_selected_no_province', count(*) filter (where d = 1 and p is null and n is null),
        'province_selected_no_national', count(*) filter (where p = 1 and n is null),
        'province_without_district', count(*) filter (where p is not null and d is null),
        'national_without_province', count(*) filter (where n is not null and p is null)))
  from r
$$;
grant execute on function public.season_pool(uuid) to authenticated;

-- ───────── 2 · more for Review to find ─────────
-- New checks live here; review_scan calls it before it merges what it found.
create or replace function public.review_scan_more(p_project uuid, p_squads uuid, p_today date) returns void
language plpgsql security definer set search_path = public as $$
declare v_season uuid;
begin
  select s.id into v_season from public.seasons s
   where s.project_id = p_project and exists (select 1 from public.camps c where c.season_id = s.id) order by s.label desc limit 1;
  if v_season is null then return; end if;

  -- selected at one stage and missing from the next stage's list, once that stage has taken place
  insert into _found(kind, key, area, severity, player_id, camp_id, title, why, advice, data, fingerprint)
  select 'selected_not_invited', p.id::text || ':' || g.stage, 'scouting', 2, p.id, g.camp_id,
         public.review_pname(p) || ' was selected at ' || g.camp_name || ' and is not on the ' || g.next_name || ' list',
         'A player selected at a ' || case g.stage when 'district' then 'district camp' else 'province final' end || ' goes on to the next stage. He was marked selected at '
           || g.camp_name || coalesce(' on ' || to_char(g.day, 'DD Mon YYYY'), '') || ', and the list of ' || g.next_name || ' has no row for him. He was left out on purpose, he is on that list under another spelling, or he was missed.',
         'If he was left out on purpose or could not come, say so and this closes. If he is on the list under another name, merge the two records in Players. If he was missed, add him to ' || g.next_name || '.',
         jsonb_build_object('camp', g.camp_name, 'next', g.next_name, 'next_camp_id', g.next_id, 'stage', g.stage), g.stage || ':' || g.next_id
    from (
      select cp.player_id, 'province_final'::text stage, c.id camp_id, c.name camp_name, coalesce(c.ends_on, c.starts_on) as day, nc.id next_id, nc.name next_name
        from public.camp_participants cp join public.camps c on c.id = cp.camp_id
        join public.camps nc on nc.season_id = c.season_id and nc.stage = 'national_final' and nc.status <> 'cancelled' and coalesce(nc.starts_on, p_today + 1) <= p_today
       where c.season_id = v_season and c.stage = 'province_final' and c.status <> 'cancelled' and cp.decision = 'selected' and cp.status <> 'removed'
         and exists (select 1 from public.camp_participants x where x.camp_id = nc.id and x.status <> 'removed')
         and not exists (select 1 from public.camp_participants x join public.camps c2 on c2.id = x.camp_id
                          where x.player_id = cp.player_id and c2.season_id = v_season and c2.stage = 'national_final' and x.status <> 'removed')
      union all
      select cp.player_id, 'district', c.id, c.name, coalesce(c.ends_on, c.starts_on), nc.id, nc.name
        from public.camp_participants cp join public.camps c on c.id = cp.camp_id
        join public.camps nc on nc.season_id = c.season_id and nc.stage = 'province_final' and nc.status <> 'cancelled' and nc.region_id = public.camp_region(c.id)
                            and coalesce(nc.starts_on, p_today + 1) <= p_today
       where c.season_id = v_season and c.stage = 'district' and c.status <> 'cancelled' and cp.decision = 'selected' and cp.status <> 'removed'
         and exists (select 1 from public.camp_participants x where x.camp_id = nc.id and x.status <> 'removed')
         and not exists (select 1 from public.camp_participants x join public.camps c2 on c2.id = x.camp_id
                          where x.player_id = cp.player_id and c2.season_id = v_season and c2.stage in ('province_final', 'national_final') and x.status <> 'removed')
    ) g join public.players p on p.id = g.player_id
   where p.merged_into is null;

  -- a document filed under one kind that turned out to be another, moved by the reader: for the record, not a task
  -- (nothing to insert: the reader keeps what it was filed as in document_facts.filed_as)
end $$;
revoke execute on function public.review_scan_more(uuid, uuid, date) from public, anon, authenticated;

select pg_temp.patch_fn('public.review_scan(uuid)',
  $o$  -- ── merge with what is already known ──$o$,
  $n$  perform public.review_scan_more(p_project, v_squads, v_today);

  -- ── merge with what is already known ──$n$);
-- a registration agreement is the player's contract with the academy
select pg_temp.patch_fn('public.review_scan(uuid)',
  $o$d.kind = 'contract' and d.expires_on is not null and d.expires_on < v_today + 91$o$,
  $n$d.kind in ('contract', 'registration_agreement') and d.expires_on is not null and d.expires_on < v_today + 91$n$);
select pg_temp.patch_fn('public.review_scan(uuid)',
  $o$d2.player_id = p.id and d2.kind = 'contract' and d2.expires_on > d.expires_on$o$,
  $n$d2.player_id = p.id and d2.kind in ('contract', 'registration_agreement') and d2.expires_on > d.expires_on$n$);

-- when Review last looked, and when it last told the staff
create table if not exists public.review_state (
  project_id uuid primary key references public.projects(id) on delete cascade,
  scanned_at timestamptz, scan_ms int, last jsonb, notified_at timestamptz
);
alter table public.review_state enable row level security;
drop policy if exists review_state_read on public.review_state;
create policy review_state_read on public.review_state for select to authenticated using (project_id = (select public.my_project()));
grant select on public.review_state to authenticated;
comment on table public.review_state is 'When Review last scanned a project, how long it took and what it found; when the staff were last told about new items.';

create or replace function public.review_run(p_project uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare t0 timestamptz := clock_timestamp(); v jsonb;
begin
  v := public.review_scan(p_project);
  insert into public.review_state(project_id, scanned_at, scan_ms, last)
  values (p_project, now(), (extract(epoch from clock_timestamp() - t0) * 1000)::int, v)
  on conflict (project_id) do update set scanned_at = excluded.scanned_at, scan_ms = excluded.scan_ms, last = excluded.last;
  return v;
end $$;
revoke execute on function public.review_run(uuid) from public, anon, authenticated;

create or replace function public.review_refresh() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Not allowed'; end if;
  perform public.pathway_sweep(public.my_project());
  return public.review_run(public.my_project());
end $$;
grant execute on function public.review_refresh() to authenticated;

create or replace function public.review_counts() returns jsonb
language sql stable set search_path = public as $$
  select jsonb_build_object('open', count(*), 'urgent', count(*) filter (where severity = 1),
           'by_area', coalesce((select jsonb_object_agg(area, n) from (select area, count(*) n from public.review_items where status = 'open' group by area) x), '{}'::jsonb),
           'scanned_at', (select scanned_at from public.review_state where project_id = public.my_project()))
    from public.review_items where status = 'open'
$$;

-- ───────── the reminders ─────────
insert into public.notification_types (code, audience, category, label, description, default_in_app, default_push, group_window, sort) values
  ('contract.ending',        '{owner,admin}',       'players', 'Contract ending',            'A squad player''s contract or registration agreement ends within 90 days, has 30 days left, has a week left, or has ended.', true, true, null, 83),
  ('review.new',             '{owner,admin,staff}', 'system',  'New items to decide',        'Review found new things that need a decision. Once a day.', true, false, '1 day', 84),
  ('attendance.absences',    '{owner,admin,staff}', 'players', 'Absences without a reason',  'A squad player missed three or more sessions without a reason in the last weeks.', true, false, null, 85),
  ('injury.long',            '{owner,admin,staff}', 'players', 'Long injury',                'A squad player has been injured or sick for three weeks or more.', true, false, null, 86),
  ('squad.selected_waiting', '{owner,admin}',       'players', 'Selected, not in a squad',   'A player selected at the national final is still not in a Tony squad.', true, false, null, 87),
  ('birth.document',         '{owner,admin}',       'players', 'Document and profile disagree', 'A player''s document states a date of birth the profile does not have.', true, false, '1 day', 88)
on conflict (code) do update set audience = excluded.audience, category = excluded.category, label = excluded.label, description = excluded.description,
  default_in_app = excluded.default_in_app, default_push = excluded.default_push, group_window = excluded.group_window, sort = excluded.sort;
update public.notification_types set description = 'An identity document or a passport expires within 30 days.' where code = 'document.expiring';

-- Once a day: each important item is announced once (a contract again at 30 days, at 7 days and when it has ended),
-- and everything else new becomes one line.
create or replace function public.review_notify(p_project uuid) returns int
language plpgsql security definer set search_path = public as $$
declare i record; v_type text; v_key text; v_left int; n int := 0; v_since timestamptz; v_rest int; v_areas text;
  v_today date := (now() at time zone 'Africa/Kigali')::date;
begin
  select coalesce(notified_at, now() - interval '1 day') into v_since from public.review_state where project_id = p_project;
  v_since := coalesce(v_since, now() - interval '1 day');
  for i in select * from public.review_items
            where project_id = p_project and status = 'open'
              and kind in ('contract_ending', 'contract_ended', 'unexcused_absences', 'long_injury', 'selected_not_in_squad', 'birth_date_in_document', 'birth_date_differs')
            order by severity, first_seen loop
    v_type := case i.kind when 'contract_ending' then 'contract.ending' when 'contract_ended' then 'contract.ending'
                          when 'unexcused_absences' then 'attendance.absences' when 'long_injury' then 'injury.long'
                          when 'selected_not_in_squad' then 'squad.selected_waiting' else 'birth.document' end;
    v_key := 'rv:' || i.id;
    if i.kind in ('contract_ending', 'contract_ended') and (i.data->>'ends_on') is not null then
      v_left := (i.data->>'ends_on')::date - v_today;
      v_key := v_key || ':' || (i.data->>'ends_on') || ':' || case when v_left < 0 then 'ended' when v_left <= 7 then 'week' when v_left <= 30 then 'month' else 'quarter' end;
    else
      v_key := v_key || ':' || md5(i.fingerprint);
    end if;
    if not exists (select 1 from public.notification_once o where o.key = v_key) then
      perform public.notify_staff(v_type, p_project, null, i.title, left(i.why, 280), '/review?item=' || i.id,
        jsonb_build_object('item', i.id, 'kind', i.kind, 'player_id', i.player_id), case when v_type = 'birth.document' then 'birth' end);
      insert into public.notification_once(key) values (v_key) on conflict do nothing;
      n := n + 1;
    end if;
  end loop;

  select sum(x.n), string_agg(x.n || ' about ' || x.area, ', ' order by x.n desc) into v_rest, v_areas
    from (select case area when 'pathway' then 'the way into the squads' when 'profile' then 'player profiles' when 'documents' then 'documents'
                           when 'squads' then 'the squads' when 'scouting' then 'scouting' else 'the system' end area, count(*) n
            from public.review_items
           where project_id = p_project and status = 'open' and first_seen > v_since
             and kind not in ('contract_ending', 'contract_ended', 'unexcused_absences', 'long_injury', 'selected_not_in_squad', 'birth_date_in_document', 'birth_date_differs')
           group by 1) x;
  if coalesce(v_rest, 0) > 0 then
    perform public.notify_staff('review.new', p_project, null, v_rest || ' new item' || case when v_rest > 1 then 's' else '' end || ' to decide in Review',
      upper(left(v_areas, 1)) || substr(v_areas, 2) || '. Each one says what was found, why it matters and what to do.', '/review', jsonb_build_object('new', v_rest), 'review');
    n := n + 1;
  end if;
  insert into public.review_state(project_id, notified_at) values (p_project, now())
  on conflict (project_id) do update set notified_at = excluded.notified_at;
  return n;
end $$;
revoke execute on function public.review_notify(uuid) from public, anon, authenticated;

-- every hour: look again; once a day (06:05 in Kigali): look again and tell the staff
create or replace function public.review_tick(p_notify boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select distinct project_id from public.sync_state loop
    begin
      perform public.review_run(r.project_id);
      if p_notify then perform public.review_notify(r.project_id); end if;
    exception when others then
      raise warning 'review_tick: %', sqlerrm;
    end;
  end loop;
end $$;
revoke execute on function public.review_tick(boolean) from public, anon, authenticated;

-- the first run tells about nothing that was already there: what is open today is known
insert into public.notification_once(key)
select 'rv:' || i.id || ':' || case when i.kind in ('contract_ending', 'contract_ended') and (i.data->>'ends_on') is not null
         then (i.data->>'ends_on') || ':' || case when (i.data->>'ends_on')::date < current_date then 'ended' when (i.data->>'ends_on')::date - current_date <= 7 then 'week'
                                                  when (i.data->>'ends_on')::date - current_date <= 30 then 'month' else 'quarter' end
         else md5(i.fingerprint) end
  from public.review_items i where i.status = 'open'
on conflict do nothing;
insert into public.review_state(project_id, notified_at) select distinct project_id, now() from public.sync_state
on conflict (project_id) do update set notified_at = coalesce(public.review_state.notified_at, excluded.notified_at);

-- identity documents keep their own reminder; contracts have theirs now
select pg_temp.patch_fn('public.notifications_daily()',
  $o$where d.expires_on between v_today and v_today + 30 and d.status <> 'expired' group by p.project_id loop$o$,
  $n$where d.expires_on between v_today and v_today + 30 and d.status <> 'expired' and d.kind not in ('contract', 'registration_agreement') group by p.project_id loop$n$);

-- ───────── 3 · the document reader ─────────
alter table public.document_facts add column if not exists filed_as text;
comment on column public.document_facts.filed_as is 'The kind the file was filed under, when the reader found it is something else and moved it.';

create or replace function public.doc_reader_kinds() returns text[] language sql immutable as $$
  select array['id', 'birth_certificate', 'contract', 'registration_agreement', 'release', 'parental_consent', 'medical']
$$;

-- what the reader calls a document → the kind it is filed under
create or replace function public.doc_kind_for(p_type text) returns text language sql immutable as $$
  select case p_type when 'national_id' then 'id' when 'passport' then 'id' when 'birth_certificate' then 'birth_certificate' when 'contract' then 'contract'
                     when 'registration' then 'registration_agreement' when 'release_letter' then 'release' when 'consent' then 'parental_consent'
                     when 'medical' then 'medical' when 'photo' then 'photo' when 'other' then 'other' end
$$;

-- after the facts are kept: a photo is a photo, and a document sits under what it is
create or replace function public.doc_reader_refile() returns trigger
language plpgsql security definer set search_path = public as $$
declare d public.player_documents; f public.talent_files; v_kind text; v_was text := coalesce(current_setting('pluribus.system', true), '');
begin
  if new.status not in ('read', 'unreadable') or new.doc_type is null or coalesce(new.confidence, 'low') <> 'high' then return null; end if;
  select * into d from public.player_documents where id = new.document_id;
  v_kind := public.doc_kind_for(new.doc_type);
  if d.id is null or v_kind is null or v_kind = d.kind then return null; end if;
  -- an agreement the reader calls a contract stays where the staff filed it, and the other way round
  if v_kind in ('contract', 'registration_agreement') and d.kind in ('contract', 'registration_agreement') then return null; end if;
  perform set_config('pluribus.system', 'on', true);
  update public.player_documents set kind = v_kind where id = d.id;
  update public.document_facts set filed_as = coalesce(filed_as, d.kind) where document_id = d.id;
  if v_kind = 'photo' then
    select * into f from public.talent_files where id = d.file_id;
    update public.players set photo_file_id = f.id where id = d.player_id and photo_file_id is null and lower(coalesce(f.ext, '')) in ('jpg', 'jpeg', 'png');
  end if;
  perform set_config('pluribus.system', v_was, true);
  return null;
end $$;
drop trigger if exists document_facts_refile on public.document_facts;
create trigger document_facts_refile after insert or update of doc_type, status, confidence on public.document_facts
  for each row execute function public.doc_reader_refile();

-- the photos already met: they were filed as contracts
update public.document_facts set doc_type = 'photo', status = 'read'
 where status = 'unreadable' and confidence = 'high' and summary ~* '(photo|photograph|portrait)' and summary ~* '(face|person|portrait)' and coalesce(doc_type, 'other') = 'other';

select pg_temp.patch_fn('public.doc_tick()',
  $o$    body := '{}'::jsonb,$o$,
  $n$    body := '{"limit": 4}'::jsonb,$n$);

do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname in ('tonynext-doc-reader', 'tonynext-review', 'tonynext-review-daily');
    perform cron.schedule('tonynext-doc-reader', '* * * * *', 'select public.doc_tick()');
    perform cron.schedule('tonynext-review', '20 * * * *', 'select public.review_tick(false)');
    perform cron.schedule('tonynext-review-daily', '5 4 * * *', 'select public.review_tick(true)');
  end if;
end $$;
