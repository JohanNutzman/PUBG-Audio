<#
  Renders a synthetic PUBG-like test signal through every preset using Equalizer APO's own
  engine (Benchmark.exe, same config parser + VST host as the live audio path), then:
    - computes loudness-match gains so every preset is as loud as Bypass (-Calibrate)
    - prints a comparison table (footsteps / gunshots / ILD / peak vs Bypass)
  NOTE: temporarily rewrites config.txt (live audio follows it); restores it at the end.
#>
param([switch]$Calibrate, [int]$Passes = 3)
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture
$tools = $PSScriptRoot
$cfg = 'C:\Program Files\EqualizerAPO\config'
$presetDir = Join-Path (Split-Path $tools) 'presets'   # build_presets.ps1 output; rendered by absolute path
$bench = 'C:\Program Files\EqualizerAPO\Benchmark.exe'
$guid = '{62e94a23-62f5-4384-8a7c-7e5ce7ab1e36}'
$work = Join-Path $env:TEMP 'pubg_measure'; New-Item -ItemType Directory -Force $work | Out-Null
if (-not ('AudioTools' -as [type])) { Add-Type -Path (Join-Path $tools 'AudioTools.cs') }
$test = Join-Path $work 'test.wav'
[AudioTools]::Generate($test)

$origConfig = [IO.File]::ReadAllText("$cfg\config.txt")
$enc = New-Object Text.UTF8Encoding($false)

function Render($file) {
    [IO.File]::WriteAllText("$cfg\config.txt", "Include: $presetDir\$file`r`n", $enc)
    $out = Join-Path $work ($file -replace '\.txt$', '.wav')
    if (Test-Path $out) { Remove-Item $out }
    & $bench -i $test -o $out --guid $guid --nopause | Out-Null
    if (-not (Test-Path $out)) { throw "Benchmark produced no output for $file" }
    return [AudioTools]::Analyze($out)
}

$gainsFile = Join-Path $tools 'match_gains.json'
try {
    $index = Get-Content "$presetDir\presets.json" -Raw | ConvertFrom-Json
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
            foreach ($e in $index | Where-Object { $ids -contains $_.Id }) {
                $lu = (Render $e.File)[0]
                $gains[$e.Id] = [math]::Round($gains[$e.Id] + ($ref - $lu), 2)
            }
            "pass $p gains: " + (($ids | ForEach-Object { "P$_=" + $gains[$_].ToString('0.0', $inv) }) -join ' ')
        }
        ($gains | ConvertTo-Json) | Set-Content $gainsFile
        & (Join-Path $tools 'build_presets.ps1') | Out-Null
    }

    $rows = @()
    $ref = Render 'P0_Bypass.txt'
    foreach ($e in $index) {
        $m = Render $e.File
        $rows += [pscustomobject]@{
            Preset   = "P$($e.Id) $($e.Title)"
            'LUFS'   = $m[0].ToString('0.0', $inv)
            'dLoud'  = ($m[0] - $ref[0]).ToString('+0.0;-0.0;0.0', $inv)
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
    [IO.File]::WriteAllText("$cfg\config.txt", $origConfig, $enc)
}
