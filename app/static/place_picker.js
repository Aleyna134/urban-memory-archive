// Place picker of the submission form: searches places through the JSON
// endpoint and keeps the chosen ones as hidden place_id inputs in the form.
(function () {
  const picker = document.querySelector(".place-picker");
  if (!picker) return;

  const searchBox = picker.querySelector("#place-search");
  const results = picker.querySelector("#place-results");
  const chosen = picker.querySelector("#chosen-places");
  let timer = null;

  function isChosen(placeId) {
    return Array.from(chosen.querySelectorAll("input[name=place_id]"))
      .some((input) => input.value === String(placeId));
  }

  function describePlace(place) {
    let text = place.name;
    if (place.neighbourhood) text += ", " + place.neighbourhood;
    return text;
  }

  function addPlace(place) {
    if (isChosen(place.place_id)) return;
    const item = document.createElement("li");
    const input = document.createElement("input");
    input.type = "hidden";
    input.name = "place_id";
    input.value = place.place_id;
    const label = document.createElement("span");
    label.textContent = describePlace(place);
    const remove = document.createElement("button");
    remove.type = "button";
    remove.className = "link-button remove-place";
    remove.textContent = "Remove";
    item.append(input, label, " ", remove);
    chosen.appendChild(item);
  }

  function showResults(places) {
    results.replaceChildren();
    if (places.length === 0) {
      const none = document.createElement("li");
      none.className = "empty";
      none.textContent = "No places found.";
      results.appendChild(none);
      return;
    }
    for (const place of places) {
      const item = document.createElement("li");
      const add = document.createElement("button");
      add.type = "button";
      add.className = "secondary small";
      add.textContent = "Add";
      add.addEventListener("click", () => {
        addPlace(place);
        results.replaceChildren();
        searchBox.value = "";
      });
      let text = " " + describePlace(place);
      if (place.matched_name) text += " (matched on " + place.matched_name + ")";
      if (place.place_type) text += " - " + place.place_type;
      item.append(add, text);
      results.appendChild(item);
    }
  }

  async function search() {
    const text = searchBox.value.trim();
    if (!text) {
      results.replaceChildren();
      return;
    }
    const response = await fetch(picker.dataset.searchUrl + "?name=" + encodeURIComponent(text));
    if (response.ok) showResults(await response.json());
  }

  searchBox.addEventListener("input", () => {
    clearTimeout(timer);
    timer = setTimeout(search, 250);
  });
  searchBox.addEventListener("keydown", (event) => {
    if (event.key === "Enter") event.preventDefault();
  });
  chosen.addEventListener("click", (event) => {
    if (event.target.classList.contains("remove-place")) event.target.closest("li").remove();
  });
})();
