// Period form: show only the fields of the chosen mode, and disable the end
// dates while "still open" is ticked.
document.querySelectorAll("[data-period-form]").forEach((form) => {
  const sections = form.querySelectorAll(".period-mode");

  function update() {
    const chosen = form.querySelector(".period-modes input:checked");
    sections.forEach((section) => {
      const active = chosen && section.dataset.mode === chosen.value;
      section.hidden = !active;
      const ongoing = section.querySelector("[data-ongoing]");
      section.querySelectorAll("[data-end-field]").forEach((field) => {
        field.disabled = Boolean(ongoing && ongoing.checked);
      });
    });
  }

  form.addEventListener("change", update);
  update();
});
