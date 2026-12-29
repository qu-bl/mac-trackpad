package io.bolin.trackpadusb;

import android.content.Context;
import android.graphics.*;
import android.os.Build;
import android.util.TypedValue;
import android.view.*;
import android.widget.*;

/** The same dark, responsive composition and type scale as the USB connection page.
 * Lives outside the WebView so no pad input can reach the page while sharing. */
final class MirrorNotice extends FrameLayout {
    private final LinearLayout group, copy;
    private final Image icon;
    private final TextView title, detail, stop;
    private final float density;
    private int dp(float value) { return Math.round(density * value); }

    MirrorNotice(Context context, Runnable endSession) {
        super(context);
        density = getResources().getDisplayMetrics().density;
        setBackgroundColor(Color.BLACK);
        setClickable(true);
        group = new LinearLayout(context);
        group.setGravity(Gravity.CENTER);
        addView(group, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER));
        icon = new Image(context);
        group.addView(icon, 0, 0);
        copy = new LinearLayout(context);
        copy.setGravity(Gravity.CENTER);
        copy.setOrientation(LinearLayout.VERTICAL);
        copy.setContentDescription("处于镜像模式中，无法使用触摸板和键盘。");
        copy.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
        group.addView(copy, LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT);
        title = label("处于镜像模式中", Color.WHITE);
        title.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        title.setShadowLayer(dp(11), 0, 0, 0x94ffffff);
        title.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        detail = label("无法使用触摸板和键盘。", 0xb8ffffff);
        detail.setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        detail.setPadding(0, dp(13), 0, 0);
        copy.addView(title);
        copy.addView(detail);
        // Keep a local, accessible exit even if notification permission is off.
        stop = label("停止镜像", 0xadffffff);
        stop.setTextSize(15);
        stop.setMinHeight(dp(48));
        stop.setPadding(dp(20), 0, dp(20), 0);
        stop.setOnClickListener(v -> endSession.run());
        stop.setFocusable(true);
        addView(stop, new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT,
                                       Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL));
        setOnApplyWindowInsetsListener((v, insets) -> {
            if (Build.VERSION.SDK_INT >= 30) {
                Insets safe = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
                setPadding(safe.left, safe.top, safe.right, safe.bottom);
            } else {
                setPadding(insets.getSystemWindowInsetLeft(), insets.getSystemWindowInsetTop(),
                           insets.getSystemWindowInsetRight(), insets.getSystemWindowInsetBottom());
            }
            return insets;
        });
    }

    private TextView label(String text, int color) {
        TextView v = new TextView(getContext());
        v.setText(text);
        v.setGravity(Gravity.CENTER);
        v.setIncludeFontPadding(false);
        v.setTextColor(color);
        return v;
    }

    @Override protected void onMeasure(int widthSpec, int heightSpec) {
        int w = MeasureSpec.getSize(widthSpec) - getPaddingLeft() - getPaddingRight();
        int h = MeasureSpec.getSize(heightSpec) - getPaddingTop() - getPaddingBottom();
        boolean wide = w > h && w >= dp(430);
        group.setOrientation(wide ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
        int gap = dp(wide ? 25 : 13);
        int iw = Math.max(0, Math.min(wide ? dp(148) : dp(196), Math.round(w * .60f)));
        iw = Math.min(iw, Math.max(0, Math.round((h - dp(wide ? 100 : 188)) * (214f / 116))));
        LinearLayout.LayoutParams art = (LinearLayout.LayoutParams) icon.getLayoutParams();
        art.width = iw;
        art.height = Math.round(iw * (116f / 214));
        art.setMargins(0, 0, wide ? gap : 0, wide ? 0 : gap);
        int room = Math.max(dp(100), w - dp(40) - (wide ? iw + gap : 0));
        float sp = getResources().getDisplayMetrics().scaledDensity;
        float size = wide ? (h <= dp(336) ? 25 : 30) : Math.max(24, Math.min(35, w / density * .087f));
        title.setTextSize(TypedValue.COMPLEX_UNIT_PX, Math.min(size * sp, room / 7.3f));
        detail.setTextSize(TypedValue.COMPLEX_UNIT_PX, Math.min((h <= dp(460) ? 15 : 17) * sp, room / 10.5f));
        super.onMeasure(widthSpec, heightSpec);
    }

    private static final class Image extends View {
        private final Paint pen = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Shader glass = new LinearGradient(25, 6, 131, 103,
                new int[]{0xff414141, 0xff242424, 0xff111111}, null, Shader.TileMode.CLAMP);
        private final Shader edge = new LinearGradient(21, 0, 186, 98,
                new int[]{0xffffffff, 0xff999999, 0xffe5e5e5}, null, Shader.TileMode.CLAMP);
        Image(Context context) {
            super(context);
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        }
        private void surface(Canvas c, float l, float t, float r, float b, float radius, int color, Shader grad) {
            pen.setStyle(Paint.Style.FILL);
            pen.setColor(color);
            pen.setShader(grad);
            c.drawRoundRect(l, t, r, b, radius, radius, pen);
            pen.setShader(null);
        }
        private void outline(Canvas c, float l, float t, float r, float b, float radius, float width) {
            pen.setStyle(Paint.Style.STROKE);
            pen.setStrokeWidth(width);
            pen.setColor(Color.WHITE);
            pen.setShader(edge);
            c.drawRoundRect(l, t, r, b, radius, radius, pen);
            pen.setShader(null);
        }
        @Override protected void onDraw(Canvas c) {
            c.scale(getWidth()/214f, getHeight()/116f);
            surface(c, 88, 82, 104, 99, 2, 0xff676767, null);
            surface(c, 70, 98, 122, 101, 1.5f, Color.WHITE, edge);
            surface(c, 24, 10, 168, 85, 8, Color.WHITE, glass);
            outline(c, 24, 10, 168, 85, 8, 2.6f);
            surface(c, 139, 33, 191, 112, 12, Color.BLACK, null);
            surface(c, 144, 38, 186, 108, 8, Color.WHITE, glass);
            outline(c, 144, 38, 186, 108, 8, 2.6f);
            surface(c, 159, 42, 171, 45, 1.5f, 0xff9a9a9a, null);
            surface(c, 157, 102, 173, 104, 1, 0xffbbbbbb, null);
        }
    }
}
