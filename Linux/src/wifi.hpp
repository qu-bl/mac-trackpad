#pragma once
#include "security.hpp"
#include <gio/gio.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
#include <optional>
#include <poll.h>
namespace pad {
// Single certificate, individual USB-issued credentials. No listener until paired.
struct Wifi {
    struct Session {
        FD socket;
        std::unique_ptr<SSL, decltype(&SSL_free)> ssl;
        Origin source;
        bool established = false, accepted = false;
        Bytes auth = Bytes(32);
        size_t used = 0;
        double last = now();
        Framer frames;
        Session(int fd, SSL_CTX* ctx, uint64_t no)
            : socket(fd), ssl(SSL_new(ctx), SSL_free), source{"", Route::Wifi, no} {
            require(ssl && SSL_set_fd(ssl.get(), fd) == 1);
            SSL_set_accept_state(ssl.get());
            int one = 1;
            setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
        }
        bool ready(int n) {
            if (n > 0)
                return true;
            int e = SSL_get_error(ssl.get(), n);
            require(e == SSL_ERROR_WANT_READ || e == SSL_ERROR_WANT_WRITE, "TLS disconnected");
            return false;
        }
        void tick(const Peers& peers, Engine& input) {
            require(now() - last < 3, "TLS timeout");
            if (!established) {
                if (!ready(SSL_accept(ssl.get())))
                    return;
                established = true;
            }
            if (used < 32) {
                int n = SSL_read(ssl.get(), auth.data() + used, int(32 - used));
                if (!ready(n))
                    return;
                used += n;
                if (used < 32)
                    return;
                for (auto& [id, p] : peers)
                    if (p.kind != Kind::Apple && equal(p.token, auth))
                        source.id = id;
                require(!source.id.empty(), "USB pairing required");
            }
            require(peers.count(source.id) && equal(peers.at(source.id).token, auth), "Pairing revoked");
            if (!accepted) {
                int n = SSL_write(ssl.get(), "OK", 2);
                if (!ready(n))
                    return;
                require(n == 2);
                accepted = true;
            }
            uint8_t buf[2304];
            for (int i = 0; i < 4; i++) {
                int n = SSL_read(ssl.get(), buf, sizeof buf);
                if (!ready(n))
                    return;
                frames.feed(buf, n, [&](Frame frame) {
                    last = now();
                    input.consume(source, frame, last);
                });
            }
        }
    };
    std::optional<FD> server;
    std::vector<std::unique_ptr<Session>> sessions;
    uint16_t port = 0;
    uint64_t serial = 0;
    GDBusConnection* bus = nullptr;
    std::string group;
    double retry = 0;
    guint watch = 0;
    ~Wifi() {
        if (watch)
            g_bus_unwatch_name(watch);
        unpublish();
        if (bus)
            g_object_unref(bus);
    }
    void unpublish() {
        if (!group.empty())
            g_dbus_connection_call(bus, "org.freedesktop.Avahi", group.c_str(),
                                   "org.freedesktop.Avahi.EntryGroup", "Free", nullptr, nullptr,
                                   G_DBUS_CALL_FLAGS_NONE, 1500, nullptr, nullptr, nullptr);
        group.clear();
    }
    void publish(const Identity& identity) {
        if (!bus)
            bus = g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, nullptr);
        if (!bus)
            return;
        if (!watch)
            watch = g_bus_watch_name_on_connection(
                bus, "org.freedesktop.Avahi", G_BUS_NAME_WATCHER_FLAGS_NONE, nullptr,
                [](GDBusConnection*, const gchar*, gpointer opaque) {
                    auto& self = *static_cast<Wifi*>(opaque);
                    self.group.clear();
                    self.retry = now() + 5;
                },
                this, nullptr);
        auto call = [&](const char* method, GVariant* args) {
            return g_dbus_connection_call_sync(
                bus, "org.freedesktop.Avahi", group.empty() ? "/" : group.c_str(),
                group.empty() ? "org.freedesktop.Avahi.Server" : "org.freedesktop.Avahi.EntryGroup", method,
                args, nullptr, G_DBUS_CALL_FLAGS_NONE, 1500, nullptr, nullptr);
        };
        GVariant* reply = call("EntryGroupNew", nullptr);
        if (!reply)
            return;
        const char* path;
        g_variant_get(reply, "(&o)", &path);
        group = path;
        g_variant_unref(reply);
        GVariantBuilder txt;
        g_variant_builder_init(&txt, G_VARIANT_TYPE("aay"));
        auto append = [&](std::string s) {
            g_variant_builder_add_value(
                &txt, g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, s.data(), s.size(), 1));
        };
        append("v=3");
        append("host=bolinpad.local");
        for (size_t i = 0; i < identity.base64.size(); i += 190)
            append("c" + std::to_string(i / 190) + "=" + identity.base64.substr(i, 190));
        auto name = "极简触控板 · Linux " + deviceID(identity.base64).substr(0, 6);
        reply =
            call("AddService", g_variant_new("(iiussssq@aay)", -1, -1, 0u, name.c_str(), "_bolinpad._tcp",
                                             "", "", port, g_variant_builder_end(&txt)));
        if (!reply) {
            unpublish();
            return;
        }
        g_variant_unref(reply);
        reply = call("Commit", nullptr);
        if (!reply) {
            unpublish();
            return;
        }
        g_variant_unref(reply);
    }
    void start() {
        FD fd(socket(AF_INET6, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0));
        int zero = 0;
        require(fd >= 0);
        setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &zero, sizeof zero);
        sockaddr_in6 addr{};
        addr.sin6_family = AF_INET6;
        require(bind(fd, reinterpret_cast<sockaddr*>(&addr), sizeof addr) == 0 && listen(fd, 8) == 0);
        socklen_t size = sizeof addr;
        require(getsockname(fd, reinterpret_cast<sockaddr*>(&addr), &size) == 0);
        port = ntohs(addr.sin6_port);
        server.emplace(std::move(fd));
    }
    void stop(Engine& e) {
        for (auto& p : sessions)
            e.lose(p->source);
        sessions.clear();
        server.reset();
        unpublish();
        retry = 0;
    }
    void tick(const Peers& peers, Identity* identity, Engine& e) {
        if (!identity || std::none_of(peers.begin(), peers.end(),
                                      [](auto& m) { return m.second.kind != Kind::Apple; })) {
            if (server)
                stop(e);
            return;
        }
        if (!server || group.empty()) {
            if (now() >= retry) {
                retry = now() + 15;
                try {
                    if (!server)
                        start();
                    publish(*identity);
                } catch (...) {
                    return;
                }
            }
        }
        if (!server)
            return;
        for (int i = 0; i < 4 && sessions.size() < 10; i++) {
            int fd = accept4(*server, nullptr, nullptr, SOCK_NONBLOCK | SOCK_CLOEXEC);
            if (fd < 0)
                break;
            try {
                sessions.push_back(std::make_unique<Session>(fd, identity->ctx.get(), ++serial));
            } catch (...) {
            }
        }
        for (auto it = sessions.begin(); it != sessions.end();) {
            try {
                (*it)->tick(peers, e);
                ++it;
            } catch (...) {
                e.lose((*it)->source);
                it = sessions.erase(it);
            }
        }
    }
};
} // namespace pad
