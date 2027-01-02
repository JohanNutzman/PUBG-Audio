$EqBandNames = [ordered]@{
    Graphic = 'Graphic point'; PK = 'Bell'; LSC = 'Low shelf'; HSC = 'High shelf'; LPQ = 'Low pass'; HPQ = 'High pass'
}

# Plugin values are stored as supplied in the preset. Convert only parameters the user edits.
$CompFields = @(
    @{ Key = 'Thresh'; Label = 'Threshold (dB)'; Min = -60; Max = 0; Dec = 2; Scale = 'dB' }
    @{ Key = 'Ratio'; Label = 'Ratio (:1)'; Min = 1; Max = 100; Dec = 2; Scale = 'ratio' }
    @{ Key = 'Attack'; Label = 'Attack (ms)'; Min = 0; Max = 500; Dec = 2; Scale = 500 }
    @{ Key = 'Release'; Label = 'Release (ms)'; Min = 0; Max = 5000; Dec = 1; Scale = 5000 }
    @{ Key = 'Hipass'; Label = 'Detector high-pass (Hz)'; Min = 0; Max = 19999; Dec = 0; Scale = 20000 }
    @{ Key = 'Lowpass'; Label = 'Detector low-pass (Hz)'; Min = 1; Max = 20000; Dec = 0; Scale = 20000 }
    @{ Key = 'Knee'; Label = 'Knee (dB)'; Min = 0; Max = 24; Dec = 2; Scale = 24 }
    @{ Key = 'Pre-comp'; Label = 'Lookahead (ms)'; Min = 0; Max = 250; Dec = 2; Scale = 250 }
    @{ Key = 'RMS size'; Label = 'RMS window (ms)'; Min = 0; Max = 1000; Dec = 2; Scale = 1000 }
    @{ Key = 'Wet'; Label = 'Wet gain (dB)'; Min = -150; Max = 24; Dec = 2; Scale = 'dB' }
    @{ Key = 'Dry'; Label = 'Dry gain (dB)'; Min = -150; Max = 24; Dec = 2; Scale = 'dB' }
    @{ Key = 'AntiAls'; Label = 'Anti-aliasing (0-1)'; Min = 0; Max = 1; Dec = 6; Scale = 1 }
)

function Convert-CompDisplay($field, [double]$value) {
    switch ($field.Scale) {
        'dB' { return (20 * [math]::Log10([math]::Max(3.16227766e-8, $value))) }
        'ratio' { return (1 + 99 * $value) }
        default { return ($value * $field.Scale) }
    }
}

function Convert-CompRaw($field, [double]$value) {
    switch ($field.Scale) {
        'dB' { return [math]::Pow(10, $value / 20) }
        'ratio' { return (($value - 1) / 99) }
        default { return ($value / $field.Scale) }
    }
}

function Get-EditorEqResponse($settings) {
    $points = @(foreach ($band in ($settings.Bands | Where-Object { $_.Enabled -and $_.Type -eq 'Graphic' } | Sort-Object Frequency)) {
        $band.Frequency; $band.Gain
    })
    $types = @{ PK = 0; LSC = 1; HSC = 2; LPQ = 3; HPQ = 4 }
    $filters = @(foreach ($band in ($settings.Bands | Where-Object { $_.Enabled -and $_.Type -ne 'Graphic' })) {
        $types[$band.Type]; $band.Frequency; $band.Gain; $band.Q
    })
    return , ([Pubg.EqCurve]::Response([double[]]$points, [double[]]$filters))
}

function Show-PresetEditor {
    $state = @{
        Entry = $null; Base = $null; Draft = $null; StartingCurve = $null; Loading = $false
        Dirty = $false; Preview = ''; Token = [guid]::NewGuid().ToString('N'); Busy = $false
    }
    $entries = @($Index)
    $dlg = New-PanelForm 'Customize audio preset'
    $dlg.ClientSize = '722,638'; $dlg.TopMost = $form.TopMost
    $preferredSize = $dlg.ClientSize
    $ownerLocation = $form.Location
    $ownerMoved = $false
    $editorTips = New-PanelToolTip
    $previewTimer = New-Object Windows.Forms.Timer
    $previewTimer.Interval = 250

    function Add-EditorLabel($parent, [string]$text, [int]$x, [int]$y, [int]$w, [int]$h = 23) {
        $label = New-Object Windows.Forms.Label
        $label.Location = "$x,$y"; $label.Size = "$w,$h"; $label.Text = $text
        $label.TextAlign = 'MiddleLeft'; $label.AutoEllipsis = $true; $label.UseMnemonic = $false
        $label.ForeColor = $palette.MutedText
        $parent.Controls.Add($label)
        return $label
    }

    function Add-EditorCombo($parent, [string]$name, [int]$x, [int]$y, [int]$w) {
        $combo = New-Object Pubg.EditorComboBox
        $combo.DropDownStyle = 'DropDownList'; $combo.Location = "$x,$y"; $combo.Size = "$w,26"
        $combo.BackColor = $palette.Button; $combo.ForeColor = $palette.Text; $combo.AccessibleName = $name
        $combo.BorderColor = $palette.Border
        $parent.Controls.Add($combo)
        return $combo
    }

    function Add-EditorNumber($parent, [string]$name, [int]$x, [int]$y, [int]$w, $min, $max, [int]$decimals) {
        $num = New-Object Pubg.EditorNumber
        $num.Location = "$x,$y"; $num.Size = "$w,26"; $num.AccessibleName = $name
        $num.Minimum = $min; $num.Maximum = $max; $num.DecimalPlaces = $decimals
        $num.Increment = if ($decimals) { 0.1 } else { 1 }
        $num.TextAlign = 'Right'; $num.BackColor = $palette.Button; $num.ForeColor = $palette.Text
        $num.BorderColor = $palette.Border
        $parent.Controls.Add($num)
        return $num
    }

    function Add-EditorCheck($parent, [string]$text, [int]$x, [int]$y, [int]$w) {
        $check = New-Object Pubg.EditorCheckBox
        $check.Location = "$x,$y"; $check.Size = "$w,25"; $check.Text = $text
        $check.BorderColor = $palette.AccentBorder
        $parent.Controls.Add($check)
        return $check
    }

    function Set-EditorNumber($control, [double]$value) {
        $control.Value = [math]::Max($control.Minimum, [math]::Min($control.Maximum, [math]::Round($value, $control.DecimalPlaces)))
    }

    function New-EditorButton($parent, [string]$text, [int]$x, [int]$y, [int]$w, [int]$h) {
        return (New-PanelButton $parent $text $x $y $w $h ([Pubg.EditorButton]))
    }

    function Confirm-Editor([string]$message) {
        return (Show-PanelMessage $message -Confirm -Title $dlg.Text -Owner $dlg -DefaultNo) -eq 'Yes'
    }

    [void](Add-EditorLabel $dlg 'Start from' 14 12 82)
    $start = Add-EditorCombo $dlg 'Starting preset' 96 10 358
    foreach ($entry in $entries) { [void]$start.Items.Add((Get-PresetLabel $entry)) }
    $resetDraft = New-EditorButton $dlg 'Reset draft' 465 9 116 28
    $delete = New-EditorButton $dlg 'Delete preset' 590 9 118 28

    $curve = New-Object Pubg.EqCurve
    $curve.Location = '14,47'; $curve.Size = '694,193'
    $curve.BackColor = $palette.Surface; $curve.ForeColor = $palette.MutedText; $curve.GridColor = $palette.Border
    $curve.StartingColor = $palette.MutedText; $curve.DraftColor = $palette.AccentText
    $dlg.Controls.Add($curve)

    $tabs = New-Object Pubg.EditorTabs
    $tabs.Location = '14,251'; $tabs.Size = '694,254'
    $tabs.BackColor = $palette.Background; $tabs.ForeColor = $palette.Text; $tabs.EdgeColor = $palette.Border
    $tabs.IdleColor = $palette.Button; $tabs.SelectedColor = $palette.Selected; $tabs.SelectedTextColor = $palette.AccentText
    $dlg.Controls.Add($tabs)
    $eq = $tabs.AddPage('EQ')
    $comp = $tabs.AddPage('Compressor')
    $advanced = $tabs.AddPage('Compressor advanced')
    $output = $tabs.AddPage('Output')

    $bands = New-Object Pubg.EditorGrid
    $bands.Location = '9,9'; $bands.Size = '401,170'; $bands.AccessibleName = 'Preset EQ bands'
    $bands.ReadOnly = $true; $bands.MultiSelect = $false; $bands.SelectionMode = 'FullRowSelect'
    $bands.RowHeadersVisible = $false; $bands.AutoSizeColumnsMode = 'Fill'
    $bands.AllowUserToAddRows = $false; $bands.AllowUserToDeleteRows = $false; $bands.AllowUserToResizeRows = $false
    $bands.BackgroundColor = $palette.Surface; $bands.GridColor = $palette.Border; $bands.EnableHeadersVisualStyles = $false
    $bands.ScrollThumbColor = $palette.AccentBorder
    $bands.BorderStyle = 'None'; $bands.ColumnHeadersBorderStyle = 'Single'; $bands.ShowCellToolTips = $false
    $bands.DefaultCellStyle.BackColor = $palette.Surface; $bands.DefaultCellStyle.ForeColor = $palette.Text
    $bands.DefaultCellStyle.SelectionBackColor = $palette.Selected; $bands.DefaultCellStyle.SelectionForeColor = $palette.AccentText
    $bands.ColumnHeadersDefaultCellStyle.BackColor = $palette.Button; $bands.ColumnHeadersDefaultCellStyle.ForeColor = $palette.Text
    $columns = [ordered]@{ Type = 121; 'Hz' = 66; 'dB' = 55; 'Q' = 47; 'On' = 38; Edit = 64 }
    foreach ($name in $columns.Keys) {
        $col = [Windows.Forms.DataGridViewTextBoxColumn]::new()
        $col.HeaderText = $name; $col.FillWeight = $columns[$name]; $col.SortMode = 'NotSortable'
        [void]$bands.Columns.Add($col)
    }
    $eq.Controls.Add($bands)
    $addBand = New-EditorButton $eq 'Add band' 9 187 101 29
    $removeBand = New-EditorButton $eq 'Remove' 117 187 88 29
    $copyEq = New-EditorButton $eq 'Copy EQ from...' 215 187 195 29
    [void](Add-EditorLabel $eq 'Filter type' 425 7 110)
    $bandType = Add-EditorCombo $eq 'EQ filter type' 550 7 119
    foreach ($type in $EqBandNames.Values) { [void]$bandType.Items.Add($type) }
    [void](Add-EditorLabel $eq 'Frequency (Hz)' 425 43 118)
    $bandFreq = Add-EditorNumber $eq 'EQ frequency (Hz)' 550 41 119 20 20000 2
    [void](Add-EditorLabel $eq 'Gain (dB)' 425 77 118)
    $bandGain = Add-EditorNumber $eq 'EQ gain (dB)' 550 75 119 -24 24 2
    [void](Add-EditorLabel $eq 'Q (width)' 425 111 118)
    $bandQ = Add-EditorNumber $eq 'EQ Q' 550 109 119 0.05 24 3
    $bandOn = Add-EditorCheck $eq 'Band enabled' 425 145 117
    $resetBand = New-EditorButton $eq 'Reset band' 550 144 119 27
    $baseBand = Add-EditorLabel $eq '' 425 181 246 34

    $compOn = Add-EditorCheck $comp 'Enable ReaComp compressor' 12 9 306
    $copyComp = New-EditorButton $comp 'Copy compressor from...' 488 7 182 30
    [void](Add-EditorLabel $comp 'Stereo-linked detector. Ratio 100 means limiting.' 12 177 650)
    $compInputs = @{}
    for ($i = 0; $i -lt $CompFields.Count; $i++) {
        $field = $CompFields[$i]
        $isAdvanced = $i -ge 6
        $offset = $i % 6
        $x = 12 + 337 * [int]([math]::Floor($offset / 3))
        $y = $(if ($isAdvanced) { 10 } else { 51 }) + 39 * ($offset % 3)
        $page = if ($isAdvanced) { $advanced } else { $comp }
        [void](Add-EditorLabel $page $field.Label $x $y 162)
        $widget = Add-EditorNumber $page $field.Label ($x + 163) $y 76 $field.Min $field.Max $field.Dec
        $widget.Tag = $field
        $reset = New-EditorButton $page 'Reset' ($x + 245) ($y - 1) 76 27
        $reset.Tag = $field
        $compInputs[$field.Key] = @{ Value = $widget; Reset = $reset }
    }
    $compFlags = @{}
    $flagLabels = [ordered]@{ AutoMkUp = 'Auto makeup gain'; AutoRel = 'Auto release'; ClsAttk = 'Classic attack' }
    $x = 12
    foreach ($key in $flagLabels.Keys) {
        $compFlags[$key] = Add-EditorCheck $advanced $flagLabels[$key] $x 135 205
        $compFlags[$key].Tag = $key
        $x += 215
    }
    [void](Add-EditorLabel $advanced 'Dry or wet at -150 dB is effectively silent.' 12 179 620)

    $useHeadset = Add-EditorCheck $output 'Use shared headset correction' 12 12 325
    $headsetName = Add-EditorLabel $output (Get-HeadsetName) 33 38 620
    $editorTips.SetToolTip($headsetName, $headsetName.Text)
    $useVolume = Add-EditorCheck $output 'Use shared main-panel volume' 12 72 330
    [void](Add-EditorLabel $output ("Current shared volume: " + (Format-Volume (Get-Volume))) 33 98 630)
    [void](Add-EditorLabel $output 'The final limiter is set to -1 dBFS.' 12 136 660)
    [void](Add-EditorLabel $output 'Use output trim below to compare the draft and starting preset at similar loudness.' 12 165 660)

    $auditionA = New-EditorButton $dlg 'A   Starting preset' 14 514 148 31
    $auditionB = New-EditorButton $dlg 'B   Draft' 170 514 123 31
    $stop = New-EditorButton $dlg 'Stop preview' 301 514 111 31
    [void](Add-EditorLabel $dlg 'Output trim (dB)' 432 518 121)
    $trim = Add-EditorNumber $dlg 'Draft output trim (dB)' 554 516 77 -30 20 2
    $resetTrim = New-EditorButton $dlg 'Reset' 637 514 71 30
    $status = Add-EditorLabel $dlg '' 14 548 694
    [void](Add-EditorLabel $dlg 'Preset name' 14 581 96)
    $nameBox = New-Object Windows.Forms.TextBox
    $nameBox.Location = '14,605'; $nameBox.Size = '258,25'; $nameBox.BorderStyle = 'FixedSingle'
    $nameBox.MaxLength = 60; $nameBox.BackColor = $palette.Button; $nameBox.ForeColor = $palette.Text; $nameBox.AccessibleName = 'Preset name'
    $dlg.Controls.Add($nameBox)
    $save = New-EditorButton $dlg 'Save' 282 597 77 31
    $saveCopy = New-EditorButton $dlg 'Save copy' 367 597 92 31
    $apply = New-EditorButton $dlg 'Save && apply' 467 597 134 31
    $close = New-EditorButton $dlg 'Close' 609 597 99 31
    Set-PanelButtonAccent $apply
    $dlg.CancelButton = $close

    function Show-EditorStatus([string]$text, [switch]$warning) {
        $status.Text = $text
        $status.ForeColor = if ($warning) { $palette.WarningText } else { $palette.MutedText }
        $editorTips.SetToolTip($status, $text)
    }

    function Update-EditorPreviewButtons {
        Set-PanelButtonAccent $auditionA ($state.Preview -eq 'A')
        Set-PanelButtonAccent $auditionB ($state.Preview -eq 'B')
        $stop.Enabled = [bool]$state.Preview
    }

    function Stop-EditorPreview {
        $previewTimer.Stop()
        Restore-PresetPreview $state.Token
        $state.Preview = ''
        Update-EditorPreviewButtons
    }

    function Listen-EditorPreset([string]$side, [switch]$refresh) {
        $previewTimer.Stop()
        try {
            $lines = if ($side -eq 'A') { [IO.File]::ReadAllLines((Join-Path $Dir $state.Entry.File)) }
                     else { @(Get-EditablePresetLines $state.Draft) }
            if (-not (Set-PresetPreview $state.Token $lines -Refresh:$refresh)) {
                $state.Preview = ''
                Update-EditorPreviewButtons
                Show-EditorStatus 'Preview stopped because the active preset was changed.'
                return
            }
            $state.Preview = $side
            Update-EditorPreviewButtons
            if ($side -eq 'A') { Show-EditorStatus ('Listening to A  |  ' + $state.Entry.Title) }
            else { Show-EditorStatus 'Listening to B  |  Draft' }
        } catch { Show-EditorStatus $_.Exception.Message -Warning }
    }

    function Update-EditorChanges([switch]$eqChanged) {
        $state.Dirty = $true
        $resetDraft.Enabled = $true
        if ($eqChanged) { $curve.SetCurves($state.StartingCurve, (Get-EditorEqResponse $state.Draft)) }
        if ($state.Preview -eq 'B') { $previewTimer.Stop(); $previewTimer.Start() }
    }

    function Get-BandText($band) {
        $type = $EqBandNames[$band.Type]
        $gain = if ($band.Type -notin 'LPQ', 'HPQ') { '{0:0.##}' -f $band.Gain } else { '' }
        $q = if ($band.Type -ne 'Graphic') { '{0:0.###}' -f $band.Q } else { '' }
        $original = $band.Original
        $change = if (-not $original) { 'Added' }
                  elseif ($band.Type -ne $original.Type -or $band.Frequency -ne $original.Frequency -or
                          $band.Gain -ne $original.Gain -or $band.Q -ne $original.Q -or $band.Enabled -ne $original.Enabled) { 'Edited' }
                  else { '' }
        return [string[]]@($type, ('{0:0.##}' -f $band.Frequency), $gain, $q, $(if ($band.Enabled) { 'Yes' } else { 'No' }), $change)
    }

    function Get-SelectedBand {
        if ($bands.SelectedRows.Count) { return $state.Draft.Bands[$bands.SelectedRows[0].Index] }
    }

    function Show-SelectedBand {
        $selected = Get-SelectedBand
        $loadingBefore = $state.Loading; $state.Loading = $true
        try {
            $bandType.Enabled = $bandFreq.Enabled = $bandOn.Enabled = $removeBand.Enabled = [bool]$selected
            $bandGain.Enabled = $selected -and $selected.Type -notin 'LPQ', 'HPQ'
            $bandQ.Enabled = $selected -and $selected.Type -ne 'Graphic'
            $resetBand.Enabled = $selected -and $null -ne $selected.Original
            $baseBand.Text = ''
            if (-not $selected) { $bandType.SelectedIndex = -1; return }
            $bandType.SelectedItem = $EqBandNames[$selected.Type]
            Set-EditorNumber $bandFreq $selected.Frequency
            Set-EditorNumber $bandGain $selected.Gain
            Set-EditorNumber $bandQ $selected.Q
            $bandOn.Checked = $selected.Enabled
            if ($selected.Original) {
                $original = $selected.Original
                $baseBand.Text = 'Start: {0:0.##} Hz, {1:+0.##;-0.##;0} dB' -f $original.Frequency, $original.Gain
            }
        } finally { $state.Loading = $loadingBefore }
    }

    function Show-EqBands([int]$select = 0) {
        $loadingBefore = $state.Loading; $state.Loading = $true
        try {
            $bands.Rows.Clear()
            foreach ($band in $state.Draft.Bands) { [void]$bands.Rows.Add([object[]](Get-BandText $band)) }
            if ($bands.Rows.Count) {
                $i = [math]::Min($select, $bands.Rows.Count - 1)
                $bands.CurrentCell = $bands.Rows[$i].Cells[0]
            }
            Show-SelectedBand
        } finally { $state.Loading = $loadingBefore }
    }

    function Edit-SelectedBand([string]$property, $value) {
        if ($state.Loading) { return }
        $selected = Get-SelectedBand
        if (-not $selected -or $selected.$property -eq $value) { return }
        $selected.$property = $value
        $row = $bands.SelectedRows[0]
        $text = Get-BandText $selected
        for ($i = 0; $i -lt $text.Count; $i++) { $row.Cells[$i].Value = $text[$i] }
        if ($property -eq 'Type') { Show-SelectedBand }
        Update-EditorChanges -eqChanged
    }

    function Update-CompInput($field) {
        $key = $field.Key
        $controls = $compInputs[$key]
        $original = Convert-CompDisplay $field $state.Base.Compressor[$key]
        $current = Convert-CompDisplay $field $state.Draft.Compressor[$key]
        $controls.Value.Enabled = $state.Draft.Compress
        $controls.Reset.Enabled = $state.Draft.Compress -and $state.Draft.Compressor[$key] -ne $state.Base.Compressor[$key]
        $controls.Value.ForeColor = if ($controls.Reset.Enabled) { $palette.AccentText } else { $palette.Text }
        Set-EditorNumber $controls.Value $current
        $editorTips.SetToolTip($controls.Value, ('Starting value: {0:0.######}' -f $original))
    }

    function Update-CompressorInputs {
        $loadingBefore = $state.Loading; $state.Loading = $true
        try {
            $compOn.Checked = $state.Draft.Compress
            foreach ($field in $CompFields) { Update-CompInput $field }
            foreach ($key in $compFlags.Keys) {
                $compFlags[$key].Checked = [bool]$state.Draft.Compressor[$key]
                $compFlags[$key].Enabled = $state.Draft.Compress
                $editorTips.SetToolTip($compFlags[$key], $(if ($state.Base.Compressor[$key]) { 'Starting value: On' } else { 'Starting value: Off' }))
            }
        } finally { $state.Loading = $loadingBefore }
    }

    function Get-CopyPresetName([string]$original) {
        for ($n = 1; ; $n++) {
            $suffix = if ($n -eq 1) { ' - custom' } else { " - custom $n" }
            $candidate = $original.Substring(0, [math]::Min($original.Length, 60 - $suffix.Length)).TrimEnd() + $suffix
            if ($Index.Title -notcontains $candidate) { return $candidate }
        }
    }

    function Load-EditorPreset($entry) {
        $base = Read-EditablePreset $entry
        $draft = Read-EditablePreset $entry
        Stop-EditorPreview
        $state.Loading = $true
        try {
            $state.Entry = $entry; $state.Base = $base; $state.Draft = $draft
            for ($n = 0; $n -lt $draft.Bands.Count; $n++) { $draft.Bands[$n].Original = $base.Bands[$n] }
            $state.StartingCurve = Get-EditorEqResponse $base
            $curve.SetCurves($state.StartingCurve, $state.StartingCurve)
            Show-EqBands
            Update-CompressorInputs
            Set-EditorNumber $trim $draft.Trim
            $editorTips.SetToolTip($trim, ('Starting trim: {0:+0.##;-0.##;0} dB' -f $base.Trim))
            $useHeadset.Checked = $draft.Headset; $useVolume.Checked = $draft.Volume
            $nameBox.Text = if ($entry.Custom) { $entry.Title } else { Get-CopyPresetName $entry.Title }
            $delete.Enabled = $saveCopy.Enabled = [bool]$entry.Custom
            $state.Dirty = $false; $resetDraft.Enabled = $false
            Show-EditorStatus 'Choose A or B to start listening.'
        } finally { $state.Loading = $false }
    }

    function Copy-EditorSection([string]$section) {
        $picker = New-PanelForm "Copy $section"
        $picker.ClientSize = '360,112'; $picker.TopMost = $dlg.TopMost
        $from = Add-EditorCombo $picker "Source preset for $section" 12 14 336
        foreach ($entry in $entries) { [void]$from.Items.Add((Get-PresetLabel $entry)) }
        $from.SelectedIndex = $start.SelectedIndex
        $copyButton = New-EditorButton $picker 'Copy' 148 60 97 32
        $copyButton.DialogResult = 'OK'; $picker.AcceptButton = $copyButton
        $cancel = New-EditorButton $picker 'Cancel' 251 60 97 32
        $cancel.DialogResult = 'Cancel'; $picker.CancelButton = $cancel
        try {
            if ($picker.ShowDialog($dlg) -ne 'OK') { return }
            $source = Read-EditablePreset $entries[$from.SelectedIndex]
            if ($section -eq 'EQ') {
                $state.Draft.Bands = $source.Bands
                Show-EqBands
                Update-EditorChanges -eqChanged
            } else {
                $state.Draft.Compressor = $source.Compressor; $state.Draft.Compress = $source.Compress
                Update-CompressorInputs
                Update-EditorChanges
            }
        } catch { Show-EditorStatus $_.Exception.Message -Warning }
        finally { $picker.Dispose() }
    }

    function Save-EditorPreset([switch]$applyNow, [switch]$copy) {
        if ($state.Busy) { return }
        $state.Busy = $true
        try {
            $id = if ($state.Entry.Custom -and -not $copy) { $state.Entry.Id } else { '' }
            $title = $nameBox.Text.Trim()
            if ($copy -and $title -eq $state.Entry.Title) { $title = Get-CopyPresetName $title }
            Stop-EditorPreview
            $saved = Save-CustomPreset $id $title $state.Draft
            $state.Dirty = $false
            try {
                if ($applyNow -or (Get-Active).Id -eq $saved) { [void](Set-Preset $saved) }
            } catch {
                $message = "The preset was saved. Activation failed.`r`n`r`n$($_.Exception.Message)"
                [void](Show-PanelMessage $message -Title 'Preset saved' -Owner $dlg)
            }
            $dlg.Close()
        } catch { Show-EditorStatus $_.Exception.Message -Warning }
        finally { $state.Busy = $false }
    }

    $start.Add_SelectionChangeCommitted({
        $next = $entries[$start.SelectedIndex]
        if ($next.Id -eq $state.Entry.Id) { return }
        try {
            if (-not $state.Dirty -or (Confirm-Editor 'Discard the draft and load the selected preset?')) {
                Load-EditorPreset $next
            }
        } catch { Show-EditorStatus $_.Exception.Message -Warning }
        $start.SelectedIndex = [array]::IndexOf($entries, $state.Entry)
    })
    $resetDraft.Add_Click({
        if (Confirm-Editor 'Reset all draft settings to the starting preset?') {
            try { Load-EditorPreset $state.Entry } catch { Show-EditorStatus $_.Exception.Message -Warning }
        }
    })
    $delete.Add_Click({
        $entry = $state.Entry
        if (-not $entry.Custom) { return }
        # Stop first: the question depends on which preset the preview returns to.
        try { Stop-EditorPreview } catch { Show-EditorStatus $_.Exception.Message -Warning; return }
        if (Confirm-Editor (Get-DeletePresetQuestion $entry)) {
            try {
                Remove-CustomPreset $entry
                $state.Dirty = $false
                $dlg.Close()
            } catch { Show-EditorStatus $_.Exception.Message -Warning }
        }
    })
    $bands.Add_SelectionChanged({ if (-not $state.Loading) { Show-SelectedBand } })
    $bandType.Add_SelectionChangeCommitted({ Edit-SelectedBand 'Type' @($EqBandNames.Keys)[$bandType.SelectedIndex] })
    $bandFreq.Add_ValueChanged({ Edit-SelectedBand 'Frequency' ([double]$this.Value) })
    $bandGain.Add_ValueChanged({ Edit-SelectedBand 'Gain' ([double]$this.Value) })
    $bandQ.Add_ValueChanged({ Edit-SelectedBand 'Q' ([double]$this.Value) })
    $bandOn.Add_CheckedChanged({ Edit-SelectedBand 'Enabled' $this.Checked })
    $addBand.Add_Click({
        $selected = Get-SelectedBand
        $type = if ($selected) { $selected.Type } elseif ($state.Draft.Bands.Count) { 'Graphic' } else { 'PK' }
        $used = @($state.Draft.Bands | Where-Object Type -eq $type | ForEach-Object Frequency)
        $frequency = 1000
        while ($used -contains $frequency -and $frequency -lt 20000) { $frequency += 1 }
        $state.Draft.Bands.Add((New-EqBand $type $frequency 0))
        Show-EqBands ($state.Draft.Bands.Count - 1)
        Update-EditorChanges -eqChanged
    })
    $removeBand.Add_Click({
        $index = $bands.SelectedRows[0].Index
        $state.Draft.Bands.RemoveAt($index)
        Show-EqBands $index
        Update-EditorChanges -eqChanged
    })
    $resetBand.Add_Click({
        $index = $bands.SelectedRows[0].Index
        $original = $state.Draft.Bands[$index].Original
        $band = New-EqBand $original.Type $original.Frequency $original.Gain $original.Q $original.Enabled
        $band.Original = $original
        $state.Draft.Bands[$index] = $band
        Show-EqBands $index
        Update-EditorChanges -eqChanged
    })
    $copyEq.Add_Click({ Copy-EditorSection 'EQ' })
    $copyComp.Add_Click({ Copy-EditorSection 'compressor' })
    $compOn.Add_CheckedChanged({
        if ($state.Loading) { return }
        $state.Draft.Compress = $this.Checked
        Update-CompressorInputs
        Update-EditorChanges
    })
    foreach ($field in $CompFields) {
        $compInputs[$field.Key].Value.Add_ValueChanged({
            if ($state.Loading) { return }
            $field = $this.Tag
            $state.Draft.Compressor[$field.Key] = Convert-CompRaw $field $this.Value
            $reset = $compInputs[$field.Key].Reset
            $reset.Enabled = $state.Draft.Compressor[$field.Key] -ne $state.Base.Compressor[$field.Key]
            $this.ForeColor = if ($reset.Enabled) { $palette.AccentText } else { $palette.Text }
            Update-EditorChanges
        })
        $compInputs[$field.Key].Reset.Add_Click({
            $field = $this.Tag
            $state.Draft.Compressor[$field.Key] = $state.Base.Compressor[$field.Key]
            $state.Loading = $true
            try { Update-CompInput $field } finally { $state.Loading = $false }
            Update-EditorChanges
        })
    }
    foreach ($flag in $compFlags.Values) {
        $flag.Add_CheckedChanged({
            if ($state.Loading) { return }
            $state.Draft.Compressor[[string]$this.Tag] = [double][bool]$this.Checked
            Update-EditorChanges
        })
    }
    $useHeadset.Add_CheckedChanged({ if (-not $state.Loading) { $state.Draft.Headset = $this.Checked; Update-EditorChanges } })
    $useVolume.Add_CheckedChanged({ if (-not $state.Loading) { $state.Draft.Volume = $this.Checked; Update-EditorChanges } })
    $trim.Add_ValueChanged({ if (-not $state.Loading) { $state.Draft.Trim = [double]$this.Value; Update-EditorChanges } })
    $resetTrim.Add_Click({ Set-EditorNumber $trim $state.Base.Trim })
    $nameBox.Add_TextChanged({ if (-not $state.Loading) { $state.Dirty = $true; $resetDraft.Enabled = $true } })
    $auditionA.Add_Click({ Listen-EditorPreset 'A' })
    $auditionB.Add_Click({ Listen-EditorPreset 'B' })
    $stop.Add_Click({
        try { Stop-EditorPreview; Show-EditorStatus 'Preview stopped.' }
        catch { Show-EditorStatus $_.Exception.Message -Warning }
    })
    $previewTimer.Add_Tick({
        $previewTimer.Stop()
        if ($state.Preview -eq 'B') { Listen-EditorPreset 'B' -Refresh }
    })
    $save.Add_Click({ Save-EditorPreset })
    $saveCopy.Add_Click({ Save-EditorPreset -copy })
    $apply.Add_Click({ Save-EditorPreset -applyNow })
    $close.Add_Click({ $dlg.Close() })
    $dlg.Add_FormClosing({
        param($sender, $eventArgs)
        if ($state.Dirty -and $eventArgs.CloseReason -eq 'UserClosing' -and -not (Confirm-Editor 'Close and discard the unsaved draft?')) {
            $eventArgs.Cancel = $true
            return
        }
        try { Stop-EditorPreview }
        catch {
            Show-EditorStatus $_.Exception.Message -Warning
            if ($eventArgs.CloseReason -eq 'UserClosing') { $eventArgs.Cancel = $true }
        }
    })
    try {
        $activeId = (Get-Active).Id
        $initial = $entries | Where-Object Id -eq $activeId | Select-Object -First 1
        if (-not $initial) { $initial = $entries[0] }
        $start.SelectedIndex = [array]::IndexOf($entries, $initial)
        Load-EditorPreset $initial
        $screen = [Windows.Forms.Screen]::FromControl($form)
        $workAreas = @($screen.WorkingArea) + @([Windows.Forms.Screen]::AllScreens |
            Where-Object DeviceName -ne $screen.DeviceName | ForEach-Object WorkingArea)
        $placement = [Pubg.EditorPlacement]::Beside($form.Bounds, $dlg.Size, [Drawing.Rectangle[]]$workAreas)
        if ($placement.Bounds.Size -ne $dlg.Size) {
            $dlg.AutoScroll = $true
            $dlg.AutoScrollMinSize = $preferredSize
        }
        $dlg.StartPosition = 'Manual'
        $dlg.Bounds = $placement.Bounds
        if ($placement.OwnerLocation -ne $ownerLocation) {
            $form.Location = $placement.OwnerLocation
            $ownerMoved = $true
        }
        [void]$dlg.ShowDialog($form)
    } finally {
        if ($ownerMoved) { $form.Location = $ownerLocation }
        $previewTimer.Dispose(); $editorTips.Dispose(); $dlg.Dispose()
    }
}
