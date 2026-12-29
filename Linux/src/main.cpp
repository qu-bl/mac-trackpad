#include "view.hpp"
#include "tray.hpp"
#include <cairo-xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>
#include <csignal>
#include <cstdio>
using namespace pad;

namespace {
volatile sig_atomic_t interrupted;
void interrupt(int) {
    interrupted = 1;
}
int run(Display* d) {
    auto root = DefaultRootWindow(d);
    auto owner = XInternAtom(d, "_BOLIN_MINIMAL_TRACKPAD", False);
    auto previous = XGetSelectionOwner(d, owner);
    if (previous != None) {
        XMapRaised(d, previous);
        XFlush(d);
        return 0;
    }
    auto path = fs::path(g_get_user_data_dir()) / "minimal-trackpad";
    Receiver host(d, path);
    View ui(host);
    int screen = DefaultScreen(d);
    double factor =
        std::clamp(std::min(DisplayWidth(d, screen) / 1120., DisplayHeight(d, screen) / 810.), 1., 2.);
    int width = 540 * factor, height = 640 * factor;
    Window w = XCreateSimpleWindow(d, root, 0, 0, width, height, 0, 0, 0xf4f9ff);
    XSetSelectionOwner(d, owner, w, CurrentTime);
    XStoreName(d, w, "Minimal Trackpad");
    std::string title = "极简触控板";
    XChangeProperty(d, w, XInternAtom(d, "_NET_WM_NAME", False), XInternAtom(d, "UTF8_STRING", False), 8,
                    PropModeReplace, reinterpret_cast<const unsigned char*>(title.data()), title.size());
    XClassHint klass{const_cast<char*>("minimal-trackpad"), const_cast<char*>("MinimalTrackpad")};
    XSetClassHint(d, w, &klass);
    XSizeHints hints{};
    hints.flags = PMinSize | PAspect;
    hints.min_width = 378;
    hints.min_height = 448;
    hints.min_aspect.x = hints.max_aspect.x = 540;
    hints.min_aspect.y = hints.max_aspect.y = 640;
    XSetWMNormalHints(d, w, &hints);
    auto close = XInternAtom(d, "WM_DELETE_WINDOW", False);
    XSetWMProtocols(d, w, &close, 1);
    XSelectInput(d, w,
                 ExposureMask | StructureNotifyMask | PointerMotionMask | LeaveWindowMask |
                     ButtonPressMask | ButtonReleaseMask | KeyPressMask);
    Tray tray(d, w);
    XMapRaised(d, w);
    auto target = cairo_xlib_surface_create(d, w, DefaultVisual(d, screen), width, height);
    cairo_surface_t* buffer = nullptr;
    double last = now(), next = 0, scale = factor, ox = 0, oy = 0;
    bool visible = false;
    // Static screens only need a redraw on input, connection changes or expiring notices.
    Route lastRoute = Route::Off;
    bool lastKeyboard = false;
    double lastEvent = 0;
    while (ui.running && !interrupted) {
        for (int i = 0; i < 32 && g_main_context_pending(nullptr); i++)
            g_main_context_iteration(nullptr, false);
        for (int i = 0; i < 128 && XPending(d); ++i) {
            XEvent ev{};
            XNextEvent(d, &ev);
            auto find = [&](int x, int y) { return ui.pick(int((x - ox) / scale), int((y - oy) / scale)); };
            switch (ev.type) {
            case SelectionClear:
                ui.running = false;
                break;
            case Expose:
                break;
            case UnmapNotify:
                visible = false;
                ui.pressed.clear();
                break;
            case MapNotify:
                visible = true;
                break;
            case ConfigureNotify:
                width = ev.xconfigure.width;
                height = ev.xconfigure.height;
                cairo_xlib_surface_set_size(target, width, height);
                if (buffer) {
                    cairo_surface_destroy(buffer);
                    buffer = nullptr;
                }
                break;
            case LeaveNotify:
                ui.over.clear();
                break;
            case MotionNotify: {
                auto over = find(ev.xmotion.x, ev.xmotion.y);
                if (over == ui.over)
                    continue;
                ui.over = over;
                break;
            }
            case ButtonPress:
                if (ev.xbutton.button == 1)
                    ui.pressed = find(ev.xbutton.x, ev.xbutton.y);
                break;
            case ButtonRelease:
                if (ev.xbutton.button == 1) {
                    auto id = find(ev.xbutton.x, ev.xbutton.y);
                    if (!id.empty() && ui.pressed == id)
                        ui.click(id);
                    ui.pressed.clear();
                }
                break;
            case KeyPress:
                if (XLookupKeysym(&ev.xkey, 0) == XK_Escape)
                    ui.click("Home");
                break;
            case ClientMessage:
                if (Atom(ev.xclient.data.l[0]) == close)
                    XIconifyWindow(d, w, screen);
                break;
            default:
                continue;
            }
            next = 0;
        }
        if (!ui.running)
            break;
        host.tick();
        double t = now();
        if (host.input.owner.route != lastRoute || host.input.keyboard != lastKeyboard ||
            (host.input.keyboard && lastEvent != host.input.last && t - last >= 1. / 30))
            next = 0;
        if (visible && t >= next) {
            lastRoute = host.input.owner.route;
            lastKeyboard = host.input.keyboard;
            lastEvent = host.input.last;
            scale = std::min(width / 540., height / 640.);
            ox = (width - 540 * scale) / 2;
            oy = (height - 640 * scale) / 2;
            if (!buffer)
                buffer = cairo_image_surface_create(CAIRO_FORMAT_RGB24, width, height);
            auto cr = cairo_create(buffer);
            cairo_set_source_rgb(cr, .95, .97, .99);
            cairo_paint(cr);
            cairo_translate(cr, ox, oy);
            cairo_scale(cr, scale, scale);
            ui.render(cr, std::min(t - last, .25));
            cairo_destroy(cr);
            auto front = cairo_create(target);
            cairo_set_source_surface(front, buffer, 0, 0);
            cairo_paint(front);
            cairo_destroy(front);
            last = t;
            next = t + (ui.page != View::Main || lastRoute == Route::Off ? .5
                        : lastKeyboard                                   ? .12
                                                                         : 1. / 30);
        }
        XFlush(d);
        pollfd event{ConnectionNumber(d), POLLIN, 0};
        poll(&event, 1, host.links.empty() && !host.wireless ? 30 : 5);
    }
    if (buffer)
        cairo_surface_destroy(buffer);
    cairo_surface_destroy(target);
    XDestroyWindow(d, w);
    return 0;
}
} // namespace
int main(int argc, char** argv) {
    if (argc == 2 && !strcmp(argv[1], "--version")) {
        puts("Minimal Trackpad Linux 1.0 (136)");
        return 0;
    }
    signal(SIGPIPE, SIG_IGN);
    signal(SIGINT, interrupt);
    signal(SIGTERM, interrupt);
    try {
        g_set_prgname("minimal-trackpad");
        std::unique_ptr<Display, decltype(&XCloseDisplay)> display(XOpenDisplay(nullptr), XCloseDisplay);
        require(bool(display), "Please start from a graphical Linux session (X11 or XWayland).");
        return run(display.get());
    } catch (const std::exception& e) {
        fprintf(stderr, "Minimal Trackpad: %s\n", e.what());
        return 1;
    }
}
