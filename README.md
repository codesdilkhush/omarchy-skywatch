# Skywatch for Omarchy

Live global and country-wise flight records on a rotatable 3D globe in your Omarchy status bar, powered by [OpenSky Network](https://opensky-network.org/) and [adsb.lol](https://adsb.lol/) (no API key or external libraries required).

![Skywatch preview](preview.png)

## Features

- **Rotatable 3D Globe** — Drag to rotate with smooth momentum, scroll or use `+` / `-` to zoom, with country border lines, country names, graticule grid, Equator/Tropics, and ocean & sea details.
- **Whole-Country Selection** — Click any country on the globe (e.g., India, United States, France) to highlight the entire country and display all live flights across that whole country (both in its airspace and registered to it), or double-click a country to zoom right into it.
- **Global Live Data & Disk Cache** — Opens with worldwide live traffic across every country via OpenSky Network (`states/all`) enriched with `adsb.lol` military data and cached atomically in `~/.cache/codesdilkhush.skywatch/flights.json` for instant reopening.
- **Altitude-Colored Flight Icons** — Live aircraft plotted at their real-time coordinates and headings, color-coded by altitude from orange (low) through green and blue to purple (high).
- **Hover & Click Telemetry Pop-ups** — Hover or click any aircraft icon to show a compact pop-up with callsign, country, aircraft type, route (when available), altitude, ground speed, heading, vertical rate, registration, and squawk.

## Requirements

- Omarchy 4 (Quattro) or later (`omarchy-shell`)
- `python3` (included by default with Omarchy; uses only the Python standard library)

No API key, Node.js, external Python packages, or extra Qt modules are required.

## Install

```bash
omarchy plugin add https://github.com/codesdilkhush/omarchy-skywatch --enable
```

To move the widget in your bar:

```bash
omarchy bar move codesdilkhush.skywatch --section right
```

## Uninstall

```bash
omarchy plugin remove codesdilkhush.skywatch
rm -rf ~/.cache/codesdilkhush.skywatch
```

## Controls

| Action | Mouse | Keyboard (popup open) |
|---|---|---|
| Open / close globe | Left click bar icon | `omarchy-shell codesdilkhush.skywatch toggle` |
| Refresh live flights | Middle click bar icon | `r` |
| Rotate globe | Drag | — |
| Zoom in / out | Scroll wheel | `+` / `-` |
| Reset globe / world view | Click ocean | `0` |
| Inspect flight | Hover or click aircraft icon | — |
| Show whole country flights | Click or double-click country | — |
| Close popup | Click outside | `Esc` |

Optional Hyprland keybinding in `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + SHIFT + F", "Skywatch", "omarchy-shell codesdilkhush.skywatch toggle")
```

## Network & Privacy Disclosure

- Connects only to fixed `https://opensky-network.org/api/states/all` and `https://api.adsb.lol/...` endpoints using Python's standard library (`urllib.request` with TLS verification).
- Caches the latest aircraft snapshot locally under `~/.cache/codesdilkhush.skywatch/flights.json` for instant startup.
- Auto-refresh runs only while the globe popup is open unless you explicitly enable **Background bar refresh** in the bar widget settings.

## Testing

```bash
python3 -m unittest discover -s tests -v
omarchy plugin validate .
```

## License

[MIT](LICENSE)
