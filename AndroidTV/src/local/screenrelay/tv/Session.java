package local.screenrelay.tv;

import android.content.Context;
import android.view.Surface;

import java.io.BufferedInputStream;
import java.io.EOFException;
import java.io.IOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.security.GeneralSecurityException;

final class Session extends Thread implements Playback.Events {
    interface Listener {
        void pairing(Session session, String code);
        void playing(Session session, Wire.Format format);
        void ended(Session session, String reason);
    }

    private final Context context;
    private final InetSocketAddress endpoint;
    private final Surface surface;
    private final Listener listener;
    private final Socket socket = new Socket();
    private volatile String decoderError;
    private volatile boolean stopped;
    private Wire.Format format;

    Session(Context context, InetSocketAddress endpoint, Surface surface, Listener listener) {
        super("ScreenRelay-stream");
        this.context = context.getApplicationContext();
        this.endpoint = endpoint;
        this.surface = surface;
        this.listener = listener;
    }

    private String transfer() throws GeneralSecurityException, IOException {
        InetAddress localPeer;
        try {
            localPeer = Lan.bind(context, socket, endpoint.getAddress());
        } catch (IOException | RuntimeException e) {
            return "Подключите Mac и телевизор к одной локальной сети Wi-Fi или Ethernet.";
        }
        socket.setTcpNoDelay(true);
        socket.connect(new InetSocketAddress(localPeer, endpoint.getPort()), 5500);
        socket.setSoTimeout(7000);
        Wire receiver = new Wire(new BufferedInputStream(socket.getInputStream(), 65536),
                socket.getOutputStream());
        listener.pairing(this, receiver.code);
        socket.setSoTimeout(75000);
        Wire.Packet config;
        do { config = receiver.read(); } while (config.type == Wire.PING);
        if (config.type == Wire.MESSAGE) return "Mac отменил подключение.";
        format = new Wire.Format(config);
        socket.setSoTimeout(12000);
        try (Playback player = new Playback(context, format, surface, this)) {
            while (!stopped) {
                Wire.Packet packet = receiver.read();
                if (packet.type == Wire.MESSAGE) break;
                player.push(packet);
            }
        } catch (IllegalStateException | IllegalArgumentException | UnsupportedOperationException issue) {
            return "Не удалось запустить звук. Попробуйте отключить звук в ScreenRelay на Mac.";
        }
        return "Трансляция завершена.";
    }

    @Override public void run() {
        String result;
        try {
            result = transfer();
        } catch (GeneralSecurityException error) {
            result = "Не удалось проверить соединение. Обновите ScreenRelay на обоих устройствах.";
        } catch (SocketTimeoutException error) {
            result = "Mac не ответил вовремя. Повторите подключение.";
        } catch (EOFException error) {
            result = format == null ? "Mac отменил подключение или уже занят." : "Трансляция завершена.";
        } catch (IOException | RuntimeException error) {
            result = format == null ? "Нет соединения. Проверьте адрес и запустите ScreenRelay на Mac."
                    : "Связь с Mac прервалась. Повторите подключение.";
        } finally {
            disconnect();
        }
        if (!stopped) listener.ended(this, decoderError == null ? result : decoderError);
    }

    @Override public void firstFrame() { listener.playing(this, format); }

    @Override public void decoderFailed() {
        decoderError = "Телевизор не смог воспроизвести видео. Выберите меньшее разрешение на Mac.";
        disconnect();
    }

    private void disconnect() {
        try { socket.close(); } catch (IOException ignored) {}
    }

    void cancel() {
        stopped = true;
        disconnect();
    }
}
