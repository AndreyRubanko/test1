# mkv-editor.ps1 - Interactive MKV stream editor
# Version: 2026-12-11 13:30
# Usage: .\mkv-editor.ps1 <input.mkv>
#        .\mkv-editor.ps1 test          (demo mode with fake data)
# Config: mkv-editor-defaults.json (same folder as script)
$ErrorActionPreference = "Stop"

# --- Test mode detection ---
$testMode = $args[0] -eq "test"

# --- Validation ---
if (-not $args[0]) {
    Write-Host "Usage: .\mkv-editor.ps1 <input.mkv>" -ForegroundColor Yellow
    Write-Host "       .\mkv-editor.ps1 test          (demo mode)" -ForegroundColor Yellow
    exit 1
}

if (-not $testMode) {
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
}
else {
    $inputFile = "C:\Movies\The.Matrix.1999.4K.BluRay.mkv"
}

Write-Host ""
Write-Host "=== mkv-editor | 2026-12-11 13:30 ===" -ForegroundColor Cyan
if ($testMode) { Write-Host "    TEST MODE - fake data, no ffmpeg" -ForegroundColor Magenta }
Write-Host ""

# --- Load defaults from JSON config ---
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$defaultsFile = Join-Path $scriptDir "mkv-editor-defaults.json"
$defaults = @{
    video    = @{ codec = $null; crf = $null; preset = $null; height = $null }
    audio    = @{ codec = $null; bitrate = $null }
    subtitle = @{ codec = $null }
}
if (Test-Path $defaultsFile) {
    $loaded = Get-Content $defaultsFile -Raw | ConvertFrom-Json
    if ($loaded.video) {
        if ($null -ne $loaded.video.codec)  { $defaults.video.codec  = $loaded.video.codec }
        if ($null -ne $loaded.video.crf)    { $defaults.video.crf    = [int]$loaded.video.crf }
        if ($null -ne $loaded.video.preset) { $defaults.video.preset = $loaded.video.preset }
        if ($null -ne $loaded.video.height) { $defaults.video.height = [int]$loaded.video.height }
    }
    if ($loaded.audio) {
        if ($null -ne $loaded.audio.codec)   { $defaults.audio.codec   = $loaded.audio.codec }
        if ($null -ne $loaded.audio.bitrate) { $defaults.audio.bitrate = [int]$loaded.audio.bitrate }
    }
    if ($loaded.subtitle) {
        if ($null -ne $loaded.subtitle.codec) { $defaults.subtitle.codec = $loaded.subtitle.codec }
    }
    Write-Host "Defaults loaded from: $defaultsFile" -ForegroundColor DarkGray
    $vParts = @()
    if ($defaults.video.codec)  { $vParts += $defaults.video.codec }
    if ($defaults.video.crf)    { $vParts += "crf$($defaults.video.crf)" }
    if ($defaults.video.preset) { $vParts += $defaults.video.preset }
    if ($defaults.video.height) { $vParts += "$($defaults.video.height)p" }
    if ($vParts.Count -gt 0) { Write-Host "  Video:    $($vParts -join ' ')" -ForegroundColor DarkGray }
    $aParts = @()
    if ($defaults.audio.codec)   { $aParts += $defaults.audio.codec }
    if ($defaults.audio.bitrate) { $aParts += "$($defaults.audio.bitrate)k" }
    if ($aParts.Count -gt 0) { Write-Host "  Audio:    $($aParts -join ' ')" -ForegroundColor DarkGray }
    if ($defaults.subtitle.codec) { Write-Host "  Subtitle: $($defaults.subtitle.codec)" -ForegroundColor DarkGray }
    Write-Host ""
}
else {
    Write-Host "No defaults file found (create mkv-editor-defaults.json next to script)" -ForegroundColor DarkGray
    Write-Host ""
}

# --- Analyze with ffprobe (or fake data in test mode) ---
if ($testMode) {
    Write-Host "Analyzing: $inputFile (TEST DATA)" -ForegroundColor Cyan
    Write-Host ""
    $probeJson = @'
{
  "format": {
    "filename": "The.Matrix.1999.4K.BluRay.mkv",
    "duration": "8133.120000",
    "bit_rate": "45000000",
    "size": "45738393600"
  },
  "streams": [
    {
      "index": 0,
      "codec_type": "video",
      "codec_name": "h264",
      "width": 3840,
      "height": 2160,
      "r_frame_rate": "24000/1001",
      "pix_fmt": "yuv420p10le",
      "bit_rate": "38000000",
      "tags": { "language": "eng", "title": "4K HDR" }
    },
    {
      "index": 1,
      "codec_type": "audio",
      "codec_name": "truehd",
      "sample_rate": "48000",
      "channels": 8,
      "channel_layout": "7.1",
      "tags": { "language": "eng", "title": "English TrueHD 7.1", "BPS": "4500000" }
    },
    {
      "index": 2,
      "codec_type": "audio",
      "codec_name": "ac3",
      "sample_rate": "48000",
      "channels": 6,
      "channel_layout": "5.1(side)",
      "bit_rate": "640000",
      "tags": { "language": "ukr", "title": "Ukrainian 5.1" }
    },
    {
      "index": 3,
      "codec_type": "audio",
      "codec_name": "aac",
      "sample_rate": "48000",
      "channels": 2,
      "channel_layout": "stereo",
      "bit_rate": "256000",
      "tags": { "language": "eng", "title": "Commentary" }
    },
    {
      "index": 4,
      "codec_type": "audio",
      "codec_name": "ac3",
      "sample_rate": "48000",
      "channels": 6,
      "channel_layout": "5.1(side)",
      "bit_rate": "448000",
      "tags": { "language": "rus", "title": "Russian 5.1" }
    },
    {
      "index": 5,
      "codec_type": "subtitle",
      "codec_name": "subrip",
      "tags": { "language": "eng", "title": "English" }
    },
    {
      "index": 6,
      "codec_type": "subtitle",
      "codec_name": "subrip",
      "tags": { "language": "ukr", "title": "Ukrainian" }
    },
    {
      "index": 7,
      "codec_type": "subtitle",
      "codec_name": "hdmv_pgs_subtitle",
      "tags": { "language": "eng", "title": "English (PGS/Forced)" }
    }
  ]
}
'@
}
else {
    Write-Host "Analyzing: $inputFile" -ForegroundColor Cyan
    Write-Host ""
    $probeJson = ffprobe -v quiet -print_format json -show_format -show_streams "$inputFile" 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { throw "ffprobe failed: $probeJson" }
}

$probe = $probeJson | ConvertFrom-Json
$duration = [double]$probe.format.duration
$totalBitrate = [long]$probe.format.bit_rate
$totalSize = [long]$probe.format.size
$durationStr = [TimeSpan]::FromSeconds($duration).ToString("hh\:mm\:ss")
$oneGB = 1073741824
$oneMB = 1048576
$oneKB = 1024

$szFileGB = "{0:N2}" -f ($totalSize / $oneGB)
$brFileKbps = "{0:N0}" -f ($totalBitrate / 1000)
Write-Host "File:      $(Split-Path $inputFile -Leaf)" -ForegroundColor White
Write-Host "Duration:  $durationStr" -ForegroundColor White
Write-Host "Size:      $szFileGB GB" -ForegroundColor White
Write-Host "Bitrate:   $brFileKbps kb/s" -ForegroundColor White
Write-Host ""


# --- Calculate actual stream sizes from packet data ---
Write-Host "Calculating actual stream sizes (scanning packets)..." -ForegroundColor Cyan

$streamSizes = @{}

$packetData = & ffprobe -v error `
    -show_entries packet=stream_index,size `
    -of csv=p=0 `
    "$inputFile"

if ($LASTEXITCODE -eq 0) {
    foreach ($line in $packetData) {
        if ($line -match '^(\d+),(\d+)$') {
            $idx = [int]$Matches[1]
            $bytes = [long]$Matches[2]

            if (-not $streamSizes.ContainsKey($idx)) {
                $streamSizes[$idx] = [long]0
            }

            $streamSizes[$idx] += $bytes
        }
    }
}

Write-Host "Packet analysis completed." -ForegroundColor Green

# --- Parse streams ---
$streams = @()
$videoIdx = 0; $audioIdx = 0; $subIdx = 0


foreach ($s in $probe.streams) {
    $bitrate = 0

    if ($s.bit_rate) {
        $bitrate = [long]$s.bit_rate
    }
    elseif ($s.tags.BPS) {
        $bitrate = [long]$s.tags.BPS
    }

    # Prefer actual packet sizes; fallback to bitrate estimation
    if ($streamSizes.ContainsKey([int]$s.index)) {
        $sizeBytes = $streamSizes[[int]$s.index]
    }
    elseif ($bitrate -gt 0) {
        $sizeBytes = [long][math]::Round($bitrate * $duration / 8)
    }
    else {
        $sizeBytes = 0
    }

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
        Action     = "copy"
        NewCodec   = ""
        NewBitrate = ""
        NewHeight  = 0
        Filters    = ""
    }
}

# --- Display streams table ---
function Show-Streams {
    Write-Host ""
    $hdr = " {0,-4} {1,-6} {2,-8} {3,-5} {4,-45} {5,-12} {6,-10} {7}" -f "#","Type","Codec","Lang","Details","Bitrate","Size","Action"
    Write-Host $hdr -ForegroundColor DarkGray
    Write-Host (" " + ("-" * 110)) -ForegroundColor DarkGray

    foreach ($s in $streams) {
        $brStr = if ($s.Bitrate -gt 0) { "{0:N0} kb/s" -f ($s.Bitrate / 1000) } else { "N/A" }
        if ($s.SizeBytes -gt $oneGB) { $szStr = "{0:N2} GB" -f ($s.SizeBytes / $oneGB) }
        elseif ($s.SizeBytes -gt $oneMB) { $szStr = "{0:N0} MB" -f ($s.SizeBytes / $oneMB) }
        elseif ($s.SizeBytes -gt 0) { $szStr = "{0:N0} KB" -f ($s.SizeBytes / $oneKB) }
        else { $szStr = "N/A" }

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

        $row = " {0,-4} {1,-6} {2,-8} {3,-5} {4,-45} {5,-12} {6,-10} {7}" -f $s.Index,$s.Type,$s.Codec,$s.Lang,$details,$brStr,$szStr,$actionStr
        Write-Host $row -ForegroundColor $color
    }
    Write-Host ""
}

# --- Menu ---
function Show-Menu {
    Write-Host "Commands:" -ForegroundColor Cyan
    Write-Host "  [number]  - Edit stream action" -ForegroundColor Gray
    Write-Host "  d         - Apply defaults to all streams" -ForegroundColor Gray
    Write-Host "  s         - Show streams table" -ForegroundColor Gray
    Write-Host "  r         - Reset all to COPY" -ForegroundColor Gray
    Write-Host "  go        - Build ffmpeg command and execute" -ForegroundColor Gray
    Write-Host "  q         - Quit" -ForegroundColor Gray
    Write-Host ""
}

# --- Edit stream ---
function Edit-Stream($idx) {
    $s = $streams | Where-Object { $_.Index -eq $idx }
    if (-not $s) {
        Write-Host "Stream #$idx not found" -ForegroundColor Red
        return
    }

    Write-Host ""
    Write-Host "Stream #$($s.Index): $($s.Type) | $($s.Info) | $($s.Lang)" -ForegroundColor Cyan
    Write-Host "  1) Copy (no changes)" -ForegroundColor White
    Write-Host "  2) Modify (defaults pre-filled, Enter to accept)" -ForegroundColor Yellow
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
                $defCodec  = if ($defaults.video.codec)  { $defaults.video.codec }  else { $s.Codec }
                $defCrf    = if ($defaults.video.crf)    { $defaults.video.crf }    else { 18 }
                $defPreset = if ($defaults.video.preset) { $defaults.video.preset } else { "slow" }
                $defHeight = if ($defaults.video.height) { $defaults.video.height } else { 0 }

                Write-Host ""
                Write-Host "  Video codec (current: $($s.Codec)):" -ForegroundColor Gray
                Write-Host "    1) libx264   2) libx265   3) libsvtav1   4) copy" -ForegroundColor Gray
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
                $defACodec  = if ($defaults.audio.codec)   { $defaults.audio.codec }   else { $s.Codec }
                $defBitrate = if ($defaults.audio.bitrate) { $defaults.audio.bitrate } else { 0 }

                Write-Host ""
                Write-Host "  Audio codec (current: $($s.Codec)):" -ForegroundColor Gray
                Write-Host "    1) ac3   2) eac3   3) aac   4) libopus   5) copy" -ForegroundColor Gray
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
                $defSCodec = if ($defaults.subtitle.codec) { $defaults.subtitle.codec } else { "copy" }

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

# --- Apply defaults to all streams ---
function Apply-Defaults {
    foreach ($s in $streams) {
        switch ($s.Type) {
            "video" {
                if ($defaults.video.codec -or $defaults.video.crf -or $defaults.video.preset -or $defaults.video.height) {
                    $codec = if ($defaults.video.codec) { $defaults.video.codec } else { $s.Codec }
                    if ($codec -eq "copy" -or ($codec -eq $s.Codec -and -not $defaults.video.codec)) {
                        $s.Action = "copy"
                        $s.NewCodec = ""; $s.NewBitrate = ""; $s.NewHeight = 0; $s.Filters = ""
                    }
                    else {
                        $s.Action = "modify"
                        $s.NewCodec = $codec
                        $crf = if ($defaults.video.crf) { $defaults.video.crf } else { 18 }
                        $s.NewBitrate = "crf$crf"
                        $preset = if ($defaults.video.preset) { $defaults.video.preset } else { "slow" }
                        $s.Filters = "preset=$preset"
                        $s.NewHeight = if ($defaults.video.height) { $defaults.video.height } else { 0 }
                    }
                }
            }
            "audio" {
                if ($defaults.audio.codec) {
                    if ($defaults.audio.codec -eq "copy") {
                        $s.Action = "copy"
                        $s.NewCodec = ""; $s.NewBitrate = ""
                    }
                    else {
                        $s.Action = "modify"
                        $s.NewCodec = $defaults.audio.codec
                        $s.NewBitrate = if ($defaults.audio.bitrate) { "$($defaults.audio.bitrate)" } else {
                            switch ($defaults.audio.codec) { "ac3" {"640"} "eac3" {"640"} "aac" {"256"} "libopus" {"192"} default {"192"} }
                        }
                    }
                }
            }
            "subtitle" {
                if ($defaults.subtitle.codec) {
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
    }
    Write-Host "Defaults applied to all streams" -ForegroundColor Green
}

# --- Build ffmpeg command ---
function Build-FfmpegCommand($outputFile) {
    $argsList = @("-i", "`"$inputFile`"")
    $outVideoIdx = 0; $outAudioIdx = 0; $outSubIdx = 0
    $codecArgs = @()
    $filterArgs = @()

    foreach ($s in ($streams | Where-Object { $_.Action -ne "delete" })) {
        $argsList += "-map"
        $argsList += "0:$($s.Index)"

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
                    $codecArgs += "-c:v:$outIdx"; $codecArgs += "copy"
                }
                else {
                    $codecArgs += "-c:v:$outIdx"; $codecArgs += $s.NewCodec
                    if ($s.NewBitrate -match "^crf(\d+)$") {
                        $codecArgs += "-crf"; $codecArgs += $Matches[1]
                    }
                    if ($s.Filters -match "preset=(\w+)") {
                        $codecArgs += "-preset"; $codecArgs += $Matches[1]
                    }
                    if ($s.NewHeight -gt 0) {
                        $filterArgs += "-vf"; $filterArgs += "scale=-2:$($s.NewHeight)"
                    }
                }
            }
            elseif ($s.Type -eq "audio") {
                if ($s.NewCodec -eq "copy") {
                    $codecArgs += "-c:a:$outIdx"; $codecArgs += "copy"
                }
                else {
                    $codecArgs += "-c:a:$outIdx"; $codecArgs += $s.NewCodec
                    if ($s.NewBitrate) {
                        $codecArgs += "-b:a:$outIdx"; $codecArgs += "$($s.NewBitrate)k"
                    }
                }
            }
            elseif ($s.Type -eq "subtitle") {
                if ($s.NewCodec -eq "copy") {
                    $codecArgs += "-c:s:$outIdx"; $codecArgs += "copy"
                }
                else {
                    $codecArgs += "-c:s:$outIdx"; $codecArgs += $s.NewCodec
                }
            }
        }
    }

    $allArgs = $argsList + $filterArgs + $codecArgs + @("`"$outputFile`"")
    return "ffmpeg " + ($allArgs -join " ")
}

# --- Estimate output size ---
function Get-EstimatedSize {
    $totalBytes = 0
    foreach ($s in ($streams | Where-Object { $_.Action -ne "delete" })) {
        if ($s.Action -eq "copy") {
            $totalBytes += $s.SizeBytes
        }
        elseif ($s.Action -eq "modify") {
            if ($s.Type -eq "video") {
                $factor = 1.0
                if ($s.NewCodec -in @("libx265","libsvtav1") -and $s.Codec -in @("h264","mpeg4","mpeg2video")) {
                    $factor *= 0.5
                }
                if ($s.NewHeight -gt 0 -and $s.Height -gt 0) {
                    $pixelRatio = ($s.NewHeight * $s.NewHeight) / ($s.Height * $s.Height)
                    $factor *= [math]::Max($pixelRatio, 0.1)
                }
                $totalBytes += [long]($s.SizeBytes * $factor)
            }
            elseif ($s.Type -eq "audio") {
                if ($s.NewBitrate) {
                    $totalBytes += [long]([int]$s.NewBitrate * 1000 * $duration / 8)
                }
                else { $totalBytes += $s.SizeBytes }
            }
            else { $totalBytes += $s.SizeBytes }
        }
    }
    return $totalBytes
}

# --- Main loop ---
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
        $estBytes = Get-EstimatedSize
        if ($estBytes -gt $oneGB) { $estStr = ("{0:N2} GB" -f ($estBytes / $oneGB)) }
        else { $estStr = ("{0:N0} MB" -f ($estBytes / $oneMB)) }
        Write-Host ""
        Write-Host "Estimated output size: ~$estStr (rough estimate)" -ForegroundColor Cyan

        $baseName = [IO.Path]::GetFileNameWithoutExtension($inputFile)
        $defaultOut = "${baseName}_edited.mkv"
        $outName = Read-Host "Output filename [default: $defaultOut]"
        if (-not $outName) { $outName = $defaultOut }

        if (-not [IO.Path]::IsPathRooted($outName)) {
            $outDir = Split-Path $inputFile -Parent
            $outName = Join-Path $outDir $outName
        }

        if ((-not $testMode) -and (Test-Path $outName)) {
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

        # Save command to last.ffmpeg.ps1 for easy re-run
        $lastFile = Join-Path $scriptDir "last.ffmpeg.ps1"
        $lastContent = "# Generated by mkv-editor $(Get-Date -Format 'yyyy-MM-dd HH:mm')`n$ffCmd"
        [IO.File]::WriteAllText($lastFile, $lastContent)
        Write-Host "Saved to: $lastFile" -ForegroundColor DarkGray

        if ($testMode) {
            Write-Host ""
            Write-Host "TEST MODE - ffmpeg would run here. Skipping." -ForegroundColor Magenta
            Write-Host ""
            break
        }

        Write-Host ""
        Write-Host "Running ffmpeg..." -ForegroundColor Green
        Write-Host ""

        Invoke-Expression $ffCmd
        if ($LASTEXITCODE -eq 0) {
            $outSize = (Get-Item $outName).Length
            $szOut = "{0:N2}" -f ($outSize / $oneGB)
            $szOrig = "{0:N2}" -f ($totalSize / $oneGB)
            Write-Host ""
            Write-Host "Done! Output: $outName" -ForegroundColor Green
            Write-Host "  Size: $szOut GB ($szOrig GB original)" -ForegroundColor Cyan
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
        Write-Host "Unknown command: type s/d/r/go/q or stream number" -ForegroundColor Yellow
    }
}
