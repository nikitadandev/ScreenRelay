package local.screenrelay.tv;

import android.content.Context;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioTimestamp;
import android.media.AudioTrack;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaFormat;
import android.os.Build;
import android.view.Surface;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.TimeUnit;

/** Network thread feeds audio and bounded video queue. A single worker owns MediaCodec. */
@SuppressWarnings("deprecation")
final class Playback implements AutoCloseable {
    interface Events {
        void firstFrame();
        void decoderFailed();
    }

    private static final String AVC = "video/avc";
    private static final int RATE = 48000;
    private static final long NS = 1_000_000_000L;
    private final Wire.Format format;
    private final Surface surface;
    private final Events events;
    private final ArrayBlockingQueue<Wire.Packet> frames = new ArrayBlockingQueue<>(8);
    private final Thread worker = new Thread(this::decode, "ScreenRelay-AVC");
    private AudioTrack audio;
    private final AudioManager manager;
    private final AudioManager.OnAudioFocusChangeListener focus = this::focusChanged;
    private final AudioTimestamp clock = new AudioTimestamp();
    private long written;
    private long nextSample;
    private volatile long audioOrigin;
    private volatile boolean closed;
    private boolean needSync = true;

    Playback(Context context, Wire.Format format, Surface surface, Events events) {
        this.format = format;
        this.surface = surface;
        this.events = events;
        manager = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        if (format.audio) prepareAudio();
        worker.start();
    }

    private void prepareAudio() {
        int stereo = AudioFormat.CHANNEL_OUT_STEREO;
        int pcm = AudioFormat.ENCODING_PCM_16BIT;
        int minimum = AudioTrack.getMinBufferSize(RATE, stereo, pcm);
        if (minimum <= 0) throw new IllegalStateException("PCM unavailable");
        audio = new AudioTrack.Builder()
                .setAudioAttributes(new AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
                .setAudioFormat(new AudioFormat.Builder().setChannelMask(stereo)
                        .setEncoding(pcm).setSampleRate(RATE).build())
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setBufferSizeInBytes(Math.max(minimum, RATE * 4 * 60 / 1000)).build();
        try {
            if (manager.requestAudioFocus(focus, AudioManager.STREAM_MUSIC,
                    AudioManager.AUDIOFOCUS_GAIN) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
                throw new IllegalStateException("No audio focus");
            }
            audio.play();
        } catch (RuntimeException problem) {
            releaseAudio();
            throw problem;
        }
    }

    private synchronized void focusChanged(int event) {
        if (audio != null) audio.setVolume(event == AudioManager.AUDIOFOCUS_GAIN ? 1f : 0f);
    }

    private synchronized void releaseAudio() {
        if (audio == null) return;
        try { audio.pause(); audio.flush(); } catch (RuntimeException ignored) {}
        audio.release();
        audio = null;
        manager.abandonAudioFocus(focus);
    }

    private void sound(Wire.Packet packet) {
        // Keep a slow output device from stalling the network reader or adding latency.
        int bytes = audio.write(packet.bytes, Wire.HEADER, packet.bytes.length - Wire.HEADER,
                AudioTrack.WRITE_NON_BLOCKING);
        if (bytes < 0) throw new IllegalStateException("PCM output failed");
        if (bytes == 0) return;
        long first = written;
        written += bytes / 4;
        if (first < nextSample) return;
        nextSample = written + RATE / 10;
        long now = System.nanoTime();
        long target = now + 40_000_000L;
        if (audio.getTimestamp(clock)) {
            long measured = clock.nanoTime + (first - clock.framePosition) * NS / RATE;
            if (measured >= now - 20_000_000L && measured <= now + 200_000_000L) {
                target = measured;
            }
        }
        // Both sender timestamps use the same presentation clock.
        audioOrigin = target - packet.micros * 1000L;
    }

    void push(Wire.Packet packet) {
        if (packet.type == Wire.AUDIO) {
            if (audio != null) sound(packet);
        } else if (packet.type == Wire.SYNC || packet.type == Wire.VIDEO) {
            if (needSync && packet.type != Wire.SYNC) return;
            if (!frames.offer(packet)) {
                // A missing reference frame invalidates delta frames until the next IDR.
                frames.clear();
                if (packet.type != Wire.SYNC) {
                    needSync = true;
                    return;
                }
                frames.offer(packet);
            }
            needSync = false;
        }
    }

    private static int startCode(byte[] data, int start) {
        for (int i = start; i + 4 < data.length; i++) {
            if (data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 0 && data[i + 3] == 1) return i;
        }
        return data.length;
    }

    private MediaFormat description(byte[] bytes) throws IOException {
        MediaFormat desc = MediaFormat.createVideoFormat(AVC, format.width, format.height);
        desc.setInteger(MediaFormat.KEY_FRAME_RATE, format.fps);
        desc.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, Math.max(512 * 1024, format.width * format.height));
        for (int i = startCode(bytes, Wire.HEADER); i < bytes.length;) {
            int type = bytes[i + 4] & 31;
            int end = startCode(bytes, i + 5);
            if (type == 7 || type == 8) {
                desc.setByteBuffer(type == 7 ? "csd-0" : "csd-1",
                        ByteBuffer.wrap(bytes, i, end - i).slice());
            }
            if (desc.containsKey("csd-0") && desc.containsKey("csd-1")) return desc;
            i = end;
        }
        throw new IOException("Missing AVC parameter sets");
    }

    private void decode() {
        MediaCodec decoder = null;
        try {
            Wire.Packet pending = frames.take();
            decoder = MediaCodec.createDecoderByType(AVC);
            MediaFormat desc = description(pending.bytes);
            if (Build.VERSION.SDK_INT >= 30 && decoder.getCodecInfo().getCapabilitiesForType(AVC)
                    .isFeatureSupported(MediaCodecInfo.CodecCapabilities.FEATURE_LowLatency)) {
                desc.setInteger(MediaFormat.KEY_LOW_LATENCY, 1);
            }
            decoder.configure(desc, surface, null, 0);
            decoder.start();
            MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            boolean shown = false;
            long lastOutput = System.nanoTime();
            while (!closed) {
                if (pending == null) pending = frames.poll(5, TimeUnit.MILLISECONDS);
                if (pending != null) {
                    int input = decoder.dequeueInputBuffer(3000);
                    if (input >= 0) {
                        ByteBuffer buffer = decoder.getInputBuffer(input);
                        int size = pending.bytes.length - Wire.HEADER;
                        if (buffer == null || buffer.capacity() < size) {
                            throw new IOException("Video frame too large");
                        }
                        buffer.clear();
                        buffer.put(pending.bytes, Wire.HEADER, size);
                        decoder.queueInputBuffer(input, 0, size, pending.micros,
                                pending.type == Wire.SYNC ? MediaCodec.BUFFER_FLAG_KEY_FRAME : 0);
                        pending = null;
                    } else if (System.nanoTime() - lastOutput > 5 * NS) {
                        throw new IOException("Video decoder stalled");
                    }
                }
                int output;
                while ((output = decoder.dequeueOutputBuffer(info, 0)) >= 0) {
                    long now = System.nanoTime();
                    long target = audioOrigin + info.presentationTimeUs * 1000L;
                    if (audioOrigin != 0 && target > now && target < now + 210_000_000L) {
                        decoder.releaseOutputBuffer(output, target);
                    } else {
                        decoder.releaseOutputBuffer(output, true);
                    }
                    lastOutput = now;
                    if (!shown) {
                        shown = true;
                        events.firstFrame();
                    }
                }
            }
        } catch (InterruptedException stopped) {
            Thread.currentThread().interrupt();
        } catch (IOException | RuntimeException error) {
            if (!closed) events.decoderFailed();
        } finally {
            if (decoder != null) {
                try { decoder.stop(); } catch (RuntimeException ignored) {}
                decoder.release();
            }
        }
    }

    @Override public void close() {
        closed = true;
        worker.interrupt();
        frames.clear();
        releaseAudio();
        try { worker.join(800); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
    }
}
