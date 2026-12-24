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

Tap **Play Online** and the game finds a server by itself; nobody types an address. The first two players on a server are matched.
- **Same Wi-Fi:** a server running on any computer on the network announces itself, and the phones find it.
- **Internet:** if no server is on the Wi-Fi, the game joins the internet server built into the app (`PUBLIC_SERVER` in `net/net_protocol.gd`; empty until you set up a VPS, step 3).

**Settings** on the online screen still let you type a fixed server address, change your input delay, and simulate a bad network.

### 1. Try it on this PC

Start a server in one terminal (leave it running):

```powershell
& "$env:USERPROFILE\Documents\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" --headless --path . -- --server
```

Then start two game windows and choose **Play Online** in each. (If the second window says no server was found, two copies on one PC can't both listen for the server: open Settings in that one and enter `127.0.0.1`.)

Or run the automated check: a server plus two bot clients, in sync under simulated lag and loss.

```powershell
.\tools\net_test.ps1
# Phrases and emotes in matches: the spam limit, the server and touches (10 s)
godot --headless --path . -s res://tests/phrases_test.gd
```

### 2. Phones on your Wi-Fi, server on this PC

1. Allow the game port through Windows Firewall, once. Run this in an **Administrator** PowerShell:
   ```powershell
   New-NetFirewallRule -DisplayName "CompJoust server" -Direction Inbound -Protocol UDP -LocalPort 7777 -Action Allow -Profile Private
   ```
   Your network must be set to **Private** in Windows network settings.
2. Start the server as in step 1.
3. On each phone: **Play Online**.

### 3. An internet server (a cheap Linux VPS)

Needed so testers can play from anywhere. Any small Linux server works: 1 vCPU and 1–2 GB RAM is plenty, for example Hetzner CX22 (about €4/month), DigitalOcean's $6 droplet or Vultr's cheapest plan. Pick the region closest to you and your testers: ping matters more than speed.

1. **Create the server** in the provider's dashboard: **Ubuntu 24.04**, smallest size. Add your SSH key if it asks; to make one on Windows run `ssh-keygen` and paste the contents of `%USERPROFILE%\.ssh\id_ed25519.pub`. Note its public IPv4 address (below: `203.0.113.7`).
2. **Log in** from PowerShell:
   ```powershell
   ssh root@203.0.113.7
   ```
3. **Run the setup script.** It installs Godot 4.7.2, downloads the game, opens UDP 7777 in the server's firewall and runs the match server as a service that starts on boot and restarts on a crash:
   ```bash
   curl -fsSL https://raw.githubusercontent.com/anthonydavis33/CompJoust/main/tools/server/setup_vps.sh | bash
   ```
   It ends with `Done. The server is running on ...`. If your provider has its own firewall in the dashboard (Hetzner "Firewalls", DigitalOcean "Cloud Firewalls"), allow inbound **UDP 7777** there too.
4. **Build the address into the game:** set `PUBLIC_SERVER` in `net/net_protocol.gd` to the IP, for example `const PUBLIC_SERVER := "203.0.113.7"`, then build a new APK (below).

What the script does, step by step, is readable in [tools/server/setup_vps.sh](tools/server/setup_vps.sh).

**Watch the log:** `journalctl -u compjoust -f` shows connects, match starts, results and any desyncs (Ctrl+C stops watching).

**Updating the server** after pushing new code: run the same `curl ... | bash` line again. It pulls the latest code, re-imports and restarts. The server and the phones must run the same build, or the server turns the phones away with "version mismatch".

**Troubleshooting:**
- **"No server found":** no server is running on this Wi-Fi and `PUBLIC_SERVER` is empty. Some routers (guest networks, "AP isolation") block devices from seeing each other; type the address in Settings instead.
- **"No answer from the server":** UDP 7777 is blocked (ufw, the provider's firewall or Windows Firewall), or the server isn't running (`systemctl status compjoust`).
- **"Version mismatch":** update the server or the phone app, so both are on the same commit.
- **The HUD line at the bottom** shows ping, input delay, rollbacks and frame advantage. A red **DESYNC** message means the two sims disagreed. Send me the server log and the `*_online.cjr` replays from both phones.

### Account server (development only)

Automatic accounts and saved match results run on Nakama and PostgreSQL. Released builds don't use them yet. Both programs stay in `build/backend` and are reachable only from this PC.

Download them once (about 390 MB):

```powershell
python tools/backend.py install
```

Start them and play signed in:

```powershell
python tools/backend.py play
```

Play yourself in two windows, as two different players (tap Play Online in both):

```powershell
python tools/backend.py play two
```

Play signed in on the phone (USB cable in, a debug build installed, same Wi-Fi). `phone off` undoes it:

```powershell
python tools/backend.py phone
```

Stop them:

```powershell
python tools/backend.py stop
```

Decide about names, guilds and chat messages players have reported (opens a page in your browser):

```
python tools/backend.py review
```

Try a whole Grand Tourney in minutes: move its clock to sign-up (`sign`), the first day (`play`), the next day (`day`) or the results (`end`). `real` goes back to the real week and forgets the pretend ones.

```powershell
python tools/backend.py tourney sign
```

Play a certain Event now (`onehit`, `lava`, `moon` or `lucky`); `real` goes back to the calendar:

```powershell
python tools/backend.py event moon
```

Take a bad name away for good, or send a player a ready-made warning (`name`, `cheating`, `trading`, `chat` or `guild`). Both arrive as Mail in the game:

```
python tools/backend.py remove-name "Bad Name"
python tools/backend.py warn "Name" name
```

Stop a player from playing online for some days (or `forever`), for `cheating` or `trading` (fixed matches), or from writing in guild chat (`chat`), or end it early. The review page lists everyone suspended:

```
python tools/backend.py suspend "Name" 7 cheating
python tools/backend.py unsuspend "Name"
```

Test everything on a throwaway copy:

```powershell
python tools/backend_test.py
```

### Sending the game to a tester

```powershell
.\tools\share_apk.ps1
```

This builds `build\share\CompJoust-<commit>.apk`. Send that file (Discord, Google Drive, email). On their Android phone the tester:

1. Opens the APK from the app it arrived in (Files, Chrome, Discord ...).
2. Allows that app to **install unknown apps** when Android asks. On Samsung, **Auto Blocker** must be off (Settings → Security and privacy) to install apps from outside the Play Store.
3. Taps **Install**, then opens CompJoust and taps **Play Online**.

To update, they install the new APK over the old one. Build a new APK whenever the server is updated, because both must be on the same commit. The APK is debug-signed, which is fine for testing; a Play Store release will need a release key (and testers reinstall once).

## Determinism tests

```powershell
.\tools\run_tests.ps1
```

- Add `-Record` after an intentional rules change to re-record the golden replays. Bump `SimConst.SIM_VERSION` too.
- On Linux: `GODOT=/path/to/godot tools/run_tests.sh`.
- On a phone: main menu → **Determinism tests** → **Run**.
- To check a single replay: `godot --headless --path . -s res://tests/run_determinism.gd -- --replay file.cjr`

## Cosmetics and art

Pick your name and your rider's look from main menu → **Profile** (the first launch opens it). Your rider is what online opponents see. **Player 2 / bot look** on that screen opens the full picker:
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
