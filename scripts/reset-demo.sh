#!/usr/bin/env bash
# Puts the public demo back to fresh sample data (run it nightly from cron).
#
# - Reloads campus_food.sql (new 45-day order history, stock, carts, sample users).
# - Gives the four MySQL accounts back the passwords that setup.sh made, which it
#   reads from web/config.php and db-accounts.local.txt, so the site keeps working.
# - Deletes uploaded receipts and the rate-limit counters.
#
# Run scripts/setup.sh once first. Then, on an Ubuntu server (root via socket):
#   sudo DB_HOST=localhost ./scripts/reset-demo.sh
# Options: PORT, DB_HOST (default localhost = socket), DB_USER. Cron cannot type a
# password: use root via socket (Ubuntu), or put it in ~/.my.cnf. For a manual
# run with a password prompt add --ask-password.
#
# Cron, every night at 3:00 AM (server clock in Asia/Manila), /etc/cron.d/campus-food:
#   0 3 * * * root /var/www/campus-food/scripts/reset-demo.sh >> /var/log/campus-food-reset.log 2>&1
set -euo pipefail
cd "$(dirname "$0")/.."

PORT="${PORT:-3306}"
DB_HOST="${DB_HOST:-localhost}"
DB_USER="${DB_USER:-root}"
ASK=""
[ "${1:-}" = "--ask-password" ] && ASK="-p"

[ -f web/config.php ] || { echo "web/config.php is missing. Run scripts/setup.sh first."; exit 1; }
[ -f db-accounts.local.txt ] || { echo "db-accounts.local.txt is missing. Run scripts/setup.sh first."; exit 1; }
command -v mysql >/dev/null || { echo "mysql not found."; exit 1; }
command -v php >/dev/null || { echo "php not found."; exit 1; }

# The passwords the site and the DBA accounts use now.
PW=$(php -r '$c = require "web/config.php"; echo $c["db"]["password"];')
acct() { awk -v u="$1@localhost" '$1 == u { print $2 }' db-accounts.local.txt; }
PW_REPORT=$(acct app_report); PW_ADMIN=$(acct dba_admin); PW_BACKUP=$(acct dba_backup)
for v in "$PW" "$PW_REPORT" "$PW_ADMIN" "$PW_BACKUP"; do
  [ -n "$v" ] || { echo "A password is missing from web/config.php or db-accounts.local.txt. Run scripts/setup.sh again."; exit 1; }
done

echo "$(date '+%Y-%m-%d %H:%M:%S') resetting the demo database..."
{ cat campus_food.sql
  printf "\nALTER USER 'app_web'@'localhost' IDENTIFIED BY '%s';\n" "$PW"
  printf "ALTER USER 'app_report'@'localhost' IDENTIFIED BY '%s';\n" "$PW_REPORT"
  printf "ALTER USER 'dba_admin'@'localhost' IDENTIFIED BY '%s';\n" "$PW_ADMIN"
  printf "ALTER USER 'dba_backup'@'localhost' IDENTIFIED BY '%s';\n" "$PW_BACKUP"; } |
  mysql -h "$DB_HOST" -P "$PORT" -u "$DB_USER" $ASK --default-character-set=utf8mb4 > /dev/null

# Uploaded receipts and rate-limit counters belong to the old data.
find web/storage/receipts -type f ! -name .gitkeep -delete 2>/dev/null || true
rm -rf web/storage/throttle

echo "$(date '+%Y-%m-%d %H:%M:%S') done."
