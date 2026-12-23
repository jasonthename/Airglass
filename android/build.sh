#!/bin/bash
set -eu
cd "$(dirname "$0")"
SDK=${ANDROID_HOME:-"$HOME/Library/Android/sdk"}
export JAVA_HOME=${JAVA_HOME:-"/Applications/Android Studio.app/Contents/jbr/Contents/Home"}
export PATH="$JAVA_HOME/bin:$SDK/build-tools/${BUILD_TOOLS:-36.0.0}:$PATH"
jar="$SDK/platforms/${PLATFORM:-android-37.0}/android.jar"
b=build
mkdir -p "$b"/{classes,gen,dex,res/values}
addr=${AIRGLASS_MAC:-}
[[ -z "$addr" || "$addr" =~ ^100\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
printf '<resources><string name="default_mac">%s</string></resources>\n' "$addr" > "$b/res/values/mac.xml"
aapt2 compile --dir app/src/main/res -o "$b/res.zip"
aapt2 compile --dir "$b/res" -o "$b/local.zip"
aapt2 link -I "$jar" --manifest app/src/main/AndroidManifest.xml --java "$b/gen" -o "$b/unsigned.apk" "$b/res.zip" "$b/local.zip"
javac --release 17 -cp "$jar" -d "$b/classes" $(find app/src/main/java "$b/gen" -name '*.java')
d8 --min-api 32 --lib "$jar" --output "$b/dex" $(find "$b/classes" -name '*.class')
(cd "$b/dex"; zip -q -j ../unsigned.apk classes.dex)
zipalign -f -p 4 "$b/unsigned.apk" "$b/aligned.apk"
export AIRGLASS_PASSWORD=${AIRGLASS_PASSWORD:-android}
key=${AIRGLASS_KEYSTORE:-"$HOME/.android/debug.keystore"}
apksigner sign --ks "$key" --ks-key-alias "${AIRGLASS_ALIAS:-androiddebugkey}" --ks-pass "env:AIRGLASS_PASSWORD" --out "$b/Airglass.apk" "$b/aligned.apk"
apksigner verify --verbose "$b/Airglass.apk"
