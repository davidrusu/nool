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
    // A backend event for the view of a side (0, or 1 where the window has two): its qualified id (nool_view.<name>_event) and CBOR payload.
    void (*view_event)(void* user_data, int side, const char* id, const uint8_t* cbor, size_t len);
    // A delivery_module call. `op`: "start" (createNode + start; succeed if already running),
    // "subscribe", "unsubscribe" (topic) or "send" (topic, payload). 0, or nonzero with `err`.
    int (*delivery)(void* user_data, const char* op, const char* topic, const uint8_t* payload,
                    size_t payload_len, char* err, size_t err_cap);
    void (*log)(void* user_data, const char* line);
} NoolHostHooks;

// Loads the hub and the backend (paths to their libraries); state under state_dir/{hub,ui}.
NoolHost* nool_host_start(const char* hub_lib, const char* backend_lib, const char* state_dir,
                          NoolHostHooks hooks, char* err, size_t err_cap);

// One backend method of a side by bare name with its request's CBOR. 0 with the response in *out (free
// with nool_host_free), else a Logos error code with the message in err.
int nool_host_call(NoolHost* host, int side, const char* method, const uint8_t* params, size_t params_len,
                   uint8_t** out, size_t* out_len, char* err, size_t err_cap);
void nool_host_free(uint8_t* ptr, size_t len);

// delivery_module's events, as Basecamp 0.4.x emits them.
void nool_host_delivery_message(NoolHost* host, const char* message_hash, const char* topic,
                                const uint8_t* payload, size_t payload_len, int64_t timestamp_ns);
void nool_host_delivery_connection(NoolHost* host, const char* status);

// -- full-size pictures (bc04/host/src/original.rs) --
//
// A picture too big for one network message is embedded as a small JPEG preview that names the
// encrypted original in storage_module. These are plain functions: no host, any thread.

typedef struct NoolOriginal NoolOriginal;

// A PNG or JPEG without its metadata (where and when it was taken, by what and whom), its
// pixels untouched: *out, freed with nool_host_free. 0 or `err`. nool_original_prepare does
// the same to what it stores.
int nool_picture_clean(const uint8_t* picture, size_t len, uint8_t** out, size_t* out_len,
                       char* err, size_t err_cap);

// Reads the picture at `path`; writes its encrypted copy to `sealed_path` (what storage_module
// gets) and its screen-size rendering to `screen_path`. Null with `err` on failure.
NoolOriginal* nool_original_prepare(const char* path, const char* sealed_path,
                                    const char* screen_path, char* err, size_t err_cap);
// The bytes to embed, once the encrypted copy is stored as `cid` (free with nool_host_free).
int nool_original_embed(const NoolOriginal* original, const char* cid, uint8_t** out,
                        size_t* out_len, char* err, size_t err_cap);
void nool_original_free(NoolOriginal* original);

// Whether an embedded picture names an original: 1 with its storage id in `cid` and the size
// of the encrypted copy, else 0.
int nool_original_find(const uint8_t* embed, size_t len, char* cid, size_t cid_cap,
                       uint64_t* sealed_size);
// Decrypts the copy fetched to `sealed_path` and writes its screen-size rendering. 0 or `err`.
int nool_original_open(const uint8_t* embed, size_t len, const char* sealed_path,
                       const char* screen_path, char* err, size_t err_cap);

// Destroys both modules (the backend first) and frees the host.
void nool_host_stop(NoolHost* host);

#ifdef __cplusplus
}
#endif
