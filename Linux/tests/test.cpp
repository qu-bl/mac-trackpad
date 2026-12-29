#include "view.hpp"
#include <iostream>
#include <csignal>
#include <future>
using namespace pad;

#define CHECK(x)                                                                                           \
    do {                                                                                                   \
        if (!(x))                                                                                          \
            throw std::runtime_error("Check failed at line " + std::to_string(__LINE__) + ": " #x);        \
    } while (false)
template <class F> void fails(F f) {
    try {
        f();
    } catch (const std::exception&) {
        return;
    }
    CHECK(false);
}
struct Fake : Output {
    std::vector<int> keys, buttons;
    std::vector<std::string> texts;
    double x = 0, y = 0, xs = 0, ys = 0;
    void move(double a, double b) override {
        x += a;
        y += b;
    }
    void wheel(double a, double b) override {
        xs += a;
        ys += b;
    }
    void button(bool right, bool down) override { buttons.push_back((right ? 3 : 1) * (down ? 1 : -1)); }
    void press(int k, bool down) override { keys.push_back(down ? k : -k); }
    bool insert(const std::string& s) override {
        texts.push_back(s);
        return true;
    }
};
Frame f(int id, float x = 0, float y = 0) {
    Frame v{uint8_t(id)};
    memcpy(v.data() + 1, &x, 4);
    memcpy(v.data() + 5, &y, 4);
    return v;
}
void protocol() {
    CHECK(!valid(f(1, NAN)) && !valid(f(1, 0, INFINITY)) && !valid(f(1, 4097)) && !valid(f(9)) &&
          !valid(f(27)));
    CHECK(!valid(f(21, 127)) && !valid(f(22, 0, 1)) && !valid(f(24, 0, 9)));
    CHECK(!valid(Frame{23, 6}) && !valid(Frame{23, 0, 1}));
    CHECK(!valid(Frame{26, 0xc0, 65, 0, 1}) && !valid(Frame{26, 0x80, 65}));
    Fake out;
    Engine e(out);
    Origin a{"a", Route::Usb, 1}, b{"b", Route::Wifi, 2};
    std::string payload = "你好，Mac 和 Linux！🌐";
    std::vector<Frame> frames;
    for (size_t i = 0; i < payload.size(); i += 7) {
        Frame part{26, uint8_t(i / 7 + (!i ? 128 : 0) + (i + 7 >= payload.size() ? 64 : 0))};
        memcpy(part.data() + 2, payload.data() + i, std::min(size_t(7), payload.size() - i));
        frames.push_back(part);
    }
    CHECK((frames.front() == Frame{26, 128, 0xe4, 0xbd, 0xa0, 0xe5, 0xa5, 0xbd, 0xef}));
    CHECK((frames.back() == Frame{26, 68, 0x90}));
    Framer stream;
    for (auto& part : frames)
        for (auto byte : part)
            stream.feed(&byte, 1, [&](Frame v) { e.consume(a, v, 1); });
    CHECK(out.texts == std::vector<std::string>{payload});
    for (auto part : frames)
        if (part != frames[2])
            e.consume(a, part, 1);
    for (auto part : frames)
        e.consume(a, part, part == frames[0] ? 1 : 7);
    e.consume(a, Frame{26, 192, 255}, 8);
    e.consume(a, Frame{26, 192, 10}, 8);
    e.consume(a, Frame{26, 192, 32}, 8);
    CHECK(out.texts.size() == 1);
    for (int i = 0; i < 48; ++i)
        e.consume(
            a, Frame{26, uint8_t(i + (i == 0 ? 128 : 0) + (i == 47 ? 64 : 0)), 65, 65, 65, 65, 65, 65, 65},
            8);
    CHECK(out.texts.size() == 2 && out.texts.back().size() == 336);
    e.consume(a, frames.front(), 8);
    e.consume(a, f(7), 8);
    for (size_t i = 1; i < frames.size(); ++i)
        e.consume(a, frames[i], 8);
    CHECK(out.texts.size() == 2);
    e.consume(a, f(3), 9);
    e.consume(b, f(4), 9);
    CHECK(e.drag);
    e.consume(a, f(1, 23, 12), 9);
    e.consume(a, f(2, -5, 42), 9);
    CHECK(out.x == 23 && out.y == 12 && out.xs == -5 && out.ys == 42);
    e.lose(b);
    CHECK(e.drag);
    e.lose(a);
    CHECK(!e.drag && out.buttons == std::vector<int>({1, -1}));
    e.consume(b, f(1, 4), 10);
    e.consume(a, f(1, 6), 10);
    e.consume(b, f(1, 3), 10);
    CHECK(e.owner == a && out.x == 33);
    e.consume(a, f(21, 0, 2), 11);
    CHECK(out.keys.empty());
    e.consume(a, f(22, 1), 11);
    e.consume(a, f(21, 0, 2), 11);
    CHECK(out.keys == std::vector<int>({KEY_LEFTCTRL, KEY_A, -KEY_A, -KEY_LEFTCTRL}));
    for (auto& row : rows)
        for (auto k : row) {
            e.consume(a, f(24, k.mac), 11);
            e.consume(a, f(24, k.mac), 11);
            CHECK(e.held.size() == 1 && out.keys.back() == k.linuxCode);
            e.consume(a, f(25, k.mac), 11);
            CHECK(e.held.empty() && out.keys.back() == -k.linuxCode);
        }
    e.consume(a, f(24, 55), 11);
    e.consume(a, f(22, 1, 1), 11);
    CHECK(e.held.empty() && e.keyboard);
    e.consume(a, f(24, 56), 11);
    e.expire(14);
    CHECK(!e.keyboard && out.keys.back() == -KEY_LEFTSHIFT);
    for (int i = 10; i <= 20; i++) {
        auto n = out.keys.size();
        e.consume(a, f(i, 1), 15);
        CHECK(out.keys.size() > n);
    }
    e.enabled = false;
    e.consume(a, f(1, 9), 15);
    CHECK(out.x == 33);
    puts("PASS frames, UTF-8 transactions, input ownership, gestures and key release");
}
void usbTest(const fs::path& root) {
    int pair[2];
    CHECK(socketpair(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK, 0, pair) == 0);
    FD host(pair[0]), phone(pair[1]);
    std::atomic_bool stop{false};
    auto helloBytes = hello(Kind::Apple, nullptr, nullptr);
    auto reply = std::async(std::launch::async, [&] {
        unsigned char data[49];
        CHECK(fcntl(phone, F_SETFL, 0) == 0);
        CHECK(recv(phone, data, sizeof data, MSG_WAITALL) == sizeof data);
        CHECK(!memcmp(data, helloBytes.data(), sizeof data));
        Frame ack{9};
        CHECK(send(phone, ack.data(), 3, 0) == 3);
        g_usleep(40000);
        CHECK(send(phone, ack.data() + 3, 6, 0) == 6);
    });
    greetApple(host, helloBytes, stop);
    reply.get();
    CHECK(send(phone, Frame{8}.data(), 9, 0) == 9);
    fails([&] { greetApple(host, helloBytes, stop); });
    auto port = root / "3-1", face = port / "3-1:1.0";
    fs::create_directories(face / "ep_81");
    fs::create_directories(face / "ep_02");
    std::ofstream(port / "idVendor") << "18d1";
    std::ofstream(port / "idProduct") << "2d01";
    std::ofstream(port / "serial") << "pad";
    std::ofstream(port / "bDeviceClass") << "00";
    std::ofstream(face / "bInterfaceClass") << "ff";
    std::ofstream(face / "bInterfaceSubClass") << "ff";
    std::ofstream(face / "bInterfaceProtocol") << "00";
    std::ofstream(face / "bInterfaceNumber") << "00";
    std::ofstream(face / "ep_81" / "type") << "Bulk";
    std::ofstream(face / "ep_81" / "bEndpointAddress") << "81";
    std::ofstream(face / "ep_02" / "type") << "bulk";
    std::ofstream(face / "ep_02" / "bEndpointAddress") << "02";
    auto ends = findEndpoints(port);
    CHECK(ends.number == 0 && ends.in == 129 && ends.out == 2 && accessory(port));
    std::ofstream(face / "ep_02" / "type") << "Interrupt";
    fails([&] { findEndpoints(port); });
    puts("PASS split Apple USB ACK, invalid ACK and AOA endpoint selection");
}
void radio(Peer mobile, Peer apple) {
    MobileRadio m;
    Bytes client = randomBytes(16);
    m.begin(mobile, Bytes{1} + client, 0);
    auto challenge = client + sub(m.proof, 0, 16);
    CHECK(equal(sub(m.proof, 16), sub(mac(mobile.token, bytes("pad1-auth") + challenge), 0, 16)));
    auto key = mac(mobile.token, bytes("pad1-data") + challenge);
    Bytes frame = Bytes{5} + Bytes(8);
    auto payload = cipher(true, EVP_aes_256_gcm(), key, Bytes(12), frame + frame);
    CHECK(m.take(Bytes{2} + sub(payload, 0, 12), 1).empty());
    auto events = m.take(Bytes{3} + sub(payload, 12), 1);
    CHECK(events.size() == 2 && events[0] == f(5));
    fails([&] { m.take(Bytes{3} + payload, 2); });
    AppleRadio a;
    auto offer = a.challenge(apple);
    CHECK(offer.size() == 81);
    auto answer = Bytes{2} + randomBytes(32), transcript = sub(offer, 0, 49) + answer;
    auto response = a.accept(answer + a.tag(2, transcript));
    CHECK(response == Bytes{3} + a.tag(3, transcript));
    auto header = Bytes{4} + counter(1);
    auto msg = header + cipher(true, EVP_chacha20_poly1305(), a.rx, Bytes(4) + counter(1), frame,
                               a.context + header);
    CHECK(a.fragment(Bytes{1} + sub(msg, 0, 10)).empty());
    CHECK(a.open(a.fragment(Bytes{2} + sub(msg, 10))) == f(5));
    CHECK(a.heartbeat().size() == 34);
    fails([&] { a.open(msg); });
    Fake output;
    Engine engine(output);
    Blue blue(engine);
    blue.desc = g_dbus_node_info_new_for_xml(Blue::xml, nullptr);
    CHECK(blue.desc);
    auto* info = g_variant_ref_sink(blue.managed());
    CHECK(info);
    g_variant_unref(info);
    puts("PASS BLE enrollment, encrypted batches, fragments, replay rejection and service manifest");
}
void network(Store& store, Peer phone, Identity& identity, bool authorized) {
    Fake out;
    Engine e(out);
    Wifi wifi;
    wifi.start();
    wifi.retry = now() + 10;
    auto client = std::async(std::launch::async, [&] {
        FD fd(socket(AF_INET6, SOCK_STREAM, 0));
        timeval timeout{3, 0};
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout);
        sockaddr_in6 addr{};
        addr.sin6_family = AF_INET6;
        addr.sin6_port = htons(wifi.port);
        addr.sin6_addr = in6addr_loopback;
        CHECK(connect(fd, reinterpret_cast<sockaddr*>(&addr), sizeof addr) == 0);
        std::unique_ptr<SSL_CTX, decltype(&SSL_CTX_free)> ctx(SSL_CTX_new(TLS_client_method()),
                                                              SSL_CTX_free);
        SSL_CTX_set_verify(ctx.get(), SSL_VERIFY_PEER, nullptr);
        CHECK(SSL_CTX_load_verify_locations(ctx.get(), (store.root / "identity.pem").c_str(), nullptr));
        std::unique_ptr<SSL, decltype(&SSL_free)> tls(SSL_new(ctx.get()), SSL_free);
        CHECK(SSL_set1_host(tls.get(), "bolinpad.local") && SSL_set_fd(tls.get(), fd) &&
              SSL_connect(tls.get()) == 1);
        auto auth = authorized ? phone.token : randomBytes(32);
        CHECK(SSL_write(tls.get(), auth.data(), 10) == 10 &&
              SSL_write(tls.get(), auth.data() + 10, 22) == 22);
        char buf[2];
        int status = SSL_read(tls.get(), buf, 2);
        if (authorized) {
            CHECK(status == 2 && !memcmp(buf, "OK", 2));
            auto command = f(1, 13);
            CHECK(SSL_write(tls.get(), command.data(), 9) == 9);
        } else
            CHECK(status <= 0);
    });
    auto end = now() + 6;
    while (now() < end) {
        wifi.tick(store.peers, &identity, e);
        if (client.wait_for(std::chrono::milliseconds(0)) == std::future_status::ready &&
            wifi.sessions.empty())
            break;
        g_usleep(1000);
    }
    client.get();
    CHECK(out.x == (authorized ? 13 : 0));
    wifi.stop(e);
}
void desktopTest() {
    if (!g_getenv("PAD_ISOLATED_X11"))
        return;
    auto* display = XOpenDisplay(nullptr);
    CHECK(display);
    Desktop desk(display);
    CHECK(desk.ready() && !desk.wayland);
    auto root = DefaultRootWindow(display);
    XWarpPointer(display, None, root, 0, 0, 0, 0, 100, 100);
    XSync(display, False);
    desk.move(4.5, 6.5);
    desk.move(.5, .5);
    desk.press(KEY_A, true);
    desk.button(false, true);
    XSync(display, False);
    int x, y, l, m;
    Window w, u;
    unsigned mask;
    CHECK(XQueryPointer(display, root, &w, &u, &x, &y, &l, &m, &mask));
    CHECK(x == 105 && y == 107 && (mask & Button1Mask));
    auto down = [&] {
        char keys[32];
        XQueryKeymap(display, keys);
        return keys[(KEY_A + 8) / 8] & (1 << ((KEY_A + 8) % 8));
    };
    CHECK(down());
    desk.press(KEY_A, false);
    desk.button(false, false);
    XSync(display, False);
    CHECK(!down());
    XCloseDisplay(display);
    puts("PASS X11 pointer, mouse and keyboard events");
}
void panel(const fs::path& dir, Peer phone, Peer apple) {
    Receiver h(nullptr, dir);
    View v(h);
    auto draw = [&](std::string name) {
        auto* surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 540, 640);
        cairo_t* cr = cairo_create(surface);
        v.render(cr, .1);
        CHECK(!cairo_status(cr));
        cairo_destroy(cr);
        if (auto path = g_getenv("PAD_PREVIEW"))
            CHECK(cairo_surface_write_to_png(surface, (fs::path(path) / (name + ".png")).c_str()) == 0);
        cairo_surface_destroy(surface);
    };
    h.desktop.xtest = true;
    draw("home");
    CHECK(v.pick(450, 34) == "Devices");
    v.click("Trust");
    draw("confirm");
    v.click("Enable");
    CHECK(h.wireless && h.identity);
    h.store.save(phone);
    h.store.save(apple);
    h.store.save({deviceID("harmony"), Kind::Harmony, randomBytes(32)});
    h.input.owner = {phone.id, Route::Usb, 1};
    h.input.points = 2 + (18 << 3) + (32 << 9) + (30 << 15) + (27 << 21);
    draw("trackpad");
    h.input.keyboard = true;
    h.input.held = {55, 8};
    draw("keyboard");
    h.input.held.clear();
    v.click("Devices");
    Origin source{phone.id, Route::Wifi, 2};
    Frame beat{8, 0xac, 0x68, 0x24, 0xc5, 0xbc, 0x9a, 0x78, 0x45};
    CHECK(AndroidMirror::decode(beat) == "123456789abc");
    CHECK(AndroidMirror::decode(Frame{8}).empty());
    CHECK(AndroidMirror::decode(Frame{1}).empty());
    h.input.consume({apple.id, Route::Bluetooth, 4}, beat, now());
    CHECK(!h.mirror.available(apple.id, now()));
    Framer split;
    auto feed = [&](const Frame& f) { h.input.consume(source, f, now()); };
    split.feed(beat.data(), 4, feed);
    CHECK(!h.mirror.available(phone.id, now()));
    split.feed(beat.data() + 4, 5, feed);
    CHECK(h.mirror.available(phone.id, now()) && !h.mirror.child);
    h.input.lose({phone.id, Route::Wifi, 1});
    CHECK(h.mirror.available(phone.id, now()));
    h.input.lose(source);
    CHECK(!h.mirror.available(phone.id, now()));
    h.input.enabled = false;
    feed(beat);
    CHECK(h.mirror.available(phone.id, now()) && !h.mirror.child);
    CHECK(!h.mirror.tick(now() + 2) && !h.mirror.available(phone.id, now()));
    CHECK(h.mirror.toggle(phone.id, now()) != nullptr && !h.mirror.child);
    h.setControl(false);
    feed(beat);
    CHECK(!h.mirror.available(phone.id, now()));
    h.setControl(true);
    feed(beat);
    CHECK(!h.mirror.child);
    draw("devices");
    int actions = 0;
    for (auto& action : v.items)
        if (action.id.rfind("Mirror:", 0) == 0) {
            ++actions;
            CHECK(action.id == "Mirror:" + phone.id);
            CHECK(v.pick(action.x + 52, action.y + 18) == action.id);
        }
    CHECK(actions == 1);
    puts("PASS Android mirror tickets, pause, expire, reconnect, button and route ownership");
    CHECK(v.pick(334, 500) == "Download");
    v.click(phone.id);
    v.click(phone.id);
    CHECK(!h.store.peers.count(phone.id) && h.input.owner.route == Route::Off);
    CHECK(h.mirror.ready.empty());
    v.click("Home");
    v.click("Trust");
    CHECK(!h.wireless);
    v.click("Control");
    CHECK(!h.allowed && fs::exists(dir / "paused"));
    puts("PASS Rive screens, hit targets, consent, pause and revoke");
}
int main() {
    signal(SIGPIPE, SIG_IGN);
    char name[] = "/tmp/bolin-pad-XXXXXX";
    if (!mkdtemp(name))
        return 1;
    try {
        protocol();
        usbTest(fs::path(name) / "sys");
        Store store(fs::path(name) / "keys");
        Peer mobile{deviceID("test"), Kind::Android, randomBytes(32)},
            apple{deviceID("ios"), Kind::Apple, randomBytes(48)};
        radio(mobile, apple);
        Identity id(store.root);
        CHECK(id.pin == Identity(store.root).pin);
        CHECK(hello(Kind::Android, nullptr, nullptr) == bytes("QJLX") + Bytes(64));
        CHECK(hello(Kind::Apple, nullptr, nullptr) == Bytes{0x52} + bytes("QJLX") + Bytes(44));
        CHECK(hello(mobile.kind, &mobile, &id) == bytes("PAD2") + id.pin + mobile.token);
        CHECK(hello(apple.kind, &apple, &id) == Bytes{0x51} + apple.token);
        store.save(mobile);
        CHECK(Store(store.root).peers.at(mobile.id) == mobile);
        network(store, mobile, id, false);
        network(store, mobile, id, true);
        store.forget(mobile.id);
        CHECK(Store(store.root).peers.empty());
        puts("PASS USB greetings, local credential store and live TLS loopback with valid and invalid "
             "credentials");
        panel(fs::path(name) / "ui", mobile, apple);
        {
            Receiver reopened(nullptr, fs::path(name) / "ui");
            CHECK(!reopened.allowed && !reopened.wireless && reopened.blocked.count(mobile.id));
            CHECK(!reopened.store.peers.count(mobile.id));
            reopened.setControl(true);
            CHECK(!fs::exists(reopened.store.root / "paused"));
        }
        desktopTest();
        fs::remove_all(name);
    } catch (const std::exception& e) {
        fs::remove_all(name);
        std::cerr << e.what() << std::endl;
        return 1;
    }
}
