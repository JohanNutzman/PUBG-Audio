<#
  Renders a synthetic PUBG-like test signal through every preset using Equalizer APO's own
  engine (Benchmark.exe, same config parser + VST host as the live audio path), then:
    - computes loudness-match gains so every preset is as loud as Bypass (-Calibrate).
      $LevelMatchIds (the compressor presets and Kredozzz EQ) are matched on steady pink noise at
      $GameLevelDb, because the gunshot-heavy event signal leaves them much louder than Bypass at
      normal game level.
      The other presets are matched on the event signal.
    - prints a comparison table (footsteps / gunshots / ILD / peak vs Bypass)
  NOTE: temporarily rewrites live config.txt. Saves a recovery copy in each run's temp folder.
#>
param([switch]$Calibrate, [int]$Passes = 3)
$LevelMatchIds = '1', '2', '3', '7', '8'
$GameLevelDb = -20
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture
$tools = $PSScriptRoot

# Read the x64 installation even when launched from a 32-bit PowerShell process.
$registry = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
$apoKey = $null
try {
    $apoKey = $registry.OpenSubKey('SOFTWARE\EqualizerAPO')
    if (-not $apoKey) { throw 'Equalizer APO installation not found in HKLM:\SOFTWARE\EqualizerAPO.' }
    $installDir = $apoKey.GetValue('InstallPath')
    $configDir = $apoKey.GetValue('ConfigPath')
}
finally {
    if ($apoKey) { $apoKey.Dispose() }
    $registry.Dispose()
}
if (-not $installDir) { throw 'Equalizer APO registry entry is missing InstallPath.' }
if (-not $configDir) { $configDir = Join-Path $installDir 'config' }
$bench = Join-Path $installDir 'Benchmark.exe'
$configFile = Join-Path $configDir 'config.txt'
if (-not (Test-Path -LiteralPath $bench -PathType Leaf)) { throw "Equalizer APO Benchmark.exe not found at '$bench'." }
if (-not (Test-Path -LiteralPath $configFile -PathType Leaf)) { throw "Equalizer APO config.txt not found at '$configFile'." }

$presetDir = Join-Path (Split-Path $tools) 'presets'   # build_presets.ps1 output; rendered by absolute path
$work = Join-Path ([IO.Path]::GetTempPath()) ('pubg-measure-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
if (-not ('AudioTools' -as [type])) { Add-Type -Path (Join-Path $tools 'AudioTools.cs') }
$test = Join-Path $work 'test.wav'
[AudioTools]::Generate($test)
$levelTest = Join-Path $work 'level.wav'
[AudioTools]::GenerateLevel($levelTest, $GameLevelDb)

$enc = New-Object Text.UTF8Encoding($false)

function RenderFile($file, $in, $suffix) {
    [IO.File]::WriteAllText($configFile, "Include: $presetDir\$file`r`n", $enc)
    $out = Join-Path $work ($file -replace '\.txt$', "$suffix.wav")
    if (Test-Path $out) { Remove-Item $out }
    & $bench -i $in -o $out --nopause | Out-Null
    if (-not (Test-Path $out)) { throw "Benchmark produced no output for $file" }
    return $out
}
function Render($file) { [AudioTools]::Analyze((RenderFile $file $test '')) }
function RenderLevel($file) { [AudioTools]::FileLoudness((RenderFile $file $levelTest '_level')) }

$gainsFile = Join-Path $tools 'match_gains.json'
$index = Get-Content "$presetDir\presets.json" -Raw | ConvertFrom-Json
$recoveryFile = Join-Path $work 'config-before-measurement.txt'
[IO.File]::Copy($configFile, $recoveryFile)
Write-Host "Saved a recovery copy of '$configFile' to '$recoveryFile'."

try {
    if ($Calibrate) {
        # Keep existing gains for presets not being calibrated (only presets in presets.json are rendered).
        $gains = @{}
        if (Test-Path $gainsFile) { (Get-Content $gainsFile -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $gains[$_.Name] = [double]$_.Value } }
        $ids = @($index | Where-Object { $_.Id -ne '0' } | ForEach-Object { $_.Id })
        foreach ($i in $ids) { $gains[$i] = 0.0 }
        for ($p = 1; $p -le $Passes; $p++) {
            ($gains | ConvertTo-Json) | Set-Content $gainsFile
            & (Join-Path $tools 'build_presets.ps1') -NoPortable | Out-Null
            $ref = (Render 'P0_Bypass.txt')[0]
            $refLevel = RenderLevel 'P0_Bypass.txt'
            foreach ($e in $index | Where-Object { $ids -contains $_.Id }) {
                $diff = if ($LevelMatchIds -contains $e.Id) { $refLevel - (RenderLevel $e.File) } else { $ref - (Render $e.File)[0] }
                $gains[$e.Id] = [math]::Round($gains[$e.Id] + $diff, 2)
            }
            "pass $p gains: " + (($ids | ForEach-Object { "P$_=" + $gains[$_].ToString('0.0', $inv) }) -join ' ')
        }
        ($gains | ConvertTo-Json) | Set-Content $gainsFile
        & (Join-Path $tools 'build_presets.ps1') | Out-Null
    }

    $rows = @()
    $ref = Render 'P0_Bypass.txt'
    $refLevel = RenderLevel 'P0_Bypass.txt'
    foreach ($e in $index) {
        $m = Render $e.File
        $rows += [pscustomobject]@{
            Preset   = "P$($e.Id) $($e.Title)"
            'LUFS'   = $m[0].ToString('0.0', $inv)
            'dLoud'  = ($m[0] - $ref[0]).ToString('+0.0;-0.0;0.0', $inv)
            'dGame'  = ((RenderLevel $e.File) - $refLevel).ToString('+0.0;-0.0;0.0', $inv)
            'Peak'   = $m[1].ToString('0.0', $inv)
            'StepsQuiet' = ($m[2] - $ref[2]).ToString('+0.0;-0.0;0.0', $inv)
            'StepsGun'   = ($m[3] - $ref[3]).ToString('+0.0;-0.0;0.0', $inv)
            'StepsRumble'= ($m[4] - $ref[4]).ToString('+0.0;-0.0;0.0', $inv)
            'Gunshot'    = ($m[6] - $ref[6]).ToString('+0.0;-0.0;0.0', $inv)
            'Steps-Gun'  = (($m[2] - $m[6]) - ($ref[2] - $ref[6])).ToString('+0.0;-0.0;0.0', $inv)
            'ILD'        = $m[7].ToString('0.0', $inv)
        }
    }
    $rows | Format-Table -AutoSize | Out-String -Width 220
}
finally {
    try {
        [IO.File]::Copy($recoveryFile, $configFile, $true)
    }
    catch {
        throw "Could not restore '$configFile'. Copy '$recoveryFile' over it to recover. $($_.Exception.Message)"
    }
}
