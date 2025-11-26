-- Credit Card Vault schema (MySQL 8.x)
DROP DATABASE IF EXISTS card_vault;
CREATE DATABASE card_vault CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE card_vault;

CREATE TABLE roles (
    role_id       BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
    role_name     VARCHAR(64) NOT NULL UNIQUE,
    description   VARCHAR(255)
);

CREATE TABLE users (
    user_id        BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
    username       VARCHAR(64) NOT NULL UNIQUE,
    password_hash  VARBINARY(64) NOT NULL,
    salt           VARBINARY(32) NOT NULL,
    status         ENUM('ACTIVE','DISABLED') DEFAULT 'ACTIVE',
    created_at     TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE user_roles (
    user_role_id BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
    user_id      BIGINT UNSIGNED NOT NULL,
    role_id      BIGINT UNSIGNED NOT NULL,
    assigned_at  TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_user_roles_user FOREIGN KEY (user_id) REFERENCES users(user_id),
    CONSTRAINT fk_user_roles_role FOREIGN KEY (role_id) REFERENCES roles(role_id),
    UNIQUE KEY uq_user_role (user_id, role_id)
);

CREATE TABLE addresses (
    address_id   BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
    line1        VARCHAR(120) NOT NULL,
    line2        VARCHAR(120),
    city         VARCHAR(60) NOT NULL,
    state        VARCHAR(60),
    postal_code  VARCHAR(20),
    country      CHAR(2) NOT NULL
);

CREATE TABLE customers (
    customer_id   BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
    first_name    VARCHAR(60) NOT NULL,
    last_name     VARCHAR(60) NOT NULL,
    email         VARCHAR(120) NOT NULL UNIQUE,
    phone         VARCHAR(30),
    billing_address_id BIGINT UNSIGNED,
    created_at    TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_customers_address FOREIGN KEY (billing_address_id) REFERENCES addresses(address_id)
);

CREATE TABLE cards (
    card_id           BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
    customer_id       BIGINT UNSIGNED NOT NULL,
    cardholder_name   VARCHAR(120) NOT NULL,
    pan_ciphertext    VARBINARY(512) NOT NULL,
    pan_iv            VARBINARY(16) NOT NULL,
    expiry_ciphertext VARBINARY(512) NOT NULL,
    expiry_iv         VARBINARY(16) NOT NULL,
    cvv_ciphertext    VARBINARY(512),
    cvv_iv            VARBINARY(16),
    brand             ENUM('VISA','MASTERCARD','AMEX','DISCOVER','OTHER') NOT NULL,
    last4             CHAR(4) NOT NULL,
    fingerprint_hash  VARBINARY(64) NOT NULL,
    created_at        TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_cards_customer FOREIGN KEY (customer_id) REFERENCES customers(customer_id),
    UNIQUE KEY uq_cards_fingerprint (fingerprint_hash)
);

CREATE TABLE card_tokens (
    card_token_id BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
    card_id       BIGINT UNSIGNED NOT NULL,
    token_value   CHAR(32) NOT NULL,
    token_hash    VARBINARY(64) NOT NULL,
    token_status  ENUM('ACTIVE','REVOKED') DEFAULT 'ACTIVE',
    created_at    TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    expires_at    DATETIME,
    CONSTRAINT fk_card_tokens_card FOREIGN KEY (card_id) REFERENCES cards(card_id),
    UNIQUE KEY uq_card_token (token_value)
);

CREATE TABLE invoices (
    invoice_id    BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
    customer_id   BIGINT UNSIGNED NOT NULL,
    card_token_id BIGINT UNSIGNED,
    amount_cents  BIGINT UNSIGNED NOT NULL,
    currency      CHAR(3) NOT NULL,
    due_date      DATE NOT NULL,
    status        ENUM('DRAFT','READY','PAID','FAILED','CANCELLED') DEFAULT 'DRAFT',
    created_at    TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_invoices_customer FOREIGN KEY (customer_id) REFERENCES customers(customer_id),
    CONSTRAINT fk_invoices_token FOREIGN KEY (card_token_id) REFERENCES card_tokens(card_token_id)
);

CREATE TABLE transactions (
    transaction_id     BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
    invoice_id         BIGINT UNSIGNED NOT NULL,
    processor_reference VARCHAR(120),
    status             ENUM('AUTHORIZED','CAPTURED','FAILED','REFUNDED') NOT NULL,
    auth_code          VARCHAR(20),
    response_payload   JSON,
    created_at         TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_transactions_invoice FOREIGN KEY (invoice_id) REFERENCES invoices(invoice_id)
);

CREATE TABLE audit_logs (
    log_id        BIGINT UNSIGNED PRIMARY KEY AUTO_INCREMENT,
    actor_user_id BIGINT UNSIGNED,
    action        VARCHAR(64) NOT NULL,
    entity        VARCHAR(64) NOT NULL,
    entity_id     BIGINT UNSIGNED,
    metadata_json JSON,
    created_at    TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_audit_logs_actor FOREIGN KEY (actor_user_id) REFERENCES users(user_id)
);

CREATE OR REPLACE VIEW vw_customer_overview AS
SELECT
    c.customer_id,
    CONCAT(c.first_name, ' ', c.last_name) AS customer_name,
    c.email,
    c.phone,
    a.city,
    a.country,
    COUNT(DISTINCT CASE WHEN ct.token_status = 'ACTIVE' THEN ct.card_token_id END) AS active_tokens
FROM customers c
LEFT JOIN addresses a ON c.billing_address_id = a.address_id
LEFT JOIN cards ca ON ca.customer_id = c.customer_id
LEFT JOIN card_tokens ct ON ct.card_id = ca.card_id
GROUP BY c.customer_id, customer_name, c.email, c.phone, a.city, a.country;

CREATE OR REPLACE VIEW vw_tokenized_cards AS
SELECT
    ct.card_token_id,
    ct.token_value,
    ct.token_status,
    ct.created_at,
    ct.expires_at,
    ca.brand,
    ca.last4,
    cu.customer_id,
    CONCAT(cu.first_name, ' ', cu.last_name) AS customer_name
FROM card_tokens ct
JOIN cards ca ON ct.card_id = ca.card_id
JOIN customers cu ON ca.customer_id = cu.customer_id;

CREATE OR REPLACE VIEW vw_audit_trail AS
SELECT
    al.log_id,
    u.username AS actor,
    al.action,
    al.entity,
    al.entity_id,
    al.metadata_json,
    al.created_at
FROM audit_logs al
LEFT JOIN users u ON al.actor_user_id = u.user_id;

-- Least-privilege MySQL roles
CREATE ROLE IF NOT EXISTS 'security_admin';
CREATE ROLE IF NOT EXISTS 'payment_processor';
CREATE ROLE IF NOT EXISTS 'billing_analyst';
CREATE ROLE IF NOT EXISTS 'support_agent';

GRANT SELECT, INSERT, UPDATE, DELETE ON card_vault.users TO 'security_admin';
GRANT SELECT, INSERT, UPDATE, DELETE ON card_vault.roles TO 'security_admin';
GRANT SELECT, INSERT, UPDATE, DELETE ON card_vault.user_roles TO 'security_admin';

GRANT SELECT, INSERT, UPDATE ON card_vault.customers TO 'support_agent', 'billing_analyst';
GRANT DELETE ON card_vault.customers TO 'security_admin';

GRANT SELECT ON card_vault.cards TO 'security_admin', 'payment_processor';
GRANT INSERT, UPDATE ON card_vault.cards TO 'payment_processor';
GRANT DELETE ON card_vault.cards TO 'security_admin';

GRANT SELECT ON card_vault.card_tokens TO 'security_admin', 'payment_processor', 'billing_analyst', 'support_agent';
GRANT INSERT, UPDATE ON card_vault.card_tokens TO 'payment_processor';
GRANT DELETE ON card_vault.card_tokens TO 'security_admin';

GRANT SELECT, INSERT, UPDATE ON card_vault.invoices TO 'billing_analyst';
GRANT SELECT ON card_vault.invoices TO 'support_agent';
GRANT DELETE ON card_vault.invoices TO 'security_admin';

GRANT SELECT, INSERT, UPDATE ON card_vault.transactions TO 'payment_processor';
GRANT SELECT ON card_vault.transactions TO 'billing_analyst';
GRANT DELETE ON card_vault.transactions TO 'security_admin';

GRANT SELECT, INSERT ON card_vault.audit_logs TO 'security_admin';
*** End Patch

