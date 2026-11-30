#!/bin/bash
cd /home/claude/tony-pluribus && VITE_SUPABASE_URL=http://localhost:54321 VITE_SUPABASE_KEY=$(node /opt/bench/proxy-sign.mjs anon) npx vite build --outDir /opt/bench/dist --emptyOutDir 2>&1 | grep -E "error|built in" | tail -2
