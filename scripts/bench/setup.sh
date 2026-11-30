#!/bin/bash
# The bench database: every migration, the tests' base seed, then invented people and activity.
set -e
PG="psql -h /tmp/pg -p 5544 -U postgres -q -X"
B=$(ls -d /usr/lib/postgresql/*/bin|head -1); su postgres -c "$B/pg_ctl -D /tmp/pg/data status" >/dev/null 2>&1 || su postgres -c "$B/pg_ctl -D /tmp/pg/data -l /tmp/pg/log -o '-p 5544 -k /tmp/pg' -w start" >/dev/null
pkill -f "postgrest /opt/bench" 2>/dev/null || true; sleep 0.5
$PG -d postgres -c "drop database if exists bench" -c "create database bench" >/dev/null
P="$PG -d bench -v ON_ERROR_STOP=1"
sed 's/alter database postgres set/alter database bench set/' /tmp/pg/shim.sql | $P -f - > /opt/bench/shim.log 2>&1
cd /home/claude/tony-pluribus
for f in supabase/migrations/*.sql; do
  sed -E 's/^(create extension if not exists (pg_net|pg_cron|http|supabase_vault)[^;]*;)/-- \1/I' $f > /opt/bench/cur.sql
  $P -1 -f /opt/bench/cur.sql > /opt/bench/out.txt 2>&1 || { echo "== $f"; grep -n ERROR -A3 /opt/bench/out.txt | head -6; exit 1; }
done
$P -1 -f /tmp/pg/seed.sql > /opt/bench/seed.log 2>&1
$P -f /opt/bench/auth.sql > /opt/bench/auth.log 2>&1
[ -f /opt/bench/people.sql ] && { $P -f /opt/bench/people.sql > /opt/bench/people.log 2>&1 || { grep -n ERROR -A3 /opt/bench/people.log | head -12; exit 1; }; }
echo "bench database ready"
