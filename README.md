<p align="center">
  <img src="docs/images/icon.png" width="100" alt="Airglass app icon">
</p>

<h1 align="center">Airglass</h1>

<p align="center">
  Mirror an Android phone on your Mac over Wi-Fi and keep the USB-C port free.
</p>

<p align="center">
  <a href="#installation">Installation</a> ·
  <a href="#first-connection">First connection</a> ·
  <a href="#troubleshooting">Troubleshooting</a>
</p>

![Airglass showing where to find Build number and enable Wireless debugging on Android](docs/images/prepare.png)

Airglass is a native SwiftUI app that guides you through Android’s Wireless debugging setup. It runs [adb](https://developer.android.com/tools/adb) and [scrcpy](https://github.com/Genymobile/scrcpy) behind the scenes. After installation, you can pair, reconnect, and record from the app.

- **Pair by QR code or six-digit code.** Illustrated steps show where to find the settings and which port to use.
- **Check your connection.** The Wi-Fi badge shows the Mac’s signal strength and network name when available.
- **Choose a phone.** Airglass lists connected wireless devices and opens the selected screen in a separate window.
- **Record an MP4.** Keep using the phone’s touchscreen while the Mac records its display. Audio stays on the phone.

## Installation

You’ll need a Mac running macOS 14 or later with Xcode installed, an Android 11 or later phone with Wireless debugging, and a trusted Wi-Fi network that lets the two devices communicate. Airglass has been built and tested on Apple silicon.

### 1. Install the tools

With [Homebrew](https://brew.sh/) installed, run the following in Terminal.

```sh
brew install scrcpy ffmpeg
brew install --cask android-platform-tools
```

Skip the second command if Android Studio already installed SDK Platform-Tools. Airglass looks for adb in `~/Library/Android/sdk/platform-tools` first. It also checks `/opt/homebrew/bin` and `/usr/local/bin` for both tools.

### 2. Build and open Airglass

```sh
git clone https://github.com/jasonthename/Airglass.git
cd Airglass
./build.sh
open build/Airglass.app
```

The build script compiles the app, creates the icon, and signs the bundle locally. For everyday use, quit Airglass and drag `build/Airglass.app` into Applications. Keep adb and scrcpy installed. MP4 export also uses the Homebrew ffmpeg and ffprobe executables.

## First connection

1. **Prepare the phone.** Connect both devices to the same Wi-Fi network. In Android Settings, open **About phone** and tap **Build number** seven times. On Samsung, look under **Software information**. Skip this step if Developer options is already enabled.
2. **Enable Wireless debugging.** In **Developer options**, turn on **Wireless debugging** and tap its name to open the settings. Approve the network only if you trust it.
3. **Pair.** Click **Continue to pairing** in Airglass. On the phone, choose **Pair device with QR code** and scan the code on your Mac using the scanner that opens. For manual pairing, choose **Pairing code** in Airglass, then **Pair device with pairing code** on the phone. Keep that dialog open while entering the address and six digits.
4. **Connect.** Airglass checks for the phone automatically. If it doesn’t appear, enter **IP address & port** from the main Wireless debugging screen and click **Connect**.

### Which port should I use?

The pairing dialog and the main Wireless debugging screen usually show different ports. Use the values from your own phone. The screenshots below use sample data.

| Pairing dialog | Main Wireless debugging screen |
| --- | --- |
| ![Pairing code screen showing the example pairing port 37123](docs/images/pair.png) | ![Connection screen showing the example connection port 41235](docs/images/connect.png) |
| Enter the pairing address and six-digit code together. | Use the connection address if automatic discovery fails. |

### Mirror and record

Choose your phone and click **Start mirroring**. For a recording, switch on **Record screen to MP4** before starting and choose a save location. When finished, click **Stop & save recording**, confirm, and wait for **Recording saved**. You can play the MP4 or reveal it in Finder from that screen.

- **Rotation** — If you switch between portrait and landscape, Airglass fits both views into a 1920 × 1080 MP4 with black padding to preserve proportions. Single-size recordings retain the original video without re-encoding.
- **Interruptions** — Keep the Mac open and both devices connected. Losing wireless debugging interrupts the feed. Airglass saves what it received and reports how the session ended. Closing the mirror deliberately ends the session.
- **Saving** — Allow space for both the capture and the exported MP4. Airglass checks the output dimensions, video packet count and duration before removing the temporary capture. If export fails, look for an `Airglass Capture … .mkv` file in the save folder. Keep it for recovery.

<p align="center">
  <img src="docs/images/mirror.png" width="680" alt="Ready to mirror with a sample phone selected and the optional MP4 recording switch">
</p>

Airglass uses a view-only stream with a maximum dimension of 1920 pixels, up to 30 fps, and an 8 Mbps target bitrate. The MP4 captures the mirrored display without audio. Protected content may appear black.

#### Resume after Wi-Fi drops

With recording enabled, **Resume in a new clip after a disconnect** is on by default. Airglass spends up to five minutes looking for the original device while it saves the interrupted clip in the background. It uses Bonjour and adb to look for a changed port and checks the authorized phone’s serial number or wireless debugging ID before recording again. The identifier stays in memory for the session.

If you choose `Flight.mp4`, resumed recordings use `Flight - Part 02.mp4`, `Flight - Part 03.mp4` and so on in the same folder. Existing filenames are skipped. When you finish, the app lists each clip for playback or Finder.

| Waiting for the original phone | Recording summary |
| --- | --- |
| ![Airglass retry countdown and saved clips](docs/images/reconnect.png) | ![Two separate clips and their durations](docs/images/clips.png) |

No video is captured during the gap. **Cancel reconnect** ends retries. Stopping in Airglass, closing the mirror normally, or quitting will not trigger a restart. The Mac must stay awake. If Wireless debugging is off, turn it back on. If Android has revoked the Mac’s authorization, pair again from the phone. Airglass will not bypass the prompt or switch to a different device.

**Next time**, enable Wireless debugging and open Airglass. If your phone is already connected, Airglass opens the Mirror step. Otherwise, click **Already paired? Connect** and check the current port on your phone.

## Privacy and permissions

- **Local Network** lets the Mac discover and connect to your phone. Allow access if macOS asks.
- **Location Services** is optional. macOS may hide the network name until you grant access from the Wi-Fi badge. Airglass does not request your coordinates.
- **Debugging access** is broader than the view-only mirror. Keep pairing codes private. Stopping the mirror does not revoke adb pairing. Turn off Wireless debugging when finished. To revoke access, select this Mac under **Paired devices** on the phone and tap **Forget**.

## Troubleshooting

| Symptom | What to try |
| --- | --- |
| Wireless debugging is missing | Search Android Settings for **Developer options**. Device policies and manufacturer restrictions can limit access. |
| QR scanning stalls | Generate a new QR code or switch to six-digit pairing. Check Local Network permission and whether the Wi-Fi network isolates devices. |
| The phone stays on Pairing | Check Local Network access for Airglass. If adb reports `No route to host` while the phone is reachable, wait for other debugging sessions to finish, restart adb with `adb kill-server` and `adb start-server`, then scan a new code. Restarting adb interrupts active debugging sessions. |
| The phone paired but won’t connect | Recheck the current connection port. It can change when the phone rejoins Wi-Fi. VPNs and guest networks can block discovery. |
| Airglass can’t find a tool | Confirm the installation paths above and reopen Airglass after installing the missing tool. |

## Development

Run `./test.sh` from the repository root. The tests simulate adb and scrcpy, check device selection and connection errors, verify recording arguments, and decode a generated QR image with Apple Vision. QR pairing and wireless connection have also been verified with a physical Android phone. [Reconnect tests](Tools/ReconnectTests.swift) simulate drops, identity mismatch, address changes, revoked access, timeout, cancellation and a stalled connection. The recording suite uses synthetic H.264 clips to check rotation in both directions, playback with AVFoundation, disconnect handling, and recovery when saving fails. [Recording.swift](Recording.swift) contains the export and verification logic.

Airglass combines adb discovery with macOS [Bonjour](Bonjour.swift) to find pairing and connection services. The SwiftUI screens and illustrations are in [Main.swift](Main.swift) and [Artwork.swift](Artwork.swift). [Session.swift](Session.swift) manages pairing and session state. [Bridge.swift](Bridge.swift) launches the external tools and parses their output.

See Google’s [wireless debugging guide](https://developer.android.com/tools/adb#wireless) and [ADB Wi-Fi architecture](https://android.googlesource.com/platform/packages/modules/adb/+/refs/heads/main/docs/dev/adb_wifi.md) for protocol details.
