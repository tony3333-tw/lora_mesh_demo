// The map. Erlang (or LFE) decides what is on it: live.yaws gives a
// hidden list, one <li> for each node that has a position:
//
//   <ul id="places" hidden>
//     <li data-id="!0d0d0d0d" data-lat="24.147733" data-lon="120.673622">Tracker</li>
//
// This file only makes the pins on the map the same as that list, once
// at the start and again each time htmx has brought a new one.

// The pictures come from OpenStreetMap, over the internet. They ask us to
// show their name.
const map = L.map("map").setView([0, 0], 1);

L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
    maxZoom: 19,
    attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>'
}).addTo(map);

// node id -> its pin
const pins = new Map();

// names go to different sides, so two nodes close together can be read
const sides = [
    {direction: "right", offset: [10, 0]},
    {direction: "left", offset: [-10, 0]},
    {direction: "top", offset: [0, -10]},
    {direction: "bottom", offset: [0, 10]}
];

function showPlaces() {
    const places = document.querySelectorAll("#places li");
    const seen = new Set();
    const first = pins.size === 0;
    for (const place of places) {
        seen.add(place.dataset.id);
        showPlace(place);
    }
    for (const [id, pin] of pins) {
        if (!seen.has(id)) {
            pin.remove();
            pins.delete(id);
        }
    }
    // show all nodes the first time; after that the view is yours
    if (first && pins.size > 0) {
        const all = L.featureGroup([...pins.values()]);
        map.fitBounds(all.getBounds(), {padding: [60, 60], maxZoom: 16});
    }
}

// a new pin, or the old one moved and renamed
function showPlace(place) {
    const id = place.dataset.id;
    const where = [Number(place.dataset.lat), Number(place.dataset.lon)];
    let pin = pins.get(id);
    if (pin === undefined) {
        const side = sides[pins.size % sides.length];
        pin = L.circleMarker(where, {className: "pin", radius: 8});
        pin.bindTooltip("", {...side, permanent: true, className: "pin-name"});
        pin.addTo(map);
        pins.set(id, pin);
    }
    pin.setLatLng(where);
    // as text, never as HTML: a name comes from a radio and can be anything
    pin.setTooltipContent(document.createTextNode(place.textContent));
}

showPlaces();
document.body.addEventListener("htmx:afterSwap", showPlaces);
