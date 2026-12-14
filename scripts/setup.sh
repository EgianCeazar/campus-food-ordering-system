#!/usr/bin/env bash
# Creates the campus_food database and writes web/config.php (macOS / Linux).
# WARNING: drops and recreates the campus_food database.
#
#   ./scripts/setup.sh                 # asks for the MySQL root password
#   ./scripts/setup.sh --no-password   # root has no password
#   PORT=3307 ./scripts/setup.sh       # MySQL on another port
set -euo pipefail
cd "$(dirname "$0")/.."

PORT="${PORT:-3306}"
DB_USER="${DB_USER:-root}"
ASK="-p"
[ "${1:-}" = "--no-password" ] && ASK=""

command -v mysql >/dev/null || { echo "mysql not found. Install MySQL 8 first (see README)."; exit 1; }

# Random password for app_web (letters/digits plus fixed symbols for validate_password).
PW="Cf#$(head -c 512 /dev/urandom | LC_ALL=C tr -dc 'A-HJ-NP-Za-km-z2-9' | cut -c1-18)9a"

echo "Creating the campus_food database (about 10 seconds)..."
[ -n "$ASK" ] && echo "Enter the MySQL password for '$DB_USER' when asked."
{ cat campus_food.sql; printf "\nALTER USER 'app_web'@'localhost' IDENTIFIED BY '%s';\n" "$PW"; } |
  mysql -h 127.0.0.1 -P "$PORT" -u "$DB_USER" $ASK --default-character-set=utf8mb4

[ -f web/config.php ] && cp web/config.php web/config.php.bak
sed -e "s/'port'[[:space:]]*=>[[:space:]]*[0-9]*/'port'     => $PORT/" \
    -e "s/'password' => 'CHANGE_ME'/'password' => '$PW'/" \
    web/config.sample.php > web/config.php

echo
echo "Done. The database is ready and web/config.php is written."
echo "Start the site with:  ./scripts/start.sh"
