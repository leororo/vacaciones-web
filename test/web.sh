#!/bin/bash
# Prepara una base de datos de ejemplo en local y arranca el servidor de pruebas (puerto 8765)
set -e
cd "$(dirname "$0")"
export PGHOST=127.0.0.1 PGPORT=54329 PGUSER=postgres
DB=vac_web
pkill -f "node servidor.js" 2>/dev/null || true
dropdb --if-exists $DB; createdb $DB
psql -q -v ON_ERROR_STOP=1 -d $DB -c "create schema if not exists extensions; grant usage on schema extensions to public;"
psql -q -v ON_ERROR_STOP=1 -d $DB -f ../db/schema.sql 2>&1 | grep -v NOTICE || true
psql -q -d $DB -f sembrar.sql
DB=$DB nohup node servidor.js > /tmp/servidor.log 2>&1 &
sleep 1; cat /tmp/servidor.log
