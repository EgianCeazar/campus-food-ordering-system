# Dependencies Security Report

## Status: PASS

## Findings

No package manager: no `composer.json`, `package.json`, `requirements.txt` or vendored libraries. The app uses only PHP 8.4's bundled extensions (`pdo_mysql`, `mbstring`, `fileinfo`) and MySQL 8.0. The README's badges are images from shields.io and are not loaded by the site.

## What's at risk

Only the runtime itself: an unpatched PHP or MySQL.

## What's already secure

- Zero third-party code; nothing to typosquat or audit.

## Recommendations

Keep PHP 8.4 and MySQL 8.0 on current patch releases (`winget upgrade PHP.PHP.8.4`, MySQL Installer → Upgrade).

## Verification results

`git ls-files` contains no lock files or vendor folders.
