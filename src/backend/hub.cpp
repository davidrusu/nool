#include "hub.hpp"

#include "nool_module_schema.hpp"

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <utility>

namespace hwui {

using ::logos::sdk::ErrorCode;
using ::logos::sdk::Failure;
using ::logos::sdk::unexpected;

namespace {
constexpr auto kRefreshRetry = std::chrono::seconds(30);

std::optional<std::chrono::steady_clock::time_point> refresh_at(std::optional<std::uint64_t> expires_at) {
    if (!expires_at) return std::nullopt;
    const auto now_ms = static_cast<std::uint64_t>(std::chrono::duration_cast<std::chrono::milliseconds>(
                                                       std::chrono::system_clock::now().time_since_epoch())
                                                       .count());
    return std::chrono::steady_clock::now() + refresh_in(*expires_at, now_ms);
}
}  // namespace

std::chrono::milliseconds refresh_in(std::uint64_t expires_at, std::uint64_t now_ms) {
    constexpr std::uint64_t kMaxValidityMs = 25ull * 3600 * 1000;
    constexpr std::chrono::milliseconds kMinGap{500}, kFallback{60'000};
    for (const auto [mul, div] : {std::pair<std::uint64_t, std::uint64_t>{1, 1}, {1000, 1}, {1, 1000}, {1, 1000000}}) {
        if (mul > 1 && expires_at > UINT64_MAX / mul) continue;
        const std::uint64_t at_ms = expires_at * mul / div;
        if (at_ms > now_ms && at_ms - now_ms <= kMaxValidityMs)
            return std::max(kMinGap, std::chrono::milliseconds((at_ms - now_ms) / 2));
    }
    return kFallback;  // not wall-clock time: refresh often enough for any sane validity
}

HubLink::HubLink(const ::logos::sdk::Services& services, Sink sink)
    : set_(::logos::sdk::RouteSet::create(services)), sink_(std::move(sink)) {}

HubLink::~HubLink() { close(); }

void HubLink::close() noexcept {
    std::vector<::logos::sdk::Subscription> subs;
    std::optional<::logos::sdk::Route> route;
    {
        std::lock_guard<std::mutex> lock(mu_);
        closed_ = true;
        subs = std::move(subs_);
        route = std::move(route_);
        route_.reset();
    }
    subs.clear();  // ends them
    if (route) route->release();
    set_.close();
}

::logos::sdk::Result<HubClient> HubLink::client() {
    std::lock_guard<std::mutex> lock(mu_);
    if (closed_) return unexpected(Failure(ErrorCode::NotReady, "nool_backend is stopping"));
    if (route_ && alive_ && alive_->load(std::memory_order_acquire)) return HubClient(*route_);
    return open_locked(true);
}

void HubLink::refresh_if_due() {
    std::lock_guard<std::mutex> lock(mu_);
    if (closed_ || !route_ || !refresh_at_ || std::chrono::steady_clock::now() < *refresh_at_) return;
    if (!alive_ || !alive_->load(std::memory_order_acquire)) return;  // lost: the worker reopens
    if (auto c = open_locked(false); !c) {
        std::fprintf(stderr, "nool_backend: refreshing the route to nool_module: %s\n",
                     c.error().message.value_or("failed").c_str());
        refresh_at_ = std::chrono::steady_clock::now() + kRefreshRetry;
    }
}

std::optional<HubClient> HubLink::client_if_open() {
    std::lock_guard<std::mutex> lock(mu_);
    if (!closed_ && route_ && alive_ && alive_->load(std::memory_order_acquire)) return HubClient(*route_);
    return std::nullopt;
}

::logos::sdk::Result<HubClient> HubLink::open_locked(bool announce) {
    ::logos::sdk::RouteRequest req;
    req.cardinality = ::logos::sdk::RouteCardinality::Single;
    req.contract_root = ::logos::sdk::gen::doc_nool::document.root;
    req.schema_cbor.assign(nool_schemas::kNoolModuleSchemaCbor.begin(),
                           nool_schemas::kNoolModuleSchemaCbor.end());
    auto alive = std::make_shared<std::atomic<bool>>(true);
    const std::uint64_t gen = current_->load(std::memory_order_acquire) + 1;
    auto opened = set_.open_route(req, [alive, gen, current = current_, lost = sink_.on_lost](ErrorCode) {
        alive->store(false, std::memory_order_release);
        if (lost && current->load(std::memory_order_acquire) == gen) lost();
    });
    if (!opened) return unexpected(std::move(opened).error());

    std::optional<::logos::sdk::Route> chosen;
    std::optional<std::chrono::steady_clock::time_point> chosen_refresh;
    for (auto& o : opened->routes) {
        if (!o.route) continue;
        if (!chosen) {
            chosen = std::move(*o.route);
            chosen_refresh = refresh_at(o.record.expires_at);
        } else {
            o.route->release();
        }
    }
    if (!chosen) return unexpected(Failure(ErrorCode::NotReady, "no nool_module provider available"));

    // Subscriptions end with the route; a failed one leaves the session to its periodic
    // refresh rather than refusing the route.
    HubClient c(*chosen);
    std::vector<::logos::sdk::Subscription> subs;
    if (auto s = c.subscribe_frame_event([sink = sink_.on_frame](const ::nool::Frame_event& ev) {
            if (sink) sink(ev);
        })) {
        subs.push_back(std::move(*s));
    }
    if (auto s = c.subscribe_network_state_changed_event(
            [sink = sink_.on_network](const ::nool::Network_state_changed_event& ev) {
                if (sink) sink(ev);
            })) {
        subs.push_back(std::move(*s));
    }
    if (auto s = c.subscribe_agents_picture_event([sink = sink_.on_picture](const ::nool::Agents_picture_event& ev) {
            if (sink) sink(ev);
        })) {
        subs.push_back(std::move(*s));
    }

    // The new route is armed: retire the old one. Its end no longer counts.
    current_->store(gen, std::memory_order_release);
    std::swap(subs_, subs);
    subs.clear();
    if (route_) route_->release();
    route_ = std::move(chosen);
    alive_ = std::move(alive);
    refresh_at_ = chosen_refresh;
    if (announce && sink_.on_reopened) sink_.on_reopened();
    return c;
}

}  // namespace hwui
