# Campus Food Ordering System: Web Application

The web front end for the `campus_food` MySQL database (COMP 018 final project).
Students and staff order ahead from campus stalls and pay with GCash or cash. Vendors run
a live order queue, and the cafeteria office (admin) gets reports, penalties and the audit log.

Plain PHP 8 + PDO, with no framework and nothing to install with Composer. All business rules
live in MySQL: the site connects as the restricted `app_web` account, which can only
**CALL the stored procedures** and **SELECT the views**. It never touches a table directly.

## Setup, sample accounts and demo

See the [main README](../README.md#setup-guide): it has a step-by-step setup guide for Windows, macOS and Linux,
setup and start scripts, the sample accounts, a five-minute demo, and troubleshooting.

Requirements in short: **MySQL 8.0.20+** (not MariaDB/XAMPP MySQL) with the event scheduler ON, and
**PHP 8.1+** with `pdo_mysql`, `mbstring` and `fileinfo`.

On the first login of each sample account, the site re-hashes its password with PHP's current bcrypt cost
(the seed data uses cost 10). This shows once in the audit log as `PASSWORD_CHANGE`.

## How pages use the database

| Page | Procedures (CALL) | Views (SELECT) |
|---|---|---|
| `login.php`, `register.php`, `account.php` | `sp_get_login`, `sp_register_user`, `sp_change_password` | `vw_user_profile` |
| `index.php`, `stall.php` | `sp_add_to_cart` | `vw_stalls`, `vw_public_menu`, `vw_vendor_menu` |
| `cart.php` | `sp_add_to_cart`, `sp_remove_from_cart`, `sp_checkout` | `vw_customer_cart`, `vw_stalls`, `vw_user_profile` |
| `orders.php`, `order.php` | `sp_submit_gcash`, `sp_cancel_order` | `vw_customer_orders`, `vw_order_receipt` |
| `vendor/index.php` | `sp_confirm_gcash`, `sp_update_order_status`, `sp_collect_cash`, `sp_cancel_order`, `sp_set_stall_open` | `vw_vendor_order_queue`, `vw_report_stall_revenue` |
| `vendor/menu.php` | `sp_update_menu_item`, `sp_restock_item` | `vw_vendor_menu` |
| `vendor/sales.php` | | `vw_report_stall_revenue`, `vw_report_best_sellers`, `vw_report_no_show_rate` |
| `admin/index.php` | | all four `vw_report_*` views |
| `admin/orders.php`, `admin/stalls.php` | same as the vendor queue, `sp_set_stall_open` | `vw_vendor_order_queue`, `vw_stalls` |
| `admin/customers.php` | `sp_lift_penalty` | `vw_user_profile` |
| `admin/audit.php` | | `vw_audit_trail` |

When a procedure refuses something it raises `SIGNAL SQLSTATE '45000'` with a message written
for people, and the site shows that message as it is (`app/db.php`).

## Folder layout

```
web/
├── config.sample.php      copy to config.php (private, not committed)
├── router.php             router for `php -S` (404s, headers on static files)
├── app/                   not web-accessible
│   ├── bootstrap.php      settings, security headers, session, CSRF check
│   ├── db.php             PDO connection + db_call() for stored procedures
│   ├── auth.php           login, roles, brute-force brake
│   ├── throttle.php       server-side rate limits (login, sign-up, password change)
│   ├── headers.php        security headers (CSP etc.), shared with router.php
│   ├── helpers.php        escaping, URLs, flash messages, formatting
│   ├── ui.php             icons, food drawings, stall cards, cart lines, order tracker
│   ├── vendor.php         order actions + order ticket (vendor and admin queues)
│   ├── reports.php        CSV export, bar charts
│   └── views/             header and footer
├── public/                the only web-accessible folder
│   ├── index.php, stall.php, cart.php, orders.php, order.php
│   ├── login.php, register.php, logout.php, account.php, receipt.php, help.php
│   ├── uploads/menu/      optional menu photos (they replace the drawings)
│   ├── vendor/            order queue, menu & servings, sales
│   ├── admin/             dashboard, live orders, stalls, customers, audit log
│   ├── api/status.php     tiny JSON endpoint for live refresh
│   └── assets/            style.css, app.js
└── storage/receipts/      uploaded GCash screenshots (outside public/)
```

The look is explained in DESIGN.md: which ideas came from foodpanda, GrabFood and campus ordering apps, plus the colours and type. Menu photos come from Unsplash; sources are listed in PHOTO_CREDITS.md.

## Security

- **Least privilege:** the site's database account cannot read or change tables directly.
- **Passwords** are bcrypt-hashed by PHP (`password_hash`). Only the 60-character hash is stored.
  Unknown emails take as long to check as real ones. Failed logins are counted on the server
  (`app/throttle.php`): 10 per account or 30 per IP in 15 minutes give HTTP 429, as do more than
  5 sign-ups per IP per hour. The counters don't depend on the session, so clearing cookies doesn't reset them.
- **Sessions:** HttpOnly, SameSite=Lax cookies, a new ID at login, and a 2-hour idle timeout.
  Set `'https' => true` in `config.php` when serving over HTTPS.
- **CSRF token** on every form, and logging out is a POST.
- **Output escaping** with `e()` on every value, plus a strict Content-Security-Policy (no inline scripts or styles).
- **Prepared statements** everywhere. No user input is ever concatenated into SQL.
- **Uploads** are checked to be real JPG/PNG/WebP images (max 3 MB), get random names, are
  stored outside `public/`, and are served only to that stall's vendor or an admin.
- **CSV exports** neutralise cells that start with `= + - @` (formula injection).
