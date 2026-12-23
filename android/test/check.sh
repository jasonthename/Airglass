#!/bin/bash
set -eu
cd "$(dirname "$0")"/..
MTX=${MTX:-mediamtx}
dir=$(mktemp -d)
echo "$dir"
javac --release 17 -d "$dir" app/src/main/java/app/airglass/sender/{Avc,Rtmp}.java test/SendTest.java
cd "$dir"
cat > local.yml <<'CONF'
rtmpAddress: 127.0.0.1:21936
rtspAddress: 127.0.0.1:28556
rtspTransports: [tcp]
webrtc: false
moq: false
hls: false
srt: false
paths:
  live/airglass:
    record: true
    recordPath: ./clips/%path/%Y-%m-%d_%H-%M-%S-%f_%z
CONF
ffmpeg -v error -f lavfi -i testsrc2=size=640x360:rate=30 -t 1 -c:v libx264 -preset ultrafast -tune zerolatency -x264-params 'aud=1:keyint=30' -f h264 sample.h264
"$MTX" local.yml > mtx.log 2>&1 &
pid=$!
trap 'kill -INT "$pid" 2>/dev/null || true; wait "$pid" || true; tail mtx.log' EXIT
sleep 1
kill -0 "$pid"
java -cp . app.airglass.sender.SendTest sample.h264 "${1:-310}"
sleep 1
for f in clips/live/airglass/*.mp4; do
  ffprobe -v error -show_entries stream=codec_name,width,height,duration -of compact "$f"
  ffmpeg -xerror -v error -i "$f" -f null -
done
