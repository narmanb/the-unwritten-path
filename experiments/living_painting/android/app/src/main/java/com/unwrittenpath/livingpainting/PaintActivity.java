package com.unwrittenpath.livingpainting;

import android.app.NativeActivity;
import android.graphics.Insets;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;

/**
 * Thin shell around NativeActivity: the Rust library does all rendering and
 * input. Java only handles immersive mode and reports safe-area insets.
 */
public class PaintActivity extends NativeActivity {
    static {
        System.loadLibrary("living_painting");
    }

    private static native void nativeSetInsets(int left, int top, int right, int bottom);
    private static native boolean nativeWantsImmersive();

    private final Handler handler = new Handler(Looper.getMainLooper());
    private boolean immersive = false;

    private final Runnable poll = new Runnable() {
        @Override
        public void run() {
            boolean want = nativeWantsImmersive();
            if (want != immersive) {
                applyImmersive(want);
            }
            handler.postDelayed(this, 400);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        View decor = getWindow().getDecorView();
        decor.setOnApplyWindowInsetsListener((v, insets) -> {
            reportInsets(insets);
            return v.onApplyWindowInsets(insets);
        });
        applyImmersive(true);
    }

    @Override
    protected void onResume() {
        super.onResume();
        handler.postDelayed(poll, 400);
    }

    @Override
    protected void onPause() {
        handler.removeCallbacks(poll);
        super.onPause();
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) {
            applyImmersive(immersive);
        }
    }

    private void applyImmersive(boolean on) {
        immersive = on;
        View decor = getWindow().getDecorView();
        if (Build.VERSION.SDK_INT >= 30) {
            WindowInsetsController c = getWindow().getInsetsController();
            if (c != null) {
                if (on) {
                    c.hide(WindowInsets.Type.systemBars());
                    c.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
                } else {
                    c.show(WindowInsets.Type.systemBars());
                }
            }
        } else {
            int flags = View.SYSTEM_UI_FLAG_LAYOUT_STABLE | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN;
            if (on) {
                flags |= View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY;
            }
            decor.setSystemUiVisibility(flags);
        }
        decor.requestApplyInsets();
    }

    private void reportInsets(WindowInsets insets) {
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                int types = WindowInsets.Type.displayCutout();
                if (!immersive) {
                    types |= WindowInsets.Type.systemBars();
                }
                Insets i = insets.getInsets(types);
                nativeSetInsets(i.left, i.top, i.right, i.bottom);
            } else if (Build.VERSION.SDK_INT >= 28 && insets.getDisplayCutout() != null) {
                android.view.DisplayCutout d = insets.getDisplayCutout();
                nativeSetInsets(d.getSafeInsetLeft(), d.getSafeInsetTop(), d.getSafeInsetRight(), d.getSafeInsetBottom());
            } else {
                nativeSetInsets(0, 0, 0, 0);
            }
        } catch (Throwable t) {
            // insets are cosmetic; never crash for them
        }
    }
}
