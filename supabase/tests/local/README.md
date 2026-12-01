# Local SQL tests

Each `test_*.sql` runs inside one transaction against a local Postgres that has every migration applied, and rolls
back. It prints one line per case and `ALL PASS` at the end.

The database: data directory `/tmp/pg/data`, socket `/tmp/pg`, port 5544, database `t`, with `shim.sql` (what Supabase
provides: `auth`, roles, `net`) and `seed.sql` loaded first - both are in `scripts/bench`.

```
export PGDATABASE=t
bash supabase/tests/local/apply.sh 0066        # apply migrations from this number on (run it twice: they must re-run)
psql -h /tmp/pg -p 5544 -U postgres -d t -q -X -At -f supabase/tests/local/test_insight.sql | grep -E "FAIL|ERROR|ALL PASS"
```
