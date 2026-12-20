# Install and configure Equalizer APO + ReaComp for PUBG (v2)

> Historical setup brief. See [README.txt](README.txt) for the current presets and
> [AGENTS.md](AGENTS.md) for development and verification.

You have computer access to my Windows PC, including the ability to download software, install applications, edit configuration files, and interact with the Windows GUI.

## Goal

Install **Equalizer APO with the ReaComp VST compressor** and configure multiple PUBG audio presets that I can switch between quickly to compare footstep audibility, gunshot loudness, and directional accuracy.

Prioritize: directional accuracy, low latency, sound quality, stability, safe volume, and **fair** A/B comparison (loudness-matched, optionally blind).

## Headset

Sennheiser G4ME PC 360 — analog, open-back, separate 3.5 mm headphone and mic plugs.

- Identify which output it uses (onboard Realtek front/rear jack, a USB adapter, or a USB mic's headphone jack). Confirm with me before configuring.
- Configure only that playback endpoint. Do not touch any microphone/capture device.
- Endpoint: stereo (2.0), 48 kHz / 24-bit. Disable Realtek virtual surround / headphone virtualization / loudness.
- Check AutoEq results for a "Sennheiser PC 360" profile. If one exists, add Preset 10 (AutoEq correction) and Preset 11 (AutoEq + PUBG EQ). Do not invent headset corrections without measurement data.

## 1. Install the software

Official sources only:

- Equalizer APO: https://sourceforge.net/projects/equalizerapo/ (64-bit build)
- ReaPlugs: https://www.reaper.fm/reaplugs/ (**x64** build — the 32-bit plugin will not load in Equalizer APO's 64-bit host)

Tasks:

1. Check whether either is already installed (also check for Peace or other Equalizer APO front-ends that write `config.txt`).
2. Back up the entire existing Equalizer APO `config` folder before changing anything.
3. Install the latest stable versions only if needed. No bundled utilities, toolbars or drivers.
4. Identify the playback endpoint the headset uses and enable Equalizer APO for that endpoint only.
5. Install ReaComp x64 and load it via Equalizer APO's `VSTPlugin:` command.
6. Verify Equalizer APO and ReaComp actually process audio.
7. Ask before any reboot. I will be present for UAC prompts.

## 2. Signal chain (all presets)

Fixed order: **Preamp/EQ → ReaComp → loudness-match gain → safety limiter**.

- ReaComp detector: **Main input L+R (stereo-linked)**. Never unlinked per-channel compression — it reduces interaural level differences and hurts direction.
- Auto makeup gain: off. Use an explicit per-preset gain instead (see Section 4).
- Exactly one compressor per preset (a final safety limiter/clipper is allowed and is not counted as a compressor).

## 3. Presets

All compressor values are starting points, not guaranteed optimal.

### Preset 0 — Bypass (reference)
Empty processing chain. No EQ, no compression, no gain.

### Preset 1 — Mild compression
| Threshold | Ratio | Attack | Release | Knee | RMS | Pre-comp | Wet | Dry |
|---|---|---|---|---|---|---|---|---|
| −15 dB | 2:1 | 5 ms | 120 ms | 6 dB | 5 ms | 0 ms | 0 dB | −inf |

### Preset 2 — Strong compression
| Threshold | Ratio | Attack | Release | Knee | RMS | Pre-comp | Wet | Dry |
|---|---|---|---|---|---|---|---|---|
| −18 dB | 4:1 | 0 ms | 80 ms | 3 dB | 0 ms | 0 ms | 0 dB | −inf |

### Preset 3 — PUBG EQ only
```text
Preamp: -3 dB
Filter 1: ON PK Fc 60 Hz Gain -3 dB Q 0.80
Filter 2: ON PK Fc 250 Hz Gain -2 dB Q 1.10
Filter 3: ON PK Fc 1000 Hz Gain 1 dB Q 1.00
Filter 4: ON PK Fc 3000 Hz Gain 2 dB Q 1.20
```

### Preset 4 — Mild compression + PUBG EQ (1 + 3)
### Preset 5 — Strong compression + PUBG EQ (2 + 3)

### Preset 6 — Peak tamer
Threshold −10 dB, ratio 8:1, attack 0 ms, release 60 ms, knee 2 dB, RMS 0 ms. Caps gunshots/grenades, leaves footsteps untouched.

### Preset 7 — Strong compression + detector highpass
Preset 2 plus a ~150 Hz highpass on the detector (sidechain) so explosions/vehicle rumble do not pump the mix.

### Preset 8 — Parallel compression
Threshold −30 dB, ratio 8:1, attack 1 ms, release 100 ms, Wet −6 dB, Dry 0 dB, preamp −3 dB. Lifts quiet sounds while keeping transients.

### Preset 9 — Aggressive footstep EQ (exaggerated reference)
```text
Preamp: -6 dB
Filter 1: ON LS Fc 100 Hz Gain -4 dB
Filter 2: ON PK Fc 250 Hz Gain -2 dB Q 1.10
Filter 3: ON PK Fc 2000 Hz Gain 3 dB Q 1.00
Filter 4: ON PK Fc 4000 Hz Gain 3 dB Q 1.40
```

## 4. Loudness matching and safety

- Measure each preset's output loudness with the same test signal (e.g. pink noise / a PUBG gameplay recording) and add a fixed output gain per preset so every preset matches Preset 0 within ±0.5 dB.
- After the gain, apply a safety limiter/clipper at about −1 dBFS so no preset can clip.
- Never use automatic makeup gain.

## 5. Switching

- One preset file per preset (`presets\PresetN.txt`); VST state stored as `ChunkData` (or named parameters) inside each file.
- `config.txt` contains only the active `Include:` line, so exactly one chain is ever active. Equalizer APO reloads on change — no restart.
- Give my user account write access to the Equalizer APO `config` folder only, so switching needs no admin prompt.
- Desktop shortcut **PUBG Audio Presets** → menu showing the active preset, all presets, bypass, and "Open Configuration Editor".
- Per-preset desktop shortcuts with Windows shortcut keys (Ctrl+Alt+F1…) and an audible/visible confirmation of the selected preset, so I can switch without alt-tabbing.
- **Blind mode**: pick a random preset, hide which one, log it to a file; reveal afterwards.

## 6. Windows / system checks

Report (do not silently change) anything that interferes:

- Loudness Equalization, Windows Sonic / Dolby Atmos / DTS, virtual surround.
- OEM audio suites and APOs (Nahimic, Sonic Studio, Realtek Audio Console, G HUB, NVIDIA audio effects, etc.).
- Other EQ/compressor front-ends (Peace etc.) that could overwrite `config.txt`.
- Sample rate and channel configuration.

**Do NOT turn off the device's "Audio enhancements" toggle** — on Windows 11 that disables all APOs including Equalizer APO. Disable individual effects instead. Ask before disabling software I may use elsewhere.

PUBG: stereo headphones, in-game HRTF enabled.

## 7. Verify

1. Equalizer APO processes the correct endpoint (and only that one).
2. ReaComp loads and compresses: gain-reduction meter shows GR on a loud tone (−6 dBFS) and none on a quiet tone (−30 dBFS).
3. Every preset activates the intended chain; bypass removes all new processing.
4. Switching causes no unexpected gain, clipping, or instability.
5. Configuration survives reboot.

Do not claim PUBG listening performance is verified. I will do the subjective comparison in training mode.

## 8. README (desktop)

- How to switch presets, hotkeys, blind mode, and which preset is active.
- How to edit ReaComp settings and enable/disable EQ independently.
- How to restore normal Windows audio (empty config vs. disabling the device in Configurator).
- Where configs and backups are stored.
- Processing applies to the whole device (Discord etc. too).
- Test protocol: fixed PUBG master volume, Windows volume and headset volume wheel; same spot in training mode; blind runs; repeat on two days.

## 9. Work autonomously

Inspect, plan, implement. Use sensible defaults where unspecified. Ask before reboots, removing software, or changing drivers. Finish with a concise report: installed, configured, verified, limitations.
