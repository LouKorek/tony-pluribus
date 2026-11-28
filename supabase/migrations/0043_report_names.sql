-- 0043 · A match report saved twice ("… 8 NOVEMBER 2026(1).pdf") is read like the original
--
-- The copy mark at the end of the file name kept the date inside the opponent's name.

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if; -- already in place (the new text may contain the old one)
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

select pg_temp.patch_fn('public.talent_report_info(text)'::regprocedure,
  E'  s := regexp_replace(coalesce(p_name, ''''), ''\\.pdf$'', '''', ''i'');\n',
  E'  s := regexp_replace(coalesce(p_name, ''''), ''\\.pdf$'', '''', ''i'');\n  s := regexp_replace(s, ''\\s*\\(\\d\\)\\s*$'', '''');\n');

-- matches that took their name from such a file
update public.matches m set opponent = i.o_opponent, played_on = coalesce(m.played_on, i.o_date)
  from public.talent_files f, lateral public.talent_report_info(f.name) i
 where f.id = m.report_file_id and f.name ~ '\(\d\)\.pdf$' and i.o_opponent is not null and m.opponent is distinct from i.o_opponent;
