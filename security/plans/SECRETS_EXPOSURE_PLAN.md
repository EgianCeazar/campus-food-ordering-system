# Secrets Exposure Fix Plan

## Changes

- `scripts/setup.ps1`, `scripts/setup.sh` — generate four random passwords, `ALTER USER` all four, write `db-accounts.local.txt`.
- `campus_food.sql` — comment in section 7 says the demo passwords are public and must be changed.
- `.gitignore` — ignore `db-accounts.local.txt` and `web/storage/throttle/`.
- `scripts/start.ps1`, `scripts/start.sh`, `README.md`, `.claude/launch.json` — start the built-in server with `web/router.php`.

## New files

- `web/router.php` — router for `php -S`: real 404s, no dot-files, no listings, security headers on static files.
- `web/public/.htaccess` — the same rules for Apache.

## Verification goals

After implementation, ALL of these must be true:

- [x] `git ls-files` lists no config.php, .env, .bak or db-accounts file
- [x] git history has no key patterns (sk_live, AKIA, ghp_, private keys)
- [x] After setup, all four published demo passwords are refused by MySQL
- [x] `/config.php`, `/.git/config`, `/.env`, `/campus_food.sql`, `/../config.php`, `/config.php.bak`, `/.htaccess`, `/router.php` return 404
- [x] `/uploads/`, `/uploads/menu/`, `/assets/`, `/storage/receipts/` return 404 (no listing)

## Manual verification (for the human)

- On a real server (Apache/Laragon), open `/uploads/menu/` and `/.htaccess` and confirm 403/404 (needs `AllowOverride All` so `.htaccess` is read).
- If you ever loaded `campus_food.sql` by hand on a shared machine, run `ALTER USER` for all four accounts or re-run the setup script.
