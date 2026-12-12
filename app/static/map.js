// Year map: draws the places returned by /api/map for the chosen year and keeps
// the list under the map in step with the markers.
(function () {
  const controls = document.querySelector("[data-map-controls]");
  if (!controls) return;

  const ANKARA = [39.92, 32.85];
  const minYear = parseInt(controls.dataset.minYear, 10);
  const maxYear = parseInt(controls.dataset.maxYear, 10);
  const slider = controls.querySelector("[data-year-slider]");
  const number = controls.querySelector("[data-year-number]");
  const typeSelect = controls.querySelector("[data-type-select]");
  const summary = document.querySelector("[data-summary]");
  const heading = document.querySelector("[data-table-heading]");
  const rows = document.querySelector("[data-place-rows]");
  const emptyNote = document.querySelector("[data-empty]");
  const style = getComputedStyle(document.documentElement);
  const colours = {
    confirmed: style.getPropertyValue("--confirmed").trim(),
    possible: style.getPropertyValue("--possible").trim(),
  };
  const CERTAINTY_LABEL = { confirmed: "confirmed", possible: "possibly active" };

  controls.querySelector("[data-show-button]").hidden = true;

  const map = L.map("place-map").setView(ANKARA, 12);
  L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
    maxZoom: 19,
    attribution: "&copy; OpenStreetMap contributors",
  }).addTo(map);
  const markers = L.layerGroup().addTo(map);

  let timer = null;
  let latestRequest = 0;

  function currentYear() {
    const year = parseInt(number.value, 10);
    return Number.isFinite(year) ? year : null;
  }

  function setYear(year) {
    const clamped = Math.min(Math.max(year, minYear), maxYear);
    number.value = clamped;
    slider.value = clamped;
    schedule();
  }

  function text(tag, content, className) {
    const element = document.createElement(tag);
    element.textContent = content;
    if (className) element.className = className;
    return element;
  }

  // Places that share exact coordinates are spread on a small circle around
  // them (about 15 m), in the order the query returned them, so each stays
  // clickable.
  function drawPositions(places) {
    const seen = new Map();
    return places.map((place) => {
      const key = place.latitude + "," + place.longitude;
      const index = seen.get(key) || 0;
      seen.set(key, index + 1);
      if (index === 0) return [place.latitude, place.longitude];
      const angle = index * 2.4;
      const radius = 0.00014 * Math.ceil(index / 6);
      return [
        place.latitude + radius * Math.sin(angle),
        place.longitude + radius * Math.cos(angle) * 1.3,
      ];
    });
  }

  function popup(place, year) {
    const box = document.createElement("div");
    const title = document.createElement("strong");
    const link = document.createElement("a");
    link.href = "/places/" + place.place_id;
    link.textContent = place.name || "Place " + place.place_id;
    title.appendChild(link);
    box.appendChild(title);
    if (place.place_type) box.appendChild(text("div", place.place_type));
    // An address text that only repeats the neighbourhood's name is not shown twice.
    const sameAsNeighbourhood = place.address_text && place.neighbourhood
      && place.address_text.trim().toLowerCase() === place.neighbourhood.trim().toLowerCase();
    if (place.address_text && !sameAsNeighbourhood) box.appendChild(text("div", place.address_text));
    if (place.neighbourhood) box.appendChild(text("div", place.neighbourhood + ", " + place.district));
    box.appendChild(text("div", (place.certainty === "confirmed" ? "Confirmed in " : "Possibly active in ") + year));
    return box;
  }

  function drawMarkers(places, year) {
    markers.clearLayers();
    const positions = drawPositions(places);
    places.forEach((place, index) => {
      const colour = colours[place.certainty];
      const confirmed = place.certainty === "confirmed";
      L.circleMarker(positions[index], {
        radius: 8,
        color: colour,
        weight: 2,
        fillColor: colour,
        fillOpacity: confirmed ? 0.85 : 0,
        dashArray: confirmed ? null : "3 3",
      }).bindPopup(popup(place, year)).addTo(markers);
    });
  }

  function drawList(places) {
    rows.replaceChildren();
    places.forEach((place) => {
      const row = document.createElement("tr");
      const nameCell = document.createElement("td");
      const link = document.createElement("a");
      link.href = "/places/" + place.place_id;
      link.textContent = place.name || "Place " + place.place_id;
      nameCell.appendChild(link);
      const certainty = text("span", CERTAINTY_LABEL[place.certainty], "badge badge-" + place.certainty);
      const certaintyCell = document.createElement("td");
      certaintyCell.appendChild(certainty);
      const neighbourhood = place.neighbourhood ? place.neighbourhood + ", " + place.district : "";
      row.append(nameCell, text("td", place.place_type || ""), text("td", place.address_text || ""),
                 text("td", neighbourhood), certaintyCell);
      rows.appendChild(row);
    });
    emptyNote.hidden = places.length > 0;
  }

  function schedule() {
    clearTimeout(timer);
    timer = setTimeout(load, 150);
  }

  async function load() {
    const year = currentYear();
    if (year === null) return;
    const query = new URLSearchParams({ year: year });
    if (typeSelect.value) query.set("type", typeSelect.value);
    const request = ++latestRequest;
    const response = await fetch(controls.dataset.api + "?" + query);
    if (!response.ok || request !== latestRequest) return;
    const data = await response.json();
    drawMarkers(data.places, data.year);
    drawList(data.places);
    summary.textContent = data.confirmed + " confirmed, " + data.possible
      + " possibly active in " + data.year;
    heading.textContent = "Places in " + data.year;
    history.replaceState(null, "", "?" + query);
  }

  slider.addEventListener("input", () => setYear(parseInt(slider.value, 10)));
  number.addEventListener("input", () => {
    const year = currentYear();
    if (year !== null) {
      slider.value = Math.min(Math.max(year, minYear), maxYear);
      schedule();
    }
  });
  typeSelect.addEventListener("change", schedule);
  controls.querySelectorAll("[data-year-step]").forEach((button) => {
    button.addEventListener("click", () => {
      const year = currentYear();
      setYear((year === null ? parseInt(slider.value, 10) : year) + parseInt(button.dataset.yearStep, 10));
    });
  });
  controls.addEventListener("submit", (event) => {
    event.preventDefault();
    load();
  });

  load();
})();
