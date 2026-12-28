// The route to nool_module: opened on first use, replaced halfway to its expiry, reopened
// after it ends, with the subscriptions the session needs armed on every route.
#pragma once

#include "nool_module_client.hpp"

#include <logos/sdk/consumer.hpp>

#include <atomic>
#include <chrono>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <vector>

namespace hwui {

using HubClient = ::logos::client::NoolModuleClient;

class HubLink {
public:
    // Called on the SDK's delivery threads. They must not call the hub (a route cannot be
    // called from its own event handler) nor block: hand the work to another thread.
    struct Sink {
        std::function<void(const ::nool::Frame_event&)> on_frame;
        std::function<void(const ::nool::Network_state_changed_event&)> on_network;
        // An agent's picture is to be made ready.
        std::function<void(const ::nool::Agents_picture_event&)> on_picture;
        std::function<void()> on_reopened;  // a fresh route: re-read state the events cover
        std::function<void()> on_lost;      // the route ended (provider gone or restarting)
    };

    HubLink(const ::logos::sdk::Services& services, Sink sink);
    ~HubLink();
    HubLink(const HubLink&) = delete;
    HubLink& operator=(const HubLink&) = delete;

    // A client over the live route, opening one if there is none.
    ::logos::sdk::Result<HubClient> client();

    // A client over the live route, if there is one; never opens (no Runtime call).
    std::optional<HubClient> client_if_open();

    // Replaces the route when it is halfway to its expiry. A route the Capability Authority
    // allowed lives as long as the decision (`decision_validity_ms`, an hour by default), and
    // `renew_route` extends the record but not a handle already materialized: left alone, the
    // route ends on time with its subscriptions. So open a fresh one, subscribe on it, then
    // release the old one: no gap, and the old one's end is not reported as lost.
    void refresh_if_due();

    // Ends the subscriptions and the route set; `client()` fails after.
    void close() noexcept;

private:
    // Opens a route and arms its subscriptions, then retires the current one. `announce`: tell
    // the sink (a fresh session after a lost route; not for a refresh, which drops nothing).
    ::logos::sdk::Result<HubClient> open_locked(bool announce);

    ::logos::sdk::RouteSet set_;
    Sink sink_;
    std::mutex mu_;  // the fields below; held across opening (which calls the Runtime)
    bool closed_ = false;
    std::optional<::logos::sdk::Route> route_;
    std::shared_ptr<std::atomic<bool>> alive_;
    std::vector<::logos::sdk::Subscription> subs_;
    std::optional<std::chrono::steady_clock::time_point> refresh_at_;  // none: it never expires
    // The current route's generation: a retired route's end is not the link's.
    std::shared_ptr<std::atomic<std::uint64_t>> current_ = std::make_shared<std::atomic<std::uint64_t>>(0);
};

// Half the time left until `expires_at`: logosd writes Unix milliseconds; seconds, microseconds
// and nanoseconds are read too, whichever lands within a policy's validity (24 h) of `now_ms`.
std::chrono::milliseconds refresh_in(std::uint64_t expires_at, std::uint64_t now_ms);

}  // namespace hwui
