# Credit Card Vault – Final Report

## 1. Executive Summary
The Credit Card Vault project delivers a PCI-friendly subsystem that captures card details once, encrypts them using `AES_ENCRYPT`, and reuses tokenized references for recurring billing. Phase 1 focused on classification, access control, and 3NF schema design. Phase 2 implements the MySQL schema, encryption/hashing scripts, application authentication, role-aware data access, reporting views, and a deployment blueprint with TLS.

## 2. Requirements Traceability
| Requirement | Implementation Reference |
| --- | --- |
| Phase 1a – vault overview | `docs/phase1.md` §a |
| Phase 1b – data classification | `docs/phase1.md` §b |
| Phase 1c – access levels | `docs/phase1.md` §c |
| Phase 1d – 3NF schema | `docs/phase1.md` §d and `db/schema.sql` |
| Phase 2a – create DB | `db/schema.sql` |
| Phase 2b – AES encrypt/decrypt scripts | `db/data_scripts.sql` |
| Phase 2c – SHA-2 password hashing | `db/data_scripts.sql`, `app/auth_app.py` |
| Phase 2d – ≥3 views | `db/schema.sql` (`vw_customer_overview`, `vw_tokenized_cards`, `vw_audit_trail`) |
| Phase 2e – role-based access | MySQL roles in `db/schema.sql`, `app/auth_app.py` role checks |
| Phase 2f – hosting + SSL | §6 Deployment plan |
| Phase 2g – final report & sample forms | This document, `app/templates/card_capture_form.html` |

## 3. Data Model (3NF)
Entities and relationships (PK underlined, FK as arrows):
- `users`⇄`user_roles`⇄`roles` – supports multi-role RBAC.
- `customers`→`addresses`.
- `cards`→`customers`; `card_tokens`→`cards`.
- `invoices`→`customers`, `card_tokens`; `transactions`→`invoices`.
- `audit_logs`→`users`.
Each non-key attribute depends solely on its primary key, and transitive dependencies (e.g., address data) are decomposed into separate tables. See `db/schema.sql` for DDL.

## 4. Security Controls
- **Classification:** Sensitive (PAN, CVV, keys, password hashes), Confidential (PII, tokens, invoices), Public (non-sensitive docs). Detailed in `docs/phase1.md`.
- **Encryption:** PAN, expiry, and CVV stored as `VARBINARY` using `AES_ENCRYPT(value, @vault_key, iv)`. IVs are stored per row (`pan_iv`, `expiry_iv`, `cvv_iv`). Example inserts/decrypts in `db/data_scripts.sql`.
- **Key handling:** Demo uses `SET @vault_key = UNHEX(SHA2('temporary_demo_key',256));`. Production should fetch keys from an HSM or HashiCorp Vault via MySQL keyring plugin.
- **Hashing:** User passwords stored as `UNHEX(SHA2(CONCAT(password, HEX(salt)),256))`. Application-side verification implemented in `app/auth_app.py`.
- **RBAC:** MySQL roles (`security_admin`, `payment_processor`, `billing_analyst`, `support_agent`) created and granted least-privilege rights in `db/schema.sql`. Application enforces secondary checks before running sensitive queries.
- **Auditing:** `audit_logs` table + `vw_audit_trail` view capture who did what to which entity with JSON metadata.

## 5. Application Components
### 5.1 Secure Capture Form
`app/templates/card_capture_form.html` is a static template demonstrating client-side data collection (TLS-only, auto-fill hints, minimal DOM).

### 5.2 Authentication CLI
`app/auth_app.py`:
1. Reads DB credentials + TLS CA path from environment.
2. Prompts for username/password, hashes with SHA-2 + per-row salt.
3. Fetches user roles and runs role-scoped queries:
   - `security_admin`: decrypts PAN via `AES_DECRYPT`.
   - `billing_analyst`: reads tokenized invoices (`vw_tokenized_cards` + `invoices`).
   - `support_agent`: reads customer overview view.

*Run locally:*
```bash
python -m venv .venv && source .venv/bin/activate
pip install mysql-connector-python
export DB_USER=vault_app DB_PASSWORD=... DB_SSL_CA=/path/to/ca.pem VAULT_PASSPHRASE=temporary_demo_key
python app/auth_app.py
```

## 6. Deployment & TLS Plan
1. **Infrastructure:** Docker Compose with `mysql:8.4` (with keyring plugin), `vault-app` (FastAPI/Flask service), and `nginx` reverse proxy.
2. **Hosting:** Deploy on hardened Ubuntu LTS VM (e.g., AWS EC2). Enforce OS hardening (UFW, fail2ban, CIS benchmarks).
3. **Secrets:** Leverage AWS Secrets Manager or HashiCorp Vault for DB creds & AES key. Application retrieves passphrase at boot, never stores on disk.
4. **TLS:** Terminate TLS at NGINX using Let’s Encrypt (certbot) or ACM. Enforce TLS 1.2+, HSTS, and automatic renewal. Internal service-to-service traffic uses mTLS where possible.
5. **Network:** Segregate DB into private subnet, expose only through application security group. Require VPN or bastion for admin access.
6. **Monitoring:** Enable CloudWatch/Prometheus metrics, audit log shipping to SIEM, and automated alerts on role/privilege changes.

## 7. Operational Runbook
1. **Provision DB:** `mysql < db/schema.sql`
2. **Seed sample data:** `mysql < db/data_scripts.sql`
3. **Create app DB user:** `CREATE USER 'vault_app'@'%' IDENTIFIED BY 'strongpass'; GRANT 'billing_analyst','support_agent' TO 'vault_app';`
4. **Rotate keys:** Update Vault secret → restart app to fetch new `VAULT_PASSPHRASE`; re-encrypt stored data via background job.
5. **Backups:** Nightly `mysqldump --set-gtid-purged=OFF card_vault` encrypted with GPG + stored off-site.

## 8. Testing & Validation
- **Unit:** `hash_password` deterministic check.
- **Integration:** Run `db/data_scripts.sql` then `SELECT AES_DECRYPT` queries to confirm reversible encryption.
- **Role tests:** Attempt to read `cards` table using `billing_analyst` user—expect `ER_TABLEACCESS_DENIED_ERROR`.
- **Pen-test inputs:** Fuzz card form, confirm server rejects non-TLS.
- **Audit verification:** Trigger `INSERT`/`UPDATE` via app, validate `vw_audit_trail`.

## 9. Future Enhancements
- Tokenization via network token provider.
- Web UI for RBAC management with MFA + hardware keys.
- Automated PAN deletion when tokens revoked.
- Streaming audit logs to SIEM with anomaly detection.

## 10. Appendices
- **Appendix A:** `app/templates/card_capture_form.html` – sample secure collection form.
- **Appendix B:** `db/schema.sql` – full DDL & views.
- **Appendix C:** `db/data_scripts.sql` – AES_ENCRYPT/AES_DECRYPT usage examples.

