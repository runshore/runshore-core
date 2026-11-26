#!/usr/bin/env python3
"""Create a PostgreSQL SCRAM-SHA-256 password verifier from standard input.

The password is read from stdin so it does not appear in the process command
line. Only the verifier is written to stdout; the original password is never
printed or written to disk by this helper.
"""

import base64
import hashlib
import hmac
import os
import sys


def main() -> int:
    # Read the password supplied by the calling setup script.
    password = sys.stdin.read()
    if not password:
        print("A non-empty password must be provided on standard input.", file=sys.stderr)
        return 1

    # Generate a unique salt and derive the SCRAM salted password.
    salt = os.urandom(16)
    salted_password = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, 4096)

    # Derive the SCRAM client and server keys required by PostgreSQL.
    client_key = hmac.new(salted_password, b"Client Key", hashlib.sha256).digest()
    stored_key = hashlib.sha256(client_key).digest()
    server_key = hmac.new(salted_password, b"Server Key", hashlib.sha256).digest()

    # PostgreSQL stores the verifier in this SCRAM-SHA-256 representation.
    encode = lambda value: base64.b64encode(value).decode("ascii")
    verifier = (
        "SCRAM-SHA-256$4096:"
        f"{encode(salt)}$"
        f"{encode(stored_key)}:{encode(server_key)}"
    )
    print(verifier)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
