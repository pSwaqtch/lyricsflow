# Live synced lyrics for whatever Spotify is playing.
# Track + position come from Windows media controls (SMTC); lyrics from lrclib.net.
# Usage: powershell -ExecutionPolicy Bypass -File .\lyricsflow-terminal.ps1   (Ctrl+C to quit)

param(
    [int]$ContextLines = 3,   # lines shown before/after the current one
    [int]$OffsetMs = 0        # nudge if lyrics feel early (+) or late (-)
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# --- WinRT async plumbing for Windows PowerShell 5.1 ---
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTaskGeneric = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1

function Await($op, [type]$resultType) {
    $task = $asTaskGeneric.MakeGenericMethod($resultType).Invoke($null, @($op))
    $task.Wait(-1) | Out-Null
    $task.Result
}

$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
$mgrType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]
$propsType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties]
$manager = Await ($mgrType::RequestAsync()) $mgrType

function Get-SpotifyState {
    $session = $manager.GetSessions() | Where-Object { $_.SourceAppUserModelId -like '*Spotify*' } | Select-Object -First 1
    if (-not $session) { return $null }
    $props = Await ($session.TryGetMediaPropertiesAsync()) $propsType
    $tl = $session.GetTimelineProperties()
    $playing = $session.GetPlaybackInfo().PlaybackStatus -eq 'Playing'
    # SMTC reports position as of LastUpdatedTime; extrapolate while playing.
    $pos = $tl.Position
    if ($playing) { $pos += [DateTimeOffset]::Now - $tl.LastUpdatedTime }
    [pscustomobject]@{
        Title    = $props.Title
        Artist   = $props.Artist
        Album    = $props.AlbumTitle
        Duration = [int]$tl.EndTime.TotalSeconds
        Position = $pos.TotalMilliseconds + $OffsetMs
        Playing  = $playing
    }
}

function Invoke-Lrclib([string]$url) {
    try {
        $resp = Invoke-WebRequest -Uri $url -UseBasicParsing -Headers @{ 'User-Agent' = 'lyricsflow-terminal (https://github.com/pSwaqtch/lyricsflow)' }
        $bytes = $resp.RawContentStream.ToArray()
        [System.Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
    } catch { $null }
}

function Get-SyncedLyrics($state) {
    $q = { param($s) [uri]::EscapeDataString($s) }
    $url = "https://lrclib.net/api/get?track_name=$(& $q $state.Title)&artist_name=$(& $q $state.Artist)"
    if ($state.Album) { $url += "&album_name=$(& $q $state.Album)" }
    if ($state.Duration -gt 0) { $url += "&duration=$($state.Duration)" }
    $hit = Invoke-Lrclib $url
    if (-not ($hit -and $hit.syncedLyrics)) {
        $results = Invoke-Lrclib "https://lrclib.net/api/search?track_name=$(& $q $state.Title)&artist_name=$(& $q $state.Artist)"
        $hit = @($results) | Where-Object { $_.syncedLyrics } | Select-Object -First 1
    }
    if (-not $hit) { return @() }

    foreach ($line in ($hit.syncedLyrics -split "`n")) {
        if ($line -match '^\[(\d+):(\d+(?:\.\d+)?)\]\s?(.*)$') {
            [pscustomobject]@{
                Ms   = ([int]$Matches[1] * 60 + [double]$Matches[2]) * 1000
                Text = $Matches[3].TrimEnd()
            }
        }
    }
}

function Show-Frame($state, $lines, [int]$idx) {
    $width = [Math]::Max(20, [Console]::WindowWidth - 1)
    $out = New-Object System.Collections.Generic.List[object]
    $out.Add(@("$($state.Title) - $($state.Artist)", 'Green'))
    $out.Add(@(("-" * [Math]::Min($width, 60)), 'DarkGray'))
    if ($lines.Count -eq 0) {
        $out.Add(@('(no synced lyrics found on lrclib.net for this track)', 'DarkYellow'))
    } else {
        for ($i = $idx - $ContextLines; $i -le $idx + $ContextLines; $i++) {
            if ($i -lt 0 -or $i -ge $lines.Count) { $out.Add(@('', 'Gray')); continue }
            $text = $lines[$i].Text; if (-not $text) { $text = [char]0x266A }
            if ($i -eq $idx) { $out.Add(@("> $text", 'White')) } else { $out.Add(@("  $text", 'DarkGray')) }
        }
    }
    if (-not $state.Playing) { $out.Add(@('[paused]', 'DarkYellow')) } else { $out.Add(@('', 'Gray')) }

    [Console]::SetCursorPosition(0, 0)
    foreach ($row in $out) {
        $s = [string]$row[0]
        if ($s.Length -gt $width) { $s = $s.Substring(0, $width) }
        Write-Host $s.PadRight($width) -ForegroundColor $row[1]
    }
}

# --- main loop ---
$currentKey = $null; $lines = @(); $lastIdx = -2
Clear-Host
[Console]::CursorVisible = $false
try {
    while ($true) {
        $state = Get-SpotifyState
        if (-not $state -or -not $state.Title) {
            [Console]::SetCursorPosition(0, 0)
            Write-Host 'Waiting for Spotify...'.PadRight(40) -ForegroundColor DarkGray
            Start-Sleep -Seconds 1; continue
        }
        $key = "$($state.Artist)|$($state.Title)"
        if ($key -ne $currentKey) {
            $currentKey = $key; $lastIdx = -2
            Clear-Host
            Write-Host "Fetching lyrics for $($state.Title) - $($state.Artist)..." -ForegroundColor DarkGray
            $lines = @(Get-SyncedLyrics $state)
            Clear-Host
        }
        $idx = -1
        for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].Ms -le $state.Position) { $idx = $i } else { break } }
        if ($idx -ne $lastIdx -or -not $state.Playing) { Show-Frame $state $lines $idx; $lastIdx = $idx }
        Start-Sleep -Milliseconds 200
    }
} finally {
    [Console]::CursorVisible = $true
}
