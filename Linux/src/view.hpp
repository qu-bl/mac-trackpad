#pragma once
#include "rive.hpp"
#include "receiver.hpp"

namespace pad {
struct Action {
    std::string id;
    int x, y, w, h;
    bool inside(int a, int b) const { return a >= x && b >= y && a < x + w && b < y + h; }
};
struct View : ui::Panel {
    Receiver& host;
    enum Page { Main, List, Ask } page = Main;
    bool running = true;
    int offset = 0;
    double confirmedUntil = 0;
    std::string over, pressed, removing;
    std::vector<Action> items;
    explicit View(Receiver& h) : host(h) {}
    std::string pick(int x, int y) const {
        for (auto& a : items)
            if (a.inside(x, y))
                return a.id;
        return {};
    }
    void click(const std::string& id) {
        if (id == "Exit") {
            running = false;
            return;
        }
        if (id == "Devices") {
            page = List;
            offset = 0;
        }
        if (id == "Home" || id == "Cancel")
            page = Main;
        if (id == "Control")
            host.setControl(!host.allowed);
        if (id == "Access" && host.desktop.wayland)
            host.desktop.portal.prompt();
        if (id == "Trust") {
            if (host.wireless)
                host.setWireless(false);
            else
                page = Ask;
        }
        if (id == "Enable") {
            host.setWireless(true);
            page = Main;
        }
        if (id == "Next")
            offset += 5;
        if (id == "Prev")
            offset = std::max(0, offset - 5);
        if (id == "Download")
            g_app_info_launch_default_for_uri_async(
                "https://github.com/qu-bl/mac-trackpad#%E7%9B%B4%E6%8E%A5%E5%AE%89%E8%A3%85", nullptr,
                nullptr, nullptr, nullptr);
        if (id == "Rescan")
            host.rescan();
        if (id.size() == 71 && id.compare(0, 7, "Mirror:") == 0)
            host.toggleMirror(id.substr(7));
        if (id.size() == 64) {
            if (removing == id && now() < confirmedUntil)
                host.remove(id);
            else {
                removing = id;
                confirmedUntil = now() + 4;
                return;
            }
        }
        removing.clear();
        over.clear();
    }
    void button(const std::string& label, int x, int y, const std::string& bg = "Btn",
                std::string id = {}) {
        if (id.empty())
            id = label;
        items.push_back({id, x, y, 104, 36});
        bool hot = over == id;
        put(hot && bg == "Btn" ? "Hover" : bg, x, y, 0, 0, pressed == id ? .73 : 1);
        center(label, x + 52, y + 17 + (pressed == id));
    }
    void toggle(const char* name, const char* hint, bool yes, int y) {
        items.push_back({name, 22, y, 496, 58});
        if (over == name)
            put("Lit", 22, y + 2);
        put(name, 37, y + 7);
        put(hint, 37, y + 33);
        put(yes ? "On" : "Off", 448, y + 14);
    }
    void keyboard() {
        auto& e = host.input;
        int y = 156;
        for (auto& row : rows) {
            double units = 0;
            for (auto k : row)
                units += k.width;
            double x = 40;
            for (auto k : row) {
                double w = 464 * k.width / units;
                bool down = e.lights[k.mac] > now() ||
                            std::find(e.held.begin(), e.held.end(), k.mac) != e.held.end();
                put(down ? "Press" : "Key", x, y, w - 4, 30);
                center("K" + std::to_string(k.mac), x + (w - 4) * .5, y + (down ? 16 : 14));
                x += w;
            }
            y += 36;
        }
    }
    void mainPage() {
        auto& e = host.input;
        auto mode = e.owner.route;
        bool active = mode != Route::Off && e.enabled;
        put("Stage", 22, 92);
        if (active)
            put("Signal", 35, 99);
        else
            put(host.allowed ? "Idle" : "Gone", 50, 115);
        auto label = !host.allowed              ? "Paused"
                     : mode == Route::Usb       ? "Usb"
                     : mode == Route::Bluetooth ? "Ble"
                     : mode == Route::Wifi      ? "Wifi"
                                                : "Waiting";
        put(label, 76, 111);
        center(e.keyboard ? "Keyboard" : "Board", 463, 120);
        if (e.keyboard)
            keyboard();
        else {
            put("Pad", 81, 152);
            auto p = e.points;
            int n = p & 7;
            p >>= 3;
            for (int i = 0; i < n; ++i) {
                double x = 94 + 352 * (p & 63) / 63., y = 165 + 190 * ((p >> 6) & 63) / 63.;
                center("Touch", x, y);
                p >>= 12;
            }
            if (!n && (e.drag || now() - e.flash < .15))
                center("Touch", 270, 260);
        }
        bool need = host.allowed && !host.desktop.ready();
        auto hint = need ? (host.desktop.wayland ? "Wayland" : "XTestError") : host.status();
        put(hint, 37, 424);
        if (need && host.desktop.wayland)
            button(host.desktop.portal.step < 0 ? "Access" : "Pending", 414, 412, "Primary");
        toggle("Control", !host.allowed ? "Offline" : active ? "Ready" : "Basic", host.allowed, 466);
        toggle("Trust", host.wireless ? "Radio" : "Info", host.wireless, 541);
    }
    void devicePage() {
        put("Sheet", 22, 88);
        put("DTitle", 36, 107);
        put("DNote", 36, 140);
        auto all = host.devices();
        if (all.empty()) {
            center("Empty", 270, 292);
            center("Empty2", 270, 324);
        }
        if (offset >= int(all.size()))
            offset = std::max(0, ((int(all.size()) - 1) / 5) * 5);
        int i = 0, y = 185;
        for (auto& [id, d] : all) {
            if (i++ < offset)
                continue;
            if (i > offset + 5)
                break;
            bool watching = host.mirror.live.id == id;
            bool canMirror = d.kind == Kind::Android && host.allowed &&
                             (watching || (host.mirror.live.id.empty() && host.mirror.available(id, now())));
            auto active = watching || host.input.owner.id == id;
            bool confirm = removing == id && now() < confirmedUntil;
            put(confirm ? "Warning" : "Lit", 22, y);
            put(active ? "Live" : d.plugged ? "Idle" : "Gone", 38, y + 21);
            put(d.kind == Kind::Apple     ? "Apple"
                : d.kind == Kind::Harmony ? "Harmony"
                                          : "Android",
                65, y + 7);
            for (int j = 0; j < 8; ++j)
                put("digit" + id.substr(j, 1), 65 + j * 9, y + 31);
            center(active ? "Active" : d.trusted ? "Paired" : "Temp", canMirror ? 219 : 306, y + 26);
            if (canMirror)
                button(watching ? "EndMirror" : "Mirror", 281, y + 9, "Btn", "Mirror:" + id);
            button(confirm ? "Confirm" : "Remove", 398, y + 9, confirm ? "Danger" : "Btn", id);
            y += 65;
        }
        if (offset)
            button("Prev", 22, 485);
        if (offset + 5 < int(all.size()))
            button("Next", 136, 485);
        button("Download", 300, 485);
        button("Rescan", 414, 485);
        auto hint = host.status();
        if (hint == "PairError" || hint.rfind("Mirror", 0) == 0)
            put(hint, 38, 555);
    }
    void render(cairo_t* canvas, float dt) {
        cr = canvas;
        items.clear();
        animate(dt);
        put("Base", 0, 0);
        put("Mark", 22, 21);
        put("Title", 76, 19);
        put("Sub", 76, 49);
        button(page == Main ? "Devices" : "Home", 414, 22);
        if (page == Main)
            mainPage();
        else if (page == List)
            devicePage();
        else {
            put("Sheet", 22, 88);
            put("Ask", 40, 145);
            for (int i = 1; i <= 4; i++)
                put("Ask" + std::to_string(i), 40, 187 + i * 32);
            button("Cancel", 290, 380);
            button("Enable", 405, 380, "Primary");
        }
        put("QuitHint", 37, 611);
        button("Exit", 414, 598);
        cr = nullptr;
    }
};
} // namespace pad
