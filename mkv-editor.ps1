# mkv-editor.ps1 - Interactive MKV stream editor
echo Version: 2026-12-16 v3
# Usage: .\mkv-editor.ps1 <input.mkv>
#        .\mkv-editor.ps1 test          (demo mode with fake data)
# Config: mkv-editor-defaults.json (same folder as script)
#   threads         - CPU threads for decode/encode (0 = ffmpeg default). Lower = less heat.
#   segment_minutes - encode video in N-minute chunks. Ctrl+C safe, run again to resume (0 = off).
$ErrorActionPreference = "Stop"
$inv = [Globalization.CultureInfo]::InvariantCulture

# --- Test mode detection ---
$testMode = $args[0] -eq "test"

# --- Validation ---
if (-not $args[0]) {
    Write-Host "Usage: .\mkv-editor.ps1 <input.mkv>" -ForegroundColor Yellow
    Write-Host "       .\mkv-editor.ps1 test          (demo mode)" -ForegroundColor Yellow
    exit 1
}

if (-not $testMode) {
    # -LiteralPath: file names with [ ] (e.g. "Movie [1080p].mkv") must not be treated as wildcards
    if (-not (Test-Path -LiteralPath $args[0] -PathType Leaf)) {
        Write-Host "File not found: $($args[0])" -ForegroundColor Red
        exit 1
    }
    $inputFile = (Resolve-Path -LiteralPath $args[0]).ProviderPath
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
Write-Host "=== mkv-editor | 2026-12-16 v2 ===" -ForegroundColor Cyan
if ($testMode) { Write-Host "    TEST MODE - fake data, no ffmpeg" -ForegroundColor Magenta }
Write-Host ""

# --- Load defaults from JSON config ---
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$defaultsFile = Join-Path $scriptDir "mkv-editor-defaults.json"
$defaults = @{
    video           = @{ codec = $null; crf = $null; preset = $null; height = $null }
    audio           = @{ codec = $null; bitrate = $null }
    subtitle        = @{ codec = $null }
    threads         = 0
    segment_minutes = 0
}
if (Test-Path -LiteralPath $defaultsFile) {
    $loaded = Get-Content -LiteralPath $defaultsFile -Raw | ConvertFrom-Json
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
    if ($null -ne $loaded.threads)         { $defaults.threads         = [int]$loaded.threads }
    if ($null -ne $loaded.segment_minutes) { $defaults.segment_minutes = [int]$loaded.segment_minutes }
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
    if ($defaults.threads -gt 0) { Write-Host "  Threads:  $($defaults.threads)" -ForegroundColor DarkGray }
    if ($defaults.segment_minutes -gt 0) { Write-Host "  Segments: $($defaults.segment_minutes) min (resume enabled)" -ForegroundColor DarkGray }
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
    },
    {
      "index": 8,
      "codec_type": "attachment",
      "codec_name": "ttf",
      "tags": { "filename": "Arial.ttf", "mimetype": "font/ttf" }
    }
  ]
}
'@
}
else {
    Write-Host "Analyzing: $inputFile" -ForegroundColor Cyan
    Write-Host ""
    $probeJson = & ffprobe -v quiet -print_format json -show_format -show_streams $inputFile | Out-String
    if ($LASTEXITCODE -ne 0) { throw "ffprobe failed on: $inputFile" }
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

# --- Parse streams ---
$streams = @()
$videoIdx = 0; $audioIdx = 0; $subIdx = 0

foreach ($s in $probe.streams) {
    $bitrate = 0
    if ($s.bit_rate) { $bitrate = [long]$s.bit_rate }
    elseif ($s.tags.BPS) { $bitrate = [long]$s.tags.BPS }

    $sizeBytes = if ($bitrate -gt 0) { [math]::Round($bitrate * $duration / 8) } else { 0 }
    $lang = if ($s.tags.language) { $s.tags.language } else { "und" }
    $title = if ($s.tags.title) { $s.tags.title } elseif ($s.tags.filename) { $s.tags.filename } else { "" }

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
                if ($s.NewBitrate -match '^crf') { $parts += $s.NewBitrate }
                elseif ($s.NewBitrate) { $parts += "$($s.NewBitrate)k" }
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
    if ($defaults.segment_minutes -gt 0) {
        Write-Host ""
        Write-Host "  Video re-encodes run in $($defaults.segment_minutes)-min segments. Ctrl+C to stop, run again to resume." -ForegroundColor DarkGray
    }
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
            if ($s.Type -notin @("video", "audio", "subtitle")) {
                Write-Host "  $($s.Type) streams can only be copied or deleted" -ForegroundColor Yellow
                return
            }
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

# ============================================================================
# ffmpeg argument builders. All return string arrays and are run with
# "& ffmpeg @args" (no Invoke-Expression), so paths with ' $ ` [ ] are safe.
# ============================================================================

# Number -> string with "." decimal separator regardless of Windows locale
function Format-Num([double]$n) {
    return $n.ToString("0.###", $inv)
}

# Display / save a command in a form that can be pasted into PowerShell
function Format-Cmd([string[]]$argList) {
    $parts = foreach ($a in $argList) {
        if ($a -match '^[A-Za-z0-9_\-\.:=/\\,+]+$') { $a }
        else { "'" + ($a -replace "'", "''") + "'" }
    }
    return "ffmpeg " + ($parts -join " ")
}

function Get-TypeChar([string]$type) {
    switch ($type) {
        "video"      { return "v" }
        "audio"      { return "a" }
        "subtitle"   { return "s" }
        "attachment" { return "t" }
        "data"       { return "d" }
    }
    return $null
}

function Test-EncodesVideo($s) {
    return ($s.Type -eq "video" -and $s.Action -eq "modify" -and $s.NewCodec -and $s.NewCodec -ne "copy")
}

# Codec/quality/scale args for one re-encoded video stream (output video index $outIdx)
function Get-VideoCodecArgs($s, [int]$outIdx) {
    $a = @("-c:v:$outIdx", $s.NewCodec)
    if ($s.NewBitrate -match '^crf(\d+)$') {
        $a += "-crf:v:$outIdx"; $a += $Matches[1]
    }
    if ($s.Filters -match 'preset=(\w+)') {
        $preset = $Matches[1]
        # libsvtav1 presets are numbers (0 = slowest ... 13 = fastest)
        if ($s.NewCodec -eq "libsvtav1") {
            $preset = switch ($preset) { "medium" { "8" } "slow" { "6" } "slower" { "4" } default { $preset } }
        }
        $a += "-preset:v:$outIdx"; $a += $preset
    }
    if ($s.NewHeight -gt 0) {
        $a += "-filter:v:$outIdx"; $a += "scale=-2:$($s.NewHeight)"
    }
    return $a
}

# Decoder + filter thread limits (must come BEFORE -i)
function Get-InputThreadArgs {
    if ($defaults.threads -gt 0) {
        return @("-threads", "$($defaults.threads)", "-filter_threads", "$($defaults.threads)")
    }
    return @()
}

# Encoder thread limits (AFTER -i). libx265 ignores -threads and needs pools=N.
function Get-EncoderThreadArgs([string[]]$codecs) {
    $t = $defaults.threads
    if ($t -le 0 -or -not $codecs) { return @() }
    $a = @()
    $genericAdded = $false
    foreach ($c in ($codecs | Select-Object -Unique)) {
        switch ($c) {
            "libx265"   { $a += "-x265-params"; $a += "pools=$t" }
            "libsvtav1" { $a += "-svtav1-params"; $a += "lp=$t" }
            default {
                if (-not $genericAdded) { $a += "-threads"; $a += "$t"; $genericAdded = $true }
            }
        }
    }
    return $a
}

# -map and -c args for all kept streams.
#   $src           - input index the original file has in this command (0 = single pass, 1 = final mux)
#   $segVideoIndex - original stream index of the segmented video (taken from input 0 = concat, copied)
function Get-StreamArgs {
    param([int]$segVideoIndex = -1, [int]$src = 0)
    $maps = @(); $codecs = @()
    $counters = @{}
    foreach ($s in @($streams | Where-Object { $_.Action -ne "delete" })) {
        $tc = Get-TypeChar $s.Type
        if (-not $tc) { continue }
        if (-not $counters.ContainsKey($tc)) { $counters[$tc] = 0 }
        $outIdx = $counters[$tc]
        $counters[$tc]++

        if ($s.Index -eq $segVideoIndex) {
            $maps += "-map"; $maps += "0:v:0"
            $codecs += "-c:v:$outIdx"; $codecs += "copy"
            # Segments were written without metadata; restore language/title from the original
            $codecs += "-metadata:s:v:$outIdx"; $codecs += "language=$($s.Lang)"
            if ($s.Title) {
                # PS 5.1 mangles embedded double quotes in native arguments
                $codecs += "-metadata:s:v:$outIdx"; $codecs += "title=$($s.Title -replace '"', "'")"
            }
            continue
        }

        $maps += "-map"; $maps += "$($src):$($s.Index)"
        if ($s.Action -eq "modify" -and $s.NewCodec -and $s.NewCodec -ne "copy") {
            switch ($s.Type) {
                "video" { $codecs += Get-VideoCodecArgs $s $outIdx }
                "audio" {
                    $codecs += "-c:a:$outIdx"; $codecs += $s.NewCodec
                    if ($s.NewBitrate) { $codecs += "-b:a:$outIdx"; $codecs += "$($s.NewBitrate)k" }
                }
                "subtitle" { $codecs += "-c:s:$outIdx"; $codecs += $s.NewCodec }
                default    { $codecs += "-c:$($tc):$outIdx"; $codecs += "copy" }
            }
        }
        else {
            $codecs += "-c:$($tc):$outIdx"; $codecs += "copy"
        }
    }
    return @($maps + $codecs)
}

function Get-SinglePassArgs([string]$outFile) {
    $encCodecs = @($streams | Where-Object { $_.Action -ne "delete" -and (Test-EncodesVideo $_) } | ForEach-Object { $_.NewCodec })
    $a = @("-hide_banner", "-y") + @(Get-InputThreadArgs) + @("-i", "$inputFile")
    $a += @(Get-StreamArgs)
    $a += @(Get-EncoderThreadArgs $encCodecs)
    $a += @("-max_muxing_queue_size", "4096", $outFile)
    return $a
}

# One video-only segment. Last segment has no -t so it always runs to the real end.
function Get-SegmentArgs($state, $seg, [string]$outPath) {
    $isLast = ([int]$seg.index -eq (@($state.segments).Count - 1))
    $a = @("-hide_banner", "-y") + @(Get-InputThreadArgs)
    if ([double]$seg.start -gt 0) { $a += "-ss"; $a += (Format-Num $seg.start) }
    $a += "-i"; $a += [string]$state.input
    if (-not $isLast) { $a += "-t"; $a += (Format-Num $seg.duration) }
    $a += "-map"; $a += "0:$($state.videoStreamIndex)"
    $a += "-map_metadata"; $a += "-1"
    $a += "-map_chapters"; $a += "-1"
    $a += @($state.videoArgs)
    # Thread limit read from CURRENT config, so it can be changed between resumes
    $a += @(Get-EncoderThreadArgs @([string]$state.videoCodec))
    $a += $outPath
    return $a
}

# Final pass: joined video (input 0) + audio/subs/attachments/chapters/metadata from original (input 1)
function Get-MuxArgs($state, [string]$concatFile) {
    $a = @("-hide_banner", "-y", "-f", "concat", "-safe", "0", "-i", $concatFile, "-i", [string]$state.input)
    $a += @($state.muxArgs)
    $a += @("-map_metadata", "1", "-map_chapters", "1", "-max_muxing_queue_size", "4096", [string]$state.output)
    return $a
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

# ============================================================================
# Segmented encoding with resume
# ============================================================================

function Get-FreeBytes([string]$path) {
    try {
        $root = [IO.Path]::GetPathRoot($path)
        if (-not $root -or $root.StartsWith("\\")) { return -1 }
        return (New-Object IO.DriveInfo $root).AvailableFreeSpace
    }
    catch { return -1 }
}

function Get-MediaDuration([string]$file) {
    $out = & ffprobe -v error -show_entries format=duration -of "default=noprint_wrappers=1:nokey=1" $file
    if ($LASTEXITCODE -ne 0) { return -1 }
    $d = 0.0
    if ([double]::TryParse(("$out").Trim(), [Globalization.NumberStyles]::Float, $inv, [ref]$d)) { return $d }
    return -1
}

# Write job.json via temp file + replace, so a kill mid-write can't corrupt it
function Save-JobState($state, [string]$stateFile) {
    $json = $state | ConvertTo-Json -Depth 6
    $tmp = "$stateFile.tmp"
    [IO.File]::WriteAllText($tmp, $json)
    # [NullString]::Value: PowerShell would turn $null into "" (invalid backup path)
    if ([IO.File]::Exists($stateFile)) { [IO.File]::Replace($tmp, $stateFile, [NullString]::Value) }
    else { [IO.File]::Move($tmp, $stateFile) }
}

function New-SegmentJob($vid, [string]$outFile) {
    $segSeconds = [double]($defaults.segment_minutes * 60)
    $num = [int][math]::Ceiling($duration / $segSeconds)
    # Fold a tiny tail (< 30 s) into the previous segment
    $remainder = $duration - ($num - 1) * $segSeconds
    if ($num -gt 1 -and $remainder -lt 30) { $num-- }

    $segs = @()
    for ($i = 0; $i -lt $num; $i++) {
        $segs += [PSCustomObject]@{
            index    = $i
            start    = [double]($i * $segSeconds)
            duration = $segSeconds
            file     = ("seg_{0:D4}.mkv" -f $i)
            done     = $false
        }
    }
    return [PSCustomObject]@{
        version          = 2
        input            = "$inputFile"
        output           = $outFile
        duration         = $duration
        videoStreamIndex = [int]$vid.Index
        videoCodec       = $vid.NewCodec
        videoArgs        = @(Get-VideoCodecArgs $vid 0)
        muxArgs          = @(Get-StreamArgs -segVideoIndex $vid.Index -src 1)
        segments         = $segs
    }
}

function Start-SegmentJob($state, [string]$jobDir) {
    $stateFile = Join-Path $jobDir "job.json"
    $segs = @($state.segments)
    $total = $segs.Count
    $pending = @($segs | Where-Object { -not $_.done })

    Write-Host ""
    Write-Host "Segments: $total | $($total - $pending.Count) done, $($pending.Count) remaining" -ForegroundColor Cyan
    if ($defaults.threads -gt 0) { Write-Host "Threads:  $($defaults.threads) (from current config)" -ForegroundColor Cyan }
    Write-Host "Ctrl+C to stop - run the script again on the same file to resume" -ForegroundColor DarkGray
    Write-Host ""

    foreach ($seg in $pending) {
        $isLast = ([int]$seg.index -eq $total - 1)
        $final = Join-Path $jobDir $seg.file
        $tmp = Join-Path $jobDir ("tmp_" + $seg.file)
        $segNum = [int]$seg.index + 1
        $timeStr = [TimeSpan]::FromSeconds([double]$seg.start).ToString("hh\:mm\:ss")
        Write-Host "[$segNum/$total] Encoding video from $timeStr ..." -ForegroundColor Yellow

        $a = Get-SegmentArgs $state $seg $tmp
        if ($testMode) {
            Write-Host "  TEST: $(Format-Cmd $a)" -ForegroundColor Magenta
        }
        else {
            foreach ($p in @($tmp, $final)) { if ([IO.File]::Exists($p)) { [IO.File]::Delete($p) } }
            $sw = [Diagnostics.Stopwatch]::StartNew()
            & ffmpeg @a
            $code = $LASTEXITCODE
            $sw.Stop()
            if ($code -ne 0) {
                Write-Host "  ffmpeg stopped/failed on segment $segNum (exit $code). Progress is saved." -ForegroundColor Red
                Write-Host "  Run the script again on the same file to resume." -ForegroundColor Yellow
                return $false
            }

            # Never trust exit code alone: pressing q in ffmpeg exits 0 with a truncated file
            $expected = if ($isLast) { $state.duration - [double]$seg.start } else { [double]$seg.duration }
            $tolerance = if ($isLast) { [math]::Max(5.0, $expected * 0.02) } else { 1.0 }
            $actual = Get-MediaDuration $tmp
            if ($actual -lt 0 -or [math]::Abs($actual - $expected) -gt $tolerance) {
                Write-Host ("  Segment {0} has wrong length: {1:N1}s, expected {2:N1}s. Not marked done." -f $segNum, $actual, $expected) -ForegroundColor Red
                Write-Host "  Run the script again to redo it." -ForegroundColor Yellow
                return $false
            }
            [IO.File]::Move($tmp, $final)
            Write-Host ("[{0}/{1}] Done in {2}" -f $segNum, $total, $sw.Elapsed.ToString("hh\:mm\:ss")) -ForegroundColor Green
        }

        $seg.done = $true
        if (-not $testMode) { Save-JobState $state $stateFile }
    }

    # --- Join video segments + add audio/subs/chapters from the original in one pass ---
    $concatFile = Join-Path $jobDir "concat.txt"
    # Plain ASCII segment names, relative to concat.txt -> no quoting issues
    $lines = @("ffconcat version 1.0") + @($segs | ForEach-Object { "file '$($_.file)'" })
    $m = Get-MuxArgs $state $concatFile

    Write-Host ""
    Write-Host "Final pass: joining video + adding audio, subtitles, chapters ..." -ForegroundColor Cyan
    if ($testMode) {
        Write-Host "  TEST: concat.txt:" -ForegroundColor Magenta
        $lines | ForEach-Object { Write-Host "    $_" -ForegroundColor Magenta }
        Write-Host "  TEST: $(Format-Cmd $m)" -ForegroundColor Magenta
        Write-Host ""
        Write-Host "TEST MODE - encoding complete (simulated)" -ForegroundColor Magenta
        return $true
    }

    [IO.File]::WriteAllLines($concatFile, [string[]]$lines)   # UTF-8 without BOM
    & ffmpeg @m
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Final pass failed (exit $LASTEXITCODE). Segments are kept in: $jobDir" -ForegroundColor Red
        Write-Host "Run the script again to retry only the final pass." -ForegroundColor Yellow
        return $false
    }

    $outSize = ([IO.FileInfo][string]$state.output).Length
    Write-Host ""
    Write-Host "Done! $($state.output)" -ForegroundColor Green
    Write-Host ("  Size: {0:N2} GB ({1:N2} GB original)" -f ($outSize / $oneGB), ($totalSize / $oneGB)) -ForegroundColor Cyan
    [IO.Directory]::Delete($jobDir, $true)
    Write-Host "  Job folder removed." -ForegroundColor DarkGray
    return $true
}

# --- Job folder lives next to the INPUT file (same place for create and resume) ---
$inputBaseName = [IO.Path]::GetFileNameWithoutExtension($inputFile)
$jobDir = if ($testMode) { Join-Path $scriptDir "test_mkvjob" } else { Join-Path (Split-Path $inputFile -Parent) "${inputBaseName}_mkvjob" }
$stateFile = Join-Path $jobDir "job.json"

# --- Check for resumable job ---
if ((-not $testMode) -and [IO.File]::Exists($stateFile)) {
    $saved = $null
    try { $saved = [IO.File]::ReadAllText($stateFile) | ConvertFrom-Json } catch { $saved = $null }
    $valid = $saved -and ($saved.version -eq 2) -and ($saved.input -eq "$inputFile") -and
             ([math]::Abs([double]$saved.duration - $duration) -lt 1)

    if (-not $valid) {
        Write-Host "Found an unusable job folder (older script version, corrupted, or a different file):" -ForegroundColor Yellow
        Write-Host "  $jobDir" -ForegroundColor Yellow
        $del = Read-Host "Delete it? [y/N]"
        if ($del -eq "y") { [IO.Directory]::Delete($jobDir, $true); Write-Host "Deleted." -ForegroundColor Green }
        Write-Host ""
    }
    else {
        $doneSegs = @($saved.segments | Where-Object { $_.done }).Count
        $totalSegs = @($saved.segments).Count
        $pct = [math]::Round($doneSegs / $totalSegs * 100)
        Write-Host "Resume available: $doneSegs/$totalSegs segments done ($pct%)" -ForegroundColor Yellow
        Write-Host "  Output: $($saved.output)" -ForegroundColor Yellow
        $rc = Read-Host "Resume encoding? [Y/n]"
        if ($rc -ne "n") {
            $ok = Start-SegmentJob $saved $jobDir
            if ($ok -eq $true) { exit 0 } else { exit 1 }
        }
        $del = Read-Host "Delete the previous job ($doneSegs segments of work)? [y/N]"
        if ($del -eq "y") {
            [IO.Directory]::Delete($jobDir, $true)
            Write-Host "Previous job deleted." -ForegroundColor Green
        }
        else {
            Write-Host "Job kept. It will be offered again next run." -ForegroundColor DarkGray
        }
        Write-Host ""
    }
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
        $kept = @($streams | Where-Object { $_.Action -ne "delete" })
        if ($kept.Count -eq 0) {
            Write-Host "All streams are set to DELETE - nothing to write." -ForegroundColor Red
            continue
        }

        # --- Estimate size ---
        $estBytes = Get-EstimatedSize
        if ($estBytes -gt $oneGB) { $estStr = ("{0:N2} GB" -f ($estBytes / $oneGB)) }
        else { $estStr = ("{0:N0} MB" -f ($estBytes / $oneMB)) }
        Write-Host ""
        Write-Host "Estimated output size: ~$estStr (rough estimate)" -ForegroundColor Cyan

        # --- Output filename ---
        $defaultOut = "${inputBaseName}_edited.mkv"
        $outName = Read-Host "Output filename [default: $defaultOut]"
        if (-not $outName) { $outName = $defaultOut }
        if (-not [IO.Path]::IsPathRooted($outName)) {
            $outName = Join-Path (Split-Path $inputFile -Parent) $outName
        }
        if ($outName -eq "$inputFile") {
            Write-Host "Output must be different from the input file." -ForegroundColor Red
            continue
        }
        if ((-not $testMode) -and (Test-Path -LiteralPath $outName)) {
            $ow = Read-Host "File exists. Overwrite? [y/N]"
            if ($ow -ne "y") { Write-Host "Cancelled." -ForegroundColor Yellow; continue }
        }

        # --- Choose mode: segments only make sense when video is re-encoded ---
        $encVideo = @($kept | Where-Object { Test-EncodesVideo $_ })
        $segSeconds = [double]($defaults.segment_minutes * 60)
        $useSegments = ($defaults.segment_minutes -gt 0) -and ($encVideo.Count -eq 1) -and ($duration -gt $segSeconds)
        if ($defaults.segment_minutes -gt 0 -and $encVideo.Count -gt 1) {
            Write-Host "More than one video stream is re-encoded - using single pass (no resume)." -ForegroundColor Yellow
        }

        if ($useSegments -and (-not $testMode) -and [IO.Directory]::Exists($jobDir)) {
            $rep = Read-Host "An old job folder exists and will be replaced. Continue? [y/N]"
            if ($rep -ne "y") { Write-Host "Cancelled." -ForegroundColor Yellow; continue }
        }

        Write-Host ""
        $job = $null
        if ($useSegments) {
            $job = New-SegmentJob $encVideo[0] $outName
            $n = @($job.segments).Count
            Write-Host "Mode: $n video segments x $($defaults.segment_minutes) min (Ctrl+C safe, resumable)" -ForegroundColor Cyan
            Write-Host "      audio/subtitles/chapters are added from the original in one final pass" -ForegroundColor DarkGray
            Write-Host ""
            Write-Host "Segment command (1 of $n):" -ForegroundColor Cyan
            Write-Host "  $(Format-Cmd (Get-SegmentArgs $job $job.segments[0] (Join-Path $jobDir ('tmp_' + $job.segments[0].file))))" -ForegroundColor White
            Write-Host "Final pass command:" -ForegroundColor Cyan
            Write-Host "  $(Format-Cmd (Get-MuxArgs $job (Join-Path $jobDir 'concat.txt')))" -ForegroundColor White
        }
        else {
            Write-Host "Mode: single pass (no resume)" -ForegroundColor Cyan
            Write-Host "Command:" -ForegroundColor Cyan
            Write-Host "  $(Format-Cmd (Get-SinglePassArgs $outName))" -ForegroundColor White
        }
        Write-Host ""

        # --- Disk space check (segments + final file exist at the same time) ---
        if (-not $testMode) {
            $need = @{}
            $outRoot = [IO.Path]::GetPathRoot($outName)
            $need[$outRoot] = $estBytes
            if ($useSegments) {
                $jobRoot = [IO.Path]::GetPathRoot($jobDir)
                if ($need.ContainsKey($jobRoot)) { $need[$jobRoot] += $estBytes } else { $need[$jobRoot] = $estBytes }
            }
            $lowSpace = $false
            foreach ($root in @($need.Keys)) {
                $free = Get-FreeBytes $root
                if ($free -ge 0 -and $free -lt $need[$root]) {
                    Write-Host ("Low disk space on {0}: {1:N1} GB free, ~{2:N1} GB needed" -f $root, ($free / $oneGB), ($need[$root] / $oneGB)) -ForegroundColor Red
                    $lowSpace = $true
                }
            }
            if ($lowSpace) {
                $cont = Read-Host "Continue anyway? [y/N]"
                if ($cont -ne "y") { Write-Host "Cancelled." -ForegroundColor Yellow; continue }
            }
        }

        $confirm = Read-Host "Execute? [Y/n]"
        if ($confirm -eq "n") { Write-Host "Cancelled." -ForegroundColor Yellow; continue }

        # Save the single-pass equivalent to last.ffmpeg.ps1 (paste-safe for PowerShell)
        $lastFile = Join-Path $scriptDir "last.ffmpeg.ps1"
        $lastContent = "# Generated by mkv-editor $(Get-Date -Format 'yyyy-MM-dd HH:mm') (single-pass equivalent)`r`n$(Format-Cmd (Get-SinglePassArgs $outName))`r`n"
        [IO.File]::WriteAllText($lastFile, $lastContent)
        Write-Host "Saved to: $lastFile" -ForegroundColor DarkGray

        if ($useSegments) {
            if (-not $testMode) {
                if ([IO.Directory]::Exists($jobDir)) { [IO.Directory]::Delete($jobDir, $true) }
                [void][IO.Directory]::CreateDirectory($jobDir)
                Save-JobState $job $stateFile
            }
            $ok = Start-SegmentJob $job $jobDir
            if ($ok -eq $true) { exit 0 } else { exit 1 }
        }

        # --- Single pass ---
        if ($testMode) {
            Write-Host ""
            Write-Host "TEST MODE - ffmpeg would run here. Skipping." -ForegroundColor Magenta
            Write-Host ""
            break
        }
        Write-Host ""
        Write-Host "Running ffmpeg..." -ForegroundColor Green
        Write-Host ""
        $a = Get-SinglePassArgs $outName
        & ffmpeg @a
        if ($LASTEXITCODE -eq 0) {
            $outSize = ([IO.FileInfo]$outName).Length
            Write-Host ""
            Write-Host "Done! Output: $outName" -ForegroundColor Green
            Write-Host ("  Size: {0:N2} GB ({1:N2} GB original)" -f ($outSize / $oneGB), ($totalSize / $oneGB)) -ForegroundColor Cyan
            exit 0
        }
        Write-Host ""
        Write-Host "ffmpeg failed with exit code $LASTEXITCODE" -ForegroundColor Red
        exit 1
    }
    elseif ($cmd -match "^\d+$") {
        Edit-Stream ([int]$cmd)
        Show-Streams
    }
    else {
        Write-Host "Unknown command: type s/d/r/go/q or stream number" -ForegroundColor Yellow
    }
}
