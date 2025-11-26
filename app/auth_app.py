import getpass
import os
import sys
from dataclasses import dataclass
from typing import List

import mysql.connector
from mysql.connector.connection import MySQLConnection
import hashlib


@dataclass
class AuthenticatedUser:
    user_id: int
    username: str
    roles: List[str]


def get_connection() -> MySQLConnection:
    try:
        return mysql.connector.connect(
            host=os.getenv("DB_HOST", "127.0.0.1"),
            port=int(os.getenv("DB_PORT", "3306")),
            user=os.getenv("DB_USER", "vault_app"),
            password=os.getenv("DB_PASSWORD", ""),
            database="card_vault",
            ssl_disabled=not os.getenv("DB_SSL_CA"),
            ssl_ca=os.getenv("DB_SSL_CA"),
        )
    except mysql.connector.Error as err:
        print(f"Cannot connect to database: {err}")
        sys.exit(1)


def hash_password(password: str, salt: bytes) -> bytes:
    salt_hex = salt.hex().upper()
    return hashlib.sha256((password + salt_hex).encode()).digest()


def authenticate(conn: MySQLConnection, username: str, password: str) -> AuthenticatedUser:
    cursor = conn.cursor(dictionary=True)
    cursor.execute(
        """
        SELECT user_id, password_hash, salt
        FROM users
        WHERE username = %s AND status = 'ACTIVE'
        """,
        (username,),
    )
    row = cursor.fetchone()
    if not row:
        raise ValueError("Unknown user or inactive account.")

    salt = bytes(row["salt"])
    stored_hash = bytes(row["password_hash"])
    candidate_hash = hash_password(password, salt)
    if candidate_hash != stored_hash:
        raise ValueError("Invalid credentials.")

    cursor.execute(
        """
        SELECT r.role_name
        FROM user_roles ur
        JOIN roles r ON r.role_id = ur.role_id
        WHERE ur.user_id = %s
        """,
        (row["user_id"],),
    )
    roles = [r["role_name"] for r in cursor.fetchall()]
    cursor.close()
    return AuthenticatedUser(row["user_id"], username, roles)


def authorized_selects(conn: MySQLConnection, user: AuthenticatedUser) -> None:
    cursor = conn.cursor()
    if "security_admin" in user.roles:
        cursor.execute(
            """
            SET @vault_key = UNHEX(SHA2(%s, 256));
            """,
            (os.getenv("VAULT_PASSPHRASE", "temporary_demo_key"),),
        )
        cursor.execute(
            """
            SELECT
                card_id,
                AES_DECRYPT(pan_ciphertext, @vault_key, pan_iv) AS pan,
                AES_DECRYPT(expiry_ciphertext, @vault_key, expiry_iv) AS expiry
            FROM cards
            LIMIT 3;
            """
        )
        print("Sensitive (PAN) records:")
        for row in cursor.fetchall():
            print(row)

    if "billing_analyst" in user.roles:
        cursor.execute(
            """
            SELECT invoice_id, amount_cents, currency, token_value
            FROM vw_tokenized_cards
            JOIN invoices USING (card_token_id)
            LIMIT 5;
            """
        )
        print("Confidential invoice data:")
        for row in cursor.fetchall():
            print(row)

    if "support_agent" in user.roles:
        cursor.execute(
            """
            SELECT customer_id, customer_name, email
            FROM vw_customer_overview
            LIMIT 5;
            """
        )
        print("Public/customer-facing info:")
        for row in cursor.fetchall():
            print(row)
    cursor.close()


def main() -> None:
    conn = get_connection()
    try:
        username = input("Username: ").strip()
        password = getpass.getpass()
        user = authenticate(conn, username, password)
        print(f"Authenticated {user.username} with roles: {', '.join(user.roles)}")
        authorized_selects(conn, user)
    except Exception as exc:
        print(f"Login failed: {exc}")
    finally:
        conn.close()


if __name__ == "__main__":
    main()

