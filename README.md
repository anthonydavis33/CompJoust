# CompJoust (prototype)

Competitive 1v1 mobile joust. Godot 4.7.2, GDScript, deterministic integer sim. Rules and decisions are in [DESIGN.md](DESIGN.md).

## Run on desktop

1. Open the folder in Godot 4.7.2 (Import, then select `project.godot`) and press F5. Or, from a terminal:
   ```powershell
   & "$env:USERPROFILE\Documents\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64.exe" --path .
   ```
2. Pick a mode:
   - **Play vs Bot:** use touch or mouse (left/right half of the screen), or the A/D keys.
   - **Local 2P (keyboard):** P1 uses A/D (L-Shift+A/D dashes), P2 uses the arrow keys (R-Shift+arrows dashes).
   - **Watch Bot vs Bot.**
3. Debug keys:

   | Key | Action |
   |---|---|
   | F1 | Hitbox overlay |
   | F2 | Tunables menu |
   | F3 | Pause |
   | F4 | Step one tick |
   | F5 | Restart |
   | F6 | Replay speed |
   | Esc | Menu |

   Online matches disable F2–F6 (live tunables, pause, step, restart and replay speed).

   On a phone, tap **DBG**.

## Online play

Two players join the same server. The first two to join are matched. Everything is configured on the **Play Online** screen: the server address, your input delay, and the network simulator for testing bad connections.

### 1. Try it on this PC

Start a server in one terminal (leave it running):

```powershell
& "$env:USERPROFILE\Documents\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" --headless --path . -- --server
```

Then start two game windows. In each one, choose **Play Online**, enter server `127.0.0.1` and click **Join match**.

Or run the automated check: a server plus two bot clients, in sync under simulated lag and loss.

```powershell
.\tools\net_test.ps1
```

### 2. Two phones on your Wi-Fi, server on this PC

1. Find the PC's address: run `ipconfig` and look for **IPv4 Address** under your Wi-Fi or Ethernet adapter, for example `192.168.1.20`.
2. Allow the game port through Windows Firewall, once. Run this in an **Administrator** PowerShell:
   ```powershell
   New-NetFirewallRule -DisplayName "CompJoust server" -Direction Inbound -Protocol UDP -LocalPort 7777 -Action Allow -Profile Private
   ```
   Your Wi-Fi network must be set to **Private** in Windows network settings. If Windows pops up an "allow access" dialog the first time the server starts, allow it on private networks.
3. Start the server as in step 1.
4. On each phone: **Play Online**, enter the PC's address (for example `192.168.1.20`), then **Join match**.

### 3. A cheap Linux VPS (to play over the internet)

Any small Linux server works: 1 vCPU and 1–2 GB RAM is plenty for many matches, for example Hetzner CX22, DigitalOcean's $6 droplet or Vultr's cheapest plan. These steps assume **Ubuntu 24.04**. Every command after step 2 runs on the server, over SSH.

1. **Create the server.** In the provider's dashboard, create an Ubuntu 24.04 VPS, add your SSH key if offered, and note its public IPv4 address (below: `203.0.113.7`).
2. **Log in.** Windows has SSH built in:
   ```powershell
   ssh root@203.0.113.7
   ```
3. **Install the basics and make a user** for the server to run as (not root):
   ```bash
   apt update && apt install -y git unzip
   adduser --disabled-password --gecos "" compjoust
   ```
4. **Install Godot 4.7.2 for Linux.** The same version as the game: the server and clients must run the identical sim.
   ```bash
   cd /opt
   wget https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip
   unzip Godot_v4.7.2-stable_linux.x86_64.zip
   ln -s /opt/Godot_v4.7.2-stable_linux.x86_64 /usr/local/bin/godot
   godot --version
   ```
   If the download link 404s, copy the "Linux x86_64" link from https://godotengine.org/download/archive/.
5. **Get the game code and import it once** (the import takes a minute):
   ```bash
   sudo -u compjoust git clone https://github.com/anthonydavis33/CompJoust.git /home/compjoust/CompJoust
   cd /home/compjoust/CompJoust
   sudo -u compjoust godot --headless --path . --import
   ```
6. **Test-run the server.** It should print `CompJoust server listening on UDP 7777`. Stop it with Ctrl+C.
   ```bash
   sudo -u compjoust godot --headless --path . -- --server
   ```
7. **Open the firewall** for SSH and the game port:
   ```bash
   ufw allow OpenSSH
   ufw allow 7777/udp
   ufw enable
   ```
   Some providers also have a firewall in their dashboard (Hetzner "Firewalls", DigitalOcean "Cloud Firewalls"). If you use one, allow **UDP 7777** inbound there too.
8. **Run it as a service,** so it starts on boot and restarts if it crashes:
   ```bash
   cat > /etc/systemd/system/compjoust.service <<'UNIT'
   [Unit]
   Description=CompJoust match server
   After=network-online.target

   [Service]
   User=compjoust
   WorkingDirectory=/home/compjoust/CompJoust
   ExecStart=/usr/local/bin/godot --headless --path /home/compjoust/CompJoust -- --server --port=7777
   Restart=always
   RestartSec=2

   [Install]
   WantedBy=multi-user.target
   UNIT
   systemctl daemon-reload
   systemctl enable --now compjoust
   systemctl status compjoust
   ```
9. **Watch the log:** `journalctl -u compjoust -f` shows connects, match starts, results and any desyncs (Ctrl+C to stop watching).
10. **Play.** On each phone: **Play Online**, enter `203.0.113.7`, then **Join match**.

**Updating the server** after pushing new code. The server and the phones must run the same build, or the server rejects the phones with "version mismatch".

```bash
cd /home/compjoust/CompJoust
sudo -u compjoust git pull
sudo -u compjoust godot --headless --path . --import
systemctl restart compjoust
```

**Troubleshooting:**
- **"No answer from the server":** UDP 7777 is blocked (ufw, the provider's firewall or Windows Firewall), the address is wrong, or the server isn't running (`systemctl status compjoust`).
- **"Version mismatch":** rebuild and install the phone app, or update the server, so both are on the same commit.
- **The HUD line at the bottom** shows ping, input delay, rollbacks and frame advantage. A red **DESYNC** message means the two sims disagreed. Send me the server log and the `*_online.cjr` replays from both phones.

## Determinism tests

```powershell
.\tools\run_tests.ps1
```

- Add `-Record` after an intentional rules change to re-record the golden replays. Bump `SimConst.SIM_VERSION` too.
- On Linux: `GODOT=/path/to/godot tools/run_tests.sh`.
- On a phone: main menu → **Determinism tests** → **Run**.
- To check a single replay: `godot --headless --path . -s res://tests/run_determinism.gd -- --replay file.cjr`

## Cosmetics and art

Pick loadouts from main menu → **Cosmetics**:
- Per player: mount, rider, chest, helmet, lance, movement trail, dash trail, bounce, hit and death effects.
- Shared arena: background, ground and platforms.

How the layers, scale and fairness rules work is in [DESIGN.md](DESIGN.md#cosmetics).

The art is generated with [PixelLab](https://www.pixellab.ai). You need Python 3 with Pillow, and your token in the `PIXELLAB_API_TOKEN` environment variable.

```powershell
python tools/art/gen_cosmetics.py --dry-run
```

```powershell
python tools/art/gen_cosmetics.py
```

- `--dry-run` lists what's missing; a plain run generates every missing item.
- To redo one item: `python tools/art/gen_cosmetics.py --only helmet/plumed --force`.
- To redo one mount pose and keep everything aligned: `python tools/art/gen_cosmetics.py --pose glide`.
- To add an item, add an entry to `tools/art/recipes.json` (prompt plus seed) and run the script.
- Each run rewrites `art/cosmetics/catalog.json`, which the game reads, and a review sheet at `art/_work/contact_sheet.png`.
- After generating, open the project in the editor (or run `godot --headless --path . --import`) so Godot imports the new PNGs.

## Android

The `Android` preset in `export_presets.cfg` is landscape-locked, arm64 only, and bundles the golden replays so the determinism tests run on the device. It builds a standard APK, without the Gradle build, so no NDK or Android Studio is needed.

### One-time setup (Windows)

1. **JDK 17:**
   ```powershell
   winget install EclipseAdoptium.Temurin.17.JDK
   ```
2. **Android SDK command-line tools:** download "Command line tools only" from https://developer.android.com/studio#command-tools. Unzip it so this file exists: `%LOCALAPPDATA%\Android\Sdk\cmdline-tools\latest\bin\sdkmanager.bat`.
3. **SDK packages:** recent cmdline-tools replace `sdkmanager` with `android.exe` and use `/` in package names:
   ```powershell
   $env:JAVA_HOME = (Get-ChildItem "C:\Program Files\Eclipse Adoptium" -Directory | Select-Object -First 1).FullName; & "$env:LOCALAPPDATA\Android\Sdk\cmdline-tools\latest\bin\android.exe" --sdk="$env:LOCALAPPDATA\Android\Sdk" sdk install platform-tools "build-tools/35.0.1"
   ```
4. **Export templates:** in the Godot editor, go to Editor → Manage Export Templates → Download and Install (4.7.2).
5. **Point Godot at the JDK and SDK:** in Editor → Editor Settings → Export → Android, set **Java SDK Path** to the Temurin folder and **Android SDK Path** to `%LOCALAPPDATA%\Android\Sdk`. Godot generates the debug keystore itself.
6. **Phone:** Settings → About phone → tap Build number 7 times, then Developer options → USB debugging.
   - On Samsung, first turn off **Auto Blocker** (Settings → Security and privacy). It blocks USB debugging and sideloaded installs. Turn it back on when you're done testing.
   - Accept the "Allow USB debugging?" prompt. Check the connection with:
     ```powershell
     & "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" devices
     ```

### Build, install, test

```powershell
.\tools\android_test.ps1
```

This script:

1. exports `build/android/CompJoust.apk`
2. installs it over USB
3. runs the determinism suite on the phone
4. prints the report, which should end in `RESULT: PASS`

Add `-NoBuild` to reuse the last APK. After the run, open **CompJoust** on the phone to play.

How it works: launch arguments aren't forwarded on Android, so the script creates a trigger file `user://autotest` with `adb shell run-as`. When the app sees that file at start-up, it runs the suite, writes `user://determinism_report.txt` and quits. On desktop, the equivalent is `godot --path . -- --autotest`.

To install a build without testing it, export from the editor (Project → Export → Android), then install it:

```powershell
& "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" install -r build\android\CompJoust.apk
```
