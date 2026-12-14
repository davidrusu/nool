#include "dag_layout.hpp"
#include "util.hpp"

#include <graphviz/gvc.h>
#include <graphviz/gvplugin.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <string>
#include <vector>

// The two plugins the static graphviz build links in (nix/graphviz-static.nix): dot's
// layout, and the core renderers, whose "dot" output writes the positions back as
// attributes.
extern "C" {
extern gvplugin_library_t gvplugin_dot_layout_LTX_library;
extern gvplugin_library_t gvplugin_core_LTX_library;
}

namespace hwui {
namespace {

namespace hw = ::hashweb;
namespace ui = ::hashweb_ui;

lt_symlist_t kBuiltins[] = {
    {"gvplugin_dot_layout_LTX_library", &gvplugin_dot_layout_LTX_library},
    {"gvplugin_core_LTX_library", &gvplugin_core_LTX_library},
    {nullptr, nullptr},
};

// Graphviz keeps global state (its context, error buffers): one layout at a time.
std::mutex g_gv_mu;

// Node sizes (inches, graphviz's unit): a pill wide enough for a short label.
constexpr double kNodeH = 0.26;
constexpr double kNodeMinW = 0.34;
constexpr double kCharW = 6.6 / 72.0;
constexpr std::size_t kLabelChars = 14;
// A typing run shows more of its text: it stands for many ops.
constexpr std::size_t kRunChars = 26;

std::size_t utf8_len(const std::string& s) {
    std::size_t n = 0;
    for (unsigned char c : s) n += (c & 0xC0) != 0x80;
    return n;
}

double node_width(const hw::Kb_dag_node& n) {
    const bool run = n.count && *n.count > 1;
    const std::size_t chars = std::min(utf8_len(n.label), run ? kRunChars : kLabelChars);
    return std::max(kNodeMinW, static_cast<double>(chars) * kCharW + 12.0 / 72.0);
}

struct Pt {
    double x = 0, y = 0;
};

// "x,y x,y ..." (an edge's spline; "s,"/"e," arrow endpoints skipped) or one "x,y".
std::vector<Pt> parse_points(const char* s) {
    std::vector<Pt> out;
    if (!s) return out;
    const char* p = s;
    while (*p) {
        while (*p == ' ' || *p == '\n' || *p == '\\') ++p;
        if (!*p) break;
        const bool endpoint = (p[0] == 'e' || p[0] == 's') && p[1] == ',';
        if (endpoint) p += 2;
        char* end = nullptr;
        const double x = std::strtod(p, &end);
        if (end == p || *end != ',') break;
        p = end + 1;
        const double y = std::strtod(p, &end);
        if (end == p) break;
        p = end;
        if (!endpoint) out.push_back({x, y});
    }
    return out;
}

// "llx,lly,urx,ury".
bool parse_box(const char* s, double (&b)[4]) {
    return s && std::sscanf(s, "%lf,%lf,%lf,%lf", &b[0], &b[1], &b[2], &b[3]) == 4;
}

std::uint32_t pt(double v) { return v <= 0 ? 0u : static_cast<std::uint32_t>(std::lround(v)); }

char* cs(const char* s) { return const_cast<char*>(s); }

struct Edge {
    Agedge_t* e = nullptr;
    std::uint32_t from = 0, to = 0;
    ui::Dag_edge_Kind kind{};
    bool from_is_head = true;  // the op is the edge's head: reverse the spline
};

// A graph, closed on every path out.
struct Graph {
    GVC_t* gvc;
    Agraph_t* g;
    bool laid_out = false;
    Graph() : gvc(gvContextPlugins(kBuiltins, 0)), g(agopen(cs("dag"), Agdirected, nullptr)) {}
    ~Graph() {
        if (laid_out) gvFreeLayout(gvc, g);
        agclose(g);
        gvFreeContext(gvc);
    }
    Graph(const Graph&) = delete;
    Graph& operator=(const Graph&) = delete;
};

}  // namespace

std::optional<ui::Dag> layout_dag(const hw::Kb_dag& in, std::string& error) {
    std::lock_guard<std::mutex> lock(g_gv_mu);
    Graph gr;
    Agraph_t* g = gr.g;
    const std::size_t n_nodes = in.nodes.size(), n_objs = in.objects.size();

    agattr(g, AGRAPH, cs("rankdir"), cs("LR"));
    agattr(g, AGRAPH, cs("newrank"), cs("true"));
    agattr(g, AGRAPH, cs("compound"), cs("true"));
    agattr(g, AGRAPH, cs("nodesep"), cs("0.12"));
    agattr(g, AGRAPH, cs("ranksep"), cs("0.22"));
    agattr(g, AGRAPH, cs("pad"), cs("0.25"));
    agattr(g, AGRAPH, cs("fontname"), cs("Courier"));
    agattr(g, AGRAPH, cs("fontsize"), cs("10"));
    agattr(g, AGRAPH, cs("labeljust"), cs("l"));
    agattr(g, AGRAPH, cs("margin"), cs("10"));
    agattr(g, AGRAPH, cs("label"), cs(""));
    if (n_nodes > 600) {
        // Bound dot's crossing minimisation on big pages.
        agattr(g, AGRAPH, cs("mclimit"), cs("0.3"));
        agattr(g, AGRAPH, cs("nslimit"), cs("4"));
        agattr(g, AGRAPH, cs("nslimit1"), cs("4"));
    }
    agattr(g, AGNODE, cs("shape"), cs("box"));
    agattr(g, AGNODE, cs("fixedsize"), cs("true"));
    agattr(g, AGNODE, cs("label"), cs(""));
    agattr(g, AGNODE, cs("height"), cs("0.26"));
    agattr(g, AGNODE, cs("width"), cs("0.34"));
    agattr(g, AGEDGE, cs("dir"), cs("none"));
    agattr(g, AGEDGE, cs("lhead"), cs(""));
    agattr(g, AGEDGE, cs("weight"), cs("1"));

    // A cluster per object with ops: an object never written (a new cell, an empty block)
    // has nothing to draw, and graphviz would park its empty box in a corner.
    std::vector<bool> has_ops(n_objs, false);
    for (const auto& n : in.nodes)
        if (n.obj < n_objs) has_ops[n.obj] = true;
    std::vector<Agraph_t*> clusters(n_objs, nullptr);
    for (std::size_t o = 0; o < n_objs; ++o) {
        if (!has_ops[o]) continue;
        const std::string name = "cluster_" + std::to_string(o);
        clusters[o] = agsubg(g, cs(name.c_str()), 1);
        agset(clusters[o], cs("label"), cs(in.objects[o].label.c_str()));
    }
    std::vector<Agnode_t*> nodes(n_nodes);
    std::vector<std::int64_t> first_of(n_objs, -1);
    char buf[32];
    for (std::size_t i = 0; i < n_nodes; ++i) {
        const auto& n = in.nodes[i];
        if (n.obj >= n_objs) {
            error = "dag node outside its objects";
            return std::nullopt;
        }
        std::snprintf(buf, sizeof buf, "n%zu", i);
        nodes[i] = agnode(clusters[n.obj], buf, 1);
        std::snprintf(buf, sizeof buf, "%.3f", node_width(n));
        agset(nodes[i], cs("width"), buf);
        if (first_of[n.obj] < 0) first_of[n.obj] = static_cast<std::int64_t>(i);
    }

    // Layout edges run old to new (dependency to dependent), so time flows left to right.
    std::vector<Edge> edges;
    std::size_t k = 0;
    auto add = [&](std::size_t tail, std::size_t head, std::uint32_t from, std::uint32_t to,
                   ui::Dag_edge_Kind kind, bool from_is_head) -> Agedge_t* {
        std::snprintf(buf, sizeof buf, "e%zu", k++);
        Agedge_t* e = agedge(g, nodes[tail], nodes[head], buf, 1);
        edges.push_back({e, from, to, kind, from_is_head});
        return e;
    };
    for (std::size_t i = 0; i < n_nodes; ++i) {
        const auto& n = in.nodes[i];
        const auto from = static_cast<std::uint32_t>(i);
        for (auto p : n.pins)
            if (p < n_nodes && p != i) add(p, i, from, p, ui::Dag_edge_Kind::Pin, true);
        for (auto r : n.named)
            if (r < n_nodes && r != i) {
                Agedge_t* e = add(r, i, from, r, ui::Dag_edge_Kind::Ref, true);
                agset(e, cs("weight"), cs("2"));
            }
        if (n.places && *n.places < n_nodes && *n.places != i)
            add(*n.places, i, from, *n.places, ui::Dag_edge_Kind::Places, true);
        if (n.opens && *n.opens < n_objs && first_of[*n.opens] >= 0 && *n.opens != n.obj) {
            const auto head = static_cast<std::size_t>(first_of[*n.opens]);
            Agedge_t* e = add(i, head, from, *n.opens, ui::Dag_edge_Kind::Opens, false);
            const std::string lhead = "cluster_" + std::to_string(*n.opens);
            agset(e, cs("lhead"), cs(lhead.c_str()));
        }
    }

    if (gvLayout(gr.gvc, g, "dot") != 0) {
        error = "graphviz could not lay out the DAG";
        return std::nullopt;
    }
    gr.laid_out = true;
    // Rendering to "dot" writes the layout back as attributes (pos, bb, lp).
    char* out = nullptr;
    unsigned int out_len = 0;
    if (gvRenderData(gr.gvc, g, "dot", &out, &out_len) != 0) {
        error = "graphviz could not render the DAG";
        return std::nullopt;
    }
    gvFreeRenderData(out);

    double bb[4] = {0, 0, 0, 0};
    parse_box(agget(g, cs("bb")), bb);
    const double H = bb[3];
    auto fy = [H](double y) { return H - y; };

    ui::Dag dag;
    dag.width = pt(bb[2]);
    dag.height = pt(bb[3]);
    dag.total = in.total;
    dag.truncated = in.truncated;
    dag.objects.reserve(n_objs);
    for (std::size_t o = 0; o < n_objs; ++o) {
        ui::Dag_object d;
        d.obj = hex(in.objects[o].obj);
        d.layer = in.objects[o].layer;
        d.label = in.objects[o].label;
        double b[4];
        if (clusters[o] && parse_box(agget(clusters[o], cs("bb")), b)) {
            d.x = pt(b[0]);
            d.y = pt(fy(b[3]));
            d.w = pt(b[2] - b[0]);
            d.h = pt(b[3] - b[1]);
        }
        const auto lp = clusters[o] ? parse_points(agget(clusters[o], cs("lp"))) : std::vector<Pt>{};
        if (!lp.empty()) {
            d.label_x = pt(lp[0].x);
            d.label_y = pt(fy(lp[0].y));
        }
        dag.objects.push_back(std::move(d));
    }
    dag.nodes.reserve(n_nodes);
    for (std::size_t i = 0; i < n_nodes; ++i) {
        const auto& n = in.nodes[i];
        ui::Dag_node d;
        d.id = hex(n.id);
        d.obj = n.obj;
        d.layer = n.layer;
        d.op = n.op;
        d.label = n.label;
        d.count = n.count;
        const auto p = parse_points(agget(nodes[i], cs("pos")));
        if (!p.empty()) {
            d.x = pt(p[0].x);
            d.y = pt(fy(p[0].y));
        }
        d.w = pt(node_width(n) * 72.0);
        d.h = pt(kNodeH * 72.0);
        dag.nodes.push_back(std::move(d));
    }
    dag.edges.reserve(edges.size());
    for (const auto& e : edges) {
        auto pts = parse_points(agget(e.e, cs("pos")));
        if (pts.size() < 4) continue;
        if (e.from_is_head) std::reverse(pts.begin(), pts.end());
        ui::Dag_edge d;
        d.from = e.from;
        d.to = e.to;
        d.kind = e.kind;
        d.path.reserve(pts.size() * 2);
        for (const auto& q : pts) {
            d.path.push_back(pt(q.x));
            d.path.push_back(pt(fy(q.y)));
        }
        dag.edges.push_back(std::move(d));
    }
    return dag;
}

}  // namespace hwui
