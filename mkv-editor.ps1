# mkv-editor.ps1 — Interactive MKV stream editor
# Version: 2026-12-11 13:00
# Usage: .\mkv-editor.ps1 <input.mkv>
# Config: mkv-editor-defaults.json (same folder as script)
$ErrorActionPreference = "Stop"

# ═══════════════════════════════════════════════════════════════════
# Validation
# ═══════════════════════════════════════════════════════════════════
if (-not $args[0]) {
    Write-Host "Usage: .\mkv-editor.ps1 <input.mkv>" -ForegroundColor Yellow
    exit 1
}
$inputFile = Resolve-Path $args[0] -ErrorAction Stop
if (-not (Test-Path $inputFile)) {
    Write-Host "File not found: $inputFile" -ForegroundColor Red
    exit 1
}

foreach ($tool in @("ffprobe", "ffmpeg")) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        Write-Host "$tool not found in PATH" -ForegroundColor Red
        exit 1
    }
}

Write-Host ""
Write-Host "=== mkv-editor | 2026-12-11 13:00 ===" -ForegroundColor Cyan
Write-Host ""

# ═══════════════════════════════════════════════════════════════════
# Load defaults from JSON config
# ═══════════════════════════════════════════════════════════════════
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$defaultsFile = Join-Path $scriptDir "mkv-editor-defaults.json"
$defaults = @{
    video  = @{ codec = "libx265"; crf = 18; preset = "slow"; height = 0 }
    audio  = @{ codec = "copy"; bitrate = 0 }
    subtitle = @{ codec = "copy" }
}
if (Test-Path $defaultsFile) {
    $loaded = Get-Content $defaultsFile -Raw | ConvertFrom-Json
    if ($loaded.video) {
        if ($loaded.video.codec)  { $defaults.video.codec  = $loaded.video.codec }
        if ($loaded.video.crf)    { $defaults.video.crf    = [int]$loaded.video.crf }
        if ($loaded.video.preset) { $defaults.video.preset = $loaded.video.preset }
        if ($loaded.video.height) { $defaults.video.height = [int]$loaded.video.height }
    }
    if ($loaded.audio) {
        if ($loaded.audio.codec)   { $defaults.audio.codec   = $loaded.audio.codec }
        if ($loaded.audio.bitrate) { $defaults.audio.bitrate = [int]$loaded.audio.bitrate }
    }
    if ($loaded.subtitle) {
        if ($loaded.subtitle.codec) { $defaults.subtitle.codec = $loaded.subtitle.codec }
    }
    Write-Host "Defaults loaded from: $defaultsFile" -ForegroundColor DarkGray
    Write-Host ("  Video:    {0} crf{1} {2} {3}" -f $defaults.video.codec, $defaults.video.crf, $defaults.video.preset, $(if($defaults.video.height -gt 0){"$($defaults.video.height)p"}else{"keep"})) -ForegroundColor DarkGray
    Write-Host ("  Audio:    {0} {1}" -f $defaults.audio.codec, $(if($defaults.audio.bitrate -gt 0){"$($defaults.audio.bitrate)k"}else{""})) -ForegroundColor DarkGray
    Write-Host ("  Subtitle: {0}" -f $defaults.subtitle.codec) -ForegroundColor DarkGray
    Write-Host ""
}
else {
    Write-Host "No defaults file found (create mkv-editor-defaults.json next to script)" -ForegroundColor DarkGray
    Write-Host ""
}

# ═══════════════════════════════════════════════════════════════════
# Analyze with ffprobe
# ═══════════════════════════════════════════════════════════════════
Write-Host "Analyzing: $inputFile" -ForegroundColor Cyan
Write-Host ""

$probeJson = ffprobe -v quiet -print_format json -show_format -show_streams "$inputFile" 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) { throw "ffprobe failed: $probeJson" }
$probe = $probeJson | ConvertFrom-Json

$duration = [double]$probe.format.duration
$totalBitrate = [long]$probe.format.bit_rate
$totalSize = [long]$probe.format.size
$durationStr = [TimeSpan]::FromSeconds($duration).ToString("hh\:mm\:ss")

Write-Host ("File:      {0}" -f (Split-Path $inputFile -Leaf)) -ForegroundColor White
Write-Host ("Duration:  {0}" -f $durationStr) -ForegroundColor White
Write-Host ("Size:      {0:N2} GB" -f ($totalSize / 1GB)) -ForegroundColor White
Write-Host ("Bitrate:   {0:N0} kb/s" -f ($totalBitrate / 1000)) -ForegroundColor White
Write-Host ""

# ═══════════════════════════════════════════════════════════════════
# Parse streams
# ═══════════════════════════════════════════════════════════════════
$streams = @()
$videoIdx = 0; $audioIdx = 0; $subIdx = 0

foreach ($s in $probe.streams) {
    $bitrate = 0
    if ($s.bit_rate) { $bitrate = [long]$s.bit_rate }
    elseif ($s.tags.BPS) { $bitrate = [long]$s.tags.BPS }

    $sizeBytes = if ($bitrate -gt 0) { [math]::Round($bitrate * $duration / 8) } else { 0 }
    $lang = if ($s.tags.language) { $s.tags.language } else { "und" }
    $title = if ($s.tags.title) { $s.tags.title } else { "" }

    $typeIdx = switch ($s.codec_type) {
        "video"    { $videoIdx; $videoIdx++ }
        "audio"    { $audioIdx; $audioIdx++ }
        "subtitle" { $subIdx; $subIdx++ }
        default    { 0 }
    }

    $info = switch ($s.codec_type) {
        "video" {
            "$($s.codec_name) $($s.width)x$($s.height) $($s.r_frame_rate) fps"
            if ($s.pix_fmt) { "$($s.codec_name) $($s.width)x$($s.height) $($s.pix_fmt)" }
        }
        "audio" {
            $ch = if ($s.channels) { "$($s.channels)ch" } else { $s.channel_layout }
            "$($s.codec_name) $($s.sample_rate)Hz $ch"
        }
        "subtitle" { $s.codec_name }
        default { $s.codec_name }
    }

    $streams += [PSCustomObject]@{
        Index      = $s.index
        Type       = $s.codec_type
        TypeIdx    = $typeIdx
        Codec      = $s.codec_name
        Info       = $info
        Lang       = $lang
        Title      = $title
        Bitrate    = $bitrate
        SizeBytes  = $sizeBytes
        Width      = if ($s.width) { [int]$s.width } else { 0 }
        Height     = if ($s.height) { [int]$s.height } else { 0 }
        # Plan: copy / modify / delete
        Action     = "copy"
        NewCodec   = ""
        NewBitrate = ""
        NewHeight  = 0
        Filters    = ""
    }
}

# ═══════════════════════════════════════════════════════════════════
# Display streams table
# ═══════════════════════════════════════════════════════════════════
function Show-Streams {
    Write-Host ""
    Write-Host (" {0,-4} {1,-6} {2,-8} {3,-5} {4,-45} {5,-12} {6,-10} {7}" -f "#", "Type", "Codec", "Lang", "Details", "Bitrate", "Size", "Action") -ForegroundColor DarkGray
    Write-Host (" {0}" -f ("-" * 110)) -ForegroundColor DarkGray

    foreach ($s in $streams) {
        $brStr = if ($s.Bitrate -gt 0) { "{0:N0} kb/s" -f ($s.Bitrate / 1000) } else { "N/A" }
        $szStr = if ($s.SizeBytes -gt 1GB) { "{0:N2} GB" -f ($s.SizeBytes / 1GB) }
                 elseif ($s.SizeBytes -gt 1MB) { "{0:N0} MB" -f ($s.SizeBytes / 1MB) }
                 elseif ($s.SizeBytes -gt 0) { "{0:N0} KB" -f ($s.SizeBytes / 1KB) }
                 else { "N/A" }

        $actionStr = switch ($s.Action) {
            "copy"   { "COPY" }
            "modify" {
                $parts = @()
                if ($s.NewCodec)   { $parts += $s.NewCodec }
                if ($s.NewBitrate) { $parts += "$($s.NewBitrate)k" }
                if ($s.NewHeight -gt 0) { $parts += "$($s.NewHeight)p" }
                "-> " + ($parts -join " ")
            }
            "delete" { "DELETE" }
        }

        $color = switch ($s.Action) {
            "copy"   { "White" }
            "modify" { "Yellow" }
            "delete" { "Red" }
        }

        $titlePart = if ($s.Title) { " [$($s.Title)]" } else { "" }
        $details = "$($s.Info)$titlePart"
        if ($details.Length -gt 45) { $details = $details.Substring(0, 42) + "..." }

        Write-Host (" {0,-4} {1,-6} {2,-8} {3,-5} {4,-45} {5,-12} {6,-10} {7}" -f $s.Index, $s.Type, $s.Codec, $s.Lang, $details, $brStr, $szStr, $actionStr) -ForegroundColor $color
    }
    Write-Host ""
}

# ═══════════════════════════════════════════════════════════════════
# Interactive menu
# ═══════════════════════════════════════════════════════════════════
function Show-Menu {
    Write-Host "Commands:" -ForegroundColor Cyan
    Write-Host "  [number]  - Edit stream action (e.g. '0' to edit stream #0)" -ForegroundColor Gray
    Write-Host "  d         - Apply defaults to all streams (modify video+audio, copy subs)" -ForegroundColor Gray
    Write-Host "  s         - Show streams table" -ForegroundColor Gray
    Write-Host "  r         - Reset all to COPY" -ForegroundColor Gray
    Write-Host "  go        - Build ffmpeg command and execute" -ForegroundColor Gray
    Write-Host "  q         - Quit" -ForegroundColor Gray
    Write-Host ""
}

function Edit-Stream($idx) {
    $s = $streams | Where-Object { $_.Index -eq $idx }
    if (-not $s) {
        Write-Host "Stream #$idx not found" -ForegroundColor Red
        return
    }

    Write-Host ""
    Write-Host "Stream #$($s.Index): $($s.Type) | $($s.Info) | $($s.Lang)" -ForegroundColor Cyan
    Write-Host "  1) Copy (no changes)" -ForegroundColor White
    Write-Host "  2) Modify with defaults (press Enter to accept each default, or type to override)" -ForegroundColor Yellow
    Write-Host "  3) Delete (exclude from output)" -ForegroundColor Red
    Write-Host ""
    $choice = Read-Host "  Choice [1/2/3]"

    switch ($choice) {
        "1" {
            $s.Action = "copy"
            $s.NewCodec = ""; $s.NewBitrate = ""; $s.NewHeight = 0; $s.Filters = ""
            Write-Host "  -> COPY" -ForegroundColor Green
        }
        "2" {
            $s.Action = "modify"

            if ($s.Type -eq "video") {
                $defCodec  = $defaults.video.codec
                $defCrf    = $defaults.video.crf
                $defPreset = $defaults.video.preset
                $defHeight = $defaults.video.height

                Write-Host ""
                Write-Host "  Video codec (current: $($s.Codec)):" -ForegroundColor Gray
                Write-Host "    1) libx264 (H.264)" -ForegroundColor Gray
                Write-Host "    2) libx265 (H.265/HEVC)" -ForegroundColor Gray
                Write-Host "    3) libsvtav1 (AV1)" -ForegroundColor Gray
                Write-Host "    4) copy (keep current)" -ForegroundColor Gray
                $defCodecNum = switch ($defCodec) { "libx264" {"1"} "libx265" {"2"} "libsvtav1" {"3"} "copy" {"4"} default {"2"} }
                $vc = Read-Host "    Choice [1-4, default $defCodecNum=$defCodec]"
                if (-not $vc) { $vc = $defCodecNum }
                $s.NewCodec = switch ($vc) {
                    "1" { "libx264" }
                    "2" { "libx265" }
                    "3" { "libsvtav1" }
                    "4" { "copy" }
                    default { $defCodec }
                }

                if ($s.NewCodec -ne "copy") {
                    $crf = Read-Host "    CRF [default $defCrf]"
                    if (-not $crf) { $crf = $defCrf }
                    $s.NewBitrate = "crf$crf"

                    Write-Host "    Preset:" -ForegroundColor Gray
                    Write-Host "      1) medium  2) slow  3) slower" -ForegroundColor Gray
                    $defPresetNum = switch ($defPreset) { "medium" {"1"} "slow" {"2"} "slower" {"3"} default {"2"} }
                    $pr = Read-Host "      Choice [1-3, default $defPresetNum=$defPreset]"
                    if (-not $pr) { $pr = $defPresetNum }
                    $preset = switch ($pr) {
                        "1" { "medium" }
                        "2" { "slow" }
                        "3" { "slower" }
                        default { $defPreset }
                    }
                    $s.Filters = "preset=$preset"
                }

                Write-Host "    Resolution (current: $($s.Width)x$($s.Height)):" -ForegroundColor Gray
                $defHeightLabel = if ($defHeight -gt 0) { "${defHeight}p" } else { "keep" }
                $defResNum = switch ($defHeight) { 2160 {"2"} 1080 {"3"} 720 {"4"} 0 {"1"} default {"5"} }
                Write-Host "      1) Keep  2) 2160p  3) 1080p  4) 720p  5) Custom" -ForegroundColor Gray
                $res = Read-Host "      Choice [1-5, default $defResNum=$defHeightLabel]"
                if (-not $res) { $res = $defResNum }
                $s.NewHeight = switch ($res) {
                    "1" { 0 }
                    "2" { 2160 }
                    "3" { 1080 }
                    "4" { 720 }
                    "5" {
                        $h = Read-Host "      Enter height (e.g. 480)"
                        [int]$h
                    }
                    default { $defHeight }
                }
            }
            elseif ($s.Type -eq "audio") {
                $defACodec  = $defaults.audio.codec
                $defBitrate = $defaults.audio.bitrate

                Write-Host ""
                Write-Host "  Audio codec (current: $($s.Codec)):" -ForegroundColor Gray
                Write-Host "    1) ac3    2) eac3    3) aac    4) libopus    5) copy" -ForegroundColor Gray
                $defACodecNum = switch ($defACodec) { "ac3" {"1"} "eac3" {"2"} "aac" {"3"} "libopus" {"4"} "copy" {"5"} default {"5"} }
                $ac = Read-Host "    Choice [1-5, default $defACodecNum=$defACodec]"
                if (-not $ac) { $ac = $defACodecNum }
                $s.NewCodec = switch ($ac) {
                    "1" { "ac3" }
                    "2" { "eac3" }
                    "3" { "aac" }
                    "4" { "libopus" }
                    "5" { "copy" }
                    default { $defACodec }
                }

                if ($s.NewCodec -ne "copy") {
                    $fallbackBr = switch ($s.NewCodec) {
                        "ac3"     { "640" }
                        "eac3"    { "640" }
                        "aac"     { "256" }
                        "libopus" { "192" }
                    }
                    $showBr = if ($defBitrate -gt 0) { $defBitrate } else { $fallbackBr }
                    $br = Read-Host "    Bitrate kb/s [default $showBr]"
                    if (-not $br) { $br = $showBr }
                    $s.NewBitrate = $br
                }
            }
            elseif ($s.Type -eq "subtitle") {
                $defSCodec = $defaults.subtitle.codec

                Write-Host ""
                Write-Host "  Subtitle codec (current: $($s.Codec)):" -ForegroundColor Gray
                Write-Host "    1) copy  2) srt (subrip)  3) ass" -ForegroundColor Gray
                $defSCodecNum = switch ($defSCodec) { "copy" {"1"} "subrip" {"2"} "ass" {"3"} default {"1"} }
                $sc = Read-Host "    Choice [1-3, default $defSCodecNum=$defSCodec]"
                if (-not $sc) { $sc = $defSCodecNum }
                $s.NewCodec = switch ($sc) {
                    "1" { "copy" }
                    "2" { "subrip" }
                    "3" { "ass" }
                    default { $defSCodec }
                }
            }

            Write-Host "  -> MODIFY" -ForegroundColor Yellow
        }
        "3" {
            $s.Action = "delete"
            Write-Host "  -> DELETE" -ForegroundColor Red
        }
        default {
            Write-Host "  Invalid choice" -ForegroundColor Red
        }
    }
}

# ═══════════════════════════════════════════════════════════════════
# Apply defaults to all streams at once
# ═══════════════════════════════════════════════════════════════════
function Apply-Defaults {
    foreach ($s in $streams) {
        switch ($s.Type) {
            "video" {
                $s.Action = "modify"
                $s.NewCodec = $defaults.video.codec
                $s.NewBitrate = "crf$($defaults.video.crf)"
                $s.Filters = "preset=$($defaults.video.preset)"
                $s.NewHeight = $defaults.video.height
                if ($s.NewCodec -eq "copy") { $s.Action = "copy"; $s.NewCodec = ""; $s.NewBitrate = ""; $s.NewHeight = 0; $s.Filters = "" }
            }
            "audio" {
                if ($defaults.audio.codec -eq "copy") {
                    $s.Action = "copy"
                    $s.NewCodec = ""; $s.NewBitrate = ""
                }
                else {
                    $s.Action = "modify"
                    $s.NewCodec = $defaults.audio.codec
                    $s.NewBitrate = if ($defaults.audio.bitrate -gt 0) { "$($defaults.audio.bitrate)" } else {
                        switch ($defaults.audio.codec) { "ac3" {"640"} "eac3" {"640"} "aac" {"256"} "libopus" {"192"} default {"192"} }
                    }
                }
            }
            "subtitle" {
                if ($defaults.subtitle.codec -eq "copy") {
                    $s.Action = "copy"
                    $s.NewCodec = ""
                }
                else {
                    $s.Action = "modify"
                    $s.NewCodec = $defaults.subtitle.codec
                }
            }
        }
    }
    Write-Host "Defaults applied to all streams" -ForegroundColor Green
}

# ═══════════════════════════════════════════════════════════════════
# Build ffmpeg command
# ═══════════════════════════════════════════════════════════════════
function Build-FfmpegCommand($outputFile) {
    $args_list = @("-i", "`"$inputFile`"")

    # Map non-deleted streams
    $outVideoIdx = 0; $outAudioIdx = 0; $outSubIdx = 0
    $codecArgs = @()
    $filterArgs = @()

    foreach ($s in ($streams | Where-Object { $_.Action -ne "delete" })) {
        $args_list += "-map"
        $args_list += "0:$($s.Index)"

        $outIdx = switch ($s.Type) {
            "video"    { $outVideoIdx; $outVideoIdx++ }
            "audio"    { $outAudioIdx; $outAudioIdx++ }
            "subtitle" { $outSubIdx; $outSubIdx++ }
        }
        $typeChar = switch ($s.Type) {
            "video"    { "v" }
            "audio"    { "a" }
            "subtitle" { "s" }
        }

        if ($s.Action -eq "copy") {
            $codecArgs += "-c:$($typeChar):$outIdx"
            $codecArgs += "copy"
        }
        elseif ($s.Action -eq "modify") {
            if ($s.Type -eq "video") {
                if ($s.NewCodec -eq "copy") {
                    $codecArgs += "-c:v:$outIdx"
                    $codecArgs += "copy"
                }
                else {
                    $codecArgs += "-c:v:$outIdx"
                    $codecArgs += $s.NewCodec

                    # CRF
                    if ($s.NewBitrate -match "^crf(\d+)$") {
                        $codecArgs += "-crf"
                        $codecArgs += $Matches[1]
                    }

                    # Preset
                    if ($s.Filters -match "preset=(\w+)") {
                        $codecArgs += "-preset"
                        $codecArgs += $Matches[1]
                    }

                    # Scale
                    if ($s.NewHeight -gt 0) {
                        $filterArgs += "-vf"
                        $filterArgs += "scale=-2:$($s.NewHeight)"
                    }
                }
            }
            elseif ($s.Type -eq "audio") {
                if ($s.NewCodec -eq "copy") {
                    $codecArgs += "-c:a:$outIdx"
                    $codecArgs += "copy"
                }
                else {
                    $codecArgs += "-c:a:$outIdx"
                    $codecArgs += $s.NewCodec
                    if ($s.NewBitrate) {
                        $codecArgs += "-b:a:$outIdx"
                        $codecArgs += "$($s.NewBitrate)k"
                    }
                }
            }
            elseif ($s.Type -eq "subtitle") {
                if ($s.NewCodec -eq "copy") {
                    $codecArgs += "-c:s:$outIdx"
                    $codecArgs += "copy"
                }
                else {
                    $codecArgs += "-c:s:$outIdx"
                    $codecArgs += $s.NewCodec
                }
            }
        }
    }

    $allArgs = $args_list + $filterArgs + $codecArgs + @("`"$outputFile`"")
    return "ffmpeg " + ($allArgs -join " ")
}

# ═══════════════════════════════════════════════════════════════════
# Estimate output size
# ═══════════════════════════════════════════════════════════════════
function Get-EstimatedSize {
    $totalBytes = 0
    foreach ($s in ($streams | Where-Object { $_.Action -ne "delete" })) {
        if ($s.Action -eq "copy") {
            $totalBytes += $s.SizeBytes
        }
        elseif ($s.Action -eq "modify") {
            if ($s.Type -eq "video") {
                $factor = 1.0
                # Codec change estimate
                if ($s.NewCodec -in @("libx265","libsvtav1") -and $s.Codec -in @("h264","mpeg4","mpeg2video")) {
                    $factor *= 0.5
                }
                # Resolution change estimate
                if ($s.NewHeight -gt 0 -and $s.Height -gt 0) {
                    $pixelRatio = ($s.NewHeight * $s.NewHeight) / ($s.Height * $s.Height)
                    $factor *= [math]::Max($pixelRatio, 0.1)
                }
                $totalBytes += [long]($s.SizeBytes * $factor)
            }
            elseif ($s.Type -eq "audio") {
                if ($s.NewBitrate) {
                    $totalBytes += [long]([int]$s.NewBitrate * 1000 * $duration / 8)
                } else {
                    $totalBytes += $s.SizeBytes
                }
            }
            else {
                $totalBytes += $s.SizeBytes
            }
        }
    }
    return $totalBytes
}

# ═══════════════════════════════════════════════════════════════════
# Main loop
# ═══════════════════════════════════════════════════════════════════
Show-Streams
Show-Menu

while ($true) {
    $cmd = Read-Host ">"
    $cmd = $cmd.Trim()

    if ($cmd -eq "q") {
        Write-Host "Bye." -ForegroundColor Gray
        exit 0
    }
    elseif ($cmd -eq "s") {
        Show-Streams
    }
    elseif ($cmd -eq "d") {
        Apply-Defaults
        Show-Streams
    }
    elseif ($cmd -eq "r") {
        foreach ($s in $streams) {
            $s.Action = "copy"; $s.NewCodec = ""; $s.NewBitrate = ""; $s.NewHeight = 0; $s.Filters = ""
        }
        Write-Host "All streams reset to COPY" -ForegroundColor Green
        Show-Streams
    }
    elseif ($cmd -eq "go") {
        # Estimate
        $estBytes = Get-EstimatedSize
        $estStr = if ($estBytes -gt 1GB) { "{0:N2} GB" -f ($estBytes / 1GB) } else { "{0:N0} MB" -f ($estBytes / 1MB) }
        Write-Host ""
        Write-Host "Estimated output size: ~$estStr (rough estimate)" -ForegroundColor Cyan

        # Ask output filename
        $defaultOut = [IO.Path]::GetFileNameWithoutExtension($inputFile) + "_edited.mkv"
        $outName = Read-Host "Output filename [default: $defaultOut]"
        if (-not $outName) { $outName = $defaultOut }

        # Resolve relative to input file directory
        if (-not [IO.Path]::IsPathRooted($outName)) {
            $outName = Join-Path (Split-Path $inputFile -Parent) $outName
        }

        if (Test-Path $outName) {
            $ow = Read-Host "File exists. Overwrite? [y/N]"
            if ($ow -ne "y") {
                Write-Host "Cancelled." -ForegroundColor Yellow
                continue
            }
        }

        $ffCmd = Build-FfmpegCommand $outName

        Write-Host ""
        Write-Host "Command:" -ForegroundColor Cyan
        Write-Host "  $ffCmd" -ForegroundColor White
        Write-Host ""

        $confirm = Read-Host "Execute? [Y/n]"
        if ($confirm -eq "n") {
            Write-Host "Cancelled." -ForegroundColor Yellow
            continue
        }

        Write-Host ""
        Write-Host "Running ffmpeg..." -ForegroundColor Green
        Write-Host ""

        Invoke-Expression $ffCmd
        if ($LASTEXITCODE -eq 0) {
            $outSize = (Get-Item $outName).Length
            Write-Host ""
            Write-Host "Done! Output: $outName" -ForegroundColor Green
            Write-Host ("  Size: {0:N2} GB ({1:N2} GB original)" -f ($outSize / 1GB), ($totalSize / 1GB)) -ForegroundColor Cyan
        }
        else {
            Write-Host ""
            Write-Host "ffmpeg failed with exit code $LASTEXITCODE" -ForegroundColor Red
        }
        break
    }
    elseif ($cmd -match "^\d+$") {
        Edit-Stream ([int]$cmd)
        Show-Streams
    }
    else {
        Write-Host "Unknown command. Type 's' for streams, number to edit, 'd' for defaults, 'go' to execute, 'q' to quit." -ForegroundColor Yellow
    }
}
