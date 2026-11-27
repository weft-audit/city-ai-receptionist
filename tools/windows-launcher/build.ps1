param(
    [string]$OutputPath = ""
)

$ErrorActionPreference = "Stop"
$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Resolve-Path (Join-Path $scriptRoot "..\..")
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$source = Join-Path $scriptRoot "Launcher.cs"
$iconSource = Join-Path $repoRoot "mobile\AppScope\resources\base\media\foreground.png"
$iconPath = Join-Path $scriptRoot "saig-launcher.ico"

if (!(Test-Path -LiteralPath $csc)) {
    throw "Framework C# compiler not found: $csc"
}
if (!(Test-Path -LiteralPath $iconSource)) {
    throw "Launcher icon source not found: $iconSource"
}
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $OutputPath = Join-Path $scriptRoot "SAIG-City-Agent.exe"
}
if (![System.IO.Path]::IsPathRooted($OutputPath)) {
    $OutputPath = Join-Path $repoRoot $OutputPath
}

Add-Type -AssemblyName System.Drawing
$bitmap = [System.Drawing.Bitmap]::FromFile($iconSource)
try {
    $iconBitmap = New-Object System.Drawing.Bitmap 64, 64
    $graphics = [System.Drawing.Graphics]::FromImage($iconBitmap)
    try {
        $graphics.Clear([System.Drawing.Color]::Transparent)
        $graphics.InterpolationMode =
            [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.DrawImage($bitmap, 0, 0, 64, 64)
    }
    finally {
        $graphics.Dispose()
    }
    $icon = [System.Drawing.Icon]::FromHandle($iconBitmap.GetHicon())
    try {
        $stream = [System.IO.File]::Open(
            $iconPath,
            [System.IO.FileMode]::Create
        )
        try {
            $icon.Save($stream)
        }
        finally {
            $stream.Dispose()
        }
    }
    finally {
        $icon.Dispose()
        $iconBitmap.Dispose()
    }
}
finally {
    $bitmap.Dispose()
}

$outputDirectory = Split-Path -Parent $OutputPath
if (!(Test-Path -LiteralPath $outputDirectory)) {
    New-Item -ItemType Directory -Path $outputDirectory | Out-Null
}

& $csc `
    /nologo `
    /target:winexe `
    /platform:anycpu `
    /optimize+ `
    "/win32icon:$iconPath" `
    "/out:$OutputPath" `
    /reference:System.dll `
    /reference:System.Core.dll `
    /reference:System.Drawing.dll `
    /reference:System.Windows.Forms.dll `
    $source

if ($LASTEXITCODE -ne 0) {
    throw "Launcher compilation failed with exit code $LASTEXITCODE"
}

$item = Get-Item -LiteralPath $OutputPath
$hash = (Get-FileHash -LiteralPath $OutputPath -Algorithm SHA256).Hash
Write-Output "LAUNCHER_OK length=$($item.Length) sha256=$hash"
