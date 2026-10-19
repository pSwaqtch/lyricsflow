# Runs the app with SPOTIFY_CLIENT_ID from ../.env.local.
# Only the client ID is passed in; the app uses PKCE and never needs the secret.
param([string]$Device = 'windows', [switch]$Release)

$envFile = Join-Path $PSScriptRoot '..\.env.local'
$id = $env:SPOTIFY_CLIENT_ID
if (-not $id -and (Test-Path $envFile)) {
    $id = (Get-Content $envFile | Where-Object { $_ -match '^\s*SPOTIFY_CLIENT_ID\s*=' } | Select-Object -Last 1) -replace '^\s*SPOTIFY_CLIENT_ID\s*=\s*', ''
}

Set-Location $PSScriptRoot
$flutterArgs = @('run', '-d', $Device)
if ($id) { $flutterArgs += "--dart-define=SPOTIFY_CLIENT_ID=$($id.Trim())" }
# `flutter run` preserves icon fonts; --no-tree-shake-icons is build-only.
if ($Release) { $flutterArgs += '--release' }
flutter @flutterArgs
exit $LASTEXITCODE
