USE card_vault;

-- ---------------------------------------------------------------------------
-- Key management variables (replace with Vault/HSM in production)
SET @vault_key = UNHEX(SHA2('temporary_demo_key', 256));
SET @pan       = '4111111111111111';
SET @expiry    = '12/27';
SET @cvv       = '123';
SET @pan_iv    = RANDOM_BYTES(16);
SET @exp_iv    = RANDOM_BYTES(16);
SET @cvv_iv    = RANDOM_BYTES(16);

-- ---------------------------------------------------------------------------
-- Roles
INSERT INTO roles (role_name, description)
VALUES ('security_admin','Full security administration'),
       ('payment_processor','Service account for processor'),
       ('billing_analyst','Finance operations'),
       ('support_agent','Customer support');

-- ---------------------------------------------------------------------------
-- Users with SHA-2 password hashing (salt stored per-row)
SET @salt_admin = RANDOM_BYTES(16);
INSERT INTO users (username, password_hash, salt)
VALUES (
    'secadmin',
    UNHEX(SHA2(CONCAT('AdminPass!23', HEX(@salt_admin)), 256)),
    @salt_admin
);

SET @salt_billing = RANDOM_BYTES(16);
INSERT INTO users (username, password_hash, salt)
VALUES (
    'billing_ops',
    UNHEX(SHA2(CONCAT('Billing#456', HEX(@salt_billing)), 256)),
    @salt_billing
);

INSERT INTO user_roles (user_id, role_id)
SELECT u.user_id, r.role_id
FROM users u
JOIN roles r ON r.role_name = 'security_admin'
WHERE u.username = 'secadmin';

INSERT INTO user_roles (user_id, role_id)
SELECT u.user_id, r.role_id
FROM users u
JOIN roles r ON r.role_name = 'billing_analyst'
WHERE u.username = 'billing_ops';

-- ---------------------------------------------------------------------------
-- Customer + address
INSERT INTO addresses (line1, city, state, postal_code, country)
VALUES ('123 Market St', 'San Francisco', 'CA', '94105', 'US');

INSERT INTO customers (first_name, last_name, email, phone, billing_address_id)
VALUES ('Alice','Nguyen','alice@example.com','+1-555-1000', LAST_INSERT_ID());

SET @customer_id = LAST_INSERT_ID();

-- ---------------------------------------------------------------------------
-- Encrypted card storage
INSERT INTO cards (
    customer_id, cardholder_name,
    pan_ciphertext, pan_iv,
    expiry_ciphertext, expiry_iv,
    cvv_ciphertext, cvv_iv,
    brand, last4, fingerprint_hash
) VALUES (
    @customer_id, 'Alice Nguyen',
    AES_ENCRYPT(@pan, @vault_key, @pan_iv), @pan_iv,
    AES_ENCRYPT(@expiry, @vault_key, @exp_iv), @exp_iv,
    AES_ENCRYPT(@cvv, @vault_key, @cvv_iv), @cvv_iv,
    'VISA', RIGHT(@pan, 4),
    UNHEX(SHA2(CONCAT('VISA', @pan), 256))
);

SET @card_id = LAST_INSERT_ID();

INSERT INTO card_tokens (card_id, token_value, token_hash, expires_at)
VALUES (
    @card_id,
    UUID(),
    UNHEX(SHA2(UUID(), 256)),
    DATE_ADD(NOW(), INTERVAL 2 YEAR)
);

SET @token_id = LAST_INSERT_ID();

INSERT INTO invoices (customer_id, card_token_id, amount_cents, currency, due_date, status)
VALUES (@customer_id, @token_id, 2599, 'USD', DATE_ADD(CURDATE(), INTERVAL 14 DAY), 'READY');

SET @invoice_id = LAST_INSERT_ID();

INSERT INTO transactions (invoice_id, status, processor_reference, auth_code, response_payload)
VALUES (
    @invoice_id,
    'CAPTURED',
    'PROC-12345',
    'AUTH42',
    JSON_OBJECT('message','Approved')
);

INSERT INTO audit_logs (actor_user_id, action, entity, entity_id, metadata_json)
VALUES (
    (SELECT user_id FROM users WHERE username='secadmin'),
    'INSERT',
    'cards',
    @card_id,
    JSON_OBJECT('reason','Initial load')
);

-- ---------------------------------------------------------------------------
-- Retrieval examples
-- Retrieve decrypted card (authorized context only)
SELECT
    c.card_id,
    AES_DECRYPT(c.pan_ciphertext, @vault_key, c.pan_iv) AS full_pan,
    AES_DECRYPT(c.expiry_ciphertext, @vault_key, c.expiry_iv) AS expiry,
    c.brand,
    c.last4
FROM cards c
WHERE c.card_id = @card_id;

-- Invoice view for analysts (tokens only)
SELECT
    i.invoice_id,
    i.amount_cents,
    i.currency,
    ct.token_value,
    cu.email
FROM invoices i
JOIN card_tokens ct ON i.card_token_id = ct.card_token_id
JOIN cards ca ON ca.card_id = ct.card_id
JOIN customers cu ON cu.customer_id = ca.customer_id;

