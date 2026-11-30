-- 0070 · Audit fixes: figures that agree between screens, the right season, and names without file debris
--
--  1. Finance: the months and the totals are counted in the database, over every entry (finance_months, finance_totals).
--  4. Funnel: the age groups of a season count the district stage only (season_funnel); "absent" counts players, not rows.
--  3. "Academies visited": a visit date or players seen, the same on the dashboard and on Academies.
--  5. The coach's and the Coaches screen's season figures (submitted, selected) are of the newest scouting season that has
--     camps while the current one has none yet (camp_figures_season), and say which season they are of.
--  6. An academy that was visited or sent players to a camp is "Observed" by itself; Partner and Official stay as set.
--  7. An academy's active players: the ones the coach keeps (added or saved in the portal, or at a camp of the season of
--     the figures), not in a Tony squad of the running season (academy_player_active).
--  8. Unpublished decisions are reminded once per camp even when the daily run missed the day; player.status reaches the
--     coach when a player joins a Tony squad of the running season or leaves it.
-- 10. Match opponents lose the file's debris: ".docx", the date in the name, "Match", the competition ("TDS U14").
--
-- Safe to run twice.

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if; -- already in place (the new text may contain the old one)
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

-- ───────── 1 · Finance: months and totals over every entry ─────────
create or replace function public.finance_months(p_accounts uuid[] default null)
returns table(month text, entries bigint)
language sql stable security invoker set search_path = public as $$
  select to_char(day, 'YYYY-MM'), count(*)
    from public.finance_tx
   where coalesce(cardinality(p_accounts), 0) = 0 or account_id = any(p_accounts)
   group by 1 order by 1 desc
$$;

-- p_month 'YYYY-MM' or null for every month; p_types uses '—' for entries without a type; p_q searches description, payee and type
create or replace function public.finance_totals(p_accounts uuid[] default null, p_month text default null, p_types text[] default null, p_q text default null)
returns jsonb
language sql stable security invoker set search_path = public as $$
  with t as (
    select * from public.finance_tx
     where (coalesce(cardinality(p_accounts), 0) = 0 or account_id = any(p_accounts))
       and (p_month is null or (day >= to_date(p_month || '-01', 'YYYY-MM-DD') and day < (to_date(p_month || '-01', 'YYYY-MM-DD') + interval '1 month')::date))
       and (coalesce(length(trim(p_q)), 0) < 2 or description ilike '%' || trim(p_q) || '%' or payee ilike '%' || trim(p_q) || '%' or type ilike '%' || trim(p_q) || '%')),
  f as (select * from t where coalesce(cardinality(p_types), 0) = 0 or coalesce(type, '—') = any(p_types))
  select jsonb_build_object(
    'spent', (select coalesce(sum(amount_out), 0) from f),
    'received', (select coalesce(sum(amount_in), 0) from f),
    'entries', (select count(*) from f),
    'with_receipt', (select count(*) from f where file_id is not null or invoice_ref is not null),
    'types', (select coalesce(jsonb_agg(x order by x), '[]'::jsonb) from (select distinct coalesce(type, '—') x from t) q),
    'by_type', (select coalesce(jsonb_agg(jsonb_build_array(x, s) order by s desc), '[]'::jsonb)
                  from (select coalesce(type, '—') x, sum(amount_out) s from f where amount_out > 0 group by 1 order by 2 desc limit 10) q))
$$;
grant execute on function public.finance_months(uuid[]) to authenticated;
grant execute on function public.finance_totals(uuid[], text, text[], text) to authenticated;

-- ───────── 4 · the funnel's age groups are the district stage's ─────────
select pg_temp.patch_fn('public.season_funnel(uuid)',
  $o$(select coalesce(age_group,'Other') g, count(distinct player_id) n from x group by 1)$o$,
  $n$(select coalesce(age_group,'Other') g, count(distinct player_id) n from x where stage = 'district' group by 1)$n$);
select pg_temp.patch_fn('public.dashboard_scouting(uuid)',
  $o$'absent', (select count(*) from cp where status in ('absent','declined'))$o$,
  $n$'absent', (select count(distinct player_id) from cp where status in ('absent','declined'))$n$);

-- ───────── 3 · an academy was visited when it has a visit date or players seen ─────────
select pg_temp.patch_fn('public.dashboard_scouting(uuid)',
  $o$'academies_visited', (select count(*) from acs where visit_date is not null)$o$,
  $n$'academies_visited', (select count(*) from acs where visit_date is not null or scouted > 0)$n$);
select pg_temp.patch_fn('public.dashboard_scouting(uuid)',
  $o$'visited', (select count(*) from acs where acs.region_id = g.id and visit_date is not null)$o$,
  $n$'visited', (select count(*) from acs where acs.region_id = g.id and (visit_date is not null or scouted > 0))$n$);
select pg_temp.patch_fn('public.dashboard_scouting(uuid)',
  $o$'visited', (select count(*) from public.academy_seasons x where x.season_id = s.id and x.visit_date is not null)$o$,
  $n$'visited', (select count(*) from public.academy_seasons x where x.season_id = s.id and (x.visit_date is not null or x.scouted > 0))$n$);

-- ───────── 5 · the season of the camp figures ─────────
-- The current scouting season once it has a camp; until then the newest season that has camps.
create or replace function public.camp_figures_season(p_project uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select s.id from public.seasons s where s.project_id = p_project and s.is_current_scouting
        and exists (select 1 from public.camps c where c.season_id = s.id and c.status <> 'cancelled')),
    (select s.id from public.seasons s where s.project_id = p_project
        and exists (select 1 from public.camps c where c.season_id = s.id and c.status <> 'cancelled') order by s.label desc limit 1),
    (select s.id from public.seasons s where s.project_id = p_project and s.is_current_scouting))
$$;

select pg_temp.patch_fn('public.coach_standing(uuid)',
  $o$select id into v_season from public.seasons where project_id = ctx.v_project and is_current_scouting;$o$,
  $n$v_season := public.camp_figures_season(ctx.v_project);$n$);
select pg_temp.patch_fn('public.coach_standing(uuid)',
  $o$'region', (select name from public.regions where id = v_region))$o$,
  $n$'region', (select name from public.regions where id = v_region), 'season', (select label from public.seasons where id = v_season))$n$);
select pg_temp.patch_fn('public.coaches_overview()',
  $o$join public.seasons se on se.id = c.season_id and se.is_current_scouting$o$,
  $n$join public.seasons se on se.id = c.season_id and se.id = public.camp_figures_season(p.project_id)$n$);
select pg_temp.patch_fn('public.coaches_overview()',
  $o$'level', public.level_of(p.project_id, public.user_points(p.id))->>'label',$o$,
  $n$'level', public.level_of(p.project_id, public.user_points(p.id))->>'label',
    'figures_season', (select label from public.seasons where id = public.camp_figures_season(p.project_id)),$n$);

-- ───────── 7 · an academy's active players ─────────
alter table public.players add column if not exists portal_saved_at timestamptz;
comment on column public.players.portal_saved_at is 'When the academy coach last saved this player in the portal (coach_save_player).';

create or replace function public.academy_player_active(p public.players) returns boolean
language sql stable security definer set search_path = public as $$
  select p.squad_status = 'active' and p.merged_into is null and p.archived_at is null
     and not exists (select 1 from public.team_players tp join public.teams t on t.id = tp.team_id join public.seasons s on s.id = t.season_id
                      where tp.player_id = p.id and tp.status <> 'left' and s.is_current_operational)
     and (p.source = 'portal' or p.portal_saved_at is not null
          or exists (select 1 from public.camp_participants cp join public.camps c on c.id = cp.camp_id
                      where cp.player_id = p.id and cp.status <> 'removed' and c.season_id = public.camp_figures_season(p.project_id)))
$$;
comment on function public.academy_player_active(public.players) is
  'An academy''s active player: squad status active, not in a Tony squad of the running season, and kept by the coach (added or saved in the portal) or at a camp of the season of the camp figures.';

select pg_temp.patch_fn('public.coach_save_player(uuid,jsonb)',
  $o$squad_status = coalesce(nullif(p->>'squad_status',''), squad_status)
     where id = p_id$o$,
  $n$squad_status = coalesce(nullif(p->>'squad_status',''), squad_status), portal_saved_at = now()
     where id = p_id$n$);
select pg_temp.patch_fn('public.coach_save_player(uuid,jsonb)',
  $o$school, sector, joined_year, squad_status)$o$,
  $n$school, sector, joined_year, squad_status, portal_saved_at)$n$);
select pg_temp.patch_fn('public.coach_save_player(uuid,jsonb)',
  $o$nullif(p->>'joined_year','')::int, coalesce(nullif(p->>'squad_status',''), 'active'))$o$,
  $n$nullif(p->>'joined_year','')::int, coalesce(nullif(p->>'squad_status',''), 'active'), now())$n$);

select pg_temp.patch_fn('public.coaches_overview()',
  $o$(select count(*) from public.players x where x.academy_id = a.id and x.merged_into is null and x.archived_at is null and x.squad_status = 'active')$o$,
  $n$(select count(*) from public.players x where x.academy_id = a.id and public.academy_player_active(x))$n$);
select pg_temp.patch_fn('public.academy_activity(uuid)',
  $o$(select count(*) from public.players where academy_id = p_academy and merged_into is null and archived_at is null and squad_status = 'active')$o$,
  $n$(select count(*) from public.players x where x.academy_id = p_academy and public.academy_player_active(x))$n$);
select pg_temp.patch_fn('public.academy_activity(uuid)',
  $o$(select count(*) from public.players where academy_id = p_academy and merged_into is null and archived_at is null and photo_path is not null)$o$,
  $n$(select count(*) from public.players x where x.academy_id = p_academy and public.academy_player_active(x) and x.photo_path is not null)$n$);
select pg_temp.patch_fn('public.coach_squad(uuid)',
  $o$'squad_status', p.squad_status, 'pool_status', p.pool_status,$o$,
  $n$'squad_status', p.squad_status, 'pool_status', p.pool_status, 'active', public.academy_player_active(p),$n$);

-- ───────── 6 · "Observed" follows the visits and the camps ─────────
create or replace function public.academy_mark_observed(p_academy uuid) returns void
language sql security definer set search_path = public as $$
  update public.academies a set programme_status = 'observed'
   where a.id = p_academy and a.programme_status = 'registered'
     and (exists (select 1 from public.academy_seasons x where x.academy_id = a.id and (x.visit_date is not null or x.scouted > 0))
          or exists (select 1 from public.camp_participants cp join public.players p on p.id = cp.player_id where p.academy_id = a.id and cp.status <> 'removed'))
$$;

revoke execute on function public.academy_mark_observed(uuid) from public, anon, authenticated;

create or replace function public.academy_observed_trg() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'academy_seasons' then
    if new.visit_date is not null or new.scouted > 0 then perform public.academy_mark_observed(new.academy_id); end if;
  elsif tg_table_name = 'camp_participants' then
    if new.status <> 'removed' then perform public.academy_mark_observed((select academy_id from public.players where id = new.player_id)); end if;
  elsif new.academy_id is not null then -- players: moved to another academy
    perform public.academy_mark_observed(new.academy_id);
  end if;
  return null;
end $$;

drop trigger if exists academy_seasons_observed on public.academy_seasons;
create trigger academy_seasons_observed after insert or update of visit_date, scouted on public.academy_seasons
  for each row execute function public.academy_observed_trg();
drop trigger if exists cp_observed on public.camp_participants;
create trigger cp_observed after insert or update of player_id, status on public.camp_participants
  for each row execute function public.academy_observed_trg();
drop trigger if exists players_observed on public.players;
create trigger players_observed after update of academy_id on public.players
  for each row when (new.academy_id is distinct from old.academy_id) execute function public.academy_observed_trg();

-- once, for what is already there
update public.academies a set programme_status = 'observed'
 where a.programme_status = 'registered'
   and (exists (select 1 from public.academy_seasons x where x.academy_id = a.id and (x.visit_date is not null or x.scouted > 0))
        or exists (select 1 from public.camp_participants cp join public.players p on p.id = cp.player_id where p.academy_id = a.id and cp.status <> 'removed'));

-- ───────── 8 · notifications ─────────
-- a reminder that goes once per key, whenever the daily run gets to it
create table if not exists public.notification_once (key text primary key, sent_at timestamptz not null default now());
alter table public.notification_once enable row level security;
comment on table public.notification_once is 'Reminders sent once per key (decisions.unpublished: unpub:<camp>), so a missed daily run still sends them, and only once.';
insert into public.notification_once(key, sent_at)
select distinct on (data->>'camp_id') 'unpub:' || (data->>'camp_id'), created_at from public.notifications
 where type = 'decisions.unpublished' and data ? 'camp_id'
on conflict do nothing;

select pg_temp.patch_fn('public.notifications_daily()',
  $o$            where coalesce(c.ends_on, c.starts_on) = v_today - 7 and cp.decision is not null and not cp.decision_published group by c.id loop
    perform public.notify_staff('decisions.unpublished', r.project_id, public.camp_region(r.id), r.name || ': ' || r.n || ' decisions not published',
      'The camp ended a week ago. Publish the decisions so the coaches hear back.', '/scouting/camps/' || r.id, jsonb_build_object('camp_id', r.id), 'unpub:' || r.id);$o$,
  $n$            where coalesce(c.ends_on, c.starts_on) <= v_today - 7 and coalesce(c.ends_on, c.starts_on) > v_today - 60 and c.status <> 'cancelled'
              and cp.decision is not null and not cp.decision_published
              and not exists (select 1 from public.notification_once o where o.key = 'unpub:' || c.id) group by c.id loop
    perform public.notify_staff('decisions.unpublished', r.project_id, public.camp_region(r.id), r.name || ': ' || r.n || ' decisions not published',
      'The camp ended more than a week ago. Publish the decisions so the coaches hear back.', '/scouting/camps/' || r.id, jsonb_build_object('camp_id', r.id), 'unpub:' || r.id);
    insert into public.notification_once(key) values ('unpub:' || r.id) on conflict do nothing;$n$);

-- player.status: the coach hears when a player of the academy joins a Tony squad of the running season, or leaves the Tony squads
create or replace function public.players_notify_status() returns trigger
language plpgsql security definer set search_path = public as $$
declare u record; v_name text := trim(new.first_name || ' ' || new.last_name); v_team text; v_title text; v_body text;
begin
  if new.academy_id is null or new.merged_into is not null then return null; end if;
  if new.pool_status = 'tony_squad' then
    select t.name into v_team from public.team_players tp join public.teams t on t.id = tp.team_id join public.seasons s on s.id = t.season_id
     where tp.player_id = new.id and tp.status <> 'left' and s.is_current_operational order by tp.created_at desc limit 1;
    if v_team is null then return null; end if; -- a squad of an earlier season, read from the history
    v_title := v_name || ' joined a Tony squad'; v_body := 'Now in ' || v_team || '. Well done for bringing this player through.';
  elsif new.pool_status = 'released' and old.pool_status = 'tony_squad' then
    v_title := v_name || ' left the Tony squads'; v_body := v_name || ' is no longer in a Tony squad.';
  else
    return null;
  end if;
  for u in select id from public.profiles where academy_id = new.academy_id and role = 'coach' and status = 'active' loop
    perform public.notify('player.status', u.id, v_title, v_body, '/squad?player=' || new.id,
      jsonb_build_object('player', v_name, 'player_id', new.id, 'status', new.pool_status, 'team', v_team));
  end loop;
  return null;
end $$;
drop trigger if exists players_notify_status on public.players;
create trigger players_notify_status after update of pool_status on public.players
  for each row when (old.pool_status is distinct from new.pool_status) execute function public.players_notify_status();

select pg_temp.patch_fn('public.notif_rw(text,uuid,jsonb)',
  $o$  elsif p_type = 'account.approved' then$o$,
  $n$  elsif p_type = 'player.status' then
    if d->>'status' = 'tony_squad' then
      o_title := (d->>'player') || ' yinjiye mu ikipe ya Tony';
      o_body := 'Ubu ari muri ' || coalesce(d->>'team', 'ikipe ya Tony') || '. Warakoze kumugeza aha.';
    else
      o_title := (d->>'player') || ' yavuye mu makipe ya Tony';
      o_body := (d->>'player') || ' ntakiri mu ikipe ya Tony.';
    end if;
  elsif p_type = 'account.approved' then$n$);

-- ───────── 10 · match opponents without the file's debris ─────────
-- "Peace FTC - 21Jun25.docx" → "Peace FTC"; "Match TDS U14 - ES GASIZA" → "ES GASIZA"; "College de Gisenyi - U14 TDS" → "College de Gisenyi".
-- A placeholder for a column with no name ("Match 12", "Match 2026-03-08") stays as it is.
create or replace function public.talent_clean_opponent(p text) returns text
language plpgsql immutable as $$
declare s text := trim(coalesce(p, '')); seg text; keep text[] := '{}';
begin
  if s = '' then return null; end if;
  if s ~* '^match\s+[\d./-]*$' then return s; end if;
  s := regexp_replace(s, '\.(pdf|docx?|xlsx?)$', '', 'i');
  foreach seg in array regexp_split_to_array(s, '\s+-\s+|\s+-$|^-\s+') loop
    seg := trim(regexp_replace(seg, '^match\M\s*-?\s*', '', 'i'));
    continue when seg = ''
      or seg ~* '^(tds\s*)?u-?\d{1,2}(\s*tds)?$' or seg ~* '^tds$'                   -- the competition: "TDS U14", "U14 TDS"
      or seg ~* '^\d{1,2}\s*[a-z]{3,9}\.?\s*\d{2,4}$'                                 -- a date: "21Jun25", "21 June 2025"
      or seg ~ '^\d{1,2}[./-]\d{1,2}[./-]\d{2,4}$';                                   -- a date: "21-06-2025", "16.05.26"
    keep := keep || seg;
  end loop;
  return nullif(array_to_string(keep, ' - '), '');
end $$;

select pg_temp.patch_fn('public.talent_report_info(text)',
  $o$s := regexp_replace(coalesce(p_name, ''), '\.pdf$', '', 'i');$o$,
  $n$s := regexp_replace(coalesce(p_name, ''), '\.(pdf|docx?)$', '', 'i');$n$);
select pg_temp.patch_fn('public.talent_report_info(text)',
  $o$    o_opponent := nullif(o_opponent, '');
  end if;$o$,
  $n$    o_opponent := public.talent_clean_opponent(nullif(o_opponent, ''));
  end if;$n$);
select pg_temp.patch_fn('public.talent_apply_matchreport(uuid,jsonb)',
  $o$coalesce(nullif(p->>'opponent', ''), (public.talent_report_info(f.name)).o_opponent),$o$,
  $n$coalesce(public.talent_clean_opponent(nullif(p->>'opponent', '')), (public.talent_report_info(f.name)).o_opponent),$n$);
select pg_temp.patch_fn('public.talent_apply_matchstats(uuid,uuid,jsonb)',
  $o$    mid := null; v_date := nullif(m->>'date','')::date;$o$,
  $n$    mid := null; v_date := nullif(m->>'date','')::date;
    if nullif(m->>'opponent','') is not null then m := m || jsonb_build_object('opponent', public.talent_clean_opponent(m->>'opponent')); end if;$n$);

-- once, for the rows already stored
update public.matches set opponent = public.talent_clean_opponent(opponent)
 where opponent !~* '^match\s+[\d./-]*$' and public.talent_clean_opponent(opponent) is not null
   and opponent <> public.talent_clean_opponent(opponent)
   and (opponent ~* '\.(pdf|docx?)$' or opponent ~* '^match\M' or opponent ~* '\s-\s(tds\s*)?u-?\d{1,2}(\s*tds)?$');
update public.match_docs set opponent = public.talent_clean_opponent(opponent)
 where opponent is not null and public.talent_clean_opponent(opponent) is not null and opponent <> public.talent_clean_opponent(opponent)
   and (opponent ~* '\.(pdf|docx?)$' or opponent ~* '^match\M' or opponent ~* '\s-\s(tds\s*)?u-?\d{1,2}(\s*tds)?$');
update public.match_docs set name_opponent = public.talent_clean_opponent(name_opponent)
 where name_opponent is not null and public.talent_clean_opponent(name_opponent) is not null and name_opponent <> public.talent_clean_opponent(name_opponent)
   and (name_opponent ~* '\.(pdf|docx?)$' or name_opponent ~* '^match\M' or name_opponent ~* '\s-\s(tds\s*)?u-?\d{1,2}(\s*tds)?$');
