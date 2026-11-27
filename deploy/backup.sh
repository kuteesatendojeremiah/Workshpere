#!/usr/bin/env bash
# Dumps the database to ./backups (compressed) and deletes dumps older than 14 days.
# Run it before releases (deploy.sh does) and nightly from cron:
#     0 3 * * *  /home/ubuntu/worksphere/deploy/backup.sh >> /home/ubuntu/worksphere/deploy/backups/backup.log 2>&1
# A backup that was never restored is a hope, not a backup: practise the restore (docs/operations/deployment.md).
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p backups

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
FILE="backups/worksphere-$STAMP.sql.gz"

docker compose --env-file .env.production -f compose.prod.yml exec -T postgres \
  sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner' | gzip > "$FILE.partial"
mv "$FILE.partial" "$FILE"      # only a complete dump ever has the final name
chmod 600 "$FILE"

find backups -name 'worksphere-*.sql.gz' -mtime +14 -delete
echo "$(date -u +%FT%TZ) backup written: $FILE ($(du -h "$FILE" | cut -f1))"
