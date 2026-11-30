-- 0063 · A call-up read from the sheets keeps following the sheets
--
-- Until now any change a person made to a call-up built from the NT days (choosing another age group, writing what
-- it was for) turned it into a row of his own: its dates froze, so NT days filled in later were lost, and there was
-- no way back to "the age group is only a guess". Now:
--   · the dates and what was missed belong to the sheets, the age group, what it was for, the status, the link and
--     the notes belong to the person. Only moving the dates by hand takes the call-up away from the sheets;
--   · the age group can be handed back to the guess (team_guessed set to true puts the group of his age back);
--   · a call-up whose first NT day moves (a day filled in late, or corrected) stays the same row, with what was
--     written on it, and is not announced a second time; two call-ups that grow into one keep what was written;
--   · a call-up the sheets stop showing is kept as the person's own when he wrote what it was for.
-- Safe to run twice.

create or replace function public.nt_callups_touch() returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  if coalesce(current_setting('pluribus.system', true), '') <> 'on' then
    if new.source = 'attendance' and (new.starts_on is distinct from old.starts_on or new.ends_on is distinct from old.ends_on) then
      new.source := 'manual';
    end if;
    if new.team_guessed and not old.team_guessed then
      new.nt_team := (select public.nt_team_for(p.birth_year, new.starts_on) from public.players p where p.id = new.player_id);
    elsif new.nt_team is distinct from old.nt_team then
      new.team_guessed := false;
    end if;
  end if;
  return new;
end $$;

-- NT days no more than six days apart are one call-up.
create or replace function public.nt_derive(p_project uuid) returns int
language plpgsql security definer set search_path = public as $$
declare v_was text := coalesce(current_setting('pluribus.system', true), ''); n int := 0;
begin
  perform set_config('pluribus.system', 'on', true);
  create temp table if not exists _nt (player_id uuid, starts_on date, ends_on date, sessions int, matches int, team_id uuid) on commit drop;
  truncate _nt;
  insert into _nt
  with marks as (
    select a.player_id, d.day, d.team_id, 1 s, 0 m
      from public.attendance a join public.team_days d on d.id = a.day_id join public.teams t on t.id = d.team_id
     where t.project_id = p_project and coalesce(a.minutes, 0) = 0 and public.attendance_code_key(a.code) = 'NT'
    union all
    select tp.player_id, s.day, s.team_id, 0, 1
      from public.team_match_sheets s join public.teams t on t.id = s.team_id
     cross join lateral jsonb_array_elements(s.rows) r
      join public.team_players tp on tp.team_id = s.team_id
      join public.players p on p.id = tp.player_id
     where t.project_id = p_project and s.day is not null and upper(r->>'s') = 'NT'
       and public.talent_norm((public.talent_parse_name(r->>'n')).o_name) = any(public.talent_player_keys(p.id))
  ), g as (
    select m.*, sum(case when m.day - m.prev > 6 or m.prev is null then 1 else 0 end) over (partition by m.player_id order by m.day, m.s desc) grp
      from (select marks.*, lag(day) over (partition by player_id order by day, s desc) prev from marks) m
  )
  select player_id, min(day), max(day), sum(s)::int, sum(m)::int, (array_agg(team_id order by day desc))[1] from g group by player_id, grp;

  -- a window a person (by moving its dates) or the workbook already describes is theirs
  delete from _nt w where exists (select 1 from public.nt_callups c where c.player_id = w.player_id and c.source <> 'attendance'
                                    and c.starts_on <= w.ends_on + 3 and coalesce(c.ends_on, c.starts_on) >= w.starts_on - 3);
  -- the first NT day of a call-up moved: it is the same call-up. It moves with its window, keeps what a person wrote
  -- on it, and is not news again. Where two call-ups grew into one, the one a person completed stays.
  create temp table if not exists _nt_move (id uuid, player_id uuid, old_start date, new_start date) on commit drop;
  truncate _nt_move;
  insert into _nt_move
  with orphan as (
    select c.id, c.player_id, c.starts_on, coalesce(c.ends_on, c.starts_on) ends_on,
           (not c.team_guessed or c.event is not null or c.notes is not null or c.link is not null or c.status <> 'joined') written
      from public.nt_callups c
     where c.project_id = p_project and c.source = 'attendance'
       and not exists (select 1 from _nt w where w.player_id = c.player_id and w.starts_on = c.starts_on)
  ), free as (
    select w.player_id, w.starts_on, w.ends_on from _nt w
     where not exists (select 1 from public.nt_callups c where c.source = 'attendance' and c.player_id = w.player_id and c.starts_on = w.starts_on)
  ), first_window as (
    select distinct on (o.id) o.id, o.player_id, o.starts_on, o.written, f.starts_on new_start
      from orphan o join free f on f.player_id = o.player_id and o.starts_on <= f.ends_on and o.ends_on >= f.starts_on
     order by o.id, f.starts_on
  )
  select distinct on (player_id, new_start) id, player_id, starts_on, new_start from first_window order by player_id, new_start, written desc, starts_on;
  update public.nt_callups c
     set starts_on = m.new_start,
         nt_team = case when c.team_guessed then public.nt_team_for(p.birth_year, m.new_start) else c.nt_team end
    from _nt_move m join public.players p on p.id = m.player_id where c.id = m.id;
  insert into public.notification_once(key)
  select 'nt:' || m.player_id || ':' || m.new_start from _nt_move m
   where exists (select 1 from public.notification_once o where o.key = 'nt:' || m.player_id || ':' || m.old_start)
  on conflict do nothing;

  -- two call-ups grew into one (the days between them were filled in): the one that already stands at the first NT day
  -- stays, and takes what a person wrote on the other when nothing was written on it
  create temp table if not exists _nt_fold (id uuid, anchor uuid) on commit drop;
  truncate _nt_fold;
  insert into _nt_fold
  select distinct on (c.id) c.id, a.id
    from public.nt_callups c
    join _nt w on w.player_id = c.player_id and c.starts_on <= w.ends_on and coalesce(c.ends_on, c.starts_on) >= w.starts_on
    join public.nt_callups a on a.source = 'attendance' and a.player_id = w.player_id and a.starts_on = w.starts_on
   where c.project_id = p_project and c.source = 'attendance'
     and not exists (select 1 from _nt x where x.player_id = c.player_id and x.starts_on = c.starts_on)
   order by c.id, w.starts_on;
  update public.nt_callups a
     set nt_team = case when o.team_guessed then a.nt_team else o.nt_team end, team_guessed = o.team_guessed,
         event = o.event, notes = o.notes, link = o.link, status = o.status
    from (select distinct on (f.anchor) f.anchor, c.* from _nt_fold f join public.nt_callups c on c.id = f.id
           where not c.team_guessed or c.event is not null or c.notes is not null or c.link is not null or c.status <> 'joined'
           order by f.anchor, c.starts_on) o
   where a.id = o.anchor and a.team_guessed and a.event is null and a.notes is null and a.link is null and a.status = 'joined';
  update public.nt_appearances ap set callup_id = f.anchor from _nt_fold f where ap.callup_id = f.id;
  delete from public.nt_callups c using _nt_fold f where c.id = f.id;

  -- the sheets no longer show it at all: it stays as the person's own when he wrote what it was for, and goes otherwise
  update public.nt_callups c set source = 'manual'
   where c.project_id = p_project and c.source = 'attendance'
     and (c.event is not null or c.notes is not null or c.link is not null)
     and not exists (select 1 from _nt w where w.player_id = c.player_id and w.starts_on = c.starts_on)
     and not exists (select 1 from public.nt_callups o where o.player_id = c.player_id and o.id <> c.id and o.source <> 'attendance'
                        and o.starts_on <= coalesce(c.ends_on, c.starts_on) + 3 and coalesce(o.ends_on, o.starts_on) >= c.starts_on - 3);
  delete from public.nt_callups c where c.project_id = p_project and c.source = 'attendance'
     and not exists (select 1 from _nt w where w.player_id = c.player_id and w.starts_on = c.starts_on);

  -- a call-up that is a person's or the workbook's takes the count of what was missed from the sheets (none is none)
  update public.nt_callups c set sessions_missed = x.s, matches_missed = x.m, tony_team_id = coalesce(c.tony_team_id, x.team_id)
    from (select c2.id, coalesce(sum(case when a.kind = 's' then 1 end), 0)::int s, coalesce(sum(case when a.kind = 'm' then 1 end), 0)::int m, (array_agg(a.team_id))[1] team_id
            from public.nt_callups c2
            left join lateral (
              select 's' kind, d.team_id from public.attendance a2 join public.team_days d on d.id = a2.day_id
               where a2.player_id = c2.player_id and coalesce(a2.minutes, 0) = 0 and public.attendance_code_key(a2.code) = 'NT'
                 and d.day between c2.starts_on - 3 and coalesce(c2.ends_on, c2.starts_on) + 3
              union all
              select 'm', s.team_id from public.team_match_sheets s cross join lateral jsonb_array_elements(s.rows) r
               where s.day between c2.starts_on - 3 and coalesce(c2.ends_on, c2.starts_on) + 3 and upper(r->>'s') = 'NT'
                 and exists (select 1 from public.team_players tp where tp.team_id = s.team_id and tp.player_id = c2.player_id)
                 and public.talent_norm((public.talent_parse_name(r->>'n')).o_name) = any(public.talent_player_keys(c2.player_id))
            ) a on true
           where c2.project_id = p_project and c2.source <> 'attendance' group by c2.id) x
   where c.id = x.id and (c.sessions_missed, c.matches_missed) is distinct from (x.s, x.m);

  insert into public.nt_callups(project_id, player_id, nt_team, team_guessed, starts_on, ends_on, status, source, sessions_missed, matches_missed, tony_team_id, created_by)
  select p_project, w.player_id, public.nt_team_for(p.birth_year, w.starts_on), true, w.starts_on, w.ends_on, 'joined', 'attendance', w.sessions, w.matches, w.team_id, null
    from _nt w join public.players p on p.id = w.player_id
  on conflict (player_id, starts_on) where source = 'attendance'
  do update set ends_on = excluded.ends_on, sessions_missed = excluded.sessions_missed, matches_missed = excluded.matches_missed, tony_team_id = excluded.tony_team_id
   where (public.nt_callups.ends_on, public.nt_callups.sessions_missed, public.nt_callups.matches_missed) is distinct from (excluded.ends_on, excluded.sessions_missed, excluded.matches_missed);
  get diagnostics n = row_count;
  perform set_config('pluribus.system', v_was, true);
  return n;
end $$;
revoke execute on function public.nt_derive(uuid) from public, anon, authenticated;

-- once: call-ups that became "entered here" only because someone chose an age group or wrote what it was for,
-- before this change, go back to following the sheets. Rows changed after this change went live are left alone.
do $$ declare r record; begin
  perform set_config('pluribus.system', 'on', true);
  update public.nt_callups c set source = 'attendance'
   where c.source = 'manual' and c.created_by is null and c.file_id is null and c.updated_at < timestamptz '2026-12-01 00:00:00+00'
     and exists (select 1 from public.attendance a join public.team_days d on d.id = a.day_id
                  where a.player_id = c.player_id and d.day = c.starts_on and coalesce(a.minutes, 0) = 0 and public.attendance_code_key(a.code) = 'NT')
     and not exists (select 1 from public.nt_callups o where o.player_id = c.player_id and o.source = 'attendance' and o.starts_on = c.starts_on);
  perform set_config('pluribus.system', '', true);
  for r in select distinct project_id from public.teams loop perform public.nt_derive(r.project_id); end loop;
end $$;

comment on column public.nt_callups.source is 'attendance: its dates and what was missed follow the NT days of the presence sheets, while the age group, what it was for, the status, the link and the notes are kept as a person wrote them. sheet: a row of the workbook. manual: entered on the screen, or its dates were moved there.';
comment on column public.nt_callups.team_guessed is 'The age group is the one of the player''s age, not confirmed by a person. Setting it back to true puts the age group of his age back.';
