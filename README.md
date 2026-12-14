# Campus Food 🍳 Order ahead, skip the canteen line

**A campus food pre-ordering system for the Polytechnic University of the Philippines.**
Students order from campus stalls between classes, pick a pickup time for today, and pay with GCash or cash at the counter. Stall owners run a live order queue, and the cafeteria office watches sales, penalties and an audit trail.

COMP 018 · Database Administration · Final Project · **Group 6**

Members: Joshua Kurt Manzano · Egian Caezar Falame · Ching San Abian · Rayan Sajuela

![MySQL 8](https://img.shields.io/badge/MySQL-8.0.20%2B-4479A1?logo=mysql&logoColor=white)
![PHP 8.1+](https://img.shields.io/badge/PHP-8.1%2B-777BB4?logo=php&logoColor=white)
![No framework](https://img.shields.io/badge/framework-none-lightgrey)

![Home page](docs/screenshots/home.jpg)

---

## Contents

- [Features](#features)
- [Screenshots](#screenshots)
- [Setup guide](#setup-guide)
  - [1. Install MySQL 8](#1-install-mysql-8)
  - [2. Install PHP](#2-install-php)
  - [3. Get the project](#3-get-the-project)
  - [4. Create the database](#4-create-the-database)
  - [5. Start the website](#5-start-the-website)
  - [Setting up by hand (no scripts)](#setting-up-by-hand-no-scripts)
- [Sample accounts](#sample-accounts)
- [Five-minute demo](#five-minute-demo)
- [How it works](#how-it-works)
- [Security audit](#security-audit)
- [Project files](#project-files)
- [Troubleshooting](#troubleshooting)
- [Credits](#credits)

---

## Features

**For students (customers)**
- Browse open stalls, search dishes, and filter by category (silog, rice meals, noodles, snacks, drinks, desserts)
- Cart with one order per stall, a pickup time today, and GCash or cash payment
- Live order tracking (Placed → Preparing → Ready → Picked up) that updates by itself
- GCash flow with a 15-minute payment window, reference number and optional receipt screenshot
- Cancel while the order is still pending. Repeated no-shows on cash orders suspend cash payment.
- Works on phones, with an app-style bottom tab bar

**For stall owners (vendors)**
- Order board with columns for new, preparing and ready orders, refreshing itself every few seconds
- Confirm GCash payments, record the cash handed over (change is computed), and mark no-shows
- Manage menu prices, servings left today, and which items are shown
- Open or close the stall with one switch, see sales and best sellers, and export to CSV

**For the cafeteria office (admin)**
- Dashboard: sales per day and per stall, peak ordering hours, top items and no-show rates
- Live view of every stall's orders, closing stalls, and lifting customer penalties
- Audit log written by database triggers, which cannot be edited or deleted

**In the database (the focus of the course)**
- 9 normalized tables with keys, CHECK constraints and indexes
- Stored procedures as the only way the website changes data, with readable error messages
- Triggers for business rules and auditing, and scheduled events (GCash auto-cancel, 5 AM stock reset)
- Views for security and reporting, and least-privilege accounts (the website can only CALL procedures and SELECT views)
- Row locking so two students can never buy the last serving at the same time (see `concurrency_demo.sql`)

---

## Screenshots

| Stall page | Checkout |
|---|---|
| ![Stall page](docs/screenshots/stall.jpg) | ![Checkout](docs/screenshots/checkout.jpg) |
| **Order tracking** | **Open stalls and best sellers** |
| ![Order tracking](docs/screenshots/tracking.jpg) | ![Open stalls](docs/screenshots/home-stalls.jpg) |
| **Vendor: order queue** | **Vendor: menu and servings** |
| ![Vendor order queue](docs/screenshots/vendor-queue.jpg) | ![Vendor menu](docs/screenshots/vendor-menu.jpg) |
| **Admin: dashboard** | **Log in** |
| ![Admin dashboard](docs/screenshots/admin-dashboard.jpg) | ![Log in](docs/screenshots/login.jpg) |

<p align="center">
  <img src="docs/screenshots/phone-home.jpg" width="260" alt="Home on a phone">
  &nbsp;&nbsp;
  <img src="docs/screenshots/phone-stall.jpg" width="260" alt="Stall page on a phone">
</p>

---

## Setup guide

You need **MySQL 8** and **PHP 8.1 or newer**. Setup takes about 10 minutes the first time.
The steps are written for **Windows**; macOS and Linux notes are included at each step.

> [!IMPORTANT]
> **XAMPP will not work as-is.** XAMPP ships MariaDB, not MySQL, and this database uses MySQL 8 features
> (`FOR SHARE`, `FOR UPDATE OF`, CHECK constraints in triggers). If you already have XAMPP, stop its MySQL
> and install MySQL 8 next to it, or use Laragon with MySQL 8. XAMPP's PHP is fine.

### 1. Install MySQL 8

**Windows:** download the **MySQL Installer** from <https://dev.mysql.com/downloads/installer/> and choose
*Server only* (or *Full* if you also want MySQL Workbench). Keep the defaults: port **3306**, run as a Windows
service, and **remember the root password** you choose.

Pick a **MySQL 8.0** version in the installer, since 8.0 is what this project was tested on.
(`winget install Oracle.MySQL` also works, but it installs MySQL 8.4, which should be compatible but hasn't been tested.)

**macOS:** `brew install mysql && brew services start mysql`
**Ubuntu / Debian:** `sudo apt install mysql-server` (check `mysql --version` says 8.0 or newer)

### 2. Install PHP

**Windows**, in PowerShell:

```powershell
winget install PHP.PHP.8.4
```

Close and reopen PowerShell afterwards. That's all: the start script in step 5 turns on the extensions the site
needs (`pdo_mysql`, `mbstring`, `fileinfo`), so you don't have to edit `php.ini`. PHP from XAMPP
(`C:\xampp\php`) or Laragon also works.

**macOS:** `brew install php`
**Ubuntu / Debian:** `sudo apt install php-cli php-mysql php-mbstring`

### 3. Get the project

```powershell
git clone https://github.com/EgianCeazar/campus-food-ordering-system.git
cd campus-food-ordering-system
```

No Git? On GitHub click **Code → Download ZIP**, extract it, and open PowerShell in the extracted folder
(in File Explorer: click the address bar, type `powershell`, press Enter).

### 4. Create the database

```powershell
powershell -ExecutionPolicy Bypass -File scripts\setup.ps1
```

Type your MySQL root password when asked. The script:
1. finds MySQL, even when `mysql` isn't on your PATH;
2. runs `campus_food.sql` (tables, procedures, triggers, events, accounts and sample data);
3. gives the website's database account (`app_web`) a new random password;
4. writes `web/config.php` with that password. This file stays on your computer and is never committed.

Options: `-Port 3307` if MySQL uses another port, `-NoRootPassword` if root has no password (Laragon),
`-MysqlPath "C:\...\mysql.exe"` if MySQL is installed somewhere unusual.

> [!WARNING]
> Running the setup again **deletes the `campus_food` database and starts over** with fresh sample data.
> That's handy for resetting a demo, but any orders you made are lost.

**macOS / Linux:** `./scripts/setup.sh` (or `./scripts/setup.sh --no-password`, or `PORT=3307 ./scripts/setup.sh`)

### 5. Start the website

```powershell
powershell -ExecutionPolicy Bypass -File scripts\start.ps1
```

Your browser opens <http://localhost:8000>. Log in with one of the [sample accounts](#sample-accounts).
Leave the window open while you use the site, and press **Ctrl+C** to stop it.
Options: `-Port 8080`, `-NoBrowser`, `-PhpPath "C:\...\php.exe"`.

**macOS / Linux:** `./scripts/start.sh` (or `PORT=8080 ./scripts/start.sh`)

### Setting up by hand (no scripts)

If you would rather do every step yourself, or you use Apache:

1. **Load the database.** PowerShell can't use `<`, so run it through `cmd` (add the full path to `mysql.exe` if it isn't on PATH, e.g. `"C:\Program Files\MySQL\MySQL Server 8.0\bin\mysql.exe"`):

   ```powershell
   cmd /c "mysql -u root -p < campus_food.sql"
   ```

   In **MySQL Workbench** you can instead open `campus_food.sql` and run the whole script (⚡ button).
2. **Set your own password** for the website's account, in the `mysql` console or Workbench:

   ```sql
   ALTER USER 'app_web'@'localhost' IDENTIFIED BY 'pick-a-strong-password';
   ```

3. **Configure:** copy `web/config.sample.php` to `web/config.php` and put that password (and your MySQL port) in it.
4. **Enable PHP extensions:** in `php.ini` (find it with `php --ini`; if there is none, copy `php.ini-development` to `php.ini`)
   set `extension_dir` to the full path of PHP's `ext` folder and uncomment `extension=pdo_mysql`,
   `extension=mbstring` and `extension=fileinfo`.
5. **Run:** `php -S localhost:8000 -t web/public web/router.php`, then open <http://localhost:8000>.
   The router adds the security headers to CSS, JS and photos and returns a real 404 for unknown addresses.
   **Apache / Laragon:** point the document root at `web/public`. Only `public/` may be reachable from the web,
   never `app/`, `storage/` or `config.php`.

---

## Sample accounts

Every sample account uses the password **`Campus@2026`** (test data only).

| Role | Email | What to try |
|---|---|---|
| Customer | `ana.reyes@email.com` | Order, pay with GCash, track the order |
| Customer | `juan.delacruz@email.com` | Has 3 unclaimed cash orders, so cash is suspended |
| Vendor | `marco.garcia@email.com` | Runs **Night Owl 24/7 Kiosk**, open 24 hours, so demos work at any time |
| Vendor | `ben.cruz@email.com` | Runs Kuya Ben's Silogan (7 AM – 7 PM) |
| Admin | `admin.elena@email.com` | Dashboard, live orders, stalls, customers, audit log |

New customers can sign up on the site. Vendor accounts are created by the cafeteria office.

---

## Five-minute demo

Use two browser windows (one normal, one private) so you can be the customer and the vendor at the same time.

1. **Customer (Ana):** open *Night Owl 24/7 Kiosk*, add a few items, go to the cart, choose **GCash** and a pickup time, then *Place order*. Stock is reserved at once and a 15-minute countdown starts.
2. On the order page, enter any 13-digit reference number and an `09…` mobile number, then *Send details*.
3. **Vendor (Marco):** the order appears in the queue within seconds. Click *Payment received* → *Start preparing* → *Ready for pickup* → *Picked up*. Ana's page follows along by itself.
4. Do it again with **cash**. At pickup, type the amount handed over: the change is shown, and too little is refused.
5. **Admin (Elena):** the dashboard shows today's sales. The *Audit log* lists every step above and who did it. *Customers* lets you lift Juan's cash penalty.
6. **Rules the database enforces:** try an 11th serving of one item, reusing a GCash reference, cancelling after preparation started, or ordering from a closed stall. Each is refused with the database's own message.

---

## How it works

```
Browser ──► PHP pages (web/public) ──► MySQL account app_web ──► stored procedures ──► tables
                                                              └► views (read only)
                                       triggers ─► audit_log      events ─► auto-cancel, stock reset
```

- **All business rules live in MySQL.** The PHP pages only display data and call procedures. When a procedure
  refuses something, it raises an error with a message written for people (`SIGNAL SQLSTATE '45000'`),
  and the page shows it as is.
- **Least privilege:** the website's account cannot read or change any table directly. Reports use a separate
  read-only account, and backups use another.
- **Same-day ordering in Philippine time (UTC+8):** pickup slots are at least 10 minutes ahead and before
  closing. Unpaid GCash orders cancel themselves after 15 minutes, and servings reset at 5 AM.

The [report](Group6_FinalProject_DBA.pdf) explains the design in full: the ERD, data flow diagrams, normalization,
security, and backup and recovery. [web/README.md](web/README.md) maps every page to the procedures and views it uses.

### Security audit

The site was audited with the 17-category [vibe-check](https://github.com/benavlabs/vibe-check) web security checklist:
secrets, database access, auth, access control, CSRF, headers, rate limiting, injection, XSS, payments, uploads and more.
A scripted probe logs in as every role and tries the attacks (158 checks). Results and fixes:
[security/AUDIT_SUMMARY.md](security/AUDIT_SUMMARY.md). To re-run the probe on a local copy: `node security/probe.mjs`.

---

## Project files

```
campus-food-ordering-system/
├── campus_food.sql            the whole database: schema, routines, triggers, events, accounts, sample data
├── demo_queries.sql           queries used in the report and the demo
├── concurrency_demo.sql       two-session demo: two students, one last serving
├── new_menu_items.csv         sample file for the bulk menu import
├── diagrams/                  ERD and data flow diagrams (Graphviz .dot, .svg, .png)
├── Group6_FinalProject_DBA.*  the written report (.pdf and .docx)
├── scripts/                   setup and start scripts (Windows .ps1, macOS/Linux .sh)
├── docs/screenshots/          images used in this README
├── security/                  security audit: 17 reports, fix plans, summary and a re-runnable probe
└── web/                       the website (PHP 8, no framework)
    ├── app/                   code the browser can't reach: database, login, layout
    ├── public/                the only folder served to the browser
    ├── config.sample.php      copy to config.php (the setup script does this)
    ├── router.php             makes `php -S` send real 404s and security headers
    ├── README.md              technical reference for the web app
    ├── DESIGN.md              design notes: what was borrowed from foodpanda, GrabFood and campus apps
    └── PHOTO_CREDITS.md       sources of the menu photos
```

---

## Troubleshooting

| Problem | Fix |
|---|---|
| **"running scripts is disabled on this system"** | Start the script with `powershell -ExecutionPolicy Bypass -File ...` as shown above. |
| **"Could not find mysql.exe"** | Pass the path, e.g. `-MysqlPath "C:\Program Files\MySQL\MySQL Server 8.0\bin\mysql.exe"`. |
| **`Access denied for user 'root'`** | Wrong root password. Use `-NoRootPassword` if root has none (Laragon). |
| **`Can't connect to MySQL server on '127.0.0.1'`** | MySQL isn't running. Windows: open *Services* and start **MySQL80**, or run `net start MySQL80` as administrator. Check the port too (`-Port`). |
| **SQL errors about `FOR SHARE`, `OF` or syntax near `CHECK`** | You are on MariaDB (XAMPP). Install MySQL 8 (see step 1). |
| **`could not find driver`** | `pdo_mysql` is off. Use `scripts\start.ps1`, or enable it in `php.ini` (see "Setting up by hand"). |
| **`SELECT command denied` / `execute command denied`** | The database was restored without its accounts. Run the setup script again. |
| **Every stall shows "Closed"** | Stall hours follow your computer's clock. *Night Owl 24/7 Kiosk* is always open. |
| **Times are 8 hours off** | Add `default-time-zone='+08:00'` under `[mysqld]` in MySQL's `my.ini` and restart MySQL. |
| **GCash orders never auto-cancel** | Run `SET GLOBAL event_scheduler = ON;` as root (and add `event_scheduler=ON` to `my.ini`). |
| **Port 8000 is already in use** | `scripts\start.ps1 -Port 8080` |

---

## Credits

- Built by **Group 6** for COMP 018 Database Administration, Polytechnic University of the Philippines:
  - Manzano, Joshua Kurt
  - Falame, Egian Caezar
  - Abian, Ching San
  - Sajuela, Rayan
- Menu photos from [Unsplash](https://unsplash.com) under the Unsplash License; sources are in [web/PHOTO_CREDITS.md](web/PHOTO_CREDITS.md).
- Design patterns studied from foodpanda, GrabFood and campus mobile-ordering apps (see [web/DESIGN.md](web/DESIGN.md)).
  This is a school project and is not affiliated with any of them.
