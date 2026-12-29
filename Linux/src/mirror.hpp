#pragma once
#include "core.hpp"
#include <gio/gio.h>
#include <cstdio>
#include <filesystem>
#include <map>
#include <memory>
#include <unistd.h>

namespace pad {
// A fresh heartbeat only enables the button. Only toggle() may create a child.
struct AndroidMirror {
    struct Beat {
        Origin source;
        std::string key;
        double deadline;
    };
    std::map<std::string, Beat> ready;
    Origin live;
    double next = 0;
    GSubprocess* child = nullptr;
    std::shared_ptr<int> status;
    AndroidMirror() = default;
    AndroidMirror(const AndroidMirror&) = delete;
    AndroidMirror& operator=(const AndroidMirror&) = delete;
    ~AndroidMirror() { stop(); }

    static std::string decode(const Frame& f) {
        if (f[0] != 8)
            return {};
        auto bits = [&](int i) {
            uint32_t x;
            std::memcpy(&x, &f[i], sizeof x);
            return GUINT32_FROM_LE(x);
        };
        auto x = bits(1), y = bits(5);
        if ((x & 0xff800000u) != 0xc5000000u || (y & 0xff800000u) != 0x45000000u)
            return {};
        char key[13];
        std::snprintf(key, sizeof key, "%012llx", ((x & 0x7fffffULL) << 23) | (y & 0x7fffffu));
        return key;
    }
    void observe(const Origin& s, const Frame& f, double t) {
        auto key = decode(f);
        if (key.empty())
            return;
        auto it = ready.find(s.id);
        if (it != ready.end()) {
            auto& b = it->second;
            if (b.deadline > t && b.source.route > s.route)
                return;
            if (live.id == s.id && (b.deadline <= t || b.source != s || b.key != key))
                stop();
        }
        ready[s.id] = {s, key, t + 1.9};
    }
    bool available(const std::string& id, double t) const {
        auto it = ready.find(id);
        return it != ready.end() && t < it->second.deadline;
    }
    void lose(const Origin& s) {
        auto it = ready.find(s.id);
        if (it != ready.end() && it->second.source == s)
            forget(s.id);
    }
    void forget(const std::string& id) {
        ready.erase(id);
        if (live.id == id)
            stop();
    }
    void clear() {
        ready.clear();
        stop();
    }
    void stop() {
        // EOF lets the guard shut down its own scrcpy process group and notify the phone.
        if (child) {
            g_output_stream_close(g_subprocess_get_stdin_pipe(child), nullptr, nullptr);
            g_clear_object(&child);
        }
        status.reset();
        live = {};
    }
    bool send(const std::string& s) {
        return g_output_stream_write_all(g_subprocess_get_stdin_pipe(child), s.data(), s.size(),
                                         nullptr, nullptr, nullptr);
    }
    static std::string tool(const char* name) {
        auto local = std::filesystem::path(g_get_home_dir()) / ".local/share/minimal-trackpad/scrcpy-5.2" / name;
        if (!access(local.c_str(), X_OK))
            return local.string();
        auto p = g_find_program_in_path(name);
        std::string result = p && g_path_is_absolute(p) ? p : "";
        g_free(p);
        return result;
    }
    const char* toggle(const std::string& id, double t) {
        if (child && live.id == id) {
            stop();
            return nullptr;
        }
        if (child || !available(id, t))
            return "MirrorReady";
        auto adb = tool("adb"), player = tool("scrcpy");
        std::error_code ec;
        auto exe = std::filesystem::read_symlink("/proc/self/exe", ec);
        if (ec || adb.empty() || player.empty())
            return "MirrorTools";
        auto helper = exe.parent_path() / "mirror-guard";
        if (access(helper.c_str(), X_OK))
            helper = "/usr/lib/minimal-trackpad/mirror-guard";
        auto flags = GSubprocessFlags(G_SUBPROCESS_FLAGS_STDIN_PIPE | G_SUBPROCESS_FLAGS_STDOUT_SILENCE |
                                      G_SUBPROCESS_FLAGS_STDERR_SILENCE);
        child = g_subprocess_new(flags, nullptr, helper.c_str(), adb.c_str(), player.c_str(), nullptr);
        if (!child)
            return "MirrorTools";
        // GLib dispatches completion on the main loop, possibly after a new session or shutdown.
        status = std::make_shared<int>(-1);
        g_subprocess_wait_async(child, nullptr, [](GObject* source, GAsyncResult* result, gpointer data) {
            std::unique_ptr<std::shared_ptr<int>> completed(static_cast<std::shared_ptr<int>*>(data));
            auto p = G_SUBPROCESS(source);
            **completed = g_subprocess_wait_finish(p, result, nullptr) && g_subprocess_get_if_exited(p)
                              ? g_subprocess_get_exit_status(p) : 24;
        }, new std::shared_ptr<int>(status));
        auto& b = ready.at(id);
        live = b.source;
        next = t + .4;
        if (!send(b.key + "\n")) {
            stop();
            return "MirrorError";
        }
        return nullptr;
    }
    const char* tick(double t) {
        for (auto it = ready.begin(); it != ready.end();) {
            if (it->second.deadline > t) {
                ++it;
                continue;
            }
            if (it->first == live.id)
                stop();
            it = ready.erase(it);
        }
        if (!child)
            return nullptr;
        if (*status != -1) {
            int code = *status;
            stop();
            switch (code) {
            case 0: case 25: return nullptr;
            case 20: return "MirrorTools";
            case 21: case 22: return "MirrorAuth";
            case 23: return "MirrorReady";
            default: return "MirrorError";
            }
        }
        if (t >= next) {
            next = t + .4;
            if (!send(".")) {
                stop();
                return "MirrorError";
            }
        }
        return nullptr;
    }
};
} // namespace pad
