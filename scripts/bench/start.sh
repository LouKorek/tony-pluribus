#!/bin/bash
# starts (or restarts) the bench: database, API server, stand-in backend, the built app
B=$(ls -d /usr/lib/postgresql/*/bin|head -1); su postgres -c "$B/pg_ctl -D /tmp/pg/data status" >/dev/null 2>&1 || su postgres -c "$B/pg_ctl -D /tmp/pg/data -l /tmp/pg/log -o '-p 5544 -k /tmp/pg' -w start" >/dev/null
pkill -f "/opt/bench/postgrest" 2>/dev/null; pkill -f "/opt/bench/proxy.mjs" 2>/dev/null; pkill -f "/opt/bench/static.mjs" 2>/dev/null; sleep 0.4
cd /opt/bench
nohup /opt/bench/postgrest /opt/bench/postgrest.conf > /opt/bench/postgrest.log 2>&1 &
nohup node /opt/bench/proxy.mjs > /opt/bench/proxy.log 2>&1 &
nohup node /opt/bench/static.mjs > /opt/bench/static.log 2>&1 &
sleep 1.5
curl -s -o /dev/null -w "api %{http_code}  " "http://127.0.0.1:54321/rest/v1/seasons?select=id&limit=1" -H "apikey: $(node /opt/bench/proxy-sign.mjs anon)" -H "authorization: Bearer $(node /opt/bench/proxy-sign.mjs anon)"
curl -s -o /dev/null -w "app %{http_code}\n" http://127.0.0.1:4173/
