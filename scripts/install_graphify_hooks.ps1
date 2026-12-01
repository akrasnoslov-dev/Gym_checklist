# Installs the local graphify git hooks for this checkout.
# .git/hooks is not versioned, so run this once per machine/clone.
#   pwsh -File scripts/install_graphify_hooks.ps1
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $repoRoot

if (-not (Get-Command graphify -ErrorAction SilentlyContinue)) {
    throw 'graphify is not on PATH. Install it first (uv tool install graphifyy).'
}

graphify hook install
if ($LASTEXITCODE -ne 0) { throw 'graphify hook install failed.' }

$hooksDir = (git rev-parse --git-path hooks).Trim()
Copy-Item -Force (Join-Path $repoRoot 'scripts/git-hooks/post-merge') (Join-Path $hooksDir 'post-merge')
Write-Host "Installed post-merge hook into $hooksDir"

graphify hook status
