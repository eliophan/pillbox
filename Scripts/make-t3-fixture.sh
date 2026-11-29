#!/bin/sh
# Rebuilds Fixtures/home/.t3/userdata (statev2.sqlite and environment-id) from Fixtures/t3/*.sql.
# The database is built from the checked-in schema and seed; nothing is copied from a real T3 Code database.
set -eu
cd "$(dirname "$0")/.."
dir=Fixtures/home/.t3/userdata
mkdir -p "$dir"
rm -f "$dir/statev2.sqlite" "$dir/statev2.sqlite-wal" "$dir/statev2.sqlite-shm"
sqlite3 "$dir/statev2.sqlite" < Fixtures/t3/schema.sql
sqlite3 "$dir/statev2.sqlite" < Fixtures/t3/seed.sql
printf 'fixture-env\n' > "$dir/environment-id"
