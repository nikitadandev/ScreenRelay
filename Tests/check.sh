#!/bin/bash
# Test only synthetic buffers, a 127.0.0.1 listener and the Java receiver.
set -euo pipefail
src="$(cd "$(dirname "$0")"/.. && pwd)"
out="${BUILD_DIR:-$PWD/work/integration}"
mkdir -p "$out"
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$out/cache")
swiftc "${flags[@]}" "$src/Mac/Source/Capture.swift" "$src/Mac/Tests/MediaTests.swift" -o "$out/media"
swiftc "${flags[@]}" -D RELAY_TEST "$src/Mac/Source/"{LocalNetwork,Wire,RelayServer}.swift "$src/Tests/Send.swift" -o "$out/send"
javac --release 8 -encoding UTF-8 -d "$out" "$src/AndroidTV/src/local/screenrelay/tv/Wire.java" "$src/Tests/Receive.java"
"$out/media" "$out/test.h264" "$out/frames.bin"
"$out/send" "$out/frames.bin" > "$out/server.log" &
pid=$!
for i in {1..100}; do
    if grep -q '^ready$' "$out/server.log"; then break; fi
    if ! kill -0 "$pid" 2>/dev/null; then wait "$pid"; exit 1; fi
    sleep 0.1
done
java -cp "$out" local.screenrelay.tv.Receive 127.0.0.1 47638 "$out" > "$out/receiver.log"
wait "$pid"
cat "$out/receiver.log"
test "$(tail -1 "$out/server.log")" = "$(head -1 "$out/receiver.log")"
cmp "$out/test.h264" "$out/video.h264"
test "$(wc -c < "$out/audio.pcm")" -eq 207360
grep -q '1280x720 @ 30 audio=true' "$out/receiver.log"
if command -v ffmpeg >/dev/null; then
    ffmpeg -v error -xerror -f h264 -i "$out/video.h264" -f s16le -ar 48000 -ac 2 -i "$out/audio.pcm" -f null -
fi
echo 'OK • Swift → TCP → Java'
