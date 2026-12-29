#pragma once
#include "security.hpp"
#include <atomic>
#include <thread>
#include <mutex>
#include <deque>
#include <linux/usbdevice_fs.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/sysmacros.h>
#include <usbmuxd.h>
#include <dlfcn.h>

namespace pad {
inline std::string attr(const fs::path& p, const char* name) {
    std::string s;
    std::getline(std::ifstream(p / name), s);
    return s;
}
inline int hexAttr(const fs::path& p, const char* name) {
    auto s = attr(p, name);
    return s.empty() ? -1 : int(strtol(s.c_str(), nullptr, 16));
}
inline bool accessory(const fs::path& p) {
    int pid = hexAttr(p, "idProduct");
    return hexAttr(p, "idVendor") == 0x18d1 && (pid == 0x2d00 || pid == 0x2d01);
}
struct Cable {
    fs::path sys;
    Kind kind;
    std::string id, serial, port;
    unsigned apple = 0;
};
inline std::vector<Cable> discover(const Peers& known, const fs::path& root = "/sys/bus/usb/devices") {
    const std::set<int> vendors = {0x18d1, 0x19d2, 0x12d1, 0x2717, 0x04e8, 0x22b8, 0x2a70,
                                   0x2d95, 0x0e8d, 0x0bb4, 0x2a45, 0x0fce, 0x17ef};
    std::vector<Cable> result;
    std::error_code ec;
    for (auto& item : fs::directory_iterator(root, ec)) {
        auto p = item.path();
        if (p.filename().string().find(':') != std::string::npos)
            continue;
        auto serial = attr(p, "serial");
        if (serial.empty() || serial.size() > 255)
            continue;
        auto id = deviceID("mobile:" + serial);
        int vendor = hexAttr(p, "idVendor"), cls = hexAttr(p, "bDeviceClass");
        if (cls != 0 && cls != 2 && cls != 6 && cls != 239 && cls != 255)
            continue;
        auto product = attr(p, "product");
        std::transform(product.begin(), product.end(), product.begin(),
                       [](unsigned char c) { return g_ascii_tolower(c); });
        if (vendor == 0x05ac)
            continue;
        if (!vendors.count(vendor) && !known.count(id) && product.find("android") == std::string::npos)
            continue;
        bool blocked = false;
        for (auto bad : {"hub", "disk", "ssd", "storage", "mouse", "keyboard", "printer", "fastboot",
                         "bootloader", "webcam", "reader", "monitor", "dock", "audio"})
            if (product.find(bad) != std::string::npos)
                blocked = true;
        if (blocked)
            continue;
        Kind kind = known.count(id) ? known.at(id).kind : vendor == 0x12d1 ? Kind::Harmony : Kind::Android;
        result.push_back({p, kind, id, serial, p.filename().string()});
    }
    // libusbmuxd is optional, and only physical USB records are admitted.
    static void* lib = dlopen("libusbmuxd-2.0.so.7", RTLD_NOW | RTLD_LOCAL);
    if (lib) {
        auto list = (decltype(&usbmuxd_get_device_list))dlsym(lib, "usbmuxd_get_device_list");
        auto freeList = (decltype(&usbmuxd_device_list_free))dlsym(lib, "usbmuxd_device_list_free");
        usbmuxd_device_info_t* devices = nullptr;
        if (list && freeList && access("/var/run/usbmuxd", F_OK) == 0 &&
            !g_getenv("USBMUXD_SOCKET_ADDRESS")) {
            int count = list(&devices);
            for (int i = 0; devices && i < count; i++) {
                auto& d = devices[i];
                if (d.conn_type != CONNECTION_TYPE_USB || !d.handle || !d.udid[0])
                    continue;
                std::string serial(d.udid, strnlen(d.udid, sizeof d.udid));
                result.push_back({{},
                                  Kind::Apple,
                                  deviceID("apple:" + serial),
                                  serial,
                                  "iOS-" + std::to_string(d.handle),
                                  d.handle});
            }
            if (devices)
                freeList(&devices);
        }
    }
    return result;
}
inline FD deviceNode(const Cable& c) {
    auto p = c.sys;
    int bus = std::stoi(attr(p, "busnum")), dev = std::stoi(attr(p, "devnum"));
    char path[96];
    snprintf(path, sizeof path, "/dev/bus/usb/%03d/%03d", bus, dev);
    FD fd(open(path, O_RDWR | O_CLOEXEC | O_NOFOLLOW));
    if (fd < 0)
        throw std::runtime_error(errno == EACCES ? "permission" : "device");
    struct stat st{};
    require(fstat(fd, &st) == 0 && S_ISCHR(st.st_mode) &&
                attr(p, "dev") ==
                    std::to_string(major(st.st_rdev)) + ":" + std::to_string(minor(st.st_rdev)) &&
                attr(p, "serial") == c.serial,
            "device changed");
    return fd;
}
inline void startAccessory(const Cable& cable) {
    auto fd = deviceNode(cable);
    auto control = [&](uint8_t op, int index, void* data, int len) {
        usbdevfs_ctrltransfer c{};
        c.bRequestType = op == 51 ? 0xc0 : 0x40;
        c.bRequest = op;
        c.wIndex = index;
        c.wLength = len;
        c.timeout = 1200;
        c.data = data;
        require(ioctl(fd, USBDEVFS_CONTROL, &c) == len, "accessory not supported");
    };
    uint8_t version[2]{};
    control(51, 0, version, 2);
    require(version[0] >= 1);
    const char* fields[] = {"BolinLab", "MacTrackpadUSBProbe", "Minimal Trackpad", "1",
                            nullptr,    "BolinTrackpadAOA"};
    for (int i = 0; i < 6; i++)
        if (fields[i])
            control(52, i, const_cast<char*>(fields[i]), strlen(fields[i]) + 1);
    control(53, 0, nullptr, 0);
}
inline void greetApple(int fd, const Bytes& greet, const std::atomic_bool& stop) {
    // The usbmuxd socket may be non-blocking. A greeting or ACK can span reads.
    auto flags = fcntl(fd, F_GETFL);
    require(flags != -1 && !fcntl(fd, F_SETFL, flags & ~O_NONBLOCK), "socket flags");
    timeval timeout{1, 0};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout);
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof timeout);
    size_t sent = 0, readAck = 0;
    double deadline = now() + 3;
    while (!stop && sent < greet.size() && now() < deadline) {
        auto n = send(fd, greet.data() + sent, greet.size() - sent, MSG_NOSIGNAL);
        if (n < 0 && (errno == EINTR || errno == EAGAIN))
            continue;
        require(n > 0, "USB greeting");
        sent += n;
    }
    Frame ack{};
    while (!stop && readAck < ack.size() && now() < deadline) {
        auto n = recv(fd, ack.data() + readAck, ack.size() - readAck, 0);
        if (n < 0 && (errno == EINTR || errno == EAGAIN))
            continue;
        require(n > 0, "USB acknowledgement");
        readAck += n;
    }
    require(readAck == ack.size() && ack == Frame{9}, "USB acknowledgement");
}

struct Endpoints {
    int number, in, out;
};
inline Endpoints findEndpoints(const fs::path& dir) {
    for (auto& item : fs::directory_iterator(dir)) {
        auto p = item.path();
        if (hexAttr(p, "bInterfaceClass") != 255 || hexAttr(p, "bInterfaceSubClass") != 255 ||
            hexAttr(p, "bInterfaceProtocol") != 0)
            continue;
        int in = 0, out = 0;
        for (auto& ep : fs::directory_iterator(p)) {
            if (ep.path().filename().string().find("ep_") != 0 ||
                g_ascii_strcasecmp(attr(ep.path(), "type").c_str(), "Bulk"))
                continue;
            int k = hexAttr(ep.path(), "bEndpointAddress");
            if (k > 0 && k < 256)
                ((k & 128) ? in : out) = k;
        }
        int number = hexAttr(p, "bInterfaceNumber");
        if (in && out && number >= 0)
            return {number, in, out};
    }
    throw std::runtime_error("accessory interface");
}
struct Link {
    Origin origin;
    std::atomic_bool stop{false}, done{false};
    std::mutex mutex;
    std::deque<Frame> queue;
    std::string error;
    std::thread thread;
    Cable cable;
    bool paired = false;
    bool received = false;
    Link(Cable c, Bytes greeting, uint64_t number, bool trusted)
        : origin{c.id, Route::Usb, number}, cable(c), paired(trusted) {
        thread = std::thread([this, greeting] {
            try {
                if (cable.apple)
                    phone(greeting);
                else
                    mobile(greeting);
            } catch (const std::exception& e) {
                error = e.what();
            }
            done = true;
        });
    }
    ~Link() {
        stop = true;
        if (thread.joinable())
            thread.join();
    }
    void push(Frame f) {
        std::lock_guard<std::mutex> l(mutex);
        require(queue.size() < 1024, "overflow");
        queue.push_back(f);
    }
    bool drain(Engine& e) {
        std::deque<Frame> local;
        {
            std::lock_guard<std::mutex> l(mutex);
            queue.swap(local);
        }
        bool received = false;
        for (auto& f : local)
            if (f[0]) {
                received = true;
                e.consume(origin, f, now());
            } else
                e.lose(origin);
        this->received |= received;
        return received;
    }
    void phone(const Bytes& greet) {
        void* lib = dlopen("libusbmuxd-2.0.so.7", RTLD_NOW | RTLD_NOLOAD);
        require(lib, "usbmuxd");
        auto connect = (decltype(&usbmuxd_connect))dlsym(lib, "usbmuxd_connect");
        dlclose(lib);
        require(connect);
        FD fd(connect(cable.apple, 49371));
        require(fd >= 0, "open phone");
        greetApple(fd, greet, stop);
        Framer stream;
        uint8_t data[4096];
        double last = now();
        while (!stop) {
            auto n = recv(fd, data, sizeof data, 0);
            if (n < 0 && (errno == EAGAIN || errno == EINTR) && now() - last < 4)
                continue;
            require(n > 0, "USB disconnected");
            stream.feed(data, n, [&](Frame f) {
                last = now();
                push(f);
            });
        }
    }
    void mobile(const Bytes& greet) {
        if (!accessory(cable.sys)) {
            startAccessory(cable);
            for (int i = 0; i < 150 && !stop && !accessory(cable.sys); ++i)
                g_usleep(100000);
        }
        require(!stop && accessory(cable.sys), "USB timeout");
        auto fd = deviceNode(cable);
        auto endpoints = findEndpoints(cable.sys);
        int number = endpoints.number, in = endpoints.in, out = endpoints.out;
        require(number >= 0 && ioctl(fd, USBDEVFS_CLAIMINTERFACE, &number) == 0, "claim failed");
        auto bulk = [&](int ep, void* buf, int size) {
            usbdevfs_bulktransfer b{};
            b.ep = ep;
            b.len = size;
            b.timeout = 1500;
            b.data = buf;
            return ioctl(fd, USBDEVFS_BULK, &b);
        };
        Framer stream;
        uint8_t data[16384];
        bool talking = false;
        while (!stop) {
            if (!talking) {
                int n = bulk(out, const_cast<uint8_t*>(greet.data()), greet.size());
                if (n < 0 && errno == ETIMEDOUT)
                    continue;
                require(n == int(greet.size()), "USB greeting");
            }
            int n = bulk(in, data, sizeof data);
            if (n < 0 && errno == ETIMEDOUT) {
                if (talking || stream.used)
                    push({});
                talking = false;
                stream = {};
                continue;
            }
            require(n >= 0, "USB disconnected");
            if (n) {
                talking = true;
                stream.feed(data, n, [&](Frame f) { push(f); });
            }
        }
        ioctl(fd, USBDEVFS_RELEASEINTERFACE, &number);
    }
};
} // namespace pad
