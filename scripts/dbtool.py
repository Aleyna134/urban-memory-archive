#!/usr/bin/env python3
"""Database tasks. Needs DATABASE_URL (see .env.example).

    python scripts/dbtool.py reset   # drop everything, apply db/migrations, then db/seed
    python scripts/dbtool.py test    # run db/tests/*.sql (each rolls itself back)
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

import psycopg

ROOT = Path(__file__).resolve().parent.parent


def _url() -> str:
    url = os.environ.get("DATABASE_URL")
    if not url:
        env = ROOT / ".env"
        if env.is_file():
            for line in env.read_text().splitlines():
                if line.startswith("DATABASE_URL="):
                    url = line.split("=", 1)[1].strip()
    if not url:
        sys.exit("DATABASE_URL is not set (copy .env.example to .env)")
    return url


def _run_files(conn: psycopg.Connection, folder: str) -> int:
    files = sorted((ROOT / folder).glob("*.sql"))
    for path in files:
        print(f"  {path.relative_to(ROOT)}")
        # psql meta-commands (\set, \echo) are allowed in test files; skip them here
        text = "\n".join(l for l in path.read_text(encoding="utf-8").splitlines()
                         if not l.startswith("\\"))
        try:
            conn.execute(text)
        except psycopg.Error as exc:
            sys.exit(f"FAILED in {path.name}: {exc}")
    return len(files)


def main() -> None:
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd not in ("reset", "test"):
        sys.exit(__doc__)
    with psycopg.connect(_url(), autocommit=True) as conn:
        if cmd == "reset":
            conn.execute("DROP SCHEMA public CASCADE; CREATE SCHEMA public;")
            print("migrations:")
            _run_files(conn, "db/migrations")
            if (ROOT / "db/seed").is_dir():
                print("seed:")
                _run_files(conn, "db/seed")
            print("database reset.")
        else:
            print("tests:")
            n = _run_files(conn, "db/tests")
            print(f"{n} test file(s) passed.")


if __name__ == "__main__":
    main()
