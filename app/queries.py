"""Query registry: the ONLY way application code obtains SQL.

Every statement the application runs lives in its own file under app/sql/,
e.g. app/sql/search/search_places.sql, and is referenced by its path
without the extension: sql("search/search_places").

Query files are plain PostgreSQL with :name parameters, so a file can be pasted
into psql as is (\\set name value). This module turns them into what psycopg
expects: literal % is escaped and :name becomes %(name)s.

Limitation: a colon followed by a letter inside a string literal ('a:b') would
be mistaken for a parameter. Avoid it or build the string with ||.
"""
from __future__ import annotations

import re
from functools import lru_cache
from pathlib import Path

SQL_DIR = Path(__file__).parent / "sql"

# :name, but not ::cast, not := and not the tail of a word/number (arr[1:n])
_PARAM = re.compile(r"(?<![:\w]):([a-z_][a-z0-9_]*)")


def to_psycopg(text: str) -> str:
    return _PARAM.sub(r"%(\1)s", text.replace("%", "%%"))


def params_of(text: str) -> list[str]:
    seen: list[str] = []
    for name in _PARAM.findall(_strip_comments(text)):
        if name not in seen:
            seen.append(name)
    return seen


def _strip_comments(text: str) -> str:
    return "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("--"))


@lru_cache(maxsize=None)
def sql(name: str) -> str:
    """Return the psycopg-ready text of app/sql/<name>.sql."""
    path = (SQL_DIR / f"{name}.sql").resolve()
    if SQL_DIR.resolve() not in path.parents or not path.is_file():
        raise KeyError(f"no such query: {name}")
    return to_psycopg(_strip_comments(path.read_text(encoding="utf-8")))
