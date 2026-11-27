param(
    [Parameter(Mandatory = $true)]
    [string]$PackageRoot,
    [Parameter(Mandatory = $true)]
    [string]$VerificationOutput
)

$ErrorActionPreference = "Stop"
$root = (Resolve-Path -LiteralPath $PackageRoot).Path
$exe = Join-Path $root "SAIG-City-Agent.exe"
$verify = Join-Path $PSScriptRoot "verify_windows_release.py"

if (!(Test-Path -LiteralPath $exe)) {
    throw "Launcher not found: $exe"
}

Start-Process `
    -FilePath $exe `
    -WorkingDirectory $root `
    -WindowStyle Hidden | Out-Null

try {
    $health = $null
    for ($attempt = 0; $attempt -lt 60; $attempt += 1) {
        Start-Sleep -Seconds 1
        try {
            $health = Invoke-RestMethod `
                -Uri "http://127.0.0.1:8766/health" `
                -TimeoutSec 2
            break
        }
        catch {
        }
    }
    if ($null -eq $health) {
        throw "HEALTH_TIMEOUT"
    }

    Write-Output "HEALTH_STATUS=$($health.status)"
    Write-Output "PRODUCT_VERSION=$($health.product_version)"
    Write-Output "NARRATOR=$($health.narrator)"

    $verificationDirectory = Split-Path -Parent $VerificationOutput
    if (![string]::IsNullOrWhiteSpace($verificationDirectory)) {
        New-Item `
            -ItemType Directory `
            -Force `
            -Path $verificationDirectory | Out-Null
    }
    python $verify --output $VerificationOutput
}
finally {
    Start-Process `
        -FilePath $exe `
        -ArgumentList "--stop" `
        -WorkingDirectory $root `
        -WindowStyle Hidden `
        -Wait | Out-Null
    Start-Sleep -Seconds 2

    $listener = Get-NetTCPConnection `
        -LocalPort 8766 `
        -State Listen `
        -ErrorAction SilentlyContinue
    if ($listener) {
        Write-Output "PORT_8766_STILL_LISTENING"
        $listener |
            Select-Object LocalAddress, LocalPort, OwningProcess |
            Format-Table -AutoSize
    }
    else {
        Write-Output "PORT_8766_RELEASED"
    }
}
