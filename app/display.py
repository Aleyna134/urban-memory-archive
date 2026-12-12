"""Template filters that tidy stored text for display without changing it.

    without_demo   the demo data marks its descriptions and memories with a
                   leading "[demo] "; pages show the text without it
    address        joins the parts of an address with ", ", leaving out empty
                   parts and a part that repeats the one before it, so an
                   address whose street text is the neighbourhood's name reads
                   "Kızılay, Çankaya" rather than "Kızılay, Kızılay, Çankaya"
"""
from __future__ import annotations

from typing import Iterable

from flask import Flask

DEMO_PREFIX = "[demo]"


def without_demo(text: str | None) -> str | None:
    """The text without a leading "[demo]" marker and the space after it."""
    if text and text.startswith(DEMO_PREFIX):
        return text[len(DEMO_PREFIX):].lstrip(" ")
    return text


def join_address(parts: Iterable[str | None]) -> str:
    """The non-empty parts joined with ", ", each part that repeats the previous one dropped."""
    shown: list[str] = []
    for part in parts:
        part = (part or "").strip()
        if part and (not shown or part.casefold() != shown[-1].casefold()):
            shown.append(part)
    return ", ".join(shown)


def address(value: str | Iterable[str | None] | None) -> str:
    """join_address for a list of parts, or for an address already joined with ", "."""
    if value is None:
        return ""
    if isinstance(value, str):
        return join_address(value.split(","))
    return join_address(value)


def init_app(app: Flask) -> None:
    app.add_template_filter(without_demo, "without_demo")
    app.add_template_filter(address, "address")
