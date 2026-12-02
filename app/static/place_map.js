// Place page map: one marker per address with coordinates; the popup shows
// the address and the period it applied.
(function () {
  document.querySelectorAll("[data-place-map]").forEach((element) => {
    const markers = JSON.parse(element.dataset.markers);
    const map = L.map(element);

    L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      maxZoom: 19,
      attribution: "&copy; OpenStreetMap contributors",
    }).addTo(map);

    const positions = markers.map((item) => {
      const popup = document.createElement("div");
      const label = document.createElement("strong");
      label.textContent = item.label;
      popup.append(label, document.createElement("br"), item.period);
      const position = [item.lat, item.lng];
      L.marker(position).addTo(map).bindPopup(popup);
      return position;
    });

    if (positions.length === 1) {
      map.setView(positions[0], 16);
    } else {
      map.fitBounds(positions, { padding: [24, 24], maxZoom: 16 });
    }
  });
})();
