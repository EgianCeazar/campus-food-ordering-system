-- =====================================================================
--  CAMPUS FOOD ORDERING SYSTEM  -  Database Build Script
--  COMP 018 - Database Administration  |  Final Project  |  Group 6
--  Members: Manzano, Joshua Kurt; Falame, Egian Caezar;
--           Abian, Ching San; Sajuela, Rayan
--  Target: MySQL 8.0.20 or newer (tested on MySQL 8.0.46)
--
--  Run as root (or any account with CREATE USER and EVENT privileges):
--      mysql -u root -p < campus_food.sql
--
--  Contents
--    0. Database and session settings
--    1. Tables (DDL) with keys, constraints and indexes
--    2. Stored functions
--    3. Triggers (validation, business rules, audit)
--    4. Stored procedures (the web application's API)
--    5. Views (security and reporting)
--    6. Scheduled events (auto-cancel, daily stock reset)
--    7. Database accounts and privileges (least privilege)
--    8. Sample data (DML)
--
--  Test logins (sample data only, all accounts): password  Campus@2026
--  Error convention: every business-rule error is SQLSTATE '45000';
--  MESSAGE_TEXT is written to be shown directly to the web user.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. DATABASE AND SESSION SETTINGS
-- ---------------------------------------------------------------------
-- Routines and triggers remember the client character set they were
-- created with; force utf8mb4 so every client (console, Workbench, PHP)
-- produces identical objects.
SET NAMES utf8mb4 COLLATE utf8mb4_0900_ai_ci;

DROP DATABASE IF EXISTS campus_food;
CREATE DATABASE campus_food
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_0900_ai_ci;
USE campus_food;

-- Philippine Standard Time (UTC+8, no daylight saving). Same-day ordering,
-- the 15-minute GCash window and the 5 AM stock reset depend on this.
-- Events remember the time zone that was active when they were created.
SET time_zone = '+08:00';
SET GLOBAL event_scheduler = ON;

-- Session variable read by the audit triggers: the user performing the action.
-- Procedures set it; NULL means "system" (scheduled events).
SET @app_user_id = NULL;

-- ---------------------------------------------------------------------
-- 1. TABLES
-- ---------------------------------------------------------------------

-- 1.1 users: every person who signs in (customers, vendor staff, admins)
CREATE TABLE users (
    user_id            INT           NOT NULL AUTO_INCREMENT,
    student_no         VARCHAR(20)   NULL,
    full_name          VARCHAR(100)  NOT NULL,
    email              VARCHAR(100)  NOT NULL,
    mobile_no          VARCHAR(11)   NULL,
    password_hash      CHAR(60)      NOT NULL,          -- bcrypt, made by PHP password_hash()
    role               ENUM('customer','vendor','admin') NOT NULL DEFAULT 'customer',
    is_active          TINYINT(1)    NOT NULL DEFAULT 1,
    penalty_waived_at  DATETIME      NULL,              -- admin lifted the cash-ordering penalty
    created_at         DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_users            PRIMARY KEY (user_id),
    CONSTRAINT uq_users_email      UNIQUE (email),
    CONSTRAINT uq_users_student_no UNIQUE (student_no),
    CONSTRAINT ck_users_email      CHECK (email REGEXP '^[^@ ]+@[^@ ]+\\.[^@ ]+$'),
    CONSTRAINT ck_users_mobile     CHECK (mobile_no IS NULL OR mobile_no REGEXP '^09[0-9]{9}$'),
    CONSTRAINT ck_users_active     CHECK (is_active IN (0,1))
) ENGINE = InnoDB COMMENT = 'Accounts of customers, vendor staff and administrators';

-- 1.2 vendors: food stalls on campus, each owned by one vendor account
CREATE TABLE vendors (
    vendor_id      INT           NOT NULL AUTO_INCREMENT,
    owner_user_id  INT           NOT NULL,
    stall_name     VARCHAR(80)   NOT NULL,
    location       VARCHAR(100)  NOT NULL,
    gcash_number   VARCHAR(11)   NOT NULL,              -- where customers send GCash payments
    gcash_name     VARCHAR(100)  NOT NULL,
    opens_at       TIME          NOT NULL,
    closes_at      TIME          NOT NULL,
    is_open        TINYINT(1)    NOT NULL DEFAULT 1,    -- manual open/close switch
    CONSTRAINT pk_vendors          PRIMARY KEY (vendor_id),
    CONSTRAINT uq_vendors_owner    UNIQUE (owner_user_id),
    CONSTRAINT uq_vendors_name     UNIQUE (stall_name),
    CONSTRAINT fk_vendors_owner    FOREIGN KEY (owner_user_id) REFERENCES users (user_id)
                                   ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT ck_vendors_gcash    CHECK (gcash_number REGEXP '^09[0-9]{9}$'),
    CONSTRAINT ck_vendors_hours    CHECK (closes_at > opens_at),
    CONSTRAINT ck_vendors_open     CHECK (is_open IN (0,1))
) ENGINE = InnoDB COMMENT = 'Campus food stalls';

-- 1.3 categories: menu groupings shared by all stalls
CREATE TABLE categories (
    category_id    INT          NOT NULL AUTO_INCREMENT,
    category_name  VARCHAR(50)  NOT NULL,
    CONSTRAINT pk_categories      PRIMARY KEY (category_id),
    CONSTRAINT uq_categories_name UNIQUE (category_name)
) ENGINE = InnoDB COMMENT = 'Menu categories';

-- 1.4 menu_items: what each stall sells, with today''s remaining servings
CREATE TABLE menu_items (
    item_id         INT            NOT NULL AUTO_INCREMENT,
    vendor_id       INT            NOT NULL,
    category_id     INT            NOT NULL,
    item_name       VARCHAR(80)    NOT NULL,
    description     VARCHAR(255)   NULL,
    price           DECIMAL(8,2)   NOT NULL,
    daily_servings  INT            NOT NULL DEFAULT 0,  -- servings cooked per day
    stock_qty       INT            NOT NULL DEFAULT 0,  -- servings left today
    image_path      VARCHAR(255)   NULL,                -- file path only; image stored on disk
    is_available    TINYINT(1)     NOT NULL DEFAULT 1,
    CONSTRAINT pk_menu_items          PRIMARY KEY (item_id),
    CONSTRAINT uq_menu_items_name     UNIQUE (vendor_id, item_name),
    CONSTRAINT fk_menu_items_vendor   FOREIGN KEY (vendor_id) REFERENCES vendors (vendor_id)
                                      ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_menu_items_category FOREIGN KEY (category_id) REFERENCES categories (category_id)
                                      ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT ck_menu_items_price    CHECK (price > 0),
    CONSTRAINT ck_menu_items_daily    CHECK (daily_servings >= 0),
    CONSTRAINT ck_menu_items_stock    CHECK (stock_qty >= 0),
    CONSTRAINT ck_menu_items_avail    CHECK (is_available IN (0,1)),
    INDEX idx_menu_vendor_available (vendor_id, is_available)       -- "show this stall's menu"
) ENGINE = InnoDB COMMENT = 'Food and drinks offered by each stall';

-- 1.5 cart_items: a customer's cart before checkout (one row per item)
CREATE TABLE cart_items (
    user_id    INT       NOT NULL,
    item_id    INT       NOT NULL,
    quantity   INT       NOT NULL,
    added_at   DATETIME  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_cart_items      PRIMARY KEY (user_id, item_id),
    CONSTRAINT fk_cart_items_user FOREIGN KEY (user_id) REFERENCES users (user_id)
                                  ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_cart_items_item FOREIGN KEY (item_id) REFERENCES menu_items (item_id)
                                  ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT ck_cart_items_qty  CHECK (quantity BETWEEN 1 AND 10)  -- anti-hoarding limit
) ENGINE = InnoDB COMMENT = 'Items waiting in a customer cart';

-- 1.6 orders: one order = one customer, one stall, one pickup time (today)
CREATE TABLE orders (
    order_id       INT            NOT NULL AUTO_INCREMENT,
    user_id        INT            NOT NULL,
    vendor_id      INT            NOT NULL,
    order_status   ENUM('Pending','Preparing','Ready','Completed','Cancelled','Unclaimed')
                                  NOT NULL DEFAULT 'Pending',
    total_amount   DECIMAL(10,2)  NOT NULL DEFAULT 0.00,
    pickup_time    DATETIME       NOT NULL,
    cancelled_by   ENUM('customer','vendor','admin','system') NULL,
    cancel_reason  VARCHAR(255)   NULL,
    created_at     DATETIME       NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at     DATETIME       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    CONSTRAINT pk_orders            PRIMARY KEY (order_id),
    CONSTRAINT fk_orders_user       FOREIGN KEY (user_id) REFERENCES users (user_id)
                                    ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_orders_vendor     FOREIGN KEY (vendor_id) REFERENCES vendors (vendor_id)
                                    ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT ck_orders_total      CHECK (total_amount >= 0),
    CONSTRAINT ck_orders_pickup     CHECK (pickup_time > created_at),
    CONSTRAINT ck_orders_cancel     CHECK ((order_status = 'Cancelled') = (cancelled_by IS NOT NULL)),
    INDEX idx_orders_vendor_queue  (vendor_id, order_status, created_at),  -- vendor order queue
    INDEX idx_orders_user_status   (user_id, order_status),                -- active-order limit, history
    INDEX idx_orders_status_created (order_status, created_at)             -- auto-cancel job, reports
) ENGINE = InnoDB COMMENT = 'Customer orders';

-- 1.7 order_items: resolves the M:N between orders and menu_items
CREATE TABLE order_items (
    order_id    INT            NOT NULL,
    item_id     INT            NOT NULL,
    quantity    INT            NOT NULL,
    unit_price  DECIMAL(8,2)   NOT NULL,   -- price at the time of ordering (history stays correct)
    line_total  DECIMAL(10,2)  GENERATED ALWAYS AS (quantity * unit_price) STORED,
    CONSTRAINT pk_order_items        PRIMARY KEY (order_id, item_id),
    CONSTRAINT fk_order_items_order  FOREIGN KEY (order_id) REFERENCES orders (order_id)
                                     ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_order_items_item   FOREIGN KEY (item_id) REFERENCES menu_items (item_id)
                                     ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT ck_order_items_qty    CHECK (quantity BETWEEN 1 AND 10),
    CONSTRAINT ck_order_items_price  CHECK (unit_price > 0)
) ENGINE = InnoDB COMMENT = 'Lines of each order';

-- 1.8 payments: exactly one per order; GCash or cash
CREATE TABLE payments (
    payment_id       INT            NOT NULL AUTO_INCREMENT,
    order_id         INT            NOT NULL,
    method           ENUM('gcash','cash') NOT NULL,
    amount           DECIMAL(10,2)  NOT NULL,
    payment_status   ENUM('Pending','Paid','Refunded','Voided') NOT NULL DEFAULT 'Pending',
    gcash_ref_no     CHAR(13)       NULL,           -- 13-digit GCash reference number
    payer_mobile     VARCHAR(11)    NULL,           -- sender's GCash number (never PINs/passwords)
    receipt_path     VARCHAR(255)   NULL,           -- screenshot of GCash receipt, stored on disk
    amount_tendered  DECIMAL(10,2)  NULL,           -- cash handed over at pickup
    change_given     DECIMAL(10,2)  GENERATED ALWAYS AS (amount_tendered - amount) STORED,
    verified_by      INT            NULL,           -- vendor staff who confirmed / collected
    paid_at          DATETIME       NULL,
    refunded_at      DATETIME       NULL,
    CONSTRAINT pk_payments           PRIMARY KEY (payment_id),
    CONSTRAINT uq_payments_order     UNIQUE (order_id),
    CONSTRAINT uq_payments_gcash_ref UNIQUE (gcash_ref_no),
    CONSTRAINT fk_payments_order     FOREIGN KEY (order_id) REFERENCES orders (order_id)
                                     ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_payments_verifier  FOREIGN KEY (verified_by) REFERENCES users (user_id)
                                     ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT ck_payments_amount    CHECK (amount >= 0),
    CONSTRAINT ck_payments_ref_fmt   CHECK (gcash_ref_no IS NULL OR gcash_ref_no REGEXP '^[0-9]{13}$'),
    CONSTRAINT ck_payments_mobile    CHECK (payer_mobile IS NULL OR payer_mobile REGEXP '^09[0-9]{9}$'),
    CONSTRAINT ck_payments_cash_only CHECK (method = 'gcash'
                                     OR (gcash_ref_no IS NULL AND payer_mobile IS NULL AND receipt_path IS NULL)),
    CONSTRAINT ck_payments_gcash_only CHECK (method = 'cash' OR amount_tendered IS NULL),
    CONSTRAINT ck_payments_tendered  CHECK (amount_tendered IS NULL OR amount_tendered >= amount),
    CONSTRAINT ck_payments_paid_at   CHECK (payment_status NOT IN ('Paid','Refunded') OR paid_at IS NOT NULL)
) ENGINE = InnoDB COMMENT = 'One payment record per order';

-- 1.9 audit_log: append-only history written by triggers
CREATE TABLE audit_log (
    log_id      BIGINT        NOT NULL AUTO_INCREMENT,
    table_name  VARCHAR(30)   NOT NULL,
    record_id   INT           NOT NULL,
    action      VARCHAR(30)   NOT NULL,
    old_value   VARCHAR(255)  NULL,
    new_value   VARCHAR(255)  NULL,
    changed_by  INT           NULL,       -- user_id; NULL = system / scheduled event
    changed_at  DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_audit_log PRIMARY KEY (log_id),
    INDEX idx_audit_record  (table_name, record_id),
    INDEX idx_audit_time    (changed_at)
) ENGINE = InnoDB COMMENT = 'Append-only audit trail (no FK so history survives deletions)';


-- ---------------------------------------------------------------------
-- 2. STORED FUNCTIONS
-- ---------------------------------------------------------------------
DELIMITER //

-- Cash no-shows that count toward the penalty: Unclaimed cash orders in the
-- last 30 days, ignoring any that happened before an admin lifted the penalty.
CREATE FUNCTION fn_unclaimed_cash_count(p_user_id INT)
RETURNS INT
READS SQL DATA
BEGIN
    DECLARE v_count INT;
    SELECT COUNT(*) INTO v_count
      FROM orders o
      JOIN payments p ON p.order_id = o.order_id
      JOIN users    u ON u.user_id  = o.user_id
     WHERE o.user_id      = p_user_id
       AND o.order_status = 'Unclaimed'
       AND p.method       = 'cash'
       AND o.updated_at  >= NOW() - INTERVAL 30 DAY
       AND (u.penalty_waived_at IS NULL OR o.updated_at > u.penalty_waived_at);
    RETURN v_count;
END //

-- 1 if the user may manage the stall (its owner, or any admin), else 0.
CREATE FUNCTION fn_can_manage_stall(p_user_id INT, p_vendor_id INT)
RETURNS TINYINT
READS SQL DATA
BEGIN
    DECLARE v_ok TINYINT DEFAULT 0;
    SELECT COUNT(*) INTO v_ok
      FROM users u
     WHERE u.user_id = p_user_id
       AND u.is_active = 1
       AND (u.role = 'admin'
            OR (u.role = 'vendor' AND EXISTS (SELECT 1 FROM vendors v
                                               WHERE v.vendor_id = p_vendor_id
                                                 AND v.owner_user_id = u.user_id)));
    RETURN v_ok;
END //

DELIMITER ;


-- ---------------------------------------------------------------------
-- 3. TRIGGERS
-- ---------------------------------------------------------------------
DELIMITER //

-- 3.1 BEFORE INSERT/UPDATE on vendors: the owner must have the vendor role
CREATE TRIGGER trg_vendors_bi BEFORE INSERT ON vendors
FOR EACH ROW
BEGIN
    IF (SELECT role FROM users WHERE user_id = NEW.owner_user_id) <> 'vendor' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'A stall owner must have a vendor account.';
    END IF;
END //

CREATE TRIGGER trg_vendors_bu BEFORE UPDATE ON vendors
FOR EACH ROW
BEGIN
    IF NEW.owner_user_id <> OLD.owner_user_id
       AND (SELECT role FROM users WHERE user_id = NEW.owner_user_id) <> 'vendor' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'A stall owner must have a vendor account.';
    END IF;
END //

-- 3.2 AFTER UPDATE on vendors: audit opening / closing of a stall
CREATE TRIGGER trg_vendors_au AFTER UPDATE ON vendors
FOR EACH ROW
BEGIN
    IF NEW.is_open <> OLD.is_open THEN
        INSERT INTO audit_log (table_name, record_id, action, old_value, new_value, changed_by)
        VALUES ('vendors', NEW.vendor_id, 'STALL_OPEN_CHANGE',
                IF(OLD.is_open = 1, 'Open', 'Closed'),
                IF(NEW.is_open = 1, 'Open', 'Closed'), @app_user_id);
    END IF;
END //

-- 3.3 AFTER UPDATE on users: audit password, role and penalty changes
CREATE TRIGGER trg_users_au AFTER UPDATE ON users
FOR EACH ROW
BEGIN
    IF NEW.password_hash <> OLD.password_hash THEN
        INSERT INTO audit_log (table_name, record_id, action, old_value, new_value, changed_by)
        VALUES ('users', NEW.user_id, 'PASSWORD_CHANGE', '********', '********', @app_user_id);
    END IF;
    IF NEW.role <> OLD.role THEN
        INSERT INTO audit_log (table_name, record_id, action, old_value, new_value, changed_by)
        VALUES ('users', NEW.user_id, 'ROLE_CHANGE', OLD.role, NEW.role, @app_user_id);
    END IF;
    IF NOT (NEW.penalty_waived_at <=> OLD.penalty_waived_at) THEN
        INSERT INTO audit_log (table_name, record_id, action, old_value, new_value, changed_by)
        VALUES ('users', NEW.user_id, 'PENALTY_LIFTED',
                COALESCE(CONCAT('Last waived ', OLD.penalty_waived_at), 'Never waived'),
                CONCAT('Waived at ', NEW.penalty_waived_at), @app_user_id);
    END IF;
END //

-- 3.4 AFTER UPDATE on menu_items: audit price and availability changes
CREATE TRIGGER trg_menu_items_au AFTER UPDATE ON menu_items
FOR EACH ROW
BEGIN
    IF NEW.price <> OLD.price THEN
        INSERT INTO audit_log (table_name, record_id, action, old_value, new_value, changed_by)
        VALUES ('menu_items', NEW.item_id, 'PRICE_CHANGE', OLD.price, NEW.price, @app_user_id);
    END IF;
    IF NEW.is_available <> OLD.is_available THEN
        INSERT INTO audit_log (table_name, record_id, action, old_value, new_value, changed_by)
        VALUES ('menu_items', NEW.item_id, 'AVAILABILITY_CHANGE',
                IF(OLD.is_available = 1, 'Available', 'Unavailable'),
                IF(NEW.is_available = 1, 'Available', 'Unavailable'), @app_user_id);
    END IF;
END //

-- 3.5 BEFORE INSERT on cart_items: only customers, only available items
CREATE TRIGGER trg_cart_items_bi BEFORE INSERT ON cart_items
FOR EACH ROW
BEGIN
    IF (SELECT role FROM users WHERE user_id = NEW.user_id) <> 'customer' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Only customer accounts can use the cart.';
    END IF;
    IF (SELECT is_available FROM menu_items WHERE item_id = NEW.item_id) = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'This item is currently unavailable.';
    END IF;
END //

-- 3.6 BEFORE INSERT on order_items: every line must come from the order's stall
CREATE TRIGGER trg_order_items_bi BEFORE INSERT ON order_items
FOR EACH ROW
BEGIN
    DECLARE v_item_vendor  INT;
    DECLARE v_order_vendor INT;
    SELECT vendor_id INTO v_item_vendor  FROM menu_items WHERE item_id  = NEW.item_id;
    SELECT vendor_id INTO v_order_vendor FROM orders     WHERE order_id = NEW.order_id;
    IF v_item_vendor <> v_order_vendor THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'All items in one order must come from the same stall.';
    END IF;
END //

-- 3.7 BEFORE UPDATE on orders: enforce the order life cycle
--     Pending -> Preparing | Cancelled
--     Preparing -> Ready
--     Ready -> Completed | Unclaimed
--   + GCash orders must be paid before Preparing
--   + any order must be paid before Completed
--   + Unclaimed only after the pickup time has passed
CREATE TRIGGER trg_orders_bu BEFORE UPDATE ON orders
FOR EACH ROW
BEGIN
    DECLARE v_method     VARCHAR(5);
    DECLARE v_pay_status VARCHAR(10);
    DECLARE v_msg        VARCHAR(128);

    IF NEW.order_status <> OLD.order_status THEN
        IF NOT (   (OLD.order_status = 'Pending'   AND NEW.order_status IN ('Preparing','Cancelled'))
                OR (OLD.order_status = 'Preparing' AND NEW.order_status = 'Ready')
                OR (OLD.order_status = 'Ready'     AND NEW.order_status IN ('Completed','Unclaimed'))) THEN
            SET v_msg = CONCAT('Invalid status change: ', OLD.order_status, ' to ', NEW.order_status, '.');
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
        END IF;

        SELECT method, payment_status INTO v_method, v_pay_status
          FROM payments WHERE order_id = NEW.order_id;

        IF NEW.order_status = 'Preparing' AND v_method = 'gcash' AND v_pay_status <> 'Paid' THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'GCash orders must be paid before preparation can start.';
        END IF;
        IF NEW.order_status = 'Completed' AND v_pay_status <> 'Paid' THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'An order cannot be completed until it is paid.';
        END IF;
        IF NEW.order_status = 'Unclaimed' AND NOW() <= NEW.pickup_time THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'An order can only be marked Unclaimed after its pickup time.';
        END IF;
        IF NEW.order_status = 'Cancelled' AND NEW.cancelled_by IS NULL THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'A cancellation must record who cancelled the order.';
        END IF;
    END IF;
END //

-- 3.8 AFTER UPDATE on orders: audit every status change
CREATE TRIGGER trg_orders_au AFTER UPDATE ON orders
FOR EACH ROW
BEGIN
    IF NEW.order_status <> OLD.order_status THEN
        INSERT INTO audit_log (table_name, record_id, action, old_value, new_value, changed_by)
        VALUES ('orders', NEW.order_id, 'STATUS_CHANGE', OLD.order_status,
                LEFT(IF(NEW.order_status = 'Cancelled',
                        CONCAT('Cancelled by ', NEW.cancelled_by, ': ', COALESCE(NEW.cancel_reason, '')),
                        NEW.order_status), 255),
                @app_user_id);
    END IF;
END //

-- 3.9 AFTER UPDATE on payments: audit payment status changes and GCash submissions
CREATE TRIGGER trg_payments_au AFTER UPDATE ON payments
FOR EACH ROW
BEGIN
    IF NEW.payment_status <> OLD.payment_status THEN
        INSERT INTO audit_log (table_name, record_id, action, old_value, new_value, changed_by)
        VALUES ('payments', NEW.payment_id, 'PAYMENT_STATUS', OLD.payment_status,
                CONCAT(NEW.payment_status, ' (', NEW.method, ', PHP ', NEW.amount, ')'), @app_user_id);
    END IF;
    IF NOT (NEW.gcash_ref_no <=> OLD.gcash_ref_no) THEN
        INSERT INTO audit_log (table_name, record_id, action, old_value, new_value, changed_by)
        VALUES ('payments', NEW.payment_id, 'GCASH_REF_SUBMITTED', OLD.gcash_ref_no, NEW.gcash_ref_no, @app_user_id);
    END IF;
END //

-- 3.10 audit_log is append-only: block UPDATE and DELETE
CREATE TRIGGER trg_audit_log_bu BEFORE UPDATE ON audit_log
FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The audit log is append-only and cannot be modified.';
END //

CREATE TRIGGER trg_audit_log_bd BEFORE DELETE ON audit_log
FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The audit log is append-only and cannot be deleted.';
END //

DELIMITER ;


-- ---------------------------------------------------------------------
-- 4. STORED PROCEDURES  (the web application's API)
--
-- LOCK ORDER RULE (prevents deadlocks): every procedure that locks more
-- than one table locks them in this order:
--     users -> vendors -> orders -> payments -> menu_items
-- Every multi-step procedure runs inside START TRANSACTION ... COMMIT,
-- and an EXIT HANDLER rolls back and re-raises the error on any failure.
-- ---------------------------------------------------------------------
DELIMITER //

-- 4.1 Register a new customer. The password is hashed by PHP (password_hash).
CREATE PROCEDURE sp_register_user(
    IN  p_student_no     VARCHAR(20),
    IN  p_full_name      VARCHAR(100),
    IN  p_email          VARCHAR(100),
    IN  p_mobile_no      VARCHAR(11),
    IN  p_password_hash  CHAR(60),
    OUT p_user_id        INT)
BEGIN
    DECLARE EXIT HANDLER FOR 1062
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This email or student number is already registered.';
    DECLARE EXIT HANDLER FOR 3819
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Please enter a valid email and an 11-digit mobile number (09xxxxxxxxx).';

    IF p_full_name IS NULL OR TRIM(p_full_name) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Full name is required.';
    END IF;
    IF p_password_hash IS NULL OR CHAR_LENGTH(p_password_hash) <> 60 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid password hash.';
    END IF;

    INSERT INTO users (student_no, full_name, email, mobile_no, password_hash, role)
    VALUES (NULLIF(TRIM(p_student_no), ''), TRIM(p_full_name), LOWER(TRIM(p_email)),
            NULLIF(TRIM(p_mobile_no), ''), p_password_hash, 'customer');
    SET p_user_id = LAST_INSERT_ID();
END //

-- 4.2 Fetch login data. PHP checks the password with password_verify().
CREATE PROCEDURE sp_get_login(IN p_email VARCHAR(100))
BEGIN
    SELECT u.user_id, u.full_name, u.role, u.is_active, u.password_hash,
           v.vendor_id                      -- the stall a vendor runs (NULL otherwise)
      FROM users u
      LEFT JOIN vendors v ON v.owner_user_id = u.user_id
     WHERE u.email = LOWER(TRIM(p_email));
END //

-- 4.3 Change a password (the trigger records it in the audit log).
CREATE PROCEDURE sp_change_password(IN p_user_id INT, IN p_new_hash CHAR(60))
BEGIN
    IF p_new_hash IS NULL OR CHAR_LENGTH(p_new_hash) <> 60 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid password hash.';
    END IF;
    SET @app_user_id = p_user_id;
    UPDATE users SET password_hash = p_new_hash WHERE user_id = p_user_id;
    IF ROW_COUNT() = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'User not found.';
    END IF;
END //

-- 4.4 Add an item to the cart (or increase its quantity).
CREATE PROCEDURE sp_add_to_cart(IN p_user_id INT, IN p_item_id INT, IN p_qty INT)
BEGIN
    DECLARE v_in_cart INT DEFAULT 0;
    DECLARE v_stock   INT;
    DECLARE v_avail   TINYINT;
    DECLARE v_msg     VARCHAR(128);

    IF p_qty IS NULL OR p_qty < 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Quantity must be at least 1.';
    END IF;

    SELECT stock_qty, is_available INTO v_stock, v_avail
      FROM menu_items WHERE item_id = p_item_id;
    IF v_avail IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Menu item not found.';
    END IF;

    SELECT COALESCE(SUM(quantity), 0) INTO v_in_cart
      FROM cart_items WHERE user_id = p_user_id AND item_id = p_item_id;

    IF v_in_cart + p_qty > 10 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You can order at most 10 of the same item.';
    END IF;
    IF v_in_cart + p_qty > v_stock THEN
        SET v_msg = CONCAT('Only ', v_stock, ' serving(s) left today.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;

    INSERT INTO cart_items (user_id, item_id, quantity)
    VALUES (p_user_id, p_item_id, p_qty)
    ON DUPLICATE KEY UPDATE quantity = quantity + p_qty, added_at = NOW();
END //

-- 4.5 Remove an item from the cart.
CREATE PROCEDURE sp_remove_from_cart(IN p_user_id INT, IN p_item_id INT)
BEGIN
    DELETE FROM cart_items WHERE user_id = p_user_id AND item_id = p_item_id;
END //

-- 4.6 CHECKOUT: turn the cart lines of one stall into an order.
--     Transaction + row locking + business rules + error handling.
CREATE PROCEDURE sp_checkout(
    IN  p_user_id      INT,
    IN  p_vendor_id    INT,
    IN  p_method       VARCHAR(5),        -- 'gcash' or 'cash'
    IN  p_pickup_time  DATETIME,
    OUT p_order_id     INT)
BEGIN
    DECLARE v_role          VARCHAR(10);
    DECLARE v_active        TINYINT;
    DECLARE v_is_open       TINYINT;
    DECLARE v_opens         TIME;
    DECLARE v_closes        TIME;
    DECLARE v_active_orders INT DEFAULT 0;
    DECLARE v_lines         INT DEFAULT 0;
    DECLARE v_short         INT DEFAULT 0;
    DECLARE v_total         DECIMAL(10,2) DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SET p_order_id   = NULL;
    SET @app_user_id = p_user_id;

    IF p_method IS NULL OR p_method NOT IN ('gcash', 'cash') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payment method must be GCash or cash.';
    END IF;

    START TRANSACTION;

    -- Lock 1 (users, exclusive): one checkout at a time per customer.
    -- Stops a double-click or two tabs from creating duplicate orders.
    SELECT role, is_active INTO v_role, v_active
      FROM users WHERE user_id = p_user_id
       FOR UPDATE;
    IF v_role IS NULL OR v_role <> 'customer' OR v_active = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only active customer accounts can place orders.';
    END IF;

    -- Lock 2 (vendors, SHARED): many checkouts may run at once, but an
    -- admin/vendor closing the stall must wait until they finish.
    SELECT is_open, opens_at, closes_at INTO v_is_open, v_opens, v_closes
      FROM vendors WHERE vendor_id = p_vendor_id
       FOR SHARE;
    IF v_is_open IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Stall not found.';
    END IF;
    IF v_is_open = 0 OR CURTIME() NOT BETWEEN v_opens AND v_closes THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This stall is closed right now.';
    END IF;

    -- Pickup rules: same day, at least 10 minutes ahead, before closing.
    IF p_pickup_time IS NULL OR DATE(p_pickup_time) <> CURDATE() THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Pickup must be today (same-day ordering only).';
    END IF;
    IF p_pickup_time < NOW() + INTERVAL 10 MINUTE THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Pickup time must be at least 10 minutes from now.';
    END IF;
    IF TIME(p_pickup_time) > v_closes THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Pickup time must be before the stall closes.';
    END IF;

    -- Anti-hoarding: at most 3 active orders per customer.
    SELECT COUNT(*) INTO v_active_orders
      FROM orders
     WHERE user_id = p_user_id
       AND order_status IN ('Pending', 'Preparing', 'Ready');
    IF v_active_orders >= 3 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You already have 3 active orders. Please wait for one to finish.';
    END IF;

    -- No-show penalty: 3+ unclaimed cash orders in 30 days -> GCash only.
    IF p_method = 'cash' AND fn_unclaimed_cash_count(p_user_id) >= 3 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cash ordering suspended: 3 unclaimed orders in 30 days. Please pay via GCash.';
    END IF;

    -- Lock 3 (menu_items, exclusive): lock this stall's items in the cart AND
    -- validate them in the SAME locking read. A locking read always sees the
    -- latest committed stock; a plain SELECT could see an older snapshot.
    SELECT COUNT(*),
           COALESCE(SUM(m.stock_qty < c.quantity OR m.is_available = 0), 0),
           COALESCE(SUM(c.quantity * m.price), 0)
      INTO v_lines, v_short, v_total
      FROM cart_items c
      JOIN menu_items m ON m.item_id = c.item_id
     WHERE c.user_id   = p_user_id
       AND m.vendor_id = p_vendor_id
       FOR UPDATE OF m;

    -- Demo hook for the concurrency demonstration only: holds the locks for
    -- a few seconds so a second session can be seen waiting. NULL normally.
    IF @demo_delay_seconds IS NOT NULL AND @demo_delay_seconds > 0 THEN
        DO SLEEP(@demo_delay_seconds);
    END IF;

    IF v_lines = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Your cart has no items from this stall.';
    END IF;
    IF v_short > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sorry, an item in your cart is sold out or unavailable.';
    END IF;

    -- All checks passed: write the order.
    INSERT INTO orders (user_id, vendor_id, total_amount, pickup_time)
    VALUES (p_user_id, p_vendor_id, v_total, p_pickup_time);
    SET p_order_id = LAST_INSERT_ID();

    INSERT INTO order_items (order_id, item_id, quantity, unit_price)
    SELECT p_order_id, c.item_id, c.quantity, m.price
      FROM cart_items c
      JOIN menu_items m ON m.item_id = c.item_id
     WHERE c.user_id = p_user_id AND m.vendor_id = p_vendor_id;

    -- Reserve the stock.
    UPDATE menu_items m
      JOIN cart_items c ON c.item_id = m.item_id
       SET m.stock_qty = m.stock_qty - c.quantity
     WHERE c.user_id = p_user_id AND m.vendor_id = p_vendor_id;

    -- Payment record: Pending for both methods (GCash is confirmed by the
    -- vendor; cash is collected at pickup).
    INSERT INTO payments (order_id, method, amount)
    VALUES (p_order_id, p_method, v_total);

    DELETE c FROM cart_items c
      JOIN menu_items m ON m.item_id = c.item_id
     WHERE c.user_id = p_user_id AND m.vendor_id = p_vendor_id;

    COMMIT;
END //

-- 4.7 Customer submits the GCash reference number after sending the money.
CREATE PROCEDURE sp_submit_gcash(
    IN p_order_id      INT,
    IN p_user_id       INT,
    IN p_ref_no        VARCHAR(20),
    IN p_payer_mobile  VARCHAR(11),
    IN p_receipt_path  VARCHAR(255))
BEGIN
    DECLARE v_owner      INT;
    DECLARE v_status     VARCHAR(10);
    DECLARE v_method     VARCHAR(5);
    DECLARE v_pay_status VARCHAR(10);
    DECLARE v_ref        CHAR(13);

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This GCash reference number has already been used.';
    END;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SET @app_user_id = p_user_id;
    IF p_ref_no IS NULL OR p_ref_no NOT REGEXP '^[0-9]{13}$' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A GCash reference number has exactly 13 digits.';
    END IF;
    IF p_payer_mobile IS NULL OR p_payer_mobile NOT REGEXP '^09[0-9]{9}$' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Enter the 11-digit GCash mobile number you paid from.';
    END IF;

    START TRANSACTION;
    SELECT o.user_id, o.order_status, p.method, p.payment_status, p.gcash_ref_no
      INTO v_owner, v_status, v_method, v_pay_status, v_ref
      FROM orders o
      JOIN payments p ON p.order_id = o.order_id
     WHERE o.order_id = p_order_id
       FOR UPDATE OF o, p;

    IF v_owner IS NULL OR v_owner <> p_user_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order not found.';
    END IF;
    IF v_method <> 'gcash' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This order is set to cash payment.';
    END IF;
    IF v_status <> 'Pending' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This order is no longer waiting for payment.';
    END IF;
    IF v_ref IS NOT NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A reference number was already submitted for this order.';
    END IF;

    UPDATE payments
       SET gcash_ref_no = p_ref_no,
           payer_mobile = p_payer_mobile,
           receipt_path = p_receipt_path
     WHERE order_id = p_order_id;
    COMMIT;
END //

-- 4.8 Vendor confirms the GCash payment after checking the GCash app.
--     Races with the 15-minute auto-cancel: both lock the order row first,
--     so whichever runs first wins and the other sees the new status.
CREATE PROCEDURE sp_confirm_gcash(IN p_order_id INT, IN p_vendor_user_id INT)
BEGIN
    DECLARE v_vendor     INT;
    DECLARE v_status     VARCHAR(10);
    DECLARE v_method     VARCHAR(5);
    DECLARE v_pay_status VARCHAR(10);
    DECLARE v_ref        CHAR(13);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SET @app_user_id = p_vendor_user_id;
    START TRANSACTION;

    SELECT o.vendor_id, o.order_status, p.method, p.payment_status, p.gcash_ref_no
      INTO v_vendor, v_status, v_method, v_pay_status, v_ref
      FROM orders o
      JOIN payments p ON p.order_id = o.order_id
     WHERE o.order_id = p_order_id
       FOR UPDATE OF o, p;

    IF v_vendor IS NULL OR fn_can_manage_stall(p_vendor_user_id, v_vendor) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order not found for your stall.';
    END IF;
    IF v_method <> 'gcash' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This is a cash order.';
    END IF;
    IF v_status = 'Cancelled' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Order was already cancelled. If money was received, refund the customer.';
    END IF;
    IF v_status <> 'Pending' OR v_pay_status <> 'Pending' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This payment was already processed.';
    END IF;
    IF v_ref IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The customer has not submitted a GCash reference number yet.';
    END IF;

    UPDATE payments
       SET payment_status = 'Paid',
           paid_at        = NOW(),
           verified_by    = p_vendor_user_id
     WHERE order_id = p_order_id;
    COMMIT;
END //

-- 4.9 Vendor moves an order forward: Preparing, Ready, Completed, Unclaimed.
--     The life-cycle rules themselves live in trigger trg_orders_bu.
CREATE PROCEDURE sp_update_order_status(
    IN p_order_id    INT,
    IN p_actor_id    INT,
    IN p_new_status  VARCHAR(10))
BEGIN
    DECLARE v_vendor INT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_new_status NOT IN ('Preparing', 'Ready', 'Completed', 'Unclaimed') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Use sp_cancel_order to cancel an order.';
    END IF;

    SET @app_user_id = p_actor_id;
    START TRANSACTION;
    SELECT vendor_id INTO v_vendor FROM orders WHERE order_id = p_order_id FOR UPDATE;
    IF v_vendor IS NULL OR fn_can_manage_stall(p_actor_id, v_vendor) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order not found for your stall.';
    END IF;

    UPDATE orders SET order_status = p_new_status WHERE order_id = p_order_id;
    COMMIT;
END //

-- 4.10 Vendor collects cash at pickup and completes the order.
CREATE PROCEDURE sp_collect_cash(
    IN  p_order_id         INT,
    IN  p_vendor_user_id   INT,
    IN  p_amount_tendered  DECIMAL(10,2),
    OUT p_change           DECIMAL(10,2))
BEGIN
    DECLARE v_vendor  INT;
    DECLARE v_status  VARCHAR(10);
    DECLARE v_method  VARCHAR(5);
    DECLARE v_amount  DECIMAL(10,2);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SET @app_user_id = p_vendor_user_id;
    START TRANSACTION;

    SELECT o.vendor_id, o.order_status, p.method, p.amount
      INTO v_vendor, v_status, v_method, v_amount
      FROM orders o
      JOIN payments p ON p.order_id = o.order_id
     WHERE o.order_id = p_order_id
       FOR UPDATE OF o, p;

    IF v_vendor IS NULL OR fn_can_manage_stall(p_vendor_user_id, v_vendor) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order not found for your stall.';
    END IF;
    IF v_method <> 'cash' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This order was paid via GCash.';
    END IF;
    IF v_status <> 'Ready' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cash is collected only when the order is Ready for pickup.';
    END IF;
    IF p_amount_tendered IS NULL OR p_amount_tendered < v_amount THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Amount tendered is less than the order total.';
    END IF;

    UPDATE payments
       SET payment_status  = 'Paid',
           amount_tendered = p_amount_tendered,
           verified_by     = p_vendor_user_id,
           paid_at         = NOW()
     WHERE order_id = p_order_id;

    UPDATE orders SET order_status = 'Completed' WHERE order_id = p_order_id;

    SET p_change = p_amount_tendered - v_amount;
    COMMIT;
END //

-- 4.11 Cancel a Pending order. Actor = customer (own order), vendor (own
--      stall), admin, or NULL for the system (15-minute GCash timeout).
--      Returns reserved stock; a paid GCash order is marked Refunded.
CREATE PROCEDURE sp_cancel_order(
    IN p_order_id  INT,
    IN p_actor_id  INT,
    IN p_reason    VARCHAR(255))
BEGIN
    DECLARE v_customer   INT;
    DECLARE v_vendor     INT;
    DECLARE v_status     VARCHAR(10);
    DECLARE v_method     VARCHAR(5);
    DECLARE v_pay_status VARCHAR(10);
    DECLARE v_role       VARCHAR(10);
    DECLARE v_by         VARCHAR(10);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SET @app_user_id = p_actor_id;
    START TRANSACTION;

    -- Lock order + payment first (lock order rule: orders -> payments -> menu_items)
    SELECT o.user_id, o.vendor_id, o.order_status, p.method, p.payment_status
      INTO v_customer, v_vendor, v_status, v_method, v_pay_status
      FROM orders o
      JOIN payments p ON p.order_id = o.order_id
     WHERE o.order_id = p_order_id
       FOR UPDATE OF o, p;

    IF v_customer IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order not found.';
    END IF;

    IF p_actor_id IS NULL THEN
        -- System timeout: only unpaid GCash orders
        IF v_method <> 'gcash' OR v_pay_status <> 'Pending' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Auto-cancel skipped: order is not an unpaid GCash order.';
        END IF;
        SET v_by = 'system';
    ELSE
        SELECT role INTO v_role FROM users WHERE user_id = p_actor_id;
        IF v_role = 'customer' AND v_customer = p_actor_id THEN
            SET v_by = 'customer';
        ELSEIF v_role IN ('vendor', 'admin') AND fn_can_manage_stall(p_actor_id, v_vendor) = 1 THEN
            SET v_by = v_role;
        ELSE
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You are not allowed to cancel this order.';
        END IF;
    END IF;

    IF v_status <> 'Pending' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Only Pending orders can be cancelled (preparation has already started).';
    END IF;

    -- Return the reserved servings
    UPDATE menu_items m
      JOIN order_items oi ON oi.item_id = m.item_id
       SET m.stock_qty = m.stock_qty + oi.quantity
     WHERE oi.order_id = p_order_id;

    -- Paid GCash -> Refunded (money returned by the vendor outside the system)
    UPDATE payments
       SET payment_status = IF(payment_status = 'Paid', 'Refunded', 'Voided'),
           refunded_at    = IF(payment_status = 'Paid', NOW(), NULL)
     WHERE order_id = p_order_id;

    UPDATE orders
       SET order_status  = 'Cancelled',
           cancelled_by  = v_by,
           cancel_reason = COALESCE(NULLIF(TRIM(p_reason), ''), 'No reason given')
     WHERE order_id = p_order_id;

    COMMIT;
END //

-- 4.12 Vendor adds servings during the day (e.g. a second batch was cooked).
CREATE PROCEDURE sp_restock_item(IN p_item_id INT, IN p_actor_id INT, IN p_add_qty INT)
BEGIN
    DECLARE v_vendor INT;
    SELECT vendor_id INTO v_vendor FROM menu_items WHERE item_id = p_item_id;
    IF v_vendor IS NULL OR fn_can_manage_stall(p_actor_id, v_vendor) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Menu item not found for your stall.';
    END IF;
    IF p_add_qty IS NULL OR p_add_qty < 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Restock quantity must be at least 1.';
    END IF;
    SET @app_user_id = p_actor_id;
    UPDATE menu_items SET stock_qty = stock_qty + p_add_qty WHERE item_id = p_item_id;
END //

-- 4.13 Vendor edits price and/or availability (both audited by trigger).
CREATE PROCEDURE sp_update_menu_item(
    IN p_item_id       INT,
    IN p_actor_id      INT,
    IN p_new_price     DECIMAL(8,2),   -- NULL = keep
    IN p_is_available  TINYINT)        -- NULL = keep
BEGIN
    DECLARE v_vendor INT;
    DECLARE EXIT HANDLER FOR 3819
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Price must be greater than zero.';

    SELECT vendor_id INTO v_vendor FROM menu_items WHERE item_id = p_item_id;
    IF v_vendor IS NULL OR fn_can_manage_stall(p_actor_id, v_vendor) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Menu item not found for your stall.';
    END IF;
    SET @app_user_id = p_actor_id;
    UPDATE menu_items
       SET price        = COALESCE(p_new_price, price),
           is_available = COALESCE(p_is_available, is_available)
     WHERE item_id = p_item_id;
END //

-- 4.14 Open or close a stall. Needs an EXCLUSIVE lock on the vendor row,
--      so it waits for checkouts holding a SHARED lock on it to finish.
CREATE PROCEDURE sp_set_stall_open(IN p_vendor_id INT, IN p_actor_id INT, IN p_is_open TINYINT)
BEGIN
    IF fn_can_manage_stall(p_actor_id, p_vendor_id) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You cannot manage this stall.';
    END IF;
    SET @app_user_id = p_actor_id;
    UPDATE vendors SET is_open = IF(p_is_open = 1, 1, 0) WHERE vendor_id = p_vendor_id;
END //

-- 4.15 Admin lifts a customer's cash-ordering penalty.
CREATE PROCEDURE sp_lift_penalty(IN p_customer_id INT, IN p_admin_id INT)
BEGIN
    IF (SELECT role FROM users WHERE user_id = p_admin_id AND is_active = 1) <> 'admin'
       OR (SELECT role FROM users WHERE user_id = p_admin_id AND is_active = 1) IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only administrators can lift penalties.';
    END IF;
    SET @app_user_id = p_admin_id;
    UPDATE users SET penalty_waived_at = NOW()
     WHERE user_id = p_customer_id AND role = 'customer';
    IF ROW_COUNT() = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer not found.';
    END IF;
END //

-- 4.16 MAINTENANCE (called by event): cancel GCash orders not paid within 15 minutes.
--      Each order is cancelled in its own transaction through sp_cancel_order.
--      If the vendor confirmed payment at the same moment, sp_cancel_order sees
--      the order is paid and raises an error; it is skipped, not cancelled.
CREATE PROCEDURE sp_auto_cancel_unpaid(OUT p_cancelled INT)
BEGIN
    DECLARE v_id      INT;
    DECLARE v_last_id INT DEFAULT 0;
    DECLARE v_failed  TINYINT;

    SET p_cancelled = 0;
    REPEAT
        SET v_id = NULL;
        SELECT MIN(o.order_id) INTO v_id
          FROM orders o
          JOIN payments p ON p.order_id = o.order_id
         WHERE o.order_status   = 'Pending'
           AND p.method         = 'gcash'
           AND p.payment_status = 'Pending'
           AND o.created_at     < NOW() - INTERVAL 15 MINUTE
           AND o.order_id       > v_last_id;

        IF v_id IS NOT NULL THEN
            SET v_failed = 0;
            BEGIN
                DECLARE CONTINUE HANDLER FOR SQLEXCEPTION SET v_failed = 1;
                CALL sp_cancel_order(v_id, NULL,
                     'Auto-cancelled: GCash payment not confirmed within 15 minutes');
            END;
            IF v_failed = 0 THEN
                SET p_cancelled = p_cancelled + 1;
            END IF;
            SET v_last_id = v_id;
        END IF;
    UNTIL v_id IS NULL END REPEAT;
    SET @app_user_id = NULL;
END //

-- 4.17 MAINTENANCE (called by event at 05:00): reset today's servings and
--      clear carts left over from previous days.
CREATE PROCEDURE sp_daily_stock_reset(OUT p_items_reset INT)
BEGIN
    SET @app_user_id = NULL;
    UPDATE menu_items SET stock_qty = daily_servings;
    SET p_items_reset = ROW_COUNT();
    DELETE FROM cart_items WHERE added_at < CURDATE();
END //

DELIMITER ;


-- ---------------------------------------------------------------------
-- 5. VIEWS
-- ---------------------------------------------------------------------

-- 5.1 SECURITY: user profile without the password hash
CREATE VIEW vw_user_profile AS
SELECT u.user_id,
       u.student_no,
       u.full_name,
       u.email,
       u.mobile_no,
       u.role,
       u.is_active,
       u.created_at,
       fn_unclaimed_cash_count(u.user_id)      AS unclaimed_cash_30d,
       (fn_unclaimed_cash_count(u.user_id) < 3) AS cash_allowed
  FROM users u;

-- 5.2 SECURITY: public menu (no daily_servings, no owner data)
CREATE VIEW vw_public_menu AS
SELECT m.item_id,
       v.vendor_id,
       v.stall_name,
       v.location,
       c.category_name,
       m.item_name,
       m.description,
       m.price,
       m.stock_qty AS servings_left,
       m.image_path,
       (m.is_available = 1 AND m.stock_qty > 0 AND v.is_open = 1
        AND CURTIME() BETWEEN v.opens_at AND v.closes_at) AS is_orderable
  FROM menu_items m
  JOIN vendors    v ON v.vendor_id   = m.vendor_id
  JOIN categories c ON c.category_id = m.category_id;

-- 5.3 Customer cart page
CREATE VIEW vw_customer_cart AS
SELECT c.user_id,
       v.vendor_id,
       v.stall_name,
       m.item_id,
       m.item_name,
       m.price,
       c.quantity,
       c.quantity * m.price                                  AS line_total,
       (m.is_available = 1 AND m.stock_qty >= c.quantity)    AS in_stock
  FROM cart_items c
  JOIN menu_items m ON m.item_id   = c.item_id
  JOIN vendors    v ON v.vendor_id = m.vendor_id;

-- 5.4 Customer order history
CREATE VIEW vw_customer_orders AS
SELECT o.order_id,
       o.user_id,
       v.stall_name,
       v.gcash_number  AS stall_gcash_number,
       v.gcash_name    AS stall_gcash_name,
       o.order_status,
       o.total_amount,
       o.pickup_time,
       o.created_at,
       p.method,
       p.payment_status,
       p.gcash_ref_no,
       o.cancelled_by,
       o.cancel_reason
  FROM orders   o
  JOIN vendors  v ON v.vendor_id = o.vendor_id
  JOIN payments p ON p.order_id  = o.order_id;

-- 5.5 Order receipt: one row per item (INNER JOIN across five tables)
CREATE VIEW vw_order_receipt AS
SELECT o.order_id,
       o.created_at       AS ordered_at,
       o.pickup_time,
       u.full_name        AS customer,
       u.student_no,
       v.stall_name,
       v.location,
       m.item_name,
       oi.quantity,
       oi.unit_price,
       oi.line_total,
       o.total_amount,
       o.order_status,
       p.method,
       p.payment_status,
       p.gcash_ref_no,
       p.amount_tendered,
       p.change_given
  FROM orders      o
  JOIN users       u  ON u.user_id   = o.user_id
  JOIN vendors     v  ON v.vendor_id = o.vendor_id
  JOIN order_items oi ON oi.order_id = o.order_id
  JOIN menu_items  m  ON m.item_id   = oi.item_id
  JOIN payments    p  ON p.order_id  = o.order_id;

-- 5.6 Vendor order queue (refreshed by the web page every few seconds)
CREATE VIEW vw_vendor_order_queue AS
SELECT o.vendor_id,
       o.order_id,
       u.full_name AS customer,
       (SELECT GROUP_CONCAT(CONCAT(oi.quantity, 'x ', m.item_name) ORDER BY m.item_name SEPARATOR ', ')
          FROM order_items oi JOIN menu_items m ON m.item_id = oi.item_id
         WHERE oi.order_id = o.order_id)               AS items,
       o.total_amount,
       o.order_status,
       o.pickup_time,
       p.method,
       p.payment_status,
       p.gcash_ref_no,
       p.payer_mobile,
       p.receipt_path,
       o.created_at,
       TIMESTAMPDIFF(MINUTE, o.created_at, NOW())    AS minutes_since_order
  FROM orders   o
  JOIN users    u ON u.user_id  = o.user_id
  JOIN payments p ON p.order_id = o.order_id
 WHERE o.order_status IN ('Pending', 'Preparing', 'Ready');

-- 5.7 Audit trail with names (LEFT JOIN: system actions have no user)
CREATE VIEW vw_audit_trail AS
SELECT a.log_id,
       a.changed_at,
       a.table_name,
       a.record_id,
       a.action,
       a.old_value,
       a.new_value,
       COALESCE(u.full_name, 'SYSTEM') AS changed_by_name,
       u.role                         AS changed_by_role
  FROM audit_log a
  LEFT JOIN users u ON u.user_id = a.changed_by;

-- 5.8 REPORT: best sellers per stall (LEFT JOIN keeps items never sold)
CREATE VIEW vw_report_best_sellers AS
SELECT v.vendor_id,
       v.stall_name,
       m.item_id,
       m.item_name,
       COALESCE(SUM(s.quantity), 0)   AS servings_sold,
       COALESCE(SUM(s.line_total), 0) AS revenue,
       RANK() OVER (PARTITION BY v.vendor_id
                    ORDER BY COALESCE(SUM(s.quantity), 0) DESC) AS rank_in_stall
  FROM menu_items m
  JOIN vendors v ON v.vendor_id = m.vendor_id
  LEFT JOIN (SELECT oi.item_id, oi.quantity, oi.line_total
               FROM order_items oi
               JOIN orders o ON o.order_id = oi.order_id
              WHERE o.order_status = 'Completed') s ON s.item_id = m.item_id
 GROUP BY v.vendor_id, v.stall_name, m.item_id, m.item_name;

-- 5.9 REPORT: peak ordering hours (completed orders)
CREATE VIEW vw_report_peak_hours AS
SELECT HOUR(o.created_at)                                        AS hour_of_day,
       COUNT(*)                                                  AS total_orders,
       ROUND(COUNT(*) / COUNT(DISTINCT DATE(o.created_at)), 1)   AS avg_orders_per_day,
       SUM(o.total_amount)                                       AS revenue
  FROM orders o
 WHERE o.order_status = 'Completed'
 GROUP BY HOUR(o.created_at);

-- 5.10 REPORT: daily revenue per stall, split by payment method
CREATE VIEW vw_report_stall_revenue AS
SELECT DATE(p.paid_at)                                              AS sales_date,
       v.vendor_id,
       v.stall_name,
       COUNT(*)                                                     AS completed_orders,
       SUM(CASE WHEN p.method = 'gcash' THEN p.amount ELSE 0 END)   AS gcash_sales,
       SUM(CASE WHEN p.method = 'cash'  THEN p.amount ELSE 0 END)   AS cash_sales,
       SUM(p.amount)                                                AS total_sales
  FROM payments p
  JOIN orders   o ON o.order_id  = p.order_id
  JOIN vendors  v ON v.vendor_id = o.vendor_id
 WHERE o.order_status   = 'Completed'
   AND p.payment_status = 'Paid'
 GROUP BY DATE(p.paid_at), v.vendor_id, v.stall_name;

-- 5.11 REPORT: no-show rate per stall (LEFT JOIN keeps stalls with no orders)
CREATE VIEW vw_report_no_show_rate AS
SELECT v.vendor_id,
       v.stall_name,
       COUNT(o.order_id)                                                  AS orders_due_for_pickup,
       COALESCE(SUM(o.order_status = 'Unclaimed'), 0)                     AS unclaimed_orders,
       ROUND(100 * SUM(o.order_status = 'Unclaimed') / NULLIF(COUNT(o.order_id), 0), 2)
                                                                          AS no_show_rate_pct,
       COALESCE(SUM(CASE WHEN o.order_status = 'Unclaimed' AND p.method = 'cash'
                         THEN o.total_amount END), 0)                     AS unpaid_food_value
  FROM vendors v
  LEFT JOIN orders   o ON o.vendor_id = v.vendor_id
                      AND o.order_status IN ('Completed', 'Unclaimed')
  LEFT JOIN payments p ON p.order_id  = o.order_id
 GROUP BY v.vendor_id, v.stall_name;


-- 5.12 Stall directory for the web pages: hours, open state and the GCash
--      account customers pay to (no owner data)
CREATE VIEW vw_stalls AS
SELECT v.vendor_id,
       v.stall_name,
       v.location,
       v.gcash_number,
       v.gcash_name,
       v.opens_at,
       v.closes_at,
       v.is_open,
       (v.is_open = 1 AND CURTIME() BETWEEN v.opens_at AND v.closes_at) AS is_open_now,
       (SELECT COUNT(*) FROM menu_items m
         WHERE m.vendor_id = v.vendor_id AND m.is_available = 1)       AS items_on_menu
  FROM vendors v;

-- 5.13 Vendor menu management: includes daily servings and hidden items,
--      which the public menu does not show
CREATE VIEW vw_vendor_menu AS
SELECT m.item_id,
       m.vendor_id,
       c.category_name,
       m.item_name,
       m.description,
       m.price,
       m.daily_servings,
       m.stock_qty,
       m.is_available,
       m.image_path
  FROM menu_items m
  JOIN categories c ON c.category_id = m.category_id;


-- ---------------------------------------------------------------------
-- 6. SCHEDULED EVENTS  (event_scheduler must be ON; it is by default in 8.0)
-- ---------------------------------------------------------------------
CREATE EVENT ev_auto_cancel_unpaid_gcash
    ON SCHEDULE EVERY 1 MINUTE
    STARTS CURRENT_TIMESTAMP
    ON COMPLETION PRESERVE
    ENABLE
    COMMENT 'Cancels GCash orders not confirmed within 15 minutes and returns their stock'
    DO CALL sp_auto_cancel_unpaid(@auto_cancelled);

CREATE EVENT ev_daily_stock_reset
    ON SCHEDULE EVERY 1 DAY
    STARTS TIMESTAMP(CURDATE() + INTERVAL 1 DAY, '05:00:00')
    ON COMPLETION PRESERVE
    ENABLE
    COMMENT 'Resets servings left to each item''s daily servings at 5:00 AM'
    DO CALL sp_daily_stock_reset(@items_reset);


-- ---------------------------------------------------------------------
-- 7. DATABASE ACCOUNTS (least privilege)
--    These demo passwords are public (the file is on GitHub). scripts/setup.ps1
--    and scripts/setup.sh replace all four with random ones; if you load this
--    file by hand, change them with ALTER USER before using the site.
-- ---------------------------------------------------------------------
DROP USER IF EXISTS 'app_web'@'localhost', 'app_report'@'localhost',
                    'dba_admin'@'localhost', 'dba_backup'@'localhost';

-- 7.1 app_web: the PHP backend. No direct table access at all:
--     it may only CALL the API procedures and SELECT from views.
CREATE USER 'app_web'@'localhost' IDENTIFIED BY 'Web#CampusFood2026';
GRANT EXECUTE ON PROCEDURE campus_food.sp_register_user       TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_get_login           TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_change_password     TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_add_to_cart         TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_remove_from_cart    TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_checkout            TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_submit_gcash        TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_confirm_gcash       TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_update_order_status TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_collect_cash        TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_cancel_order        TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_restock_item        TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_update_menu_item    TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_set_stall_open      TO 'app_web'@'localhost';
GRANT EXECUTE ON PROCEDURE campus_food.sp_lift_penalty        TO 'app_web'@'localhost';
GRANT SELECT ON campus_food.vw_user_profile        TO 'app_web'@'localhost';
GRANT SELECT ON campus_food.vw_public_menu         TO 'app_web'@'localhost';
GRANT SELECT ON campus_food.vw_customer_cart       TO 'app_web'@'localhost';
GRANT SELECT ON campus_food.vw_customer_orders     TO 'app_web'@'localhost';
GRANT SELECT ON campus_food.vw_order_receipt       TO 'app_web'@'localhost';
GRANT SELECT ON campus_food.vw_vendor_order_queue  TO 'app_web'@'localhost';
GRANT SELECT ON campus_food.vw_audit_trail         TO 'app_web'@'localhost';
GRANT SELECT ON campus_food.vw_report_best_sellers TO 'app_web'@'localhost';
GRANT SELECT ON campus_food.vw_report_peak_hours   TO 'app_web'@'localhost';
GRANT SELECT ON campus_food.vw_report_stall_revenue TO 'app_web'@'localhost';
GRANT SELECT ON campus_food.vw_report_no_show_rate TO 'app_web'@'localhost';
GRANT SELECT ON campus_food.vw_stalls              TO 'app_web'@'localhost';
GRANT SELECT ON campus_food.vw_vendor_menu         TO 'app_web'@'localhost';

-- 7.2 app_report: read-only access to the report views (e.g. for the
--     cafeteria office's spreadsheet). Cannot see customers or orders.
CREATE USER 'app_report'@'localhost' IDENTIFIED BY 'Report#CampusFood2026';
GRANT SELECT ON campus_food.vw_report_best_sellers  TO 'app_report'@'localhost';
GRANT SELECT ON campus_food.vw_report_peak_hours    TO 'app_report'@'localhost';
GRANT SELECT ON campus_food.vw_report_stall_revenue TO 'app_report'@'localhost';
GRANT SELECT ON campus_food.vw_report_no_show_rate  TO 'app_report'@'localhost';

-- 7.3 dba_admin: the database administrator for this schema, including
--     bulk import/export (FILE is a global privilege).
CREATE USER 'dba_admin'@'localhost' IDENTIFIED BY 'Dba#CampusFood2026';
GRANT ALL PRIVILEGES ON campus_food.* TO 'dba_admin'@'localhost';
GRANT FILE ON *.* TO 'dba_admin'@'localhost';

-- 7.4 dba_backup: only what mysqldump needs (tables, views, triggers,
--     routines and events), nothing that changes data.
CREATE USER 'dba_backup'@'localhost' IDENTIFIED BY 'Backup#CampusFood2026';
GRANT SELECT, SHOW VIEW, TRIGGER, LOCK TABLES, EVENT ON campus_food.* TO 'dba_backup'@'localhost';
GRANT PROCESS, SHOW_ROUTINE ON *.* TO 'dba_backup'@'localhost';


-- ---------------------------------------------------------------------
-- 8. SAMPLE DATA
--    All sample accounts use the test password  Campus@2026
--    (bcrypt hash below, compatible with PHP password_verify()).
-- ---------------------------------------------------------------------
SET @pw = '$2y$10$MJuApSeaqzHcTZ4cAi6FLucGmUYo4wLNkvLIK7.QCnAXUaD0N7rR2';

-- 8.1 Users: 1 admin, 6 vendor owners, 40 customers (37 students, 3 staff)
INSERT INTO users (user_id, student_no, full_name, email, mobile_no, password_hash, role, created_at) VALUES
( 1, NULL,              'Elena Navarro',        'admin.elena@email.com',      '09171000001', @pw, 'admin',    '2026-08-01 08:00:00'),
( 2, NULL,              'Benjamin Cruz',        'ben.cruz@email.com',         '09171000002', @pw, 'vendor',   '2026-08-01 08:10:00'),
( 3, NULL,              'Nena Villanueva',      'nena.villanueva@email.com',  '09171000003', @pw, 'vendor',   '2026-08-01 08:20:00'),
( 4, NULL,              'Antonio Ramos',        'tonyo.ramos@email.com',      '09171000004', @pw, 'vendor',   '2026-08-01 08:30:00'),
( 5, NULL,              'Carla Mendoza',        'carla.mendoza@email.com',    '09171000005', @pw, 'vendor',   '2026-08-01 08:40:00'),
( 6, NULL,              'Rosario Bautista',     'rosario.bautista@email.com', '09171000006', @pw, 'vendor',   '2026-08-01 08:50:00'),
( 7, NULL,              'Marco Garcia',         'marco.garcia@email.com',     '09171000007', @pw, 'vendor',   '2026-08-01 09:00:00'),
( 8, '2023-00108-MN-0', 'Ana Reyes',            'ana.reyes@email.com',        '09181000008', @pw, 'customer', '2026-08-15 10:00:00'),
( 9, '2023-00109-MN-0', 'Ben Santos',           'ben.santos@email.com',       '09181000009', @pw, 'customer', '2026-08-15 10:05:00'),
(10, '2022-00110-MN-0', 'Juan Dela Cruz',       'juan.delacruz@email.com',    '09181000010', @pw, 'customer', '2026-08-15 10:10:00'),
(11, '2024-00111-MN-0', 'Maria Clara Gomez',    'maria.gomez@email.com',      '09181000011', @pw, 'customer', '2026-08-16 09:00:00'),
(12, '2022-00112-MN-0', 'Paolo Aquino',         'paolo.aquino@email.com',     '09181000012', @pw, 'customer', '2026-08-16 09:10:00'),
(13, '2021-00113-MN-0', 'Kristine Lim',         'kristine.lim@email.com',     '09181000013', @pw, 'customer', '2026-08-16 09:20:00'),
(14, '2023-00114-MN-0', 'Mark Anthony Torres',  'mark.torres@email.com',      '09181000014', @pw, 'customer', '2026-08-17 11:00:00'),
(15, '2024-00115-MN-0', 'Angelica Flores',      'angelica.flores@email.com',  '09181000015', @pw, 'customer', '2026-08-17 11:10:00'),
(16, '2023-00116-MN-0', 'John Paul Castillo',   'jp.castillo@email.com',      '09181000016', @pw, 'customer', '2026-08-17 11:20:00'),
(17, '2022-00117-MN-0', 'Bea Manalo',           'bea.manalo@email.com',       '09181000017', @pw, 'customer', '2026-08-18 13:00:00'),
(18, '2024-00118-MN-0', 'Carlo Dizon',          'carlo.dizon@email.com',      '09181000018', @pw, 'customer', '2026-08-18 13:10:00'),
(19, '2023-00119-MN-0', 'Danica Rivera',        'danica.rivera@email.com',    '09181000019', @pw, 'customer', '2026-08-18 13:20:00'),
(20, '2025-00120-MN-0', 'Enzo Salazar',         'enzo.salazar@email.com',     '09181000020', @pw, 'customer', '2026-08-19 08:00:00'),
(21, '2022-00121-MN-0', 'Faith Morales',        'faith.morales@email.com',    '09181000021', @pw, 'customer', '2026-08-19 08:10:00'),
(22, '2023-00122-MN-0', 'Gabriel Pascual',      'gab.pascual@email.com',      '09181000022', @pw, 'customer', '2026-08-19 08:20:00'),
(23, '2024-00123-MN-0', 'Hannah Ocampo',        'hannah.ocampo@email.com',    '09181000023', @pw, 'customer', '2026-08-20 14:00:00'),
(24, '2025-00124-MN-0', 'Ivan Domingo',         'ivan.domingo@email.com',     '09181000024', @pw, 'customer', '2026-08-20 14:10:00'),
(25, '2022-00125-MN-0', 'Jasmine Aguilar',      'jasmine.aguilar@email.com',  '09181000025', @pw, 'customer', '2026-08-20 14:20:00'),
(26, '2023-00126-MN-0', 'Kevin Navarro',        'kevin.navarro@email.com',    '09181000026', @pw, 'customer', '2026-08-21 09:00:00'),
(27, '2024-00127-MN-0', 'Lara Fernandez',       'lara.fernandez@email.com',   '09181000027', @pw, 'customer', '2026-08-21 09:10:00'),
(28, '2025-00128-MN-0', 'Miguel Valdez',        'miguel.valdez@email.com',    '09181000028', @pw, 'customer', '2026-08-21 09:20:00'),
(29, '2023-00129-MN-0', 'Nicole Soriano',       'nicole.soriano@email.com',   '09181000029', @pw, 'customer', '2026-08-22 10:00:00'),
(30, '2022-00130-MN-0', 'Oscar Javier',         'oscar.javier@email.com',     '09181000030', @pw, 'customer', '2026-08-22 10:10:00'),
(31, '2024-00131-MN-0', 'Patricia Gutierrez',   'pat.gutierrez@email.com',    '09181000031', @pw, 'customer', '2026-08-22 10:20:00'),
(32, '2025-00132-MN-0', 'Rafael Medina',        'rafael.medina@email.com',    '09181000032', @pw, 'customer', '2026-08-23 15:00:00'),
(33, '2023-00133-MN-0', 'Samantha Cortez',      'sam.cortez@email.com',       '09181000033', @pw, 'customer', '2026-08-23 15:10:00'),
(34, '2024-00134-MN-0', 'Tristan Velasco',      'tristan.velasco@email.com',  '09181000034', @pw, 'customer', '2026-08-23 15:20:00'),
(35, '2022-00135-MN-0', 'Ursula Ignacio',       'ursula.ignacio@email.com',   '09181000035', @pw, 'customer', '2026-08-24 08:00:00'),
(36, '2025-00136-MN-0', 'Vince Robles',         'vince.robles@email.com',     '09181000036', @pw, 'customer', '2026-08-24 08:10:00'),
(37, '2023-00137-MN-0', 'Wendy Tolentino',      'wendy.tolentino@email.com',  '09181000037', @pw, 'customer', '2026-08-24 08:20:00'),
(38, '2024-00138-MN-0', 'Xavier Panganiban',    'xavier.panganiban@email.com','09181000038', @pw, 'customer', '2026-08-25 12:00:00'),
(39, '2022-00139-MN-0', 'Yasmin Bernardo',      'yasmin.bernardo@email.com',  '09181000039', @pw, 'customer', '2026-08-25 12:10:00'),
(40, '2025-00140-MN-0', 'Zandro Mallari',       'zandro.mallari@email.com',   '09181000040', @pw, 'customer', '2026-08-25 12:20:00'),
(41, '2023-00141-MN-0', 'Camille Estrada',      'camille.estrada@email.com',  '09181000041', @pw, 'customer', '2026-08-26 09:00:00'),
(42, '2024-00142-MN-0', 'Dominic Lazaro',       'dominic.lazaro@email.com',   '09181000042', @pw, 'customer', '2026-08-26 09:10:00'),
(43, '2022-00143-MN-0', 'Erika Santiago',       'erika.santiago@email.com',   '09181000043', @pw, 'customer', '2026-08-26 09:20:00'),
(44, NULL,              'Ramon Villareal',      'ramon.villareal@email.com',  '09181000044', @pw, 'customer', '2026-08-27 07:30:00'),
(45, NULL,              'Liza Concepcion',      'liza.concepcion@email.com',  '09181000045', @pw, 'customer', '2026-08-27 07:40:00'),
(46, NULL,              'Arnel Padilla',        'arnel.padilla@email.com',    NULL,          @pw, 'customer', '2026-08-27 07:50:00'),
(47, '2025-00147-MN-0', 'Joy Macaraeg',         'joy.macaraeg@email.com',     '09181000047', @pw, 'customer', '2026-08-28 10:00:00');

-- 8.2 Stalls (stall 6 is open 24/7 so demos work at any hour)
INSERT INTO vendors (vendor_id, owner_user_id, stall_name, location, gcash_number, gcash_name, opens_at, closes_at) VALUES
(1, 2, 'Kuya Ben''s Silogan',       'Food Court A, Stall 1',      '09171230001', 'Benjamin C.',  '07:00:00', '19:00:00'),
(2, 3, 'Lola Nena''s Lutong Bahay', 'Food Court A, Stall 2',      '09171230002', 'Nena V.',      '07:00:00', '19:00:00'),
(3, 4, 'Mang Tonyo''s Pancitan',    'Food Court B, Stall 5',      '09171230003', 'Antonio R.',   '09:00:00', '18:00:00'),
(4, 5, 'Sip & Snack Kiosk',         'Library Lobby',              '09171230004', 'Carla M.',     '07:00:00', '20:00:00'),
(5, 6, 'Halo-Halo Corner',          'Food Court B, Stall 8',      '09171230005', 'Rosario B.',   '10:00:00', '18:00:00'),
(6, 7, 'Night Owl 24/7 Kiosk',      'Dormitory Ground Floor',     '09171230006', 'Marco G.',     '00:00:00', '23:59:59');

-- 8.3 Categories
INSERT INTO categories (category_id, category_name) VALUES
(1, 'Silog Meals'), (2, 'Rice Meals'), (3, 'Noodles & Pasta'),
(4, 'Snacks'), (5, 'Drinks'), (6, 'Desserts');

-- 8.4 Menu items (stock starts at the daily servings)
INSERT INTO menu_items (item_id, vendor_id, category_id, item_name, description, price, daily_servings, stock_qty, image_path) VALUES
( 1, 1, 1, 'Tapsilog',                 'Beef tapa, garlic rice and fried egg',          85.00,  40,  40, 'uploads/menu/tapsilog.jpg'),
( 2, 1, 1, 'Longsilog',                'Sweet pork longganisa, garlic rice and egg',    75.00,  40,  40, 'uploads/menu/longsilog.jpg'),
( 3, 1, 1, 'Tocilog',                  'Pork tocino, garlic rice and egg',              75.00,  40,  40, 'uploads/menu/tocilog.jpg'),
( 4, 1, 1, 'Hotsilog',                 'Hotdog, garlic rice and egg',                   60.00,  50,  50, 'uploads/menu/hotsilog.jpg'),
( 5, 1, 1, 'Bangsilog',                'Fried bangus, garlic rice and egg',             90.00,  25,  25, 'uploads/menu/bangsilog.jpg'),
( 6, 1, 2, 'Extra Rice',               'One cup of steamed rice',                       15.00, 100, 100, 'uploads/menu/extra-rice.jpg'),
( 7, 2, 2, 'Chicken Adobo',            'Chicken adobo with rice',                       80.00,  40,  40, 'uploads/menu/adobo.jpg'),
( 8, 2, 2, 'Pork Sinigang',            'Sour tamarind pork soup with rice',             95.00,  30,  30, 'uploads/menu/sinigang.jpg'),
( 9, 2, 2, 'Pinakbet with Rice',       'Mixed vegetables in shrimp paste with rice',    70.00,  25,  25, 'uploads/menu/pinakbet.jpg'),
(10, 2, 2, 'Beef Caldereta',           'Beef stew in tomato sauce with rice',          110.00,  25,  25, 'uploads/menu/caldereta.jpg'),
(11, 2, 2, 'Fried Chicken with Rice',  'One piece fried chicken with rice',             85.00,  40,  40, 'uploads/menu/fried-chicken.jpg'),
(12, 2, 2, 'Ginisang Monggo with Rice','Mung bean stew with rice',                      60.00,  30,  30, 'uploads/menu/monggo.jpg'),
(13, 3, 3, 'Pancit Canton',            'Stir-fried egg noodles with vegetables',        55.00,  40,  40, 'uploads/menu/canton.jpg'),
(14, 3, 3, 'Pancit Bihon',             'Stir-fried rice noodles with vegetables',       50.00,  40,  40, 'uploads/menu/bihon.jpg'),
(15, 3, 3, 'Spaghetti',                'Sweet-style spaghetti with hotdog',             55.00,  40,  40, 'uploads/menu/spaghetti.jpg'),
(16, 3, 3, 'Palabok',                  'Rice noodles with shrimp sauce and egg',        65.00,  30,  30, 'uploads/menu/palabok.jpg'),
(17, 3, 3, 'Lomi',                     'Thick egg noodle soup',                         70.00,  25,  25, 'uploads/menu/lomi.jpg'),
(18, 4, 5, 'Iced Coffee',              'Sweetened iced coffee, 16 oz',                  45.00,  60,  60, 'uploads/menu/iced-coffee.jpg'),
(19, 4, 5, 'Sago''t Gulaman',          'Brown sugar drink with sago and gulaman',       25.00,  80,  80, 'uploads/menu/sago-gulaman.jpg'),
(20, 4, 5, 'Bottled Water',            '500 mL bottled water',                          20.00, 100, 100, 'uploads/menu/water.jpg'),
(21, 4, 4, 'Turon',                    'Banana spring roll with caramel',               20.00,  60,  60, 'uploads/menu/turon.jpg'),
(22, 4, 4, 'Banana Cue',               'Caramelized fried banana on a stick',           20.00,  60,  60, 'uploads/menu/banana-cue.jpg'),
(23, 4, 4, 'Cheese Sticks',            'Fried cheese sticks, 5 pieces',                 30.00,  50,  50, 'uploads/menu/cheese-sticks.jpg'),
(24, 4, 4, 'Fishball (10 pcs)',        'Fishballs with sweet or spicy sauce',           20.00,  80,  80, 'uploads/menu/fishball.jpg'),
(25, 5, 6, 'Halo-Halo Special',        'Shaved ice, ube, leche flan and sweet beans',   85.00,  30,  30, 'uploads/menu/halohalo.jpg'),
(26, 5, 6, 'Mais con Yelo',            'Shaved ice with sweet corn and milk',           50.00,  30,  30, 'uploads/menu/mais-con-yelo.jpg'),
(27, 5, 6, 'Leche Flan',               'Caramel custard slice',                         40.00,  25,  25, 'uploads/menu/leche-flan.jpg'),
(28, 5, 6, 'Buko Pandan',              'Young coconut and pandan jelly dessert',        45.00,  25,  25, 'uploads/menu/buko-pandan.jpg'),
(29, 6, 4, 'Pork Siopao',              'Steamed bun with pork asado filling',           35.00,  30,  30, 'uploads/menu/siopao.jpg'),
(30, 6, 3, 'Instant Noodles Cup',      'Cup noodles with hot water',                    40.00,  40,  40, 'uploads/menu/cup-noodles.jpg'),
(31, 6, 4, 'Ham & Cheese Sandwich',    'Toasted ham and cheese sandwich',               45.00,  25,  25, 'uploads/menu/ham-cheese.jpg'),
(32, 6, 5, 'Canned Coffee',            'Chilled canned coffee',                         45.00,  40,  40, 'uploads/menu/canned-coffee.jpg'),
(33, 6, 4, 'Chocolate Bar',            'Milk chocolate bar',                            30.00,  50,  50, 'uploads/menu/chocolate-bar.jpg');

-- 8.5 Order history (last 45 days) made by two temporary generator
--     procedures, which are dropped afterwards. History orders are all
--     finished (Completed / Cancelled / Unclaimed), so they do not affect
--     today's stock or anyone's active-order count.
DELIMITER //

CREATE PROCEDURE tmp_seed_order(
    IN p_user INT, IN p_vendor INT, IN p_created DATETIME,
    IN p_method VARCHAR(5), IN p_outcome VARCHAR(20))
BEGIN
    DECLARE v_order  INT;
    DECLARE v_lines  INT;
    DECLARE k        INT DEFAULT 0;
    DECLARE v_item   INT;
    DECLARE v_price  DECIMAL(8,2);
    DECLARE v_total  DECIMAL(10,2);
    DECLARE v_pickup DATETIME;
    DECLARE v_owner  INT;
    DECLARE v_pay    VARCHAR(10);

    SET v_pickup = p_created + INTERVAL (15 + FLOOR(RAND() * 30)) MINUTE;
    SELECT owner_user_id INTO v_owner FROM vendors WHERE vendor_id = p_vendor;

    INSERT INTO orders (user_id, vendor_id, order_status, total_amount, pickup_time,
                        cancelled_by, cancel_reason, created_at, updated_at)
    VALUES (p_user, p_vendor,
            CASE p_outcome WHEN 'completed' THEN 'Completed' WHEN 'unclaimed' THEN 'Unclaimed' ELSE 'Cancelled' END,
            0, v_pickup,
            CASE p_outcome WHEN 'cancelled_system' THEN 'system'   WHEN 'cancelled_vendor' THEN 'vendor'
                           WHEN 'cancelled_customer' THEN 'customer' WHEN 'refunded' THEN 'customer' END,
            CASE p_outcome WHEN 'cancelled_system'   THEN 'Auto-cancelled: GCash payment not confirmed within 15 minutes'
                           WHEN 'cancelled_vendor'   THEN 'Item ran out before preparation'
                           WHEN 'cancelled_customer' THEN 'Changed my mind'
                           WHEN 'refunded'           THEN 'Class schedule changed' END,
            p_created,
            CASE p_outcome WHEN 'completed' THEN v_pickup
                           WHEN 'unclaimed' THEN v_pickup + INTERVAL 1 HOUR
                           ELSE p_created + INTERVAL 15 MINUTE END);
    SET v_order = LAST_INSERT_ID();

    SET v_lines = 1 + FLOOR(RAND() * 3);
    WHILE k < v_lines DO
        SELECT item_id, price INTO v_item, v_price
          FROM menu_items WHERE vendor_id = p_vendor ORDER BY RAND() LIMIT 1;
        INSERT INTO order_items (order_id, item_id, quantity, unit_price)
        VALUES (v_order, v_item, 1 + FLOOR(RAND() * 2), v_price)
        ON DUPLICATE KEY UPDATE quantity = LEAST(quantity + 1, 10);
        SET k = k + 1;
    END WHILE;

    SELECT SUM(line_total) INTO v_total FROM order_items WHERE order_id = v_order;
    UPDATE orders SET total_amount = v_total, updated_at = updated_at WHERE order_id = v_order;

    SET v_pay = CASE
                    WHEN p_outcome = 'completed'                        THEN 'Paid'
                    WHEN p_outcome = 'unclaimed' AND p_method = 'gcash' THEN 'Paid'
                    WHEN p_outcome = 'refunded'                         THEN 'Refunded'
                    ELSE 'Voided'
                END;

    INSERT INTO payments (order_id, method, amount, payment_status, gcash_ref_no, payer_mobile,
                          amount_tendered, verified_by, paid_at, refunded_at)
    SELECT v_order, p_method, v_total, v_pay,
           IF(p_method = 'gcash' AND v_pay IN ('Paid','Refunded'), CONCAT('9', LPAD(v_order, 12, '0')), NULL),
           IF(p_method = 'gcash' AND v_pay IN ('Paid','Refunded'), u.mobile_no, NULL),
           IF(p_method = 'cash'  AND v_pay = 'Paid', CEIL(v_total / 50) * 50, NULL),
           IF(v_pay IN ('Paid','Refunded'), v_owner, NULL),
           CASE WHEN v_pay IN ('Paid','Refunded')
                THEN IF(p_method = 'gcash', p_created + INTERVAL 5 MINUTE, v_pickup) END,
           IF(v_pay = 'Refunded', p_created + INTERVAL 15 MINUTE, NULL)
      FROM users u WHERE u.user_id = p_user;
END //

CREATE PROCEDURE tmp_seed_history(IN p_count INT)
BEGIN
    DECLARE i         INT DEFAULT 0;
    DECLARE v_user    INT;
    DECLARE v_vendor  INT;
    DECLARE v_hour    INT;
    DECLARE v_open    INT;
    DECLARE v_close   INT;
    DECLARE v_created DATETIME;
    DECLARE v_method  VARCHAR(5);
    DECLARE r         DOUBLE;
    DECLARE v_outcome VARCHAR(20);

    WHILE i < p_count DO
        -- users 8, 9, 10 and 13 are reserved for scripted demo scenarios
        SELECT user_id INTO v_user FROM users
         WHERE role = 'customer' AND user_id NOT IN (8, 9, 10, 13)
         ORDER BY RAND() LIMIT 1;
        SET v_vendor = ELT(1 + FLOOR(RAND() * 11), 1, 1, 2, 2, 2, 3, 3, 4, 4, 5, 6);
        -- weighted toward the lunch rush
        SET v_hour = ELT(1 + FLOOR(RAND() * 14), 7, 8, 9, 10, 11, 11, 12, 12, 12, 13, 13, 14, 16, 17);
        SELECT HOUR(opens_at), HOUR(closes_at) INTO v_open, v_close FROM vendors WHERE vendor_id = v_vendor;
        SET v_hour = GREATEST(v_open, LEAST(v_hour, v_close - 2));
        SET v_created = TIMESTAMP(CURDATE() - INTERVAL (1 + FLOOR(RAND() * 45)) DAY,
                                  MAKETIME(v_hour, FLOOR(RAND() * 60), 0));
        SET v_method = IF(RAND() < 0.55, 'gcash', 'cash');
        SET r = RAND();
        IF v_method = 'gcash' THEN
            SET v_outcome = CASE WHEN r < 0.88  THEN 'completed'
                                 WHEN r < 0.93  THEN 'cancelled_system'
                                 WHEN r < 0.96  THEN 'cancelled_customer'
                                 WHEN r < 0.975 THEN 'refunded'
                                 WHEN r < 0.99  THEN 'cancelled_vendor'
                                 ELSE 'unclaimed' END;
        ELSE
            SET v_outcome = CASE WHEN r < 0.91  THEN 'completed'
                                 WHEN r < 0.95  THEN 'cancelled_customer'
                                 WHEN r < 0.98  THEN 'cancelled_vendor'
                                 ELSE 'unclaimed' END;
        END IF;
        CALL tmp_seed_order(v_user, v_vendor, v_created, v_method, v_outcome);
        SET i = i + 1;
    END WHILE;
END //

DELIMITER ;

START TRANSACTION;
CALL tmp_seed_history(4000);

-- Scripted demo customers
-- Ana Reyes (8): good record
CALL tmp_seed_order(8, 1, TIMESTAMP(CURDATE() - INTERVAL 2 DAY,  '11:40:00'), 'gcash', 'completed');
CALL tmp_seed_order(8, 2, TIMESTAMP(CURDATE() - INTERVAL 4 DAY,  '12:10:00'), 'cash',  'completed');
CALL tmp_seed_order(8, 4, TIMESTAMP(CURDATE() - INTERVAL 6 DAY,  '15:30:00'), 'gcash', 'completed');
CALL tmp_seed_order(8, 5, TIMESTAMP(CURDATE() - INTERVAL 9 DAY,  '13:15:00'), 'gcash', 'refunded');
-- Ben Santos (9): 2 unclaimed cash orders -> one more and he is restricted
CALL tmp_seed_order(9, 1, TIMESTAMP(CURDATE() - INTERVAL 5 DAY,  '12:00:00'), 'cash',  'unclaimed');
CALL tmp_seed_order(9, 3, TIMESTAMP(CURDATE() - INTERVAL 12 DAY, '12:30:00'), 'cash',  'unclaimed');
CALL tmp_seed_order(9, 2, TIMESTAMP(CURDATE() - INTERVAL 3 DAY,  '11:00:00'), 'gcash', 'completed');
-- Juan Dela Cruz (10): 3 unclaimed cash orders in 30 days -> GCash only
CALL tmp_seed_order(10, 1, TIMESTAMP(CURDATE() - INTERVAL 3 DAY, '12:05:00'), 'cash',  'unclaimed');
CALL tmp_seed_order(10, 2, TIMESTAMP(CURDATE() - INTERVAL 6 DAY, '11:50:00'), 'cash',  'unclaimed');
CALL tmp_seed_order(10, 3, TIMESTAMP(CURDATE() - INTERVAL 9 DAY, '12:20:00'), 'cash',  'unclaimed');
CALL tmp_seed_order(10, 1, TIMESTAMP(CURDATE() - INTERVAL 1 DAY, '07:45:00'), 'gcash', 'completed');
-- Kristine Lim (13): 3 unclaimed, but over 30 days ago -> cash allowed again
CALL tmp_seed_order(13, 2, TIMESTAMP(CURDATE() - INTERVAL 38 DAY, '12:00:00'), 'cash', 'unclaimed');
CALL tmp_seed_order(13, 2, TIMESTAMP(CURDATE() - INTERVAL 40 DAY, '12:00:00'), 'cash', 'unclaimed');
CALL tmp_seed_order(13, 3, TIMESTAMP(CURDATE() - INTERVAL 42 DAY, '12:00:00'), 'cash', 'unclaimed');
CALL tmp_seed_order(13, 4, TIMESTAMP(CURDATE() - INTERVAL 2 DAY,  '16:00:00'), 'cash', 'completed');
COMMIT;

DROP PROCEDURE tmp_seed_history;
DROP PROCEDURE tmp_seed_order;

-- 8.6 Added after the history: brand-new customers with no orders yet,
--     and a new menu item nobody has ordered (shown by the LEFT/RIGHT JOIN demos)
INSERT INTO users (user_id, student_no, full_name, email, mobile_no, password_hash, role, created_at) VALUES
(48, '2026-00148-MN-0', 'Lance Villanueva', 'lance.villanueva@email.com', '09181000048', @pw, 'customer', NOW() - INTERVAL 2 DAY),
(49, '2026-00149-MN-0', 'Mika Salonga',     'mika.salonga@email.com',     '09181000049', @pw, 'customer', NOW() - INTERVAL 1 DAY),
(50, '2026-00150-MN-0', 'Noel Abad',        'noel.abad@email.com',        '09181000050', @pw, 'customer', NOW() - INTERVAL 3 HOUR);

INSERT INTO menu_items (item_id, vendor_id, category_id, item_name, description, price, daily_servings, stock_qty, image_path) VALUES
(34, 2, 6, 'Champorado', 'Chocolate rice porridge (new this week)', 45.00, 20, 20, 'uploads/menu/champorado.jpg');

-- 8.7 A few carts in progress
INSERT INTO cart_items (user_id, item_id, quantity) VALUES
(15, 1, 1), (15, 6, 1),
(22, 13, 2),
(31, 25, 1), (31, 27, 1);

-- Done. Quick check:
SELECT 'users' AS table_name, COUNT(*) AS row_count FROM users
UNION ALL SELECT 'vendors',     COUNT(*) FROM vendors
UNION ALL SELECT 'categories',  COUNT(*) FROM categories
UNION ALL SELECT 'menu_items',  COUNT(*) FROM menu_items
UNION ALL SELECT 'cart_items',  COUNT(*) FROM cart_items
UNION ALL SELECT 'orders',      COUNT(*) FROM orders
UNION ALL SELECT 'order_items', COUNT(*) FROM order_items
UNION ALL SELECT 'payments',    COUNT(*) FROM payments
UNION ALL SELECT 'audit_log',   COUNT(*) FROM audit_log;
