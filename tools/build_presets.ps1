<#
  Generates the PUBG preset files for Equalizer APO into <project>\presets\ (panel + hidden ones),
  then rebuilds <project>\PUBG-Audio.cmd (skip with -NoPortable).

  Edit the $presets table below, then run:
    powershell -ExecutionPolicy Bypass -File build_presets.ps1
  and double-click PUBG-Audio.cmd: it sees the new build and installs it (no admin needed).
  Loudness-match gains are read from match_gains.json (written by measure_presets.ps1).
  Old-setup source (its ReaComp line is the compressor of presets 1-3): <project>\src\previous-setup-20261122\
#>
param(
    [switch]$NoPortable,
    [string]$GainsFile = (Join-Path $PSScriptRoot 'match_gains.json')
)
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture
function F([double]$v) { $v.ToString('0.######', $inv) }
function Lin([double]$db) { [math]::Pow(10, $db / 20) }

$Root = Split-Path $PSScriptRoot
$outDir = Join-Path $Root 'presets'
# Ordered preset IDs for the panel, blind-test choices and launcher payload.
# Other presets are still generated and can be added here.
$PanelIds = '0', '1', '2', '3', '4', '7', '8', '5', '6'
New-Item -ItemType Directory -Force $outDir | Out-Null

# ReaComp raw parameter mapping (measured from reacomp-standalone.dll):
#   Thresh/Wet/Dry = linear gain, Ratio = (r-1)/99 (1.0 = inf), Attack = ms/500,
#   Release = ms/5000, Pre-comp = ms/250, RMS size = ms/1000, Knee = dB/24,
#   Hipass/Lowpass = Hz/20000, SignIn/AudIn 0 = detector main input L+R (stereo-linked)
function ReaComp {
    param([double]$Thresh, [double]$Ratio, [double]$Attack, [double]$Release, [double]$Knee,
          [double]$Rms = 0, [double]$PreComp = 0, [double]$WetDb = 0, $DryDb = $null,
          [double]$HipassHz = 0, [double]$LowpassHz = 20000)
    $ratioRaw = if ($Ratio -ge 100) { 1 } else { ($Ratio - 1) / 99 }
    $dry = if ($null -eq $DryDb) { 3.16228e-08 } else { Lin $DryDb }
    'VSTPlugin: Library reacomp-standalone.dll' +
    ' Thresh ' + (F (Lin $Thresh)) + ' Ratio ' + (F $ratioRaw) + ' Attack ' + (F ($Attack / 500)) +
    ' Release ' + (F ($Release / 5000)) + ' Pre-comp ' + (F ($PreComp / 250)) + ' resvd 0' +
    ' Lowpass ' + (F ($LowpassHz / 20000)) + ' Hipass ' + (F ($HipassHz / 20000)) +
    ' SignIn 0 AudIn 0 Dry ' + $dry.ToString('0.######e+00', $inv) + ' Wet ' + (F (Lin $WetDb)) +
    ' PreviewF 0 "RMS size" ' + (F ($Rms / 1000)) + ' Knee ' + (F ($Knee / 24)) +
    ' AutoMkUp 0 AutoRel 0 ClsAttk 0 AntiAls 0'
}

$eqPubg = @(
    'Preamp: -3 dB'
    'Filter: ON PK Fc 60 Hz Gain -3 dB Q 0.80'
    'Filter: ON PK Fc 250 Hz Gain -2 dB Q 1.10'
    'Filter: ON PK Fc 1000 Hz Gain 1 dB Q 1.00'
    'Filter: ON PK Fc 3000 Hz Gain 2 dB Q 1.20'
)
$eqAggressive = @(
    'Preamp: -6 dB'
    'Filter: ON LSC Fc 100 Hz Gain -4 dB Q 0.71'
    'Filter: ON PK Fc 250 Hz Gain -2 dB Q 1.10'
    'Filter: ON PK Fc 2000 Hz Gain 3 dB Q 1.00'
    'Filter: ON PK Fc 4000 Hz Gain 3 dB Q 1.40'
)
# "PUBG TGLTN.peace" (Peace graphic EQ, no preamp), copied 1:1.
$eqTgltn = @(
    'GraphicEQ: 30 0; 60 0; 120 8; 250 0; 400 8; 800 8; 2000 8; 4000 10; 8000 10; 16000 10'
)
# Published six-band curve: https://dovesonic.com/guides/pubg-audio-settings-eq-guide
$eqDoveSonic = @(
    'Filter: ON PK Fc 150 Hz Gain 3 dB Q 4.00'
    'Filter: ON PK Fc 450 Hz Gain -2 dB Q 5.20'
    'Filter: ON PK Fc 1010 Hz Gain 3 dB Q 4.50'
    'Filter: ON PK Fc 1505 Hz Gain 2.5 dB Q 6.00'
    'Filter: ON PK Fc 2300 Hz Gain 4.5 dB Q 4.50'
    'Filter: ON PK Fc 4100 Hz Gain 6 dB Q 3.50'
)
$eqBassTrim = 'Filter: ON LSC Fc 120 Hz Gain -3 dB Q 0.71'
# Published GraphicEQ from the video description: https://www.youtube.com/watch?v=Lxzs0OpIZ_w
$eqKredozzz = 'GraphicEQ: 31 0; 62 -1; 125 -2; 250 -3; 500 -2; 1000 0; 2000 8; 4000 9; 6000 7; 16000 0'
$compMild    = ReaComp -Thresh -15 -Ratio 2 -Attack 5 -Release 120 -Knee 6 -Rms 5
$compStrong  = ReaComp -Thresh -18 -Ratio 4 -Attack 0 -Release 80 -Knee 3 -Rms 0
$compTamer   = ReaComp -Thresh -10 -Ratio 8 -Attack 0 -Release 60 -Knee 2 -Rms 0
$compStrHP   = ReaComp -Thresh -18 -Ratio 4 -Attack 0 -Release 80 -Knee 3 -Rms 0 -HipassHz 150
$compPar     = ReaComp -Thresh -30 -Ratio 8 -Attack 1 -Release 100 -Knee 6 -Rms 0 -WetDb -6 -DryDb 0
# Safety limiter: second ReaComp as a peak limiter at -1 dBFS (not counted as a compressor).
$limiter     = ReaComp -Thresh -1 -Ratio 100 -Attack 0 -Release 50 -Knee 0 -Rms 0

# id, file, title, description, chain
# T-prefixed presets are hidden test references. Panel presets 1-8 are added below.
$presets = @(
    @{ Id='0'; File='P0_Bypass';            Title='Bypass';                       Desc='Reference: no EQ, no compression, no gain.'; Chain=@() }
    @{ Id='T1'; File='T1_Mild_Comp';        Title='Mild compression';             Desc='-15 dB, 2:1, 5/120 ms, knee 6, RMS 5'; Chain=@($compMild) }
    @{ Id='T2'; File='T2_Strong_Comp';      Title='Strong compression';           Desc='-18 dB, 4:1, 0/80 ms, knee 3, RMS 0'; Chain=@($compStrong) }
    @{ Id='T3'; File='T3_PUBG_EQ';          Title='PUBG EQ only';                 Desc='60/250 Hz cut, 1/3 kHz boost'; Chain=$eqPubg }
    @{ Id='T4'; File='T4_Mild_Comp_EQ';     Title='Mild compression + PUBG EQ';   Desc='EQ -> mild comp'; Chain=($eqPubg + $compMild) }
    @{ Id='T5'; File='T5_Strong_Comp_EQ';   Title='Strong compression + PUBG EQ'; Desc='EQ -> strong comp'; Chain=($eqPubg + $compStrong) }
    @{ Id='T7'; File='T7_Strong_Comp_HPF';  Title='Strong comp + detector HPF';   Desc='T2 + 150 Hz detector highpass'; Chain=@($compStrHP) }
    @{ Id='T8'; File='T8_Parallel_Comp';    Title='Parallel compression';         Desc='-3 dB pre, -30 dB 8:1, wet -6 / dry 0'; Chain=@('Preamp: -3 dB', $compPar) }
    @{ Id='T9'; File='T9_Aggressive_EQ';    Title='Aggressive footstep EQ';       Desc='Exaggerated reference EQ'; Chain=$eqAggressive }
    @{ Id='T10'; File='T10_TGLTN_EQ';       Title='TGLTN EQ only';                Desc='120/400/800/2k +8, 4k-16k +10 (PUBG TGLTN.peace)'; Chain=$eqTgltn }
)

# The setup that was active before the PUBG presets existed (2026-11-22); its config.txt holds the ReaComp line.
$bk = Get-Item (Join-Path $Root 'src\previous-setup-20261122') -ErrorAction SilentlyContinue

# TGLTN presets 1-3 use the old Peace chain's compressor
# (ReaComp -34.5 dB, 3:1, 1/25 ms, knee 10, RMS 5, pre-comp 3 ms, +12 wet) after the TGLTN EQ.
# Every processed panel preset starts with the headset correction picked in the panel (AutoEq);
# the default headset.txt has no filters, so without a pick they sound exactly as before.
if ($bk) {
    $prevVst = Get-Content (Join-Path $bk.FullName 'config.txt') | Where-Object { $_ -match '^\s*VSTPlugin:' }
    $oldComp = @($prevVst)[0]
    $oldCompHpf = $oldComp -replace '\bHipass \S+', ('Hipass ' + (F (150 / 20000)))
    $oldCompHpf40 = $oldCompHpf -replace '\bThresh \S+', ('Thresh ' + (F (Lin -40)))
    $hs = '# Headset correction (picked in the panel; empty = none)', 'Include: headset.txt'
    $presets += @{ Id='1'; File='P1_TGLTN_Balanced';      Title='TGLTN Balanced';
                   Desc='Recommended. TGLTN EQ + compressor that ignores bass below 150 Hz: footsteps lifted ~9 dB at matched game volume, explosions and vehicles do not push them down.'
                   Chain=@($hs) + @($eqTgltn) + @($oldCompHpf) }
    $presets += @{ Id='2'; File='P2_TGLTN_Max_Footsteps'; Title='TGLTN Max Footsteps';
                   Desc='Balanced, but the compressor starts at -40 dB: most lift for distant footsteps, and also for background noise (wind, rain).'
                   Chain=@($hs) + @($eqTgltn) + @($oldCompHpf40) }
    $presets += @{ Id='3'; File='P3_TGLTN_Classic';       Title='TGLTN Classic';
                   Desc='TGLTN EQ + compressor without a bass filter: most lift for quiet footsteps, but bass and explosions also turn footsteps down.'
                   Chain=@($hs) + @($eqTgltn) + @($oldComp) }
    $presets += @{ Id='4'; File='P4_DoveSonic_Footsteps'; Title='DoveSonic Footsteps';
                   Desc='Published DoveSonic six-band EQ with narrow boosts for footstep detail. No compressor besides the final limiter.'
                   Chain=@($hs) + $eqDoveSonic }
    $presets += @{ Id='5'; File='P5_Peak_Tamer';         Title='Peak Tamer';
                   Desc='High-threshold compression for loud peaks. No game EQ. Based on the former T6 preset.'
                   Chain=@($hs) + @($compTamer) }
    $presets += @{ Id='6'; File='P6_Bass_Trim';          Title='Bass Trim';
                   Desc='Gentle -3 dB low shelf at 120 Hz to reduce rumble. No compressor besides the final limiter.'
                   Chain=@($hs) + @($eqBassTrim) }
    $presets += @{ Id='7'; File='P7_DoveSonic_Balanced'; Title='DoveSonic Balanced';
                   Desc='The DoveSonic six-band EQ with the same bass-filtered compressor as TGLTN Balanced.'
                   Chain=@($hs) + $eqDoveSonic + @($oldCompHpf) }
    $presets += @{ Id='8'; File='P8_Kredozzz_EQ';       Title='Kredozzz EQ';
                   Desc='Published Kredozzz graphic EQ: reduced low mids, broad 2-6 kHz boost and tapered upper treble. Final limiter only.'
                   Chain=@($hs) + @($eqKredozzz) }
}
$gains = @{}
if (Test-Path $GainsFile) {
    (Get-Content $GainsFile -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $gains[$_.Name] = [double]$_.Value }
}

$entriesById = @{}
foreach ($p in $presets) {
    $lines = @(
        "# PUBG preset $($p.Id): $($p.Title)"
        "# $($p.Desc)"
        '# Generated by build_presets.ps1. Chain: [headset correction] -> EQ -> compressor -> match gain -> volume slider -> safety limiter.'
        ''
    )
    if ($p.Chain.Count -gt 0) {
        $lines += $p.Chain
        $g = if ($gains.ContainsKey($p.Id)) { $gains[$p.Id] } else { 0 }
        $lines += ''
        $lines += '# Loudness-match gain (makes this preset as loud as Bypass). Comment out to disable.'
        $lines += 'Preamp: ' + (F ([math]::Round($g, 1))) + ' dB'
        $lines += '# Volume slider in the panel (0 dB = as loud as Bypass)'
        $lines += 'Include: volume.txt'
        $lines += '# Safety limiter -1 dBFS'
        $lines += $limiter
    }
    $path = Join-Path $outDir ($p.File + '.txt')
    [IO.File]::WriteAllLines($path, [string[]]$lines, (New-Object Text.UTF8Encoding($false)))
    $entriesById[$p.Id] = $p
}

# Drop preset files from earlier builds (renamed/removed presets).
$made = @($presets | ForEach-Object { $_.File + '.txt' })
Get-ChildItem $outDir -File | Where-Object { $_.Name -match '^[PT]\d+_.+\.txt$' -and $made -notcontains $_.Name } | Remove-Item

# Default headset.txt so measure_presets.ps1 can render the presets from this folder (the installer makes its own).
$hsFile = Join-Path $outDir 'headset.txt'
if (-not (Test-Path $hsFile)) { [IO.File]::WriteAllText($hsFile, "# Headset correction: none
") }
# Same for the volume slider: measurements and calibration run at 0 dB.
[IO.File]::WriteAllText((Join-Path $outDir 'volume.txt'), "Preamp: 0 dB`r`n")

# Numbers follow the display order. IDs continue to identify saved selections and preset files.
$number = 0
$index = @(foreach ($id in $PanelIds) {
    $entry = $entriesById[$id]
    if ($entry) {
        [pscustomobject]@{ Id = $entry.Id; Number = $number; File = $entry.File + '.txt'; Title = $entry.Title; Desc = $entry.Desc }
        $number++
    }
})
$index | ConvertTo-Json | Set-Content (Join-Path $outDir 'presets.json') -Encoding UTF8
"Wrote $($index.Count) panel presets (+ hidden ones) to $outDir"
if (-not $NoPortable) { & (Join-Path $PSScriptRoot 'build_portable.ps1') }
