# Full OS matrix: 26.6.2, 27.0.1, 27.3.1 — policy + offsets + session models + optional CI
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

Write-Host "==> OS matrix (Python, quiet)" -ForegroundColor Cyan
python "$PSScriptRoot\pc_device_session_sim.py" --matrix --quiet
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

if (Get-Command gh -ErrorAction SilentlyContinue) {
    Write-Host ""
    Write-Host "==> GitHub: Simulator smoke + Build IPA" -ForegroundColor Cyan
    gh workflow run simulator-smoke.yml -R champfrungfring-collab/3105-kns
    gh workflow run build.yml -R champfrungfring-collab/3105-kns 2>$null
    if ($LASTEXITCODE -ne 0) {
        gh workflow list -R champfrungfring-collab/3105-kns
    }
    Start-Sleep -Seconds 3
    gh run list -R champfrungfring-collab/3105-kns -L 4
} else {
    Write-Host "gh not available — local matrix only."
}