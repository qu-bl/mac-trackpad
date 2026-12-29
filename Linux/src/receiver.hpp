#pragma once
#include "usb.hpp"
#include "wifi.hpp"
#include "blue.hpp"
#include "desktop.hpp"
#include "mirror.hpp"
#include <sys/file.h>

namespace pad {
struct Device {
    Kind kind;
    bool trusted = false, plugged = false;
};
using Devices = std::map<std::string, Device>;
struct Receiver {
    Store store;
    FD lock;
    Desktop desktop;
    Engine input;
    AndroidMirror mirror;
    Wifi wifi;
    Blue blue;
    std::unique_ptr<Identity> identity;
    std::map<std::string, std::unique_ptr<Link>> links;
    std::map<std::string, double> retry;
    std::set<std::string> blocked;
    Peers pending;
    uint64_t serial = 0;
    bool allowed = true, wireless = false;
    double scanAt = 0, showUntil = 0, radioSince = 0;
    std::string error;
    Receiver(Display* d, const fs::path& dir)
        : store(dir), lock(open((dir / "lock").c_str(), O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600)),
          desktop(d), input(desktop), blue(input) {
        require(lock >= 0 && !flock(lock, LOCK_EX | LOCK_NB),
                "Receiver already running or inaccessible data directory");
        for (auto& item : fs::directory_iterator(dir)) {
            auto name = item.path().filename().string();
            if (name.size() == 69 && name.compare(0, 5, "hold-") == 0)
                blocked.insert(name.substr(5));
        }
        allowed = !fs::exists(dir / "paused");
        input.disconnected = [this](const Origin& s) { mirror.lose(s); };
        input.filter = [this](const Origin& s, const Frame& f, double t) {
            if (!allowed || blocked.count(s.id))
                return true;
            if (f[0] == 8) {
                auto link = links.find(s.id);
                auto peer = store.peers.find(s.id);
                bool android = s.route == Route::Usb
                    ? link != links.end() && !link->second->stop && link->second->origin == s &&
                      link->second->cable.kind == Kind::Android
                    : wireless && peer != store.peers.end() && peer->second.kind == Kind::Android;
                if (android)
                    mirror.observe(s, f, t);
            }
            return !mirror.live.id.empty() && mirror.live.id == s.id;
        };
        if (fs::exists(dir / "wireless"))
            setWireless(true);
    }
    ~Receiver() {
        for (auto& [id, l] : links)
            l->stop = true;
        input.reset();
        wifi.stop(input);
        blue.stop();
    }
    void report(std::string message) {
        error = message;
        showUntil = now() + 5;
    }
    void setControl(bool on) {
        auto path = store.root / "paused";
        if (on) {
            if (unlink(path.c_str()) && errno != ENOENT) {
                report("PairError");
                return;
            }
        } else {
            mirror.clear();
            input.reset();
            if (desktop.wayland)
                desktop.portal.reset();
            if (!g_file_set_contents_full(path.c_str(), "1", 1, G_FILE_SET_CONTENTS_CONSISTENT, 0600,
                                          nullptr))
                report("PairError");
        }
        allowed = on;
        input.enabled = allowed && desktop.ready();
    }
    void setWireless(bool on) {
        auto path = store.root / "wireless";
        try {
            if (on) {
                if (!identity)
                    identity = std::make_unique<Identity>(store.root);
                require(g_file_set_contents_full(path.c_str(), "1", 1, G_FILE_SET_CONTENTS_CONSISTENT, 0600,
                                                 nullptr));
                radioSince = now();
            } else {
                require(!unlink(path.c_str()) || errno == ENOENT);
                blue.stop();
                wifi.stop(input);
                // Never continue an enrollment or send a new trust record after opt-out.
                for (auto& [id, l] : links)
                    if (l->paired) {
                        l->stop = true;
                        input.lose(l->origin);
                    }
                pending.clear();
            }
            wireless = on;
            showUntil = 0;
        } catch (...) {
            report("PairError");
        }
    }
    void toggleMirror(const std::string& id) {
        showUntil = 0;
        if (!allowed || blocked.count(id))
            return;
        auto all = devices();
        auto it = all.find(id);
        if (it == all.end() || it->second.kind != Kind::Android)
            return;
        if (auto failure = mirror.toggle(id, now()))
            report(failure);
        else if (input.owner.id == id)
            input.reset();
    }
    void rescan() {
        retry.clear();
        scanAt = 0;
        showUntil = 0;
    }
    void remove(const std::string& id) {
        if (id.size() != 64 || id.find_first_not_of("0123456789abcdef") != std::string::npos)
            return;
        try {
            require(g_file_set_contents_full((store.root / ("hold-" + id)).c_str(), "", 0,
                                             G_FILE_SET_CONTENTS_CONSISTENT, 0600, nullptr));
            store.forget(id);
        } catch (...) {
            report("PairError");
            return;
        }
        mirror.forget(id);
        blocked.insert(id);
        if (links.count(id))
            links[id]->stop = true;
        pending.erase(id);
        if (input.owner.id == id)
            input.reset();
        wifi.stop(input);
        blue.stop();
        radioSince = now();
    }
    void scan() {
        auto found = discover(store.peers);
        std::map<std::string, int> counts;
        for (auto& c : found)
            ++counts[c.id];
        for (auto i = blocked.begin(); i != blocked.end();)
            if (!counts.count(*i)) {
                unlink((store.root / ("hold-" + *i)).c_str());
                i = blocked.erase(i);
            } else
                ++i;
        for (auto it = retry.begin(); it != retry.end();)
            if (!counts.count(it->first))
                it = retry.erase(it);
            else
                ++it;
        for (auto& c : found) {
            auto& id = c.id;
            if (counts[id] != 1 && links.count(id)) {
                links[id]->stop = true;
                input.lose(links[id]->origin);
                pending.erase(id);
            }
            if (counts[id] != 1 || blocked.count(id) || links.count(id) || retry[id] > now() ||
                links.size() >= 8)
                continue;
            if (std::any_of(links.begin(), links.end(),
                            [&](auto& entry) { return entry.second->cable.port == c.port; }))
                continue;
            try {
                const Peer* peer = nullptr;
                if (wireless) {
                    if (store.peers.count(id))
                        peer = &store.peers.at(id);
                    else {
                        require(store.peers.size() + pending.size() < 32);
                        pending[id] = {id, c.kind, randomBytes(c.apple ? 48 : 32)};
                        peer = &pending.at(id);
                    }
                }
                links[id] = std::make_unique<Link>(c, hello(c.kind, peer, identity.get()), ++serial,
                                                   peer != nullptr);
            } catch (...) {
                pending.erase(id);
                report("PairError");
                retry[id] = now() + 8;
            }
        }
    }
    void tick() {
        auto t = now();
        auto& portal = desktop.portal;
        if (portal.step >= 0 && portal.step < 3 && portal.until < t)
            portal.reset();
        input.enabled = allowed && desktop.ready();
        if (!input.enabled && input.owner.route != Route::Off)
            input.reset();
        input.expire(t);
        if (t >= scanAt) {
            scanAt = t + 1;
            scan();
        }
        for (auto it = links.begin(); it != links.end();) {
            auto& l = *it->second;
            const auto& id = it->first;
            bool done = l.done;
            if (!l.stop && l.drain(input) && pending.count(id)) {
                try {
                    store.save(pending.at(id));
                    radioSince = t;
                } catch (...) {
                    report("PairError");
                }
                pending.erase(id);
            }
            if (!done) {
                ++it;
                continue;
            }
            input.lose(l.origin);
            pending.erase(id);
            if (!l.stop) {
                if (l.error == "permission")
                    report("UsbError");
                else if (l.error != "USB disconnected" && l.error != "open phone")
                    report("Error");
                retry[id] = t + (l.error == "open phone" ? 1 : 5);
            }
            it = links.erase(it);
        }
        if (wireless) {
            wifi.tick(store.peers, identity.get(), input);
            blue.tick(store.peers);
        }
        if (auto failure = mirror.tick(now()))
            report(failure);
    }
    Devices devices() const {
        Devices result;
        for (auto& [id, p] : store.peers)
            result[id] = {p.kind, true, false};
        for (auto& [id, l] : links)
            if (!l->stop && l->received)
                result[id] = {l->cable.kind, store.peers.count(id) != 0, true};
        return result;
    }
    std::string status() const {
        if (now() < showUntil)
            return error;
        if (input.rejected && now() - input.rejected < 4)
            return "TextError";
        if (wireless) {
            for (auto& [id, l] : links)
                if (!l->paired && l->received)
                    return "Replug";
            if (now() - radioSince > 5) {
                bool mobile = false, apple = false;
                for (auto& [id, p] : store.peers)
                    if (p.kind == Kind::Apple)
                        apple = true;
                    else
                        mobile = true;
                if (mobile && wifi.group.empty())
                    return "NoWifi";
                if ((mobile && !blue.advert[0]) || (apple && !blue.advert[1]))
                    return "NoBle";
            }
        }
        return "Settings";
    }
};
} // namespace pad
