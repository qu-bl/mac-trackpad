#pragma once
#include <gio/gio.h>
#include <X11/Xlib.h>

namespace pad {
// A desktop without a StatusNotifierWatcher still has the taskbar window.
struct Tray {
    Display* display;
    Window window;
    GDBusConnection* bus = nullptr;
    GDBusNodeInfo* node = nullptr;
    guint item = 0, watch = 0;
    static constexpr auto path = "/StatusNotifierItem";
    static constexpr auto watcher = "org.kde.StatusNotifierWatcher";
    static constexpr auto xml = R"XML(<node><interface name="org.kde.StatusNotifierItem">
      <property name="Category" type="s" access="read"/>
      <property name="Id" type="s" access="read"/>
      <property name="Title" type="s" access="read"/>
      <property name="Status" type="s" access="read"/>
      <property name="WindowId" type="u" access="read"/>
      <property name="IconName" type="s" access="read"/>
      <property name="ItemIsMenu" type="b" access="read"/>
      <property name="Menu" type="o" access="read"/>
      <method name="Activate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
      <method name="SecondaryActivate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
      <method name="ContextMenu"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
    </interface></node>)XML";
    static GVariant* prop(GDBusConnection*, const char*, const char*, const char*, const char* name,
                          GError**, void* p) {
        if (!strcmp(name, "Menu"))
            return g_variant_new_object_path("/NO_DBUSMENU");
        if (!strcmp(name, "WindowId"))
            return g_variant_new_uint32(static_cast<Tray*>(p)->window);
        if (!strcmp(name, "ItemIsMenu"))
            return g_variant_new_boolean(false);
        return g_variant_new_string(!strcmp(name, "Category") ? "Hardware"
                                    : !strcmp(name, "Status") ? "Active"
                                    : !strcmp(name, "Title")  ? "极简触控板"
                                                              : "minimal-trackpad");
    }
    static void open(GDBusConnection*, const char*, const char*, const char*, const char*, GVariant*,
                     GDBusMethodInvocation* call, void* p) {
        auto& self = *static_cast<Tray*>(p);
        XMapRaised(self.display, self.window);
        g_dbus_method_invocation_return_value(call, nullptr);
    }
    Tray(Display* d, Window w) : display(d), window(w) {
        if (!g_getenv("DBUS_SESSION_BUS_ADDRESS"))
            return;
        bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
        if (!bus)
            return;
        node = g_dbus_node_info_new_for_xml(xml, nullptr);
        static const GDBusInterfaceVTable table = {open, prop, nullptr, {}};
        item = g_dbus_connection_register_object(bus, path, node->interfaces[0], &table, this, nullptr,
                                                 nullptr);
        if (!item)
            return;
        watch = g_bus_watch_name_on_connection(
            bus, watcher, G_BUS_NAME_WATCHER_FLAGS_NONE,
            [](GDBusConnection* b, const gchar*, const gchar* service, gpointer) {
                g_dbus_connection_call(b, service, "/StatusNotifierWatcher", watcher,
                                       "RegisterStatusNotifierItem", g_variant_new("(s)", path), nullptr,
                                       G_DBUS_CALL_FLAGS_NONE, 2500, nullptr, nullptr, nullptr);
            },
            nullptr, nullptr, nullptr);
    }
    ~Tray() {
        if (watch)
            g_bus_unwatch_name(watch);
        if (item)
            g_dbus_connection_unregister_object(bus, item);
        if (node)
            g_dbus_node_info_unref(node);
        if (bus)
            g_object_unref(bus);
    }
};
} // namespace pad
