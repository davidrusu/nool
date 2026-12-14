# Schematic map of the Strait of Hormuz (equirectangular, approximate coordinates).
LON0, LAT1, S = 54.5, 27.4, 400
W, H = 1200, 900
def P(lon, lat): return ((lon - LON0) * S, (LAT1 - lat) * S)
def path(pts, close=True):
    d = "M" + " L".join(f"{x:.1f},{y:.1f}" for x, y in (P(*p) for p in pts))
    return d + (" Z" if close else "")
def smooth(pts):
    xy = [P(*p) for p in pts]
    d = f"M{xy[0][0]:.1f},{xy[0][1]:.1f}"
    for i in range(1, len(xy) - 1):
        mx, my = (xy[i][0] + xy[i+1][0]) / 2, (xy[i][1] + xy[i+1][1]) / 2
        d += f" Q{xy[i][0]:.1f},{xy[i][1]:.1f} {mx:.1f},{my:.1f}"
    d += f" L{xy[-1][0]:.1f},{xy[-1][1]:.1f}"
    return d
iran = [(54.5,27.4),(54.5,26.72),(54.88,26.56),(55.15,26.78),(55.6,26.95),(55.95,27.06),(56.27,27.18),(56.55,27.15),(56.85,27.12),(57.05,26.85),(57.15,26.45),(57.3,26.05),(57.5,25.8),(57.5,27.4)]
arabia = [(54.5,25.15),(54.5,24.9),(55.27,25.2),(55.55,25.5),(55.95,25.75),(56.05,25.95),(56.15,26.1),(56.22,26.2),(56.28,26.33),(56.36,26.4),(56.43,26.33),(56.43,26.2),(56.38,26.0),(56.33,25.8),(56.28,25.6),(56.35,25.3),(56.36,25.15),(56.4,24.8),(54.5,24.8)]
qeshm = [(55.28,26.55),(55.6,26.63),(55.9,26.75),(56.15,26.85),(56.3,26.96),(56.22,27.0),(55.9,26.9),(55.6,26.8),(55.35,26.7)]
islands = {"Hormuz": (56.46,27.06,.045), "Larak": (56.36,26.86,.035), "Greater Tunb": (55.31,26.26,.03),
           "Lesser Tunb": (55.15,26.24,.02), "Abu Musa": (55.03,25.88,.035), "Quoin Is.": (56.5,26.5,.02)}
land, water, ink, dim, accent, warm = "#f3efe7", "#dfeef0", "#1f1b17", "#675f57", "#08776a", "#e0662a"
o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="Helvetica Neue, Helvetica, Arial, sans-serif">',
     f'<rect width="{W}" height="{H}" fill="{water}"/>']
for poly in (iran, arabia, qeshm):
    o.append(f'<path d="{path(poly)}" fill="{land}" stroke="#b9b0a2" stroke-width="1.5"/>')
for name, (lon, lat, r) in islands.items():
    x, y = P(lon, lat); o.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{r*S:.1f}" fill="{land}" stroke="#b9b0a2" stroke-width="1.5"/>')
# shipping lanes (schematic traffic separation scheme)
lane_a = [(57.45,25.95),(57.0,26.2),(56.72,26.42),(56.5,26.6),(56.2,26.62),(55.8,26.45),(55.45,26.17),(55.1,26.1),(54.5,26.02)]
lane_b = [(57.45,25.85),(56.95,26.1),(56.65,26.33),(56.5,26.48),(56.2,26.52),(55.82,26.35),(55.5,26.07),(55.1,26.0),(54.5,25.92)]
for lane in (lane_a, lane_b):
    o.append(f'<path d="{smooth(lane)}" fill="none" stroke="{accent}" stroke-width="3" stroke-dasharray="14 8" stroke-linecap="round"/>')
# narrowest crossing: Larak to the Musandam tip
(x1, y1), (x2, y2) = P(56.38,26.83), P(56.37,26.41)
o.append(f'<line x1="{x1:.1f}" y1="{y1:.1f}" x2="{x2:.1f}" y2="{y2:.1f}" stroke="{warm}" stroke-width="3"/>')
for x, y in ((x1, y1), (x2, y2)): o.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="5" fill="{warm}"/>')
def label(lon, lat, text, size=20, fill=ink, weight=400, anchor="middle", italic=False):
    x, y = P(lon, lat)
    style = ' font-style="italic"' if italic else ""
    o.append(f'<text x="{x:.1f}" y="{y:.1f}" font-size="{size}" fill="{fill}" font-weight="{weight}" text-anchor="{anchor}"{style}>{text}</text>')
label(56.0, 27.32, "IRAN", 30, dim, 600, "middle")
label(55.6, 25.3, "UAE", 26, dim, 600)
label(56.05, 25.55, "OMAN", 22, dim, 600, "end")
label(56.05, 25.47, "(Musandam)", 16, dim, 400, "end")
label(54.95, 26.38, "Persian Gulf", 26, "#3f7d86", 400, italic=True)
label(57.05, 25.45, "Gulf of Oman", 26, "#3f7d86", 400, italic=True)
for name, (lon, lat, r) in islands.items():
    dy = {"Lesser Tunb": 0.07, "Quoin Is.": -0.06}.get(name, -r - 0.03)
    anchor = {"Hormuz": "start", "Larak": "end", "Quoin Is.": "start", "Lesser Tunb": "end", "Greater Tunb": "start"}.get(name, "middle")
    dx = {"Hormuz": 0.06, "Larak": -0.05, "Quoin Is.": 0.04, "Lesser Tunb": 0.02, "Greater Tunb": -0.02}.get(name, 0)
    label(lon + dx, lat - dy if dy > 0 else lat + (-dy), name, 16, ink, 500, anchor)
label(55.8, 26.83, "Qeshm", 18, ink, 500)
for name, lon, lat, anchor in (("Bandar Abbas", 56.27, 27.18, "middle"), ("Khasab", 56.25, 26.18, "end")):
    x, y = P(lon, lat); o.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="5" fill="{ink}"/>')
    off = {"middle": (0, -12), "end": (-10, 5), "start": (10, 5)}[anchor]
    o.append(f'<text x="{x+off[0]:.1f}" y="{y+off[1]:.1f}" font-size="17" fill="{ink}" text-anchor="{anchor}">{name}</text>')
x, y = P(56.42, 26.62)
o.append(f'<text x="{x+14:.1f}" y="{y+4:.1f}" font-size="17" fill="{warm}" font-weight="600">≈21 nmi (39 km) at the narrowest</text>')
# legend
o.append(f'<rect x="24" y="24" width="420" height="94" rx="10" fill="#fffefc" fill-opacity="0.92" stroke="#e8e3da"/>')
o.append(f'<line x1="44" y1="52" x2="94" y2="52" stroke="{accent}" stroke-width="3" stroke-dasharray="14 8"/>')
o.append(f'<text x="106" y="58" font-size="16" fill="{ink}">shipping lanes (schematic)</text>')
o.append(f'<line x1="44" y1="84" x2="94" y2="84" stroke="{warm}" stroke-width="3"/>')
o.append(f'<text x="106" y="90" font-size="16" fill="{ink}">narrowest crossing</text>')
o.append(f'<text x="44" y="110" font-size="13" fill="{dim}">Schematic, approximate coastlines. Not for navigation.</text>')
o.append(f'<text x="{W-24}" y="40" font-size="28" fill="{ink}" font-weight="600" text-anchor="end">The Strait of Hormuz</text>')
o.append("</svg>")
open("/tmp/bc042/report/hormuz-map.svg", "w").write("\n".join(o))
