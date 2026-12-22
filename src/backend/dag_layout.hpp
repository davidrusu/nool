// dag_layout: lays out the page's op DAG (the hub's kb_page_dag) with graphviz dot for the
// view's DAG visualizer: one cluster per object, time left to right, splines per edge.
#pragma once

#include "nool_backend.hpp"
#include "hub.hpp"

#include <cstdint>
#include <optional>
#include <string>

namespace hwui {

// The laid-out DAG, or nullopt with `error` set. Thread-safe (graphviz itself is not: calls
// are serialised).
std::optional<::nool_view::Dag> layout_dag(const ::nool::Kb_dag& dag, std::string& error);

// Adds the drawing from further off to a laid-out DAG: its levels (nool_view.dag_level), from
// `from_cell` points on.
void add_levels(const ::nool::Kb_dag& in, ::nool_view::Dag& dag, std::uint32_t from_cell);

}  // namespace hwui
