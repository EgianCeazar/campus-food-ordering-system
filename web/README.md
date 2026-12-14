# Campus Food Ordering System: Web Application

The web front end for the `campus_food` MySQL database (COMP 018 final project).
Students and staff order ahead from campus stalls and pay with GCash or cash. Vendors run
a live order queue, and the cafeteria office (admin) gets reports, penalties and the audit log.

Plain PHP 8 + PDO, with no framework and nothing to install with Composer. All business rules
live in MySQL: the site connects as the restricted `app_web` account, which can only
**CALL the stored procedures** and **SELECT the views**. It never touches a table directly.

## Requirements

- **MySQL 8.0.20 or newer** (tested on 8.0.46). XAMPP ships MariaDB, which is not compatible
  with this database (`FOR SHARE`, `FOR UPDATE OF`, CHECK handling). Use the MySQL installer,
  or Laragon with MySQL 8.
- **PHP 8.1 or newer** (tested on 8.4) with the `pdo_mysql` and `mbstring` extensions enabled.
- The MySQL **event scheduler must be ON** (the default in MySQL 8). It runs the
  15-minute GCash auto-cancel and the 5:00 AM stock reset.

## Setup

1. **Create the database** (from the project folder, as root):

   ```
   mysql -u root -p < campus_food.sql
   ```

2. **Change the web account's password.** The script creates `app_web` with a sample password.
   Pick your own:

   ```sql
   ALTER USER 'app_web'@'localhost' IDENTIFIED BY 'your-own-password';
   ```

3. **Configure the site:** copy `web/config.sample.php` to `web/config.php` and set the
   database `port` and `password`. Keep `debug` false except while developing.

4. **Run it.**
   - Quickest, with PHP's built-in server:

     ```
     cd web
     php -S localhost:8000 -t public
     ```

     Then open <http://localhost:8000>. If you get `could not find driver`, enable
     `extension=pdo_mysql` and `extension=mbstring` in your `php.ini`.
   - **Apache / Laragon:** point the site's document root at `web/public`.
     The site also works from a sub-folder (for example `http://localhost/campus_food/web/public/`).
     Only `public/` should be reachable from the web: `app/`, `storage/` and `config.php` must not be.

## Sample accounts

All sample accounts use the test password written at the top of `campus_food.sql`.

| Role | Email | Notes |
|---|---|---|
| Admin | `admin.elena@email.com` | Dashboard, live orders, stalls, customers, audit log |
| Vendor | `marco.garcia@email.com` | Runs **Night Owl 24/7 Kiosk**, which is open 24 hours, so demos work at any time |
| Vendor | `ben.cruz@email.com` | Kuya Ben's Silogan (7 AM – 7 PM) |
| Customer | `ana.reyes@email.com` | Good record |
| Customer | `juan.delacruz@email.com` | 3 unclaimed cash orders, so cash is suspended until an admin lifts it |

New customers can sign up on the site. Vendor accounts are created by the cafeteria office.

On the first login of each sample account, the site re-hashes its password with PHP's current
bcrypt cost (the seed data uses cost 10). This appears once in the audit log as `PASSWORD_CHANGE`.

## Demo script (about 5 minutes)

1. **Customer** (Ana): open *Night Owl 24/7 Kiosk*, add items, open *Cart*, choose GCash and a
   pickup time, then *Place order*. Stock is reserved at once and a 15-minute countdown starts.
2. On the order page enter any 13-digit reference number and an `09…` mobile number (the
   screenshot is optional), then *Send details*.
3. **Vendor** (Marco), in another browser or a private window: the order appears in the queue
   within seconds. Click *Payment received*, then *Start preparing*, *Ready for pickup* and *Picked up*.
   The customer's page updates by itself.
4. Repeat with **cash**. At *Ready*, type the cash handed over: the change is shown, and the
   database rejects an amount that is too small.
5. **Admin** (Elena): the *Dashboard* shows today's sales. *Audit log* lists every step above
   with who did it. *Customers* lets you lift Juan's cash penalty.
6. Rules to show off: adding an 11th serving of one item, reusing a GCash reference, cancelling
   after preparation started, or ordering from a closed stall. Each is refused with the
   database's own message.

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
├── app/                   not web-accessible
│   ├── bootstrap.php      settings, security headers, session, CSRF check
│   ├── db.php             PDO connection + db_call() for stored procedures
│   ├── auth.php           login, roles, brute-force brake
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
  Unknown emails take as long to check as real ones, and 5 failed logins lock the form for 5 minutes.
- **Sessions:** HttpOnly, SameSite=Lax cookies, a new ID at login, and a 2-hour idle timeout.
  Set `'https' => true` in `config.php` when serving over HTTPS.
- **CSRF token** on every form, and logging out is a POST.
- **Output escaping** with `e()` on every value, plus a strict Content-Security-Policy (no inline scripts or styles).
- **Prepared statements** everywhere. No user input is ever concatenated into SQL.
- **Uploads** are checked to be real JPG/PNG/WebP images (max 3 MB), get random names, are
  stored outside `public/`, and are served only to that stall's vendor or an admin.
- **CSV exports** neutralise cells that start with `= + - @` (formula injection).

## Troubleshooting

| Problem | Fix |
|---|---|
| `could not find driver` | Enable `extension=pdo_mysql` in `php.ini`. |
| `SELECT command denied` / `execute command denied` | Run section 7 of `campus_food.sql` again (grants are lost when the database is dropped or restored). |
| Times are 8 hours off | The site sets `+08:00` for its own connection. Also set `default-time-zone='+08:00'` in MySQL's `my.ini`. |
| GCash orders never auto-cancel | `SET GLOBAL event_scheduler = ON;` (and add `event_scheduler=ON` to `my.ini`). |
| Every stall shows "Closed" | Stall hours use the server clock. Try *Night Owl 24/7 Kiosk*, which is open 24 hours. |
