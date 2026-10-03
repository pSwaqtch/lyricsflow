# Runs the app with SPOTIFY_CLIENT_ID from ../.env.local.
# Only the client ID is passed in; the app uses PKCE and never needs the secret.
param([string]$Device = 'windows', [switch]$Release)

$envFile = Join-Path $PSScriptRoot '..\.env.local'
$id = (Get-Content $envFile | Where-Object { $_ -match '^\s*SPOTIFY_CLIENT_ID\s*=' }) -replace '^\s*SPOTIFY_CLIENT_ID\s*=\s*', ''
if (-not $id) { throw "SPOTIFY_CLIENT_ID not found in $envFile" }

Set-Location $PSScriptRoot
$flutterArgs = @('run', '-d', $Device, "--dart-define=SPOTIFY_CLIENT_ID=$($id.Trim())")
# Icon tree-shaking strips every Material icon from this app's release build
# (the panel buttons render blank), so ship the full icon font.
if ($Release) { $flutterArgs += @('--release', '--no-tree-shake-icons') }
flutter @flutterArgs
