# The APO preset is also the saved profile. Its filename is the stable ID.
$CustomPresetHeader = '# PUBG-Audio custom: '
$CustomPresetPattern = '^C[0-9a-f]{32}$'
$ReaCompLibrary = 'VSTPlugin: Library reacomp-standalone.dll'
$PreviewFile = Join-Path $Dir '_preview_active.txt'
$PreviewBackup = Join-Path $Dir '_preview_restore.json'
$PresetCulture = [Globalization.CultureInfo]::InvariantCulture

function Write-PresetFile([string]$path, [byte[]]$bytes) {
    $temp = "$path.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllBytes($temp, $bytes)
        if ([IO.File]::Exists($path)) { [IO.File]::Replace($temp, $path, [NullString]::Value) }
        else { [IO.File]::Move($temp, $path) }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}

function Update-PresetIndex {
    $custom = @(foreach ($file in Get-ChildItem -LiteralPath $Dir -Filter 'C*.txt' -File) {
        if ($file.BaseName -notmatch $CustomPresetPattern) { continue }
        try {
            $first = Get-Content -LiteralPath $file.FullName -Encoding UTF8 -TotalCount 1
            if ($first -and $first.StartsWith($CustomPresetHeader)) {
                $title = $first.Substring($CustomPresetHeader.Length)
                if ($title.Trim()) {
                    [pscustomobject]@{ Id = $file.BaseName; Number = $null; File = $file.Name; Title = $title; Desc = 'Custom preset'; Custom = $true }
                }
            }
        } catch { Write-Verbose "Could not read custom preset $($file.Name): $_" }
    })
    $script:Index = $BuiltInIndex + @($custom | Sort-Object Title, Id)
}

function Get-PresetLabel($entry) {
    if ($entry.Custom) { return $entry.Title }
    return "$($entry.Number)  $($entry.Title)"
}

function New-EqBand([string]$type, [double]$frequency, [double]$gain, [double]$q = 0.71, [bool]$enabled = $true) {
    [pscustomobject]@{ Type = $type; Frequency = $frequency; Gain = $gain; Q = $q; Enabled = $enabled; Original = $null }
}

function Read-Compressor([string]$line) {
    $parameters = [ordered]@{}
    foreach ($pair in [regex]::Matches($line.Substring($ReaCompLibrary.Length), '\s+(".*?"|\S+)\s+(\S+)')) {
        $parameters[$pair.Groups[1].Value.Trim('"')] = [double]$pair.Groups[2].Value
    }
    return $parameters
}

function Format-PresetNumber([double]$value) { $value.ToString('G15', $PresetCulture) }

function Format-Compressor($parameters) {
    $line = $ReaCompLibrary
    foreach ($key in $parameters.Keys) {
        $name = if ($key.Contains(' ')) { '"' + $key + '"' } else { $key }
        $line += " $name $(Format-PresetNumber $parameters[$key])"
    }
    return $line
}

function Read-EditablePreset($entry) {
    $settings = @{
        Bands = New-Object Collections.Generic.List[object]
        Compressor = [ordered]@{}
        Compress = $false
        Trim = 0.0
        Headset = $false
        Volume = $false
    }
    $limiter = $false
    foreach ($row in [IO.File]::ReadAllLines((Join-Path $Dir $entry.File))) {
        switch -Regex ($row.Trim()) {
            '^# Safety limiter\b' { $limiter = $true; continue }
            '^# Compressor off: (VSTPlugin: .+)$' { $settings.Compressor = Read-Compressor $Matches[1]; continue }
            '^Include: headset\.txt$' { $settings.Headset = $true; continue }
            '^Include: volume\.txt$' { $settings.Volume = $true; continue }
            '^GraphicEQ:\s*(.+)$' {
                foreach ($point in ($Matches[1] -split ';')) {
                    $freq, $gain = $point.Trim() -split '\s+'
                    $settings.Bands.Add((New-EqBand 'Graphic' $freq $gain))
                }
                continue
            }
            '^# GraphicEQ off:\s*(\S+)\s+(\S+)$' {
                $settings.Bands.Add((New-EqBand 'Graphic' $Matches[1] $Matches[2] 0.71 $false))
                continue
            }
            '^Filter:\s+(ON|OFF)\s+(\w+)\s+Fc\s+(\S+)\s+Hz(?:\s+Gain\s+(\S+)\s+dB)?\s+Q\s+(\S+)$' {
                $settings.Bands.Add((New-EqBand $Matches[2] $Matches[3] $Matches[4] $Matches[5] ($Matches[1] -eq 'ON')))
                continue
            }
            '^Preamp:\s+(\S+)\s+dB$' { $settings.Trim = [double]$Matches[1]; continue }
            '^VSTPlugin: Library reacomp-standalone\.dll\s' {
                if (-not $limiter) {
                    $settings.Compressor = Read-Compressor $row
                    $settings.Compress = $true
                }
                continue
            }
            '^[^#].*$' { throw "This preset contains a line that the editor cannot represent: $row" }
        }
    }
    if (-not $settings.Compressor.Count) {
        $settings.Compressor = Read-Compressor ($ReaCompLibrary + ' Thresh 0.177827941 Ratio 0.01010101 Attack 0.01 Release 0.024 Pre-comp 0 resvd 0 Lowpass 1 Hipass 0 SignIn 0 AudIn 0 Dry 3.16228e-08 Wet 1 PreviewF 0 "RMS size" 0.005 Knee 0.25 AutoMkUp 0 AutoRel 0 ClsAttk 0 AntiAls 0')
    }
    return $settings
}

function Get-EditablePresetLines($settings) {
    if ($settings.Compress -and $settings.Compressor.Hipass -ge $settings.Compressor.Lowpass) {
        throw 'The compressor detector high-pass must be lower than its low-pass.'
    }
    $bands = @($settings.Bands | Where-Object Type -eq 'Graphic' | Sort-Object Frequency)
    if (($bands | Where-Object Enabled | Group-Object Frequency | Where-Object Count -gt 1)) {
        throw 'Enabled graphic EQ points must have different frequencies.'
    }
    $points = @($bands | Where-Object Enabled | ForEach-Object { "$(Format-PresetNumber $_.Frequency) $(Format-PresetNumber $_.Gain)" })
    if ($settings.Headset) { 'Include: headset.txt' }
    if ($points.Count) { 'GraphicEQ: ' + ($points -join '; ') }
    foreach ($band in $bands | Where-Object { -not $_.Enabled }) {
        "# GraphicEQ off: $(Format-PresetNumber $band.Frequency) $(Format-PresetNumber $band.Gain)"
    }
    foreach ($band in $settings.Bands | Where-Object Type -ne 'Graphic') {
        $enabled = if ($band.Enabled) { 'ON' } else { 'OFF' }
        $filter = "Filter: $enabled $($band.Type) Fc $(Format-PresetNumber $band.Frequency) Hz"
        if ($band.Type -notin 'LPQ', 'HPQ') { $filter += " Gain $(Format-PresetNumber $band.Gain) dB" }
        "$filter Q $(Format-PresetNumber $band.Q)"
    }
    $comp = Format-Compressor $settings.Compressor
    if ($settings.Compress) { $comp } else { "# Compressor off: $comp" }
    "Preamp: $(Format-PresetNumber $settings.Trim) dB"
    if ($settings.Volume) { 'Include: volume.txt' }
    '# Safety limiter -1 dBFS'
    # Use the same final limiter as the shipping processed presets.
    $reference = $BuiltInIndex | Where-Object Id -eq '1'
    $last = Get-Content -LiteralPath (Join-Path $Dir $reference.File) | Where-Object { $_.StartsWith($ReaCompLibrary) } | Select-Object -Last 1
    if (-not $last) { throw 'The built-in limiter is missing. Run PUBG-Audio.cmd to repair the installation.' }
    $last
}

function Save-CustomPreset([string]$id, [string]$title, $settings) {
    $title = $title.Trim()
    if (-not $title -or $title.Length -gt 60 -or $title -match '[\p{Cc}\u2028\u2029]') { throw 'Enter a preset name of 1 to 60 characters.' }
    if ($Index | Where-Object { $_.Title -eq $title -and $_.Id -ne $id }) { throw 'A preset already has this name.' }
    if (-not $id) { $id = 'C' + [guid]::NewGuid().ToString('N') }
    if ($id -notmatch $CustomPresetPattern) { throw 'Choose a custom preset to overwrite.' }
    $lines = @("$CustomPresetHeader$title") + @(Get-EditablePresetLines $settings)
    Write-PresetFile (Join-Path $Dir "$id.txt") ($Utf8.GetBytes(($lines -join "`r`n") + "`r`n"))
    Update-PresetIndex
    return $id
}

# Move a custom preset to the Recycle Bin. Switch to Bypass first when it is active, so
# config.txt never includes a missing file.
function Remove-CustomPreset($entry) {
    if ($entry.Id -notmatch $CustomPresetPattern) { throw 'Only custom presets can be deleted.' }
    $path = Join-Path $Dir "$($entry.Id).txt"
    $wasActive = (Get-Active).Id -eq $entry.Id
    if ($wasActive) { [void](Set-Preset '0') }
    try {
        if ([IO.File]::Exists($path)) {
            Add-Type -AssemblyName Microsoft.VisualBasic
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($path, 'OnlyErrorDialogs', 'SendToRecycleBin', 'DoNothing')
            # Windows shows its own error first, for example when another program has the file open.
            if ([IO.File]::Exists($path)) { throw "'$($entry.Title)' was not deleted." }
        }
    } catch {
        if ($wasActive -and [IO.File]::Exists($path)) { [void](Set-Preset $entry.Id) }
        throw
    }
    Update-PresetIndex
}

function Get-DeletePresetQuestion($entry) {
    $question = "Delete '$($entry.Title)'? The preset file goes to the Recycle Bin."
    if ((Get-Active).Id -eq $entry.Id) { $question += "`r`n`r`nThis preset is active. The panel will switch to Bypass." }
    return $question
}

function Get-PresetPreviewToken {
    $first = if ([IO.File]::Exists($ConfigTxt)) { Get-Content -LiteralPath $ConfigTxt -TotalCount 1 }
    if ($first -match '^# PUBG-Audio active: PREVIEW ([0-9a-f]{32})$') { return $Matches[1] }
}

function Set-PresetPreview([string]$token, [string[]]$lines, [switch]$refresh) {
    $ownsPreview = (Get-PresetPreviewToken) -eq $token
    if (-not $ownsPreview) {
        if ($refresh) { return $false }
        $existed = [IO.File]::Exists($ConfigTxt)
        $previous = if ($existed) { [Convert]::ToBase64String([IO.File]::ReadAllBytes($ConfigTxt)) } else { '' }
        $snapshot = @{ Token = $token; Existed = $existed; Previous = $previous } | ConvertTo-Json -Compress
        Write-PresetFile $PreviewBackup ($Utf8.GetBytes($snapshot))
    }
    Write-PresetFile $PreviewFile ($Utf8.GetBytes(($lines -join "`r`n") + "`r`n"))
    if (-not $ownsPreview) {
        Write-PresetFile $ConfigTxt ($Utf8.GetBytes("$Marker PREVIEW $token`r`nInclude: PUBG\_preview_active.txt`r`n"))
    }
    return $true
}

function Restore-PresetPreview([string]$token = (Get-PresetPreviewToken)) {
    if ($token -and (Get-PresetPreviewToken) -eq $token) {
        $snapshot = $null
        try { $snapshot = [IO.File]::ReadAllText($PreviewBackup) | ConvertFrom-Json } catch { }
        if ($snapshot.Token -ne $token) { [void](Set-Preset '0') }
        elseif (-not $snapshot.Existed) { [IO.File]::Delete($ConfigTxt) }
        else { Write-PresetFile $ConfigTxt ([Convert]::FromBase64String($snapshot.Previous)) }
    }
    if (-not (Get-PresetPreviewToken)) {
        [IO.File]::Delete($PreviewFile)
        [IO.File]::Delete($PreviewBackup)
    }
}
