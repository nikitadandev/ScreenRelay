package local.screenrelay.tv;

import android.content.Context;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.os.Handler;
import android.os.Looper;
import java.net.InetSocketAddress;
import java.util.ArrayDeque;
import java.util.LinkedHashMap;
import java.util.Map;

/** Serial NSD resolution also works on older TVs allowing only one lookup at once. */
@SuppressWarnings("deprecation")
final class Discovery implements NsdManager.DiscoveryListener {
    interface Listener {
        void changed(Map<String, InetSocketAddress> entries);
    }

    private final NsdManager nsd;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final Listener listener;
    private boolean running;
    private final Map<String, InetSocketAddress> services = new LinkedHashMap<>();
    private final Map<String, NsdServiceInfo> known = new LinkedHashMap<>();
    private final ArrayDeque<NsdServiceInfo> pending = new ArrayDeque<>();
    private boolean resolving;

    Discovery(Context context, Listener listener) {
        this.listener = listener;
        nsd = (NsdManager) context.getSystemService(Context.NSD_SERVICE);
    }

    void start() {
        if (nsd == null) return;
        try {
            running = true;
            nsd.discoverServices("_screenrelay._tcp.", NsdManager.PROTOCOL_DNS_SD, this);
        } catch (RuntimeException unavailable) {
            running = false;  // IP entry remains available on vendor builds without NSD.
        }
    }

    void stop() {
        if (running) {
            running = false;
            try { nsd.stopServiceDiscovery(this); } catch (RuntimeException ignored) {}
        }
        ui.removeCallbacksAndMessages(null);
    }

    @Override public void onServiceFound(NsdServiceInfo info) {
        ui.post(() -> {
            String name = info.getServiceName();
            if (!running || name == null || known.size() >= 32) return;
            known.put(name, info);
            pending.offer(info);
            resolveNext();
        });
    }

    private void resolveNext() {
        if (!running || resolving) return;
        while (!pending.isEmpty()) {
            NsdServiceInfo request = pending.remove();
            String name = request.getServiceName();
            if (known.get(name) != request) continue;
            try {
                resolving = true;
                nsd.resolveService(request, new NsdManager.ResolveListener() {
                    @Override public void onResolveFailed(NsdServiceInfo info, int error) {
                        ui.post(() -> {
                            resolving = false;
                            if (running && known.get(name) == request && error == NsdManager.FAILURE_ALREADY_ACTIVE) {
                                ui.postDelayed(() -> { pending.offer(request); resolveNext(); }, 900);
                            }
                            resolveNext();
                        });
                    }
                    @Override public void onServiceResolved(NsdServiceInfo info) {
                        ui.post(() -> {
                            resolving = false;
                            int port = info.getPort();
                            if (running && known.get(name) == request && info.getHost() != null
                                    && port > 0 && port <= 65535) {
                                services.put(name, new InetSocketAddress(info.getHost(), port));
                                listener.changed(services);
                            }
                            resolveNext();
                        });
                    }
                });
                return;
            } catch (RuntimeException ignored) {
                resolving = false;
            }
        }
    }

    @Override public void onServiceLost(NsdServiceInfo info) {
        ui.post(() -> {
            if (!running) return;
            known.remove(info.getServiceName());
            if (services.remove(info.getServiceName()) != null) listener.changed(services);
        });
    }

    @Override public void onStartDiscoveryFailed(String type, int error) { ui.post(this::stop); }
    @Override public void onDiscoveryStarted(String type) {}
    @Override public void onDiscoveryStopped(String type) {}
    @Override public void onStopDiscoveryFailed(String type, int code) {}
}
