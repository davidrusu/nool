// nool-host: Nool's logos-core-nim modules inside a Basecamp 0.4.x backend (bc04/host/src/lib.rs).
#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct NoolHost NoolHost;

// The shim's side. Every callback may be called from any thread, and must not block on the
// thread that called into nool-host (the delivery callbacks are made from nool-host's threads).
typedef struct NoolHostHooks {
    void* user_data;
    // A backend event for the view: its qualified id (hashweb_ui.<name>_event) and CBOR payload.
    void (*view_event)(void* user_data, const char* id, const uint8_t* cbor, size_t len);
    // A delivery_module call. `op`: "start" (createNode + start; succeed if already running),
    // "subscribe", "unsubscribe" (topic) or "send" (topic, payload). 0, or nonzero with `err`.
    int (*delivery)(void* user_data, const char* op, const char* topic, const uint8_t* payload,
                    size_t payload_len, char* err, size_t err_cap);
    void (*log)(void* user_data, const char* line);
} NoolHostHooks;

// Loads the hub and the backend (paths to their libraries); state under state_dir/{hub,ui}.
NoolHost* nool_host_start(const char* hub_lib, const char* backend_lib, const char* state_dir,
                          NoolHostHooks hooks, char* err, size_t err_cap);

// One backend method by bare name with its request's CBOR. 0 with the response in *out (free
// with nool_host_free), else a Logos error code with the message in err.
int nool_host_call(NoolHost* host, const char* method, const uint8_t* params, size_t params_len,
                   uint8_t** out, size_t* out_len, char* err, size_t err_cap);
void nool_host_free(uint8_t* ptr, size_t len);

// delivery_module's events, as Basecamp 0.4.x emits them.
void nool_host_delivery_message(NoolHost* host, const char* message_hash, const char* topic,
                                const uint8_t* payload, size_t payload_len, int64_t timestamp_ns);
void nool_host_delivery_connection(NoolHost* host, const char* status);

// Destroys both modules (the backend first) and frees the host.
void nool_host_stop(NoolHost* host);

#ifdef __cplusplus
}
#endif
