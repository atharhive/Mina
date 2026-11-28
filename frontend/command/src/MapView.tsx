/** The unresolved incidents on an OpenStreetMap street map. Loaded only when a responder asks:
 * until then nothing is requested from another server. The list beside it holds everything the
 * map shows, for the keyboard and for when the map pictures cannot be fetched. */
import { STATUS, type Incident } from "@mina/shared";
import L from "leaflet";
import "leaflet/dist/leaflet.css";
import { useEffect, useRef, useState } from "react";
import { CATEGORY_TEXT, STATUS_TEXT } from "./text";

/** Never wider than a city: wider views would draw national borders, which OpenStreetMap does
 * not show as India's official maps do. */
const MIN_ZOOM = 10;
const TILES = "https://tile.openstreetmap.org/{z}/{x}/{y}.png";
const colour = (name: string) => getComputedStyle(document.documentElement).getPropertyValue(`--color-${name}`).trim();

export type Placed = Incident & { lat: number; lon: number };

export default function MapView({ incidents, selected, onSelect }: { incidents: Placed[]; selected: number | undefined; onSelect: (id: number) => void }) {
  const box = useRef<HTMLDivElement>(null);
  const map = useRef<{ view: L.Map; dots: L.LayerGroup; framed: boolean } | null>(null);
  const [blank, setBlank] = useState(false);

  useEffect(() => {
    const view = L.map(box.current!, { preferCanvas: true, minZoom: MIN_ZOOM, maxZoom: 18 });
    // OpenStreetMap asks to be told which site is asking: our address only, never the page
    L.tileLayer(TILES, { referrerPolicy: "origin", attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors' })
      .on("tileerror", () => setBlank(true)).on("tileload", () => setBlank(false)).addTo(view);
    map.current = { view, dots: L.layerGroup().addTo(view), framed: false };
    return () => { view.remove(); map.current = null; };
  }, []);

  useEffect(() => {
    const shown = map.current;
    if (!shown || incidents.length === 0) return;
    const at = (i: Placed): L.LatLngTuple => [i.lat / 1e5, i.lon / 1e5];
    if (!shown.framed) {                       // once: later arrivals must not move the map under the reader
      shown.view.fitBounds(L.latLngBounds(incidents.map(at)), { padding: [30, 30], maxZoom: 15 });
      shown.framed = true;
    }
    shown.dots.clearLayers();
    for (const i of incidents) {
      const chosen = i.id === selected;
      L.circleMarker(at(i), { radius: chosen ? 11 : 8, weight: chosen ? 4 : 2, color: chosen ? colour("ink") : colour("card"),
        fillColor: colour(i.status === STATUS.open ? "alarm" : "wait"), fillOpacity: 1 })
        .bindTooltip(`${CATEGORY_TEXT[i.category]}, ${STATUS_TEXT[i.status]!.toLowerCase()}`)
        .on("click", () => onSelect(i.id)).addTo(shown.dots);
    }
    const focus = incidents.find((i) => i.id === selected);
    if (focus && !shown.view.getBounds().contains(at(focus))) shown.view.panTo(at(focus));
  }, [incidents, selected, onSelect]);

  return (
    <>
      {/* isolate: the map's own layers stay under the rest of the page */}
      <div ref={box} role="group" aria-label="Street map of unresolved incidents" className="isolate aspect-5/3 w-full border border-ink" />
      {blank && <p role="status" className="text-sm font-semibold text-wait">Map pictures need the internet. The dots are still in the right places.</p>}
    </>
  );
}
