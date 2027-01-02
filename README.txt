PUBG AUDIO PRESETS (Equalizer APO + ReaComp)
==========================================

Use the presets with any Windows playback device that supports Equalizer APO.
Choose the output you listen on, whether it's headphones, a headset, or speakers.
A fresh install has no headset correction. You can add one in the panel.

Developer and agent guide: AGENTS.md

ONE SETUP: PUBG-Audio.cmd
-------------------------
Run PUBG-Audio.cmd from this folder to install or open the panel.
  - Double-click it: opens the panel. It first compares the installed presets/panel with the
    copies inside it and rewrites any that are newer, edited or missing (no admin needed).
    The launcher shows setup and preset status and closes after 5 seconds or when you press
    a key. The panel checks the audio output after it opens and shows any warnings there.
  - The launcher installs Equalizer APO and ReaComp if needed (official downloads,
    SHA-256 checked, admin asked once). If Equalizer APO is newly installed or has no
    playback device selected, setup opens the Device Selector. Tick the output you use,
    click OK, and restart Windows. To share it, send just this one file.
  - From a terminal:  PUBG-Audio.cmd devices    reopen the Device Selector
                      PUBG-Audio.cmd uninstall  remove the presets, restore the earlier config.txt
  - A downloaded copy shows "Windows protected your PC" once: More info > Run anyway.


ORIGINAL PLAYBACK TEST (2026-11-22)
-----------------------------------
The original setup used a Sennheiser PC 360 headset on the Realtek "Speakers" output.
Test tones were played through that output and recorded via loopback:
  - Preamp -12 dB      -> measured -11.8 dB
  - T2 (strong comp), -30 dBFS tone -> +8.8 dB  (offline prediction +8.6)
  - T2 (strong comp), -6 dBFS tone  -> -9.1 dBFS (offline prediction -8.7)
Loudness Equalization was off during the test. On your own output, leave any separate
loudness leveling off when comparing presets. Keep Windows audio enhancements enabled
for that output so Equalizer APO can run.


UPDATES (v1.0.2 and later)
--------------------------
When the panel opens it asks GitHub for the latest release. If there is a newer one, the version
at the bottom right becomes an "Update to v..." button. It shows what is new and asks first. Then it
downloads PUBG-Audio.cmd, checks its SHA-256 against GitHub, replaces your copy and reopens the
panel. The active preset, volume and headset correction are kept. If anything fails, your copy stays as it was.
  - Untick "Check for updates" in the panel to stop contacting GitHub.
  - In a git project folder the button opens the release page instead of replacing the file.


APPEARANCE
----------
Dark mode is the default. Tick "Light mode" at the bottom of the panel to switch
the panel and its dialogs to a light theme. The panel remembers your choice.


SWITCHING PRESETS (1 = start here)
-------
The built-in processed presets are loudness-matched to Bypass and end with a -1 dBFS limiter.
The compressor presets (panel 1, 2, 3, 5) and Kredozzz EQ (6) are matched at normal game level
(steady noise at -20 dBFS), since 2026-12-27. With the compressor presets, louder sounds come
out quieter than Bypass and quieter sounds louder.
The other presets are matched on the synthetic event signal (footsteps, gunshots, rumble).
Chain: headset correction -> game EQ and/or compressor -> match gain -> volume slider -> limiter.
TGLTN EQ: 120/400/800/2k +8 dB, 4k-16k +10 dB (deep bass and 250 Hz untouched).
Compressor (based on the original Peace ReaComp settings): -34.5 dB, 3:1, 1/25 ms,
knee 10, +12 wet, stereo-linked, with 3 ms of lookahead latency.
Hover a panel button for its full description.

  0  Bypass               reference, nothing (no headset correction either)
  1  TGLTN Balanced       RECOMMENDED. Compressor ignores bass below 150 Hz, so explosions
                          and vehicles don't push footsteps down. Best all-round.
  2  TGLTN Max Footsteps  1 with the compressor starting at -40 dB: most lift for distant
                          footsteps, but also lifts wind/rain/ambience the most.
  3  TGLTN Classic        compressor without bass filter: strongest lift for quiet
                          footsteps, but bass and explosions pull footsteps down with them.

  4  DoveSonic Footsteps  The published six-band EQ with the final limiter.
  5  DoveSonic Balanced   Preset 4's EQ with preset 1's bass-filtered compressor.
  6  Kredozzz EQ          Published graphic EQ with a broad 2-6 kHz boost and a treble taper.

  7  Peak Tamer           Former T6. High-threshold compression for loud peaks.
  8  Bass Trim            Gentle -3 dB low shelf at 120 Hz for vehicle and explosion rumble.

  DoveSonic EQ source: https://dovesonic.com/guides/pubg-audio-settings-eq-guide
  Kredozzz EQ source: https://www.youtube.com/watch?v=Lxzs0OpIZ_w
  Presets 4-8 are available for direct selection and as optional blind-test entries.
  All gains were matched offline (EQ and ReaComp) with headset correction off.
  Display numbers follow the panel order. Saved selections and the PowerShell -Preset option
  use stable IDs from presets.json. For example, panel item 5 DoveSonic Balanced has ID 7.
  Earlier TGLTN numbering: ID 1 was old 3 (bass filter), ID 2 was old 4 (max footsteps), ID 3 was old 2.

  Hidden presets (generated in presets\ here, not installed): T1-T5 and T7-T10.
  To bring one back: add its id to $PanelIds in tools\build_presets.ps1, run it,
  double-click PUBG-Audio.cmd.

CUSTOM PRESETS
--------------
Open Customize... and choose any built-in or saved preset in Start from. Bypass gives
you an empty EQ and compressor. The editor opens beside the panel. Hover over the
EQ graph to see the frequency, both gains, and the change in dB. The graph shows
the starting preset and draft from 20 Hz to 20 kHz at a 48 kHz reference.
  - Add, disable, remove, or reset EQ bands. The editor supports graphic points,
    bell, shelf, and pass filters. Copy EQ or compressor settings from another preset.
  - Adjust ReaComp in dB, Hz, and milliseconds. The Output tab controls whether
    this preset uses the shared headset correction and main-panel volume. Each
    custom preset has its own output trim and a final -1 dBFS limiter.
  - Use A and B to listen to the starting preset and draft. Use output trim to
    compare them at a similar loudness. Stop preview or close the editor to
    return to your previous audio. Save & apply activates your saved preset.
  - Find saved presets under My presets and in the Blind test list. When a saved
    preset is active, the panel says "MY PRESET ACTIVE" and marks the dropdown
    with a checkmark. Open a saved preset in Customize to edit, rename, or copy
    it. User presets survive launcher updates and repairs.
  - To delete a saved preset, select it under My presets and click the trash button
    beside the list, or use Delete preset in Customize. The panel switches to Bypass
    if that preset was active. The file goes to the Recycle Bin under its C*.txt
    name. To undo, restore it there and reopen the panel.

VOLUME SLIDER (v1.0.4 and later)
--------------------------------
"Volume vs normal sound" in the panel sets how loud the presets are compared to Bypass, from
-10 to +10 dB. It is one setting for all processed presets, saved in volume.txt, so you can leave
Windows volume alone. 0 dB is the loudness-matched level. Double-click the slider to go back to 0.
  - Bypass is never changed. Blind tests ignore the slider and play the matched levels.
  - It sits before the limiter, so nothing clips, but high settings can squash gunshots.
  - The setting stays when PUBG-Audio.cmd updates the presets.

HEADSET CORRECTION
------------------
Panel button "Headset: ..." opens the AutoEq profile picker. Search for your model, pick
a profile, and click "Use selected". The panel downloads the correction into headset.txt.
The selection is shared by all processed presets and stays selected when you change
playback devices. Choose "No correction" to clear it or if your model isn't listed.
The picker can suggest search terms from USB or Bluetooth device names. For an analog
headset plugged into a sound card, search by model name manually.
  - AutoEq's own preamp is left out on purpose: measured, it made presets 1.4-3.5 dB quieter
    and cost 2-3 dB of footstep lift. Without it every tested headset stayed within ~1 dB
    of the matched loudness. The limiter still keeps peaks under -1 dBFS.
  - AutoEq aims for neutral (music) sound: it evens out the headset's own peaks and dips so
    the TGLTN EQ sounds about the same on any headset. It doesn't add footstep lift itself.
  - The pick stays when PUBG-Audio.cmd updates the presets.

Presets 1-3 offline measurements (synthetic PUBG-like test signal through Equalizer APO;
dB relative to Bypass; no headset correction):

  Preset                 Footsteps(quiet)  Footsteps-vs-gunshot  Gunshot  Peak dBFS
  1 TGLTN Balanced            +8.6             +16.4               -7.8     -6.9
  2 TGLTN Max Footsteps       +8.8             +16.6               -7.8     -6.8
  3 TGLTN Classic             +9.0             +16.4               -7.4     -6.4
Footsteps during vehicle/explosion rumble:  1 -2.3   2 -2.3   3 -3.8
Before the 2026-12-27 rematch these presets were 8-10 dB louder than Bypass at game level.
Heavy compression lifts steady background (wind, rain, ambience) by the same amount,
so footsteps get louder but not clearer relative to a constant background.
These are numbers, not listening results. Real PUBG audio differs. Your ears decide.
EDITING (always in this project folder, never in Program Files)
-------
The installed folder is a copy: PUBG-Audio.cmd overwrites it with what the project builds.
- Presets: edit the $presets table in tools\build_presets.ps1, then run this from the project folder:
    .\tools\build_presets.ps1
  It writes presets\ and rebuilds PUBG-Audio.cmd. Double-click PUBG-Audio.cmd to install.
- Re-measure loudness-match gains from the project folder (rewrites tools\match_gains.json, presets\, PUBG-Audio.cmd):
    .\tools\measure_presets.ps1 -Calibrate
  The script finds Equalizer APO and its config folder from the Windows registry.
  It uses Benchmark.exe's default file output, so there's no playback device to configure.
  For calibration, presets\headset.txt must say "none".
  Both reporting and calibration temporarily replace the live config.txt while rendering.
  Close the panel and other config editors, and run only one measurement at a time.
  Each run keeps its WAVs and config-before-measurement.txt in its own pubg-measure-* folder
  under your Windows temp directory. The script prints the recovery path before changing
  the live config and restores it when the run ends, including after a render error.
  If the run is forcibly stopped or restoration fails, copy that recovery file over the
  live config.txt path shown in the same message.
- Panel: edit src\PUBG-Audio.ps1, then run tools\build_portable.ps1 (or build_presets.ps1).
- Version shown by the launcher and at the bottom right of the panel (hover for the build ID): $AppVersion in
  src\PUBG-Audio.ps1. Raise it for each GitHub release. The update check needs the release tag
  vX.Y.Z to match it and PUBG-Audio.cmd attached under exactly that name.
- Installer/launcher logic: tools\portable_template.cmd, then tools\build_portable.ps1.
- ReaComp raw values: Thresh = linear gain (0.0188365 = -34.5 dB), Ratio = (ratio-1)/99,
  Attack = ms/500, Release = ms/5000, Knee = dB/24 (also in tools\build_presets.ps1).
- To try settings by ear first: panel > Tools > Equalizer APO Configuration Editor, open a preset,
  use the VST plugin's "Open panel" for ReaComp's GUI and meter. Copy what you like back into
  build_presets.ps1 - the next launch of PUBG-Audio.cmd overwrites edits made in Program Files.

RESTORING NORMAL AUDIO
----------------------
- No added processing: preset 0 (panel button "0 Bypass").
- To disable Equalizer APO on an output, open panel > Tools > Equalizer APO Device Selector
  (or run PUBG-Audio.cmd devices), untick that output, and restart Windows.
- To restore the Equalizer APO config saved before PUBG Audio setup, run PUBG-Audio.cmd uninstall.
  The original project's Peace configuration is archived in src\previous-setup-20261122\.

FILES
-----
  This project (source of truth):
    PUBG-Audio.cmd                 installer + launcher (built; don't edit)
    src\PUBG-Audio.ps1             panel
    src\previous-setup-20261122\   old config (its ReaComp line = compressor of presets 1-3)
    presets\                       generated presets (panel + hidden)
    tools\                         build_presets, build_portable, measure_presets, template
    backup\                        config folder copy from before Peace was uninstalled
  Installed copy:   C:\Program Files\EqualizerAPO\config\PUBG\  (+ version.txt = build id)
  Custom presets:   C*.txt files in the installed PUBG folder, with stable IDs
  Active selection: C:\Program Files\EqualizerAPO\config\config.txt
  Blind test results: C:\Program Files\EqualizerAPO\config\PUBG\blind\  (one CSV per test)

TOOLS MENU (panel > "Tools...")
-------------------------------
  Equalizer APO Configuration Editor   look at / try out presets (edits are overwritten by
                                       the next PUBG-Audio.cmd launch; saving config.txt there makes the
                                       panel show "Custom" - click a preset to fix it)
  Equalizer APO Device Selector (admin)  enable Equalizer APO for your playback device,
                                       then restart Windows
  Windows Sound                        classic Sound panel: default device, Enhancements tab
  Folder: config\PUBG                  installed presets, headset.txt, volume.txt, panel files
  Folder: config\PUBG\blind            blind test results (CSV per test)

HEALTH CHECK (orange bar at the top of the panel)
-------------------------------------------------
The panel checks the audio setup shortly after it opens and every 3 seconds thereafter. When it
finds a problem, it shows a warning with a Fix button.
  Sound goes to <device>, which Equalizer APO is not on   Switch Windows back to an output
      with Equalizer APO, or tick the device you want in the Device Selector and restart.
                                                            Fix: open Device Selector
  Equalizer APO was added to <device> after Windows started   it works only after a restart.
                                                            Fix: restart Windows... (asks first)
  Audio enhancements are off for <device>   that also bypasses Equalizer APO.
                                                            Fix: open Windows Sound
  ReaComp / the active preset file / headset.txt is missing  Fix: run PUBG-Audio.cmd (repairs)
"Restart pending" works from a note of which outputs had Equalizer APO when Windows started
(PUBG\health.json, renewed every boot): clicking OK in the Device Selector without a change does
not trigger it. Check any separate loudness leveling in your audio driver's settings.

THINGS TO KNOW
--------------
- Processing applies to all apps playing through an output with Equalizer APO enabled.
- In PUBG: use stereo headphones output with HRTF enabled.

TEST PROTOCOL
-------------
1. Close music/video/Discord while comparing (everything on the device is processed).
2. Keep PUBG master volume, Windows volume, and any physical volume control on your
   headset or speakers steady during a session. The compressor depends on the in-game level.
3. Training mode: same spot, a friend/bot walking the same route, same weapons.
4. Blind: panel "Blind test..." (see BLIND TEST below), rate each sample 1-5.
5. Do it on two different days before deciding.

BLIND TEST
----------
Panel "Blind test..." opens its own window (the main panel waits until it closes).
  Custom presets play with their saved output trim.
  Settings (remembered): which presets take part (1-3 checked on first use),
    time per sample (10 s - 10 min, default 2 min), rounds (each preset once per round),
    voice at each switch + volume, hotkeys + modifier, what to play after the test.
  Order: balanced shuffle - every preset equally often, never the same one twice in a row.
  Each switch: config.txt only says "BLIND sample N" and plays a copy of the preset
    (_blind_active.txt), so nothing on screen gives it away. The voice says "Sample N".
  Rate with the 1-5 buttons (they rate the sample selected in the list, so you can fix an
    earlier one) and add a note if you like. Pause, Skip, "Stop and reveal".
  Hotkeys (default Ctrl+Alt; only registered while a test runs, released when it ends,
  so they never clash with game binds in normal play):
    F1-F5 rate the current sample    F9 pause/resume    F10 skip
    F12 say status (sample, time left, rating)
  If another program already uses a combo, the window lists it in orange: pick another
  modifier (Ctrl+Shift or Ctrl+Alt+Shift).
  Results: average and all ratings per preset (best first), then every sample. Saved as
  blind\blind_test_<date>_<time>.csv (also when you close the window mid-test).
  "All results" (settings and results screens) combines every saved test: per preset the
  number of tests, ratings, average and range (lowest-highest), best first; below it the
  list of tests with each one's best preset. Untick a test to leave it out (e.g. a bad
  session). Presets are matched by name; one no longer in the panel shows "(removed)".
  Afterwards it switches back to the preset you had (or the one picked in settings).
  In PUBG, Ctrl = walk and Alt = free look, so the combo makes you walk/free-look for a
  moment - harmless in training mode. The game never sees the F-key itself.
