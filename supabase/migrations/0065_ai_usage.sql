-- 0065 · What the AI costs
--
-- The assistant and the reading of documents are paid by use. The system now counts every request it sends (the
-- tokens the service reports, at the published price of the model) so the owner can see, at any moment, how much
-- was used since the month began, how much of the amount he set is left, and where the month is heading.
-- This is the system's own count: the balance itself lives in the AI service's console, and other uses of the same
-- key are not seen here. Safe to run twice.

-- USD per million tokens. A model that is not listed is counted without a cost, and the screen says so.
create table if not exists public.ai_prices (
  model text primary key,
  input numeric not null,
  cache_write numeric not null,
  cache_read numeric not null,
  output numeric not null,
  updated_at timestamptz not null default now()
);
alter table public.ai_prices enable row level security;
drop policy if exists ai_prices_read on public.ai_prices;
create policy ai_prices_read on public.ai_prices for select to authenticated using ((select public.is_admin()));
grant select on public.ai_prices to authenticated;
comment on table public.ai_prices is 'The published price of each AI model, in USD per million tokens: input, writing to the cache (5 minutes), reading from the cache, output. Change a row when the price changes.';
insert into public.ai_prices (model, input, cache_write, cache_read, output) values
  ('claude-opus-5-5', 4, 5, 0.20, 20),
  ('claude-sonnet-5-5', 2, 2.5, 0.10, 10),
  ('claude-haiku-5-5', 0.10, 0.125, 0.01, 0.50)
on conflict (model) do nothing;

create table if not exists public.ai_usage (
  id bigint generated always as identity primary key,
  project_id uuid not null references public.projects(id) on delete cascade,
  at timestamptz not null default now(),
  source text not null check (source in ('assistant', 'documents')),
  model text not null,
  input int not null default 0,          -- tokens sent that were not in the cache
  cache_write int not null default 0,    -- tokens sent and written to the cache
  cache_read int not null default 0,     -- tokens read from the cache
  output int not null default 0,         -- tokens written by the model, its thinking included
  cost_usd numeric(12, 6),               -- at the price of that day; null when the model has no price here
  user_id uuid references public.profiles(id) on delete set null
);
create index if not exists ai_usage_project_at on public.ai_usage(project_id, at);
alter table public.ai_usage enable row level security;
drop policy if exists ai_usage_read on public.ai_usage;
create policy ai_usage_read on public.ai_usage for select to authenticated using (project_id = (select public.my_project()) and (select public.is_admin()));
grant select on public.ai_usage to authenticated;
comment on table public.ai_usage is 'One row per question to the assistant and per document read: the tokens the AI service reported and what they cost. source: assistant | documents.';

-- The amount the owner wants to spend on AI in a month, and the day of the month the count starts again.
create table if not exists public.ai_budget (
  project_id uuid primary key references public.projects(id) on delete cascade,
  monthly_usd numeric not null check (monthly_usd > 0),
  reset_day int not null default 1 check (reset_day between 1 and 28),
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);
alter table public.ai_budget enable row level security;
drop policy if exists ai_budget_read on public.ai_budget;
create policy ai_budget_read on public.ai_budget for select to authenticated using (project_id = (select public.my_project()) and (select public.is_admin()));
grant select on public.ai_budget to authenticated;
comment on table public.ai_budget is 'The monthly amount set for AI use (USD) and the day of the month the count starts again. Set on the AI assistant screen by the owner or an admin.';

insert into public.notification_types (code, audience, category, label, description, default_in_app, default_push, group_window, sort) values
  ('ai.budget', '{owner,admin}', 'system', 'AI use against the budget', 'AI use reached 80% of the amount set for the month, or passed it. Once for each.', true, true, null, 87)
on conflict (code) do update set audience = excluded.audience, category = excluded.category, label = excluded.label, description = excluded.description, sort = excluded.sort;

-- the month of the count that holds p_day: from the reset day to the day before the next one
create or replace function public.ai_cycle(p_project uuid, p_day date default null) returns table(starts date, ends date)
language sql stable security definer set search_path = public as $$
  with d as (select coalesce(p_day, (now() at time zone 'Africa/Kigali')::date) today, coalesce((select reset_day from public.ai_budget where project_id = p_project), 1) reset_day),
       s as (select today, case when extract(day from today)::int >= reset_day then make_date(extract(year from today)::int, extract(month from today)::int, reset_day)
                                else (make_date(extract(year from today)::int, extract(month from today)::int, reset_day) - interval '1 month')::date end starts from d)
  select starts, (starts + interval '1 month')::date from s
$$;
revoke execute on function public.ai_cycle(uuid, date) from public, anon, authenticated;

-- 80% of the month's amount, and the amount itself: the owner and the admins hear once for each
create or replace function public.ai_budget_check(p_project uuid) returns void
language plpgsql security definer set search_path = public as $$
declare b public.ai_budget; c record; v_used numeric; v_mark int;
begin
  select * into b from public.ai_budget where project_id = p_project;
  if b.project_id is null then return; end if;
  select * into c from public.ai_cycle(p_project);
  select coalesce(sum(cost_usd), 0) into v_used from public.ai_usage
   where project_id = p_project and (at at time zone 'Africa/Kigali')::date >= c.starts and (at at time zone 'Africa/Kigali')::date < c.ends;
  v_mark := case when v_used >= b.monthly_usd then 100 when v_used >= b.monthly_usd * 0.8 then 80 end;
  if v_mark is null then return; end if;
  insert into public.notification_once(key) values ('aib:' || p_project || ':' || c.starts || ':' || v_mark) on conflict do nothing;
  if not found then return; end if;
  -- the lower mark is not news once the higher one was passed
  insert into public.notification_once(key) values ('aib:' || p_project || ':' || c.starts || ':80') on conflict do nothing;
  perform public.notify_staff('ai.budget', p_project, null,
    case v_mark when 100 then 'AI use passed the amount set for the month' else 'AI use reached 80% of the amount set for the month' end,
    '$' || to_char(v_used, 'FM999,990.00') || ' of $' || to_char(b.monthly_usd, 'FM999,990.00') || ' used since ' || to_char(c.starts, 'FMDD Mon') || '. The count starts again on ' || to_char(c.ends, 'FMDD Mon')
      || '. Nothing stops: this is the amount you set, not the balance of the AI service.',
    '/assistant?use=1', jsonb_build_object('mark', v_mark, 'used_usd', round(v_used, 2)));
end $$;
revoke execute on function public.ai_budget_check(uuid) from public, anon, authenticated;

-- Called once per question by the assistant (as the person who asked) and once per document by the reader.
create or replace function public.ai_usage_add(p_source text, p_model text, p_input int, p_cache_write int, p_cache_read int, p_output int, p_project uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_project uuid := case when auth.uid() is null then p_project else public.my_project() end;
  v_in int := greatest(0, least(coalesce(p_input, 0), 50000000)); v_cw int := greatest(0, least(coalesce(p_cache_write, 0), 50000000));
  v_cr int := greatest(0, least(coalesce(p_cache_read, 0), 50000000)); v_out int := greatest(0, least(coalesce(p_output, 0), 50000000));
begin
  if v_project is null or p_source is null or p_source not in ('assistant', 'documents') or coalesce(p_model, '') = '' then return; end if;
  if auth.uid() is not null and not coalesce(public.is_staff(), false) then return; end if;
  if v_in + v_cw + v_cr + v_out = 0 then return; end if;
  insert into public.ai_usage(project_id, source, model, input, cache_write, cache_read, output, cost_usd, user_id)
  values (v_project, p_source, left(p_model, 80), v_in, v_cw, v_cr, v_out,
          (select (v_in * p.input + v_cw * p.cache_write + v_cr * p.cache_read + v_out * p.output) / 1000000.0 from public.ai_prices p where p.model = p_model),
          auth.uid());
  perform public.ai_budget_check(v_project);
end $$;
revoke execute on function public.ai_usage_add(text, text, int, int, int, int, uuid) from public, anon;
grant execute on function public.ai_usage_add(text, text, int, int, int, int, uuid) to authenticated, service_role;

-- The owner or an admin sets the month's amount and the day the count starts again. No amount removes it.
create or replace function public.ai_budget_set(p_monthly_usd numeric, p_reset_day int default 1) returns void
language plpgsql security definer set search_path = public as $$
declare v_project uuid := public.my_project();
begin
  if v_project is null or not coalesce(public.is_admin(), false) then raise exception 'Only the owner or an admin sets the AI budget'; end if;
  if p_monthly_usd is null or p_monthly_usd <= 0 then delete from public.ai_budget where project_id = v_project; return; end if;
  if p_reset_day is null or p_reset_day not between 1 and 28 then raise exception 'The day the count starts again is between 1 and 28'; end if;
  insert into public.ai_budget(project_id, monthly_usd, reset_day, updated_by) values (v_project, round(p_monthly_usd, 2), p_reset_day, auth.uid())
  on conflict (project_id) do update set monthly_usd = excluded.monthly_usd, reset_day = excluded.reset_day, updated_by = excluded.updated_by, updated_at = now();
  perform public.ai_budget_check(v_project);
end $$;
revoke execute on function public.ai_budget_set(numeric, int) from public, anon;
grant execute on function public.ai_budget_set(numeric, int) to authenticated;

-- Everything the "AI use" panel shows, for the owner and the admins.
create or replace function public.ai_usage_overview() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_project uuid := public.my_project(); c record; b public.ai_budget; v_today date := (now() at time zone 'Africa/Kigali')::date;
  v_used numeric; v_since date; v_from date; v_days int; v_pace numeric; v_left int; v_forecast numeric;
begin
  if v_project is null or not coalesce(public.is_admin(), false) then return null; end if;
  select * into c from public.ai_cycle(v_project);
  select * into b from public.ai_budget where project_id = v_project;
  select min((at at time zone 'Africa/Kigali')::date) into v_since from public.ai_usage where project_id = v_project;
  select coalesce(sum(cost_usd), 0) into v_used from public.ai_usage u
   where u.project_id = v_project and (u.at at time zone 'Africa/Kigali')::date >= c.starts and (u.at at time zone 'Africa/Kigali')::date < c.ends;
  -- the pace is taken from the days that were counted: the count may have begun in the middle of the month
  v_from := greatest(c.starts, coalesce(v_since, c.starts));
  v_days := greatest(1, v_today - v_from + 1);
  v_pace := v_used / v_days;
  v_left := greatest(0, c.ends - v_today - 1);
  v_forecast := v_used + v_pace * v_left;
  return jsonb_build_object(
    'since', v_since, 'today', v_today,
    'cycle', jsonb_build_object('starts', c.starts, 'ends', c.ends, 'days_left', c.ends - v_today),
    'budget', case when b.project_id is null then null else jsonb_build_object('monthly_usd', b.monthly_usd, 'reset_day', b.reset_day) end,
    'used_usd', round(v_used, 2), 'per_day_usd', round(v_pace, 2), 'forecast_usd', round(v_forecast, 2),
    'reached_on', case when b.project_id is not null and v_pace > 0 and v_used < b.monthly_usd and v_forecast > b.monthly_usd then v_today + ceil((b.monthly_usd - v_used) / v_pace)::int end,
    'today_usd', (select round(coalesce(sum(cost_usd), 0), 2) from public.ai_usage where project_id = v_project and (at at time zone 'Africa/Kigali')::date = v_today),
    'previous_usd', (select round(coalesce(sum(u.cost_usd), 0), 2) from public.ai_usage u, public.ai_cycle(v_project, c.starts - 1) p
                      where u.project_id = v_project and (u.at at time zone 'Africa/Kigali')::date >= p.starts and (u.at at time zone 'Africa/Kigali')::date < p.ends),
    'unpriced', (select count(*) from public.ai_usage u where u.project_id = v_project and u.cost_usd is null
                    and (u.at at time zone 'Africa/Kigali')::date >= c.starts and (u.at at time zone 'Africa/Kigali')::date < c.ends),
    'by_source', coalesce((select jsonb_agg(jsonb_build_object('source', x.source, 'calls', x.calls, 'tokens_in', x.tin, 'tokens_out', x.tout, 'usd', round(x.usd, 2), 'usd_each', round(x.usd / x.calls, 3)) order by x.usd desc)
        from (select u.source, count(*) calls, sum(u.input + u.cache_write + u.cache_read) tin, sum(u.output) tout, coalesce(sum(u.cost_usd), 0) usd from public.ai_usage u
               where u.project_id = v_project and (u.at at time zone 'Africa/Kigali')::date >= c.starts and (u.at at time zone 'Africa/Kigali')::date < c.ends group by u.source) x), '[]'::jsonb),
    'by_day', coalesce((select jsonb_agg(jsonb_build_object('day', g.day::date, 'usd', round(coalesce(d.usd, 0), 2)) order by g.day)
        from generate_series(c.starts::timestamp, v_today::timestamp, interval '1 day') g(day)
        left join (select (u.at at time zone 'Africa/Kigali')::date as day, sum(u.cost_usd) usd from public.ai_usage u where u.project_id = v_project group by 1) d on d.day = g.day::date), '[]'::jsonb));
end $$;
revoke execute on function public.ai_usage_overview() from public, anon;
grant execute on function public.ai_usage_overview() to authenticated;
