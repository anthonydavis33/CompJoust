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

## Android (to set up)

You need three things before Android export works:

- The Godot 4.7.2 export templates.
- JDK 17.
- The Android SDK.

A step-by-step guide comes with the Phase 1 device milestone. The `Android` export preset is already in `export_presets.cfg`. It is landscape-locked, arm64 only, and includes the golden replays so the determinism tests can run on the device.
