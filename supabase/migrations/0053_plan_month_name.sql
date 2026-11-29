-- 0053 · A session plan's month comes from the month's name in its folder
--
-- The coaches number the month folders by their place in the season ("3 - November", "11 - July") in 2025-26
-- and by the calendar ("9 - September - 1") in 2026-27. The month was read from the number, so 215 plans of
-- 2025-26 were filed under the wrong month (November 2025 showed as March 2025). The name decides; the number
-- is used only when the folder has no month name.

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if;
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

create or replace function public.talent_plan_month(p_path text) returns text
language sql immutable set search_path = public as $$
  select substring(p_path from '/(\d{4})/') || '-' || coalesce(
    case lower(left(substring(p_path from '/\d{4}/\d{1,2}\s*-\s*([A-Za-z]{3,})'), 3))
      when 'jan' then '01' when 'feb' then '02' when 'mar' then '03' when 'apr' then '04' when 'may' then '05' when 'jun' then '06'
      when 'jul' then '07' when 'aug' then '08' when 'sep' then '09' when 'oct' then '10' when 'nov' then '11' when 'dec' then '12' end,
    lpad(substring(p_path from '/\d{4}/(\d{1,2})\s*-'), 2, '0'))
$$;

select pg_temp.patch_fn('public.link_talent_content(uuid)'::regprocedure,
  $q$(substring(f.path from '/(\d{4})/') || '-' || lpad(substring(f.path from '/\d{4}/(\d{1,2})\s*-'), 2, '0'))$q$,
  $q$public.talent_plan_month(f.path)$q$);

-- the plans already filed
update public.training_sessions s set month = public.talent_plan_month(f.path)
  from public.talent_files f
 where f.id = s.file_id and public.talent_plan_month(f.path) is not null and s.month is distinct from public.talent_plan_month(f.path);
