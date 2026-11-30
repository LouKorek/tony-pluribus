-- 0062 · The squad summary reads each attendance cell once
--
-- team_summary worked out the meaning of a code cell by cell through attendance_class(), and again for the players
-- marked OUT, once per pair of their days. The U20 summary took 2.7 seconds. Each cell is now read once, its code
-- looked up in one join, and every later step uses that reading. Same results. Safe to run twice.

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if;
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

select pg_temp.patch_fn('public.team_summary(uuid)',
$o$  ), cells as (
    select a.player_id, d.day, d.seq, coalesce(a.minutes, 0) as minutes,
           public.attendance_class((select project_id from proj), a.code, a.minutes) as class
      from public.attendance a join days d on d.id = a.day_id
     where d.kind = 'training'
  ), att as ($o$,
$n$  ), allc as materialized (
    -- every cell of the team, read once: the key of its code (a day with minutes has none)
    select a.player_id, d.day, d.seq, d.kind, coalesce(a.minutes, 0) as minutes, a.code,
           case when coalesce(a.minutes, 0) > 0 then null else public.attendance_code_key(a.code) end as key
      from public.attendance a join days d on d.id = a.day_id
  ), cells as (
    select c.player_id, c.day, c.seq, c.minutes,
           case when c.minutes > 0 then 'present' when c.key is null then null when c.key ~ '^U\d\d$' then 'other_team' else coalesce(ac.class, 'unknown') end as class
      from allc c left join public.attendance_codes ac on ac.project_id = (select project_id from proj) and ac.code = c.key
     where c.kind = 'training'
  ), att as ($n$);

select pg_temp.patch_fn('public.team_summary(uuid)',
$o$    select a.player_id, coalesce(sum(a.minutes), 0) as minutes
      from public.attendance a join days d on d.id = a.day_id where d.kind = 'training' group by a.player_id
  ), lastcell as (
    select distinct on (a.player_id) a.player_id, public.attendance_code_key(a.code) as code, d.day
      from public.attendance a join days d on d.id = a.day_id
     where a.code is not null or coalesce(a.minutes, 0) > 0
     order by a.player_id, d.day desc, d.seq desc
  ), outs as (
    select l.player_id,
           (select min(d2.day) from public.attendance a2 join days d2 on d2.id = a2.day_id
             where a2.player_id = l.player_id and public.attendance_code_key(a2.code) = 'OUT'
               and not exists (select 1 from public.attendance a3 join days d3 on d3.id = a3.day_id
                                where a3.player_id = l.player_id and d3.day > d2.day and public.attendance_code_key(a3.code) is distinct from 'OUT'
                                  and (a3.code is not null or coalesce(a3.minutes, 0) > 0))) as out_since
      from lastcell l where l.code = 'OUT'$o$,
$n$    select c.player_id, coalesce(sum(c.minutes), 0) as minutes
      from allc c where c.kind = 'training' group by c.player_id
  ), lastcell as (
    select distinct on (c.player_id) c.player_id, c.key as code, c.day
      from allc c
     where c.code is not null or c.minutes > 0
     order by c.player_id, c.day desc, c.seq desc
  ), outs as (
    select l.player_id,
           (select min(c2.day) from allc c2
             where c2.player_id = l.player_id and c2.key = 'OUT'
               and not exists (select 1 from allc c3
                                where c3.player_id = l.player_id and c3.day > c2.day and c3.key is distinct from 'OUT'
                                  and (c3.code is not null or c3.minutes > 0))) as out_since
      from lastcell l where l.code = 'OUT'$n$);
