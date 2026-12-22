#include "dag_layout.hpp"

#include <algorithm>
#include <cstdint>
#include <map>
#include <numeric>
#include <set>
#include <utility>
#include <vector>

namespace hwui {
namespace {

namespace hw = ::nool;
namespace ui = ::nool_view;

constexpr std::uint32_t kNone = UINT32_MAX;
// The first level's cell, in points: about one op and the space after it.
constexpr std::uint32_t kCell = 40;

struct Box {
    std::int64_t x0 = INT64_MAX, y0 = INT64_MAX, x1 = INT64_MIN, y1 = INT64_MIN;
    void add(const Box& b) {
        x0 = std::min(x0, b.x0);
        y0 = std::min(y0, b.y0);
        x1 = std::max(x1, b.x1);
        y1 = std::max(y1, b.y1);
    }
};

void push(std::vector<std::uint32_t>& out, const Box& b) {
    for (auto v : {b.x0, b.y0, b.x1 - b.x0, b.y1 - b.y0}) out.push_back(static_cast<std::uint32_t>(std::max<std::int64_t>(0, v)));
}

// Objects made one: a union-find, whose root is the one nearest the page.
struct Rows {
    std::vector<std::uint32_t> up, led;  // led: the object that first leads to it (itself: none)
    std::vector<Box> box;
    std::uint32_t find(std::uint32_t o) {
        while (up[o] != o) o = up[o] = up[up[o]];
        return o;
    }
    std::uint32_t parent(std::uint32_t o) { return find(led[o]); }
    void join(std::uint32_t into, std::uint32_t o) {
        up[o] = into;
        box[into].add(box[o]);
    }
    static std::int64_t tall(Box a, const Box& b) {
        a.add(b);
        return a.y1 - a.y0;
    }
    // Makes one of what belongs together and is no taller than `cell` together: an object and
    // the one that leads to it, or neighbours under the same one.
    void close(std::int64_t cell) {
        for (bool again = true; again;) {
            again = false;
            std::map<std::uint32_t, std::vector<std::uint32_t>> kids;
            // Deepest first: a cell goes into its row before the row into its table.
            for (std::uint32_t o = static_cast<std::uint32_t>(up.size()); o-- > 0;) {
                if (find(o) != o || box[o].x0 == INT64_MAX) continue;
                const auto p = parent(o);
                if (p == o) continue;
                if (box[p].x0 != INT64_MAX && tall(box[p], box[o]) <= cell) {
                    join(p, o);
                    again = true;
                } else {
                    kids[p].push_back(o);
                }
            }
            for (auto& [p, list] : kids) {
                std::sort(list.begin(), list.end(), [&](auto a, auto b) { return std::pair(box[a].y0, a) < std::pair(box[b].y0, b); });
                std::uint32_t last = kNone;
                for (auto o : list) {
                    if (find(o) != o) continue;
                    if (last != kNone && tall(box[last], box[o]) <= cell) {
                        join(last, o);
                        again = true;
                    } else {
                        last = o;
                    }
                }
            }
        }
    }
};

}  // namespace

void add_levels(const hw::Kb_dag& in, ui::Dag& dag, std::uint32_t from_cell) {
    const auto n_nodes = static_cast<std::uint32_t>(dag.nodes.size()), n_objs = static_cast<std::uint32_t>(dag.objects.size());
    if (n_nodes == 0) return;
    std::map<std::string, std::uint32_t> layer_ids;
    auto layer_id = [&](const std::string& l) {
        const auto [it, fresh] = layer_ids.emplace(l, static_cast<std::uint32_t>(dag.layers.size()));
        if (fresh) dag.layers.push_back(l);
        return it->second;
    };
    std::vector<std::uint32_t> node_layer(n_nodes), obj_layer(n_objs), first(n_objs, kNone);
    std::vector<Box> box(n_nodes);
    Rows rows;
    rows.up.resize(n_objs);
    std::iota(rows.up.begin(), rows.up.end(), 0u);
    rows.led = rows.up;
    rows.box.resize(n_objs);
    for (std::uint32_t o = 0; o < n_objs; ++o) obj_layer[o] = layer_id(dag.objects[o].layer);
    for (std::uint32_t i = 0; i < n_nodes; ++i) {
        const auto& n = dag.nodes[i];
        node_layer[i] = layer_id(n.layer);
        box[i] = {std::int64_t(n.x) - n.w / 2, std::int64_t(n.y) - n.h / 2, std::int64_t(n.x) + n.w / 2, std::int64_t(n.y) + n.h / 2};
        rows.box[n.obj].add(box[i]);
        if (first[n.obj] == kNone) first[n.obj] = i;
    }
    // Objects are in walk order, what leads to one before it; the body is led to by the page.
    std::vector<bool> known(n_objs, false);
    known[0] = true;
    for (const auto& n : in.nodes)
        if (n.opens && *n.opens < n_objs && !known[*n.opens] && n.obj < *n.opens) {
            rows.led[*n.opens] = n.obj;
            known[*n.opens] = true;
        }
    for (std::uint32_t o = 1; o < n_objs; ++o)
        if (!known[o]) rows.led[o] = 0;

    for (std::uint64_t cell = kCell; cell <= (std::uint64_t{1} << 31); cell *= 2) {
        // At the first level each object is still itself.
        if (cell > kCell) rows.close(static_cast<std::int64_t>(cell));
        // Along an object, what starts in the same stretch of `cell` is one node.
        std::map<std::pair<std::uint32_t, std::uint32_t>, std::uint32_t> ids;
        std::vector<std::uint32_t> of(n_nodes);
        std::vector<Box> boxes;
        std::vector<std::uint32_t> ops;
        std::vector<std::map<std::uint32_t, std::uint32_t>> kinds;
        for (std::uint32_t i = 0; i < n_nodes; ++i) {
            const auto row = rows.find(dag.nodes[i].obj);
            const auto [it, fresh] = ids.emplace(std::pair(row, static_cast<std::uint32_t>(dag.nodes[i].x / cell)), static_cast<std::uint32_t>(boxes.size()));
            if (fresh) {
                boxes.emplace_back();
                ops.push_back(0);
                kinds.emplace_back();
            }
            const auto m = of[i] = it->second;
            boxes[m].add(box[i]);
            ops[m] += dag.nodes[i].count.value_or(1);
            ++kinds[m][node_layer[i]];
        }
        if (cell < from_cell && boxes.size() > 1) continue;
        ui::Dag_level l;
        l.cell = static_cast<std::uint32_t>(cell);
        for (std::size_t m = 0; m < boxes.size(); ++m) {
            push(l.boxes, boxes[m]);
            l.layer.push_back(std::max_element(kinds[m].begin(), kinds[m].end(), [](auto& a, auto& b) { return a.second < b.second; })->first);
        }
        l.ops = std::move(ops);
        std::set<std::pair<std::uint32_t, std::uint32_t>> seen;
        for (const auto& e : dag.edges) {
            const auto to = e.kind == ui::Dag_edge_Kind::Opens ? first[e.to] : e.to;
            if (to == kNone) continue;
            const auto a = of[e.from], b = of[to];
            if (a == b || !seen.emplace(std::min(a, b), std::max(a, b)).second) continue;
            l.links.push_back(a);
            l.links.push_back(b);
        }
        for (std::uint32_t o = 0; o < n_objs; ++o)
            if (rows.find(o) == o && rows.box[o].x0 != INT64_MAX) {
                push(l.groups, rows.box[o]);
                l.group_layer.push_back(obj_layer[o]);
            }
        const bool one = l.ops.size() == 1;
        dag.levels.push_back(std::move(l));
        if (one) break;
    }
}

}  // namespace hwui
