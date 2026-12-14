# Putting the demo online

How to run Campus Food as a **public demo**: anyone can open it, log in with the
sample accounts and try ordering, and everything resets every night. It is not
set up to be a real ordering service (see [Not for real orders](#not-for-real-orders)).

The steps assume a small Linux server running **Ubuntu 24.04**, which ships PHP 8.3 and MySQL 8.0.

---

## 1. Pick a host

The database uses stored procedures, triggers, scheduled events and its own MySQL
accounts. **Most free and cheap shared hosting blocks some of these** (`CREATE USER`,
`EVENT`, `DEFINER`), and the site then fails in confusing ways. Use one of:

- **A small VPS** (a virtual server with root access) from any cloud provider. The smallest
  plan (1 CPU, 1 GB RAM) is plenty. This guide is written for this option.
- **A shared host that confirms in writing** that you get MySQL 8 with `CREATE USER`,
  `CREATE ROUTINE`, `TRIGGER` and `EVENT` privileges, plus PHP 8.1 or newer and cron.

A domain name is optional; HTTPS (step 6) needs one.

## 2. Install the software

```bash
sudo apt update
sudo apt install -y apache2 mysql-server php libapache2-mod-php php-mysql php-mbstring git
sudo timedatectl set-timezone Asia/Manila
```

Make MySQL use Philippine time and keep scheduled events on. Add these lines under
`[mysqld]` in `/etc/mysql/mysql.conf.d/mysqld.cnf`, then restart MySQL:

```ini
default-time-zone = '+08:00'
event_scheduler   = ON
```

```bash
sudo systemctl restart mysql
```

## 3. Get the code and create the database

```bash
sudo git clone https://github.com/EgianCeazar/campus-food-ordering-system.git /var/www/campus-food
cd /var/www/campus-food
sudo DB_HOST=localhost ./scripts/setup.sh --no-password
```

On Ubuntu, MySQL's root logs in through the local socket with `sudo`, so no password is
needed. The script loads the database, gives all four MySQL accounts **new random
passwords** (the ones printed in `campus_food.sql` are public) and writes
`web/config.php` and `db-accounts.local.txt`.

Let the web server read the config and write uploads and counters, but nothing else:

```bash
sudo chown root:www-data web/config.php && sudo chmod 640 web/config.php
sudo chmod 600 db-accounts.local.txt
sudo chown -R www-data:www-data web/storage
```

## 4. Turn on demo mode

Edit `web/config.php` and set, under `'app'`:

```php
'debug'         => false,
'demo'          => true,
'demo_reset_at' => '3:00 AM',
```

Demo mode:

- shows a yellow banner on every page: school project, no real orders, resets nightly,
  don't enter real details;
- lists the sample accounts on the login page, with one-tap buttons that fill in the form;
- turns off **password changes**, so a visitor can't lock everyone else out of the admin account;
- turns off **receipt uploads**, so visitors can't show images to other visitors.

## 5. Point Apache at `web/public`

Only `web/public` may be reachable from the web. Create `/etc/apache2/sites-available/campus-food.conf`:

```apache
<VirtualHost *:80>
    ServerName demo.example.com
    DocumentRoot /var/www/campus-food/web/public
    <Directory /var/www/campus-food/web/public>
        AllowOverride All
        Require all granted
    </Directory>
</VirtualHost>
```

```bash
sudo a2enmod headers
sudo a2ensite campus-food && sudo a2dissite 000-default
sudo systemctl reload apache2
```

`AllowOverride All` lets `web/public/.htaccess` turn off folder listings, hide dot-files and
add the security headers to CSS, JavaScript and photos.

## 6. HTTPS

With a domain pointed at the server:

```bash
sudo apt install -y certbot python3-certbot-apache
sudo certbot --apache -d demo.example.com
```

Then set `'https' => true` in `web/config.php` (secure session cookie and HSTS), and remove
the `#` in front of the `Strict-Transport-Security` line in `web/public/.htaccess`.

## 7. Reset every night

```bash
echo '0 3 * * * root /var/www/campus-food/scripts/reset-demo.sh >> /var/log/campus-food-reset.log 2>&1' \
  | sudo tee /etc/cron.d/campus-food
```

`reset-demo.sh` reloads the sample data (a fresh 45-day order history ending today), puts back
the passwords from step 3, and deletes uploads and rate-limit counters. Try it once by hand:

```bash
sudo /var/www/campus-food/scripts/reset-demo.sh
```

The site is unavailable for about 10 seconds while it runs.

## 8. Check it

- Open the site: the banner shows, stalls and photos load, and the sample-account buttons log you in.
- `https://demo.example.com/config.php` and `/uploads/menu/` must give **404/403**.
- `curl -I https://demo.example.com/assets/style.css` must show `Content-Security-Policy`.
- From your computer, run the security probe against the server **only on the demo**
  (it places test orders): `BASE=https://demo.example.com node security/probe.mjs`.
  The rate-limit checks will then lock your own IP out of logging in for 15 minutes.

## Updating

```bash
cd /var/www/campus-food && sudo git pull && sudo systemctl reload apache2
```

If `campus_food.sql` changed, run `sudo ./scripts/reset-demo.sh` to load it.

## Not for real orders

This setup is a demo. Running it as a real service for PUP students would also need permission
from the university to use its name, a privacy notice and consent under the Data Privacy Act of
2012 (RA 10173), password reset and email verification (an email-sending service), automatic
backups, and the sample accounts and data removed.
