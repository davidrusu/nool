// dag_layout: lays out the page's op DAG (the hub's kb_page_dag) with graphviz dot for the
// view's DAG visualizer: one cluster per object, time left to right, splines per edge.
#pragma once

#include "hashweb_ui_backend.hpp"
#include "hub.hpp"

#include <optional>
#include <string>

namespace hwui {

// The laid-out DAG, or nullopt with `error` set. Thread-safe (graphviz itself is not: calls
// are serialised).
std::optional<::hashweb_ui::Dag> layout_dag(const ::hashweb::Kb_dag& dag, std::string& error);

}  // namespace hwui
