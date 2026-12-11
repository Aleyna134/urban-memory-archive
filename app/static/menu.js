// Header menus: the navigation behind the menu button on narrow screens and
// the account menu. Each [data-menu] element has a [data-menu-toggle] button
// whose aria-expanded value the stylesheet uses to show its panel. A click or
// focus outside the menu closes it, and so does Escape, returning focus to the
// button. In a dropdown menu the arrow keys move between its entries.
document.querySelectorAll("[data-menu]").forEach((menu) => {
  const toggle = menu.querySelector(":scope > [data-menu-toggle]");
  const panel = document.getElementById(toggle.getAttribute("aria-controls"));
  const isDropdown = menu.dataset.menu === "dropdown";

  const isOpen = () => toggle.getAttribute("aria-expanded") === "true";
  const setOpen = (open) => toggle.setAttribute("aria-expanded", String(open));
  const entries = () => Array.from(panel.querySelectorAll("a, button"));

  toggle.addEventListener("click", () => setOpen(!isOpen()));

  document.addEventListener("click", (event) => {
    if (isOpen() && !menu.contains(event.target)) setOpen(false);
  });

  menu.addEventListener("focusout", (event) => {
    if (isOpen() && event.relatedTarget && !menu.contains(event.relatedTarget)) setOpen(false);
  });

  menu.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && isOpen()) {
      event.stopPropagation();
      setOpen(false);
      toggle.focus();
      return;
    }
    if (!isDropdown || (event.key !== "ArrowDown" && event.key !== "ArrowUp")) return;
    event.preventDefault();
    event.stopPropagation();
    const items = entries();
    if (!isOpen()) setOpen(true);
    const current = items.indexOf(document.activeElement);
    const step = event.key === "ArrowDown" ? 1 : -1;
    const next = current === -1 ? (step === 1 ? 0 : items.length - 1) : (current + step + items.length) % items.length;
    items[next].focus();
  });
});
