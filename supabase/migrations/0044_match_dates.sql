-- 0044 · Every match has its date
--
-- Report files of season 2025-2026 end with the date written with dashes ("… - Hope - 11-10-25.pdf"): the date was
-- not read and stayed inside the opponent's name. And the report itself (DATE / HOUR) now fills a missing date.

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if; -- already in place (the new text may contain the old one)
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

-- a patch whose new text contained the old one was applied twice by a re-run of 0041: the doubled lines go
do $$
declare r record; src text; line text;
begin
  for r in select * from (values
      ('public.talent_content_kind(text, text)'::regprocedure, E'    when p_ext = ''pdf'' then case when p_path ~ ''^Season \\d{4}-\\d{4}/[^/]+/'' and p_path ~* ''MATCH REPORT[^/]*$'' then ''matchreport'' end\n'),
      ('public.talent_apply(uuid, text, jsonb)'::regprocedure, E'    when ''matchreport'' then public.talent_apply_matchreport(p_file, p)\n')) v(fn, line) loop
    src := pg_get_functiondef(r.fn); line := r.line;
    if position(line || line in src) > 0 then
      while position(line || line in src) > 0 loop src := replace(src, line || line, line); end loop;
      execute src;
    end if;
  end loop;
end $$;

-- a date with dashes counts only at the very end of the name (a score such as 6-1 sits in brackets, earlier)
select pg_temp.patch_fn('public.talent_report_info(text)'::regprocedure,
  E'  elsif s ~ ''\\d{1,2}[./]\\d{1,2}[./]\\d{2,4}'' then\n    m := regexp_match(s, ''(\\d{1,2})[./](\\d{1,2})[./](\\d{2,4})'');',
  E'  elsif s ~ ''\\d{1,2}[./]\\d{1,2}[./]\\d{2,4}'' or s ~ ''\\d{1,2}-\\d{1,2}-\\d{2,4}\\s*$'' then\n' ||
  E'    m := coalesce(regexp_match(s, ''(\\d{1,2})[./](\\d{1,2})[./](\\d{2,4})''), regexp_match(s, ''(\\d{1,2})-(\\d{1,2})-(\\d{2,4})\\s*$''));');
select pg_temp.patch_fn('public.talent_report_info(text)'::regprocedure,
  E'    s := regexp_replace(s, ''\\s*-?\\s*\\d{1,2}[./]\\d{1,2}[./]\\d{2,4}\\s*$'', '''');',
  E'    s := regexp_replace(s, ''\\s*-?\\s*\\d{1,2}[./-]\\d{1,2}[./-]\\d{2,4}\\s*$'', '''');');

-- the report's own date fills a match that has none
select pg_temp.patch_fn('public.talent_apply_matchreport(uuid, jsonb)'::regprocedure,
  E'    kickoff = coalesce(v_kick, kickoff),\n',
  E'    kickoff = coalesce(v_kick, kickoff),\n    played_on = coalesce(played_on, case when (p->>''date'') ~ ''^\\d{4}-\\d{2}-\\d{2}$'' then (p->>''date'')::date end),\n');

-- matches that already took a name or no date from such a file
update public.matches m set
       opponent = case when m.opponent ~ '\d{1,2}-\d{1,2}-\d{2,4}\s*$' and i.o_opponent is not null then i.o_opponent else m.opponent end,
       played_on = coalesce(m.played_on, i.o_date)
  from public.talent_files f, lateral public.talent_report_info(f.name) i
 where f.id = m.report_file_id and (m.played_on is null or m.opponent ~ '\d{1,2}-\d{1,2}-\d{2,4}\s*$');

-- the reports are read once more, for the dates
update public.talent_content set parsed_modified_at = null where kind = 'matchreport';
