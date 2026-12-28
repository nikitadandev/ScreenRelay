package local.screenrelay.tv;

import java.io.*;
import java.net.*;
import java.nio.file.*;

public final class Receive {
    // CLI integration fixture for the actual Android receiver handshake and packet reader.
    public static void main(String[] args) throws Exception {
        if (args.length < 2) throw new IllegalArgumentException("HOST PORT [OUTPUT_DIRECTORY]");
        Path dir = args.length >= 3 ? Files.createDirectories(Paths.get(args[2])) : null;
        try (Socket s = new Socket();
             OutputStream video = dir == null ? null : Files.newOutputStream(dir.resolve("video.h264"));
             OutputStream audio = dir == null ? null : Files.newOutputStream(dir.resolve("audio.pcm"))) {
            s.setTcpNoDelay(true);
            s.connect(new InetSocketAddress(args[0], Integer.parseInt(args[1])), 6000);
            s.setSoTimeout(75000);
            Wire wire = new Wire(new BufferedInputStream(s.getInputStream(), 65536), s.getOutputStream());
            System.out.println(wire.code);
            System.out.flush();
            int[] counts = new int[6];
            try {
                while (true) {
                    Wire.Packet packet = wire.read();
                    if (counts[packet.type]++ == 0) {
                        System.out.printf("type %d, pts %d, payload %d bytes%n",
                                packet.type, packet.micros, packet.bytes.length - Wire.HEADER);
                    }
                    if (packet.type == Wire.CONFIG) {
                        Wire.Format f = new Wire.Format(packet);
                        System.out.println(f.width + "x" + f.height + " @ " + f.fps + " audio=" + f.audio);
                    }
                    if (packet.type == Wire.MESSAGE) System.out.println(packet.message());
                    OutputStream out = packet.type == Wire.AUDIO ? audio :
                        (packet.type == Wire.SYNC || packet.type == Wire.VIDEO) ? video : null;
                    if (out != null) out.write(packet.bytes, Wire.HEADER, packet.bytes.length - Wire.HEADER);
                }
            } catch (EOFException e) {
                System.out.println("EOF " + java.util.Arrays.toString(counts));
            }
        }
    }
}
