<p align="center">
  <img src="docs/images/icon.png" width="88" alt="Airglass app icon">
</p>

<h1 align="center">Airglass</h1>

<p align="center">
  Mirror and record an Android screen on a Mac while keeping the phone’s USB-C port free.
</p>

<p align="center">
  <a href="#installation">Installation</a> ·
  <a href="#connect-receiver-share">Start sharing</a> ·
  <a href="#recordings">Recordings</a> ·
  <a href="#wireless-debugging">Wireless debugging</a> ·
  <a href="#troubleshooting">Troubleshooting</a>
</p>

<p align="center">
  <img src="docs/images/tailscale.png" width="740" alt="Airglass on macOS showing the Tailscale connection guide and the Android APK shortcut">
</p>

Airglass 1.3 brings the Android sender, private receiver and **Direct** preview into one workflow. Share a single app where Android supports it, or share the entire screen to switch between apps. The Mac can save the stream as MP4 clips. There’s no built-in session timer, subscription or watermark.

## Choose a connection

| | Airglass app · default | Wireless debugging |
| --- | --- | --- |
| Phone | Android 12L or later with Airglass and Tailscale | Android 11 or later with Wireless debugging enabled |
| Network | Both devices on the same Tailscale network, over mobile data or Wi-Fi | Shared, trusted Wi-Fi network |
| Mac tools | Tailscale, FFmpeg and the bundled receiver | adb, scrcpy and FFmpeg |
| Authorization | Android’s screen-sharing prompt | QR code or six-digit pairing code |
| Video | 720p at 2 Mbps or 1080p at 4 Mbps, up to 30 fps | Up to 1920 pixels on the long edge, 8 Mbps, up to 30 fps |

Both modes are view-only. Audio stays on the phone. Use the phone as your primary display for time-sensitive tasks. Network conditions and device load affect preview latency.

## Installation

These instructions build both apps from source on an Apple silicon Mac with macOS 14 or later, Xcode, [Homebrew](https://brew.sh/) and Android Studio. The first Mac build downloads and checks the SHA-256 digest of the pinned [MediaMTX release](https://github.com/bluenviron/mediamtx/releases/tag/v1.23.0).

1. Install [Tailscale](https://tailscale.com/download) on the Mac and Android phone. Sign in to the same network on each.
2. In Android Studio’s SDK Manager, install SDK Platform 37.0 and Build Tools 36.0.0. The build uses Android Studio’s bundled JDK and the SDK in `~/Library/Android/sdk`. You can override these defaults with `JAVA_HOME`, `ANDROID_HOME`, `PLATFORM` and `BUILD_TOOLS`.
3. Build the Android sender first. The Mac build includes the APK when it finds one.

```sh
git clone https://github.com/jasonthename/Airglass.git
cd Airglass
brew install ffmpeg
export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
export PATH="$JAVA_HOME/bin:$PATH"

# Create a local development key only if Android Studio hasn't already created one.
if [ ! -f "$HOME/.android/debug.keystore" ]; then
  mkdir -p "$HOME/.android"
  keytool -genkeypair -keystore "$HOME/.android/debug.keystore" \
    -alias androiddebugkey -storepass android -keypass android \
    -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Android Debug"
fi

./android/build.sh
./build.sh
open build/Airglass.app
```

- **Android** — Transfer `android/build/Airglass.apk` to your phone and open it there to install. **Show Android APK in Finder** in the Mac app reveals the bundled copy. The default build is development-signed. Keep the same signing key for updates and keep private keys out of Git.
- **Mac** — Move `build/Airglass.app` to Applications. Keep Homebrew FFmpeg installed for playback. To use an existing MediaMTX build, set `MEDIAMTX_DIR` to a folder containing `mediamtx` and its `LICENSE`.
- **Wireless debugging only** — Skip Android Studio, Tailscale and the Android build. Install the [additional tools](#wireless-debugging), then run `./build.sh`.

## Connect, Receiver, Share

| 1. Connect | 2. Receiver | 3. Share |
| --- | --- | --- |
| On the Mac, select **Airglass app** and click **Choose phone**. | Select your Android device, choose whether to save MP4s and click **Start receiver**. | Wait for **Listening for video**. In Airglass on Android, enter the **Mac’s** Tailscale IP, select a quality and tap **Start sharing**. |

<p align="center">
  <img src="docs/images/receiver.png" width="48%" alt="Choosing an Android phone, MP4 recording and the Direct preview">
  <img src="docs/images/share.png" width="48%" alt="Airglass listening for video and showing the Mac’s sample Tailscale address">
</p>

<p align="center">
  <img src="docs/images/android.png" width="265" alt="Android sender with the Mac IP field, 720p and 1080p choices and Start sharing button">
</p>

Use the address displayed on your own Mac. The screenshots use example devices. No stream key or separate RTMP server setup is needed.

- **Choose what to share.** Approve Android’s screen capture prompt. Choose one app to keep other apps private, or the entire screen for app switching. Notifications may appear in a full-screen capture. Some apps protect their content from recording.
- **Choose a preview.** Direct displays the latest decoded frame and skips older frames when necessary. Standard uses a buffered player. Switching the preview leaves the recording running.
- **Finish.** Tap **Stop sharing** on Android, then **Stop receiver** on the Mac. If you stop only the receiver, the phone keeps retrying while its sharing session remains active.

## Recordings

With **Save MP4 clips on this Mac** enabled, click **Show clips** or use Finder’s **Go → Go to Folder** and paste this path.

```text
~/Movies/Airglass Receiver/live/airglass/
```

The sender encodes H.264 on a fixed landscape canvas. Portrait content fits between side bars, so turning the phone keeps the video dimensions consistent.

Airglass starts a new timestamped MP4 when the phone reconnects. Longer sessions split into roughly hourly clips. Existing clips stay on disk. There’s no footage for the time the connection was down. Keep the Mac awake and check available storage before a long session.

If Android ends the [screen capture session](https://developer.android.com/media/grow/media-projection), unlock the phone and approve a new session. This can happen when the screen locks, you stop sharing, or another app begins capture.

## Wireless debugging

Select **Wireless debugging** in the Mac header for the original **Prepare → Pair → Mirror** flow. Install [scrcpy](https://github.com/Genymobile/scrcpy) and [adb](https://developer.android.com/tools/adb). Skip the cask if Android Studio already installed SDK Platform-Tools.

```sh
brew install scrcpy
brew install --cask android-platform-tools
```

<details>
<summary>Pair a phone, mirror its screen and recover interrupted recordings</summary>

![Prepare screen showing how to enable developer options](docs/images/prepare.png)

1. Connect both devices to the same trusted Wi-Fi network. If necessary, enable Developer options by tapping **Build number** seven times under **About phone**. Samsung puts it under **Software information**.
2. Open **Developer options → Wireless debugging** and enable it. On the Mac, click **Continue to pairing**.
3. On Android, tap **Pair device with QR code** and scan the Mac’s code. For manual pairing, select **Pairing code** on the Mac and **Pair device with pairing code** on the phone.
4. If the phone doesn’t appear after pairing, enter the **IP address & port** from the main Wireless debugging screen and click **Connect**. The connection port usually differs from the pairing port.

| Pairing dialog | Main Wireless debugging screen |
| --- | --- |
| ![Example pairing port 37123](docs/images/pair.png) | ![Example connection port 41235](docs/images/connect.png) |

Choose your phone and click **Start mirroring**. To record, enable **Record screen to MP4** and choose a save location. When finished, click **Stop & save recording** and wait for the export to complete. Mixed orientations fit in a 1920 × 1080 frame. If export fails, keep the original MKV for recovery.

<p align="center">
  <img src="docs/images/mirror.png" width="660" alt="Ready to mirror with the recording and reconnect switches">
</p>

With **Resume in a new clip after a disconnect** enabled, Airglass looks for the same authorized phone for up to five minutes after a drop. That window applies only to reconnecting in Wireless debugging mode. A recording named `Flight.mp4` resumes as `Flight - Part 02.mp4`. Existing filenames are skipped.

| Waiting for the original phone | Saved clips |
| --- | --- |
| ![Reconnect countdown](docs/images/reconnect.png) | ![Separate recordings after recovery](docs/images/clips.png) |

If the phone’s debugging authorization was revoked, pair it again. To revoke access yourself, select the Mac under **Paired devices** and tap **Forget**. Turn off Wireless debugging when you finish.

</details>

## Privacy and networking

The Android sender requests screen sharing and uses a foreground service with a stop control. It requests no camera or microphone permission. A VPN route to the chosen address in `100.64.0.0/10` is required. Verify the destination in Tailscale before sharing.

The [receiver](PrivateReceiver.swift) starts [MediaMTX](Receiver/template.yml) on the Mac’s Tailscale address. Only the selected phone’s address can publish on TCP port 1935. RTMP relies on the Tailscale tunnel for encryption. Playback uses RTSP over TCP on `127.0.0.1:18554`. Keep both ports off the public internet.

Wireless debugging grants the Mac broader device access than screen sharing. Keep pairing codes private. macOS may ask for Local Network access, and Location Services is optional for displaying the Wi-Fi name.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Phone missing or offline | Check that both devices appear on the same Tailscale network. Click **Refresh**. A known phone can be selected while offline. |
| Receiver won’t start | Close any older standalone Airglass Receiver. Check whether another process is using port 1935 or 18554. |
| Android keeps retrying | Confirm the Mac’s IP, the selected phone and **Listening for video**. Check that Tailscale routes the connection. |
| Screen looks frozen | Keep the phone unlocked. Check whether Android is sharing a single app. Restart capture if Android ended the session. |
| Preview lags | Select **Direct** and try **720p** on a constrained connection. |
| QR pairing stalls | Check Local Network access, try a pairing code and double-check the connection port. Guest networks can block discovery. |

## Development

Run these from the repository root after the default build. The sender test needs Java, FFmpeg and ffprobe on your path.

```sh
./test.sh
MTX="$PWD/build/mediamtx-1.23.0/mediamtx" ./android/test/check.sh
```

The Mac tests cover receiver selection, disconnects, QR pairing, rotation, clip recovery and export failures. The [sender test](android/test/check.sh) streams synthetic H.264 to a loopback receiver for 310 seconds by default, then decodes the resulting MP4. Pass a duration in seconds for a shorter smoke test. Device permissions, mobile connectivity and end-to-end delay need a physical phone.

| Component | Source |
| --- | --- |
| Android capture and reconnect | [ShareService.java](android/app/src/main/java/app/airglass/sender/ShareService.java) |
| H.264 packetization and publishing | [Avc.java](android/app/src/main/java/app/airglass/sender/Avc.java) · [Rtmp.java](android/app/src/main/java/app/airglass/sender/Rtmp.java) |
| Mac setup and receiver | [ReceiverFlow.swift](ReceiverFlow.swift) · [PrivateReceiver.swift](PrivateReceiver.swift) |
| Direct preview | [Instant.m](Receiver/Instant.m) |
| Wireless debugging and exports | [Session.swift](Session.swift) · [Bridge.swift](Bridge.swift) · [Recording.swift](Recording.swift) |

For a private build, set `AIRGLASS_MAC` before running `./android/build.sh` to prefill your Mac’s Tailscale IP. Leave it unset for shared builds. Build outputs, APKs, signing keys and recordings stay outside version control.
