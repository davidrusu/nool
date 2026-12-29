// nool_backend: the backend of Nool, the HashWeb notes app for Basecamp (contracts/nool_backend.cddl).
//
// The hub (nool_module) owns the documents and every kb gesture; this module holds the view's
// session: the open space and page, the view state and its change events, the page list
// (snapshot + deltas), presence, and image uploads. Gestures forward to the hub's kb family,
// then re-read the page so the view's state and the caret move together.
//
// Threads (shared mode: handlers run concurrently on the SDK's threads):
// - `op_mu_` serializes every session read-modify-write, hub calls included (they are short;
//   the hub serializes per space anyway).
// - Nothing publishes under a mutex: events are queued, in order, to the outbox thread, the
//   only publisher.
// - Hub events arrive on SDK delivery threads, which must not call the hub: they flag the
//   worker thread, which also runs the presence heartbeat.

#include "dag_layout.hpp"
#include "nool_backend.hpp"
#include "hub.hpp"
#include "util.hpp"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cxxabi.h>
#include <typeinfo>
#include <cstdlib>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <type_traits>
#include <utility>
#include <variant>
#include <vector>

namespace {
// NOOL_TIMING=1: one stderr line per gesture / rebuild phase, for profiling large pages.
bool timing_on() {
    static const bool on = [] {
        const char* v = std::getenv("NOOL_TIMING");
        return v && *v && *v != '0';
    }();
    return on;
}
struct Timer {
    const char* what;
    std::string detail;
    std::chrono::steady_clock::time_point t0 = std::chrono::steady_clock::now();
    explicit Timer(const char* w, std::string d = {}) : what(w), detail(std::move(d)) {}
    double ms() const {
        return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
    }
    bool stopped = false;
    void stop() {
        if (stopped) return;
        stopped = true;
        if (!timing_on()) return;
        std::fprintf(stderr, "[nool-timing] %s %.2fms%s%s\n", what, ms(), detail.empty() ? "" : " ",
                     detail.c_str());
        std::fflush(stderr);
    }
    ~Timer() { stop(); }
};
template <class T>
std::string type_name() {
    int st = 0;
    char* d = abi::__cxa_demangle(typeid(T).name(), nullptr, nullptr, &st);
    std::string out = st == 0 && d ? d : typeid(T).name();
    std::free(d);
    if (auto at = out.rfind("::"); at != std::string::npos) out = out.substr(at + 2);
    return out;
}
}  // namespace

namespace hw = ::nool;
namespace ui = ::nool_view;
using ::logos::sdk::Invocation;
using ::logos::sdk::Result;

namespace hwui {
namespace {

using Clock = std::chrono::steady_clock;

constexpr auto kPresenceInterval = std::chrono::seconds(3);
constexpr std::size_t kMaxUploads = 4;
constexpr std::size_t kMaxUploadBytes = 16u * 1024u * 1024u;  // the hub's kb_insert_image bound
constexpr auto kUploadTtl = std::chrono::minutes(10);
// Dot is superlinear in the graph: the DAG view reads the first ops of a big page.
constexpr std::uint32_t kDagDefaultNodes = 1500;
constexpr auto kFrameDebounce = std::chrono::milliseconds(40);
constexpr auto kReconnectInterval = std::chrono::seconds(5);

// --- response arms ---------------------------------------------------------------------------------
//
// Every response is a two-armed variant: a success arm and `{ failure }`. These find the arms by
// shape, so one helper serves every method.

struct Err {
    std::string code;
    std::string detail;
};

template <class T>
concept HasFailure = requires(T t) { t.failure; };

template <class V, std::size_t I = 0>
constexpr std::size_t failure_index() {
    static_assert(std::variant_size_v<V> == 2, "a response is { ok } / { failure }");
    if constexpr (HasFailure<std::variant_alternative_t<I, V>>) {
        return I;
    } else {
        return failure_index<V, I + 1>();
    }
}

template <class Resp>
using Arms = decltype(Resp::arm);
template <class Resp>
inline constexpr std::size_t kFail = failure_index<Arms<Resp>>();
template <class Resp>
inline constexpr std::size_t kOk = 1 - kFail<Resp>;
template <class Resp>
using OkOf = std::variant_alternative_t<kOk<Resp>, Arms<Resp>>;

std::string code_name(hw::Failure_code c) {
    switch (c) {
        case hw::Failure_code::Invalid_argument: return "invalid-argument";
        case hw::Failure_code::Not_found: return "not-found";
        case hw::Failure_code::Not_joined: return "not-joined";
        case hw::Failure_code::Out_of_range: return "out-of-range";
        case hw::Failure_code::Too_large: return "too-large";
        case hw::Failure_code::Read_only: return "read-only";
        case hw::Failure_code::Failed: break;
    }
    return "failed";
}

// A hub call's success arm, or the failure in `e`.
template <class Resp>
std::optional<OkOf<Resp>> ok_of(Result<Resp> r, Err& e) {
    if (!r) {
        e = {"hub-unavailable", r.error().message.value_or("the nool_module call failed")};
        return std::nullopt;
    }
    auto& arms = r.value().arm;
    if (arms.index() == kFail<Resp>) {
        const auto& f = std::get<kFail<Resp>>(arms).failure;
        e = {code_name(f.code), f.detail.value_or("")};
        return std::nullopt;
    }
    return std::get<kOk<Resp>>(std::move(arms));
}

// At most `max` bytes of UTF-8, cut on a character boundary.
std::string clip(std::string s, std::size_t max) {
    // Peers' text: the wire refuses a NUL, and with it everything sent alongside.
    std::replace(s.begin(), s.end(), '\0', ' ');
    if (s.size() <= max) return s;
    std::size_t n = max;
    while (n > 0 && (static_cast<unsigned char>(s[n]) & 0xC0) == 0x80) --n;
    s.resize(n);
    return s;
}

template <class Resp, class... A>
Resp ui_ok(A&&... a) {
    Resp r;
    r.arm.template emplace<kOk<Resp>>(std::forward<A>(a)...);
    return r;
}

template <class Resp>
Resp ui_fail(const Err& e) {
    std::variant_alternative_t<kFail<Resp>, Arms<Resp>> arm;
    arm.failure.code = clip(e.code.empty() ? "failed" : e.code, 64);
    if (!e.detail.empty()) arm.failure.detail = clip(e.detail, 512);
    Resp r;
    r.arm.template emplace<kFail<Resp>>(std::move(arm));
    return r;
}

// --- hub → view ------------------------------------------------------------------------------------

std::vector<ui::Span> to_ui(const std::vector<hw::Span>& spans) {
    std::vector<ui::Span> out;
    out.reserve(spans.size());
    std::uint32_t pos = 0;
    for (const auto& s : spans) {
        ui::Span u;
        u.text = s.text;
        u.start = pos;
        pos += utf16_len(s.text);
        u.end = pos;
        for (const auto& m : s.marks) {
            ui::Mark um;
            // Peer-authored: held to the contract's bounds, or the whole event is refused.
            um.kind = clip(m.kind, 1024);
            for (const auto& v : m.values) um.values.push_back(clip(v, 1024));
            u.marks.push_back(std::move(um));
        }
        out.push_back(std::move(u));
    }
    return out;
}

// The last edit seq of this view applied to a table cell.
using Seqs = std::map<std::string, std::uint64_t>;
std::uint64_t seq_of(const Seqs& seqs, const std::string& obj) {
    const auto it = seqs.find(obj);
    return it == seqs.end() ? 0 : it->second;
}

ui::Embed to_ui(const hw::Kb_embed& e, const Seqs& seqs) {
    ui::Embed u;
    if (const auto* p = std::get_if<hw::Kb_embed_AR_Page>(&e.arm)) {
        u.idx = p->index;
        u.payload = hex(p->payload);
        u.kind = ui::Embed_Kind::Page;
        u.title = p->title;
    } else if (const auto* t = std::get_if<hw::Kb_embed_AR_Table>(&e.arm)) {
        u.idx = t->index;
        u.payload = hex(t->payload);
        u.kind = ui::Embed_Kind::Table;
        std::vector<std::vector<ui::Cell>> rows;
        for (const auto& row : t->rows) {
            std::vector<ui::Cell> cells;
            for (const auto& c : row) {
                ui::Cell uc;
                uc.obj = hex(c.obj);
                uc.text = c.text;
                uc.rev = c.rev;
                uc.seq = seq_of(seqs, uc.obj);
                cells.push_back(std::move(uc));
            }
            rows.push_back(std::move(cells));
        }
        u.rows = std::move(rows);
    } else {
        const auto& a = std::get<hw::Kb_embed_AR_Map_index_kind_payload>(e.arm);
        u.idx = a.index;
        u.payload = hex(a.payload);
        switch (a.kind) {
            case hw::Kb_embed_AR_Map_index_kind_payload_Kind::Image: u.kind = ui::Embed_Kind::Image; break;
            case hw::Kb_embed_AR_Map_index_kind_payload_Kind::Pending: u.kind = ui::Embed_Kind::Pending; break;
            case hw::Kb_embed_AR_Map_index_kind_payload_Kind::Chip: u.kind = ui::Embed_Kind::Chip; break;
        }
    }
    return u;
}

std::vector<ui::Embed> to_ui(const std::vector<hw::Kb_embed>& embeds, const Seqs& seqs) {
    std::vector<ui::Embed> out;
    out.reserve(embeds.size());
    for (const auto& e : embeds) out.push_back(to_ui(e, seqs));
    return out;
}

void place_of(ui::Node& n, const hw::Kb_block& b) {
    n.origin = hex(b.origin);
    n.obj = hex(b.obj);
    n.atom = hex(b.atom);
    n.parent_origin = hex(b.parent_origin);
    n.parent_obj = hex(b.parent_obj);
    n.depth = b.depth;
    n.conflicted = b.conflicted;
}

ui::Node to_ui(const hw::Kb_node& n, const std::vector<hw::Kb_leaf>& leaves, const Seqs& seqs) {
    ui::Node u;
    if (const auto* l = std::get_if<hw::Kb_node_AR_Map_leaf>(&n.arm)) {
        const auto& leaf = leaves.at(l->leaf);
        place_of(u, leaf.block);
        u.t = ui::Node_T::Leaf;
        if (!leaf.kind.empty()) u.kind = clip(leaf.kind, 256);
        if (leaf.number > 0) u.num = leaf.number;
        u.text = leaf.text;
        u.rev = leaf.rev;
        u.spans = to_ui(leaf.spans);
        u.embeds = to_ui(leaf.embeds, seqs);
    } else {
        const auto& c = std::get<hw::Kb_node_AR_Map_children_container>(n.arm);
        place_of(u, c.container);
        u.t = ui::Node_T::Cont;
        std::vector<ui::Node> kids;
        kids.reserve(c.children.size());
        for (const auto& k : c.children) kids.push_back(to_ui(k, leaves, seqs));
        u.children = std::move(kids);
    }
    return u;
}

// Whether two layouts differ in no more than what typing changes: the view's delegates then stay,
// and content travels by block_updated_event. Nor in atoms (a move re-anchors without a visual
// change).
bool same_structure(const std::vector<ui::Node>& a, const std::vector<ui::Node>& b) {
    return std::equal(a.begin(), a.end(), b.begin(), b.end(), [](const ui::Node& x, const ui::Node& y) {
        if (x.children.has_value() != y.children.has_value()) return false;
        if (x.children && !same_structure(*x.children, *y.children)) return false;
        return x.obj == y.obj && x.origin == y.origin && x.parent_obj == y.parent_obj &&
               x.parent_origin == y.parent_origin && x.t == y.t && x.kind == y.kind && x.num == y.num &&
               x.depth == y.depth && x.conflicted == y.conflicted;
    });
}

ui::Hub_status status_of(hw::Network_state s, const std::optional<std::string>& detail, std::string& msg) {
    const std::string d = detail.value_or("");
    switch (s) {
        case hw::Network_state::Online: msg = "Online"; return ui::Hub_status::Online;
        case hw::Network_state::Degraded:
            msg = d.empty() ? "Online (degraded)" : "Online (degraded): " + d;
            return ui::Hub_status::Online;
        case hw::Network_state::Offline: msg = "Offline: edits stay local until you reconnect"; return ui::Hub_status::Offline;
        case hw::Network_state::Unbound: msg = "No delivery node: edits stay local"; return ui::Hub_status::Offline;
        case hw::Network_state::Starting: msg = "Connecting to delivery..."; return ui::Hub_status::Initialising;
        case hw::Network_state::Disconnected: msg = "Reconnecting to delivery..."; return ui::Hub_status::Initialising;
        case hw::Network_state::Stopped: msg = "Delivery stopped"; return ui::Hub_status::Stopped;
        case hw::Network_state::Failed: break;
    }
    msg = d.empty() ? "Delivery failed" : d;
    return ui::Hub_status::Error;
}

// --- the module ------------------------------------------------------------------------------------

class Backend final : public ::logos::module::NoolBackendBase {
public:
    explicit Backend(const ::logos::sdk::ModuleInit& init) : svc_(init.services) {
        view_.hub_status = ui::Hub_status::Initialising;
        view_.status_message = "Starting...";
        HubLink::Sink sink;
        sink.on_frame = [this](const hw::Frame_event& ev) {
            std::lock_guard<std::mutex> l(wmu_);
            if (ev.space == watched_space_) {
                dirty_ = true;
                wcv_.notify_one();
            }
        };
        sink.on_network = [this](const hw::Network_state_changed_event& ev) {
            std::lock_guard<std::mutex> l(wmu_);
            net_ = ev;
            wcv_.notify_one();
        };
        sink.on_picture = [this](const hw::Agents_picture_event& ev) {
            ui::Agents_picture_event out;
            out.id = ev.id;
            out.path = ev.path;
            emit(std::move(out));
        };
        sink.on_reopened = [this] {
            std::lock_guard<std::mutex> l(wmu_);
            reopened_ = true;
            wcv_.notify_one();
        };
        sink.on_lost = [this] {
            std::lock_guard<std::mutex> l(wmu_);
            lost_ = true;
            wcv_.notify_one();
        };
        hub_ = std::make_unique<HubLink>(svc_, std::move(sink));
        outbox_ = std::thread([this] { outbox_loop(); });
        worker_ = std::thread([this] { worker_loop(); });
    }

    ~Backend() override { destroy(); }

    void destroy() noexcept override {
        {
            std::lock_guard<std::mutex> l(wmu_);
            if (stop_) return;
            stop_ = true;
            wcv_.notify_one();
        }
        hub_->close();  // ends in-flight hub calls
        if (worker_.joinable()) worker_.join();
        {
            std::lock_guard<std::mutex> l(omu_);
            ostop_ = true;
            ocv_.notify_all();
        }
        if (outbox_.joinable()) outbox_.join();  // drains what is queued first
    }

    // -- view state --

    Result<ui::Get_view_state_response> get_view_state(Invocation&, const ui::Get_view_state_request&) override {
        // Older patches still queued would land after this snapshot and regress it.
        drain_outbox();
        std::lock_guard<std::mutex> l(op_mu_);
        return view_;
    }

    Result<ui::Pages_snapshot_response> pages_snapshot(Invocation&, const ui::Pages_snapshot_request& r) override {
        std::lock_guard<std::mutex> l(op_mu_);
        ui::Pages_snapshot_response out;
        out.revision = rev_;
        out.total = static_cast<std::uint32_t>(rows_.size());
        const std::size_t off = std::min<std::size_t>(r.offset.value_or(0), rows_.size());
        const std::size_t lim = r.limit.value_or(0) == 0 ? rows_.size() : *r.limit;
        const std::size_t end = std::min(rows_.size(), off + lim);
        out.rows.assign(rows_.begin() + static_cast<std::ptrdiff_t>(off), rows_.begin() + static_cast<std::ptrdiff_t>(end));
        return out;
    }

    // -- spaces --

    Result<ui::Start_response> start(Invocation&, const ui::Start_request&) override {
        return run<ui::Start_response>([&](Err& e) {
            auto c = hub_locked(e);
            if (!c) return false;
            reopened_locked(*c);
            rebuild_locked(*c);
            started_ = true;
            // Opening the route queued the same work for the worker; it is done.
            std::lock_guard<std::mutex> l(wmu_);
            reopened_ = false;
            return true;
        });
    }

    Result<ui::Join_space_response> join_space(Invocation&, const ui::Join_space_request& r) override {
        return run<ui::Join_space_response>([&](Err& e) {
            std::string space(trim(r.space));
            if (space.empty()) return fail(e, "invalid-argument", "a space id is required");
            auto c = hub_locked(e);
            if (!c) return false;
            if (space.find('~') == std::string::npos) {
                hw::Add_space_request p;
                p.name = space;
                if (r.secret) {
                    p.secret = parse_id(*r.secret);
                    if (!p.secret) return fail(e, "invalid-argument", "this link is damaged: ask for it again");
                }
                if (r.origin || r.channel) {
                    const auto origin = parse_id<hw::Space_origin>(r.origin.value_or(""));
                    const auto channel = parse_id(r.channel.value_or(""));
                    if (!origin || !channel) return fail(e, "invalid-argument", "this invite is damaged: ask for it again");
                    p.listed = hw::Listed{};
                    p.listed->id = *origin;
                    p.listed->channel = *channel;
                    p.as = handle_;
                }
                auto made = ok_of(c->add_space(p), e);
                if (!made) return false;
                space = made->space;
            }
            return go_locked(*c, space, e, r.page ? parse_id(*r.page) : std::nullopt);
        });
    }

    Result<ui::Leave_space_response> leave_space(Invocation&, const ui::Leave_space_request& r) override {
        return run<ui::Leave_space_response>([&](Err& e) {
            if (space_.empty()) return true;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Leave_space_request q;
            q.space = space_;
            if (!r.here.value_or(false) && !ok_of(c->leave_space(q), e)) return false;
            close_page_locked();
            set_space_locked("");
            hub_pages_.clear();
            publish_rows_locked({});
            last_presence_.clear();
            set(view_.presence, patch_.presence, {});
            set(view_.catching_up, patch_.catching_up, false);
            set(view_.read_only, patch_.read_only, false);
            set(view_.locked, patch_.locked, false);
            set(view_.asking, patch_.asking, uint64_t{0});
            refresh_spaces_locked(*c);
            return true;
        });
    }

    Result<ui::Set_offline_response> set_offline(Invocation&, const ui::Set_offline_request& r) override {
        return run<ui::Set_offline_response>([&](Err& e) {
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Set_offline_request q;
            q.offline = r.offline;
            auto res = c->set_offline(q);
            if (!res) return fail(e, "hub-unavailable", res.error().message.value_or("set_offline failed"));
            return true;  // the hub's network_state_changed_event carries the new state
        });
    }

    // -- pages --

    Result<ui::Open_page_response> open_page(Invocation&, const ui::Open_page_request& r) override {
        return run<ui::Open_page_response>([&](Err& e) {
            if (r.page.empty()) {
                close_page_locked();
                return true;
            }
            auto page = id_arg(r.page, e);
            if (!page || !need_space(e)) return false;
            auto c = hub_locked(e);
            return c && open_page_locked(*c, *page, &e);
        });
    }

    Result<ui::New_page_response> new_page(Invocation&, const ui::New_page_request&) override {
        return run<ui::New_page_response>([&](Err& e) { return create_page_locked(std::nullopt, e); });
    }

    Result<ui::New_subpage_response> new_subpage(Invocation&, const ui::New_subpage_request&) override {
        return run<ui::New_subpage_response>([&](Err& e) { return need_page(e) && create_page_locked(page_, e); });
    }

    Result<ui::Delete_page_response> delete_page(Invocation&, const ui::Delete_page_request&) override {
        return run<ui::Delete_page_response>([&](Err& e) {
            if (!need_page(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_delete_page_request q;
            q.space = space_;
            q.page = *page_;
            if (!handle_.empty()) q.author = handle_;
            if (!ok_of(c->kb_delete_page(q), e)) return false;
            close_page_locked();
            rebuild_pages_locked(*c);
            open_first_page_locked(*c);
            return true;
        });
    }

    Result<ui::Rename_page_response> rename_page(Invocation&, const ui::Rename_page_request& r) override {
        return run<ui::Rename_page_response>([&](Err& e) {
            if (!need_page(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_set_title_request q;
            q.space = space_;
            q.page = *page_;
            q.title = r.title;
            if (!handle_.empty()) q.author = handle_;
            if (!ok_of(c->kb_set_title(q), e)) return false;
            set(view_.page_title, patch_.page_title, r.title);
            rebuild_pages_locked(*c);
            return true;
        });
    }

    Result<ui::Drop_page_response> drop_page(Invocation&, const ui::Drop_page_request& r) override {
        return run<ui::Drop_page_response>([&](Err& e) {
            auto src = id_arg(r.src, e);
            auto target = id_arg(r.target, e);
            if (!src || !target || !need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_move_page_request q;
            q.space = space_;
            q.page = *src;
            q.target = *target;
            switch (r.zone) {
                case ui::Drop_page_request_Zone::Above: q.zone = hw::Kb_move_page_request_Zone::Above; break;
                case ui::Drop_page_request_Zone::Below: q.zone = hw::Kb_move_page_request_Zone::Below; break;
                case ui::Drop_page_request_Zone::Into: q.zone = hw::Kb_move_page_request_Zone::Into; break;
            }
            if (!ok_of(c->kb_move_page(q), e)) return false;
            rebuild_pages_locked(*c);
            return true;
        });
    }

    // -- the canvas (nool_module's kb_canvas family; thin forwards, signed with the handle) --

    Result<ui::Read_canvas_response> read_canvas(Invocation&, const ui::Read_canvas_request&) override {
        return answer<ui::Read_canvas_response>([&](Err& e, OkOf<ui::Read_canvas_response>& out) {
            if (!need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_canvas_request q;
            q.space = space_;
            if (view_.read_only) q.committed = true;
            auto ok = ok_of(c->kb_canvas(q), e);
            if (!ok) return false;
            out.canvas.root = hex(ok->root);
            out.canvas.nodes.reserve(ok->nodes.size());
            for (const auto& n : ok->nodes) out.canvas.nodes.push_back(canvas_node_of(n));
            return true;
        });
    }

    Result<ui::Canvas_create_board_response> canvas_create_board(Invocation&, const ui::Canvas_create_board_request& r) override {
        return answer<ui::Canvas_create_board_response>([&](Err& e, auto& out) {
            std::optional<Id> parent;
            if (!ref_arg(r.parent, parent, e) || !need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_create_board_request q;
            q.space = space_;
            q.parent = parent;
            q.x = r.x;  // both or neither: the hub refuses one alone
            q.y = r.y;
            sign(q);
            auto ok = ok_of(c->kb_create_board(q), e);
            if (!ok) return false;
            out.node = hex(ok->board);
            rebuild_pages_locked(*c);
            return true;
        });
    }

    Result<ui::Canvas_create_doc_response> canvas_create_doc(Invocation&, const ui::Canvas_create_doc_request& r) override {
        return answer<ui::Canvas_create_doc_response>([&](Err& e, auto& out) {
            std::optional<Id> parent;
            if (!ref_arg(r.parent, parent, e) || !need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_create_doc_request q;
            q.space = space_;
            q.parent = parent;
            q.x = r.x;  // both or neither: the hub refuses one alone
            q.y = r.y;
            q.typst = r.typst;
            if (r.like) {
                q.like = id_arg(*r.like, e);
                if (!q.like) return false;
            }
            sign(q);
            auto ok = ok_of(c->kb_create_doc(q), e);
            if (!ok) return false;
            out.node = hex(ok->page);
            rebuild_pages_locked(*c);
            return true;
        });
    }

    Result<ui::Canvas_set_pos_response> canvas_set_pos(Invocation&, const ui::Canvas_set_pos_request& r) override {
        return run<ui::Canvas_set_pos_response>([&](Err& e) {
            auto board = id_arg(r.board, e);
            auto child = board ? id_arg(r.child, e) : std::nullopt;
            if (!child || !need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_set_pos_request q;
            q.space = space_;
            q.board = *board;
            q.child = *child;
            q.x = r.x;
            q.y = r.y;
            sign(q);
            return ok_of(c->kb_set_pos(q), e).has_value();
        });
    }

    Result<ui::Canvas_reparent_response> canvas_reparent(Invocation&, const ui::Canvas_reparent_request& r) override {
        // Quiet on failure: the view explains a refusal ("loop") where the card was dropped.
        return answer<ui::Canvas_reparent_response>([&](Err& e, auto&) {
            auto node = id_arg(r.node, e);
            auto board = node ? id_arg(r.board, e) : std::nullopt;
            if (!board || !need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_reparent_request q;
            q.space = space_;
            q.node = *node;
            q.board = *board;
            q.x = r.x;
            q.y = r.y;
            sign(q);
            if (!ok_of(c->kb_reparent(q), e)) return false;
            rebuild_pages_locked(*c);
            return true;
        });
    }

    Result<ui::Canvas_add_ref_response> canvas_add_ref(Invocation&, const ui::Canvas_add_ref_request& r) override {
        return run<ui::Canvas_add_ref_response>([&](Err& e) {
            auto board = id_arg(r.board, e);
            auto doc = board ? id_arg(r.doc, e) : std::nullopt;
            if (!doc || !need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_add_ref_request q;
            q.space = space_;
            q.board = *board;
            q.doc = *doc;
            q.x = r.x;
            q.y = r.y;
            sign(q);
            return ok_of(c->kb_add_ref(q), e).has_value();
        });
    }

    Result<ui::Canvas_keep_response> canvas_keep(Invocation&, const ui::Canvas_keep_request& r) override {
        return run<ui::Canvas_keep_response>([&](Err& e) {
            auto board = id_arg(r.board, e);
            if (!board || !need_space(e)) return false;
            hw::Kb_keep_request q;
            q.space = space_;
            q.board = *board;
            for (const auto& k : r.at) {
                auto child = id_arg(k.child, e);
                if (!child) return false;
                hw::Kb_kept to;
                to.child = *child;
                to.x = k.x;
                to.y = k.y;
                q.at.push_back(to);
            }
            auto c = hub_locked(e);
            return c && ok_of(c->kb_keep(q), e).has_value();
        });
    }

    Result<ui::Canvas_tidy_response> canvas_tidy(Invocation&, const ui::Canvas_tidy_request& r) override {
        return run<ui::Canvas_tidy_response>([&](Err& e) {
            std::optional<Id> board;
            if (!ref_arg(r.board, board, e) || !need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_tidy_request q;
            q.space = space_;
            q.board = board;
            sign(q);
            return ok_of(c->kb_tidy(q), e).has_value();
        });
    }

    Result<ui::Canvas_remove_ref_response> canvas_remove_ref(Invocation&, const ui::Canvas_remove_ref_request& r) override {
        return run<ui::Canvas_remove_ref_response>([&](Err& e) {
            auto board = id_arg(r.board, e);
            auto doc = board ? id_arg(r.doc, e) : std::nullopt;
            if (!doc || !need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_remove_ref_request q;
            q.space = space_;
            q.board = *board;
            q.doc = *doc;
            sign(q);
            return ok_of(c->kb_remove_ref(q), e).has_value();
        });
    }

    Result<ui::Canvas_rename_response> canvas_rename(Invocation&, const ui::Canvas_rename_request& r) override {
        return run<ui::Canvas_rename_response>([&](Err& e) {
            auto node = id_arg(r.node, e);
            if (!node || !need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_set_title_request q;
            q.space = space_;
            q.page = *node;
            q.title = r.title;
            if (!r.in_page.value_or(false)) q.canvas = true;
            sign(q);
            if (!ok_of(c->kb_set_title(q), e)) return false;
            if (page_ == *node)
                set(view_.page_title, patch_.page_title, r.title);
            rebuild_pages_locked(*c);
            return true;
        });
    }

    Result<ui::Canvas_delete_response> canvas_delete(Invocation&, const ui::Canvas_delete_request& r) override {
        return run<ui::Canvas_delete_response>([&](Err& e) {
            auto node = id_arg(r.node, e);
            if (!node || !need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_delete_page_request q;
            q.space = space_;
            q.page = *node;
            sign(q);
            if (!ok_of(c->kb_delete_page(q), e)) return false;
            if (page_ == *node) close_page_locked();
            rebuild_pages_locked(*c);
            return true;
        });
    }

    Result<ui::Trash_response> trash(Invocation&, const ui::Trash_request&) override {
        return answer<ui::Trash_response>([&](Err& e, auto& out) {
            if (!need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_trash_request q;
            q.space = space_;
            auto ok = ok_of(c->kb_trash(q), e);
            if (!ok) return false;
            out.pages.reserve(ok->pages.size());
            for (const auto& p : ok->pages) {
                ui::Deleted_page u;
                u.obj = hex(p.obj);
                u.title = p.title;
                u.kind = p.kind == hw::Kb_deleted_page_Kind::Board ? ui::Deleted_page_Kind::Board : ui::Deleted_page_Kind::Doc;
                u.author = clip(p.author, 64);
                u.at_ms = p.at_ms;
                u.parent = hex(p.parent);
                u.edited = p.edited;
                u.body = p.body;
                out.pages.push_back(std::move(u));
            }
            return true;
        });
    }

    Result<ui::Headings_response> headings(Invocation&, const ui::Headings_request&) override {
        return answer<ui::Headings_response>([&](Err& e, auto& out) {
            if (!need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_headings_request q;
            q.space = space_;
            auto ok = ok_of(c->kb_headings(q), e);
            if (!ok) return false;
            out.headings.reserve(ok->headings.size());
            for (const auto& h : ok->headings) {
                ui::Heading u;
                u.page = hex(h.page);
                u.block = hex(h.block);
                u.text = h.text;
                out.headings.push_back(std::move(u));
            }
            return true;
        });
    }

    Result<ui::Agents_response> agents(Invocation&, const ui::Agents_request&) override {
        return answer<ui::Agents_response>([&](Err& e, auto& out) {
            auto c = hub_locked(e);
            if (!c) return false;
            auto ok = c->agents(hw::Agents_request{});
            if (!ok) {
                e = Err{"unavailable", "the hub did not answer"};
                return false;
            }
            out.on = ok->on;
            out.program = ok->program;
            out.agents.reserve(ok->agents.size());
            for (const auto& a : ok->agents) {
                ui::Agent u;
                u.name = clip(a.name, 64);
                u.at_ms = a.at_ms;
                u.did = a.did;
                out.agents.push_back(std::move(u));
            }
            for (const auto& s : ok->spaces) {
                ui::Agents_space u;
                u.space = s.space;
                switch (s.may) {
                    case hw::Agents_may::Nothing: u.may = ui::Agents_may::Nothing; break;
                    case hw::Agents_may::Read: u.may = ui::Agents_may::Read; break;
                    case hw::Agents_may::Comment: u.may = ui::Agents_may::Comment; break;
                    case hw::Agents_may::Edit: u.may = ui::Agents_may::Edit; break;
                }
                out.spaces.push_back(std::move(u));
            }
            return true;
        });
    }

    Result<ui::Agents_let_response> agents_let(Invocation&, const ui::Agents_let_request& r) override {
        return run<ui::Agents_let_response>([&](Err& e) {
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Agents_let_request q;
            q.space = r.space;
            switch (r.may) {
                case ui::Agents_may::Nothing: q.may = hw::Agents_may::Nothing; break;
                case ui::Agents_may::Read: q.may = hw::Agents_may::Read; break;
                case ui::Agents_may::Comment: q.may = hw::Agents_may::Comment; break;
                case ui::Agents_may::Edit: q.may = hw::Agents_may::Edit; break;
            }
            return ok_of(c->agents_let(q), e).has_value();
        });
    }

    Result<ui::Agents_set_response> agents_set(Invocation&, const ui::Agents_set_request& r) override {
        return run<ui::Agents_set_response>([&](Err& e) {
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Agents_set_request q;
            q.on = r.on;
            return ok_of(c->agents_set(q), e).has_value();
        });
    }

    Result<ui::Agents_picture_response> agents_picture(Invocation&, const ui::Agents_picture_request& r) override {
        return run<ui::Agents_picture_response>([&](Err& e) {
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Agents_picture_request q;
            q.id = r.id;
            q.bytes = r.data;
            q.failure = r.failure;
            return ok_of(c->agents_picture(q), e).has_value();
        });
    }

    Result<ui::Put_back_response> put_back(Invocation&, const ui::Put_back_request& r) override {
        return run<ui::Put_back_response>([&](Err& e) {
            auto page = id_arg(r.page, e);
            if (!page || !need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_put_back_request q;
            q.space = space_;
            q.page = *page;
            sign(q);
            if (!ok_of(c->kb_put_back(q), e)) return false;
            rebuild_pages_locked(*c);
            return true;
        });
    }

    Result<ui::Board_log_response> board_log(Invocation&, const ui::Board_log_request& r) override {
        return answer<ui::Board_log_response>([&](Err& e, auto& out) {
            if (!need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_board_log_request q;
            q.space = space_;
            q.limit = r.limit;
            auto ok = ok_of(c->kb_board_log(q), e);
            if (!ok) return false;
            out.entries.reserve(ok->entries.size());
            for (const auto& h : ok->entries) {
                ui::Board_log_entry u;
                u.author = clip(h.author, 64);
                u.at_ms = h.at_ms;
                u.op = clip(h.op.empty() ? std::string("change") : h.op, 16);
                u.node = hex(h.node);
                u.title = h.title;
                u.kind = clip(h.kind.value_or(""), 16);
                u.from = hex(h.from);
                u.to = hex(h.to);
                u.x = h.x;
                u.y = h.y;
                out.entries.push_back(std::move(u));
            }
            return true;
        });
    }

    // -- who may edit --

    Result<ui::People_response> people(Invocation&, const ui::People_request&) override {
        return answer<ui::People_response>([&](Err& e, auto& out) {
            if (!need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            auto me = c->identity(hw::Identity_request{});
            if (!me) return fail(e, "hub-unavailable", me.error().message.value_or("identity failed"));
            hw::Space_access_request q;
            q.space = space_;
            auto ok = ok_of(c->space_access(q), e);
            if (!ok) return false;
            out.me = hex(me.value().key);
            if (me.value().chain) out.my_chain = hex(*me.value().chain);
            hw::Space_link_request l;
            l.space = space_;
            auto link = ok_of(c->space_link(l), e);
            if (!link) return false;
            if (link->secret) out.secret = hex(*link->secret);
            if (ok->chain) {
                ui::Space_chain u;
                u.channel = hex(ok->chain->channel);
                u.waiting = ok->chain->waiting;
                u.settled = ok->chain->settled;
                u.problem = ok->chain->problem.value_or("");
                u.refused = ok->chain->refused.value_or("");
                out.chain = std::move(u);
            }
            out.guarded = ok->members.has_value();
            out.asked_ms = ok->asked_ms;
            for (const auto& r : ok->requests) {
                ui::Asker u;
                u.key = hex(r.key);
                u.chain = hex(r.chain);
                u.name = r.name;
                u.asked_ms = r.asked_ms;
                u.reads = r.reads;
                out.requests.push_back(std::move(u));
            }
            out.locked = ok->locked;
            out.on_list = ok->on_list;
            for (const auto& o : ok->offers) {
                ui::Space_offer u;
                u.channel = hex(o.channel);
                u.by = o.by;
                u.at_ms = o.at_ms;
                u.line = o.line;
                out.offers.push_back(std::move(u));
            }
            if (ok->role) out.role = role_name(*ok->role);
            if (!ok->members) return true;
            for (const auto& m : *ok->members) {
                ui::Member u;
                u.key = hex(m.key);
                u.name = m.name;
                u.role = role_name(m.role);
                if (m.chain) u.chain = hex(*m.chain);
                out.members.push_back(std::move(u));
            }
            return true;
        });
    }

    Result<ui::Connect_chain_response> connect_chain(Invocation&, const ui::Connect_chain_request& r) override {
        return run<ui::Connect_chain_response>([&](Err& e) {
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Chain_start_request q;
            q.plugin = r.plugin;
            q.node = r.node;
            q.funds = r.funds;
            return ok_of(c->chain_start(q), e).has_value();
        });
    }

    Result<ui::Attach_list_response> attach_list(Invocation&, const ui::Attach_list_request&) override {
        return run<ui::Attach_list_response>([&](Err& e) {
            if (!need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Space_attach_request q;
            q.space = space_;
            q.name = handle_;
            auto made = ok_of(c->space_attach(q), e);
            return made && go_locked(*c, made->line, e);
        });
    }

    Result<ui::Merge_space_response> merge_space(Invocation&, const ui::Merge_space_request& r) override {
        return answer<ui::Merge_space_response>([&](Err& e, auto& out) {
            if (!need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Join_space_request j;  // it may be one that was left
            j.space = r.from;
            if (!ok_of(c->join_space(j), e)) return false;
            hw::Space_merge_request q;
            q.into = space_;
            q.from = r.from;
            auto ok = ok_of(c->space_merge(q), e);
            if (!ok) return false;
            out.changed = ok->changed;
            return true;
        });
    }

    Result<ui::Set_member_response> set_member(Invocation&, const ui::Set_member_request& r) override {
        return listed<ui::Set_member_response>([&](HubClient& c, Err& e) {
            auto key = parse_id(r.member.key);
            if (!key) return fail(e, "invalid-argument", "not a key: it is 64 letters and digits, from the other person's People page");
            const auto role = role_named(r.member.role);
            if (!role) return fail(e, "invalid-argument", "no such role");
            hw::Space_member_set_request q;
            q.space = space_;
            q.member.key = *key;
            q.member.name = r.member.name;
            if (r.member.chain) {
                q.member.chain = parse_id(*r.member.chain);
                if (!q.member.chain) return fail(e, "invalid-argument", "not a key");
            }
            q.member.role = *role;
            return ok_of(c.space_member_set(q), e).has_value();
        });
    }

    Result<ui::Remove_member_response> remove_member(Invocation&, const ui::Remove_member_request& r) override {
        return listed<ui::Remove_member_response>([&](HubClient& c, Err& e) {
            auto key = parse_id(r.key);
            if (!key) return fail(e, "invalid-argument", "not a key");
            hw::Space_member_remove_request q;
            q.space = space_;
            q.key = *key;
            return ok_of(c.space_member_remove(q), e).has_value();
        });
    }

    Result<ui::Ask_to_edit_response> ask_to_edit(Invocation&, const ui::Ask_to_edit_request&) override {
        return listed<ui::Ask_to_edit_response>([&](HubClient& c, Err& e) {
            hw::Space_ask_request q;
            q.space = space_;
            q.name = handle_;
            return ok_of(c.space_ask(q), e).has_value();
        });
    }

    Result<ui::Dismiss_asker_response> dismiss_asker(Invocation&, const ui::Dismiss_asker_request& r) override {
        return listed<ui::Dismiss_asker_response>([&](HubClient& c, Err& e) {
            auto key = parse_id(r.key);
            if (!key) return fail(e, "invalid-argument", "not a key");
            hw::Space_request_dismiss_request q;
            q.space = space_;
            q.key = *key;
            return ok_of(c.space_request_dismiss(q), e).has_value();
        });
    }

    // -- committed versions --

    Result<ui::Show_version_response> show_version(Invocation&, const ui::Show_version_request& r) override {
        return run<ui::Show_version_response>([&](Err& e) {
            std::optional<Id> version;
            if (!version_arg(r.version, version, e) || !need_page(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            read_review_locked(*c);
            follow_ = version && view_.review.committed && *r.version == view_.review.committed->version;
            version_ = version;
            show_anew();
            return rebuild_blocks_locked(*c, &e);
        });
    }

    Result<ui::Mark_ready_response> mark_ready(Invocation&, const ui::Mark_ready_request& r) override {
        return reviewed<ui::Mark_ready_response>([&](HubClient& c, Err& e) {
            hw::Kb_mark_ready_request q;
            q.space = space_;
            q.page = *page_;
            q.note = r.note;
            sign(q);
            return ok_of(c.kb_mark_ready(q), e).has_value();
        });
    }

    Result<ui::Withdraw_ready_response> withdraw_ready(Invocation&, const ui::Withdraw_ready_request&) override {
        return reviewed<ui::Withdraw_ready_response>([&](HubClient& c, Err& e) {
            hw::Kb_withdraw_ready_request q;
            q.space = space_;
            q.page = *page_;
            sign(q);
            return ok_of(c.kb_withdraw_ready(q), e).has_value();
        });
    }

    Result<ui::Commit_page_response> commit_page(Invocation&, const ui::Commit_page_request& r) override {
        return reviewed<ui::Commit_page_response>([&](HubClient& c, Err& e) {
            hw::Kb_commit_page_request q;
            if (!version_arg(r.version, q.version, e)) return false;
            q.space = space_;
            q.page = *page_;
            q.note = r.note;
            sign(q);
            return ok_of(c.kb_commit_page(q), e).has_value();
        });
    }

    Result<ui::Page_commits_response> page_commits(Invocation&, const ui::Page_commits_request&) override {
        return answer<ui::Page_commits_response>([&](Err& e, auto& out) {
            if (!need_page(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_page_commits_request q;
            q.space = space_;
            q.page = *page_;
            auto ok = ok_of(c->kb_page_commits(q), e);
            if (!ok) return false;
            for (const auto& commit : ok->commits) out.commits.push_back(commit_of(commit));
            return true;
        });
    }

    Result<ui::Page_changes_response> page_changes(Invocation&, const ui::Page_changes_request& r) override {
        return answer<ui::Page_changes_response>([&](Err& e, auto& out) {
            hw::Kb_page_changes_request q;
            if (!version_arg(r.from, q.from, e) || !version_arg(r.to, q.to, e) || !need_page(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            q.space = space_;
            q.page = *page_;
            auto ok = ok_of(c->kb_page_changes(q), e);
            if (!ok) return false;
            out.changes.reserve(ok->changes.size());
            for (const auto& h : ok->changes) {
                ui::Change u;
                u.change = change_name(h.change);
                u.kind = clip(h.kind, 256);
                u.gap = h.gap;
                u.parts.reserve(h.parts.size());
                for (const auto& p : h.parts) {
                    ui::Change_part part;
                    part.op = p.op == hw::Kb_change_part_Op::Same ? "same" : p.op == hw::Kb_change_part_Op::Added ? "added" : "removed";
                    part.text = p.text;
                    u.parts.push_back(std::move(part));
                }
                out.changes.push_back(std::move(u));
            }
            return true;
        });
    }

    // -- blocks --

    Result<ui::Apply_block_edit_response> apply_block_edit(Invocation&, const ui::Apply_block_edit_request& r) override {
        return run<ui::Apply_block_edit_response>([&](Err& e) {
            auto block = id_arg(r.object, e);
            if (!block || !need_page(e)) return false;
            auto c = hub_locked(e);
            if (c) {
                hw::Kb_edit_request q;
                q.space = space_;
                q.page = *page_;
                q.block = *block;
                q.pos = r.pos;
                q.removed = r.removed;
                q.inserted = r.inserted;
                q.base = base_of(r.object, r.base);
                if (auto ok = ok_of(c->kb_edit(q), e)) {
                    if (r.base) typed_on(r.object, *r.base, ok->rev);
                    applied_locked(r.object, r.seq);
                    return true;  // the hub's frame echo refreshes the view
                }
                chain_.erase(r.object);
                rebuild_blocks_locked(*c);
            }
            return false;
        });
    }

    Result<ui::Open_block_response> open_block(Invocation&, const ui::Open_block_request& r) override {
        return shown_gesture<ui::Open_block_response>(r.seq, {}, [&](HubClient& c, Err& e) {
            hw::Kb_open_block_request q;
            auto origin = id_arg(r.origin, e);
            if (!origin) return false;
            if (r.after) {
                auto after = id_arg(*r.after, e);
                if (!after) return false;
                q.after = *after;
            }
            q.space = space_;
            q.page = *page_;
            q.origin = *origin;
            auto ok = ok_of(c.kb_open_block(q), e);
            if (ok) applied_locked(hex(ok->block), r.seq);
            return ok.has_value();
        });
    }

    Result<ui::Open_blocks_response> open_blocks(Invocation&, const ui::Open_blocks_request& r) override {
        return shown_gesture<ui::Open_blocks_response>(r.seq, {}, [&](HubClient& c, Err& e) {
            hw::Kb_open_blocks_request q;
            auto after = id_arg(r.after, e);
            if (!after) return false;
            q.space = space_;
            q.page = *page_;
            q.after = *after;
            for (const auto& b : r.blocks) {
                auto origin = id_arg(b.origin, e);
                if (!origin) return false;
                hw::Kb_new_block n;
                n.origin = *origin;
                n.text = b.text;
                q.blocks.push_back(std::move(n));
            }
            return ok_of(c.kb_open_blocks(q), e).has_value();
        });
    }

    Result<ui::Split_block_response> split_block(Invocation&, const ui::Split_block_request& r) override {
        return shown_gesture<ui::Split_block_response>(r.seq, {r.object}, [&](HubClient& c, Err& e) {
            auto block = id_arg(r.object, e);
            auto origin = id_arg(r.origin, e);
            if (!block || !origin) return false;
            hw::Kb_split_block_request q;
            q.space = space_;
            q.page = *page_;
            q.block = *block;
            q.caret = r.caret;
            q.origin = *origin;
            q.base = base_of(r.object, r.base);
            auto ok = ok_of(c.kb_split_block(q), e);
            if (!ok) return false;
            if (r.base) typed_on(r.object, *r.base, ok->rev);
            const std::string made = hex(ok->made);
            applied_locked(made, r.seq);
            typed_on(made, 0, ok->made_rev);
            return true;
        });
    }

    Result<ui::Join_block_response> join_block(Invocation&, const ui::Join_block_request& r) override {
        return shown_gesture<ui::Join_block_response>(r.seq, {r.into, r.object}, [&](HubClient& c, Err& e) {
            auto block = id_arg(r.object, e);
            auto into = id_arg(r.into, e);
            if (!block || !into) return false;
            hw::Kb_join_block_request q;
            q.space = space_;
            q.page = *page_;
            q.block = *block;
            q.into = *into;
            q.base = base_of(r.object, r.base);
            q.into_base = base_of(r.into, r.into_base);
            auto ok = ok_of(c.kb_join_block(q), e);
            if (!ok) return false;
            if (r.into_base) typed_on(r.into, *r.into_base, ok->rev);
            chain_.erase(r.object);
            return true;
        });
    }

    Result<ui::Follow_caret_response> follow_caret(Invocation&, const ui::Follow_caret_request& r) override {
        return answer<ui::Follow_caret_response>([&](Err& e, auto& out) {
            if (!need_page(e)) return false;
            auto block = id_arg(r.object, e);
            auto c = hub_locked(e);
            if (!block || !c) return false;
            hw::Kb_follow_request q;
            q.space = space_;
            q.page = *page_;
            q.block = *block;
            q.base = out.now = *base_of(r.object, r.base);
            q.caret = r.caret;
            auto ok = ok_of(c->kb_follow(q), e);
            if (!ok) return false;
            if (ok->focus) {
                out.object = hex(ok->focus->block);
                out.caret = ok->focus->caret;
            } else {
                out.caret = ok->stays;
            }
            out.rev = ok->rev;
            return true;
        });
    }

    Result<ui::Delete_block_response> delete_block(Invocation&, const ui::Delete_block_request& r) override {
        return shown_gesture<ui::Delete_block_response>(r.seq, {r.object}, [&](HubClient& c, Err& e) {
            auto block = id_arg(r.object, e);
            if (!block) return false;
            hw::Kb_delete_block_request q;
            q.space = space_;
            q.page = *page_;
            q.block = *block;
            return ok_of(c.kb_delete_block(q), e).has_value();
        });
    }

    Result<ui::Set_block_kind_response> set_block_kind(Invocation&, const ui::Set_block_kind_request& r) override {
        return shown_gesture<ui::Set_block_kind_response>(r.seq, {}, [&](HubClient& c, Err& e) {
            auto block = id_arg(r.object, e);
            if (!block) return false;
            hw::Kb_set_block_kind_request q;
            q.space = space_;
            q.page = *page_;
            q.block = *block;
            q.kind = r.kind;
            return ok_of(c.kb_set_block_kind(q), e).has_value();
        });
    }

    // -- several blocks at once: what is selected across them --

    Result<ui::Delete_blocks_response> delete_blocks(Invocation&, const ui::Delete_blocks_request& r) override {
        return shown_gesture<ui::Delete_blocks_response>(r.seq, {}, [&](HubClient& c, Err& e) {
            for (std::size_t i = 0; i < r.objects.size(); ++i) {
                const std::string& object = r.objects[i];
                auto block = id_arg(object, e);
                if (!block) return false;
                hw::Kb_delete_block_request q;
                if (r.bases && i < r.bases->size() && (*r.bases)[i] > 0) q.base = base_of(object, (*r.bases)[i]);
                q.space = space_;
                q.page = *page_;
                q.block = *block;
                if (!ok_of(c.kb_delete_block(q), e)) return false;
            }
            return true;
        });
    }

    Result<ui::Set_block_kinds_response> set_block_kinds(Invocation&, const ui::Set_block_kinds_request& r) override {
        return shown_gesture<ui::Set_block_kinds_response>(r.seq, {}, [&](HubClient& c, Err& e) {
            for (const auto& k : r.kinds) {
                auto block = id_arg(k.object, e);
                if (!block) return false;
                hw::Kb_set_block_kind_request q;
                q.space = space_;
                q.page = *page_;
                q.block = *block;
                q.kind = k.kind;
                if (!ok_of(c.kb_set_block_kind(q), e)) return false;
            }
            return true;
        });
    }

    Result<ui::Mark_ranges_response> mark_ranges(Invocation&, const ui::Mark_ranges_request& r) override {
        return run<ui::Mark_ranges_response>([&](Err& e) {
            if (!need_page(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            bool ok = true;
            for (const auto& range : r.ranges) {
                auto block = id_arg(range.object, e);
                if (!block) { ok = false; break; }
                const auto fill = [&](auto& q) {
                    q.space = space_;
                    q.page = *page_;
                    q.block = *block;
                    q.start = range.start;
                    q.end = range.end;
                    q.kind = r.kind;
                    q.base = base_of(range.object, range.base);
                };
                if (r.value.empty()) {
                    hw::Kb_unmark_request q;
                    fill(q);
                    ok = ok_of(c->kb_unmark(q), e).has_value();
                } else {
                    hw::Kb_mark_request q;
                    fill(q);
                    q.value = r.value;
                    ok = ok_of(c->kb_mark(q), e).has_value();
                }
                if (!ok) break;
            }
            after_locked(*c, std::nullopt);
            return ok;
        });
    }

    Result<ui::Mark_block_range_response> mark_block_range(Invocation&, const ui::Mark_block_range_request& r) override {
        return block_gesture<ui::Mark_block_range_response>(r.object, [&](HubClient& c, const Id& b, Err& e) {
            hw::Kb_mark_request q;
            q.space = space_;
            q.page = *page_;
            q.block = b;
            q.start = r.start;
            q.end = r.end;
            q.kind = r.kind;
            q.value = r.value;
            q.base = base_of(r.object, r.base);
            return done(ok_of(c.kb_mark(q), e));
        });
    }

    Result<ui::Unmark_block_range_response> unmark_block_range(Invocation&, const ui::Unmark_block_range_request& r) override {
        return block_gesture<ui::Unmark_block_range_response>(r.object, [&](HubClient& c, const Id& b, Err& e) {
            hw::Kb_unmark_request q;
            q.space = space_;
            q.page = *page_;
            q.block = b;
            q.start = r.start;
            q.end = r.end;
            q.kind = r.kind;
            q.base = base_of(r.object, r.base);
            return done(ok_of(c.kb_unmark(q), e));
        });
    }

    Result<ui::Make_heading_response> make_heading(Invocation&, const ui::Make_heading_request& r) override {
        return block_gesture<ui::Make_heading_response>(r.object, [&](HubClient& c, const Id& b, Err& e) {
            hw::Kb_make_heading_request q;
            q.space = space_;
            q.page = *page_;
            q.block = b;
            return done(ok_of(c.kb_make_heading(q), e));
        });
    }

    Result<ui::Make_block_region_response> make_block_region(Invocation&, const ui::Make_block_region_request& r) override {
        return block_gesture<ui::Make_block_region_response>(r.object, [&](HubClient& c, const Id& b, Err& e) {
            hw::Kb_make_region_request q;
            q.space = space_;
            q.page = *page_;
            q.block = b;
            if (r.kind == "codeblock") {
                q.kind = hw::Kb_make_region_request_Kind::Codeblock;
            } else if (r.kind == "eqblock") {
                q.kind = hw::Kb_make_region_request_Kind::Eqblock;
            } else {
                fail(e, "invalid-argument", "a region is \"codeblock\" or \"eqblock\"");
                return std::optional<std::optional<hw::Kb_focus>>();
            }
            return done(ok_of(c.kb_make_region(q), e));
        });
    }

    Result<ui::Insert_block_after_response> insert_block_after(Invocation&, const ui::Insert_block_after_request& r) override {
        return run<ui::Insert_block_after_response>([&](Err& e) {
            auto block = id_arg(r.object, e);
            return block && insert_block_locked(block, r.act, e);
        });
    }

    Result<ui::Add_block_at_end_response> add_block_at_end(Invocation&, const ui::Add_block_at_end_request&) override {
        return run<ui::Add_block_at_end_response>([&](Err& e) {
            if (!need_page(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_append_block_request q;
            q.space = space_;
            q.page = *page_;
            auto ok = ok_of(c->kb_append_block(q), e);
            if (!ok) return false;
            after_locked(*c, ok->focus);
            return true;
        });
    }

    Result<ui::Move_block_response> move_block(Invocation&, const ui::Move_block_request& r) override {
        return block_gesture<ui::Move_block_response>(r.object, [&](HubClient& c, const Id& b, Err& e) {
            hw::Kb_move_block_request q;
            q.space = space_;
            q.page = *page_;
            q.block = b;
            q.delta = r.delta;
            auto ok = ok_of(c.kb_move_block(q), e);
            return ok ? std::optional<std::optional<hw::Kb_focus>>(ok->focus) : std::nullopt;
        });
    }

    Result<ui::Drop_block_response> drop_block(Invocation&, const ui::Drop_block_request& r) override {
        return run<ui::Drop_block_response>([&](Err& e) {
            auto src = id_arg(r.src, e);
            auto target = id_arg(r.target, e);
            if (!src || !target || !need_page(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_drop_block_request q;
            q.space = space_;
            q.page = *page_;
            q.src = *src;
            q.target = *target;
            switch (r.dir) {
                case ui::Drop_block_request_Dir::Top: q.dir = hw::Kb_drop_block_request_Dir::Top; break;
                case ui::Drop_block_request_Dir::Bottom: q.dir = hw::Kb_drop_block_request_Dir::Bottom; break;
                case ui::Drop_block_request_Dir::Left: q.dir = hw::Kb_drop_block_request_Dir::Left; break;
                case ui::Drop_block_request_Dir::Right: q.dir = hw::Kb_drop_block_request_Dir::Right; break;
            }
            auto ok = ok_of(c->kb_drop_block(q), e);
            if (!ok) return false;
            after_locked(*c, ok->focus);
            return true;
        });
    }

    Result<ui::Drop_to_end_response> drop_to_end(Invocation&, const ui::Drop_to_end_request& r) override {
        return run<ui::Drop_to_end_response>([&](Err& e) {
            auto src = id_arg(r.src, e);
            if (!src || !need_page(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_drop_to_end_request q;
            q.space = space_;
            q.page = *page_;
            q.src = *src;
            if (!ok_of(c->kb_drop_to_end(q), e)) return false;
            after_locked(*c, std::nullopt);
            return true;
        });
    }

    Result<ui::Paste_markdown_response> paste_markdown(Invocation&, const ui::Paste_markdown_request& r) override {
        return block_gesture<ui::Paste_markdown_response>(r.object, [&](HubClient& c, const Id& b, Err& e) {
            if (trim(r.md).empty()) return std::optional<std::optional<hw::Kb_focus>>(std::optional<hw::Kb_focus>());
            hw::Kb_paste_markdown_request q;
            q.space = space_;
            q.page = *page_;
            q.block = b;
            q.caret = r.pos;
            q.base = base_of(r.object, r.base);
            q.md = r.md;
            auto ok = ok_of(c.kb_paste_markdown(q), e);
            return ok ? std::optional<std::optional<hw::Kb_focus>>(ok->focus) : std::nullopt;
        });
    }

    Result<ui::As_typst_response> as_typst(Invocation&, const ui::As_typst_request& r) override {
        return answer<ui::As_typst_response>([&](Err& e, auto& out) {
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_as_typst_request q;
            q.text = r.text;
            q.formula = r.formula;
            auto ok = ok_of(c->kb_as_typst(q), e);
            if (!ok) return false;
            out.blocks = ok->blocks;
            return true;
        });
    }

    Result<ui::Misspelt_response> misspelt(Invocation&, const ui::Misspelt_request& r) override {
        return answer<ui::Misspelt_response>([&](Err& e, auto& out) {
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_misspelt_request q;
            q.texts = r.texts;
            q.typst = r.typst;
            auto ok = ok_of(c->kb_misspelt(q), e);
            if (!ok) return false;
            for (const auto& words : ok->words) {
                auto& to = out.words.emplace_back();
                for (const auto& w : words) {
                    auto& it = to.emplace_back();
                    it.start = w.start;
                    it.end = w.end;
                }
            }
            return true;
        });
    }

    Result<ui::Spelling_response> spelling(Invocation&, const ui::Spelling_request& r) override {
        return answer<ui::Spelling_response>([&](Err& e, auto& out) {
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_spelling_request q;
            q.word = r.word;
            q.own = r.own;
            auto ok = ok_of(c->kb_spelling(q), e);
            if (!ok) return false;
            out.known = ok->known;
            out.own = ok->own;
            out.offers = ok->offers;
            return true;
        });
    }

    Result<ui::Look_response> look(Invocation&, const ui::Look_request& r) override {
        Err e;
        hw::Kb_look_request q;
        std::optional<HubClient> c;
        const auto block = parse_id(r.object);
        if (!block) return ui_fail<ui::Look_response>(e);
        {
            std::lock_guard<std::mutex> l(op_mu_);
            if (need_page(e)) c = hub_locked(e);
            if (c) {
                q.space = space_;
                q.page = *page_;
            }
        }
        if (!c) return ui_fail<ui::Look_response>(e);
        q.block = *block;
        q.text = r.text;
        q.at = r.at;
        q.is = r.is;
        q.asked = r.asked;
        // Not under the lock, as for typeset.
        auto ok = ok_of(c->kb_look(q), e);
        if (!ok) return ui_fail<ui::Look_response>(e);
        std::variant_alternative_t<kOk<ui::Look_response>, Arms<ui::Look_response>> arm;
        arm.from = ok->from;
        for (auto& o : ok->offers) {
            ui::Offer u;
            u.label = std::move(o.label);
            u.put = std::move(o.put);
            u.kind = std::move(o.kind);
            u.says = std::move(o.says);
            arm.offers.push_back(std::move(u));
        }
        if (ok->call) {
            ui::Call u;
            u.name = std::move(ok->call->name);
            u.params = std::move(ok->call->params);
            u.at = ok->call->at;
            u.says = std::move(ok->call->says);
            arm.call = std::move(u);
        }
        if (ok->about) {
            ui::About u;
            u.start = ok->about->start;
            u.end = ok->about->end;
            u.name = std::move(ok->about->name);
            u.says = std::move(ok->about->says);
            arm.about = std::move(u);
        }
        return ui_ok<ui::Look_response>(std::move(arm));
    }

    // The page's last step, or the canvas's. What it changes in a page comes as a peer's changes do;
    // what is typed on meanwhile is placed in it by the version it was typed on.
    Result<ui::Undo_response> undo(Invocation&, const ui::Undo_request& r) override {
        return answer<ui::Undo_response>([&](Err& e, auto& out) {
            if (r.canvas ? !need_space(e) : !need_page(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_undo_request q;
            q.space = space_;
            if (!r.canvas) q.page = *page_;
            q.redo = r.redo;
            auto ok = ok_of(c->kb_undo(q), e);
            if (!ok) return false;
            out.did = ok->did;
            out.overruled = ok->overruled;
            if (!ok->did) return true;
            if (ok->node) out.node = hex(*ok->node);
            rebuild_pages_locked(*c);
            if (r.canvas) {
                // The page that is open may be what got its name back.
                if (ok->node && page_ && *ok->node == *page_) rebuild_blocks_locked(*c);
                return true;
            }
            const bool title = ok->node && page_ && *ok->node == *page_;
            after_locked(*c, ok->focus);
            if (title) {
                out.node.reset();
                ui::Focus_title_event ev;
                ev.focus = true;
                emit(std::move(ev));
            }
            return true;
        });
    }

    Result<ui::Undo_group_response> undo_group(Invocation&, const ui::Undo_group_request& r) override {
        return run<ui::Undo_group_response>([&](Err& e) {
            if (!need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_undo_group_request q;
            q.space = space_;
            q.on = r.on;
            q.mend = r.mend;
            return ok_of(c->kb_undo_group(q), e).has_value();
        });
    }

    // -- embeds --

    Result<ui::Insert_table_response> insert_table(Invocation&, const ui::Insert_table_request& r) override {
        return block_gesture<ui::Insert_table_response>(r.object, [&](HubClient& c, const Id& b, Err& e) {
            hw::Kb_insert_table_request q;
            q.space = space_;
            q.page = *page_;
            q.block = b;
            q.pos = r.pos;
            q.base = base_of(r.object, r.base);
            return done(ok_of(c.kb_insert_table(q), e));
        });
    }

    Result<ui::Table_add_row_response> table_add_row(Invocation&, const ui::Table_add_row_request& r) override {
        return block_gesture<ui::Table_add_row_response>(r.table, [&](HubClient& c, const Id& t, Err& e) {
            hw::Kb_table_add_row_request q;
            q.space = space_;
            q.page = *page_;
            q.table = t;
            return done(ok_of(c.kb_table_add_row(q), e));
        });
    }

    Result<ui::Table_add_col_response> table_add_col(Invocation&, const ui::Table_add_col_request& r) override {
        return block_gesture<ui::Table_add_col_response>(r.table, [&](HubClient& c, const Id& t, Err& e) {
            hw::Kb_table_add_col_request q;
            q.space = space_;
            q.page = *page_;
            q.table = t;
            return done(ok_of(c.kb_table_add_col(q), e));
        });
    }

    Result<ui::Insert_page_link_response> insert_page_link(Invocation&, const ui::Insert_page_link_request& r) override {
        return block_gesture<ui::Insert_page_link_response>(r.object, [&](HubClient& c, const Id& b, Err& e) {
            auto target = id_arg(r.page, e);
            if (!target) return std::optional<std::optional<hw::Kb_focus>>();
            hw::Kb_insert_page_link_request q;
            q.space = space_;
            q.page = *page_;
            q.block = b;
            q.pos = r.pos;
            q.target = *target;
            q.base = base_of(r.object, r.base);
            return done(ok_of(c.kb_insert_page_link(q), e));
        });
    }

    // The open page's op DAG for the visualizer: the hub's read, laid out by graphviz
    // (dag_layout.cpp) outside the op lock.
    Result<ui::Page_dag_response> page_dag(Invocation&, const ui::Page_dag_request& r) override {
        Err e;
        std::optional<hw::Kb_dag> raw;
        {
            std::lock_guard<std::mutex> l(op_mu_);
            std::optional<HubClient> c;
            std::optional<Id> page;
            if (r.page) page = id_arg(*r.page, e);
            else if (need_page(e)) page = *page_;
            if (page) c = hub_locked(e);
            if (c) {
                hw::Kb_page_dag_request q;
                q.space = space_;
                q.page = *page;
                q.max_nodes = r.max_nodes ? r.max_nodes : std::optional<std::uint32_t>(kDagDefaultNodes);
                if (auto ok = ok_of(c->kb_page_dag(q), e)) raw = std::move(ok->dag);
            }
        }
        if (!raw) return ui_fail<ui::Page_dag_response>(e);
        std::string why;
        auto dag = layout_dag(*raw, why);
        if (!dag) {
            e.code = "LAYOUT_FAILED";
            e.detail = why;
            return ui_fail<ui::Page_dag_response>(e);
        }
        const bool outline = r.outline && *r.outline;
        add_levels(*raw, *dag, outline ? std::max(dag->width, dag->height) / 40 : 0);
        if (outline) {
            dag->objects.clear();
            dag->nodes.clear();
            dag->edges.clear();
        }
        ui::Page_dag_response_AR_Map_dag arm;
        arm.dag = std::move(*dag);
        return ui_ok<ui::Page_dag_response>(std::move(arm));
    }

    Result<ui::Space_dag_response> space_dag(Invocation&, const ui::Space_dag_request&) override {
        Err e;
        std::optional<hw::Kb_space_dag_response_AR_Map_pages> raw;
        {
            std::lock_guard<std::mutex> l(op_mu_);
            if (auto c = hub_locked(e)) {
                hw::Kb_space_dag_request q;
                q.space = space_;
                if (auto ok = ok_of(c->kb_space_dag(q), e)) raw = std::move(*ok);
            }
        }
        if (!raw) return ui_fail<ui::Space_dag_response>(e);
        ui::Space_dag_response_AR_Map_pages arm;
        arm.pages.reserve(raw->pages.size());
        for (auto& p : raw->pages) {
            ui::Space_dag_page d;
            d.obj = hex(p.obj);
            d.title = std::move(p.title);
            d.board = p.board;
            d.parent = p.parent;
            d.refs = std::move(p.refs);
            d.links = std::move(p.links);
            d.objects = p.objects;
            for (auto& l : p.layers) {
                ui::Space_dag_layer n;
                n.layer = std::move(l.layer);
                n.ops = l.ops;
                d.layers.push_back(std::move(n));
            }
            arm.pages.push_back(std::move(d));
        }
        return ui_ok<ui::Space_dag_response>(std::move(arm));
    }

    Result<ui::Typeset_response> typeset(Invocation&, const ui::Typeset_request& r) override {
        Err e;
        hw::Kb_typeset_request q;
        std::optional<HubClient> c;
        {
            std::lock_guard<std::mutex> l(op_mu_);
            const auto card = r.card ? parse_id(*r.card) : std::nullopt;
            if (card || need_page(e)) c = hub_locked(e);
            if (c) {
                q.space = space_;
                q.page = card ? *card : *page_;
                if (card) q.card = true;
                if (card && view_.read_only) q.committed = true;
                if (!card && !view_.shown_version.empty()) q.version = parse_id(view_.shown_version);
            }
        }
        if (!c) return ui_fail<ui::Typeset_response>(e);
        q.width = r.width;
        q.scale = r.scale;
        q.ink = r.ink;
        q.since = r.since;
        q.face = r.face;
        q.side = r.side;
        for (const auto& o : r.open) {
            const auto block = parse_id(o.object);
            if (!block) continue;
            hw::Kb_open u;
            u.block = *block;
            u.path = o.path;
            q.open.push_back(std::move(u));
        }
        if (r.writing) {
            if (const auto block = parse_id(r.writing->object)) {
                hw::Kb_writing u;
                u.block = *block;
                u.at = r.writing->at;
                q.writing = u;
            }
        }
        // Not under the lock: typing goes on while a document is set.
        auto ok = ok_of(c->kb_typeset(q), e);
        if (!ok) return ui_fail<ui::Typeset_response>(e);
        const auto mistakes = [](const std::vector<hw::Kb_mistake>& from) {
            std::vector<ui::Mistake> out;
            for (const auto& m : from) {
                ui::Mistake u;
                u.start = m.start;
                u.end = m.end;
                u.what = m.what;
                u.hints = m.hints;
                out.push_back(std::move(u));
            }
            return out;
        };
        std::variant_alternative_t<kOk<ui::Typeset_response>, Arms<ui::Typeset_response>> arm;
        arm.page = hex(q.page);
        arm.formatting = mistakes(ok->formatting);
        arm.laying = ok->laying;
        arm.font = ok->font;
        arm.said = ok->said;
        for (const auto& b : ok->gone) arm.gone.push_back(hex(b));
        for (const auto& b : ok->blocks) {
            ui::Set_block u;
            u.object = hex(b.block);
            u.height = b.height;
            u.mistakes = mistakes(b.mistakes);
            u.limit = b.limit;
            u.took = b.took;
            u.waits = b.waits;
            u.doing = b.doing;
            for (const auto& d : b.defs) {
                ui::Def v;
                v.path = d.path;
                v.depth = d.depth;
                v.name = d.name;
                v.value = d.value;
                v.count = d.count;
                v.open = d.open;
                u.defs.push_back(std::move(v));
            }
            if (b.picture) {
                ui::Picture p;
                p.name = b.picture->name;
                p.top = b.picture->top;
                p.width = b.picture->width;
                p.height = b.picture->height;
                if (b.picture->png) p.data_url = "data:image/png;base64," + base64(*b.picture->png);
                p.text = b.picture->text;
                for (const auto& l : b.picture->lines) {
                    auto& to = p.lines.emplace_back();
                    to.top = l.top;
                    to.height = l.height;
                    to.x = l.x;
                    to.at = l.at;
                }
                for (const auto& k : b.picture->links) {
                    auto& to = p.links.emplace_back();
                    to.to = k.to;
                    to.x = k.x;
                    to.y = k.y;
                    to.width = k.width;
                    to.height = k.height;
                }
                for (const auto& t : b.picture->things) {
                    auto& to = p.things.emplace_back();
                    to.start = t.start;
                    to.end = t.end;
                    to.x = t.x;
                    to.y = t.y;
                    to.width = t.width;
                    to.height = t.height;
                }
                for (const auto& s : b.picture->says) {
                    auto& to = p.says.emplace_back();
                    to.start = s.start;
                    to.end = s.end;
                    to.text = s.text;
                }
                u.picture = std::move(p);
            }
            arm.blocks.push_back(std::move(u));
        }
        return ui_ok<ui::Typeset_response>(std::move(arm));
    }

    Result<ui::Request_image_response> request_image(Invocation&, const ui::Request_image_request& r) override {
        Err e;
        std::optional<std::string> url;
        {
            std::lock_guard<std::mutex> l(op_mu_);
            auto artifact = id_arg(r.artifact, e);
            std::optional<HubClient> c;
            if (artifact && need_space(e)) c = hub_locked(e);
            if (c) {
                hw::Resolve_bytes_request q;
                q.space = space_;
                q.artifact = *artifact;
                if (auto ok = ok_of(c->resolve_bytes(q), e)) {
                    url.emplace();
                    // The view hands this to SandboxImages.sourceFor, which takes PNG and JPEG;
                    // anything else stays "" and renders as a chip.
                    if (ok->bytes) {
                        const auto mime = sniff_image(*ok->bytes);
                        if (mime == "image/png" || mime == "image/jpeg")
                            *url = "data:" + std::string(mime) + ";base64," + base64(*ok->bytes);
                    }
                }
            }
        }
        if (!url) return ui_fail<ui::Request_image_response>(e);
        ui::Request_image_response_AR_Map_artifact_data_url arm;
        arm.artifact = r.artifact;
        arm.data_url = std::move(*url);
        return ui_ok<ui::Request_image_response>(std::move(arm));
    }

    // Uploads: `logos.streamUpload` drives init → chunks → finalize; the bytes become an image
    // block (see the contract).

    Result<ui::Upload_init_response> upload_init(Invocation&, const ui::Upload_init_request& r) override {
        Err e;
        std::string session;
        {
            std::lock_guard<std::mutex> l(op_mu_);
            const auto now = Clock::now();
            std::erase_if(uploads_, [&](const auto& kv) { return now - kv.second.at > kUploadTtl; });
            auto block = id_arg(r.object, e);
            if (block && need_page(e)) {
                if (uploads_.size() >= kMaxUploads) {
                    fail(e, "busy", "too many uploads in flight");
                } else {
                    session = random_hex(16);
                    uploads_[session] = Upload{*block, *page_, space_, r.filename, {}, now};
                }
            }
        }
        if (session.empty()) return ui_fail<ui::Upload_init_response>(e);
        ui::Upload_init_response_AR_Map_session arm;
        arm.session = std::move(session);
        return ui_ok<ui::Upload_init_response>(std::move(arm));
    }

    Result<ui::Upload_chunk_response> upload_chunk(Invocation&, const ui::Upload_chunk_request& r) override {
        return run<ui::Upload_chunk_response>([&](Err& e) {
            auto it = uploads_.find(r.session);
            if (it == uploads_.end()) return fail(e, "not-found", "no such upload");
            auto& bytes = it->second.bytes;
            // The image travels as one frame: refuse early rather than after the whole file.
            const std::size_t cap = max_frame_ > 256 ? static_cast<std::size_t>(max_frame_ - 256) : kMaxUploadBytes;
            if (bytes.size() + r.data.size() > std::min(cap, kMaxUploadBytes)) {
                uploads_.erase(it);
                return fail(e, "too-large",
                            "images on this network are capped at " + std::to_string(std::min(cap, kMaxUploadBytes) / 1024) + " KiB");
            }
            bytes.insert(bytes.end(), r.data.begin(), r.data.end());
            it->second.at = Clock::now();
            return true;
        });
    }

    Result<ui::Upload_finalize_response> upload_finalize(Invocation&, const ui::Upload_finalize_request& r) override {
        return answer<ui::Upload_finalize_response>([&](Err& e, auto& out) {
            auto node = uploads_.extract(r.session);
            if (node.empty()) return fail(e, "not-found", "no such upload");
            Upload& up = node.mapped();
            if (up.space != space_) return fail(e, "not-joined", "the space changed during the upload");
            auto c = hub_locked(e);
            if (!c) return false;
            hw::Kb_insert_image_request q;
            q.space = up.space;
            q.page = up.page;
            q.block = up.object;
            q.bytes = std::move(up.bytes);
            q.name = std::move(up.filename);
            const auto ok = ok_of(c->kb_insert_image(q), e);
            if (!ok) {
                if (e.code == "too-large") e.detail = "too large for the network: " + e.detail;
                return false;
            }
            out.last = hex(ok->last);
            after_locked(*c, std::nullopt);
            return true;
        });
    }

    Result<ui::Upload_cancel_response> upload_cancel(Invocation&, const ui::Upload_cancel_request& r) override {
        return run<ui::Upload_cancel_response>([&](Err&) {
            uploads_.erase(r.session);
            return true;
        });
    }

    // -- comments --

    Result<ui::Add_comment_response> add_comment(Invocation&, const ui::Add_comment_request& r) override {
        return block_gesture<ui::Add_comment_response>(r.object, [&](HubClient& c, const Id& b, Err& e) {
            hw::Kb_add_comment_request q;
            q.space = space_;
            q.page = *page_;
            q.block = b;
            q.start = r.start;
            q.end = r.end;
            q.base = base_of(r.object, r.base);
            return done(ok_of(c.kb_add_comment(q), e));
        });
    }

    Result<ui::Reply_comment_response> reply_comment(Invocation&, const ui::Reply_comment_request& r) override {
        return block_gesture<ui::Reply_comment_response>(r.tag, [&](HubClient& c, const Id& tag, Err& e) {
            if (trim(r.text).empty() && !r.instead) return std::optional<std::optional<hw::Kb_focus>>(std::optional<hw::Kb_focus>());
            hw::Kb_reply_comment_request q;
            q.instead = r.instead;
            q.space = space_;
            q.tag = tag;
            q.text = r.text;
            // Signed with the handle presence shows (clipped to 64 at set_handle).
            if (!handle_.empty()) q.author = handle_;
            return done(ok_of(c.kb_reply_comment(q), e));
        });
    }

    Result<ui::Resolve_comment_response> resolve_comment(Invocation&, const ui::Resolve_comment_request& r) override {
        return block_gesture<ui::Resolve_comment_response>(r.tag, [&](HubClient& c, const Id& tag, Err& e) {
            hw::Kb_resolve_comment_request q;
            q.space = space_;
            q.page = *page_;
            q.tag = tag;
            q.open = r.open;
            return done(ok_of(c.kb_resolve_comment(q), e));
        });
    }

    // -- presence (ephemeral: the hub relays it, never stores it) --

    Result<ui::Announce_presence_response> announce_presence(Invocation&, const ui::Announce_presence_request& r) override {
        return run<ui::Announce_presence_response>([&](Err& e) {
            if (space_.empty()) return true;
            page_seen_ = r.page;
            block_seen_ = r.block;
            caret_seen_ = std::to_string(r.caret);
            auto c = hub_locked(e);
            if (!c) return false;
            // In a text it is by a letter, and stays there while others write.
            if (r.object) {
                hw::Kb_anchor_request q;
                q.space = space_;
                q.origin = *parse_id(r.block);
                q.base = base_of(*r.object, r.base);
                q.pos = r.caret;
                Err gone;  // a block that is gone: on the page, then, and in no block
                auto ok = ok_of(c->kb_anchor(q), gone);
                if (!ok) block_seen_.clear();
                caret_seen_.clear();
                json_escape_into(caret_seen_, ok ? ok->anchor : std::string());
            }
            last_presence_ = presence_state();
            return announce_locked(*c, e);
        });
    }

    Result<ui::Set_handle_response> set_handle(Invocation&, const ui::Set_handle_request& r) override {
        return run<ui::Set_handle_response>([&](Err& e) {
            // The name is the user's chosen handle, never an OS identity: presence is
            // broadcast to the whole space.
            handle_ = clip(std::string(trim(r.handle)), 64);
            if (last_presence_.empty() || space_.empty() || announcer_ != this) return true;
            last_presence_ = presence_state();  // a heartbeat replays it verbatim
            auto c = hub_locked(e);
            return c && announce_locked(*c, e);
        });
    }

private:
    struct Content {
        std::string text;
        std::uint64_t rev = 0;
        std::vector<ui::Span> spans;
        std::vector<ui::Embed> embeds;
        bool operator==(const Content&) const = default;
    };

    struct Upload {
        Id object;
        Id page;
        std::string space;
        std::string filename;
        std::vector<std::uint8_t> bytes;
        Clock::time_point at;
    };

    using FocusResult = std::optional<std::optional<hw::Kb_focus>>;  // none: failed

    // -- plumbing --

    static bool fail(Err& e, std::string code, std::string detail) {
        e = {std::move(code), std::move(detail)};
        return false;
    }

    template <class Ok>
    static FocusResult done(const std::optional<Ok>& ok) {
        return ok ? FocusResult(std::optional<hw::Kb_focus>()) : std::nullopt;
    }

    // Runs `f` (returning success) under the session lock; failures also reach the view as an
    // error_event, since most gestures are fire-and-forget there.
    template <class Resp, class F>
    Result<Resp> run(F&& f) {
        Timer t("gesture", timing_on() ? type_name<Resp>() : std::string());
        Err e;
        bool ok = false;
        {
            std::lock_guard<std::mutex> l(op_mu_);
            ok = f(e);
            if (!ok) {
                ui::Error_event ev;
                ev.message = clip(e.detail.empty() ? e.code : e.detail, 1024);
                emit(std::move(ev));
            }
            flush_locked();
        }
        if (ok) return ui_ok<Resp>();
        return ui_fail<Resp>(e);
    }

    // A gesture on one object of the open page: parse it, call the hub, re-read the page, and
    // move the caret where the hub says.
    template <class Resp, class F>
    Result<Resp> block_gesture(const std::string& object, F&& f) {
        return run<Resp>([&](Err& e) {
            auto id = id_arg(object, e);
            if (!id || !need_page(e)) return false;
            auto c = hub_locked(e);
            if (!c) return false;
            FocusResult focus = f(*c, *id, e);
            if (!focus) return false;
            after_locked(*c, *focus);
            return true;
        });
    }

    // The next read of `block` covers the view's edits up to `seq`: the hub has taken them. One it
    // refused is never covered; the view takes it back on hearing so.
    void applied_locked(const std::string& block, std::uint64_t seq) {
        auto& applied = applied_seq_[block];
        applied = std::max(applied, seq);
    }

    // A gesture the view has already made on screen, and numbered. The next layout covers it, and
    // the next text of `blocks`.
    template <class Resp, class F>
    Result<Resp> shown_gesture(std::uint64_t seq, std::initializer_list<std::string> blocks, F&& f) {
        return run<Resp>([&](Err& e) {
            if (!need_page(e)) return false;
            auto c = hub_locked(e);
            const bool ok = c && f(*c, e);
            if (ok) layout_seq_ = std::max(layout_seq_, seq);
            for (const auto& b : blocks) {
                if (ok) applied_locked(b, seq);
                else chain_.erase(b);
            }
            if (c) rebuild_blocks_locked(*c);
            return ok;
        });
    }

    // `run` for a query or a gesture that answers something: `f` fills the success arm.
    template <class Resp, class F>
    Result<Resp> answer(F&& f) {
        Timer t("gesture", timing_on() ? type_name<Resp>() : std::string());
        Err e;
        OkOf<Resp> out{};
        bool ok = false;
        {
            std::lock_guard<std::mutex> l(op_mu_);
            ok = f(e, out);
            flush_locked();
        }
        // Queries fail quietly: the view decides what to say (an older hub has no canvas).
        if (ok) return ui_ok<Resp>(std::move(out));
        return ui_fail<Resp>(e);
    }

    // "" is none; anything else must be an id.
    bool ref_arg(const std::string& ref, std::optional<Id>& out, Err& e) {
        out.reset();
        if (ref.empty()) return true;
        out = id_arg(ref, e);
        return out.has_value();
    }

    // Signed with the handle presence shows (clipped to 64 at set_handle).
    template <class Q>
    void sign(Q& q) const {
        if (!handle_.empty()) q.author = handle_;
    }

    static ui::Canvas_line canvas_line_of(const hw::Kb_outline_line& l) {
        ui::Canvas_line u;
        switch (l.kind) {
            case hw::Kb_outline_line_Kind::H1: u.kind = ui::Canvas_line_Kind::H1; break;
            case hw::Kb_outline_line_Kind::H2: u.kind = ui::Canvas_line_Kind::H2; break;
            case hw::Kb_outline_line_Kind::Li: u.kind = ui::Canvas_line_Kind::Li; break;
            case hw::Kb_outline_line_Kind::Code: u.kind = ui::Canvas_line_Kind::Code; break;
            case hw::Kb_outline_line_Kind::P: u.kind = ui::Canvas_line_Kind::P; break;
            case hw::Kb_outline_line_Kind::Img: u.kind = ui::Canvas_line_Kind::Img; break;
            case hw::Kb_outline_line_Kind::Row: u.kind = ui::Canvas_line_Kind::Row; break;
            case hw::Kb_outline_line_Kind::Col: u.kind = ui::Canvas_line_Kind::Col; break;
        }
        u.text = clip(l.text, 512);
        if (l.artifact) u.artifact = hex(*l.artifact);
        if (l.children) {
            std::vector<ui::Canvas_line> kids;
            kids.reserve(l.children->size());
            for (const auto& c : *l.children) kids.push_back(canvas_line_of(c));
            u.children = std::move(kids);
        }
        return u;
    }

    static ui::Canvas_node canvas_node_of(const hw::Kb_canvas_node& n) {
        ui::Canvas_node u;
        u.obj = hex(n.obj);
        u.origin = hex(n.origin);
        u.title = n.title;
        u.kind = n.kind == hw::Kb_canvas_node_Kind::Board ? ui::Canvas_node_Kind::Board : ui::Canvas_node_Kind::Doc;
        u.parent = hex(n.parent);
        u.depth = n.depth;
        u.x = n.x;
        u.y = n.y;
        u.placed = n.placed;
        u.pos_conflict = n.pos_conflict;
        u.conflicted = n.conflicted;
        u.orphan = n.orphan;
        u.looped = n.looped;
        u.body = n.body;
        u.refs.reserve(n.refs.size());
        for (const auto& r : n.refs) {
            ui::Canvas_ref ur;
            ur.board = hex(r.board);
            ur.x = r.x;
            ur.y = r.y;
            ur.pos_conflict = r.pos_conflict;
            u.refs.push_back(ur);
        }
        u.outline.reserve(n.outline.size());
        for (const auto& l : n.outline) u.outline.push_back(canvas_line_of(l));
        u.blocks = n.blocks;
        u.comments = n.comments;
        u.set = n.set;
        return u;
    }

    std::optional<Id> id_arg(const std::string& hex_id, Err& e) {
        auto id = parse_id(hex_id);
        if (!id) fail(e, "invalid-argument", "not a 64-digit hex id: \"" + clip(hex_id, 80) + "\"");
        return id;
    }

    bool need_space(Err& e) { return !space_.empty() || fail(e, "not-joined", "join a space first"); }
    bool need_page(Err& e) { return need_space(e) && (page_.has_value() || fail(e, "no-page", "open a page first")); }

    std::optional<HubClient> hub_locked(Err& e) {
        auto c = hub_->client();
        if (!c) {
            const std::string why = c.error().message.value_or("no route");
            fail(e, "hub-unavailable", "nool_module is unavailable: " + why);
            set(view_.hub_status, patch_.hub_status, ui::Hub_status::Error);
            set(view_.status_message, patch_.status_message, e.detail);
            return std::nullopt;
        }
        return std::move(c.value());
    }

    template <class T>
    void set(T& cur, std::optional<T>& patch, T v) {
        if (cur == v) return;
        cur = v;
        patch = std::move(v);
        patched_ = true;
    }

    template <class Ev>
    void emit(Ev ev) {
        std::lock_guard<std::mutex> l(omu_);
        outq_.push_back([this, ev = std::move(ev)] { (void)NoolBackendBase::publish(svc_, ev); });
        ocv_.notify_all();
    }

    // The view-state patch, then any focus move: the focus names a block the patch may be
    // what brings into the layout.
    void flush_locked() {
        if (patched_) {
            emit(std::move(patch_));
            patch_ = {};
            patched_ = false;
        }
        if (pending_focus_) emit(*std::exchange(pending_focus_, std::nullopt));
        if (std::exchange(pending_title_focus_, false)) {
            ui::Focus_title_event ev;
            ev.focus = true;
            emit(std::move(ev));
        }
    }

    void focus_locked(const hw::Kb_focus& f) {
        ui::Focus_block_event ev;
        ev.object = hex(f.block);
        ev.caret = f.caret;
        pending_focus_ = std::move(ev);
    }

    void after_locked(HubClient& c, const std::optional<hw::Kb_focus>& focus) {
        rebuild_blocks_locked(c);
        if (focus) focus_locked(*focus);
    }

    // -- session --

    void set_space_locked(const std::string& space) {
        space_ = space;
        set(view_.space_id, patch_.space_id, space);
        std::lock_guard<std::mutex> l(wmu_);
        watched_space_ = space;
    }

    static constexpr std::pair<const char*, hw::Role> ROLES[] = {
        {"admin", hw::Role::Admin}, {"editor", hw::Role::Editor}, {"reader", hw::Role::Reader}};
    static std::string role_name(hw::Role r) {
        for (const auto& [name, role] : ROLES)
            if (role == r) return name;
        return "";
    }
    static std::optional<hw::Role> role_named(std::string_view s) {
        for (const auto& [name, role] : ROLES)
            if (s == name) return role;
        return std::nullopt;
    }

    bool go_locked(HubClient& c, const std::string& space, Err& e, const std::optional<Id>& page = std::nullopt) {
        if (space == space_) return true;  // already here: keep the open page
        hw::Join_space_request q;
        q.space = space;
        if (!ok_of(c.join_space(q), e)) return false;
        close_page_locked();
        set_space_locked(space);
        set(view_.status_message, patch_.status_message, "Joined " + space.substr(0, space.find('~')));
        set(view_.catching_up, patch_.catching_up, true);  // the hub says hello on a join
        read_space_locked(c);
        refresh_spaces_locked(c);
        rebuild_pages_locked(c);
        if (!page || !open_page_locked(c, *page)) open_first_page_locked(c);
        return true;
    }

    // A change to who may edit the space, and what one may do in it after.
    template <class Resp, class F>
    Result<Resp> listed(F f) {
        return run<Resp>([&](Err& e) {
            if (!need_space(e)) return false;
            auto c = hub_locked(e);
            if (!c || !f(*c, e)) return false;
            read_space_locked(*c);
            return true;
        });
    }

    static ui::Commit commit_of(const hw::Kb_commit& h) {
        ui::Commit u;
        u.version = hex(h.version);
        u.author = clip(h.author, 64);
        u.at_ms = h.at_ms;
        u.note = clip(h.note, 1024);
        return u;
    }

    static std::string change_name(hw::Kb_change_Change c) {
        switch (c) {
            case hw::Kb_change_Change::Added: return "added";
            case hw::Kb_change_Change::Removed: return "removed";
            case hw::Kb_change_Change::Changed: return "changed";
            case hw::Kb_change_Change::Moved: return "moved";
            case hw::Kb_change_Change::Format: break;
        }
        return "format";
    }

    bool version_arg(const std::optional<std::string>& arg, std::optional<Id>& out, Err& e) {
        if (!arg) return true;
        out = parse_id(*arg);
        return out.has_value() || fail(e, "invalid-argument", "not a version");
    }

    // A change to where the open document stands, and what the view shows of it after.
    template <class Resp, class F>
    Result<Resp> reviewed(F f) {
        return run<Resp>([&](Err& e) {
            if (!need_page(e)) return false;
            auto c = hub_locked(e);
            if (!c || !f(*c, e)) return false;
            read_review_locked(*c);
            if (follow_) rebuild_blocks_locked(*c);
            return true;
        });
    }

    void read_review_locked(HubClient& c) {
        review_due_ = false;
        if (!page_) return;
        hw::Kb_page_review_request q;
        q.space = space_;
        q.page = *page_;
        Err e;
        Timer t("  kb_page_review");
        auto ok = ok_of(c.kb_page_review(q), e);
        if (!ok) return;
        ui::Review u;
        u.draft = ok->review.draft;
        u.commits = ok->review.commits;
        if (ok->review.committed) u.committed = commit_of(*ok->review.committed);
        if (ok->review.ready) u.ready = commit_of(*ok->review.ready);
        set(view_.review, patch_.review, std::move(u));
        // One may only read the space: the committed version is the document.
        if (follow_ && view_.review.committed) version_ = parse_id(view_.review.committed->version);
    }

    // The next read is of another version: every text and the layout go out again.
    void show_anew() { shown_anew_ = true; }

    void close_page_locked() {
        page_.reset();
        version_.reset();
        follow_ = false;
        set(view_.review, patch_.review, ui::Review{});
        set(view_.shown_version, patch_.shown_version, std::string());
        set(view_.trashed, patch_.trashed, ui::Trashed{});
        content_.clear();
        set(view_.current_page, patch_.current_page, std::string());
        set(view_.page_title, patch_.page_title, std::string());
        set(view_.page_kind, patch_.page_kind, std::string());
        set(view_.title_conflict, patch_.title_conflict, {});
        set(view_.comments, patch_.comments, {});
        set(view_.layout, patch_.layout, ui::Page_layout{{}, layout_seq_});
    }

    // The first one that is there to be read.
    void open_first_page_locked(HubClient& c) {
        const auto first = std::find_if(hub_pages_.begin(), hub_pages_.end(), [](const auto& p) { return p.kind != "formatting" && p.kind != "board"; });
        if (first != hub_pages_.end()) open_page_locked(c, first->obj);
    }

    bool open_page_locked(HubClient& c, const Id& page, Err* err = nullptr) {
        if (page_ == page) return true;
        Err local;
        Err& e = err ? *err : local;
        hw::Kb_open_page_request q;
        q.space = space_;
        q.page = page;
        if (!ok_of(c.kb_open_page(q), e)) return false;
        close_page_locked();
        page_ = page;
        set(view_.current_page, patch_.current_page, hex(page));
        follow_ = view_.read_only;
        still_open_locked(c);
        read_review_locked(c);
        rebuild_blocks_locked(c);
        return true;
    }

    bool create_page_locked(std::optional<Id> parent, Err& e) {
        if (!need_space(e)) return false;
        auto c = hub_locked(e);
        if (!c) return false;
        hw::Kb_create_page_request q;
        q.space = space_;
        q.parent = parent;
        auto ok = ok_of(c->kb_create_page(q), e);
        if (!ok) return false;
        rebuild_pages_locked(*c);
        if (!open_page_locked(*c, ok->page, &e)) return false;
        pending_title_focus_ = true;
        return true;
    }

    bool insert_block_locked(const std::optional<Id>& after, const std::string& act, Err& e) {
        if (!need_page(e)) return false;
        auto c = hub_locked(e);
        if (!c) return false;
        hw::Kb_insert_block_request q;
        q.space = space_;
        q.page = *page_;
        q.after = after;
        q.act = act;
        auto ok = ok_of(c->kb_insert_block(q), e);
        if (!ok) return false;
        after_locked(*c, ok->focus);
        return true;
    }

    void refresh_spaces_locked(HubClient& c) {
        auto r = c.list_spaces(hw::List_spaces_request{});
        if (r) set(view_.recent_spaces, patch_.recent_spaces, r.value().spaces);
    }

    void apply_network_locked(hw::Network_state s, const std::optional<std::string>& detail) {
        net_status_ = status_of(s, detail, net_msg_);
        set(view_.offline, patch_.offline, s == hw::Network_state::Offline);
        publish_status_locked();
    }

    void publish_status_locked() {
        std::string msg = net_msg_;
        set(view_.hub_status, patch_.hub_status, net_status_);
        set(view_.status_message, patch_.status_message, clip(std::move(msg), 512));
    }

    // The hub's counters: frames it kept local (too large to send).
    void read_status_locked(HubClient& c, bool with_network) {
        auto st = c.status(hw::Status_request{});
        if (!st) return;
        const auto& v = st.value();
        max_frame_ = v.max_frame;
        if (with_network) {
            net_status_ = status_of(v.network, v.detail, net_msg_);
            // Who went offline still is, after a restart.
            set(view_.offline, patch_.offline, v.network == hw::Network_state::Offline);
        }
        if (dropped_seen_ && v.dropped_frames > *dropped_seen_) {
            ui::Error_event ev;
            ev.message = "An edit was too large for the network: it is saved here but did not reach peers";
            emit(std::move(ev));
        }
        dropped_seen_ = v.dropped_frames;
        publish_status_locked();
    }

    // A fresh route: the hub may have restarted, so rejoin and re-read what events cover.
    void reopened_locked(HubClient& c) {
        read_status_locked(c, true);
        refresh_spaces_locked(c);
        if (!space_.empty()) {
            hw::Join_space_request q;
            q.space = space_;
            Err e;
            ok_of(c.join_space(q), e);
        }
    }

    // -- re-reads --

    // The hub's version behind a position from the view.
    std::optional<std::uint64_t> base_of(const std::string& obj, const std::optional<std::uint64_t>& took) const {
        if (!took) return std::nullopt;
        if (const auto it = chain_.find(obj); it != chain_.end())
            for (const auto& c : it->second)
                if (c.took == *took) return c.now;
        return took;
    }

    // Where a caret was is asked of a version after one has typed on from the next.
    void typed_on(const std::string& obj, std::uint64_t took, std::uint64_t now) {
        auto& all = chain_[obj];
        std::erase_if(all, [&](const Chain& c) { return c.took == took; });
        all.push_front({took, now});
        if (all.size() > 8) all.pop_back();
    }

    void rebuild_locked(HubClient& c) {
        rebuild_pages_locked(c);
        rebuild_blocks_locked(c);
    }

    // The hub is there and cannot answer a read: say so, once, or the view is stale unawares.
    void unread(const char* what, const Err& e) {
        std::fprintf(stderr, "nool_backend: reading %s: %s %s\n", what, e.code.c_str(), e.detail.c_str());
        if (std::exchange(told_unread_, true)) return;
        ui::Error_event ev;
        ev.message = clip(std::string("Could not read ") + what + ": " + (e.detail.empty() ? e.code : e.detail), 1024);
        emit(std::move(ev));
    }

    void rebuild_pages_locked(HubClient& c) {
        if (space_.empty()) return;
        Timer t("rebuild_pages");
        hw::Kb_page_tree_request q;
        q.space = space_;
        if (view_.read_only) q.committed = true;
        Err e;
        auto ok = ok_of(c.kb_page_tree(q), e);
        if (!ok) return unread("the page list", e);
        hub_pages_ = std::move(ok->pages);
        set(view_.formatting, patch_.formatting, ok->formatting);
        std::vector<ui::Page_row> rows;
        rows.reserve(hub_pages_.size());
        for (const auto& p : hub_pages_) {
            ui::Page_row row;
            row.obj = hex(p.obj);
            row.origin = hex(p.origin);
            row.title = p.title;
            row.parent = hex(p.parent);
            row.depth = p.depth;
            row.orphan = p.orphan;
            row.conflicted = p.conflicted;
            row.kind = p.kind;
            rows.push_back(std::move(row));
        }
        publish_rows_locked(std::move(rows));
        if (page_ && !still_open_locked(c)) close_page_locked();
    }

    // Whether the open page can stay open: one of the space's, or one in the trash, which it then says.
    bool still_open_locked(HubClient& c) {
        ui::Trashed trashed;
        bool there = false;
        for (const auto& p : hub_pages_) there = there || p.obj == *page_;
        if (!there) {
            hw::Kb_trash_request q;
            q.space = space_;
            Err e;
            auto ok = ok_of(c.kb_trash(q), e);
            if (!ok) return true;  // not known; the next look says
            for (const auto& p : ok->pages) {
                if (p.obj != *page_) continue;
                there = trashed.on = true;
                trashed.author = clip(p.author, 64);
                trashed.at_ms = p.at_ms;
            }
        }
        set(view_.trashed, patch_.trashed, trashed);
        return there;
    }

    // The page list as lcn_ui_model deltas: in-place updates when only rows changed, a reset
    // when the shape did.
    void publish_rows_locked(std::vector<ui::Page_row> next) {
        if (next == rows_) return;
        ui::Pages_delta_event ev;
        if (next.size() == rows_.size()) {
            for (std::size_t i = 0; i < next.size();) {
                if (next[i] == rows_[i]) {
                    ++i;
                    continue;
                }
                ui::Pages_delta_op_AR_Update up;
                up.index = static_cast<std::uint32_t>(i);
                for (; i < next.size() && !(next[i] == rows_[i]); ++i) up.rows.push_back(next[i]);
                ui::Pages_delta_op op;
                op.arm = std::move(up);
                ev.ops.push_back(std::move(op));
            }
        } else {
            ui::Pages_delta_op_AR_Reset reset;
            reset.rows = next;
            reset.total = static_cast<std::uint32_t>(next.size());
            ui::Pages_delta_op op;
            op.arm = std::move(reset);
            ev.ops.push_back(std::move(op));
        }
        ev.prev_revision = rev_;
        ev.new_revision = ++rev_;
        rows_ = std::move(next);
        emit(std::move(ev));
    }

    bool rebuild_blocks_locked(HubClient& c, Err* err = nullptr) {
        if (!page_) return true;
        Timer total("rebuild_blocks");
        Err local;
        Err& e = err ? *err : local;
        review_due_ = true;
        hw::Kb_page_blocks_request q;
        q.space = space_;
        q.page = *page_;
        q.version = version_;
        Timer read("  kb_page_blocks");
        auto ok = ok_of(c.kb_page_blocks(q), e);
        if (!ok && version_) {
            // Not all of it is here yet: the draft until it is.
            if (err) version_.reset();
            q.version.reset();
            Err again;
            ok = ok_of(c.kb_page_blocks(q), again);
        }
        if (!ok) {
            unread("the page", e);
            return false;
        }
        const std::string shown = q.version ? hex(*q.version) : std::string();
        if (shown != view_.shown_version) show_anew();
        set(view_.shown_version, patch_.shown_version, shown);
        const bool anew = std::exchange(shown_anew_, false);
        read.detail = std::to_string(ok->page.leaves.size()) + " leaves";
        read.stop();
        told_unread_ = false;
        const auto& pg = ok->page;
        set(view_.page_title, patch_.page_title, pg.title);
        set(view_.page_kind, patch_.page_kind, pg.kind.value_or(""));
        set(view_.title_conflict, patch_.title_conflict, pg.title_conflict);

        // The layout replicates only on a structural change; typing rides block_updated_event,
        // so the view's delegates survive it. The snapshot copy stays current for new views.
        std::vector<ui::Node> layout;
        layout.reserve(pg.tree.size());
        for (const auto& n : pg.tree) layout.push_back(to_ui(n, pg.leaves, applied_seq_));
        const bool moved = anew || view_.layout.seq != layout_seq_ || !same_structure(layout, view_.layout.nodes);
        view_.layout.nodes = std::move(layout);
        view_.layout.seq = layout_seq_;
        if (moved) {
            patch_.layout = view_.layout;
            patched_ = true;
        }

        std::map<std::string, Content> next;
        for (const auto& leaf : pg.leaves) {
            Content content{leaf.text, leaf.rev, to_ui(leaf.spans), to_ui(leaf.embeds, applied_seq_)};
            const std::string obj = hex(leaf.block.obj);
            const auto it = content_.find(obj);
            const bool changed = it != content_.end() && (anew || !(it->second == content));
            // Also when only our edit seq moved (typed and deleted within one read; a block
            // edited before a read first saw it): the view waits for a push covering it.
            const std::uint64_t applied = seq_of(applied_seq_, obj);
            auto& reported = reported_seq_[obj];
            if (changed || applied > reported) {
                ui::Block_updated_event ev;
                ev.object = obj;
                ev.text = content.text;
                ev.rev = content.rev;
                ev.spans = content.spans;
                ev.embeds = content.embeds;
                ev.forced = anew;
                ev.seq = applied;
                reported = applied;
                emit(std::move(ev));
            }
            next.emplace(obj, std::move(content));
        }
        content_ = std::move(next);
        if (q.version) {
            // Comments are on the draft.
            set(view_.comments, patch_.comments, {});
            return true;
        }

        hw::Kb_comments_request cq;
        cq.space = space_;
        cq.page = *page_;
        Timer cread("  kb_comments");
        auto threads = ok_of(c.kb_comments(cq), e);
        cread.stop();
        if (threads) {
            std::vector<ui::Thread> out;
            for (const auto& t : threads->threads) {
                ui::Thread u;
                u.tag = hex(t.tag);
                u.thread_obj = hex(t.thread_obj);
                u.resolved = t.resolved;
                u.was_on = t.was_on.value_or("");
                for (const auto& m : t.messages) {
                    ui::Message um;
                    um.author = m.author;
                    um.text = m.text;
                    um.lead = m.lead;
                    u.messages.push_back(std::move(um));
                }
                for (const auto& f : t.fragments) {
                    ui::Fragment uf;
                    uf.obj = hex(f.obj);
                    uf.start = f.start;
                    uf.end = f.end;
                    uf.quote = f.quote;
                    u.fragments.push_back(std::move(uf));
                }
                out.push_back(std::move(u));
            }
            set(view_.comments, patch_.comments, std::move(out));
        }
        return true;
    }

    // -- presence --

    std::string presence_state() const {
        static constexpr const char* kPalette[] = {"#e0564f", "#4ec97b", "#d8a03d", "#6a9fe8", "#c586c0", "#3fbfb0"};
        const auto color = kPalette[std::hash<std::string>{}(sid_) % std::size(kPalette)];
        std::string s = "{\"sid\":";
        json_escape_into(s, sid_);
        s += ",\"name\":";
        json_escape_into(s, handle_.empty() ? "anon" : handle_);
        s += ",\"color\":";
        json_escape_into(s, color);
        s += ",\"page\":";
        json_escape_into(s, page_seen_);
        s += ",\"block\":";
        json_escape_into(s, block_seen_);
        s += ",\"caret\":" + caret_seen_ + "}";
        return s;
    }

    bool announce_locked(HubClient& c, Err& e) {
        hw::Announce_presence_request q;
        q.space = space_;
        q.state = last_presence_;
        announcer_ = this;
        return ok_of(c.announce_presence(q), e).has_value();
    }

    void read_space_locked(HubClient& c) {
        hw::Space_status_request q;
        q.space = space_;
        Err e;
        auto ok = ok_of(c.space_status(q), e);
        if (!ok) return;
        set(view_.catching_up, patch_.catching_up, ok->status.catching_up);
        set(view_.asking, patch_.asking, ok->status.asking);
        set(view_.locked, patch_.locked, ok->status.locked);
        const bool reads = ok->status.access == hw::Access_mode::Read;
        if (reads == view_.read_only) return;
        set(view_.read_only, patch_.read_only, reads);
        // One who may only read is shown what is committed.
        follow_ = reads;
        version_.reset();
        read_review_locked(c);
        rebuild_locked(c);
        ui::Canvas_changed_event ev;
        ev.space = space_;
        emit(std::move(ev));
    }

    void presence_tick_locked(HubClient& c) {
        if (space_.empty()) {
            set(view_.presence, patch_.presence, {});
            set(view_.catching_up, patch_.catching_up, false);
            set(view_.read_only, patch_.read_only, false);
            set(view_.locked, patch_.locked, false);
            set(view_.asking, patch_.asking, uint64_t{0});
            return;
        }
        Err e;
        if (!last_presence_.empty() && announcer_ == this) announce_locked(c, e);  // outlive the hub's presence TTL
        read_status_locked(c, false);
        read_space_locked(c);
        if (review_due_) {
            const auto was = version_;
            read_review_locked(c);
            if (version_ != was) rebuild_blocks_locked(c);
        }
        read_presence_locked(c);
    }

    void read_presence_locked(HubClient& c) {
        if (space_.empty()) return;
        Err e;
        hw::Presence_request q;
        q.space = space_;
        auto ok = ok_of(c.presence(q), e);
        if (!ok) return;
        std::vector<ui::Peer> peers;
        for (const auto& peer : ok->peers) {
            auto o = parse_flat_json_object(peer.state);
            auto str = [&](const char* k) {
                auto it = o.find(k);
                return it != o.end() && it->second.is_string ? it->second.text : std::string();
            };
            ui::Peer p;
            p.sid = clip(str("sid"), 64);
            if (p.sid.empty() || p.sid == sid_) continue;  // our own echo
            p.name = clip(str("name"), 64);
            p.color = clip(str("color"), 32);
            p.page = parse_id(str("page")) ? str("page") : std::string();
            p.block = parse_id(str("block")) ? str("block") : std::string();
            p.at = clip(str("caret"), 80);
            if (peer.caret) p.caret = *peer.caret;
            else if (auto it = o.find("caret"); it != o.end() && !it->second.is_string)
                p.caret = static_cast<std::uint32_t>(std::strtoul(it->second.text.c_str(), nullptr, 10));
            else if (!p.at.empty()) {
                // By a letter that is still on its way: where it was, until it is here.
                auto was = std::find_if(view_.presence.begin(), view_.presence.end(),
                                        [&](const ui::Peer& w) { return w.sid == p.sid && w.block == p.block; });
                if (was != view_.presence.end()) p.at = was->at, p.caret = was->caret;
                else p.block.clear();
            }
            peers.push_back(std::move(p));
        }
        set(view_.presence, patch_.presence, std::move(peers));
    }

    // -- threads --

    void worker_loop() {
        auto next_tick = Clock::now();
        auto next_reconnect = Clock::now();
        while (true) {
            bool dirty = false, reopened = false, lost = false;
            std::optional<hw::Network_state_changed_event> net;
            {
                std::unique_lock<std::mutex> l(wmu_);
                wcv_.wait_until(l, next_tick, [&] { return stop_ || dirty_ || reopened_ || lost_ || net_.has_value(); });
                if (stop_) return;
                // Frames come in bursts (sync, a peer's typing run): let one re-read cover them.
                if (dirty_ && !reopened_ && !lost_) {
                    wcv_.wait_for(l, kFrameDebounce, [&] { return stop_; });
                    if (stop_) return;
                }
                dirty = std::exchange(dirty_, false);
                reopened = std::exchange(reopened_, false);
                lost = std::exchange(lost_, false);
                net = std::exchange(net_, std::nullopt);
            }
            const auto now = Clock::now();
            const bool tick = now >= next_tick;
            if (tick) next_tick = now + kPresenceInterval;

            std::lock_guard<std::mutex> l(op_mu_);
            hub_->refresh_if_due();
            auto c = hub_->client_if_open();
            if (!c && started_ && (lost || now >= next_reconnect)) {
                // Route gone after `start` (the hub restarted): say so and reopen. Never before
                // `start`: opening at load is the view's call to make.
                set(view_.hub_status, patch_.hub_status, ui::Hub_status::Initialising);
                set(view_.status_message, patch_.status_message, std::string("Reconnecting to nool_module..."));
                next_reconnect = now + kReconnectInterval;
                if (auto opened = hub_->client(); opened) {
                    c = std::move(opened.value());
                    reopened = true;
                    std::lock_guard<std::mutex> w(wmu_);
                    reopened_ = false;  // handled here
                }
            }
            if (c) {
                if (reopened) reopened_locked(*c);
                if (net) apply_network_locked(net->network, net->detail);
                if (dirty || reopened) {
                    rebuild_locked(*c);
                    if (!space_.empty()) {
                        ui::Canvas_changed_event ev;
                        ev.space = space_;
                        emit(std::move(ev));
                    }
                }
                if (tick) presence_tick_locked(*c);
                else if (dirty) read_presence_locked(*c);  // the carets, in the text as it is now
            }
            flush_locked();
        }
    }

    void outbox_loop() {
        std::unique_lock<std::mutex> l(omu_);
        while (true) {
            ocv_.wait(l, [&] { return ostop_ || !outq_.empty(); });
            if (outq_.empty()) return;  // stopping, drained
            auto job = std::move(outq_.front());
            outq_.pop_front();
            obusy_ = true;
            l.unlock();
            job();
            l.lock();
            obusy_ = false;
            ocv_.notify_all();
        }
    }

    void drain_outbox() {
        std::unique_lock<std::mutex> l(omu_);
        ocv_.wait(l, [&] { return ostop_ || (outq_.empty() && !obusy_); });
    }

    ::logos::sdk::Services svc_;
    std::unique_ptr<HubLink> hub_;

    // worker inbox (`wmu_`)
    std::mutex wmu_;
    std::condition_variable wcv_;
    bool stop_ = false;
    bool dirty_ = false;
    bool reopened_ = false;
    bool lost_ = false;
    std::optional<hw::Network_state_changed_event> net_;
    std::string watched_space_;
    std::thread worker_;

    // outbox (`omu_`)
    std::mutex omu_;
    std::condition_variable ocv_;
    std::deque<std::function<void()>> outq_;
    bool obusy_ = false;
    bool ostop_ = false;
    std::thread outbox_;

    // session (`op_mu_`)
    std::mutex op_mu_;
    std::string space_;
    bool started_ = false;  // `start` ran: the worker may (re)open the route
    ui::Hub_status net_status_ = ui::Hub_status::Initialising;
    std::string net_msg_ = "Starting...";
    std::uint64_t max_frame_ = 0;
    std::optional<std::uint64_t> dropped_seen_;
    std::optional<Id> page_;
    // The version of it shown (none: the draft), and whether that is whichever is committed.
    std::optional<Id> version_;
    bool follow_ = false;
    bool shown_anew_ = false;
    bool review_due_ = false;  // `review` may be behind the page
    ui::Get_view_state_response view_;
    ui::View_state_changed_event patch_;
    bool patched_ = false;
    std::optional<ui::Focus_block_event> pending_focus_;
    bool pending_title_focus_ = false;
    bool told_unread_ = false;
    std::vector<hw::Kb_page> hub_pages_;
    std::vector<ui::Page_row> rows_;
    std::uint64_t rev_ = 0;
    std::map<std::string, Content> content_;  // by block object hex
    // This view's edit seqs per block object: the last processed, the last a push reported.
    // Kept across pages: the view's numbering is per session.
    Seqs applied_seq_;
    Seqs reported_seq_;
    std::uint64_t layout_seq_ = 0;  // the last of its gestures on the page's blocks, likewise
    // Per block object: the versions the view last took, the newest first, and the hub's number for
    // each with this view's edits since. The view need not hear that number to type on.
    struct Chain {
        std::uint64_t took = 0;
        std::uint64_t now = 0;
    };
    std::map<std::string, std::deque<Chain>> chain_;
    std::map<std::string, Upload> uploads_;
    // A window in two halves has a session for each, and is one person: the one who is where the
    // last of them said.
    inline static const std::string sid_ = random_hex(6);
    inline static std::atomic<const Backend*> announcer_{nullptr};
    std::string handle_;
    std::string last_presence_;
    std::string page_seen_;
    std::string block_seen_;
    std::string caret_seen_ = "0";  // as JSON: a number in a title, what it stands at in a text
};

}  // namespace
}  // namespace hwui

namespace logos::module {

::logos::sdk::Result<std::unique_ptr<NoolBackendBase>> create_nool_backend(const ::logos::sdk::ModuleInit& init) {
    return std::unique_ptr<NoolBackendBase>(std::make_unique<::hwui::Backend>(init));
}

}  // namespace logos::module
