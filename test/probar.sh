#!/bin/bash
# Crea una base de datos limpia en local y pasa todas las pruebas de reglas
set -e
export PGHOST=127.0.0.1 PGPORT=54329 PGUSER=postgres
DB=${1:-vac_test}
dropdb --if-exists $DB; createdb $DB
psql -q -v ON_ERROR_STOP=1 -d $DB -c "create schema if not exists extensions; grant usage on schema extensions to public;" 2>/dev/null
psql -q -v ON_ERROR_STOP=1 -d $DB -f ../db/schema.sql 2>&1 | grep -v NOTICE || true
psql -q -d $DB -f reglas.sql 2>&1 | tail -12
