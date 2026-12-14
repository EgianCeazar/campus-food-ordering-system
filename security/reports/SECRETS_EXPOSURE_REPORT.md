# Secrets Exposure Security Report

## Status: PASS (was MEDIUM, fixed)

## Findings

**Files checked:** every tracked file (`git ls-files`), the full git history (4 commits, scanned for `sk_live`, `sk_test`, `AKIA…`, `ghp_`, `github_pat_`, private keys), `.gitignore`, `web/config.sample.php`, `campus_food.sql`, `scripts/setup.*`.

1. **Published database passwords (MEDIUM, fixed).** `campus_food.sql` (public on GitHub) creates four MySQL accounts with fixed passwords:

   ```sql
   CREATE USER 'app_web'@'localhost'    IDENTIFIED BY 'Web#CampusFood2026';
   CREATE USER 'dba_admin'@'localhost'  IDENTIFIED BY 'Dba#CampusFood2026';   -- ALL on campus_food + global FILE
   ...
   ```

   `scripts/setup.ps1` / `setup.sh` replaced only the `app_web` password. After a normal setup, `dba_admin` (ALL PRIVILEGES on the database plus the global FILE privilege) still had a password that anyone can read on GitHub. The accounts are `@'localhost'`, so the risk needs local access (a shared lab PC, or another app on the same server), but that is exactly how school deployments usually look.

2. **Soft-404 on every unknown URL (LOW, fixed).** Docroot is correctly `web/public`, so `config.php`, `app/`, `storage/` and the `.sql` dump were never reachable. But PHP's built-in server answered `/config.php`, `/.git/config`, `/campus_food.sql`, `/../config.php` etc. with the **home page and HTTP 200**. Nothing leaked (verified: the body was the home page each time), but it hides real mistakes and makes scanners report false positives.

3. `web/config.php` (holds the real `app_web` password) is in `.gitignore` and was never committed. `config.sample.php` contains only `CHANGE_ME`.

4. No API keys of any kind exist in the project. There are no third-party services.

## What's at risk

With the published `dba_admin` password, anyone with a shell or another web app on the same machine could log in to MySQL as `dba_admin`, read every password hash, rewrite orders and payments, wipe the audit log, and use FILE to write files the MySQL server can reach.

## What's already secure

- Document root is `web/public`; `app/`, `storage/`, `config.php` and the SQL dump sit outside it.
- `config.php`, `config.php.bak` and the receipts folder are git-ignored; git history has no secrets.
- The web app's own account (`app_web`) already got a random password from the setup script.

## Recommendations

1. Setup scripts rotate **all four** MySQL passwords and write the three non-web ones to a git-ignored `db-accounts.local.txt`.
2. Warn in `campus_food.sql` that its demo passwords are public.
3. Add a router for PHP's built-in server that returns a real 404 for anything that is not a file in `public/`, refuses dot-files and folder listings; add `public/.htaccess` (Options -Indexes, deny dot-files) for Apache.

## Verification results

Probe run after the fix: all 23 sensitive paths return 404. MySQL: `dba_admin`, `app_web`, `dba_backup`, `app_report` with their published passwords all get "Access denied". `db-accounts.local.txt` does not appear in `git status`.
