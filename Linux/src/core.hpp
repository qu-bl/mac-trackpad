#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <chrono>
#include <cstring>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>
#include <stdexcept>
#include <linux/input-event-codes.h>
#include <glib.h>

namespace pad {
using Bytes = std::vector<uint8_t>;
using Frame = std::array<uint8_t, 9>;
inline double now() {
    return g_get_monotonic_time() / 1e6;
}
inline void require(bool ok, const char* s = "Invalid frame") {
    if (!ok)
        throw std::runtime_error(s);
}
inline float number(const Frame& data, int offset) {
    float f;
    std::memcpy(&f, data.data() + offset, 4);
    return f;
}
struct Key {
    int mac, linuxCode;
    const char* label;
    double width = 1;
};
inline const std::vector<std::vector<Key>> rows = {{{53, KEY_ESC, "esc", 1.5},
                                                    {122, KEY_F1, "F1"},
                                                    {120, KEY_F2, "F2"},
                                                    {99, KEY_F3, "F3"},
                                                    {118, KEY_F4, "F4"},
                                                    {96, KEY_F5, "F5"},
                                                    {97, KEY_F6, "F6"},
                                                    {98, KEY_F7, "F7"},
                                                    {100, KEY_F8, "F8"},
                                                    {101, KEY_F9, "F9"},
                                                    {109, KEY_F10, "F10"},
                                                    {103, KEY_F11, "F11"},
                                                    {111, KEY_F12, "F12"}},
                                                   {{50, KEY_GRAVE, "~"},
                                                    {18, KEY_1, "1"},
                                                    {19, KEY_2, "2"},
                                                    {20, KEY_3, "3"},
                                                    {21, KEY_4, "4"},
                                                    {23, KEY_5, "5"},
                                                    {22, KEY_6, "6"},
                                                    {26, KEY_7, "7"},
                                                    {28, KEY_8, "8"},
                                                    {25, KEY_9, "9"},
                                                    {29, KEY_0, "0"},
                                                    {27, KEY_MINUS, "-"},
                                                    {24, KEY_EQUAL, "="},
                                                    {51, KEY_BACKSPACE, "back", 1.7}},
                                                   {{48, KEY_TAB, "tab", 1.5},
                                                    {12, KEY_Q, "Q"},
                                                    {13, KEY_W, "W"},
                                                    {14, KEY_E, "E"},
                                                    {15, KEY_R, "R"},
                                                    {17, KEY_T, "T"},
                                                    {16, KEY_Y, "Y"},
                                                    {32, KEY_U, "U"},
                                                    {34, KEY_I, "I"},
                                                    {31, KEY_O, "O"},
                                                    {35, KEY_P, "P"},
                                                    {33, KEY_LEFTBRACE, "["},
                                                    {30, KEY_RIGHTBRACE, "]"},
                                                    {42, KEY_BACKSLASH, "\\"}},
                                                   {{57, KEY_CAPSLOCK, "caps", 1.8},
                                                    {0, KEY_A, "A"},
                                                    {1, KEY_S, "S"},
                                                    {2, KEY_D, "D"},
                                                    {3, KEY_F, "F"},
                                                    {5, KEY_G, "G"},
                                                    {4, KEY_H, "H"},
                                                    {38, KEY_J, "J"},
                                                    {40, KEY_K, "K"},
                                                    {37, KEY_L, "L"},
                                                    {41, KEY_SEMICOLON, ";"},
                                                    {39, KEY_APOSTROPHE, "'"},
                                                    {36, KEY_ENTER, "enter", 2}},
                                                   {{56, KEY_LEFTSHIFT, "shift", 1.9},
                                                    {6, KEY_Z, "Z"},
                                                    {7, KEY_X, "X"},
                                                    {8, KEY_C, "C"},
                                                    {9, KEY_V, "V"},
                                                    {11, KEY_B, "B"},
                                                    {45, KEY_N, "N"},
                                                    {46, KEY_M, "M"},
                                                    {43, KEY_COMMA, ","},
                                                    {47, KEY_DOT, "."},
                                                    {44, KEY_SLASH, "/"},
                                                    {60, KEY_RIGHTSHIFT, "shift", 1.8},
                                                    {126, KEY_UP, "↑"}},
                                                   {{59, KEY_LEFTCTRL, "ctrl", 1.4},
                                                    {58, KEY_LEFTALT, "alt", 1.4},
                                                    {55, KEY_LEFTMETA, "super", 1.9},
                                                    {49, KEY_SPACE, "space", 5},
                                                    {54, KEY_RIGHTMETA, "super", 1.9},
                                                    {61, KEY_RIGHTALT, "alt", 1.4},
                                                    {123, KEY_LEFT, "←"},
                                                    {125, KEY_DOWN, "↓"},
                                                    {124, KEY_RIGHT, "→"}}};
inline int key(int code) {
    for (auto& row : rows)
        for (auto k : row)
            if (k.mac == code)
                return k.linuxCode;
    return 0;
}
inline int mod(int k) {
    switch (k) {
    case 56:
    case 60:
        return 1;
    case 59:
        return 2;
    case 58:
    case 61:
        return 4;
    case 54:
    case 55:
        return 8;
    default:
        return 0;
    }
}
inline uint64_t touches(const Frame& f) {
    uint64_t w;
    std::memcpy(&w, f.data() + 1, 8);
    return w;
}
inline bool valid(const Frame& f) {
    int k = f[0];
    if (k == 26) {
        int i = f[1] & 63;
        if (i >= 48 || ((i == 0) != bool(f[1] & 128)))
            return false;
        auto p = std::find(f.begin() + 2, f.end(), 0);
        if (!(f[1] & 64))
            return i < 47 && p == f.end();
        return f[2] && std::all_of(p, f.end(), [](auto c) { return c == 0; });
    }
    if (k == 23) {
        auto w = touches(f), n = w & 7;
        return n <= 5 && !(w >> (3 + n * 12));
    }
    float x = number(f, 1), y = number(f, 5);
    if (k < 1 || k > 25 || k == 9 || !(std::abs(x) <= 4096 && std::abs(y) <= 4096))
        return false;
    if (k == 21 || k == 24 || k == 25)
        return x == int(x) && key(int(x)) && y == int(y) && y >= 0 && y <= (k == 21 ? 15 : 0);
    if (k == 22)
        return (x == 0 && y == 0) || (x == 1 && (y == 0 || y == 1));
    return true;
}
struct Framer {
    Frame frame{};
    size_t used = 0;
    template <class Emit> void feed(const uint8_t* data, size_t n, Emit emit) {
        while (n--) {
            frame[used++] = *data++;
            if (used == frame.size()) {
                used = 0;
                require(valid(frame));
                emit(frame);
            }
        }
    }
};
struct Text {
    std::string pending;
    double started = 0;
    std::string take(const Frame& f, double t) {
        if (f[0] != 26 || !valid(f)) {
            pending.clear();
            return {};
        }
        if (f[1] & 128) {
            pending.clear();
            started = t;
        }
        if (t - started > 5 || pending.size() != 7u * (f[1] & 63)) {
            pending.clear();
            return {};
        }
        for (size_t i = 2; i < f.size() && f[i]; ++i)
            pending.push_back(char(f[i]));
        if (!(f[1] & 64))
            return {};
        std::string s;
        s.swap(pending);
        if (!g_utf8_validate(s.data(), s.size(), nullptr))
            return {};
        bool visible = false;
        for (auto p = s.c_str(); *p; p = g_utf8_next_char(p)) {
            auto c = g_utf8_get_char(p);
            if (c < 32 || (c >= 127 && c <= 159) || c == 8232 || c == 8233)
                return {};
            visible |= !g_unichar_isspace(c);
        }
        return visible ? s : "";
    }
};
struct Output {
    virtual ~Output() = default;
    virtual void move(double, double) = 0;
    virtual void wheel(double, double) = 0;
    virtual void button(bool right, bool down) = 0;
    virtual void press(int, bool) = 0;
    virtual bool insert(const std::string&) = 0;
    enum class Rotation { Image, Document, Ignore };
    virtual Rotation rotation() { return Rotation::Image; }
    virtual void clear() {}
};
enum class Route { Off, Bluetooth, Wifi, Usb };
struct Origin {
    std::string id;
    Route route = Route::Off;
    uint64_t link = 0;
    bool operator==(const Origin& o) const { return id == o.id && route == o.route && link == o.link; }
    bool operator!=(const Origin& o) const { return !(*this == o); }
};
struct Engine {
    Output& output;
    std::function<bool(const Origin&, const Frame&, double)> filter;
    std::function<void(const Origin&)> disconnected;
    Origin owner;
    double last = 0, flash = 0, rejected = 0;
    bool drag = false, keyboard = false, zoom = false, enabled = true;
    uint64_t points = 0;
    Text text;
    std::vector<int> held;
    double lights[128] = {};
    explicit Engine(Output& o) : output(o) {}
    int mods() const {
        int m = 0;
        for (int k : held)
            m |= mod(k);
        return m;
    }
    void releaseKeys() {
        for (auto i = held.rbegin(); i != held.rend(); ++i)
            output.press(key(*i), false);
        held.clear();
    }
    void releaseDrag() {
        if (drag)
            output.button(false, false);
        drag = false;
    }
    void reset() {
        releaseKeys();
        releaseDrag();
        keyboard = false;
        zoom = false;
        points = 0;
        text = {};
        owner = {};
        last = 0;
        std::fill_n(lights, 128, 0.);
        output.clear();
    }
    void expire(double t) {
        if (owner.route != Route::Off && t - last > (owner.route == Route::Bluetooth ? 4 : 2.5))
            reset();
    }
    void lose(const Origin& s) {
        if (disconnected)
            disconnected(s);
        if (owner == s)
            reset();
    }
    void chord(int code, int flags) {
        for (int k : held)
            if (key(k) == code)
                return;
        int extra = flags & ~mods();
        const int keys[] = {KEY_LEFTSHIFT, KEY_LEFTCTRL, KEY_LEFTALT, KEY_LEFTMETA};
        for (int i = 0; i < 4; i++)
            if (extra & (1 << i))
                output.press(keys[i], true);
        output.press(code, true);
        output.press(code, false);
        for (int i = 3; i >= 0; i--)
            if (extra & (1 << i))
                output.press(keys[i], false);
    }
    void gesture(int k, float x) {
        // GNOME defaults, physical keycodes. Applications handle zoom / rotate.
        switch (k) {
        case 10:
            if (x)
                chord(x > 0 ? KEY_EQUAL : KEY_MINUS, 2);
            zoom = false;
            break;
        case 11:
            if (x)
                switch (output.rotation()) {
                case Output::Rotation::Image:
                    chord(KEY_R, x > 0 ? 2 : 3);
                    break;
                case Output::Rotation::Document:
                    chord(x > 0 ? KEY_RIGHT : KEY_LEFT, 2);
                    break;
                case Output::Rotation::Ignore:
                    break;
                }
            break;
        case 12:
            if (zoom)
                chord(KEY_0, 2);
            else {
                chord(KEY_EQUAL, 2);
                chord(KEY_EQUAL, 2);
            }
            zoom = !zoom;
            break;
        case 13:
            if (x)
                chord(x > 0 ? KEY_RIGHT : KEY_LEFT, 4);
            break;
        case 14:
            chord(KEY_V, 8);
            break;
        case 15:
            chord(KEY_F, 2);
            break;
        case 16:
            chord(KEY_D, 8);
            break;
        case 17:
            chord(KEY_A, 8);
            break;
        case 18:
            chord(KEY_LEFTMETA, 0);
            break;
        case 19:
            chord(KEY_GRAVE, 4);
            break;
        case 20:
            if (x)
                chord(x > 0 ? KEY_PAGEUP : KEY_PAGEDOWN, 8);
            break;
        }
    }
    void consume(const Origin& s, const Frame& f, double t) {
        if (s.route == Route::Off || !valid(f)) {
            lose(s);
            return;
        }
        // Mirroring does not need access to the desktop pointer or keyboard.
        if ((filter && filter(s, f, t)) || !enabled) {
            if (owner == s)
                reset();
            return;
        }
        expire(t);
        int k = f[0];
        if (s != owner) {
            if (owner.route != Route::Off) {
                if (s.id == owner.id) {
                    if (s.route < owner.route)
                        return;
                } else if (k == 8 || drag || !held.empty() || s.route < owner.route)
                    return;
            }
            reset();
            owner = s;
        }
        last = t;
        if (k == 8)
            return;
        if (k == 23) {
            points = touches(f);
            return;
        }
        if (k == 26) {
            if (drag || !held.empty()) {
                text = {};
                return;
            }
            auto message = text.take(f, t);
            if (!message.empty() && !output.insert(message))
                rejected = t;
            return;
        }
        text = {};
        float x = number(f, 1), y = number(f, 5);
        if (k == 22) {
            if (!x || y)
                releaseKeys();
            keyboard = x;
            return;
        }
        if (k == 21 || k == 24 || k == 25) {
            if (!keyboard)
                return;
            int code = int(x);
            auto it = std::find(held.begin(), held.end(), code);
            if (k == 25) {
                if (it != held.end()) {
                    output.press(key(code), false);
                    held.erase(it);
                }
            } else if (it == held.end()) {
                lights[code] = t + .13;
                if (k == 21)
                    chord(key(code), int(y));
                else {
                    held.push_back(code);
                    output.press(key(code), true);
                }
            }
            return;
        }
        if (k == 5 || k == 6 || k == 15)
            releaseDrag();
        switch (k) {
        case 1:
            output.move(x, y);
            break;
        case 2:
            output.wheel(x, y);
            break;
        case 3:
            if (!drag)
                output.button(false, true);
            drag = true;
            break;
        case 4:
            releaseDrag();
            break;
        case 5:
        case 6:
            output.button(k == 6, true);
            output.button(k == 6, false);
            flash = t;
            break;
        case 7:
            releaseDrag();
            releaseKeys();
            points = 0;
            break;
        default:
            gesture(k, x);
        }
    }
};
} // namespace pad
