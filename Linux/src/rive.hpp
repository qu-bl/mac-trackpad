#pragma once
#include "rive/artboard.hpp"
#include "rive/animation/linear_animation_instance.hpp"
#include "rive/file.hpp"
#include "rive/factory.hpp"
#include "rive/renderer.hpp"
#include <cairo.h>
#include <map>
#include <vector>
#include <stdexcept>
#include "art.inc"

// Software raster adapter for the bundled, vector-only Rive scene.
namespace ui {
using namespace rive;
struct Path : RenderPath {
    RawPath r;
    FillRule rule = FillRule::nonZero;
    void rewind() override { r.rewind(); }
    void fillRule(FillRule x) override { rule = x; }
    void addRenderPath(const RenderPath* p, const Mat2D& m) override {
        r.addPath(static_cast<const Path*>(p)->r, &m);
    }
    void addRenderPathBackwards(const RenderPath* p, const Mat2D& m) override {
        r.addPathBackwards(static_cast<const Path*>(p)->r, &m);
    }
    void addRawPath(const RawPath& p) override { r.addPath(p); }
    void moveTo(float x, float y) override { r.moveTo(x, y); }
    void lineTo(float x, float y) override { r.lineTo(x, y); }
    void cubicTo(float a, float b, float c, float d, float x, float y) override {
        r.cubicTo(a, b, c, d, x, y);
    }
    void close() override { r.close(); }
    void apply(cairo_t* cr) {
        cairo_new_path(cr);
        cairo_set_fill_rule(cr,
                            rule == FillRule::evenOdd ? CAIRO_FILL_RULE_EVEN_ODD : CAIRO_FILL_RULE_WINDING);
        for (auto [verb, p] : r) {
            switch (verb) {
            case PathVerb::move:
                cairo_move_to(cr, p[0].x, p[0].y);
                break;
            case PathVerb::line:
                cairo_line_to(cr, p[1].x, p[1].y);
                break;
            case PathVerb::quad:
                cairo_curve_to(cr, (p[0].x + 2 * p[1].x) / 3, (p[0].y + 2 * p[1].y) / 3,
                               (p[2].x + 2 * p[1].x) / 3, (p[2].y + 2 * p[1].y) / 3, p[2].x, p[2].y);
                break;
            case PathVerb::cubic:
                cairo_curve_to(cr, p[1].x, p[1].y, p[2].x, p[2].y, p[3].x, p[3].y);
                break;
            case PathVerb::close:
                cairo_close_path(cr);
                break;
            }
        }
    }
};
struct Gradient : RenderShader {
    cairo_pattern_t* p;
    Gradient(cairo_pattern_t* value, const ColorInt* colors, const float* stops, size_t count) : p(value) {
        for (size_t i = 0; i < count; i++) {
            auto c = colors[i];
            cairo_pattern_add_color_stop_rgba(p, stops[i], colorRed(c) / 255., colorGreen(c) / 255.,
                                              colorBlue(c) / 255., colorAlpha(c) / 255.);
        }
        cairo_pattern_set_extend(p, CAIRO_EXTEND_PAD);
    }
    ~Gradient() override { cairo_pattern_destroy(p); }
};
struct Paint : RenderPaint {
    ColorInt col = 0;
    rcp<RenderShader> gradient;
    RenderPaintStyle style_ = RenderPaintStyle::fill;
    float line = 1;
    void style(RenderPaintStyle v) override { style_ = v; }
    void color(ColorInt v) override { col = v; }
    void thickness(float v) override { line = v; }
    void join(StrokeJoin) override {}
    void cap(StrokeCap) override {}
    void blendMode(BlendMode) override {}
    void shader(rcp<RenderShader> s) override { gradient = std::move(s); }
    void invalidateStroke() override {}
};
struct Panel : Factory, Renderer {
    cairo_t* cr = nullptr;
    std::vector<float> opacity{1};
    rcp<File> file;
    std::map<std::string, std::unique_ptr<ArtboardInstance>> boards;
    std::unique_ptr<LinearAnimationInstance> breath;
    Panel() {
        file = File::import({kArt, sizeof(kArt)}, this);
        if (!file)
            throw std::runtime_error("Cannot import TouchPad.riv");
        breath = art("Signal").animationNamed("Breathe");
        if (!breath)
            throw std::runtime_error("Missing Breathe animation");
    }
    rcp<RenderBuffer> makeRenderBuffer(RenderBufferType, RenderBufferFlags, size_t) override {
        return nullptr;
    }
    rcp<RenderImage> decodeImage(Span<const uint8_t>) override { return nullptr; }
    rcp<RenderShader> makeLinearGradient(float x, float y, float u, float v, const ColorInt* c,
                                         const float* s, size_t n) override {
        return make_rcp<Gradient>(cairo_pattern_create_linear(x, y, u, v), c, s, n);
    }
    rcp<RenderShader> makeRadialGradient(float x, float y, float r, const ColorInt* c, const float* s,
                                         size_t n) override {
        return make_rcp<Gradient>(cairo_pattern_create_radial(x, y, 0, x, y, r), c, s, n);
    }
    rcp<RenderPath> makeRenderPath(RawPath& r, FillRule rule) override {
        auto p = make_rcp<Path>();
        p->fillRule(rule);
        p->addRawPath(r);
        return p;
    }
    rcp<RenderPath> makeEmptyRenderPath() override { return make_rcp<Path>(); }
    rcp<RenderPaint> makeRenderPaint() override { return make_rcp<Paint>(); }
    void save() override {
        cairo_save(cr);
        opacity.push_back(opacity.back());
    }
    void restore() override {
        cairo_restore(cr);
        opacity.pop_back();
    }
    void modulateOpacity(float a) override { opacity.back() *= a; }
    void transform(const Mat2D& m) override {
        auto f = m.values();
        cairo_matrix_t t{f[0], f[1], f[2], f[3], f[4], f[5]};
        cairo_transform(cr, &t);
    }
    void drawPath(RenderPath* path, RenderPaint* paint) override {
        auto& p = *static_cast<Paint*>(paint);
        static_cast<Path*>(path)->apply(cr);
        auto c = p.col;
        bool fade = p.gradient && opacity.back() != 1;
        if (fade)
            cairo_push_group(cr);
        if (p.gradient)
            cairo_set_source(cr, static_cast<Gradient*>(p.gradient.get())->p);
        else
            cairo_set_source_rgba(cr, colorRed(c) / 255., colorGreen(c) / 255., colorBlue(c) / 255.,
                                  colorAlpha(c) * opacity.back() / 255.);
        if (p.style_ == RenderPaintStyle::fill)
            cairo_fill(cr);
        else {
            cairo_set_line_width(cr, p.line);
            cairo_stroke(cr);
        }
        if (fade) {
            cairo_pop_group_to_source(cr);
            cairo_paint_with_alpha(cr, opacity.back());
        }
    }
    void clipPath(RenderPath* path) override {
        static_cast<Path*>(path)->apply(cr);
        cairo_clip(cr);
    }
    void drawImage(const RenderImage*, ImageSampler, BlendMode, float) override {}
    void drawImageMesh(const RenderImage*, ImageSampler, rcp<RenderBuffer>, rcp<RenderBuffer>,
                       rcp<RenderBuffer>, uint32_t, uint32_t, BlendMode, float) override {}
    ArtboardInstance& art(const std::string& id) {
        auto& a = boards[id];
        if (!a) {
            a = file->artboardNamed(id);
            if (!a)
                throw std::runtime_error("Missing Rive artboard: " + id);
            a->advance(0);
        }
        return *a;
    }
    void put(const std::string& id, float x, float y, float w = 0, float h = 0, float alpha = 1) {
        if (alpha <= 0)
            return;
        auto& a = art(id);
        save();
        translate(x, y);
        if (w > 0)
            scale(w / a.width(), h > 0 ? h / a.height() : w / a.width());
        modulateOpacity(alpha);
        a.draw(this);
        restore();
    }
    void center(const std::string& id, float x, float y, float alpha = 1) {
        auto& a = art(id);
        put(id, x - a.width() / 2, y - a.height() / 2, 0, 0, alpha);
    }
    void animate(float dt) {
        breath->advance(dt);
        breath->apply();
        art("Signal").advance(dt);
    }
};
} // namespace ui
