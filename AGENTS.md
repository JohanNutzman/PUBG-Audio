# PUBG Audio project guide

PUBG Audio is a Windows PowerShell 5.1 and WinForms preset switcher for Equalizer APO and x64 ReaComp. The root `PUBG-Audio.cmd` bundles setup, repair, and launch in one file. See [README.txt](README.txt) for user workflows, preset descriptions, and recorded measurements.

## Where to make changes

| Change | Edit |
| --- | --- |
| Panel, preset switching, AutoEq picker, blind tests, or health checks | [src/PUBG-Audio.ps1](src/PUBG-Audio.ps1) |
| Custom preset editor, saved profiles, or EQ response chart | [src/PresetEditor.ps1](src/PresetEditor.ps1), [src/Presets.ps1](src/Presets.ps1), [src/EqCurve.cs](src/EqCurve.cs) |
| Editor window placement and dark controls | [src/PresetEditorControls.cs](src/PresetEditorControls.cs) |
| EQ, ReaComp chains, preset names, or which presets appear | [tools/build_presets.ps1](tools/build_presets.ps1). `$PanelIds` sets the membership and order of presets in the panel, blind-test choices, and launcher. |
| Loudness-match gains | [tools/match_gains.json](tools/match_gains.json), keyed by preset ID. |
| Setup, repair, Device Selector, or uninstall | [tools/portable_template.cmd](tools/portable_template.cmd) |
| Launcher packaging | [tools/build_portable.ps1](tools/build_portable.ps1) |
| Synthetic measurement and analysis | [tools/measure_presets.ps1](tools/measure_presets.ps1) and [tools/AudioTools.cs](tools/AudioTools.cs). [tools/Loopback.cs](tools/Loopback.cs) is a separate WASAPI capture helper. |

The preset generator reads the first `VSTPlugin:` line in [src/previous-setup-20261122/config.txt](src/previous-setup-20261122/config.txt) for presets 1–3. Preserve that input when reorganizing historical files. `backup/` contains restoration snapshots. [PUBG_Audio_Prompt_v2.md](PUBG_Audio_Prompt_v2.md) records the original setup brief and its earlier preset numbering.

## Build from the project root

```powershell
# Panel or launcher changes
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\build_portable.ps1

# Preset definitions, included presets, or gain changes
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\build_presets.ps1
```

Both commands build locally without applying audio settings. `build_presets.ps1` regenerates `presets/` and calls `build_portable.ps1` unless given `-NoPortable`. `build_portable.ps1 -Out <path>` writes the launcher to a different path using the current generated presets.

Regenerate `PUBG-Audio.cmd`, `presets/presets.json`, and the numbered preset files from their sources whenever the corresponding inputs change. The packer requires ASCII in the template and every embedded file, normalizes the payload to CRLF, and reserves lines starting with `#@@` for delimiters. It derives the build ID from the template and payload. The current manifest ships presets 0–8. T1–T5 and T7–T10 are generated for reference and can be added via `$PanelIds`.

## Runtime details to preserve

- The launcher gets the APO install and config paths from `HKLM:\SOFTWARE\EqualizerAPO`. The usual layout is `C:\Program Files\EqualizerAPO\config\PUBG\`. The panel reads `presets.json` beside itself and controls `config.txt` in the parent directory. Test panel arguments from a staged or installed copy with that layout.
- The manifest's `Number` follows panel order. Its `Id` stays fixed across reordering and is used in active markers, blind-test settings, and `-Preset` commands.
- `config.txt` normally starts with `# PUBG-Audio active:` and includes exactly one `PUBG\` preset file. Blind samples use the same marker and include `_blind_active.txt`. Preset 0 is an empty processing chain and is the installer's fallback.
- Presets 1–8 include `headset.txt` before their game EQ or compressor. The launcher creates the installed `headset.txt` if missing and preserves an existing selection during repair. `presets/headset.txt` is the local measurement input. They also include `volume.txt` (the panel's volume slider, -10 to +10 dB) between the match gain and the limiter. The launcher creates and preserves it the same way, blind samples leave it out, and `build_presets.ps1` resets the local `presets/volume.txt` to 0 dB for measurements. Preserve stereo-linked compression and the final limiter when changing the processed chains.
- The launcher repairs payload drift on launch. If the panel was already open, reopen it to pick up source or manifest changes. The panel defaults to Bypass on close. Blind results live in `config/PUBG/blind/` and are grouped by preset title because IDs have changed. Renaming a title affects grouping with earlier results.
- The panel's `-Health` switch outputs JSON and may update `health.json`. Restart detection compares the currently hooked outputs with the per-boot snapshot. Device Selector can rewrite registry entries even when the selection stays the same.

Custom presets are discovered from C<guid>.txt files alongside the built-in manifest. Keep
these files outside the launcher payload. The editor uses _preview_active.txt and
_preview_restore.json to restore the previous config after an interrupted preview.

## Verify without changing live audio

For build and installer changes, use the built launcher with a disposable `PUBG_TEST_ROOT`. Run this from the project root in a fresh PowerShell session and keep that session for the checks below.

```powershell
$env:PUBG_TEST_ROOT = Join-Path $env:TEMP ('pubg-audio-test-' + [guid]::NewGuid().ToString('N'))
$mockConfig = Join-Path $env:PUBG_TEST_ROOT 'config\config.txt'
$mockPanel = Join-Path $env:PUBG_TEST_ROOT 'config\PUBG\PUBG-Audio.ps1'
New-Item -ItemType Directory -Path (Split-Path $mockConfig) | Out-Null
New-Item -ItemType File -Path (Join-Path $env:PUBG_TEST_ROOT 'VSTPlugins\reacomp-standalone.dll') -Force | Out-Null
Set-Content -LiteralPath $mockConfig -Value '# Previous config' -Encoding Ascii
.\PUBG-Audio.cmd
powershell.exe -NoProfile -ExecutionPolicy Bypass -File $mockPanel -Preset 2 -Quiet
Get-Content -LiteralPath $mockConfig
```

Expect Bypass on first launch and the preset 2 marker and include after the panel command. Edit or delete a packed preset in the mock `config\PUBG\` and relaunch to verify repair. Check that the selected preset and any custom mock `headset.txt` and `volume.txt` survive. Run `.\PUBG-Audio.cmd uninstall` to verify restoration of the seeded config, then clear the process setting with `Remove-Item Env:PUBG_TEST_ROOT` or close the test shell. The mock covers normal launch, repair, and uninstall. Run the staged panel script directly for WinForms checks. Use an installed Equalizer APO for Device Selector and live playback checks.

## Measure and calibrate

`measure_presets.ps1` reads `InstallPath` and `ConfigPath` from the 64-bit registry key `HKLM:\SOFTWARE\EqualizerAPO`. It looks for `Benchmark.exe` in the install directory and uses the install directory's `config` subfolder when `ConfigPath` is absent. It renders WAV files with Benchmark.exe's default device context and requires no Windows playback endpoint.

Even a reporting run temporarily rewrites live `config.txt`. Close the panel and other config writers and run only one measurement at a time. Each run keeps its WAVs and a byte-for-byte backup named `config-before-measurement.txt` in a unique `pubg-measure-*` directory under the Windows temp directory. The script prints both paths before changing the live config and restores the original from the backup in `finally`. If the process is forcibly stopped or restoration fails, copy the backup over the live `config.txt` using the printed paths.

For calibration, start with `# Headset correction: none` in `presets/headset.txt`. `-Calibrate` rewrites gains and rebuilds presets and the launcher. When reporting measurements, name the benchmark signal or, for a separate live test, the playback endpoint used.
