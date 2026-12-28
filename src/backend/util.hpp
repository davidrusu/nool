// Id, text and encoding helpers for nool_backend. Header-only, Qt-free.
#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <map>
#include <optional>
#include <random>
#include <string>
#include <string_view>
#include <vector>

namespace hwui {

using Id = std::array<std::uint8_t, 32>;

// --- UTF-16 ------------------------------------------------------------------------------------

// UTF-16 length of UTF-8 text: the unit of the view's offsets (and of the hub's kb family).
inline std::uint32_t utf16_len(std::string_view s) {
    std::uint32_t n = 0;
    for (std::size_t i = 0; i < s.size(); ++i) {
        const auto b = static_cast<unsigned char>(s[i]);
        if ((b & 0xC0) != 0x80) n += (b >= 0xF0) ? 2u : 1u;  // count lead bytes; 4-byte = a pair
    }
    return n;
}

inline bool is_space(char c) { return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' || c == '\v'; }

inline std::string_view trim(std::string_view s) {
    while (!s.empty() && is_space(s.front())) s.remove_prefix(1);
    while (!s.empty() && is_space(s.back())) s.remove_suffix(1);
    return s;
}

// --- ids ---------------------------------------------------------------------------------------

inline std::string to_hex(const std::uint8_t* p, std::size_t n) {
    static constexpr char k[] = "0123456789abcdef";
    std::string out(n * 2, '0');
    for (std::size_t i = 0; i < n; ++i) {
        out[2 * i] = k[p[i] >> 4];
        out[2 * i + 1] = k[p[i] & 0xF];
    }
    return out;
}

inline std::string hex(const Id& id) { return to_hex(id.data(), id.size()); }

inline std::string hex(const std::optional<Id>& id) { return id ? hex(*id) : std::string(); }

inline int hex_nibble(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

template <class Bytes = Id>
std::optional<Bytes> parse_id(std::string_view s) {
    Bytes id{};
    if (s.size() != 2 * id.size()) return std::nullopt;
    for (std::size_t i = 0; i < id.size(); ++i) {
        const int hi = hex_nibble(s[2 * i]), lo = hex_nibble(s[2 * i + 1]);
        if (hi < 0 || lo < 0) return std::nullopt;
        id[i] = static_cast<std::uint8_t>((hi << 4) | lo);
    }
    return id;
}

inline std::mt19937_64& rng() {
    thread_local std::mt19937_64 gen([] {
        std::random_device rd;
        std::seed_seq seq{rd(), rd(), rd(), rd(), rd(), rd(), rd(), rd()};
        return std::mt19937_64(seq);
    }());
    return gen;
}

inline std::string random_hex(std::size_t bytes) {
    std::vector<std::uint8_t> b(bytes);
    for (auto& x : b) x = static_cast<std::uint8_t>(rng()());
    return to_hex(b.data(), b.size());
}

// --- base64 ------------------------------------------------------------------------------------

inline std::string base64(const std::vector<std::uint8_t>& in) {
    static constexpr char k[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    std::string out;
    out.reserve((in.size() + 2) / 3 * 4);
    std::size_t i = 0;
    for (; i + 2 < in.size(); i += 3) {
        const std::uint32_t v = (in[i] << 16) | (in[i + 1] << 8) | in[i + 2];
        out += k[(v >> 18) & 63];
        out += k[(v >> 12) & 63];
        out += k[(v >> 6) & 63];
        out += k[v & 63];
    }
    if (i + 1 == in.size()) {
        const std::uint32_t v = in[i] << 16;
        out += k[(v >> 18) & 63];
        out += k[(v >> 12) & 63];
        out += "==";
    } else if (i + 2 == in.size()) {
        const std::uint32_t v = (in[i] << 16) | (in[i + 1] << 8);
        out += k[(v >> 18) & 63];
        out += k[(v >> 12) & 63];
        out += k[(v >> 6) & 63];
        out += '=';
    }
    return out;
}

// kb.js sniffImage: a magic-number probe. "" when not an image kb knows.
inline std::string_view sniff_image(const std::vector<std::uint8_t>& b) {
    if (b.size() < 12) return {};
    if (b[0] == 0x89 && b[1] == 0x50) return "image/png";
    if (b[0] == 0xFF && b[1] == 0xD8) return "image/jpeg";
    if (b[0] == 0x47 && b[1] == 0x49) return "image/gif";
    if (b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50) return "image/webp";
    return {};
}

// --- JSON (presence states only) ---------------------------------------------------------------
//
// Presence states are small flat JSON objects; peers may send anything, so the reader is total:
// it answers what it could parse of a top-level object of scalar members and skips the rest.

inline void json_escape_into(std::string& out, std::string_view s) {
    out += '"';
    for (const char c : s) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (static_cast<unsigned char>(c) < 0x20) {
                    static constexpr char k[] = "0123456789abcdef";
                    out += "\\u00";
                    out += k[(c >> 4) & 0xF];
                    out += k[c & 0xF];
                } else {
                    out += c;
                }
        }
    }
    out += '"';
}

struct JsonScalar {
    std::string text;  // strings unescaped; numbers/bools/null verbatim
    bool is_string = false;
};

namespace detail {

inline void json_ws(std::string_view s, std::size_t& i) {
    while (i < s.size() && is_space(s[i])) ++i;
}

inline void put_utf8(std::string& out, std::uint32_t cp) {
    if (cp < 0x80) {
        out += static_cast<char>(cp);
    } else if (cp < 0x800) {
        out += static_cast<char>(0xC0 | (cp >> 6));
        out += static_cast<char>(0x80 | (cp & 0x3F));
    } else if (cp < 0x10000) {
        out += static_cast<char>(0xE0 | (cp >> 12));
        out += static_cast<char>(0x80 | ((cp >> 6) & 0x3F));
        out += static_cast<char>(0x80 | (cp & 0x3F));
    } else {
        out += static_cast<char>(0xF0 | (cp >> 18));
        out += static_cast<char>(0x80 | ((cp >> 12) & 0x3F));
        out += static_cast<char>(0x80 | ((cp >> 6) & 0x3F));
        out += static_cast<char>(0x80 | (cp & 0x3F));
    }
}

inline std::optional<std::uint32_t> hex4(std::string_view s, std::size_t i) {
    if (i + 4 > s.size()) return std::nullopt;
    std::uint32_t v = 0;
    for (std::size_t k = 0; k < 4; ++k) {
        const int n = hex_nibble(s[i + k]);
        if (n < 0) return std::nullopt;
        v = (v << 4) | static_cast<std::uint32_t>(n);
    }
    return v;
}

inline std::optional<std::string> json_string(std::string_view s, std::size_t& i) {
    if (i >= s.size() || s[i] != '"') return std::nullopt;
    ++i;
    std::string out;
    while (i < s.size()) {
        const char c = s[i++];
        if (c == '"') return out;
        if (c != '\\') {
            out += c;
            continue;
        }
        if (i >= s.size()) return std::nullopt;
        const char e = s[i++];
        switch (e) {
            case 'n': out += '\n'; break;
            case 't': out += '\t'; break;
            case 'r': out += '\r'; break;
            case 'b': out += '\b'; break;
            case 'f': out += '\f'; break;
            case 'u': {
                auto cp = hex4(s, i);
                if (!cp) return std::nullopt;
                i += 4;
                if (*cp >= 0xD800 && *cp < 0xDC00 && i + 6 <= s.size() && s[i] == '\\' && s[i + 1] == 'u') {
                    if (auto lo = hex4(s, i + 2); lo && *lo >= 0xDC00 && *lo < 0xE000) {
                        *cp = 0x10000 + ((*cp - 0xD800) << 10) + (*lo - 0xDC00);
                        i += 6;
                    }
                }
                put_utf8(out, *cp);
                break;
            }
            default: out += e;
        }
    }
    return std::nullopt;
}

// Skips one JSON value of any shape (nested containers included).
inline bool json_skip(std::string_view s, std::size_t& i) {
    json_ws(s, i);
    if (i >= s.size()) return false;
    if (s[i] == '"') return json_string(s, i).has_value();
    if (s[i] == '{' || s[i] == '[') {
        int depth = 0;
        while (i < s.size()) {
            const char c = s[i];
            if (c == '"') {
                if (!json_string(s, i)) return false;
                continue;
            }
            if (c == '{' || c == '[') ++depth;
            if (c == '}' || c == ']') {
                if (--depth == 0) {
                    ++i;
                    return true;
                }
            }
            ++i;
        }
        return false;
    }
    while (i < s.size() && s[i] != ',' && s[i] != '}' && s[i] != ']') ++i;
    return true;
}

}  // namespace detail

inline std::map<std::string, JsonScalar> parse_flat_json_object(std::string_view s) {
    std::map<std::string, JsonScalar> out;
    std::size_t i = 0;
    detail::json_ws(s, i);
    if (i >= s.size() || s[i] != '{') return out;
    ++i;
    while (true) {
        detail::json_ws(s, i);
        if (i >= s.size() || s[i] == '}') break;
        auto key = detail::json_string(s, i);
        if (!key) break;
        detail::json_ws(s, i);
        if (i >= s.size() || s[i] != ':') break;
        ++i;
        detail::json_ws(s, i);
        if (i >= s.size()) break;
        if (s[i] == '"') {
            auto v = detail::json_string(s, i);
            if (!v) break;
            out[*key] = JsonScalar{std::move(*v), true};
        } else if (s[i] == '{' || s[i] == '[') {
            if (!detail::json_skip(s, i)) break;
        } else {
            const std::size_t start = i;
            while (i < s.size() && s[i] != ',' && s[i] != '}' && !is_space(s[i])) ++i;
            out[*key] = JsonScalar{std::string(s.substr(start, i - start)), false};
        }
        detail::json_ws(s, i);
        if (i < s.size() && s[i] == ',') ++i;
    }
    return out;
}

}  // namespace hwui
