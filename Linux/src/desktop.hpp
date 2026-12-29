#pragma once
#include "core.hpp"
#include <gio/gio.h>
#include <atspi/atspi.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/extensions/XTest.h>
#include <cstdlib>
#include <memory>

namespace pad {
template <class T> auto ref(T* p) {
    return std::unique_ptr<T, decltype(&g_object_unref)>(p, g_object_unref);
}
inline bool state(AtspiAccessible* o, AtspiStateType s) {
    auto states = ref(atspi_accessible_get_state_set(o));
    return states && atspi_state_set_contains(states.get(), s);
}
// Insert in the focused editable only. Do not change clipboard or replace selections.
inline bool dictate(const std::string& s) {
    if (atspi_init() > 1)
        return false;
    atspi_set_timeout(300, 600);
    auto root = ref(atspi_get_desktop(0));
    if (!root)
        return false;
    int remaining = 2048;
    const auto deadline = now() + 1.5;
    std::function<int(AtspiAccessible*, int)> visit = [&](AtspiAccessible* a, int depth) {
        if (now() >= deadline)
            return -1;
        if (!a || --remaining <= 0 || depth > 48)
            return 0;
        if (depth == 2 && !state(a, ATSPI_STATE_ACTIVE))
            return 0;
        if (depth >= 2 && state(a, ATSPI_STATE_FOCUSED) && state(a, ATSPI_STATE_EDITABLE)) {
            if (atspi_accessible_get_role(a, nullptr) == ATSPI_ROLE_PASSWORD_TEXT)
                return -1;
            auto edit = ref(atspi_accessible_get_editable_text_iface(a));
            auto text = ref(atspi_accessible_get_text_iface(a));
            if (!edit || !text || atspi_text_get_n_selections(text.get(), nullptr) != 0)
                return -1;
            int pos = atspi_text_get_caret_offset(text.get(), nullptr);
            if (pos < 0 || !state(a, ATSPI_STATE_FOCUSED))
                return -1;
            if (!atspi_editable_text_insert_text(edit.get(), pos, s.c_str(), s.size(), nullptr))
                return -1;
            atspi_text_set_caret_offset(text.get(), pos + g_utf8_strlen(s.c_str(), s.size()), nullptr);
            return 1;
        }
        int n = atspi_accessible_get_child_count(a, nullptr);
        for (int i = 0; i < n && remaining > 0; i++) {
            auto child = ref(atspi_accessible_get_child_at_index(a, i, nullptr));
            int result = visit(child.get(), depth + 1);
            if (result)
                return result;
        }
        return 0;
    };
    return visit(root.get(), 0) == 1;
}
constexpr auto portalName = "org.freedesktop.portal.Desktop";
constexpr auto portalPath = "/org/freedesktop/portal/desktop";
constexpr auto remote = "org.freedesktop.portal.RemoteDesktop";
struct Portal {
    GDBusConnection* bus = nullptr;
    std::string handle, request;
    guint response = 0, closed = 0;
    double until = 0;
    int step = -1;
    bool granted = false;
    void reset(bool close = true) {
        if (!bus)
            return;
        if (response)
            g_dbus_connection_signal_unsubscribe(bus, response);
        if (closed)
            g_dbus_connection_signal_unsubscribe(bus, closed);
        if (close && !handle.empty())
            g_dbus_connection_call(bus, portalName, handle.c_str(), "org.freedesktop.portal.Session",
                                   "Close", nullptr, nullptr, G_DBUS_CALL_FLAGS_NONE, 2000, nullptr,
                                   nullptr, nullptr);
        closed = response = 0;
        step = -1;
        granted = false;
        handle.clear();
        request.clear();
    }
    ~Portal() {
        reset();
        if (bus)
            g_object_unref(bus);
    }
    void prompt() {
        if (!bus)
            bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
        if (!bus)
            return;
        reset();
        closed = g_dbus_connection_signal_subscribe(
            bus, portalName, "org.freedesktop.portal.Session", "Closed", nullptr, nullptr,
            G_DBUS_SIGNAL_FLAGS_NONE,
            [](auto*, auto*, const char* path, auto*, auto*, auto*, void* data) {
                auto& p = *static_cast<Portal*>(data);
                if (p.handle == path)
                    p.reset(false);
            },
            this, nullptr);
        response = g_dbus_connection_signal_subscribe(
            bus, portalName, "org.freedesktop.portal.Request", "Response", nullptr, nullptr,
            G_DBUS_SIGNAL_FLAGS_NONE,
            [](auto*, auto*, const char* path, auto*, auto*, GVariant* params, void* data) {
                auto& p = *static_cast<Portal*>(data);
                if (p.request != path)
                    return;
                guint code = 1;
                GVariant* dict = nullptr;
                g_variant_get(params, "(u@a{sv})", &code, &dict);
                const char* session = nullptr;
                guint devices = 0;
                if (code)
                    p.reset();
                else if (p.step == 0) {
                    if ((g_variant_lookup(dict, "session_handle", "&s", &session) ||
                         g_variant_lookup(dict, "session_handle", "&o", &session)) &&
                        g_variant_is_object_path(session)) {
                        p.handle = session;
                        p.ask(1);
                    } else
                        p.reset();
                } else if (p.step == 1)
                    p.ask(2);
                else if (p.step == 2) {
                    g_variant_lookup(dict, "devices", "u", &devices);
                    if ((devices & 3) == 3) {
                        p.step = 3;
                        p.granted = true;
                        p.request.clear();
                    } else
                        p.reset();
                }
                g_variant_unref(dict);
            },
            this, nullptr);
        ask(0);
    }
    void ask(int stage) {
        step = stage;
        until = now() + 120;
        std::string token = "pad" + std::to_string(g_random_int());
        GVariantBuilder b;
        g_variant_builder_init(&b, G_VARIANT_TYPE_VARDICT);
        g_variant_builder_add(&b, "{sv}", "handle_token", g_variant_new_string(token.c_str()));
        if (!stage)
            g_variant_builder_add(&b, "{sv}", "session_handle_token", g_variant_new_string(token.c_str()));
        if (stage == 1)
            g_variant_builder_add(&b, "{sv}", "types", g_variant_new_uint32(3));
        GVariant* args = !stage       ? g_variant_new("(a{sv})", &b)
                         : stage == 1 ? g_variant_new("(oa{sv})", handle.c_str(), &b)
                                      : g_variant_new("(osa{sv})", handle.c_str(), "", &b);
        GVariant* r = g_dbus_connection_call_sync(bus, portalName, portalPath, remote,
                                                  !stage       ? "CreateSession"
                                                  : stage == 1 ? "SelectDevices"
                                                               : "Start",
                                                  args, G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, 3500,
                                                  nullptr, nullptr);
        if (!r) {
            reset();
            return;
        }
        const char* path = nullptr;
        g_variant_get(r, "(&o)", &path);
        request = path;
        g_variant_unref(r);
    }
    void notify(const char* name, GVariant* args) {
        if (!granted) {
            g_variant_unref(g_variant_ref_sink(args));
            return;
        }
        g_dbus_connection_call(bus, portalName, portalPath, remote, name, args, nullptr,
                               G_DBUS_CALL_FLAGS_NONE, 2000, nullptr, nullptr, nullptr);
    }
};
struct Desktop : Output {
    Display* d;
    Portal portal;
    bool wayland = std::getenv("WAYLAND_DISPLAY") != nullptr ||
                   g_strcmp0(std::getenv("XDG_SESSION_TYPE"), "wayland") == 0;
    bool xtest = false;
    double dx = 0, dy = 0, sx = 0, sy = 0;
    explicit Desktop(Display* display) : d(display) {
        int a, b, c, e;
        xtest = d && XTestQueryExtension(d, &a, &b, &c, &e);
    }
    bool ready() const { return wayland ? portal.granted : xtest; }
    void clear() override {
        dx = dy = sx = sy = 0;
        if (d)
            XFlush(d);
    }
    void move(double x, double y) override {
        if (!ready())
            return;
        if (wayland)
            portal.notify("NotifyPointerMotion",
                          g_variant_new("(oa{sv}dd)", portal.handle.c_str(), nullptr, x, y));
        else if (xtest) {
            dx += x;
            dy += y;
            if (int(dx) || int(dy))
                XTestFakeRelativeMotionEvent(d, int(dx), int(dy), 0);
            dx -= int(dx);
            dy -= int(dy);
        }
    }
    void wheel(double x, double y) override {
        if (!ready())
            return;
        if (wayland)
            portal.notify("NotifyPointerAxis",
                          g_variant_new("(oa{sv}dd)", portal.handle.c_str(), nullptr, -x, -y));
        else if (xtest) {
            auto step = [&](double& accum, int pos, int neg) {
                int count = std::clamp(int(accum / 40), -32, 32);
                accum = std::fmod(accum, 40);
                for (int i = 0; i < std::abs(count); i++) {
                    int k = count > 0 ? pos : neg;
                    XTestFakeButtonEvent(d, k, True, 0);
                    XTestFakeButtonEvent(d, k, False, 0);
                }
            };
            sx += x;
            sy += y;
            step(sx, 6, 7);
            step(sy, 4, 5);
        }
    }
    void button(bool right, bool down) override {
        if (!ready())
            return;
        if (wayland)
            portal.notify("NotifyPointerButton", g_variant_new("(oa{sv}iu)", portal.handle.c_str(), nullptr,
                                                               right ? BTN_RIGHT : BTN_LEFT, guint(down)));
        else if (xtest)
            XTestFakeButtonEvent(d, right ? 3 : 1, down, 0);
    }
    void press(int k, bool down) override {
        if (!ready())
            return;
        if (wayland)
            portal.notify("NotifyKeyboardKeycode",
                          g_variant_new("(oa{sv}iu)", portal.handle.c_str(), nullptr, k, guint(down)));
        else if (xtest)
            XTestFakeKeyEvent(d, k + 8, down, 0);
    }
    // A blind Ctrl-R reloads pages. Limit rotation to matching viewer shortcuts.
    Rotation rotation() override {
        if (!d)
            return Rotation::Ignore;
        Window w = None;
        int revert;
        XGetInputFocus(d, &w, &revert);
        if (w == None || w == PointerRoot)
            return Rotation::Ignore;
        XClassHint hint{};
        if (!XGetClassHint(d, w, &hint))
            return Rotation::Ignore;
        auto name = g_ascii_strdown(hint.res_class ? hint.res_class : "", -1);
        std::string app(name);
        g_free(name);
        if (hint.res_name)
            XFree(hint.res_name);
        if (hint.res_class)
            XFree(hint.res_class);
        if (app == "evince" || app == "org.gnome.evince")
            return Rotation::Document;
        if (app == "eog" || app == "org.gnome.eog")
            return Rotation::Image;
        return Rotation::Ignore;
    }
    bool insert(const std::string& s) override { return ready() && dictate(s); }
};
} // namespace pad
