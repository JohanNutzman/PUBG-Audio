<#
  PUBG Audio Presets - switcher for Equalizer APO.

  Usage:
    PUBG-Audio.ps1                 open the panel (keep it open, e.g. on your second monitor)
    PUBG-Audio.ps1 -Preset 2       activate stable preset ID 2 (spoken confirmation)
    PUBG-Audio.ps1 -Announce       speak the active preset
    PUBG-Audio.ps1 -Quiet ...      no speech

  How it works: config.txt holds exactly one "Include:" line pointing at a preset file,
  so only one processing chain is ever active. Equalizer APO reloads config.txt
  automatically - no restart needed. Processed presets also include headset.txt, the headset
  correction picked with the panel's "Headset" button (AutoEq profiles, downloaded on demand),
  and volume.txt, the panel's volume slider.
  The panel's "Blind test..." button opens a timed blind A/B test (see Show-BlindTest).
  Health check (Get-AudioHealth): the panel shows an orange warning when the presets cannot
  work (sound goes to a device without Equalizer APO, restart pending, enhancements off,
  files missing). PUBG-Audio.ps1 -Health also exposes the check as JSON for diagnostics.
#>
param([string]$Preset, [switch]$Announce, [switch]$Quiet, [switch]$Health)
$ErrorActionPreference = 'Stop'
$AppVersion = '1.1.3'                               # shown in the panel and launcher; match the GitHub release tag
$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ConfigDir = Split-Path -Parent $Dir
$ApoDir = Split-Path $ConfigDir                     # Equalizer APO install folder
$ConfigTxt = Join-Path $ConfigDir 'config.txt'
# PS 5.1 ConvertFrom-Json emits the whole array as ONE object; pipe it through ForEach to flatten.
$BuiltInIndex = @((Get-Content (Join-Path $Dir 'presets.json') -Raw | ConvertFrom-Json) | ForEach-Object { $_ })
# Older manifests have only IDs. Use their existing order for display numbers.
for ($i = 0; $i -lt $BuiltInIndex.Count; $i++) {
    if ($null -eq $BuiltInIndex[$i].Number) {
        $BuiltInIndex[$i] | Add-Member -NotePropertyName Number -NotePropertyValue $i -Force
    }
}
$PanelState = Join-Path $Dir 'panel.json'
$BlindDir = Join-Path $Dir 'blind'                  # one CSV per blind test
$BlindSettings = Join-Path $Dir 'blind_test.json'   # last used blind test settings
$BlindLegacyLog = Join-Path $Dir 'blind_log.csv'    # log of the old one-click "Blind sample" button
$Utf8 = New-Object Text.UTF8Encoding($false)
$Marker = '# PUBG-Audio active:'
. (Join-Path $Dir 'Presets.ps1')
Update-PresetIndex

function Get-Active {
    if (-not (Test-Path $ConfigTxt)) { return @{ Id = '?'; Text = 'config.txt missing' } }
    $first = (Get-Content -LiteralPath $ConfigTxt -Encoding UTF8 -TotalCount 1)
    if ($first -and $first.StartsWith($Marker)) {
        $rest = $first.Substring($Marker.Length).Trim()
        if ($rest -like 'BLIND*') { return @{ Id = 'blind'; Text = $rest } }
        if ($rest -like 'PREVIEW *') { return @{ Id = 'preview'; Text = 'Preset editor preview' } }
        $id = ($rest -split ' ')[0]
        $e = $Index | Where-Object { $_.Id -eq $id }
        if ($e) {
            $caption = if ($e.Custom) { $e.Title } else { "Preset $($e.Number): $($e.Title)" }
            return @{ Id = $id; Text = $caption }
        }
    }
    return @{ Id = '?'; Text = 'Custom (changed by Peace/Editor?)' }
}

$script:Synth = $null
function Speak([string]$text, [switch]$Async) {
    if ($Quiet) { return }
    try {
        if (-not $script:Synth) {
            Add-Type -AssemblyName System.Speech
            $script:Synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
            $script:Synth.Volume = 60; $script:Synth.Rate = 1
        }
        if ($Async) { $script:Synth.SpeakAsyncCancelAll(); [void]$script:Synth.SpeakAsync($text) } else { $script:Synth.Speak($text) }
    } catch { [console]::Beep(880, 150) }
}

function Set-Preset([string]$id) {
    $e = $Index | Where-Object { $_.Id -eq $id }
    if (-not $e) { throw "Unknown preset '$id'" }
    if (-not [IO.File]::Exists((Join-Path $Dir $e.File))) { throw "The preset file for '$($e.Title)' is missing." }
    $text = "$Marker $($e.Id) $($e.Title)`r`nInclude: PUBG\$($e.File)`r`n"
    Write-PresetFile $ConfigTxt ($Utf8.GetBytes($text))
    return $e
}

# Blind sample: config.txt only says "BLIND sample N" and includes _blind_active.txt, a copy of the
# preset, so neither the panel nor config.txt gives the preset away. The copy leaves out the volume
# slider. Built-in samples use their matched gain, and custom samples use their saved trim.
function Set-BlindSample($entry, [int]$n) {
    if (-not $entry -or -not $entry.File) { throw "Blind sample $n has no preset." }
    $lines = @(Get-Content (Join-Path $Dir $entry.File) -Encoding UTF8 | Where-Object { $_ -notmatch '^\s*Include:\s*volume\.txt\s*$' })
    [IO.File]::WriteAllLines((Join-Path $Dir '_blind_active.txt'), [string[]]$lines, $Utf8)
    [IO.File]::WriteAllText($ConfigTxt, "$Marker BLIND sample $n`r`nInclude: PUBG\_blind_active.txt`r`n", $Utf8)
}

# Balanced order: every round plays each preset once in random order, and a round never starts
# with the preset the previous round ended on (no preset twice in a row).
function New-BlindOrder([string[]]$ids, [int]$rounds) {
    $order = New-Object Collections.Generic.List[string]
    for ($r = 0; $r -lt $rounds; $r++) {
        $round = @($ids | Get-Random -Count $ids.Count)
        if ($order.Count -and $round.Count -gt 1 -and $round[0] -eq $order[$order.Count - 1]) {
            $k = Get-Random -Minimum 1 -Maximum $round.Count
            $t = $round[0]; $round[0] = $round[$k]; $round[$k] = $t
        }
        $order.AddRange([string[]]$round)
    }
    return , $order.ToArray()
}

function Get-BlindSettings {
    $s = [ordered]@{ Pool = @('1', '2', '3'); Seconds = 120; Rounds = 2
                     Voice = $true; Volume = 60; Hotkeys = $true; Modifier = 'Ctrl+Alt'; After = 'prev' }
    try {
        if (Test-Path $BlindSettings) {
            $j = Get-Content $BlindSettings -Raw | ConvertFrom-Json
            foreach ($k in @($s.Keys)) { if ($null -ne $j.$k) { $s[$k] = $j.$k } }
        }
    } catch { }
    $ids = @($Index | ForEach-Object { $_.Id })
    $s.Pool = @($s.Pool | ForEach-Object { "$_" } | Where-Object { $ids -contains $_ })
    if (-not $BlindMods.Contains([string]$s.Modifier)) { $s.Modifier = 'Ctrl+Alt' }
    if ($s.After -ne 'prev' -and $ids -notcontains [string]$s.After) { $s.After = 'prev' }
    return $s
}
# Per-preset summary of blind samples (rows with PresetId, PresetTitle, Rating, Test), best average
# first. Grouped by title: preset ids were renumbered over time, titles stay. A title that is no
# longer in the panel is marked "(removed)".
function Get-BlindSummary($rows) {
    $out = foreach ($g in @($rows | Group-Object PresetTitle)) {
        $r = @($g.Group | Where-Object { "$($_.Rating)" -match '^[1-5]$' } | ForEach-Object { [int]$_.Rating })
        $title = $g.Name
        $cur = $Index | Where-Object { $_.Title -eq $title } | Select-Object -First 1
        $m = if ($r.Count) { $r | Measure-Object -Average -Minimum -Maximum } else { $null }
        [pscustomobject]@{
            Name    = $(if ($cur) { Get-PresetLabel $cur } else { "$title (removed)" })
            Tests   = @($g.Group | ForEach-Object { $_.Test } | Select-Object -Unique).Count
            Plays   = $g.Count
            Rated   = $r.Count
            Avg     = $(if ($m) { $m.Average } else { -1 })
            Range   = $(if ($m) { '{0}-{1}' -f $m.Minimum, $m.Maximum } else { '-' })
            Ratings = $(if ($r.Count) { $r -join ', ' } else { 'not rated' })
        }
    }
    $out | Sort-Object @{ Expression = 'Avg'; Descending = $true }, Name
}
function Format-BlindAvg($avg) { if ($avg -ge 0) { '{0:0.0}' -f $avg } else { '-' } }

# Hotkey modifiers (RegisterHotKey: Alt 1, Ctrl 2, Shift 4) and keys: hotkey id = F-key number.
$BlindMods = [ordered]@{ 'Ctrl+Alt' = 3; 'Ctrl+Shift' = 6; 'Ctrl+Alt+Shift' = 7 }
# Plain hashtable on purpose: an [ordered] dictionary indexed with an int returns the entry at that
# POSITION, not the one with that key.
$BlindKeys = @{ 1 = 0x70; 2 = 0x71; 3 = 0x72; 4 = 0x73; 5 = 0x74; 9 = 0x78; 10 = 0x79; 12 = 0x7B }

# ---------- headset correction (AutoEq) ----------
# Processed presets start with "Include: headset.txt". This file holds the AutoEq ParametricEQ filters of
# the picked headset, without AutoEq's preamp: measured, dropping it keeps every preset within ~1 dB
# of its matched loudness (the preamp cost 1.4-3.5 dB and 2-3 dB of footstep lift). Equalizer APO
# works in floating point and the presets end with a -1 dBFS limiter, so the boosts cannot clip.
$HeadsetFile = Join-Path $Dir 'headset.txt'
$IndexCache = Join-Path $Dir 'autoeq_index.md'
$AutoEqRaw = 'https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/'

function Get-HeadsetName {
    if (-not (Test-Path $HeadsetFile)) { return 'none' }
    $l = Get-Content $HeadsetFile -TotalCount 1
    if ($l -match '^# Headset correction:\s*(.+)$') { return $Matches[1].Trim() }
    return 'custom (headset.txt edited by hand)'
}

# ---------- volume ----------
# One slider for all processed presets: volume.txt holds a single Preamp line that they include just
# before the limiter. 0 dB = the loudness-matched level (about as loud as Bypass). Bypass never includes it.
$VolumeFile = Join-Path $Dir 'volume.txt'
$VolumeMax = 10

function Get-Volume {
    try {
        if ([IO.File]::ReadAllText($VolumeFile) -match '(?m)^\s*Preamp:\s*(-?\d+(?:\.\d+)?)\s*dB') {
            $db = [double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture)
            return [int][math]::Max(-$VolumeMax, [math]::Min($VolumeMax, [math]::Round($db)))
        }
    } catch { }
    return 0
}
function Format-Volume([int]$db) { if ($db -gt 0) { "+$db dB" } else { "$db dB" } }
function Set-Volume([int]$db) {
    [IO.File]::WriteAllText($VolumeFile, "# Volume slider for all presets except Bypass (0 = as loud as Bypass)`r`nPreamp: $db dB`r`n", $Utf8)
    # Equalizer APO reloads when config.txt changes: rewrite it unchanged so the new volume applies now.
    if (@('?', '0', 'blind') -notcontains (Get-Active).Id) { [IO.File]::WriteAllText($ConfigTxt, [IO.File]::ReadAllText($ConfigTxt), $Utf8) }
}

function Save-Url([string]$url, [string]$dst) {
    try { & curl.exe -fsL --retry 2 -o $dst $url; if ($LASTEXITCODE -eq 0 -and (Test-Path $dst)) { return } } catch { }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest $url -OutFile $dst -UseBasicParsing
}

# ---------- updates ----------
# The panel asks GitHub for the latest release when it opens (checkbox "Check for updates") and
# installs one only after a click and a confirmation. A release needs a vX.Y.Z tag and an asset
# named PUBG-Audio.cmd.
$RepoUrl = 'https://github.com/JohanNutzman/PUBG-Audio'
$ReleaseApi = 'https://api.github.com/repos/JohanNutzman/PUBG-Audio/releases/latest'

# Turns GitHub's release JSON into Version/Url/Sha/Page/Notes, or $null when it is not a usable newer release.
function Get-NewerRelease([string]$json) {
    $rel = $json | ConvertFrom-Json
    if ($rel.draft -or $rel.prerelease -or "$($rel.tag_name)" -notmatch '^v(\d+\.\d+\.\d+)$') { return $null }
    $version = $Matches[1]
    if ([version]$version -le [version]$AppVersion) { return $null }
    $asset = @($rel.assets | Where-Object { $_.name -eq 'PUBG-Audio.cmd' })[0]
    if (-not $asset -or "$($asset.digest)" -notmatch '^sha256:([0-9a-fA-F]{64})$') { return $null }
    $sha = $Matches[1]
    if (-not "$($asset.browser_download_url)".StartsWith("$RepoUrl/releases/download/")) { return $null }
    # Plain text for the dialog: only the part before the install instructions, without Markdown marks.
    $notes = ("$($rel.body)" -replace "`r", '') -replace '(?ms)^## Install.*', '' -replace '(?m)^#+\s*', '' -replace '\*\*|`', ''
    return [pscustomobject]@{ Version = $version; Url = $asset.browser_download_url; Sha = $sha
        Page = "$RepoUrl/releases/tag/v$version"; Notes = ($notes.Trim() -replace "`n", "`r`n") }
}

# Downloads the release's launcher, checks its SHA-256, then swaps it in place of $launcher.
# Any failure leaves the existing launcher untouched.
function Install-Release($release, [string]$launcher) {
    $new = "$launcher.new"
    try {
        Save-Url $release.Url $new
        if ((Get-FileHash -LiteralPath $new -Algorithm SHA256).Hash -ne $release.Sha) {
            throw 'The downloaded file does not match the checksum on GitHub, so it was not used.'
        }
        [IO.File]::Replace($new, $launcher, [NullString]::Value)
    } finally { Remove-Item -LiteralPath $new -Force -ErrorAction SilentlyContinue }
}

# All AutoEq profiles: Name, Path (under results/, URL-encoded), Source. Cached for 30 days.
function Get-AutoEqIndex {
    $fresh = (Test-Path $IndexCache) -and ((Get-Date) - (Get-Item $IndexCache).LastWriteTime).TotalDays -lt 30
    if (-not $fresh) {
        try { Save-Url ($AutoEqRaw + 'INDEX.md') "$IndexCache.tmp"; Move-Item "$IndexCache.tmp" $IndexCache -Force }
        catch { Remove-Item "$IndexCache.tmp" -ErrorAction SilentlyContinue; if (-not (Test-Path $IndexCache)) { throw } }
    }
    foreach ($line in [IO.File]::ReadAllLines($IndexCache)) {
        # "- [Name](./source/rig/Name%20encoded) by source" - paths may contain parentheses.
        if ($line -match '^- \[(?<n>.+?)\]\(\./(?<p>.+)\) by (?<s>.+)$') {
            $label = "$($Matches.n)   ($($Matches.s))"
            [pscustomobject]@{ Name = $Matches.n; Path = $Matches.p; Source = $Matches.s; Label = $label; Key = $label.ToLowerInvariant() }
        }
    }
}

# Names of connected USB/Bluetooth audio devices (analog headsets on a motherboard jack show up as
# the sound card, e.g. "Realtek(R) Audio", so they cannot be detected).
function Get-DetectedHeadsets {
    $root = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render'
    $generic = 'Realtek|NVIDIA|AMD|Intel|High Definition|USB Audio|Steam|Virtual|Voicemeeter|VB-Audio|Display|HDMI|Oculus|Microsoft|Sound Blaster|Generic'
    @(foreach ($d in Get-ChildItem $root -ErrorAction SilentlyContinue) {
        try {
            if ((Get-ItemProperty $d.PSPath -Name DeviceState).DeviceState -ne 1) { continue }
            $n = (Get-ItemProperty "$($d.PSPath)\Properties").'{b3f8fa53-0004-438e-9003-51a46e139bfc},6'
            if ($n -and $n -notmatch $generic) { $n }
        } catch { }
    }) | Select-Object -Unique
}

function Find-Headsets($all, [string]$query) {
    # Plain loops: ~10x faster than Where-Object on 8,800 profiles.
    $words = @($query.ToLowerInvariant() -split '\s+' | Where-Object { $_ })
    $out = New-Object Collections.Generic.List[object]
    foreach ($e in $all) {
        $ok = $true
        foreach ($w in $words) { if (-not $e.Key.Contains($w)) { $ok = $false; break } }
        if ($ok) { $out.Add($e) }
    }
    $out.ToArray()
}
# Longest leading part of a device name that still finds profiles ("HyperX Cloud II Wireless" -> ...).
function Get-BestQuery($all, [string]$deviceName) {
    $words = @(($deviceName -replace '[()\[\]]', ' ') -split '\s+' | Where-Object { $_ })
    for ($k = $words.Count; $k -ge 1; $k--) {
        $q = $words[0..($k - 1)] -join ' '
        if (@(Find-Headsets $all $q).Count) { return $q }
    }
    return ''
}

function Set-Headset($entry) {
    if (-not $entry) { $text = "# Headset correction: none`r`n" }
    else {
        $leaf = ($entry.Path -split '/')[-1]
        $url = $AutoEqRaw + $entry.Path + '/' + $leaf + '%20ParametricEQ.txt'
        $tmp = Join-Path $env:TEMP 'pubg_headset_download.txt'
        Save-Url $url $tmp
        $filters = @(Get-Content $tmp | Where-Object { $_ -match '^Filter \d+:' })
        Remove-Item $tmp -ErrorAction SilentlyContinue
        if (-not $filters) { throw "The AutoEq download for $($entry.Name) has no EQ filters." }
        $text = "# Headset correction: $($entry.Name) ($($entry.Source))`r`n" +
                "# AutoEq ParametricEQ without its preamp (keeps the presets loudness-matched; the limiter catches peaks).`r`n" +
                "# $url`r`n" + ($filters -join "`r`n") + "`r`n"
    }
    [IO.File]::WriteAllText($HeadsetFile, $text, $Utf8)
    # Equalizer APO reloads when config.txt changes: rewrite it unchanged so the headset applies now.
    if (Test-Path $ConfigTxt) { [IO.File]::WriteAllText($ConfigTxt, [IO.File]::ReadAllText($ConfigTxt), $Utf8) }
}

# ---------- health check ----------
# Finds the silent failures: the presets only work on outputs Equalizer APO is attached to (its CLSID
# in the device's FxProperties), after a Windows restart, with enhancements on, with their files present.
$EapoClsid = 'EACD2258-FCAC-4FF4-B36D-419E924A6D79'
$RenderRoot = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render'
$HealthState = Join-Path $Dir 'health.json'         # which outputs had Equalizer APO at this boot
$LauncherFile = Join-Path $Dir 'launcher.txt'       # path of PUBG-Audio.cmd, written when it installs
function Initialize-AudioType {
    if ('Pubg.Audio' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace Pubg {
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator { int EnumAudioEndpoints(); [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice device); }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice { int Activate(); int OpenPropertyStore(); [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id); }
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumerator { }
    public static class Audio {
        // Default output for a role (0 console, 1 multimedia) as its registry key name "{guid}", or null.
        public static string DefaultRender(int role) {
            IMMDeviceEnumerator e = (IMMDeviceEnumerator)new MMDeviceEnumerator();
            IMMDevice d;
            if (e.GetDefaultAudioEndpoint(0, role, out d) != 0 || d == null) return null;
            string id; d.GetId(out id);
            return id == null ? null : id.Substring(id.LastIndexOf('.') + 1).ToLowerInvariant();
        }
        [DllImport("kernel32.dll")] static extern ulong GetTickCount64();
        // Last real boot (Fast Startup keeps counting, and so does Equalizer APO's need for a restart).
        public static DateTime BootTime() { return DateTime.Now.AddMilliseconds(-(double)GetTickCount64()); }
    }
}
'@
}
function Get-RenderInfo([string]$guid) {
    $k = Join-Path $RenderRoot $guid
    $p = Get-ItemProperty "$k\Properties" -ErrorAction SilentlyContinue
    $fx = Get-ItemProperty "$k\FxProperties" -ErrorAction SilentlyContinue
    $vals = if ($fx) { @($fx.PSObject.Properties | ForEach-Object { "$($_.Value)" }) } else { @() }
    $name = if ($p) { '{0} ({1})' -f $p.'{a45c254e-df1c-4efd-8020-67d146a850e0},2', $p.'{b3f8fa53-0004-438e-9003-51a46e139bfc},6' } else { $guid }
    [pscustomobject]@{
        Guid     = $guid.ToLowerInvariant()
        Name     = $name
        Hooked   = [bool]($vals -match $EapoClsid)
        # PKEY_AudioEndpoint_Disable_SysFx: 1 = "Audio enhancements" off, which bypasses every APO.
        SysFxOff = [bool]($fx -and "$($fx.'{1da5d803-d492-4edd-8c23-e0c0ffee7f0e},5')" -eq '1')
    }
}
function Get-AudioHealth {
    Initialize-AudioType
    $issues = New-Object Collections.Generic.List[object]
    $add = { param($text, $fix) $issues.Add([pscustomobject]@{ Text = $text; Fix = $fix }) }
    $active = @(foreach ($d in Get-ChildItem $RenderRoot -ErrorAction SilentlyContinue) {
        try { if ((Get-ItemProperty $d.PSPath -Name DeviceState).DeviceState -eq 1) { Get-RenderInfo $d.PSChildName } } catch { }
    })
    $hooked = @($active | Where-Object { $_.Hooked })
    $defIds = @(0, 1 | ForEach-Object { try { [Pubg.Audio]::DefaultRender($_) } catch { $null } } | Where-Object { $_ } | Select-Object -Unique)
    $playing = @(foreach ($id in $defIds) { $active | Where-Object { $_.Guid -eq $id } })

    # Restart pending = an output got Equalizer APO after this boot. Saved per boot: comparing write
    # times does not work, because Device Selector rewrites the key on OK even without a change.
    $boot = [Pubg.Audio]::BootTime()
    $state = $null
    try { if (Test-Path $HealthState) { $state = Get-Content $HealthState -Raw | ConvertFrom-Json } } catch { }
    $known = $null
    if ($state) { $t = [datetime]::MinValue; if ([datetime]::TryParse($state.Boot, [ref]$t) -and [math]::Abs(($boot - $t).TotalSeconds) -lt 120) { $known = @($state.Hooked) } }
    if ($null -eq $known) {
        $known = @($hooked | ForEach-Object { $_.Guid })
        try { @{ Boot = $boot.ToString('o'); Hooked = $known } | ConvertTo-Json | Set-Content $HealthState -Encoding UTF8 } catch { }
    }

    foreach ($d in $playing) {
        if (-not $d.Hooked) {
            & $add "Sound goes to $($d.Name), which Equalizer APO is not on: the presets have no effect. Tick it in the Device Selector, then restart Windows (or switch Windows back to your headset)." 'devices'
        } elseif ($known -notcontains $d.Guid) {
            & $add "Equalizer APO was added to $($d.Name) after Windows started: restart Windows to activate it." 'restart'
        }
        if ($d.SysFxOff) {
            & $add "Audio enhancements are off for $($d.Name), which also turns off Equalizer APO. Turn them on in Windows Sound (the device > Properties > Enhancements) or Settings > Sound > Audio enhancements." 'sound'
        }
    }
    if (-not $playing) {
        if (-not $hooked) {
            & $add 'Equalizer APO is not active on any audio output. Tick your headset or speakers in the Device Selector, then restart Windows.' 'devices'
        }
        & $add 'Windows has no default audio output right now.' 'sound'
    }
    if (-not (Test-Path (Join-Path $ApoDir 'VSTPlugins\reacomp-standalone.dll'))) {
        & $add 'ReaComp is missing. Run PUBG-Audio.cmd to restore compression and limiting.' 'repair'
    }
    $inc = @(Get-Content $ConfigTxt -ErrorAction SilentlyContinue | Where-Object { $_ -match '^\s*Include:\s*(.+)$' } | ForEach-Object { ($_ -replace '^\s*Include:\s*', '').Trim() })
    foreach ($i in $inc) { if (-not (Test-Path (Join-Path $ConfigDir $i))) { & $add "The active preset file is missing ($i). Run PUBG-Audio.cmd to repair." 'repair' } }
    if (-not (Test-Path (Join-Path $Dir 'headset.txt'))) { & $add 'headset.txt is missing. Run PUBG-Audio.cmd to restore it.' 'repair' }

    [pscustomobject]@{
        Playing       = (@($playing | ForEach-Object { $_.Name }) -join ', ')
        PlayingHooked = [bool]($playing.Count -and -not ($playing | Where-Object { -not $_.Hooked }))
        Hooked        = @($hooked | ForEach-Object { $_.Name })
        Issues        = $issues.ToArray()
    }
}

# ---------- command-line mode ----------
if ($Health) { Get-AudioHealth | ConvertTo-Json -Depth 4 -Compress; exit }
if ($Preset) { $e = Set-Preset $Preset; Speak ((Get-Active).Text -replace 'Preset (\d+):', 'Preset $1.'); exit }
if ($Announce) { $a = Get-Active; Speak ($a.Text -replace 'Preset (\d+):', 'Preset $1.'); exit }

# ---------- panel ----------
# Single instance: one panel is enough (PUBG-Audio.cmd reports "already open").
$mutex = New-Object Threading.Mutex($false, 'Local\PUBG-Audio-Panel')
if (-not $mutex.WaitOne(0)) { exit }
Restore-PresetPreview
. (Join-Path $Dir 'PresetEditor.ps1')

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
if (-not ('Pubg.Win' -as [type])) {
    Add-Type -ReferencedAssemblies System.Drawing, System.Windows.Forms -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Pubg {
    public static class Win {
        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr h, int cmd);

        [DllImport("dwmapi.dll")]
        public static extern int DwmSetWindowAttribute(IntPtr h, int attribute, ref int value, int size);

        [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)]
        public static extern int SetWindowTheme(IntPtr h, string app, string classes);



        public static byte[] CreatePanelIcon(Color background, Color bars) {
            var sizes = new byte[] { 16, 32, 48, 64 };
            var images = new byte[sizes.Length][];
            for (int i = 0; i < sizes.Length; i++) {
                images[i] = RenderPanelIcon(sizes[i], background, bars);
            }

            // Write the ICO directory followed by the full-color PNG frames.
            using (var stream = new System.IO.MemoryStream())
            using (var writer = new System.IO.BinaryWriter(stream)) {
                writer.Write((ushort)0); // Reserved
                writer.Write((ushort)1); // ICO
                writer.Write((ushort)sizes.Length);

                int offset = 6 + 16 * sizes.Length;
                for (int i = 0; i < sizes.Length; i++) {
                    writer.Write(sizes[i]);
                    writer.Write(sizes[i]);
                    writer.Write((ushort)0);  // Palette size and reserved byte
                    writer.Write((ushort)1);  // Color planes
                    writer.Write((ushort)32); // Bits per pixel
                    writer.Write(images[i].Length);
                    writer.Write(offset);
                    offset += images[i].Length;
                }
                foreach (byte[] image in images) {
                    writer.Write(image);
                }
                return stream.ToArray();
            }
        }

        private static byte[] RenderPanelIcon(int size, Color background, Color bars) {
            using (var bitmap = new Bitmap(size, size, System.Drawing.Imaging.PixelFormat.Format32bppArgb))
            using (var graphics = Graphics.FromImage(bitmap))
            using (var tile = new GraphicsPath())
            using (var fill = new SolidBrush(background))
            using (var pen = new Pen(bars, 4))
            using (var stream = new System.IO.MemoryStream()) {
                graphics.SmoothingMode = SmoothingMode.AntiAlias;
                graphics.ScaleTransform(size / 32f, size / 32f);

                tile.AddArc(1, 1, 8, 8, 180, 90);
                tile.AddArc(23, 1, 8, 8, 270, 90);
                tile.AddArc(23, 23, 8, 8, 0, 90);
                tile.AddArc(1, 23, 8, 8, 90, 90);
                tile.CloseFigure();
                graphics.FillPath(fill, tile);

                pen.StartCap = pen.EndCap = LineCap.Round;
                graphics.DrawLine(pen, 9, 15, 9, 21);
                graphics.DrawLine(pen, 16, 8, 16, 24);
                graphics.DrawLine(pen, 23, 12, 23, 20);

                bitmap.Save(stream, System.Drawing.Imaging.ImageFormat.Png);
                return stream.ToArray();
            }
        }

        public const int UseImmersiveDarkMode = 20;
        public const int BorderColor = 34;
        public const int CaptionColor = 35;
        public const int TextColor = 36;
    }


    public static class Taskbar {
        private const string AppId = "PUBGAudio.PresetPanel";
        private static readonly Guid AppModel = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");

        [StructLayout(LayoutKind.Sequential)]
        private struct PropertyKey {
            public Guid Format;
            public uint Id;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct PropVariant {
            public ushort Type;
            public ushort Reserved1, Reserved2, Reserved3;
            public IntPtr Value;
            public IntPtr Padding;
        }

        [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IPropertyStore {
            void GetCount(out uint count);
            void GetAt(uint index, out PropertyKey key);
            void GetValue(ref PropertyKey key, out PropVariant value);
            void SetValue(ref PropertyKey key, ref PropVariant value);
        }

        [DllImport("shell32.dll", PreserveSig = false)]
        private static extern void SHGetPropertyStoreForWindow(IntPtr window, ref Guid iid, out IPropertyStore store);

        public static void SetIdentity(IntPtr window, string command, string iconPath) {
            SetProperties(window, command, "PUBG Audio", iconPath + ",0", AppId);
        }

        public static void ClearIdentity(IntPtr window) {
            SetProperties(window, null, null, null, null);
        }

        private static void SetProperties(IntPtr window, string command, string name, string icon, string id) {
            Guid iid = typeof(IPropertyStore).GUID;
            IPropertyStore store;
            SHGetPropertyStoreForWindow(window, ref iid, out store);
            try {
                SetString(store, 2, command); // PKEY_AppUserModel_RelaunchCommand
                SetString(store, 3, icon);    // PKEY_AppUserModel_RelaunchIconResource
                SetString(store, 4, name);    // PKEY_AppUserModel_RelaunchDisplayNameResource
                // Set the ID last so the shell refresh sees all the accompanying properties.
                SetString(store, 5, id);      // PKEY_AppUserModel_ID
            } finally {
                Marshal.ReleaseComObject(store);
            }
        }

        private static void SetString(IPropertyStore store, uint id, string text) {
            var key = new PropertyKey { Format = AppModel, Id = id };
            var value = new PropVariant(); // VT_EMPTY removes a property.
            if (text != null) {
                value.Type = 31; // VT_LPWSTR
                value.Value = Marshal.StringToCoTaskMemUni(text);
            }
            try {
                store.SetValue(ref key, ref value);
            } finally {
                Marshal.FreeCoTaskMem(value.Value);
            }
        }
    }

    // TrackBar with its own colors. Windows draws the handle almost black while the mouse is over it,
    // which makes it disappear on the dark panel. High contrast keeps the Windows drawing.
    public sealed class Slider : TrackBar {
        public Color LineColor = Color.Gray;
        public Color FillColor = Color.Green;  // From the middle (0) to the handle
        public Color MarkColor = Color.Silver; // Tick in the middle
        public Color ThumbColor = Color.White;
        private float lineY;

        [StructLayout(LayoutKind.Sequential)]
        private struct Area { public int Left, Top, Right, Bottom; }

        [DllImport("user32.dll")]
        private static extern IntPtr SendMessage(IntPtr window, int message, IntPtr w, out Area l);

        [StructLayout(LayoutKind.Sequential)]
        private struct NotifyHeader { public IntPtr Window; public IntPtr Id; public int Code; }

        // The header stays a nested struct: in 64-bit it is padded to 24 bytes.
        [StructLayout(LayoutKind.Sequential)]
        private struct CustomDraw {
            public NotifyHeader Header;
            public int Stage; public IntPtr Dc;
            public int Left, Top, Right, Bottom;
            public IntPtr Item; public int State; public IntPtr Param;
        }

        protected override void WndProc(ref Message m) {
            // WM_NOTIFY sent back to the control by its parent, with NM_CUSTOMDRAW.
            if (m.Msg == 0x204E && !SystemInformation.HighContrast) {
                var draw = (CustomDraw)Marshal.PtrToStructure(m.LParam, typeof(CustomDraw));
                if (draw.Header.Code == -12) {
                    if (draw.Stage == 1) { m.Result = (IntPtr)0x20; return; } // Before painting: ask for each part
                    if (draw.Stage == 0x10001) {
                        int part = draw.Item.ToInt32(); // 2 handle, 3 line
                        if (part == 2 || part == 3) {
                            var area = Rectangle.FromLTRB(draw.Left, draw.Top, draw.Right, draw.Bottom);
                            using (var graphics = Graphics.FromHdc(draw.Dc)) { DrawPart(graphics, area, part == 2); }
                            m.Result = (IntPtr)4; // Skip the Windows drawing
                            return;
                        }
                    }
                }
            }
            base.WndProc(ref m);
        }

        // The ring and the colored line reach outside the area Windows repaints when the handle moves.
        protected override void OnValueChanged(EventArgs e) {
            Invalidate();
            base.OnValueChanged(e);
        }

        private void DrawPart(Graphics graphics, Rectangle area, bool thumb) {
            graphics.SmoothingMode = SmoothingMode.AntiAlias;
            float x = area.Left + area.Width / 2f;
            if (thumb) {
                using (var center = new SolidBrush(BackColor))
                using (var ring = new Pen(ThumbColor, 2.5f)) {
                    graphics.FillEllipse(center, x - 7, lineY - 7, 14, 14);
                    graphics.DrawEllipse(ring, x - 7, lineY - 7, 14, 14);
                }
                return;
            }
            // Windows draws the line first, then the handle. Here x is the middle of the line.
            lineY = area.Top + area.Height / 2f;
            Area handle;
            SendMessage(Handle, 0x419, IntPtr.Zero, out handle); // TBM_GETTHUMBRECT
            using (var line = new Pen(LineColor, 4))
            using (var fill = new Pen(FillColor, 4))
            using (var mark = new Pen(MarkColor, 2)) {
                line.StartCap = line.EndCap = LineCap.Round;
                graphics.DrawLine(line, area.Left + 2, lineY, area.Right - 2, lineY);
                graphics.DrawLine(fill, x, lineY, (handle.Left + handle.Right) / 2f, lineY);
                graphics.DrawLine(mark, x, lineY - 6, x, lineY + 6);
            }
        }
    }

    public sealed class MenuColors : ProfessionalColorTable {
        private readonly Color background;
        private readonly Color border;
        private readonly Color selected;

        public MenuColors(Color background, Color border, Color selected) {
            this.background = background;
            this.border = border;
            this.selected = selected;
        }

        public override Color ToolStripDropDownBackground { get { return background; } }
        public override Color MenuBorder { get { return border; } }
        public override Color MenuItemSelected { get { return selected; } }
        public override Color MenuItemBorder { get { return border; } }
        public override Color SeparatorDark { get { return border; } }
        public override Color SeparatorLight { get { return background; } }
    }
}
'@
}
[Windows.Forms.Application]::EnableVisualStyles()
if (-not ('Pubg.EqCurve' -as [type])) {
    $editorSources = @((Join-Path $Dir 'EqCurve.cs'), (Join-Path $Dir 'PresetEditorControls.cs'))
    Add-Type -Path $editorSources -ReferencedAssemblies System.Drawing, System.Windows.Forms
}

function Get-PanelPalette([bool]$light) {
    $colors = if ($light) {
        @{
            Background = '#F4F7F5'; Text = '#1E2C25'; Button = '#FFFFFF'; MutedText = '#485B51'
            Border = '#A3B4AA'; Surface = '#EBF0ED'; Track = '#788E80'
            Selected = '#DCEFE3'; AccentText = '#195F3B'; AccentBorder = '#3D805B'
            WarningBackground = '#FFF0D7'; WarningText = '#78440D'
        }
    } else {
        @{
            Background = '#15191B'; Text = '#EAEFEC'; Button = '#22282B'; MutedText = '#ADB9B4'
            Border = '#36403F'; Surface = '#1B2123'; Track = '#36403F'
            Selected = '#273D34'; AccentText = '#A8E5BC'; AccentBorder = '#56846C'
            WarningBackground = '#44331E'; WarningText = '#F8C885'
        }
    }
    foreach ($name in @($colors.Keys)) { $colors[$name] = [Drawing.ColorTranslator]::FromHtml($colors[$name]) }
    return $colors
}

$panelSettings = try { Get-Content -LiteralPath $PanelState -Raw -ErrorAction Stop | ConvertFrom-Json } catch { $null }
$script:LightMode = $panelSettings.Theme -eq 'Light'
$script:Palette = Get-PanelPalette $LightMode
$checkmark = [char]0x2713
$margin = 14
$gap = 6

$panelFont = New-Object Drawing.Font('Segoe UI', 10)
function Set-PanelCaption($window) {
    if ([Windows.Forms.SystemInformation]::HighContrast) { return }
    $hwnd = $window.Handle
    $darkMode = [int](-not $LightMode)
    [void][Pubg.Win]::DwmSetWindowAttribute($hwnd, [Pubg.Win]::UseImmersiveDarkMode, [ref]$darkMode, 4)
    $captionColor = [Drawing.ColorTranslator]::ToWin32($palette.Background)
    # Older Windows versions can reject the custom caption color.
    if ([Pubg.Win]::DwmSetWindowAttribute($hwnd, [Pubg.Win]::CaptionColor, [ref]$captionColor, 4) -eq 0) {
        $textColor = [Drawing.ColorTranslator]::ToWin32($palette.Text)
        $borderColor = [Drawing.ColorTranslator]::ToWin32($palette.Border)
        [void][Pubg.Win]::DwmSetWindowAttribute($hwnd, [Pubg.Win]::TextColor, [ref]$textColor, 4)
        [void][Pubg.Win]::DwmSetWindowAttribute($hwnd, [Pubg.Win]::BorderColor, [ref]$borderColor, 4)
    }
}

function New-PanelForm([string]$title) {
    $window = New-Object Windows.Forms.Form
    $window.Text = $title; $window.FormBorderStyle = 'FixedDialog'
    $window.MaximizeBox = $false; $window.MinimizeBox = $false; $window.ShowInTaskbar = $false
    $window.Font = $panelFont; $window.BackColor = $palette.Background; $window.ForeColor = $palette.Text
    $window.StartPosition = 'CenterParent'
    $window.Add_HandleCreated({ Set-PanelCaption $this })
    return $window
}

function New-PanelButton($parent, [string]$text, [int]$left, [int]$top, [int]$width, [int]$height,
        [type]$buttonType = [Windows.Forms.Button]) {
    $button = [Activator]::CreateInstance($buttonType)
    $button.Text = $text; $button.Location = "$left,$top"; $button.Size = "$width,$height"
    $button.FlatStyle = 'Flat'; $button.Cursor = [Windows.Forms.Cursors]::Hand
    Set-PanelButtonAccent $button $false
    $parent.Controls.Add($button)
    return $button
}

function Set-PanelButtonAccent($button, [bool]$selected = $true) {
    $button.BackColor = if ($selected) { $palette.Selected } else { $palette.Button }
    $button.ForeColor = if ($selected) { $palette.AccentText } else { $palette.Text }
    $button.FlatAppearance.BorderColor = if ($selected) { $palette.AccentBorder } else { $palette.Border }
}

function New-PanelToolTip {
    $toolTip = New-Object Windows.Forms.ToolTip
    $toolTip.InitialDelay = 400; $toolTip.AutoPopDelay = 15000
    if ([Windows.Forms.SystemInformation]::HighContrast) { return $toolTip }
    $toolTip.BackColor = $palette.Button; $toolTip.ForeColor = $palette.Text; $toolTip.OwnerDraw = $true
    # Measure and draw with the same flags so long text wraps across lines. Use the panel font
    # because the delete button's own font only has icons.
    $toolTip.Add_Popup({
        param($sender, $e)
        $flags = [Windows.Forms.TextFormatFlags]'WordBreak, NoPrefix'
        $size = [Windows.Forms.TextRenderer]::MeasureText($sender.GetToolTip($e.AssociatedControl),
            $panelFont, [Drawing.Size]::new(490, 0), $flags)
        $e.ToolTipSize = [Drawing.Size]::new(($size.Width + 12), ($size.Height + 10))
    })
    $toolTip.Add_Draw({
        param($sender, $e)
        $e.DrawBackground(); $e.DrawBorder()
        $area = [Drawing.Rectangle]::Inflate($e.Bounds, -6, -5)
        $flags = [Windows.Forms.TextFormatFlags]'WordBreak, NoPrefix'
        [Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.ToolTipText, $panelFont, $area, $palette.Text, $flags)
    })
    return $toolTip
}

$form = New-PanelForm 'PUBG Audio'
$form.FormBorderStyle = 'FixedToolWindow'
$form.StartPosition = 'Manual'; $form.ShowInTaskbar = $true
$panelIconBytes = [Pubg.Win]::CreatePanelIcon([Drawing.ColorTranslator]::FromHtml('#A8E5BC'),
    [Drawing.ColorTranslator]::FromHtml('#15191B'))
$panelIconStream = [IO.MemoryStream]::new($panelIconBytes)
$panelIcon = [Drawing.Icon]::new($panelIconStream)
$form.Icon = $panelIcon
$tips = New-PanelToolTip

# Allow enough room for the longest preset, its checkmark and button padding.
$BtnW = 276
foreach ($e in $BuiltInIndex) {
    $text = '{0}  {1}  {2}' -f $e.Number, $e.Title, $checkmark
    $BtnW = [math]::Max($BtnW, [Windows.Forms.TextRenderer]::MeasureText($text, $form.Font).Width + 32)
}
$panelWidth = $BtnW + 2 * $margin

$activeCaption = New-Object Windows.Forms.Label
$activeCaption.Font = New-Object Drawing.Font('Segoe UI', 8, [Drawing.FontStyle]::Bold)
$activeCaption.Location = "$margin,12"; $activeCaption.Size = "$BtnW,16"
$form.Controls.Add($activeCaption)

$lbl = New-Object Windows.Forms.Label
$lbl.Location = "$margin,28"; $lbl.Size = "$BtnW,26"; $lbl.AutoEllipsis = $true
$lbl.Font = New-Object Drawing.Font('Segoe UI', 12, [Drawing.FontStyle]::Bold)
$form.Controls.Add($lbl)

$buttons = @{}
$y = 68
function New-Btn([string]$text, [int]$left, [int]$top, [int]$width, [int]$height, [scriptblock]$onClick, [string]$tip = '') {
    $b = New-PanelButton $form $text $left $top $width $height
    $b.TextAlign = 'MiddleLeft'; $b.AutoEllipsis = $true; $b.UseMnemonic = $false
    $b.Padding = '10,0,10,0'; $b.Add_Click($onClick)
    if ($tip) { $tips.SetToolTip($b, $tip) }
    return $b
}
foreach ($e in $BuiltInIndex) {
    $b = New-Btn '' $margin $y $BtnW 36 { [void](Set-Preset $this.Tag.Id); Update-Panel } $e.Desc
    $b.Tag = $e
    $buttons[$e.Id] = $b
    $y += 36 + $gap
}
$customizeWidth = 110
$deleteWidth = 34
$customRowHeight = 34
$customPicker = New-Object Pubg.EditorComboBox
$customPicker.DropDownStyle = 'DropDownList'
# The owner-drawn combo adds six pixels of native padding to ItemHeight.
$customPicker.ItemHeight = $customRowHeight - 6
$customPicker.Location = "$margin,$y"
$customPicker.Size = "$($BtnW - $customizeWidth - $deleteWidth - 2 * $gap),$customRowHeight"
$customPicker.Padding = '6,0,0,0'
$customPicker.DropDownWidth = 350
$customPicker.MaxDropDownItems = 12
$customPicker.AccessibleName = 'My presets'
$customPicker.DisplayMember = 'Title'
$customPicker.Add_SelectionChangeCommitted({
    if ($this.SelectedItem.Id) {
        try { [void](Set-Preset $this.SelectedItem.Id) }
        catch { [void](Show-PanelMessage $_.Exception.Message -Title 'Could not activate preset') }
    }
    Update-Panel
})
$form.Controls.Add($customPicker)
$btnDeleteCustom = New-PanelButton $form 'X' ($margin + $BtnW - $customizeWidth - $gap - $deleteWidth) $y $deleteWidth $customRowHeight ([Pubg.EditorButton])
$iconFont = New-Object Drawing.Font('Segoe MDL2 Assets', 10)
# Windows versions without this icon font keep the X.
if ($iconFont.Name -eq 'Segoe MDL2 Assets') { $btnDeleteCustom.Font = $iconFont; $btnDeleteCustom.Text = [string][char]0xE74D }
$btnDeleteCustom.AccessibleName = 'Delete active custom preset'
$btnDeleteCustom.Enabled = $false
$tips.SetToolTip($btnDeleteCustom, 'Delete the active custom preset. It goes to the Recycle Bin.')
$btnDeleteCustom.Add_Click({
    $entry = $customPicker.SelectedItem
    if (-not $entry.Id) { return }
    try {
        if ((Show-PanelMessage (Get-DeletePresetQuestion $entry) -Confirm -Title 'Delete preset' -DefaultNo) -ne 'Yes') { return }
        Remove-CustomPreset $entry
    } catch { [void](Show-PanelMessage $_.Exception.Message -Title 'Could not delete preset') }
    finally { Update-CustomPicker; Update-Panel }
})
$btnCustomize = New-Btn 'Customize...' ($margin + $BtnW - $customizeWidth) $y $customizeWidth $customRowHeight {
    Save-Volume
    try { Show-PresetEditor }
    catch { [void](Show-PanelMessage $_.Exception.Message -Title 'Could not open preset editor') }
    finally { Update-CustomPicker; Update-Panel }
} 'Edit an existing preset, compare EQ curves, and save a custom preset.'
function Update-CustomPicker {
    $customPicker.BeginUpdate()
    $customPicker.Items.Clear()
    [void]$customPicker.Items.Add([pscustomobject]@{ Id = ''; Title = 'My presets...' })
    foreach ($entry in $Index | Where-Object Custom) { [void]$customPicker.Items.Add($entry) }
    $customPicker.SelectedIndex = 0
    $customPicker.Enabled = $customPicker.Items.Count -gt 1
    $customPicker.EndUpdate()
}
Update-CustomPicker
$y += 36 + $gap
$y += 6
$volumeTip = @(
    'Preset volume compared to normal sound (Bypass).'
    '+10 dB is about twice as loud, -10 dB about half.'
    'High settings can squash gunshots.'
    'Double-click to reset to 0 dB.'
) -join "`r`n"
$lblVolume = New-Object Windows.Forms.Label
$lblVolume.Text = 'Volume vs normal sound'; $lblVolume.TextAlign = 'MiddleLeft'
$lblVolume.Location = "$margin,$y"; $lblVolume.Size = "$($BtnW - 80),22"
$lblVolumeDb = New-Object Windows.Forms.Label
$lblVolumeDb.TextAlign = 'MiddleRight'; $lblVolumeDb.Location = "$($margin + $BtnW - 80),$y"; $lblVolumeDb.Size = '80,22'
$y += 22
$trkVolume = New-Object Pubg.Slider
$trkVolume.AutoSize = $false; $trkVolume.TickStyle = 'None'
$trkVolume.Minimum = -$VolumeMax; $trkVolume.Maximum = $VolumeMax; $trkVolume.SmallChange = 1; $trkVolume.LargeChange = 1
$trkVolume.Location = "$margin,$y"; $trkVolume.Size = "$BtnW,28"
$trkVolume.AccessibleName = 'Volume vs normal sound, in dB'
$trkVolume.Value = Get-Volume
$lblVolumeDb.Text = Format-Volume $trkVolume.Value
# Every save makes Equalizer APO reload, so wait until the slider has rested for a moment.
$volumeTimer = New-Object Windows.Forms.Timer
$volumeTimer.Interval = 250
function Save-Volume {
    if (-not $volumeTimer.Enabled) { return }
    $volumeTimer.Stop()
    try { Set-Volume $trkVolume.Value }
    catch { [void](Show-PanelMessage "The volume was not saved.`r`n`r`n$($_.Exception.Message)" -Title 'Volume') }
}
$volumeTimer.Add_Tick({ Save-Volume })
$trkVolume.Add_ValueChanged({ $lblVolumeDb.Text = Format-Volume $trkVolume.Value; $volumeTimer.Stop(); $volumeTimer.Start() })
# One wheel notch = 1 dB (the default is 3).
$trkVolume.Add_MouseWheel({
    param($sender, $e)
    $e.Handled = $true
    $trkVolume.Value = [math]::Max($trkVolume.Minimum, [math]::Min($trkVolume.Maximum, $trkVolume.Value + [math]::Sign($e.Delta)))
})
# A TrackBar raises no double-click event, so look at the click count.
$trkVolume.Add_MouseDown({ param($sender, $e) if ($e.Clicks -eq 2) { $script:VolumeReset = $true } })
$trkVolume.Add_MouseUp({ if ($script:VolumeReset) { $script:VolumeReset = $false; $trkVolume.Value = 0 } })
foreach ($c in $lblVolume, $lblVolumeDb) { $c.Add_DoubleClick({ $trkVolume.Value = 0 }) }
foreach ($c in $lblVolume, $lblVolumeDb, $trkVolume) { $tips.SetToolTip($c, $volumeTip); $form.Controls.Add($c) }
$y += 34
$btnHeadset = New-Btn '' $margin $y $BtnW 34 { if (Show-HeadsetPicker) { Update-Panel } }
# Draw a shortened caption ourselves so WinForms does not also show its automatic tooltip.
$btnHeadset.AutoEllipsis = $false
$y += 34 + $gap
$actionW = [int][math]::Floor(($BtnW - $gap) / 2)
$btnBlind = New-Btn 'Blind test...' $margin $y $actionW 34 { Save-Volume; Show-BlindTest; Update-Panel } 'Timed blind A/B test: hidden presets switch automatically, you rate them, the result shows which preset was which.'

function Show-PanelMessage([string]$message, [switch]$confirm, [string]$title = 'Could not open tool', [switch]$showSoundSettings,
        [string]$yes = '&Yes', [string]$no = '&No', $owner = $form, [switch]$defaultNo) {
    $window = New-PanelForm $title
    $window.TopMost = $owner.TopMost
    $width = 408
    $textWidth = $width - 2 * $margin
    $flags = [Windows.Forms.TextFormatFlags]'WordBreak, NoPrefix, TextBoxControl'
    $measured = [Windows.Forms.TextRenderer]::MeasureText($message, $window.Font, (New-Object Drawing.Size($textWidth, 0)), $flags)
    $maxTextHeight = if ($showSoundSettings) { 320 } else { 224 }
    $height = [math]::Min($maxTextHeight, [math]::Max(28, $measured.Height + 8))
    $body = New-Object Windows.Forms.TextBox
    $body.Multiline = $true; $body.ReadOnly = $true; $body.BorderStyle = 'None'; $body.TabStop = $false
    $body.BackColor = $palette.Background; $body.ForeColor = $palette.Text; $body.Text = $message
    $body.Location = "$margin,$margin"; $body.Size = "$textWidth,$height"
    if ($measured.Height + 8 -gt $maxTextHeight) { $body.ScrollBars = 'Vertical'; $body.TabStop = $true }
    $window.Controls.Add($body)

    $top = $body.Bottom + 8
    $right = $width - $margin - 82
    if ($confirm) {
        $accept = New-PanelButton $window $yes ($right - 90) $top 82 32
        $accept.DialogResult = 'Yes'
        $cancel = New-PanelButton $window $no $right $top 82 32
        $cancel.DialogResult = 'No'; $window.CancelButton = $cancel
    } else {
        if ($showSoundSettings) {
            $sound = New-PanelButton $window 'Open Windows Sound settings' $margin $top 220 32
            $sound.Add_Click({ Open-Tool 'ms-settings:sound-defaultoutputproperties' $null $null })
        }
        $accept = New-PanelButton $window 'OK' $right $top 82 32
        $accept.DialogResult = 'OK'; $window.CancelButton = $accept
    }
    $default = if ($confirm -and $defaultNo) { $cancel } else { $accept }
    Set-PanelButtonAccent $default
    $window.AcceptButton = $default; $window.ActiveControl = $default
    $window.ClientSize = New-Object Drawing.Size($width, ($accept.Bottom + $margin))
    try { return $window.ShowDialog($owner) } finally { $window.Dispose() }
}

# Tools menu: the programs and folders this setup uses, named like the window that opens.
function Open-Tool([string]$exe, [string[]]$arguments, [string]$dir) {
    try {
        if ($dir -and -not (Test-Path $exe)) { throw "Not found: $exe" }
        $p = @{ FilePath = $exe }
        if ($arguments) { $p.ArgumentList = $arguments }
        if ($dir) { $p.WorkingDirectory = $dir }
        Start-Process @p
    } catch {
        # 1223 = the UAC prompt was cancelled: not an error.
        if ($_.Exception.InnerException -is [ComponentModel.Win32Exception] -and $_.Exception.InnerException.NativeErrorCode -eq 1223) { return }
        if ($_.Exception -is [ComponentModel.Win32Exception] -and $_.Exception.NativeErrorCode -eq 1223) { return }
        [void](Show-PanelMessage $_.Exception.Message)
    }
}
function Open-DeviceSelector {
    # Record which outputs already have Equalizer APO before Device Selector can change them.
    try { [void](Get-AudioHealth) } catch { }
    $selector = Join-Path $ApoDir 'DeviceSelector.exe'
    if (-not (Test-Path $selector)) { $selector = Join-Path $ApoDir 'Configurator.exe' }
    Open-Tool $selector $null $ApoDir
}

function Open-Folder([string]$path) { New-Item -ItemType Directory -Force $path | Out-Null; Start-Process explorer.exe $path }
$toolMenu = New-Object Windows.Forms.ContextMenuStrip
$toolMenu.ShowImageMargin = $false; $toolMenu.ShowItemToolTips = $true; $toolMenu.Font = $form.Font
function Add-Tool([string]$text, [string]$tip, [scriptblock]$onClick) {
    $i = New-Object Windows.Forms.ToolStripMenuItem($text); $i.ToolTipText = $tip; $i.Add_Click($onClick)
    [void]$toolMenu.Items.Add($i)
}
Add-Tool 'Recommended audio settings' 'PUBG and Windows settings for these presets.' {
    $message = @'
Windows
Spatial Sound - OFF
Audio enhancements - ON (Device Default Effects)
Playback mode - Stereo
Headset virtual 7.1 - OFF
Loudness Equalization - OFF

PUBG
HRTF - ON
Set Master Volume so nearby gunfire is comfortable.
Keep Master Volume fixed when comparing presets.

Start with preset 1, TGLTN Balanced.
'@
    [void](Show-PanelMessage $message -Title 'Recommended audio settings' -ShowSoundSettings)
}
# Editor.exe finds its Qt plugins relative to the working directory, so programs start from their own folder.
Add-Tool 'Equalizer APO Configuration Editor' 'See or try out a preset: EQ curve, and "Open panel" on the ReaComp line for the compressor and its meter. Edits are overwritten by the next PUBG-Audio.cmd update; saving config.txt here makes the panel show "Custom".' {
    Open-Tool (Join-Path $ApoDir 'Editor.exe') $null $ApoDir }
Add-Tool 'Equalizer APO Device Selector (admin)' 'Tick your headset here if the presets stop working after changing headset or a driver update. Restart Windows afterwards.' {
    Open-DeviceSelector }
Add-Tool 'Windows Sound' 'Classic Sound control panel: default device, and its Properties > Enhancements tab (turning enhancements off also turns off Equalizer APO).' {
    Open-Tool 'control.exe' @('mmsys.cpl') $null }
[void]$toolMenu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
Add-Tool 'Folder: config\PUBG' "Installed presets, headset.txt, volume.txt and panel files: $Dir" { Open-Folder $Dir }
Add-Tool 'Folder: config\PUBG\blind' "Blind test results, one CSV per test: $BlindDir" { Open-Folder $BlindDir }
$btnTools = New-Btn 'Tools...' ($margin + $actionW + $gap) $y ($BtnW - $actionW - $gap) 34 {
    if ($toolMenu.Visible) { $toolMenu.Close() }
    else { $toolMenu.Show($btnTools, (New-Object Drawing.Point(0, $btnTools.Height))) }
} 'Programs and folders this setup uses'
$toolMenu.Add_Closing({
    param($sender, $e)
    # Let the Tools button handle its own click. The menu otherwise closes on mouse-down and reopens on click.
    if ($e.CloseReason -eq 'AppClicked' -and ([Windows.Forms.Control]::MouseButtons -band [Windows.Forms.MouseButtons]::Left) -and
        $btnTools.ClientRectangle.Contains($btnTools.PointToClient([Windows.Forms.Cursor]::Position))) {
        $e.Cancel = $true
    }
})
$y += 46

$divider = New-Object Windows.Forms.Label
$divider.Location = "$margin,$y"; $divider.Size = "$BtnW,1"
$form.Controls.Add($divider)
$y += 8

$chkTop = New-Object Windows.Forms.CheckBox
$chkTop.Text = 'Always on top'; $chkTop.Location = "$margin,$y"; $chkTop.Size = "$($BtnW - 140),24"
$chkTop.Add_CheckedChanged({ $form.TopMost = $chkTop.Checked })
$form.Controls.Add($chkTop)
$lblVersion = New-Object Windows.Forms.Label
$lblVersion.Text = "v$AppVersion"; $lblVersion.TextAlign = 'MiddleRight'
$lblVersion.Location = "$($margin + $BtnW - 80),$y"; $lblVersion.Size = '80,24'
# version.txt holds the build ID of the launcher that installed these files.
$build = try { (Get-Content (Join-Path $Dir 'version.txt') -TotalCount 1).Trim() } catch { 'unknown' }
$tips.SetToolTip($lblVersion, "PUBG Audio $AppVersion, build $build")
$form.Controls.Add($lblVersion)
# Takes the version's place when a newer release is available.
$btnUpdate = New-PanelButton $form '' ($margin + $BtnW - 134) ($y - 2) 134 25
$btnUpdate.Font = New-Object Drawing.Font('Segoe UI', 9)
$btnUpdate.Visible = $false
$btnUpdate.Add_Click({ Invoke-Update })
$y += 24
$chkBypass = New-Object Windows.Forms.CheckBox
$chkBypass.Text = 'Bypass when panel closes'; $chkBypass.Location = "$margin,$y"; $chkBypass.Size = "$BtnW,24"
$tips.SetToolTip($chkBypass, 'Switch to 0 Bypass (normal sound) when you close this panel or Windows shuts down.')
$form.Controls.Add($chkBypass)
$y += 24
$chkUpdates = New-Object Windows.Forms.CheckBox
$chkUpdates.Text = 'Check for updates'; $chkUpdates.Location = "$margin,$y"; $chkUpdates.Size = "$($BtnW - 108),24"
$tips.SetToolTip($chkUpdates, 'Ask GitHub for a newer version when the panel opens. Nothing is installed without your OK.')
$chkUpdates.Add_CheckedChanged({ if ($form.Visible) { if ($chkUpdates.Checked) { Start-UpdateCheck } else { Stop-UpdateCheck; Show-Update $null } } })
$form.Controls.Add($chkUpdates)
$chkLight = New-Object Windows.Forms.CheckBox
$chkLight.Text = 'Light mode'; $chkLight.Location = "$($margin + $BtnW - 104),$y"; $chkLight.Size = '104,24'
$chkLight.Checked = $LightMode
$tips.SetToolTip($chkLight, 'Switch the panel and its dialogs between dark and light mode.')
$form.Controls.Add($chkLight)
$y += 34
$form.ClientSize = New-Object Drawing.Size($panelWidth, $y)

# Health warnings sit between the active preset header and the preset buttons.
$BaseH = $y
$BaseTops = @{}
foreach ($c in $form.Controls) { if ($c -ne $lbl -and $c -ne $activeCaption) { $BaseTops[$c] = $c.Top } }
$warnLbl = New-Object Windows.Forms.Label
$warnLbl.Location = "$margin,62"; $warnLbl.Visible = $false
$form.Controls.Add($warnLbl)
$warnBtn = New-Btn '' $margin 0 $BtnW 30 { Invoke-HealthFix $warnBtn.Tag }
$warnBtn.Visible = $false
$script:WarnKey = ''
function Get-LauncherPath { try { $p = (Get-Content $LauncherFile -TotalCount 1 -Encoding UTF8).Trim(); if ($p -and (Test-Path $p)) { return $p } } catch { }; return $null }
function Invoke-HealthFix([string]$fix) {
    switch ($fix) {
        'devices' { Open-DeviceSelector }
        'sound'   { Open-Tool 'control.exe' @('mmsys.cpl') $null }
        'repair'  { $l = Get-LauncherPath; if ($l) { Open-Tool $l $null (Split-Path $l) } }
        'restart' {
            $r = Show-PanelMessage 'Restart Windows now? Save your work first.' -Confirm -Title 'Restart Windows'
            if ($r -eq 'Yes') { Start-Process shutdown.exe -ArgumentList '/r', '/t', '5', '/c', 'Restarting to activate Equalizer APO' }
        }
    }
}
function Set-PanelWarning($issues) {
    $issues = @($issues)
    $key = ($issues | ForEach-Object { "$($_.Fix)|$($_.Text)" }) -join "`n"
    if ($key -eq $script:WarnKey) { return }
    $script:WarnKey = $key
    $h = 0
    if (-not $issues.Count) { $warnLbl.Visible = $false; $warnBtn.Visible = $false }
    else {
        $top = $issues[0]
        $text = $top.Text + $(if ($issues.Count -gt 1) { "  (+$($issues.Count - 1) more: hover here)" } else { '' })
        $sz = [Windows.Forms.TextRenderer]::MeasureText($text, $warnLbl.Font, (New-Object Drawing.Size($BtnW, 0)), [Windows.Forms.TextFormatFlags]::WordBreak)
        $warnLbl.Text = $text; $warnLbl.Size = New-Object Drawing.Size($BtnW, ($sz.Height + 2)); $warnLbl.Visible = $true
        $tips.SetToolTip($warnLbl, (@($issues | ForEach-Object { $_.Text }) -join "`r`n`r`n"))
        $h = $sz.Height + 8
        $btnText = switch ($top.Fix) {
            'devices' { 'Fix: open Device Selector (admin)' }
            'restart' { 'Fix: restart Windows...' }
            'sound'   { 'Fix: open Windows Sound' }
            'repair'  { if (Get-LauncherPath) { 'Fix: run PUBG-Audio.cmd' } else { $null } }
            default   { $null }
        }
        if ($btnText) {
            $warnBtn.Text = $btnText; $warnBtn.Tag = $top.Fix; $warnBtn.Top = $warnLbl.Bottom + 4; $warnBtn.Visible = $true
            $h += $warnBtn.Height + 4
        } else { $warnBtn.Visible = $false }
    }
    foreach ($c in @($BaseTops.Keys)) { $c.Top = $BaseTops[$c] + $h }
    $form.ClientSize = New-Object Drawing.Size($panelWidth, ($BaseH + $h))
}
function Update-Health { try { Set-PanelWarning (Get-AudioHealth).Issues } catch { } }

# The check runs in a hidden curl process, so a slow or missing connection never freezes the panel.
$script:UpdateCheck = $null; $script:Release = $null; $script:RelaunchPath = $null
function Start-UpdateCheck {
    Stop-UpdateCheck
    try {
        $file = Join-Path ([IO.Path]::GetTempPath()) ('pubg-audio-release-' + [guid]::NewGuid().ToString('N') + '.json')
        $si = New-Object Diagnostics.ProcessStartInfo('curl.exe', "-fsL --max-time 15 -o `"$file`" $ReleaseApi")
        $si.UseShellExecute = $false; $si.CreateNoWindow = $true
        $script:UpdateCheck = @{ File = $file; Process = [Diagnostics.Process]::Start($si) }
    } catch { }
}
function Stop-UpdateCheck {
    $check = $script:UpdateCheck; $script:UpdateCheck = $null
    if (-not $check) { return }
    try { if (-not $check.Process.HasExited) { $check.Process.Kill(); [void]$check.Process.WaitForExit(1000) } } catch { }
    $check.Process.Dispose()
    Remove-Item -LiteralPath $check.File -Force -ErrorAction SilentlyContinue
}
# Called by the timer. Being offline or any other failure is silent: the version text just stays.
function Receive-UpdateCheck {
    if (-not $script:UpdateCheck -or -not $script:UpdateCheck.Process.HasExited) { return }
    try {
        if ($script:UpdateCheck.Process.ExitCode -eq 0) { Show-Update (Get-NewerRelease ([IO.File]::ReadAllText($script:UpdateCheck.File))) }
    } catch { } finally { Stop-UpdateCheck }
}
function Show-Update($release) {
    $script:Release = $release
    $btnUpdate.Visible = [bool]$release; $lblVersion.Visible = -not $release
    if ($release) {
        $btnUpdate.Text = "Update to v$($release.Version)"
        $tips.SetToolTip($btnUpdate, "You have v$AppVersion. Click to see what is new.")
    }
}
function Invoke-Update {
    $release = $script:Release
    $launcher = Get-LauncherPath
    # In a git checkout the launcher is a tracked build output, so leave updating to git.
    $manual = -not $launcher -or (Test-Path -LiteralPath (Join-Path (Split-Path $launcher) '.git'))
    $what = if (-not $launcher) { 'PUBG-Audio.cmd was moved or deleted, so download the new one from GitHub.' }
            elseif ($manual) { 'PUBG-Audio.cmd is in a git project folder, so it is not replaced automatically.' }
            else { 'The panel closes and reopens. Your preset, volume and headset correction are kept.' }
    $message = "Version $($release.Version) is available. You have $AppVersion.`r`n$what`r`n`r`n$($release.Notes)"
    $yes = if ($manual) { 'GitHub' } else { 'Update' }
    if ((Show-PanelMessage $message -Confirm -Title 'Update PUBG Audio' -Yes $yes -No 'Not now') -ne 'Yes') { return }
    if ($manual) { Open-Tool $release.Page $null $null; return }
    $form.Cursor = [Windows.Forms.Cursors]::WaitCursor; $btnUpdate.Enabled = $false; $btnUpdate.Text = 'Downloading...'; $form.Refresh()
    try {
        Install-Release $release $launcher
        $script:RelaunchPath = $launcher
    } catch {
        [void](Show-PanelMessage "The update was not installed. You still have v$AppVersion.`r`n`r`n$($_.Exception.Message)" -Title 'Update failed')
    } finally { $form.Cursor = [Windows.Forms.Cursors]::Default; $btnUpdate.Enabled = $true; Show-Update $release }
    if ($script:RelaunchPath) { $form.Close() }
}

function Update-Panel {
    $a = Get-Active
    $customIndex = 0
    for ($i = 1; $i -lt $customPicker.Items.Count; $i++) {
        if ($customPicker.Items[$i].Id -eq $a.Id) { $customIndex = $i; break }
    }
    if ($customPicker.SelectedIndex -ne $customIndex) { $customPicker.SelectedIndex = $customIndex }
    $customActive = $customIndex -gt 0
    $bypass = $a.Id -eq '0'
    $customPicker.ShowActiveMark = $customActive
    $btnDeleteCustom.Enabled = $customActive
    $customPicker.AccessibleName = if ($customActive) { 'My presets, active' } else { 'My presets' }
    $activeCaption.Text = if ($customActive) { 'MY PRESET ACTIVE' } elseif ($bypass) { 'BYPASS' } else { 'ACTIVE PRESET' }
    $activeCaption.ForeColor = if ($customActive) { $palette.AccentText } else { $palette.MutedText }
    foreach ($b in $buttons.Values) {
        $selected = $b.Tag.Id -eq $a.Id
        $name = '{0}  {1}' -f $b.Tag.Number, $b.Tag.Title
        $b.Text = if ($selected) { "$name  $checkmark" } else { $name }
        $b.AccessibleName = if ($selected) { "$name, active" } else { $name }
        Set-PanelButtonAccent $b $selected
    }
    $testing = $a.Id -eq 'blind'
    $btnBlind.BackColor = if ($testing) { $palette.WarningBackground } else { $palette.Surface }
    $btnBlind.ForeColor = if ($testing) { $palette.WarningText } else { $palette.Text }
    $status = if ($bypass) { 'Normal sound' }
              elseif ($customActive) { $a.Text }
              else { $a.Text -replace '^Preset (?=\d+:)', '' }
    if ($tips.GetToolTip($lbl) -ne $status) {
        $lbl.Text = if ($a.Id -eq '?' -and $status.StartsWith('Custom (')) { 'Custom' } else { $status }
        $tips.SetToolTip($lbl, $status)
    }
    $lbl.ForeColor = if ($testing) { $palette.WarningText } else { $palette.Text }
    $headsetText = 'Headset: ' + (Get-HeadsetName)
    if ($btnHeadset.AccessibleName -cne $headsetText) {
        $caption = $headsetText
        # The flat button uses four pixels on each side for its border and internal spacing.
        $textWidth = $btnHeadset.ClientSize.Width - $btnHeadset.Padding.Horizontal - 8
        $textFlags = [Windows.Forms.TextFormatFlags]'SingleLine, NoPrefix'
        $font = $btnHeadset.Font
        if ([Windows.Forms.TextRenderer]::MeasureText($caption, $font, [Drawing.Size]::Empty, $textFlags).Width -gt $textWidth) {
            $caption = '...'
            foreach ($offset in [Globalization.StringInfo]::ParseCombiningCharacters($headsetText)) {
                $shortCaption = $headsetText.Substring(0, $offset).TrimEnd() + '...'
                if ([Windows.Forms.TextRenderer]::MeasureText($shortCaption, $font, [Drawing.Size]::Empty, $textFlags).Width -gt $textWidth) { break }
                $caption = $shortCaption
            }
        }
        $btnHeadset.Text = $caption
        $btnHeadset.AccessibleName = $headsetText
        $tips.SetToolTip($btnHeadset, "$headsetText`r`nChoose an AutoEq profile for the processed presets.")
    }
}

# Picker for the headset correction. Returns $true when headset.txt was changed.
function Show-HeadsetPicker {
    $st = @{ All = @(); Shown = @(); Changed = $false }
    $dlg = New-PanelForm 'Headset correction'
    $dlg.ClientSize = New-Object Drawing.Size(480, 500); $dlg.TopMost = $form.TopMost
    $info = New-Object Windows.Forms.Label
    $info.Location = '12,10'; $info.Size = '456,58'; $info.ForeColor = $palette.MutedText
    $info.Text = "Apply an AutoEq correction to the processed presets. " +
                 "Not listed? Use 'No correction'. Current: " + (Get-HeadsetName)
    $det = New-Object Windows.Forms.Label
    $det.Location = '12,70'; $det.Size = '456,22'; $det.ForeColor = $palette.MutedText
    $txt = New-Object Windows.Forms.TextBox
    $txt.Location = '12,96'; $txt.Size = '456,26'; $txt.BackColor = $palette.Button; $txt.ForeColor = $palette.Text; $txt.BorderStyle = 'FixedSingle'
    $list = New-Object Windows.Forms.ListBox
    $list.Location = '12,128'; $list.Size = '456,300'; $list.BackColor = $palette.Button; $list.ForeColor = $palette.Text; $list.BorderStyle = 'None'; $list.IntegralHeight = $false
    $status = New-Object Windows.Forms.Label
    $status.Location = '12,432'; $status.Size = '456,22'; $status.ForeColor = $palette.MutedText
    $btnUse = New-PanelButton $dlg 'Use selected' 12 460 150 30
    $btnNone = New-PanelButton $dlg 'No correction' 170 460 150 30
    $btnCancel = New-PanelButton $dlg 'Cancel' 328 460 140 30
    Set-PanelButtonAccent $btnUse
    $dlg.Controls.AddRange(@($info, $det, $txt, $list, $status))
    $dlg.AcceptButton = $btnUse; $dlg.CancelButton = $btnCancel

    $filter = {
        $hits = @(Find-Headsets $st.All $txt.Text)
        $n = $hits.Count
        $st.Shown = @($hits | Select-Object -First 500)
        $list.BeginUpdate(); $list.Items.Clear()
        foreach ($e in $st.Shown) { [void]$list.Items.Add($e.Label) }
        $list.EndUpdate()
        if ($list.Items.Count) { $list.SelectedIndex = 0 }
        $status.Text = if ($n -gt 500) { "$n profiles match - type more to narrow it down" } elseif ($n -eq 1) { "1 profile matches" } else { "$n profiles match" }
    }
    $apply = {
        param($entry)
        $dlg.Cursor = [Windows.Forms.Cursors]::WaitCursor; $status.Text = 'Downloading...'; $dlg.Refresh()
        try { Set-Headset $entry; $st.Changed = $true; $dlg.Close() }
        catch { $status.Text = 'Failed: ' + $_.Exception.Message; $status.ForeColor = $palette.WarningText }
        finally { $dlg.Cursor = [Windows.Forms.Cursors]::Default }
    }
    $typing = New-Object Windows.Forms.Timer
    $typing.Interval = 250
    $typing.Add_Tick({ $typing.Stop(); & $filter })
    $txt.Add_TextChanged({ $typing.Stop(); $typing.Start() })
    $btnUse.Add_Click({ if ($list.SelectedIndex -ge 0) { & $apply $st.Shown[$list.SelectedIndex] } })
    $list.Add_DoubleClick({ if ($list.SelectedIndex -ge 0) { & $apply $st.Shown[$list.SelectedIndex] } })
    $btnNone.Add_Click({ & $apply $null })
    $btnCancel.Add_Click({ $dlg.Close() })
    $dlg.Add_Shown({
        $dlg.Cursor = [Windows.Forms.Cursors]::WaitCursor; $status.Text = 'Loading the AutoEq headset list...'; $dlg.Refresh()
        try {
            $st.All = @(Get-AutoEqIndex)
            $found = @(Get-DetectedHeadsets)
            if ($found) {
                $det.Text = 'USB/Bluetooth audio found: ' + ($found -join ', ')
                # Pre-fill only a specific match (two words or more), not just a brand.
                foreach ($dn in $found) { $q = Get-BestQuery $st.All $dn; if (@($q -split ' ').Count -ge 2) { $txt.Text = $q; break } }
            } else { $det.Text = 'No USB/Bluetooth headset found (analog jacks cannot be detected)' }
            & $filter
        } catch {
            $status.Text = 'Could not load the headset list: ' + $_.Exception.Message; $status.ForeColor = $palette.WarningText
            $btnUse.Enabled = $false
        } finally { $dlg.Cursor = [Windows.Forms.Cursors]::Default; $txt.Focus() }
    })
    [void]$dlg.ShowDialog($form)
    $typing.Dispose(); $dlg.Dispose()
    return $st.Changed
}

# ---------- blind test ----------
# Global hotkeys on a message-only window. Registered when a test starts and released when it ends
# (or when the process exits), so they never exist during normal gameplay.
function Initialize-HotKeyType {
    if ('Pubg.HotKeys' -as [type]) { return }
    Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Windows.Forms;
namespace Pubg {
    public class HotKeys : NativeWindow {
        [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint mod, uint vk);
        [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hWnd, int id);
        readonly List<int> ids = new List<int>();
        public event Action<int> Pressed;
        public HotKeys() { CreateParams cp = new CreateParams(); cp.Parent = new IntPtr(-3); CreateHandle(cp); }
        // 0x4000 = MOD_NOREPEAT: holding the keys fires once.
        public bool Add(int id, uint mod, uint vk) {
            if (!RegisterHotKey(Handle, id, mod | 0x4000, vk)) return false;
            ids.Add(id); return true;
        }
        public void Close() {
            foreach (int id in ids) UnregisterHotKey(Handle, id);
            ids.Clear();
            if (Handle != IntPtr.Zero) DestroyHandle();
        }
        protected override void WndProc(ref Message m) {
            if (m.Msg == 0x0312 && Pressed != null) Pressed(m.WParam.ToInt32());
            base.WndProc(ref m);
        }
    }
}
'@
}

# Timed blind A/B test window: Settings -> Running -> Results. The order is a balanced shuffle of the
# ticked presets (New-BlindOrder); each sample plays for a fixed time, a voice says "Sample N" at
# each switch, ratings are kept per sample and the presets are only shown in the results.
function Show-BlindTest {
    $cfg = Get-BlindSettings
    # The old one-click "Blind sample" log moves into the results folder.
    if (Test-Path $BlindLegacyLog) {
        try {
            New-Item -ItemType Directory -Force $BlindDir | Out-Null
            Move-Item $BlindLegacyLog (Join-Path $BlindDir ('old_blind_log_{0:yyyy-MM-dd_HHmmss}.csv' -f (Get-Date))) -Force
        } catch { }
    }
    $bt = @{ Running = $false; Paused = $false; Order = @(); Samples = (New-Object Collections.Generic.List[object]); Sel = -1
             Left = 0.0; Last = [DateTime]::UtcNow; Seconds = 120; Prev = ''; After = 'prev'; Voice = $true; Volume = 60
             Hk = $null; Loading = $false; File = ''; AllTests = @(); BackTo = 'set' }
    $W = 416

    $dlg = New-PanelForm 'Blind test'
    $dlg.MinimizeBox = $true; $dlg.TopMost = $form.TopMost; $dlg.ShowInTaskbar = $true
    $dlg.ClientSize = New-Object Drawing.Size(($W + 24), 480)
    $mkPanel = { $p = New-Object Windows.Forms.Panel; $p.Dock = 'Fill'; $p.Visible = $false; $dlg.Controls.Add($p); $p }
    $mkLbl = { param($p, $t, $x, $y, $w, $h, $dimmed)
        $l = New-Object Windows.Forms.Label; $l.Text = $t; $l.Location = "$x,$y"; $l.Size = "$w,$h"
        if ($dimmed) { $l.ForeColor = $palette.MutedText }; $p.Controls.Add($l); $l }
    $mkBtn = { param($p, $t, $x, $y, $w, $h)
        $b = New-PanelButton $p $t $x $y $w $h; $b.TabStop = $false; $b }
    $mkChk = { param($p, $t, $x, $y, $w)
        $c = New-Object Windows.Forms.CheckBox; $c.Text = $t; $c.Location = "$x,$y"; $c.Size = "$w,24"; $p.Controls.Add($c); $c }
    $mkNum = { param($p, $x, $y, $min, $max, $step, $val)
        $n = New-Object Windows.Forms.NumericUpDown; $n.Location = "$x,$y"; $n.Size = '70,26'
        $n.Minimum = $min; $n.Maximum = $max; $n.Increment = $step; $n.Value = [math]::Min($max, [math]::Max($min, [int]$val))
        $n.BackColor = $palette.Button; $n.ForeColor = $palette.Text; $n.BorderStyle = 'FixedSingle'; $p.Controls.Add($n); $n }
    $mkCombo = { param($p, $x, $y, $w, $items, $sel)
        $c = New-Object Pubg.EditorComboBox; $c.DropDownStyle = 'DropDownList'
        $c.Location = "$x,$y"; $c.Size = "$w,26"; $c.BackColor = $palette.Button; $c.ForeColor = $palette.Text
        $c.BorderColor = $palette.Border
        foreach ($i in $items) { [void]$c.Items.Add($i) }; $c.SelectedIndex = [math]::Max(0, $sel); $p.Controls.Add($c); $c }
    $mkList = { param($p, $y, $h, $cols)
        $lv = New-Object Windows.Forms.ListView; $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.HideSelection = $false
        $lv.MultiSelect = $false; $lv.HeaderStyle = 'Nonclickable'; $lv.Location = "12,$y"; $lv.Size = "$W,$h"
        $lv.BackColor = $palette.Button; $lv.ForeColor = $palette.Text; $lv.BorderStyle = 'None'; $lv.OwnerDraw = $true
        $lv.Add_DrawItem({ param($sender, $e) if ($sender.CheckBoxes) { $e.DrawDefault = $true } })
        $lv.Add_DrawSubItem({
            param($sender, $e)
            # Keep Windows' native rendering for test checkboxes and ordinary rows.
            if (-not $e.Item.Selected -or $sender.CheckBoxes) { $e.DrawDefault = $true; return }
            $brush = New-Object Drawing.SolidBrush($palette.Selected)
            try { $e.Graphics.FillRectangle($brush, $e.Bounds) } finally { $brush.Dispose() }
            $bounds = $e.Bounds
            $bounds.X += 3; $bounds.Width = [math]::Max(0, $bounds.Width - 3)
            $flags = [Windows.Forms.TextFormatFlags]'SingleLine, VerticalCenter, EndEllipsis, NoPrefix'
            [Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.SubItem.Text, $e.SubItem.Font, $bounds, $palette.AccentText, $flags)
        })
        $lv.Add_DrawColumnHeader({
            param($sender, $e)
            $brush = New-Object Drawing.SolidBrush($palette.Border)
            try { $e.Graphics.FillRectangle($brush, $e.Bounds) } finally { $brush.Dispose() }
            $flags = [Windows.Forms.TextFormatFlags]'SingleLine, VerticalCenter, EndEllipsis, NoPrefix'
            [Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.Header.Text, $e.Font, $e.Bounds, $palette.Text, $flags)
        })
        foreach ($c in $cols) { [void]$lv.Columns.Add($c[0], $c[1]) }; $p.Controls.Add($lv); $lv }

    # --- settings ---
    $pSet = & $mkPanel
    [void](& $mkLbl $pSet 'Presets in the test' 12 12 $W 22 $true)
    $poolList = New-Object Windows.Forms.CheckedListBox
    $poolList.Location = '12,36'; $poolList.Size = "$W,223"; $poolList.IntegralHeight = $false
    $poolList.BackColor = $palette.Button; $poolList.ForeColor = $palette.Text; $poolList.CheckOnClick = $true
    $poolList.AccessibleName = 'Presets in the test'
    $poolList.DisplayMember = 'Label'
    foreach ($e in $Index) {
        [void]$poolList.Items.Add([pscustomobject]@{ Id = $e.Id; Label = (Get-PresetLabel $e) }, ($cfg.Pool -contains $e.Id))
    }
    $pSet.Controls.Add($poolList)
    $y = 269
    [void](& $mkLbl $pSet 'Time per sample' 12 ($y + 3) 150 22 $false)
    $numSec = & $mkNum $pSet 170 $y 10 600 10 $cfg.Seconds
    [void](& $mkLbl $pSet 'seconds' 248 ($y + 3) 150 22 $true)
    $y += 32
    [void](& $mkLbl $pSet 'Rounds' 12 ($y + 3) 150 22 $false)
    $numRounds = & $mkNum $pSet 170 $y 1 10 1 $cfg.Rounds
    [void](& $mkLbl $pSet 'each preset once per round' 248 ($y + 3) 180 22 $true)
    $y += 30
    $lblTotal = & $mkLbl $pSet '' 12 $y $W 22 $true
    $y += 32
    $chkVoice = & $mkChk $pSet 'Voice at each switch' 12 $y 156
    $chkVoice.Checked = [bool]$cfg.Voice
    [void](& $mkLbl $pSet 'Volume' 170 ($y + 3) 60 22 $true)
    $numVol = & $mkNum $pSet 232 $y 10 100 10 $cfg.Volume
    $y += 32
    $chkHk = & $mkChk $pSet 'Hotkeys' 12 $y 156
    $chkHk.Checked = [bool]$cfg.Hotkeys
    $modNames = @($BlindMods.Keys)
    $cmbMod = & $mkCombo $pSet 170 $y 160 $modNames ([array]::IndexOf($modNames, [string]$cfg.Modifier))
    $y += 30
    $lblKeys = & $mkLbl $pSet '' 12 $y $W 40 $true
    $y += 46
    [void](& $mkLbl $pSet 'After the test' 12 ($y + 3) 150 22 $false)
    $afterIds = @('prev') + @($Index | ForEach-Object { $_.Id })
    $afterNames = @('Go back to the previous preset') + @($Index | ForEach-Object { 'Switch to ' + (Get-PresetLabel $_) })
    $cmbAfter = & $mkCombo $pSet 170 $y ($W - 158) $afterNames ([array]::IndexOf($afterIds, [string]$cfg.After))
    $y += 44
    $btnStart = & $mkBtn $pSet 'Start' 12 $y 136 34
    Set-PanelButtonAccent $btnStart
    $btnPast = & $mkBtn $pSet 'All results' 152 $y 136 34
    $btnClose = & $mkBtn $pSet 'Close' 292 $y 136 34
    $setH = $y + 46

    # --- running ---
    $pRun = & $mkPanel
    $lblSample = & $mkLbl $pRun '' 12 10 $W 38 $false
    $lblSample.Font = New-Object Drawing.Font('Segoe UI', 18, [Drawing.FontStyle]::Bold)
    $lblTime = & $mkLbl $pRun '' 12 50 200 30 $false
    $lblTime.Font = New-Object Drawing.Font('Segoe UI', 14)
    $lblState = & $mkLbl $pRun '' 228 54 200 24 $false
    $lblState.TextAlign = 'MiddleRight'; $lblState.ForeColor = $palette.WarningText
    $pb = New-Object Windows.Forms.ProgressBar
    $pb.Location = '12,84'; $pb.Size = "$W,8"; $pb.Maximum = 1000; $pb.Style = 'Continuous'
    $pb.Add_HandleCreated({
        # The themed progress bar ignores its foreground and background colors.
        if ([Pubg.Win]::SetWindowTheme($this.Handle, '', '') -eq 0) {
            $this.BackColor = $palette.Selected; $this.ForeColor = $palette.AccentText
        }
    })
    $pRun.Controls.Add($pb)
    $lblRate = & $mkLbl $pRun '' 12 102 $W 22 $true
    $rateBtns = @()
    for ($r = 1; $r -le 5; $r++) {
        $b = & $mkBtn $pRun "$r" (12 + ($r - 1) * 84) 126 80 36
        $b.Font = New-Object Drawing.Font('Segoe UI', 12, [Drawing.FontStyle]::Bold); $b.Tag = $r
        $b.Add_Click({ Set-BlindRating $bt.Sel ([int]$this.Tag) })
        $rateBtns += $b
    }
    $lvRun = & $mkList $pRun 170 150 @(@('Sample', 90), @('Rating', 70), @('Note', ($W - 164)))
    $lblNote = & $mkLbl $pRun '' 12 326 $W 22 $true
    $txtNote = New-Object Windows.Forms.TextBox
    $txtNote.Location = '12,348'; $txtNote.Size = "$W,26"; $txtNote.BackColor = $palette.Button; $txtNote.ForeColor = $palette.Text; $txtNote.BorderStyle = 'FixedSingle'
    $pRun.Controls.Add($txtNote)
    $lblHk = & $mkLbl $pRun '' 12 382 $W 40 $true
    $btnPause = & $mkBtn $pRun 'Pause' 12 428 136 34
    $btnSkip = & $mkBtn $pRun 'Skip' 152 428 136 34
    $btnStop = & $mkBtn $pRun 'Stop and reveal' 292 428 136 34
    $runH = 474

    # --- results ---
    $pRes = & $mkPanel
    $lblResTitle = & $mkLbl $pRes 'Results' 12 10 $W 30 $false
    $lblResTitle.Font = New-Object Drawing.Font('Segoe UI', 14, [Drawing.FontStyle]::Bold)
    [void](& $mkLbl $pRes 'Per preset, best average first' 12 44 $W 22 $true)
    $lvSum = & $mkList $pRes 66 110 @(@('Preset', 196), @('Plays', 50), @('Average', 70), @('Ratings', ($W - 320)))
    [void](& $mkLbl $pRes 'Per sample' 12 184 $W 22 $true)
    $lvDet = & $mkList $pRes 206 170 @(@('Sample', 60), @('Preset', 176), @('Rating', 56), @('Note', ($W - 296)))
    $lblSaved = & $mkLbl $pRes '' 12 382 $W 40 $true
    $btnNew = & $mkBtn $pRes 'New test' 12 428 136 34
    Set-PanelButtonAccent $btnNew
    $btnResAll = & $mkBtn $pRes 'All results' 152 428 136 34
    $btnResClose = & $mkBtn $pRes 'Close' 292 428 136 34

    # --- all results (every saved test combined) ---
    $pAll = & $mkPanel
    $lblAllTitle = & $mkLbl $pAll 'All tests' 12 10 $W 30 $false
    $lblAllTitle.Font = New-Object Drawing.Font('Segoe UI', 14, [Drawing.FontStyle]::Bold)
    [void](& $mkLbl $pAll 'Per preset, ticked tests combined, best average first' 12 44 $W 22 $true)
    $lvAllSum = & $mkList $pAll 66 130 @(@('Preset', 176), @('Tests', 52), @('Rated', 52), @('Average', 72), @('Range', 60))
    [void](& $mkLbl $pAll 'Tests (untick one to leave it out)' 12 204 $W 22 $true)
    $lvTests = & $mkList $pAll 226 150 @(@('Date', 146), @('Samples', 68), @('Rated', 54), @('Best in that test', 144))
    $lvTests.CheckBoxes = $true
    $lvAllSum.ShowItemToolTips = $true; $lvTests.ShowItemToolTips = $true   # full text of cut-off names on hover
    $lblAllInfo = & $mkLbl $pAll '' 12 382 $W 40 $true
    $btnAllBack = & $mkBtn $pAll 'Back' 12 428 136 34
    $btnAllFolder = & $mkBtn $pAll 'Open folder' 152 428 136 34
    $btnAllClose = & $mkBtn $pAll 'Close' 292 428 136 34

    # --- logic ---
    function Show-BlindStage([string]$name) {
        $pSet.Visible = $name -eq 'set'; $pRun.Visible = $name -eq 'run'; $pRes.Visible = $name -eq 'res'; $pAll.Visible = $name -eq 'all'
        $h = if ($name -eq 'set') { $setH } else { $runH }
        $dlg.ClientSize = New-Object Drawing.Size(($W + 24), $h)
    }
    function Get-BlindModText { [string]$cmbMod.SelectedItem }
    function Update-BlindTotal([int]$n = $poolList.CheckedItems.Count) {
        $mod = Get-BlindModText
        $lblKeys.Text = if ($chkHk.Checked) { "$mod + F1-F5 rate 1-5,  F9 pause/resume,  F10 skip,  F12 status.`r`nHotkeys are active only while a test runs." }
                        else { 'Hotkeys off: rate by clicking in this window.' }
        $numVol.Enabled = $chkVoice.Checked; $cmbMod.Enabled = $chkHk.Checked
        if ($n -lt 2) { $lblTotal.Text = 'Tick at least 2 presets.'; $lblTotal.ForeColor = $palette.WarningText; $btnStart.Enabled = $false; return }
        $count = $n * [int]$numRounds.Value; $sec = $count * [int]$numSec.Value
        $len = if ($sec -lt 120) { "$sec seconds" } else { '{0:0} minutes' -f ($sec / 60) }
        $lblTotal.Text = "$count samples, about $len"; $lblTotal.ForeColor = $palette.MutedText; $btnStart.Enabled = $true
    }
    function Save-BlindSettings {
        $cfg.Pool = @($poolList.CheckedItems | ForEach-Object { $_.Id })
        $cfg.Seconds = [int]$numSec.Value; $cfg.Rounds = [int]$numRounds.Value
        $cfg.Voice = $chkVoice.Checked; $cfg.Volume = [int]$numVol.Value
        $cfg.Hotkeys = $chkHk.Checked; $cfg.Modifier = Get-BlindModText; $cfg.After = $afterIds[$cmbAfter.SelectedIndex]
        try { $cfg | ConvertTo-Json | Set-Content $BlindSettings -Encoding UTF8 } catch { }
    }
    function Say-Blind([string]$text) {
        if (-not $bt.Voice) { return }
        try {
            if (-not $script:Synth) {
                Add-Type -AssemblyName System.Speech
                $script:Synth = New-Object System.Speech.Synthesis.SpeechSynthesizer; $script:Synth.Rate = 1
            }
            $script:Synth.Volume = $bt.Volume
            $script:Synth.SpeakAsyncCancelAll(); [void]$script:Synth.SpeakAsync($text)
        } catch { [console]::Beep(880, 150) }
    }
    function Get-RatingText($r) { if ($r) { "$r" } else { '-' } }
    function Update-BlindRateButtons {
        $r = if ($bt.Sel -ge 0) { $bt.Samples[$bt.Sel].Rating } else { 0 }
        foreach ($b in $rateBtns) { Set-PanelButtonAccent $b ($b.Tag -eq $r) }
    }
    function Select-BlindSample([int]$i) {
        if ($i -lt 0 -or $i -ge $bt.Samples.Count) { return }
        $bt.Loading = $true
        $bt.Sel = $i; $s = $bt.Samples[$i]
        $lvRun.Items[$i].Selected = $true; $lvRun.Items[$i].EnsureVisible()
        $lblRate.Text = "Rating for sample $($s.N)  (1 = worst, 5 = best)"
        $lblNote.Text = "Note for sample $($s.N)  (optional)"
        $txtNote.Text = $s.Note
        Update-BlindRateButtons
        $bt.Loading = $false
    }
    function Set-BlindRating([int]$i, [int]$r) {
        if ($i -lt 0 -or $i -ge $bt.Samples.Count) { return }
        $bt.Samples[$i].Rating = $r; $lvRun.Items[$i].SubItems[1].Text = "$r"
        if ($i -eq $bt.Sel) { Update-BlindRateButtons }
    }
    function Update-BlindRun {
        $lblSample.Text = "Sample $($bt.Samples.Count) of $($bt.Order.Count)"
        $lblTime.Text = [TimeSpan]::FromSeconds([math]::Ceiling([math]::Max(0, $bt.Left))).ToString('m\:ss')
        $lblState.Text = if ($bt.Paused) { 'PAUSED' } else { '' }
        $pb.Value = [int][math]::Min(1000, [math]::Max(0, 1000 * (1 - $bt.Left / $bt.Seconds)))
    }
    function Add-BlindElapsed {
        if (-not $bt.Running -or $bt.Paused -or -not $bt.Samples.Count) { return }
        $now = [DateTime]::UtcNow; $dt = ($now - $bt.Last).TotalSeconds; $bt.Last = $now
        $bt.Samples[$bt.Samples.Count - 1].Played += $dt; $bt.Left -= $dt
    }
    function Step-BlindNext {
        $i = $bt.Samples.Count
        if ($i -ge $bt.Order.Count) { Stop-BlindTest; return }
        $id = $bt.Order[$i]; $e = $Index | Where-Object { $_.Id -eq $id }; $n = $i + 1
        Set-BlindSample $e $n
        $bt.Samples.Add(@{ N = $n; Id = $e.Id; Label = (Get-PresetLabel $e); Title = $e.Title; Rating = 0; Note = ''; Start = (Get-Date); Played = 0.0 })
        $it = New-Object Windows.Forms.ListViewItem("Sample $n")
        [void]$it.SubItems.Add('-'); [void]$it.SubItems.Add(''); [void]$lvRun.Items.Add($it)
        $bt.Left = [double]$bt.Seconds; $bt.Last = [DateTime]::UtcNow
        Select-BlindSample $i
        Say-Blind "Sample $n"
        Update-BlindRun
    }
    function Switch-BlindPause {
        if (-not $bt.Running) { return }
        Add-BlindElapsed
        $bt.Paused = -not $bt.Paused
        $bt.Last = [DateTime]::UtcNow
        $btnPause.Text = if ($bt.Paused) { 'Resume' } else { 'Pause' }
        Say-Blind $(if ($bt.Paused) { 'Paused' } else { 'Resumed' })
        Update-BlindRun
    }
    function Skip-BlindSample {
        if (-not $bt.Running) { return }
        Add-BlindElapsed
        $bt.Paused = $false; $btnPause.Text = 'Pause'
        Step-BlindNext
    }
    function Say-BlindStatus {
        $s = $bt.Samples[$bt.Samples.Count - 1]
        $rated = if ($s.Rating) { "rated $($s.Rating)" } else { 'not rated' }
        $paused = if ($bt.Paused) { ', paused' } else { '' }
        Say-Blind ("Sample {0} of {1}, {2} seconds left, {3}{4}" -f $s.N, $bt.Order.Count, [math]::Ceiling([math]::Max(0, $bt.Left)), $rated, $paused)
    }
    function Invoke-BlindKey([int]$id) {
        if (-not $bt.Running) { return }
        if ($id -ge 1 -and $id -le 5) { Set-BlindRating ($bt.Samples.Count - 1) $id; Say-Blind "$id" }
        elseif ($id -eq 9) { Switch-BlindPause }
        elseif ($id -eq 10) { Skip-BlindSample }
        elseif ($id -eq 12) { Say-BlindStatus }
    }
    function Start-BlindTest {
        Save-BlindSettings
        $bt.Order = [string[]](New-BlindOrder $cfg.Pool $cfg.Rounds)
        $bt.Samples.Clear(); $lvRun.Items.Clear(); $bt.Sel = -1
        $bt.Seconds = $cfg.Seconds; $bt.Voice = $cfg.Voice; $bt.Volume = $cfg.Volume; $bt.After = $cfg.After; $bt.Paused = $false
        $bt.Prev = if (Test-Path $ConfigTxt) { [IO.File]::ReadAllText($ConfigTxt) } else { '' }
        $lblHk.Text = 'Hotkeys off: rate by clicking the buttons above.'; $lblHk.ForeColor = $palette.MutedText
        if ($cfg.Hotkeys) {
            $mod = $cfg.Modifier
            $failed = @()
            try {
                Initialize-HotKeyType
                $bt.Hk = New-Object Pubg.HotKeys
                $bt.Hk.add_Pressed([Action[int]] { param($id) try { Invoke-BlindKey $id } catch { } })
                foreach ($k in @($BlindKeys.Keys | Sort-Object)) { if (-not $bt.Hk.Add($k, $BlindMods[$mod], $BlindKeys[$k])) { $failed += "F$k" } }
            } catch { $failed = @('all (' + $_.Exception.Message + ')') }
            $lblHk.Text = "Hotkeys: $mod + F1-F5 rate this sample,  F9 pause,  F10 skip,  F12 status"
            if ($failed) { $lblHk.Text += "`r`nNot available, used by another program: $mod + " + ($failed -join ', '); $lblHk.ForeColor = $palette.WarningText }
        }
        $bt.Running = $true; $btnPause.Text = 'Pause'
        Show-BlindStage 'run'
        Step-BlindNext
        $tm.Start()
    }
    function Restore-BlindAudio {
        try {
            if ($bt.After -ne 'prev') { [void](Set-Preset $bt.After) }
            elseif ($bt.Prev -and -not $bt.Prev.StartsWith("$Marker BLIND")) { [IO.File]::WriteAllText($ConfigTxt, $bt.Prev, $Utf8) }
            else { [void](Set-Preset '0') }
        } catch { }
    }
    function Save-BlindResults {
        if (-not $bt.Samples.Count) { return }
        try {
            New-Item -ItemType Directory -Force $BlindDir | Out-Null
            $bt.File = Join-Path $BlindDir ('blind_test_{0:yyyy-MM-dd_HHmmss}.csv' -f $bt.Samples[0].Start)
            @(foreach ($s in $bt.Samples) {
                [pscustomobject]@{ Sample = $s.N; Started = $s.Start.ToString('s'); SecondsPlayed = [int]$s.Played
                                   PresetId = $s.Id; PresetTitle = $s.Title; Rating = $(if ($s.Rating) { $s.Rating } else { '' }); Note = $s.Note }
            }) | Export-Csv $bt.File -NoTypeInformation -Encoding UTF8
        } catch { $bt.File = 'not saved: ' + $_.Exception.Message }
    }
    function Show-BlindResults {
        $lvSum.Items.Clear(); $lvDet.Items.Clear()
        $rows = @(foreach ($s in $bt.Samples) { [pscustomobject]@{ PresetId = $s.Id; PresetTitle = $s.Title; Rating = $s.Rating; Test = 0 } })
        foreach ($g in (Get-BlindSummary $rows)) {
            $it = New-Object Windows.Forms.ListViewItem($g.Name)
            [void]$it.SubItems.Add("$($g.Plays)"); [void]$it.SubItems.Add((Format-BlindAvg $g.Avg))
            [void]$it.SubItems.Add($g.Ratings); [void]$lvSum.Items.Add($it)
        }
        foreach ($s in $bt.Samples) {
            $it = New-Object Windows.Forms.ListViewItem("$($s.N)")
            [void]$it.SubItems.Add($s.Label); [void]$it.SubItems.Add((Get-RatingText $s.Rating))
            [void]$it.SubItems.Add($s.Note); [void]$lvDet.Items.Add($it)
        }
        $lblSaved.Text = if (Test-Path $bt.File) { 'Saved in the results folder: ' + (Split-Path $bt.File -Leaf) } else { "Results $($bt.File)" }
        Show-BlindStage 'res'
    }
    function Stop-BlindTest([switch]$Closing) {
        if (-not $bt.Running) { return }
        Add-BlindElapsed
        $bt.Running = $false; $tm.Stop()
        if ($bt.Hk) { try { $bt.Hk.Close() } catch { }; $bt.Hk = $null }
        Restore-BlindAudio
        Save-BlindResults
        if (-not $Closing) { Say-Blind 'Blind test finished'; Show-BlindResults }
    }
    # All saved tests (newest first), every one ticked; unticking recomputes the summary.
    function Show-BlindAll {
        $bt.BackTo = if ($pRes.Visible) { 'res' } else { 'set' }
        $files = if (Test-Path $BlindDir) { @(Get-ChildItem $BlindDir -Filter 'blind_test_*.csv' | Sort-Object Name -Descending) } else { @() }
        $tests = New-Object Collections.Generic.List[object]
        foreach ($f in $files) {
            try { $rows = @(Import-Csv $f.FullName) } catch { continue }
            if (-not $rows.Count) { continue }
            foreach ($row in $rows) { $row | Add-Member -NotePropertyName Test -NotePropertyValue $tests.Count -Force }
            $d = [datetime]::MinValue
            if (-not [datetime]::TryParse($rows[0].Started, [ref]$d)) { $d = $f.LastWriteTime }
            $tests.Add(@{ Date = $d; Rows = $rows })
        }
        $bt.AllTests = $tests
        $bt.Loading = $true
        $lvTests.Items.Clear()
        for ($i = 0; $i -lt $tests.Count; $i++) {
            $t = $tests[$i]
            $best = @(Get-BlindSummary $t.Rows | Where-Object { $_.Avg -ge 0 }) | Select-Object -First 1
            $it = New-Object Windows.Forms.ListViewItem($t.Date.ToString('yyyy-MM-dd HH:mm'))
            [void]$it.SubItems.Add("$($t.Rows.Count)")
            [void]$it.SubItems.Add("$(@($t.Rows | Where-Object { "$($_.Rating)" -match '^[1-5]$' }).Count)")
            [void]$it.SubItems.Add($(if ($best) { "$($best.Name) ($(Format-BlindAvg $best.Avg))" } else { 'not rated' }))
            $it.Tag = $i; $it.Checked = $true; [void]$lvTests.Items.Add($it)
        }
        $bt.Loading = $false
        Update-BlindAll
        Show-BlindStage 'all'
    }
    function Update-BlindAll {
        $lvAllSum.Items.Clear()
        if (-not $bt.AllTests.Count) { $lblAllInfo.Text = 'No saved tests yet. Each finished or stopped test is saved here.'; return }
        $picked = @(foreach ($it in $lvTests.Items) { if ($it.Checked) { $bt.AllTests[[int]$it.Tag] } })
        if (-not $picked.Count) { $lblAllInfo.Text = 'Tick at least one test.'; return }
        $rows = @(foreach ($t in $picked) { $t.Rows })
        foreach ($g in (Get-BlindSummary $rows)) {
            $it = New-Object Windows.Forms.ListViewItem($g.Name)
            [void]$it.SubItems.Add("$($g.Tests)"); [void]$it.SubItems.Add("$($g.Rated)")
            [void]$it.SubItems.Add((Format-BlindAvg $g.Avg)); [void]$it.SubItems.Add($g.Range)
            [void]$lvAllSum.Items.Add($it)
        }
        $rated = @($rows | Where-Object { "$($_.Rating)" -match '^[1-5]$' }).Count
        $days = @($picked | ForEach-Object { $_.Date.Date } | Select-Object -Unique).Count
        $lblAllInfo.Text = "$($picked.Count) of $($bt.AllTests.Count) tests, $days day(s), $($rows.Count) samples, $rated rated. " +
                           'Range = lowest-highest rating: a wide range means that preset is hard to tell apart.'
    }
    function Open-BlindFolder { New-Item -ItemType Directory -Force $BlindDir | Out-Null; Start-Process explorer.exe $BlindDir }

    $tm = New-Object Windows.Forms.Timer
    $tm.Interval = 250
    $tm.Add_Tick({ try { Add-BlindElapsed; if ($bt.Running) { if ($bt.Left -le 0) { Step-BlindNext } else { Update-BlindRun } } } catch { } })

    $poolList.Add_ItemCheck({
        param($sender, $eventArgs)
        $count = $sender.CheckedItems.Count
        if ($eventArgs.NewValue -eq 'Checked') { $count++ }
        elseif ($eventArgs.CurrentValue -eq 'Checked') { $count-- }
        Update-BlindTotal $count
    })
    $numSec.Add_ValueChanged({ Update-BlindTotal }); $numRounds.Add_ValueChanged({ Update-BlindTotal })
    $chkVoice.Add_CheckedChanged({ Update-BlindTotal }); $chkHk.Add_CheckedChanged({ Update-BlindTotal })
    $cmbMod.Add_SelectedIndexChanged({ Update-BlindTotal })
    $btnStart.Add_Click({ Start-BlindTest })
    $btnPast.Add_Click({ Show-BlindAll })
    $btnClose.Add_Click({ $dlg.Close() })
    $btnPause.Add_Click({ Switch-BlindPause })
    $btnSkip.Add_Click({ Skip-BlindSample })
    $btnStop.Add_Click({ Stop-BlindTest })
    $btnNew.Add_Click({ Show-BlindStage 'set' })
    $btnResAll.Add_Click({ Show-BlindAll })
    $btnResClose.Add_Click({ $dlg.Close() })
    $btnAllBack.Add_Click({ Show-BlindStage $bt.BackTo })
    $btnAllFolder.Add_Click({ Open-BlindFolder })
    $btnAllClose.Add_Click({ $dlg.Close() })
    $lvTests.Add_ItemChecked({ if (-not $bt.Loading) { Update-BlindAll } })
    $lvRun.Add_SelectedIndexChanged({ if (-not $bt.Loading -and $lvRun.SelectedIndices.Count) { Select-BlindSample $lvRun.SelectedIndices[0] } })
    $txtNote.Add_TextChanged({
        if ($bt.Loading -or $bt.Sel -lt 0) { return }
        $bt.Samples[$bt.Sel].Note = $txtNote.Text; $lvRun.Items[$bt.Sel].SubItems[2].Text = $txtNote.Text
    })
    $dlg.Add_FormClosing({ Stop-BlindTest -Closing; Save-BlindSettings })

    Update-BlindTotal
    Show-BlindStage 'set'
    # Centre on the panel's screen (the panel usually sits at a screen edge).
    $wa = [Windows.Forms.Screen]::FromControl($form).WorkingArea
    $dlg.StartPosition = 'Manual'
    $dlg.Location = New-Object Drawing.Point(([int]($wa.Left + ($wa.Width - $dlg.Width) / 2)), ([int]($wa.Top + ($wa.Height - $dlg.Height) / 2)))
    [void]$dlg.ShowDialog($form)
    $tm.Dispose(); $dlg.Dispose()
}

# Follow outside changes once a second and check audio on the first tick, then every three seconds.
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 1000
$script:Ticks = 0
$timer.Add_Tick({
    Update-Panel
    if ($script:Ticks % 3 -eq 0) { Update-Health }
    Receive-UpdateCheck
    $script:Ticks++
})

# Restore the saved position and preferences.
$pt = $null
if ($panelSettings) {
    $p = New-Object Drawing.Point([int]$panelSettings.X, [int]$panelSettings.Y)
    if ([Windows.Forms.Screen]::AllScreens | Where-Object { $_.WorkingArea.Contains($p) }) { $pt = $p }
    $chkTop.Checked = [bool]$panelSettings.TopMost
}
# Bypass-on-close defaults to ON until the user unticks it.
$chkBypass.Checked = if ($panelSettings -and $null -ne $panelSettings.BypassOnClose) { [bool]$panelSettings.BypassOnClose } else { $true }
$chkUpdates.Checked = if ($panelSettings -and $null -ne $panelSettings.CheckUpdates) { [bool]$panelSettings.CheckUpdates } else { $true }
if (-not $pt) {
    # Default: right edge of a secondary monitor if there is one, else the primary.
    $scr = [Windows.Forms.Screen]::AllScreens | Where-Object { -not $_.Primary } | Select-Object -First 1
    if (-not $scr) { $scr = [Windows.Forms.Screen]::PrimaryScreen }
    $top = [math]::Max($scr.WorkingArea.Top, [math]::Min($scr.WorkingArea.Top + 80, $scr.WorkingArea.Bottom - $form.Height))
    $pt = New-Object Drawing.Point(($scr.WorkingArea.Right - $form.Width - 20), $top)
}
$form.Location = $pt

function Save-PanelSettings {
    $settings = @{
        X = $form.Location.X; Y = $form.Location.Y; TopMost = $chkTop.Checked
        BypassOnClose = $chkBypass.Checked; CheckUpdates = $chkUpdates.Checked
        Theme = if ($LightMode) { 'Light' } else { 'Dark' }
    }
    try { Write-PresetFile $PanelState ($Utf8.GetBytes(($settings | ConvertTo-Json))) }
    catch { Write-Verbose "Could not save panel settings: $_" }
}

function Update-MainPanelTheme {
    $form.BackColor = $palette.Background; $form.ForeColor = $palette.Text
    if ($form.IsHandleCreated) { Set-PanelCaption $form }
    foreach ($control in $lblVolume, $lblVersion, $chkTop, $chkBypass, $chkUpdates, $chkLight) {
        $control.ForeColor = $palette.MutedText
    }
    $divider.BackColor = $palette.Border
    $customPicker.BackColor = $palette.Surface; $customPicker.ForeColor = $palette.Text
    $customPicker.BorderColor = $palette.Border
    $customPicker.ActiveBackColor = $palette.Selected; $customPicker.ActiveForeColor = $palette.AccentText
    $customPicker.ActiveBorderColor = $palette.AccentBorder
    $customPicker.Invalidate()
    foreach ($button in $btnCustomize, $btnDeleteCustom, $btnHeadset, $btnBlind, $btnTools, $warnBtn) {
        Set-PanelButtonAccent $button $false
        $button.BackColor = $palette.Surface
    }
    $warnLbl.ForeColor = $palette.WarningText
    $warnBtn.BackColor = $palette.WarningBackground; $warnBtn.ForeColor = $palette.WarningText
    Set-PanelButtonAccent $btnUpdate
    $trkVolume.LineColor = $palette.Track; $trkVolume.FillColor = $palette.AccentBorder
    $trkVolume.MarkColor = $palette.MutedText; $trkVolume.ThumbColor = $palette.AccentText
    $trkVolume.BackColor = $palette.Background
    $trkVolume.Refresh()
    if ($tips.OwnerDraw) { $tips.BackColor = $palette.Button; $tips.ForeColor = $palette.Text }
    $toolMenu.BackColor = $palette.Button; $toolMenu.ForeColor = $palette.Text
    $toolMenu.Renderer = [Windows.Forms.ToolStripProfessionalRenderer]::new(
        [Pubg.MenuColors]::new($palette.Button, $palette.Border, $palette.Selected))
    Update-Panel
}

$chkLight.Add_CheckedChanged({
    $script:LightMode = $this.Checked
    $script:Palette = Get-PanelPalette $LightMode
    Update-MainPanelTheme
    Save-PanelSettings
})

$form.Add_FormClosing({
    try { [Pubg.Taskbar]::ClearIdentity($this.Handle) }
    catch { Write-Verbose "Could not clear the taskbar identity: $_" }
    Save-Volume
    # An update reopens the panel at once, so it keeps the active preset.
    if ($chkBypass.Checked -and -not $script:RelaunchPath) { try { [void](Set-Preset '0') } catch { } }
    Save-PanelSettings
    $timer.Stop()
    Stop-UpdateCheck
})

Update-MainPanelTheme
# Give Explorer its own icon resource and identity for the PowerShell-hosted window.
$taskbarIconPath = Join-Path $Dir 'PUBG-Audio-Panel.ico'
try {
    [IO.File]::WriteAllBytes($taskbarIconPath, $panelIconBytes)
    $launcher = Get-LauncherPath
    $relaunch = if ($launcher) { '"{0}"' -f $launcher } else {
        '"{0}" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{1}"' -f (Join-Path $PSHOME 'powershell.exe'), $PSCommandPath
    }
    [Pubg.Taskbar]::SetIdentity($form.Handle, $relaunch, $taskbarIconPath)
} catch { Write-Verbose "Could not register the taskbar icon: $_" }

# PUBG-Audio.cmd starts PowerShell minimized; Windows applies that start style to the first
# ShowWindow call of the process. Spend it on a dummy call so the panel itself opens normally.
[void][Pubg.Win]::ShowWindow($form.Handle, 0)
$form.Add_Shown({
    $form.WindowState = 'Normal'
    $form.Activate()
    $timer.Start()
    if ($chkUpdates.Checked) { Start-UpdateCheck }
})
try {
    [Windows.Forms.Application]::Run($form)
} finally {
    $form.Dispose()
    $panelIcon.Dispose()
    $panelIconStream.Dispose()
    $mutex.ReleaseMutex()
    $mutex.Dispose()                                # the launcher looks for this mutex to see if a panel is open
}
if ($script:RelaunchPath) { Start-Process -FilePath $script:RelaunchPath }
