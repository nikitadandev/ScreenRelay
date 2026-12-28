package local.screenrelay.tv;

import java.io.DataInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.math.BigInteger;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.MessageDigest;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.ECPoint;
import java.security.spec.ECPublicKeySpec;
import java.util.Arrays;
import java.util.Locale;
import javax.crypto.Cipher;
import javax.crypto.KeyAgreement;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/** The receiver half of SRL1. This class has no Android dependencies. */
final class Wire {
    static final int HEADER = 9;
    static final int CONFIG = 0, SYNC = 1, VIDEO = 2, AUDIO = 3, PING = 4, MESSAGE = 5;
    private static final byte[] MAGIC = { 'S', 'R', 'L', '1' };

    static final class Packet {
        final int type;
        final long micros;
        final byte[] bytes;

        Packet(byte[] plain) throws IOException {
            bytes = plain;
            ByteBuffer input = ByteBuffer.wrap(plain);
            type = input.get() & 255;
            micros = input.getLong();
            int len = plain.length - HEADER;
            if (micros < 0 || type > MESSAGE ||
                    (type == CONFIG && len != 6) ||
                    ((type == SYNC || type == VIDEO) && len < 4) ||
                    (type == AUDIO && (len == 0 || len % 4 != 0 || len > 192000)) ||
                    (type == PING && len != 0) || (type == MESSAGE && len > 1024)) {
                throw new IOException("Повреждён пакет трансляции");
            }
        }

        String message() {
            return new String(bytes, HEADER, bytes.length - HEADER, StandardCharsets.UTF_8);
        }
    }

    static final class Format {
        final int width, height, fps;
        final boolean audio;

        Format(Packet packet) throws IOException {
            if (packet.type != CONFIG) throw new IOException("Нет описания трансляции");
            ByteBuffer input = ByteBuffer.wrap(packet.bytes, HEADER, 6);
            width = input.getShort() & 0xffff;
            height = input.getShort() & 0xffff;
            fps = input.get() & 255;
            int mode = input.get() & 255;
            if (width < 16 || height < 16 || width > 4096 || height > 4096
                    || fps < 1 || fps > 120 || mode > 1) {
                throw new IOException("Неподдерживаемый формат трансляции");
            }
            audio = mode == 1;
        }
    }

    private final DataInputStream input;
    private final Cipher cipher;
    private final SecretKeySpec key;
    final String code;
    private long counter;

    private static byte[] hash(byte[]... parts) throws GeneralSecurityException {
        MessageDigest sha = MessageDigest.getInstance("SHA-256");
        for (byte[] part : parts) sha.update(part);
        return sha.digest();
    }

    private static void writeCoordinate(byte[] into, int position, BigInteger coordinate) {
        byte[] raw = coordinate.toByteArray();
        int n = Math.min(32, raw.length);
        System.arraycopy(raw, raw.length - n, into, position + 32 - n, n);
    }

    Wire(InputStream fromMac, OutputStream toMac) throws IOException, GeneralSecurityException {
        input = new DataInputStream(fromMac);
        KeyPairGenerator generator = KeyPairGenerator.getInstance("EC");
        generator.initialize(new ECGenParameterSpec("secp256r1"));
        KeyPair pair = generator.generateKeyPair();
        ECPublicKey pub = (ECPublicKey) pair.getPublic();
        byte[] client = new byte[65];
        client[0] = 4;
        writeCoordinate(client, 1, pub.getW().getAffineX());
        writeCoordinate(client, 33, pub.getW().getAffineY());

        // Commit to our public key before the other endpoint reveals its key.
        toMac.write(MAGIC);
        toMac.write(hash(client));
        toMac.flush();
        byte[] magic = new byte[4];
        input.readFully(magic);
        if (!Arrays.equals(magic, MAGIC)) throw new IOException("Проверьте версию ScreenRelay");
        byte[] server = new byte[65];
        input.readFully(server);
        if (server[0] != 4) throw new GeneralSecurityException("Unexpected key format");
        ECPoint point = new ECPoint(new BigInteger(1, Arrays.copyOfRange(server, 1, 33)),
                new BigInteger(1, Arrays.copyOfRange(server, 33, 65)));
        ECPublicKeySpec spec = new ECPublicKeySpec(point, pub.getParams());
        KeyAgreement ecdh = KeyAgreement.getInstance("ECDH");
        ecdh.init(pair.getPrivate());
        ecdh.doPhase(KeyFactory.getInstance("EC").generatePublic(spec), true);
        byte[] secret = ecdh.generateSecret();
        byte[] material = hash("SRL1-key".getBytes(StandardCharsets.US_ASCII),
                secret, client, server);
        Arrays.fill(secret, (byte) 0);
        key = new SecretKeySpec(material, "AES");
        cipher = Cipher.getInstance("AES/GCM/NoPadding");
        byte[] check = hash("SRL1-code".getBytes(StandardCharsets.US_ASCII), material);
        Arrays.fill(material, (byte) 0);
        long number = ByteBuffer.wrap(check).getInt() & 0xffffffffL;
        code = String.format(Locale.US, "%06d", number % 1000000L);
        toMac.write(client);
        toMac.flush();
    }

    Packet read() throws IOException, GeneralSecurityException {
        int length = input.readInt();
        if (length < HEADER + 16 || length > 8 * 1024 * 1024) {
            throw new IOException("Некорректный размер пакета");
        }
        byte[] sealed = new byte[length];
        input.readFully(sealed);
        byte[] nonce = ByteBuffer.allocate(12).putInt(0).putLong(counter++).array();
        cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, nonce));
        return new Packet(cipher.doFinal(sealed));
    }
}
