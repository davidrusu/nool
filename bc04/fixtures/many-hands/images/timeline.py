import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
ev = [
 (1989, "GROVE / dOPT\n(Ellis & Gibbs)", "ot"),
 (1995, "Jupiter\n(client-server OT)", "ot"),
 (1998, "GOT, TP1/TP2\n(Sun et al.; Ressel)", "ot"),
 (2006, "WOOT\n(Oster et al.)", "crdt"),
 (2009, "Google Wave (OT)\nLogoot, Treedoc", "both"),
 (2011, "CRDTs named\n(Shapiro et al.); RGA", "crdt"),
 (2015, "Yjs / YATA", "crdt"),
 (2017, "Automerge", "crdt"),
 (2019, "Local-first\nsoftware essay", "crdt"),
 (2023, "Fugue: minimal\ninterleaving", "crdt"),
]
col = {"ot": "#c8553d", "crdt": "#1f7a6d", "both": "#8a6fb0"}
fig, ax = plt.subplots(figsize=(10, 3.4), dpi=150)
ax.axhline(0, color="#999", lw=1)
for i, (y, label, k) in enumerate(ev):
    h = [1.0, -1.0, 1.7, -1.7][i % 4]
    ax.plot([y, y], [0, h * 0.85], color=col[k], lw=1.2)
    ax.plot(y, 0, "o", color=col[k], ms=5)
    ax.text(y, h, label, ha="center", va="center", fontsize=7.5, color="#222")
ax.set_xlim(1986, 2026); ax.set_ylim(-2.4, 2.4)
ax.set_yticks([]); [ax.spines[s].set_visible(False) for s in ("left", "right", "top")]
ax.spines["bottom"].set_visible(False)
ax.set_xticks(range(1990, 2026, 5)); ax.tick_params(labelsize=8, length=0)
from matplotlib.lines import Line2D
ax.legend(handles=[Line2D([], [], marker="o", ls="", color=col["ot"], label="operational transformation"),
                   Line2D([], [], marker="o", ls="", color=col["crdt"], label="CRDTs")],
          loc="lower left", fontsize=7.5, frameon=False)
ax.set_title("Three decades of convergent editing", loc="left", fontsize=10, fontweight="bold")
fig.tight_layout(); fig.savefig("/tmp/bc042/report2/collab-timeline.png", facecolor="white")
