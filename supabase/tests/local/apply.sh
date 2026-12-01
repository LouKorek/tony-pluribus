#!/bin/bash
# apply.sh <from-number> : applies migrations >= number to the local test db
P="psql -h /tmp/pg -p 5544 -U postgres -v ON_ERROR_STOP=1 -q"
cd /home/claude/tony-pluribus
for f in supabase/migrations/*.sql; do n=$(basename $f | cut -c1-4); [ "$n" -lt "$1" ] && continue
  sed -E 's/^(create extension if not exists (pg_net|pg_cron|http|supabase_vault)[^;]*;)/-- \1/I' $f > /tmp/pg/cur.sql
  $P -1 -f /tmp/pg/cur.sql > /tmp/pg/out.txt 2>&1; rc=$?; out=""; [ $rc -ne 0 ] && out=$(grep -n "ERROR" -A3 /tmp/pg/out.txt | head -6)
  if [ -n "$out" ]; then echo "== $f"; echo "$out"; exit 1; fi
done; echo "applied through $f"
