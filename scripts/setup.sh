#!/usr/bin/env bash
# Creates the campus_food database and writes web/config.php (macOS / Linux).
# WARNING: drops and recreates the campus_food database.
#
#   ./scripts/setup.sh                 # asks for the MySQL root password
#   ./scripts/setup.sh --no-password   # root has no password
#   PORT=3307 ./scripts/setup.sh       # MySQL on another port
#   sudo DB_HOST=localhost ./scripts/setup.sh --no-password   # Ubuntu server (root via socket)
set -euo pipefail
cd "$(dirname "$0")/.."

PORT="${PORT:-3306}"
DB_HOST="${DB_HOST:-127.0.0.1}"   # use DB_HOST=localhost for the socket (Ubuntu: sudo, no password)
DB_USER="${DB_USER:-root}"
ASK="-p"
[ "${1:-}" = "--no-password" ] && ASK=""

command -v mysql >/dev/null || { echo "mysql not found. Install MySQL 8 first (see README)."; exit 1; }

# Random passwords (letters/digits plus fixed symbols for validate_password).
# campus_food.sql creates the accounts with demo passwords that are public on
# GitHub, so all four are replaced.
newpw() { echo "Cf#$(head -c 512 /dev/urandom | LC_ALL=C tr -dc 'A-HJ-NP-Za-km-z2-9' | cut -c1-18)9a"; }
PW=$(newpw); PW_REPORT=$(newpw); PW_ADMIN=$(newpw); PW_BACKUP=$(newpw)

echo "Creating the campus_food database (about 10 seconds)..."
[ -n "$ASK" ] && echo "Enter the MySQL password for '$DB_USER' when asked."
{ cat campus_food.sql
  printf "\nALTER USER 'app_web'@'localhost' IDENTIFIED BY '%s';\n" "$PW"
  printf "ALTER USER 'app_report'@'localhost' IDENTIFIED BY '%s';\n" "$PW_REPORT"
  printf "ALTER USER 'dba_admin'@'localhost' IDENTIFIED BY '%s';\n" "$PW_ADMIN"
  printf "ALTER USER 'dba_backup'@'localhost' IDENTIFIED BY '%s';\n" "$PW_BACKUP"; } |
  mysql -h "$DB_HOST" -P "$PORT" -u "$DB_USER" $ASK --default-character-set=utf8mb4

[ -f web/config.php ] && cp web/config.php web/config.php.bak
sed -e "s/'port'[[:space:]]*=>[[:space:]]*[0-9]*/'port'     => $PORT/" \
    -e "s/'password' => 'CHANGE_ME'/'password' => '$PW'/" \
    web/config.sample.php > web/config.php

( umask 077
  printf "# MySQL account passwords made by scripts/setup.sh. Keep this file private.\n"
  printf "app_report@localhost  %s\ndba_admin@localhost  %s\ndba_backup@localhost  %s\n" "$PW_REPORT" "$PW_ADMIN" "$PW_BACKUP"
) > db-accounts.local.txt

echo
echo "Done. The database is ready and web/config.php is written."
echo "Passwords for app_report, dba_admin and dba_backup are in db-accounts.local.txt."
echo "Start the site with:  ./scripts/start.sh"
