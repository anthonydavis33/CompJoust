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

   On a phone, tap **DBG**.

## Determinism tests

```powershell
.\tools\run_tests.ps1
```

- Add `-Record` after an intentional rules change to re-record the golden replays. Bump `SimConst.SIM_VERSION` too.
- On Linux: `GODOT=/path/to/godot tools/run_tests.sh`.
- On a phone: main menu → **Determinism tests** → **Run**.
- To check a single replay: `godot --headless --path . -s res://tests/run_determinism.gd -- --replay file.cjr`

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
