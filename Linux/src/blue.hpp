#pragma once
#include "radio.hpp"
#include <gio/gio.h>
namespace pad {
struct Blue {
    static constexpr const char* root = "/io/bolin/pad";
    static constexpr const char* svc = "org.bluez.GattService1";
    static constexpr const char* chr = "org.bluez.GattCharacteristic1";
    static constexpr const char* adv = "org.bluez.LEAdvertisement1";
    static constexpr const char* manager = "org.freedesktop.DBus.ObjectManager";
    static constexpr const char* objects[] = {
        "/io/bolin/pad/mobile", "/io/bolin/pad/mobile/android", "/io/bolin/pad/mobile/harmony",
        "/io/bolin/pad/apple",  "/io/bolin/pad/apple/input",    "/io/bolin/advertA",
        "/io/bolin/advertB"};
    static constexpr const char* uuid[] = {
        "533dca70-f64b-4e22-9b69-0e2f7cb91c30", "533dca71-f64b-4e22-9b69-0e2f7cb91c30",
        "533dca72-f64b-4e22-9b69-0e2f7cb91c30", "8163c3d1-158b-455d-85af-f0b0305e37ee",
        "39ff7d74-2096-4543-bf6c-e0bf4a039a2a"};
    static constexpr const char* xml = R"XML(<node>
    <interface name="org.freedesktop.DBus.ObjectManager"><method name="GetManagedObjects">
      <arg direction="out" type="a{oa{sa{sv}}}"/></method></interface>
    <interface name="org.bluez.GattService1">
      <property name="UUID" type="s" access="read"/><property name="Primary" type="b" access="read"/></interface>
    <interface name="org.bluez.GattCharacteristic1">
      <method name="ReadValue"><arg direction="in" type="a{sv}"/><arg direction="out" type="ay"/></method>
      <method name="WriteValue"><arg direction="in" type="ay"/><arg direction="in" type="a{sv}"/></method>
      <method name="StartNotify"/><method name="StopNotify"/>
      <property name="UUID" type="s" access="read"/><property name="Service" type="o" access="read"/>
      <property name="Flags" type="as" access="read"/><property name="Value" type="ay" access="read"/>
      <property name="Notifying" type="b" access="read"/></interface>
    <interface name="org.bluez.LEAdvertisement1"><method name="Release"/>
      <property name="Type" type="s" access="read"/><property name="ServiceUUIDs" type="as" access="read"/></interface>
    </node>)XML";
    struct Client {
        MobileRadio radio;
        Origin source;
    };
    std::map<std::string, Client> clients;
    std::map<std::string, unsigned> cursor;
    std::unique_ptr<AppleRadio> apple;
    Origin ios;
    std::string central, adapter, daemon;
    GDBusConnection* bus = nullptr;
    GDBusNodeInfo* desc = nullptr;
    std::vector<guint> registrations;
    guint daemonWatch = 0;
    uint64_t serial = 0;
    bool subscribed = false, registered = false, advert[2] = {};
    double retry = 0;
    Peers peers;
    Engine& engine;
    struct Lifetime {
        Blue* self;
    };
    std::shared_ptr<Lifetime> life;
    explicit Blue(Engine& e) : engine(e) {}
    ~Blue() { stop(); }
    static int index(const char* path) {
        for (int i = 0; i < 7; i++)
            if (!strcmp(path, objects[i]))
                return i;
        return -1;
    }
    static const char* iface(int i) {
        return i < 0 ? manager : i >= 5 ? adv : (i == 0 || i == 3) ? svc : chr;
    }
    static GVariant* raw(const Bytes& b) {
        return g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, b.data(), b.size(), 1);
    }
    static GVariant* property(GDBusConnection*, const gchar*, const gchar* path, const gchar*,
                              const gchar* prop, GError**, gpointer opaque) {
        int i = index(path);
        auto& self = *static_cast<Blue*>(opaque);
        if (!strcmp(prop, "UUID"))
            return g_variant_new_string(uuid[i]);
        if (!strcmp(prop, "Primary"))
            return g_variant_new_boolean(true);
        if (!strcmp(prop, "Type"))
            return g_variant_new_string("peripheral");
        if (!strcmp(prop, "Service"))
            return g_variant_new_object_path(objects[i == 4 ? 3 : 0]);
        if (!strcmp(prop, "ServiceUUIDs"))
            return g_variant_new_strv(uuid + (i == 5 ? 0 : 3), 1);
        if (!strcmp(prop, "Value"))
            return raw({});
        if (!strcmp(prop, "Notifying"))
            return g_variant_new_boolean(i == 4 && self.subscribed);
        const char* caps[] = {"read", "write"};
        const char* stream[] = {"notify", "write-without-response"};
        return g_variant_new_strv(i == 4 ? stream : caps, 2);
    }
    GVariant* managed() {
        GVariantBuilder all;
        g_variant_builder_init(&all, G_VARIANT_TYPE("a{oa{sa{sv}}}"));
        for (int i = 0; i < 5; i++) {
            auto* info = g_dbus_node_info_lookup_interface(desc, iface(i));
            GVariantBuilder properties, object;
            g_variant_builder_init(&object, G_VARIANT_TYPE("a{sa{sv}}"));
            g_variant_builder_init(&properties, G_VARIANT_TYPE_VARDICT);
            for (auto** p = info->properties; *p; p++)
                g_variant_builder_add(
                    &properties, "{sv}", (*p)->name,
                    property(bus, nullptr, objects[i], iface(i), (*p)->name, nullptr, this));
            g_variant_builder_add(&object, "{sa{sv}}", iface(i), &properties);
            g_variant_builder_add(&all, "{oa{sa{sv}}}", objects[i], &object);
        }
        return g_variant_new("(a{oa{sa{sv}}})", &all);
    }
    void notify(const Bytes& b) {
        for (size_t i = 0; i < b.size(); i += 19) {
            auto part = Bytes{uint8_t((i == 0 ? 1 : 0) | (i + 19 >= b.size() ? 2 : 0))} + sub(b, i, 19);
            GVariantBuilder data;
            g_variant_builder_init(&data, G_VARIANT_TYPE_VARDICT);
            g_variant_builder_add(&data, "{sv}", "Value", raw(part));
            g_dbus_connection_emit_signal(bus, nullptr, objects[4], "org.freedesktop.DBus.Properties",
                                          "PropertiesChanged",
                                          g_variant_new("(sa{sv}as)", chr, &data, nullptr), nullptr);
        }
    }
    void dropApple() {
        if (apple)
            engine.lose(ios);
        apple.reset();
        central.clear();
    }
    void fromApple(const std::string& device, const Bytes& packet) {
        require(subscribed);
        if (!apple) {
            apple = std::make_unique<AppleRadio>();
            central = device;
            apple->until = now() + 4;
        }
        require(central == device && now() < apple->until);
        auto& a = *apple;
        auto msg = a.fragment(packet);
        if (msg.empty())
            return;
        if (a.tx.empty() && ((msg == Bytes{0xb1} && !a.index) || (msg == Bytes{0xb2} && a.index))) {
            size_t i = 0;
            for (auto& [id, p] : peers)
                if (p.kind == Kind::Apple && i++ == a.index) {
                    a.index++;
                    ios = {p.id, Route::Bluetooth, ++serial};
                    notify(a.challenge(p));
                    return;
                }
            throw std::runtime_error("Unpaired");
        }
        if (a.tx.empty()) {
            notify(a.accept(msg));
            return;
        }
        auto f = a.open(msg);
        a.until = now() + 4;
        engine.consume(ios, f, now());
    }
    Bytes fromMobile(const std::string& client, int i, bool read, int offset, const Bytes& value) {
        if (read) {
            auto it = clients.find(client);
            require(it != clients.end() && it->second.radio.until > now());
            return sub(it->second.radio.proof, offset);
        }
        require(offset == 0 && !value.empty());
        if (value.front() == 1) {
            require(clients.count(client) || clients.size() < 8);
            std::vector<Peer> keys;
            for (auto& [id, p] : peers)
                if (int(p.kind) == i)
                    keys.push_back(p);
            require(!keys.empty());
            if (cursor.size() >= 32)
                cursor.clear();
            auto& which = cursor[client];
            auto& peer = keys[which++ % keys.size()];
            auto& c = clients[client];
            if (c.source.link)
                engine.lose(c.source);
            c.source = {peer.id, Route::Bluetooth, ++serial};
            c.radio.begin(peer, value, now());
        } else {
            auto& c = clients.at(client);
            auto frames = c.radio.take(value, now());
            if (!frames.empty()) {
                if (cursor[client])
                    --cursor[client];
                for (auto& f : frames)
                    engine.consume(c.source, f, now());
            }
        }
        return {};
    }
    static void method(GDBusConnection*, const gchar* sender, const gchar* path, const gchar*,
                       const gchar* name, GVariant* args, GDBusMethodInvocation* call, gpointer opaque) {
        auto& b = *static_cast<Blue*>(opaque);
        int i = index(path);
        std::string op = name, client, device;
        GVariant* reply = nullptr;
        try {
            require(b.daemon == sender);
            if (op == "GetManagedObjects")
                reply = b.managed();
            else if (op == "Release") {
                require(i == 5 || i == 6);
                b.advert[i - 5] = false;
                b.registered = false;
            } else if (op == "StartNotify" || op == "StopNotify") {
                require(i == 4);
                b.subscribed = op == "StartNotify";
                if (!b.subscribed)
                    b.dropApple();
            } else {
                bool read = op == "ReadValue";
                require(i == 1 || i == 2 || i == 4);
                auto* opts = g_variant_get_child_value(args, read ? 0 : 1);
                const char* addr = nullptr;
                guint16 offset = 0;
                if (g_variant_lookup(opts, "device", "&o", &addr))
                    device = addr;
                g_variant_lookup(opts, "offset", "q", &offset);
                g_variant_unref(opts);
                require(!device.empty());
                Bytes input;
                if (!read) {
                    auto* v = g_variant_get_child_value(args, 0);
                    gsize n = 0;
                    auto* p = static_cast<const uint8_t*>(g_variant_get_fixed_array(v, &n, 1));
                    if (p && n <= 181)
                        input.assign(p, p + n);
                    g_variant_unref(v);
                    require(!input.empty());
                }
                if (i == 4) {
                    require(!read && !offset);
                    b.fromApple(device, input);
                } else {
                    client = device + ":" + std::to_string(i);
                    auto out = b.fromMobile(client, i, read, offset, input);
                    if (read)
                        reply = g_variant_new("(@ay)", raw(out));
                }
            }
            g_dbus_method_invocation_return_value(call, reply);
        } catch (...) {
            if (!client.empty() && b.clients.count(client)) {
                b.engine.lose(b.clients.at(client).source);
                b.clients.erase(client);
            }
            if (i == 4 && b.central == device)
                b.dropApple();
            g_dbus_method_invocation_return_dbus_error(call, "org.bluez.Error.NotAuthorized",
                                                       "Pair via USB");
        }
    }
    void registration(int index) {
        auto* state = new std::pair<std::weak_ptr<Lifetime>, int>(life, index);
        g_dbus_connection_call(
            bus, "org.bluez", adapter.c_str(),
            index < 0 ? "org.bluez.GattManager1" : "org.bluez.LEAdvertisingManager1",
            index < 0 ? "RegisterApplication" : "RegisterAdvertisement",
            g_variant_new("(oa{sv})", index < 0 ? root : objects[5 + index], nullptr), nullptr,
            G_DBUS_CALL_FLAGS_NONE, 6000, nullptr,
            [](GObject* o, GAsyncResult* result, void* data) {
                std::unique_ptr<std::pair<std::weak_ptr<Lifetime>, int>> holder(
                    static_cast<std::pair<std::weak_ptr<Lifetime>, int>*>(data));
                auto token = holder->first.lock();
                auto* v = g_dbus_connection_call_finish(G_DBUS_CONNECTION(o), result, nullptr);
                if (!v || !token) {
                    if (v)
                        g_variant_unref(v);
                    if (token)
                        token->self->registered = false;
                    return;
                }
                g_variant_unref(v);
                auto& b = *token->self;
                if (holder->second >= 0) {
                    b.advert[holder->second] = true;
                    return;
                }
                b.registered = true;
                bool a = false, m = false;
                for (auto& [id, p] : b.peers) {
                    if (p.kind == Kind::Apple)
                        a = true;
                    else
                        m = true;
                }
                if (m)
                    b.registration(0);
                if (a)
                    b.registration(1);
            },
            state);
    }
    void start() {
        life = std::make_shared<Lifetime>(Lifetime{this});
        auto* address = g_dbus_address_get_for_bus_sync(G_BUS_TYPE_SYSTEM, nullptr, nullptr);
        if (!address)
            return;
        bus = g_dbus_connection_new_for_address_sync(
            address,
            GDBusConnectionFlags(G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT |
                                 G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION),
            nullptr, nullptr, nullptr);
        g_free(address);
        if (!bus)
            return;
        auto call = [&](const char* name, const char* path, const char* iface, const char* op,
                        GVariant* args) {
            return g_dbus_connection_call_sync(bus, name, path, iface, op, args, nullptr,
                                               G_DBUS_CALL_FLAGS_NONE, 1200, nullptr, nullptr);
        };
        auto* r = call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                       "GetNameOwner", g_variant_new("(s)", "org.bluez"));
        if (!r)
            return;
        const char* unique;
        g_variant_get(r, "(&s)", &unique);
        daemon = unique;
        g_variant_unref(r);
        daemonWatch = g_bus_watch_name_on_connection(
            bus, "org.bluez", G_BUS_NAME_WATCHER_FLAGS_NONE, nullptr,
            [](GDBusConnection*, const gchar*, gpointer opaque) {
                auto& self = *static_cast<Blue*>(opaque);
                self.daemon.clear();
                self.registered = false;
                self.retry = now() + 1;
            },
            this, nullptr);
        auto* all = call("org.bluez", "/", manager, "GetManagedObjects", nullptr);
        if (!all)
            return;
        auto* list = g_variant_get_child_value(all, 0);
        GVariantIter it;
        g_variant_iter_init(&it, list);
        GVariant* interfaces = nullptr;
        const char* path = nullptr;
        while (g_variant_iter_next(&it, "{&o@a{sa{sv}}}", &path, &interfaces)) {
            auto* gatt = g_variant_lookup_value(interfaces, "org.bluez.GattManager1", nullptr);
            auto* le = g_variant_lookup_value(interfaces, "org.bluez.LEAdvertisingManager1", nullptr);
            if (gatt && le && adapter.empty())
                adapter = path;
            if (gatt)
                g_variant_unref(gatt);
            if (le)
                g_variant_unref(le);
            g_variant_unref(interfaces);
        }
        g_variant_unref(list);
        g_variant_unref(all);
        if (adapter.empty())
            return;
        desc = g_dbus_node_info_new_for_xml(xml, nullptr);
        static const GDBusInterfaceVTable table = {method, property, nullptr, {}};
        for (int i = -1; i < 7; i++) {
            guint id = g_dbus_connection_register_object(bus, i < 0 ? root : objects[i],
                                                         g_dbus_node_info_lookup_interface(desc, iface(i)),
                                                         &table, this, nullptr, nullptr);
            if (!id)
                return;
            registrations.push_back(id);
        }
        registration(-1);
    }
    void stop() {
        life.reset();
        dropApple();
        for (auto& [id, c] : clients)
            engine.lose(c.source);
        clients.clear();
        cursor.clear();
        peers.clear();
        subscribed = registered = advert[0] = advert[1] = false;
        daemon.clear();
        adapter.clear();
        if (daemonWatch) {
            g_bus_unwatch_name(daemonWatch);
            daemonWatch = 0;
        }
        for (auto id : registrations)
            g_dbus_connection_unregister_object(bus, id);
        registrations.clear();
        if (bus) {
            g_dbus_connection_close_sync(bus, nullptr, nullptr);
            g_object_unref(bus);
            bus = nullptr;
        }
        if (desc) {
            g_dbus_node_info_unref(desc);
            desc = nullptr;
        }
    }
    void tick(const Peers& list) {
        if (peers != list || ((!registered || (bus && g_dbus_connection_is_closed(bus))) && !list.empty() &&
                              now() > retry)) {
            stop();
            peers = list;
            retry = now() + 25;
            if (!peers.empty())
                start();
        }
        if (apple) {
            if (now() >= apple->until)
                dropApple();
            else if (apple->received && now() - apple->beat > 1) {
                try {
                    notify(apple->heartbeat());
                    apple->beat = now();
                } catch (...) {
                    dropApple();
                }
            }
        }
        for (auto it = clients.begin(); it != clients.end();) {
            if (now() >= it->second.radio.until) {
                engine.lose(it->second.source);
                it = clients.erase(it);
            } else
                ++it;
        }
    }
};
} // namespace pad
