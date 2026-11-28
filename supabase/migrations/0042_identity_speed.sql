-- 0042 · The identity check is cheap and runs only when it can find something
--
-- Comparing every Tony record with every other one took seconds and ran twice in every sync run.
-- Now only records that share the start of a word are compared, the small helpers are inlined by the
-- planner, and the join runs only after the files brought a new player record.

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if; -- already in place (the new text may contain the old one)
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

create or replace function public.talent_tokens_within(a text[], b text[]) returns boolean
language sql immutable as $$
  -- a slip of one letter counts in a name of two words or more; a single word may only be cut short (Cedric / Cedrick)
  select cardinality(a) > 0 and cardinality(a) <= cardinality(b)
     and not exists (select 1 from unnest(a) x where not exists (
           select 1 from unnest(b) y where y = x or (least(length(x), length(y)) >= 5 and extensions.levenshtein(x, y) <= 1
                                                      and (cardinality(a) >= 2 or x like y || '%' or y like x || '%'))))
$$;
create or replace function public.talent_names_related(a text[], b text[]) returns boolean
language sql immutable as $$
  select public.talent_tokens_within(a, b) or public.talent_tokens_within(b, a)
$$;
create or replace function public.talent_key_fits(p_tokens text[], p_keys text[]) returns boolean
language sql immutable as $$
  select exists (select 1 from unnest(p_keys) f where public.talent_names_related(p_tokens, string_to_array(f, ' ')))
$$;

create or replace function public.tony_identity_graph(p_project uuid)
returns table (x uuid, y uuid, x_name text, y_name text, x_tokens int, x_weight int, x_unsure boolean)
language sql stable security definer set search_path = public as $$
  with tony as materialized (
    select p.id, string_to_array(p.name_key, ' ') tk, k.keys, public.talent_player_years(p.id) yrs,
           trim(coalesce(p.last_name, '') || ' ' || coalesce(p.first_name, '')) nm,
           -- the first letters of every word he is known by: two records are compared only when they share one
           (select array_agg(distinct left(w, 4)) from unnest(k.keys) f, unnest(string_to_array(f, ' ')) w) pre,
           (select array_agg(tp.team_id) from public.team_players tp where tp.player_id = p.id) teams,
           ((select count(*) from public.attendance a where a.player_id = p.id) + (select count(*) from public.match_players m where m.player_id = p.id) * 5)::int as weight
      from public.players p, lateral (select public.talent_player_keys(p.id) keys) k
     where p.project_id = p_project and p.merged_into is null and coalesce(p.name_key, '') <> '' and p.identity_checked_at is null
       and (exists (select 1 from public.team_players tp where tp.player_id = p.id) or exists (select 1 from public.evaluations e where e.player_id = p.id)
            or exists (select 1 from public.measurements m where m.player_id = p.id) or exists (select 1 from public.match_players m where m.player_id = p.id))
  ), rel as materialized ( -- forms of one name, never in the same squad, ages that can agree
    select a.id x, b.id y,
           exists (select 1 from unnest(b.keys) fb, unnest(a.keys) fa where public.talent_tokens_within(string_to_array(fb, ' '), string_to_array(fa, ' '))) y_in_x
      from tony a join tony b on a.id <> b.id and a.pre && b.pre
       and (a.yrs is null or b.yrs is null or a.yrs && b.yrs)
       and not coalesce(a.teams && b.teams, false)
       and exists (select 1 from unnest(a.keys) fa where public.talent_key_fits(string_to_array(fa, ' '), b.keys))
  ), clash as materialized ( -- two records that one name fits, and that are not each other
    select r1.x, r1.y y1, r2.y y2, r1.y_in_x and r2.y_in_x as both_inside
      from rel r1 join rel r2 on r2.x = r1.x and r2.y > r1.y
     where not exists (select 1 from rel r3 where r3.x = r1.y and r3.y = r2.y)
  ), could as ( -- two shorter forms that both sit inside a full name do not clash when they can be one boy
    select c.x, c.y1, c.y2 from clash c join tony a on a.id = c.y1 join tony b on b.id = c.y2
     where c.both_inside and (a.yrs is null or b.yrs is null or a.yrs && b.yrs) and not coalesce(a.teams && b.teams, false)
  ), unsure1 as (
    select distinct c.x id from clash c where not exists (select 1 from could k where k.x = c.x and k.y1 = c.y1 and k.y2 = c.y2)
  ), lone as materialized ( -- a first name alone that fits several boys says nothing about any of them
    select u.id from unsure1 u join tony t on t.id = u.id where cardinality(t.tk) = 1
  ), unsure as (
    select id from lone
    union
    select distinct c.x from clash c
     where c.x not in (select id from lone) and c.y1 not in (select id from lone) and c.y2 not in (select id from lone)
       and not exists (select 1 from could k where k.x = c.x and k.y1 = c.y1 and k.y2 = c.y2)
  )
  select r.x, r.y, a.nm, b.nm, cardinality(a.tk), a.weight, r.x in (select id from unsure)
    from rel r join tony a on a.id = r.x join tony b on b.id = r.y
$$;
revoke execute on function public.tony_identity_graph(uuid) from public, anon, authenticated;

-- the pairs to join ignore links through a lone first name that fits several boys
select pg_temp.patch_fn('public.tony_identity_pairs(uuid)'::regprocedure,
  E'select g.x, g.y from g where not g.x_unsure and not exists (select 1 from g o where o.x = g.y and o.x_unsure)',
  E'select g.x, g.y from g where not g.x_unsure and g.y not in (select o.x from g o where o.x_unsure)');

-- records are joined only after the files brought a new player record (nothing new, nothing to join)
alter table public.sync_state add column if not exists identity_at timestamptz;
select pg_temp.patch_fn('public.link_talent_content(uuid)'::regprocedure,
  E'  perform public.tony_identity_merge(p_project);\n',
  E'  if exists (select 1 from public.players pl where pl.project_id = p_project and pl.source = ''import''\n' ||
  E'              and pl.created_at > coalesce((select st.identity_at from public.sync_state st where st.project_id = p_project), ''-infinity'')) then\n' ||
  E'    perform public.tony_identity_merge(p_project);\n' ||
  E'    update public.sync_state set identity_at = now() where project_id = p_project;\n' ||
  E'  end if;\n');
update public.sync_state set identity_at = now();
