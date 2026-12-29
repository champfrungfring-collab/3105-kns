# Run on Windows: policy + device-session replay for iPhone14,5 / 27.3.1
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

Write-Host "==> PC device session sim (Python)" -ForegroundColor Cyan
python "$PSScriptRoot\pc_device_session_sim.py" @args
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

if (Get-Command gh -ErrorAction SilentlyContinue) {
    Write-Host ""
    Write-Host "==> Trigger GitHub Simulator smoke (macOS runner)" -ForegroundColor Cyan
    gh workflow run simulator-smoke.yml -R champfrungfring-collab/3105-kns
    Start-Sleep -Seconds 2
    gh run list -R champfrungfring-collab/3105-kns -L 1
} else {
    Write-Host "gh CLI not found — skip remote simulator; push to main triggers build.yml smoke automatically."
}