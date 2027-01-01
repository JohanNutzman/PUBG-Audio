<#
  Builds PUBG-Audio.cmd: one file that installs Equalizer APO + ReaComp + the PUBG presets/panel
  on another PC and afterwards opens the panel.

  Sources (all in the project): src\PUBG-Audio.ps1 (panel), presets\ (written by build_presets.ps1,
  which also calls this script), portable_template.cmd. Packs the panel script, presets.json and
  every preset listed in presets.json as plain text after the script.

  Usage: .\build_portable.ps1   ->  <project>\PUBG-Audio.cmd
#>
param(
    [string]$Out = (Join-Path (Split-Path $PSScriptRoot) 'PUBG-Audio.cmd')
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$presetDir = Join-Path $root 'presets'
$index = @((Get-Content (Join-Path $presetDir 'presets.json') -Raw | ConvertFrom-Json) | ForEach-Object { $_ })
if (-not ($index | Where-Object { $_.Id -eq '0' })) { throw 'presets.json has no preset 0 (Bypass); the installer starts on it.' }

$sources = [ordered]@{ 'PUBG-Audio.ps1' = (Join-Path $root 'src\PUBG-Audio.ps1'); 'presets.json' = (Join-Path $presetDir 'presets.json') }
foreach ($e in $index) { $sources[$e.File] = Join-Path $presetDir $e.File }
foreach ($name in 'Presets.ps1', 'PresetEditor.ps1', 'EqCurve.cs', 'PresetEditorControls.cs') {
    $sources[$name] = Join-Path (Join-Path $root 'src') $name
}
$names = @($sources.Keys)
$sb = New-Object Text.StringBuilder
foreach ($n in $names) {
    $text = (Get-Content $sources[$n] -Raw) -replace "`r?`n", "`r`n"   # -Raw drops a BOM
    if ($text -match '[^\x00-\x7F]') { throw "$n contains non-ASCII characters; keep packed files ASCII." }
    if ($text -match '(?m)^#@@') { throw "$n has a line starting with #@@, which is the payload separator." }
    [void]$sb.Append("#@@FILE $n`r`n").Append($text.TrimEnd()).Append("`r`n")
}
$payload = $sb.ToString()

# The panel script holds the version; the launcher shows the same one.
if ((Get-Content $sources['PUBG-Audio.ps1'] -Raw) -notmatch "(?m)^\`$AppVersion = '(\d+\.\d+\.\d+)'") { throw 'src\PUBG-Audio.ps1 has no $AppVersion = ''X.Y.Z'' line.' }
$appVersion = $Matches[1]

$template = Get-Content (Join-Path $PSScriptRoot 'portable_template.cmd') -Raw
$sha = [Security.Cryptography.SHA256]::Create()
# Content hash: same files -> same build id, so the launcher only rewrites files when something changed.
$buildId = -join ($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($template + $payload))[0..5] | ForEach-Object { $_.ToString('x2') })

$doc = ($template.Replace('__BUILD_ID__', $buildId).Replace('__APP_VERSION__', $appVersion).TrimEnd() + "`r`n#@@END-OF-SCRIPT`r`n" + $payload) -replace "`r?`n", "`r`n"
if ($doc -match '[^\x00-\x7F]') { throw 'Template contains non-ASCII characters.' }
[IO.File]::WriteAllText($Out, $doc, (New-Object Text.ASCIIEncoding))
"Built $Out  (v$appVersion, build $buildId, $([math]::Round($doc.Length / 1KB, 1)) KB, files: $($names -join ', '))"
