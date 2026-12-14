# Campus Food Ordering System

COMP 018 Database Administration · Final Project · Group 6
Polytechnic University of the Philippines

Students order from campus food stalls ahead of time, choose a pickup time for today, and pay with GCash or cash at pickup. Stall owners run an order queue and manage their menu. The cafeteria office sees sales reports and the audit log.

## What's here

| Path | What it is |
|---|---|
| `campus_food.sql` | The whole MySQL 8 database: tables, views, stored procedures, triggers, events, user accounts and sample data |
| `demo_queries.sql` | Queries used in the report and the demo |
| `concurrency_demo.sql` | Two-session demo of locking when two students order the last serving |
| `new_menu_items.csv` | Sample file for the bulk menu import |
| `diagrams/` | ERD and data flow diagrams (DOT source, SVG, PNG) |
| `web/` | The PHP website connected to the database (see [web/README.md](web/README.md)) |
| `Group6_FinalProject_DBA.pdf` / `.docx` | The written report |

## Quick start

1. Load the database: `mysql -u root -p < campus_food.sql`
2. Copy `web/config.sample.php` to `web/config.php` and set the `app_web` password.
3. Run `php -S localhost:8080 -t web/public` and open http://localhost:8080

The full setup, sample accounts and a 5-minute demo script are in [web/README.md](web/README.md).

> The MySQL account passwords in `campus_food.sql` are demo values for a local machine. Change them before using this anywhere else.
