// Coordinate picker: a small Leaflet map next to the latitude and longitude
// inputs. Clicking the map fills the inputs; typing coordinates moves the marker.
(function () {
  const ANKARA = [39.925, 32.855];

  document.querySelectorAll("[data-coordinate-picker]").forEach((picker) => {
    const latitude = picker.querySelector("[data-latitude]");
    const longitude = picker.querySelector("[data-longitude]");
    const map = L.map(picker.querySelector("[data-picker-map]"));
    let marker = null;

    L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      maxZoom: 19,
      attribution: "&copy; OpenStreetMap contributors",
    }).addTo(map);

    function typedPosition() {
      const lat = parseFloat(latitude.value);
      const lng = parseFloat(longitude.value);
      const valid = Number.isFinite(lat) && Number.isFinite(lng)
        && Math.abs(lat) <= 90 && Math.abs(lng) <= 180;
      return valid ? [lat, lng] : null;
    }

    function place(position) {
      if (marker) {
        marker.setLatLng(position);
      } else {
        marker = L.marker(position).addTo(map);
      }
    }

    const start = typedPosition();
    if (start) {
      place(start);
      map.setView(start, 16);
    } else {
      map.setView(ANKARA, 13);
    }

    map.on("click", (event) => {
      latitude.value = event.latlng.lat.toFixed(6);
      longitude.value = event.latlng.lng.toFixed(6);
      place(event.latlng);
    });

    [latitude, longitude].forEach((input) => {
      input.addEventListener("input", () => {
        const position = typedPosition();
        if (position) {
          place(position);
          map.panTo(position);
        }
      });
    });
  });
})();
