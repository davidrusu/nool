import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
ink, dim, faint, accent, warm, panel = "#1f1b17", "#675f57", "#bbb3a8", "#08776a", "#e0662a", "#fffefc"
plt.rcParams.update({"font.family": "Helvetica Neue", "font.size": 13, "text.color": ink,
                     "axes.edgecolor": faint, "axes.labelcolor": dim, "xtick.color": dim, "ytick.color": dim})

# 1. Timeline: eras and turning points. The scale stretches 4x after 1900, where events crowd.
def X(year): return year if year <= 1900 else 1900 + (year - 1900) * 4
eras = [(1300, 1507, "Kingdom of Hormuz", "#dcf4ee"), (1507, 1622, "Portuguese", "#fde7e5"),
        (1622, 1820, "Safavid era", "#fff1cf"), (1820, 1971, "British treaty system", "#e8e3da"),
        (1971, 2026, "Independent states", "#dfeef0")]
events = [(1300, "Court moves to Jarun island", 1, "center"), (1507, "Albuquerque takes Hormuz", 2, "center"),
          (1622, "Anglo-Persian capture", 1, "center"), (1820, "General Maritime Treaty", 2, "center"),
          (1971, "British withdrawal;\nIran takes the Tunbs, Abu Musa", 1, "right"), (1984, "Tanker War begins", 2, "right"),
          (1988, "Praying Mantis; Iran Air 655", 3, "center"), (2019, "Tanker attacks & seizures", 1, "left")]
fig, ax = plt.subplots(figsize=(12, 4.8), dpi=150)
fig.patch.set_facecolor(panel); ax.set_facecolor(panel)
for a, b, name, c in eras:
    ax.fill_between([X(a), X(b)], 0.12, 0.58, color=c, lw=0)
    ax.text((X(a) + X(b)) / 2, 0.35, name, ha="center", va="center", fontsize=9.5, color=dim)
ax.axhline(0.8, color=faint, lw=1.2)
for year, text, level, ha in events:
    x, y = X(year), 0.8 + 0.9 * level
    color = accent if year < 1971 else warm
    ax.plot([x, x], [0.8, y - 0.1], color=color, lw=1.4)
    ax.plot(x, 0.8, "o", color=color, ms=7)
    dx = {"right": 8, "left": -8, "center": 0}[ha]
    ax.text(x + dx, y, f"{year}\n{text}", ha=ha, va="bottom", fontsize=10.5, linespacing=1.3)
ax.plot([1900, 1900], [0.12, 0.58], color=panel, lw=3)
ax.set_xlim(1270, X(2030)); ax.set_ylim(0, 4.9)
ticks = [1300, 1400, 1500, 1600, 1700, 1800, 1900, 1950, 2000]
ax.set_xticks([X(t) for t in ticks]); ax.set_xticklabels([str(t) for t in ticks])
ax.set_yticks([])
for s_ in ("left", "right", "top"): ax.spines[s_].set_visible(False)
ax.set_title("Seven centuries at the strait", loc="left", fontsize=17, fontweight="bold", pad=26)
ax.text(0, 1.02, "time runs 4x wider after 1900, where events crowd", transform=ax.transAxes, fontsize=10, color=dim)
fig.tight_layout(); fig.savefig("/tmp/bc042/report/hormuz-timeline.png", facecolor=panel)

# 2. Today's flow versus the pipelines that can bypass the strait.
fig, ax = plt.subplots(figsize=(10, 4.2), dpi=150)
fig.patch.set_facecolor(panel); ax.set_facecolor(panel)
names = ["Oil through the strait", "Saudi East-West pipeline\n(to Yanbu, Red Sea)", "UAE Habshan-Fujairah\npipeline"]
vals = [20, 5, 1.5]
bars = ax.barh(names[::-1], vals[::-1], color=[faint, faint, accent][::-1] if False else ["#91887e", "#91887e", accent], height=0.55)
for b, v in zip(bars, vals[::-1]):
    ax.text(v + 0.3, b.get_y() + b.get_height() / 2, f"≈{v:g} million b/d", va="center", fontsize=12)
ax.set_xlim(0, 25); ax.set_xlabel("million barrels per day (approximate)")
for s in ("right", "top", "left"): ax.spines[s].set_visible(False)
ax.tick_params(axis="y", length=0)
ax.set_title("No easy way around", loc="left", fontsize=17, fontweight="bold", pad=12)
fig.text(0.01, 0.01, "Approximate figures after US EIA estimates (2023-24): flow is about a fifth of world oil consumption; "
         "bypass figures are pipeline capacity, much of it already in use.", fontsize=9, color=dim)
fig.tight_layout(rect=(0, 0.05, 1, 1)); fig.savefig("/tmp/bc042/report/hormuz-bypass.png", facecolor=panel)
