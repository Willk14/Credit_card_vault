# Credit Card Vault – Phase 1

## a) Project Overview
Merchants ingest a customer’s card details only once, place them in an encrypted vault, and re-use tokenized references for future invoices. The vault centralizes storage, enforces least-privilege access, and offers auditability.

## b) Information Classification
- **Sensitive:** full PAN, expiration date, CVV, encryption keys, salted password hashes, access logs containing card references.
- **Confidential:** customer PII (name, email, billing address), transaction history, invoice details, user role assignments, tokenized card identifiers.
- **Public:** product catalog metadata, anonymized usage metrics, status pages, documentation without secrets.

## c) Access Levels
| Entity | Select | Insert | Update | Delete | Notes |
| --- | --- | --- | --- | --- | --- |
| `users` | Security Admin | Security Admin | Security Admin | Security Admin | Contains login + salted SHA-2 hashes. |
| `roles` | Security Admin | Security Admin | Security Admin | Security Admin | Role definitions rarely change. |
| `user_roles` | Security Admin | Security Admin | Security Admin | Security Admin | Maps users to roles. |
| `customers` | Support Agent, Billing Analyst | Support Agent | Billing Analyst | Security Admin | PII only. |
| `cards` | Payment Processor Service, Security Admin | Payment Processor Service | Security Admin | Security Admin | PAN, CVV stored AES-encrypted; CVV is write-only. |
| `card_tokens` | Billing Analyst, Support Agent | Payment Processor Service | Payment Processor Service | Security Admin | Token references to cards. |
| `invoices` | Billing Analyst, Support Agent | Billing Analyst | Billing Analyst | Security Admin | No PAN. |
| `transactions` | Billing Analyst | Payment Processor Service | Payment Processor Service | Security Admin | Logs processing results. |
| `audit_logs` | Security Admin | Any authenticated component | – | – | Immutable append-only. |

Role definitions:
- **Security Admin:** manages security posture, encryption keys, user lifecycle.
- **Payment Processor Service:** service account performing vault reads/writes for charging.
- **Billing Analyst:** handles invoicing, can view tokenized cards but not PAN/CVV.
- **Support Agent:** sees customer PII and token references, no financial edits.

## d) 3NF Schema Overview
Entities (PK underlined):
1. **`users`** (`user_id`, username, password_hash, status, created_at)
2. **`roles`** (`role_id`, role_name, description)
3. **`user_roles`** (`user_role_id`, `user_id`→`users`, `role_id`→`roles`)
4. **`customers`** (`customer_id`, first_name, last_name, email, phone, billing_address_id→`addresses`)
5. **`addresses`** (`address_id`, line1, line2, city, state, postal_code, country)
6. **`cards`** (`card_id`, `customer_id`, cardholder_name, pan_ciphertext, pan_iv, expiry_ciphertext, cvv_ciphertext, cvv_iv, brand, last4, fingerprint_hash, created_at)
7. **`card_tokens`** (`card_token_id`, `card_id`, token_value, token_hash, token_status, created_at, expires_at)
8. **`invoices`** (`invoice_id`, `customer_id`, token_id→`card_tokens`, amount_cents, currency, due_date, status, created_at)
9. **`transactions`** (`transaction_id`, `invoice_id`, processor_reference, status, auth_code, response_payload, created_at)
10. **`audit_logs`** (`log_id`, actor_user_id→`users`, action, entity, entity_id, timestamp, metadata_json)

Normalization rationale:
- Customer addresses live in `addresses` to avoid repeating multi-line address fields.
- `cards` store encrypted PAN/CVV once; derived token references kept separately in `card_tokens`.
- Many-to-many between `users` and `roles` resolved via `user_roles`.
- `invoices` reference `card_tokens`, never PAN.
- `transactions` reference `invoices`, keeping processor results separate.
- `audit_logs` decouple trace data from operational tables, ensuring append-only integrity.

This graph satisfies 3NF: non-key attributes depend solely on the key, and transitive dependencies (e.g., city/state) moved into `addresses`.

