package local.screenrelay.tv;

import android.app.Activity;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.media.AudioManager;
import android.os.Bundle;
import android.text.TextUtils;
import android.util.DisplayMetrics;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.util.Map;

@SuppressWarnings("deprecation")
public final class MainActivity extends Activity implements Session.Listener {
    private static final int PORT = 47638;
    private static final int NAVY = 0xff0c1726, MINT = 0xff64e7c4;
    private static final int WHITE = 0xfff5faff, MUTED = 0xffb1c2d5;
    private enum Page { HOME, MANUAL, PAIR, VIDEO }
    private Page page = Page.HOME;
    private float scale;
    private SurfaceView video;
    private FrameLayout menu;
    private Discovery discovery;
    private Session session;
    private String address = "";
    private TextView input, warning;
    private boolean fresh;
    private boolean started;

    private int px(float n) { return Math.round(n * scale); }

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        setVolumeControlStream(AudioManager.STREAM_MUSIC);
        immersive();
        DisplayMetrics display = new DisplayMetrics();
        getWindowManager().getDefaultDisplay().getRealMetrics(display);
        scale = Math.min(display.widthPixels / 960f, display.heightPixels / 540f);
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);
        video = new SurfaceView(this);
        root.addView(video, new FrameLayout.LayoutParams(px(960), px(540), Gravity.CENTER));
        video.getHolder().addCallback(new SurfaceHolder.Callback() {
            @Override public void surfaceCreated(SurfaceHolder holder) {}
            @Override public void surfaceChanged(SurfaceHolder holder, int format, int w, int h) {}
            @Override public void surfaceDestroyed(SurfaceHolder holder) {
                if (session != null) home(null);
            }
        });
        FrameLayout background = new FrameLayout(this);
        background.setBackgroundColor(NAVY);
        menu = new FrameLayout(this);
        background.addView(menu, new FrameLayout.LayoutParams(px(960), px(540), Gravity.CENTER));
        root.addView(background);
        setContentView(root);
    }

    private void immersive() {
        getWindow().getDecorView().setSystemUiVisibility(
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY | View.SYSTEM_UI_FLAG_LAYOUT_STABLE |
                View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_FULLSCREEN |
                View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN);
    }

    @Override public void onWindowFocusChanged(boolean focused) {
        super.onWindowFocusChanged(focused);
        if (focused) immersive();
    }

    @Override protected void onStart() {
        super.onStart();
        started = true;
        home(null);
    }

    @Override protected void onStop() {
        started = false;
        closeSession();
        stopDiscovery();
        super.onStop();
    }

    private void stopDiscovery() {
        if (discovery != null) discovery.stop();
        discovery = null;
    }

    private void closeSession() {
        if (session != null) session.cancel();
        session = null;
        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    }

    private <T extends View> T place(T child, int x, int y, int w, int h) {
        FrameLayout.LayoutParams params = new FrameLayout.LayoutParams(px(w), px(h));
        params.leftMargin = px(x);
        params.topMargin = px(y);
        menu.addView(child, params);
        return child;
    }

    private TextView label(String copy, int size, int color, boolean bold) {
        TextView view = new TextView(this);
        view.setText(copy);
        view.setTextSize(TypedValue.COMPLEX_UNIT_PX, px(size));
        view.setTextColor(color);
        view.setGravity(Gravity.CENTER_VERTICAL | Gravity.START);
        view.setTypeface(Typeface.create(bold ? "sans-serif-medium" : "sans-serif", Typeface.NORMAL));
        view.setIncludeFontPadding(false);
        view.setLineSpacing(px(3), 1f);
        return view;
    }

    private GradientDrawable box(int color, int stroke) {
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(color);
        shape.setCornerRadius(px(11));
        shape.setStroke(Math.max(1, px(1)), stroke);
        return shape;
    }

    private void highlight(TextView item, boolean focus) {
        item.setTextColor(focus ? NAVY : WHITE);
        item.setBackground(box(focus ? MINT : 0xff192b40, focus ? MINT : 0xff31465f));
    }

    private TextView button(String copy, Runnable action) {
        TextView item = label(copy, 17, WHITE, true);
        item.setId(View.generateViewId());
        item.setGravity(Gravity.CENTER);
        item.setFocusable(true);
        item.setSingleLine();
        item.setEllipsize(TextUtils.TruncateAt.END);
        item.setPadding(px(12), 0, px(12), 0);
        item.setOnClickListener(v -> action.run());
        item.setOnFocusChangeListener((v, focus) -> highlight(item, focus));
        highlight(item, false);
        return item;
    }

    private void panel(Page next) {
        page = next;
        menu.removeAllViews();
        ((View) menu.getParent()).setVisibility(View.VISIBLE);
        ImageView icon = place(new ImageView(this), 50, 29, 46, 46);
        icon.setImageResource(R.drawable.icon);
        place(label("ScreenRelay", 21, WHITE, true), 101, 30, 260, 44);
        TextView tv = place(label("Android TV", 15, MUTED, false), 713, 30, 188, 44);
        tv.setGravity(Gravity.CENTER_VERTICAL | Gravity.END);
        if (page != Page.MANUAL) place(new Artwork(this), 502, 82, 400, 360);
    }

    private void home(String info) {
        closeSession();
        stopDiscovery();
        if (!started) return;
        panel(Page.HOME);
        place(label("Выберите Mac", 36, WHITE, true), 59, 100, 430, 52);
        place(label("На Mac нажмите «Подготовить трансляцию».\nОба устройства должны быть в одной сети.", 17,
                MUTED, false), 60, 154, 429, 64);
        place(label("ДОСТУПНЫЕ УСТРОЙСТВА", 12, MINT, true), 61, 233, 409, 24);

        ScrollView scroll = place(new ScrollView(this), 59, 266, 419, 105);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setFocusable(false);
        LinearLayout rows = new LinearLayout(this);
        rows.setOrientation(LinearLayout.VERTICAL);
        scroll.addView(rows);
        TextView searching = place(label("Ищем Mac в локальной сети…", 16, MUTED, false),
                60, 268, 416, 48);
        TextView manual = place(button("Ввести IP-адрес", this::manual), 59, 387, 419, 50);
        manual.requestFocus();
        if (info != null) place(label(info, 15, 0xffffce9c, false), 60, 447, 825, 53);

        discovery = new Discovery(this, devices -> {
            View previous = getCurrentFocus();
            Object selected = previous == null ? null : previous.getTag();
            boolean first = rows.getChildCount() == 0;
            rows.removeAllViews();
            searching.setVisibility(devices.isEmpty() ? View.VISIBLE : View.GONE);
            TextView target = null;
            for (Map.Entry<String, InetSocketAddress> entry : devices.entrySet()) {
                String name = entry.getKey();
                InetSocketAddress endpoint = entry.getValue();
                TextView select = button(name, () -> connect(endpoint));
                select.setTag(name);
                LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, px(48));
                params.bottomMargin = px(8);
                rows.addView(select, params);
                if (name.equals(selected) || (first && target == null)) target = select;
            }
            if (target != null) target.requestFocus();
            else manual.requestFocus();
        });
        discovery.start();
    }

    private void manual() {
        stopDiscovery();
        panel(Page.MANUAL);
        place(label("IP-адрес Mac", 36, WHITE, true), 59, 121, 437, 57);
        place(label("Введите цифры и точки с помощью пульта. Адрес указан в окне ScreenRelay на Mac.",
                17, MUTED, false), 60, 180, 421, 76);
        input = place(label("", 27, MINT, true), 59, 268, 421, 64);
        input.setTypeface(Typeface.MONOSPACE);
        input.setPadding(px(17), 0, 0, 0);
        input.setBackground(box(0xff101f33, 0xff3d6375));
        input.setHint("192.168.1.10");
        input.setHintTextColor(0xff74899f);
        address = getPreferences(MODE_PRIVATE).getString("last-ip", "");
        input.setText(address);
        warning = place(label("", 15, 0xffffce9c, false), 60, 337, 425, 54);
        fresh = true;
        TextView back = place(button("Назад", () -> home(null)), 59, 403, 175, 49);
        String[] keys = {"1","2","3","4","5","6","7","8","9",".","0","⌫"};
        TextView[] buttons = new TextView[keys.length];
        for (int i = 0; i < keys.length; ++i) {
            String key = keys[i];
            TextView b = button(key, () -> digit(key));
            b.setTextSize(TypedValue.COMPLEX_UNIT_PX, px(23));
            if (i == 11) b.setContentDescription("Удалить цифру");
            if (i % 3 == 0) b.setNextFocusLeftId(back.getId());
            buttons[i] = place(b, 544 + i % 3 * 122, 114 + i / 3 * 70, 111, 59);
        }
        TextView submit = place(button("Подключиться", this::submit), 544, 403, 355, 49);
        submit.setNextFocusUpId(buttons[10].getId());
        back.setNextFocusRightId(submit.getId());
        if (address.isEmpty()) buttons[0].requestFocus();
        else submit.requestFocus();
    }

    private void digit(String key) {
        if (key.equals("⌫")) {
            if (!address.isEmpty()) address = address.substring(0, address.length() - 1);
        } else {
            if (fresh) address = "";
            if (address.length() < 15) address += key;
        }
        fresh = false;
        warning.setText("");
        input.setText(address);
    }

    private void submit() {
        InetAddress ip = Lan.parse(address);
        if (ip == null) {
            warning.setText(R.string.invalid_address);
            return;
        }
        connect(new InetSocketAddress(ip, PORT));
    }

    @Override public boolean onKeyDown(int keyCode, KeyEvent event) {
        if (page == Page.MANUAL) {
            if (keyCode >= KeyEvent.KEYCODE_0 && keyCode <= KeyEvent.KEYCODE_9) {
                digit(String.valueOf(keyCode - KeyEvent.KEYCODE_0));
                return true;
            }
            if (keyCode == KeyEvent.KEYCODE_PERIOD || keyCode == KeyEvent.KEYCODE_DEL) {
                digit(keyCode == KeyEvent.KEYCODE_DEL ? "⌫" : ".");
                return true;
            }
        }
        return super.onKeyDown(keyCode, event);
    }

    private void connect(InetSocketAddress endpoint) {
        if (session != null) return;
        stopDiscovery();
        if (!video.getHolder().getSurface().isValid()) {
            home("Экран ещё не готов. Повторите подключение.");
            return;
        }
        if (page != Page.MANUAL) address = "";
        pair(null);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        session = new Session(this, endpoint, video.getHolder().getSurface(), this);
        session.start();
    }

    private void pair(String code) {
        panel(Page.PAIR);
        place(label(code == null ? "Подключение…" : "Сверьте код", 36, WHITE, true),
                59, 130, 437, 58);
        if (code != null) {
            TextView digits = place(label(code.substring(0, 3) + " " + code.substring(3), 58,
                    MINT, true), 53, 191, 442, 84);
            digits.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
            place(label("Подтвердите трансляцию на Mac, только если все шесть цифр совпадают.",
                    17, MUTED, false), 60, 285, 427, 67);
        }
        place(button("Отмена", () -> home(null)), 59, 385, 205, 50).requestFocus();
    }

    @Override public void pairing(Session client, String code) {
        runOnUiThread(() -> { if (client == session) pair(code); });
    }

    @Override public void playing(Session client, Wire.Format format) {
        runOnUiThread(() -> {
            if (client != session) return;
            if (!address.isEmpty()) getPreferences(MODE_PRIVATE).edit().putString("last-ip", address).apply();
            page = Page.VIDEO;
            ((View) menu.getParent()).setVisibility(View.GONE);
            immersive();
        });
    }

    @Override public void ended(Session client, String reason) {
        runOnUiThread(() -> { if (client == session) home(reason); });
    }

    @Override public void onBackPressed() {
        if (page == Page.HOME) super.onBackPressed();
        else home(null);
    }
}
