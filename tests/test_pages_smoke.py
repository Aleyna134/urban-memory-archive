"""Every page opens with the site's header and footer, and every static file the
templates and the stylesheet refer to exists."""
from __future__ import annotations

import re
from pathlib import Path

import pytest

from tests.helpers import make_user
from tests.test_collections import a_place, add_place, new_collection, set_published

APP = Path(__file__).resolve().parent.parent / "app"
STATIC = APP / "static"
TEMPLATES = APP / "templates"

PUBLIC_PAGES = ["/", "/search", "/map", "/collections", "/reports", "/login", "/register"]

# A link of each group in the account menu, so that a menu which failed to
# render, or was read wrongly, cannot pass with fewer links.
MENU_LINKS = {
    "contributor": ["/places/new", "/submissions/new"],
    "curator": ["/places/new", "/moderation", "/collections/manage"],
    "admin": ["/places/new", "/moderation", "/admin/users", "/admin/indexes"],
}


def assert_full_page(response, path):
    assert response.status_code == 200, f"{path} returned {response.status_code}"
    page = response.get_data(as_text=True)
    assert '<header class="site-header">' in page, f"{path} has no site header"
    assert '<footer class="site-footer">' in page, f"{path} has no site footer"
    return page


def menu_links(page: str) -> list[str]:
    """The links of the account menu, from its panel up to the log-out form."""
    start = page.index('id="user-menu"')
    end = page.index("menu-logout", start)
    return re.findall(r'href="([^"]+)"', page[start:end])


# --- pages -----------------------------------------------------------------------------

@pytest.mark.parametrize("path", PUBLIC_PAGES)
def test_public_page_opens(client, path):
    assert_full_page(client.get(path), path)


def test_published_collection_and_its_place_open_without_logging_in(client, conn):
    curator = make_user(conn, "curator")
    place_id = a_place(conn, reviewer_id=curator)
    collection_id = new_collection(conn, curator)
    add_place(conn, collection_id, place_id, curator)
    set_published(conn, collection_id, True, curator)

    page = assert_full_page(client.get(f"/collections/{collection_id}"), "collection")
    assert f"/places/{place_id}" in page
    assert_full_page(client.get(f"/places/{place_id}"), "place")


@pytest.mark.parametrize("role", ["contributor", "curator", "admin"])
def test_every_page_in_the_account_menu_opens(client, conn, login, role):
    login(make_user(conn, role))

    links = menu_links(assert_full_page(client.get("/"), "/"))

    for expected in MENU_LINKS[role]:
        assert expected in links, f"the {role} menu has no link to {expected}"
    for path in links:
        assert_full_page(client.get(path), path)


# --- static files ----------------------------------------------------------------------

STATIC_IN_TEMPLATE = re.compile(r"url_for\(\s*['\"]static['\"]\s*,\s*filename\s*=\s*([^)]*)\)")
LITERAL = re.compile(r"""^\s*(['"])([^'"]+)\1\s*$""")
# Files the stylesheet loads: images and fonts. Other url() values are inline
# data, or references inside it.
URL_IN_CSS = re.compile(r"""url\(\s*['"]?((?:img|fonts)/[^'")]+)['"]?\s*\)""")


def static_references():
    """(where, filename expression) for every static file a template names."""
    for template in sorted(TEMPLATES.rglob("*.html")):
        lines = template.read_text(encoding="utf-8").splitlines()
        for number, line in enumerate(lines, start=1):
            for match in STATIC_IN_TEMPLATE.finditer(line):
                yield f"{template.relative_to(APP).as_posix()}:{number}", match.group(1)


def jinja_list(template: str, name: str) -> list[str]:
    """The strings of a list a template sets: {% set name = [...] %}."""
    text = (TEMPLATES / template).read_text(encoding="utf-8")
    match = re.search(r"{%\s*set\s+" + name + r"\s*=\s*\[([^\]]*)\]", text)
    assert match, f"{template} no longer sets {name}"
    return re.findall(r"""['"]([^'"]+)['"]""", match.group(1))


def album_covers() -> list[str]:
    return [f"img/album-{colour}.webp" for colour in jinja_list("collections/list.html", "album_colours")]


def place_sketches() -> list[str]:
    template = "collections/detail.html"
    sketches = jinja_list(template, "sketched_types") + ["generic"]
    sketches += [f"{code}-2" for code in jinja_list(template, "second_sketch")]
    return [f"img/sketch-{code}.webp" for code in sketches]


# File names a template builds from a variable, and every file they can name.
BUILT_NAMES = {
    "'img/album-' ~ colour ~ '.webp'": album_covers,
    "'img/sketch-' ~ sketch ~ '.webp'": place_sketches,
}


def test_every_static_file_a_template_names_exists():
    missing = []
    for where, expression in static_references():
        literal = LITERAL.match(expression)
        if literal:
            names = [literal.group(2)]
        else:
            assert expression.strip() in BUILT_NAMES, (
                f"{where} builds a static file name this test does not know: {expression}")
            names = BUILT_NAMES[expression.strip()]()
        missing += [f"{where}: {name}" for name in names if not (STATIC / name).is_file()]
    assert not missing, "static files not found:\n" + "\n".join(missing)


def test_every_file_the_stylesheet_names_exists():
    missing, found = [], []
    lines = (STATIC / "style.css").read_text(encoding="utf-8").splitlines()
    for number, line in enumerate(lines, start=1):
        for match in URL_IN_CSS.finditer(line):
            name = match.group(1)
            found.append(name)
            if not (STATIC / name).is_file():
                missing.append(f"static/style.css:{number}: {name}")
    assert found, "the stylesheet names no image or font files; the pattern no longer matches"
    assert not missing, "files named in the stylesheet not found:\n" + "\n".join(missing)
