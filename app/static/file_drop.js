// File upload area: shows the name of the chosen file inside the area. The
// file input itself stays in the form, so a file can be chosen without this.
document.querySelectorAll("[data-file-drop]").forEach((area) => {
  const input = area.querySelector("input[type=file]");
  const name = area.querySelector("[data-file-name]");
  input.addEventListener("change", () => {
    const file = input.files[0];
    name.textContent = file ? file.name : "";
    area.classList.toggle("has-file", Boolean(file));
  });
});
