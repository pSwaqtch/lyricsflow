# Tray control for the Snapclient scheduled task on the ROG.
#
# Drives the existing "Snapclient" task rather than owning snapclient.exe
# itself, so autostart-at-logon and restart-on-failure keep working.
#
# Launched by snapclient-tray.vbs (which hides the console window).

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$TaskName = 'Snapclient'
$Snapweb  = 'http://z-mac.local:1780'
$LogFile  = 'C:\snapcast\client.log'

function Get-TaskExists {
    & schtasks /Query /TN $TaskName /FO LIST 2>&1 | Out-Null
    return ($LASTEXITCODE -eq 0)
}

# The task runs snapclient-hidden.vbs, and wscript exits as soon as it has
# spawned the client -- so the task reports Ready while snapclient is still
# playing. Track the process itself instead.
function Get-TaskRunning {
    if (-not (Get-TaskExists)) { return $null }
    return [bool](Get-Process snapclient -ErrorAction SilentlyContinue)
}

# For the same reason schtasks /End cannot stop it: the process it owned is
# already gone. Kill the client directly.
function Stop-Client {
    & schtasks /End /TN $TaskName 2>&1 | Out-Null
    Get-Process snapclient -ErrorAction SilentlyContinue |
        Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
}

function Start-Client {
    & schtasks /Run /TN $TaskName 2>&1 | Out-Null
    Start-Sleep -Milliseconds 1200
}

function Restart-Client {
    Stop-Client
    Start-Client
    Sync-State
}

# Two 16x16 icons drawn in code, so there is no .ico file to ship.
function New-DotIcon([System.Drawing.Color]$Color) {
    $bmp = New-Object System.Drawing.Bitmap 16, 16
    $g   = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.Clear([System.Drawing.Color]::Transparent)
    $brush = New-Object System.Drawing.SolidBrush $Color
    $g.FillEllipse($brush, 2, 2, 12, 12)
    $brush.Dispose(); $g.Dispose()
    $icon = [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
    return $icon
}

# Menu glyphs, drawn in code for the same reason as the tray icons: nothing
# to ship alongside the script. 16x16 to match the menu's image column.
function New-Glyph([scriptblock]$Draw, [System.Drawing.Color]$Color) {
    $bmp = New-Object System.Drawing.Bitmap 16, 16
    $g   = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.Clear([System.Drawing.Color]::Transparent)
    $pen   = New-Object System.Drawing.Pen  $Color, 1.8
    $brush = New-Object System.Drawing.SolidBrush $Color
    & $Draw $g $pen $brush
    $pen.Dispose(); $brush.Dispose(); $g.Dispose()
    return $bmp
}

$ColMain = [System.Drawing.Color]::FromArgb(60, 60, 60)
$ColGo   = [System.Drawing.Color]::FromArgb(46, 140, 87)
$ColStop = [System.Drawing.Color]::FromArgb(178, 58, 48)

# Restart: circular arrow.
$GlyphRestart = New-Glyph {
    param($g, $pen, $brush)
    $pen.EndCap = 'Round'
    $g.DrawArc($pen, 3, 3, 10, 10, 40, 280)
    $g.FillPolygon($brush, @(
        (New-Object System.Drawing.PointF 12.6, 1.5),
        (New-Object System.Drawing.PointF 14.5, 6.0),
        (New-Object System.Drawing.PointF  9.8, 5.2)))
} $ColMain

# Start: play triangle.
$GlyphStart = New-Glyph {
    param($g, $pen, $brush)
    $g.FillPolygon($brush, @(
        (New-Object System.Drawing.PointF 4.5, 3.0),
        (New-Object System.Drawing.PointF 13.0, 8.0),
        (New-Object System.Drawing.PointF 4.5, 13.0)))
} $ColGo

# Stop: filled square.
$GlyphStop = New-Glyph {
    param($g, $pen, $brush)
    $g.FillRectangle($brush, 4, 4, 8, 8)
} $ColStop

# Logs: a document with lines.
$GlyphLog = New-Glyph {
    param($g, $pen, $brush)
    $pen.Width = 1.3
    $g.DrawRectangle($pen, 4, 2, 8, 12)
    $g.DrawLine($pen, 6, 5, 10, 5)
    $g.DrawLine($pen, 6, 8, 10, 8)
    $g.DrawLine($pen, 6, 11, 9, 11)
} $ColMain

# Follow logs: document with a play marker.
$GlyphLogLive = New-Glyph {
    param($g, $pen, $brush)
    $pen.Width = 1.3
    $g.DrawRectangle($pen, 2, 2, 8, 12)
    $g.DrawLine($pen, 4, 5, 8, 5)
    $g.DrawLine($pen, 4, 8, 8, 8)
    $g.FillPolygon($brush, @(
        (New-Object System.Drawing.PointF 10.0, 8.5),
        (New-Object System.Drawing.PointF 15.0, 11.5),
        (New-Object System.Drawing.PointF 10.0, 14.5)))
} $ColMain

# Snapweb: a globe.
$GlyphWeb = New-Glyph {
    param($g, $pen, $brush)
    $pen.Width = 1.3
    $g.DrawEllipse($pen, 2, 2, 12, 12)
    $g.DrawEllipse($pen, 5.5, 2, 5, 12)
    $g.DrawLine($pen, 2, 8, 14, 8)
} $ColMain

# Exit: an X.
$GlyphExit = New-Glyph {
    param($g, $pen, $brush)
    $pen.EndCap = 'Round'
    $g.DrawLine($pen, 4, 4, 12, 12)
    $g.DrawLine($pen, 12, 4, 4, 12)
} $ColMain

$IconOn  = New-DotIcon ([System.Drawing.Color]::FromArgb(46, 204, 113))
$IconOff = New-DotIcon ([System.Drawing.Color]::FromArgb(231, 76, 60))

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = $IconOff
$tray.Text = 'Snapclient'
$tray.Visible = $true

function Notify([string]$Msg) {
    $tray.BalloonTipTitle = 'Snapclient'
    $tray.BalloonTipText  = $Msg
    $tray.ShowBalloonTip(2000)
}

function Sync-State {
    $running = Get-TaskRunning
    if ($null -eq $running) {
        $tray.Icon = $IconOff
        $tray.Text = 'Snapclient: task not found'
        return
    }
    if ($running) {
        $tray.Icon = $IconOn
        $tray.Text = 'Snapclient: running'
    } else {
        $tray.Icon = $IconOff
        $tray.Text = 'Snapclient: stopped'
    }
}

$menu = New-Object System.Windows.Forms.ContextMenuStrip

$miStatus = $menu.Items.Add('Checking...')
$miStatus.Enabled = $false
$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

$miRestart = $menu.Items.Add('Restart')
$miRestart.Image = $GlyphRestart
$miRestart.Add_Click({
    Restart-Client
    Notify 'Restarted.'
})

$miStart = $menu.Items.Add('Start')
$miStart.Image = $GlyphStart
$miStart.Add_Click({
    Start-Client
    Sync-State
    Notify 'Started.'
})

$miStop = $menu.Items.Add('Stop')
$miStop.Image = $GlyphStop
$miStop.Add_Click({
    Stop-Client
    Sync-State
    Notify 'Stopped.'
})

$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

# Logs are opt-in: the client runs hidden, and this is how you look at it.
$miLog = $menu.Items.Add('View logs')
$miLog.Image = $GlyphLog
$miLog.Add_Click({
    if (Test-Path $LogFile) {
        Start-Process notepad.exe $LogFile
    } else {
        Notify 'No log file yet.'
    }
})

$miLogLive = $menu.Items.Add('Follow logs (live)')
$miLogLive.Image = $GlyphLogLive
$miLogLive.Add_Click({
    if (Test-Path $LogFile) {
        Start-Process powershell.exe @(
            '-NoExit', '-NoProfile', '-Command',
            "Get-Content -Path '$LogFile' -Tail 50 -Wait")
    } else {
        Notify 'No log file yet.'
    }
})

$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

$miWeb = $menu.Items.Add('Open Snapweb')
$miWeb.Image = $GlyphWeb
$miWeb.Add_Click({ Start-Process $Snapweb })

$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

$miExit = $menu.Items.Add('Exit tray')
$miExit.Image = $GlyphExit
$miExit.Add_Click({
    $tray.Visible = $false
    [System.Windows.Forms.Application]::Exit()
})

# Refresh the status line each time the menu opens, so it is never stale.
$menu.Add_Opening({
    $running = Get-TaskRunning
    if ($null -eq $running)      { $miStatus.Text = 'Task not found' }
    elseif ($running)            { $miStatus.Text = 'Running' }
    else                         { $miStatus.Text = 'Stopped' }
    Sync-State
})

$tray.ContextMenuStrip = $menu

# Double-click restarts -- the thing this exists for.
$tray.Add_MouseDoubleClick({
    if ($_.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        Restart-Client
        Notify 'Restarted.'
    }
})

# Poll so the icon colour follows the task dying on its own.
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 10000
$timer.Add_Tick({ Sync-State })
$timer.Start()

Sync-State
[System.Windows.Forms.Application]::Run()
