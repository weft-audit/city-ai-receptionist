param(
    [Parameter(Mandatory = $true)]
    [string]$PayloadZip,
    [string]$Version = "1.1.74-windows",
    [Parameter(Mandatory = $true)]
    [string]$OutputDirectory
)

$ErrorActionPreference = "Stop"
$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Resolve-Path (Join-Path $scriptRoot "..\..")
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$icon = Join-Path $repoRoot "tools\windows-launcher\saig-launcher.ico"
$payload = (Resolve-Path -LiteralPath $PayloadZip).Path
$output = [System.IO.Path]::GetFullPath($OutputDirectory)
$work = Join-Path $output ".build"
$numericVersion = ($Version -replace '[-+].*$', '')
if ($numericVersion -notmatch '^\d+\.\d+\.\d+$') {
    throw "Installer version must start with X.Y.Z: $Version"
}
$assemblyVersion = "$numericVersion.0"

if (!(Test-Path -LiteralPath $csc)) {
    throw "Framework C# compiler not found: $csc"
}
if (!(Test-Path -LiteralPath $payload)) {
    throw "Payload ZIP not found: $payload"
}
if (!(Test-Path -LiteralPath $icon)) {
    throw "Icon not found: $icon"
}

New-Item -ItemType Directory -Path $output -Force | Out-Null
New-Item -ItemType Directory -Path $work -Force | Out-Null
$versionInfo = Join-Path $work "BuildInfo.cs"
@"
[assembly: System.Reflection.AssemblyVersion("$assemblyVersion")]
[assembly: System.Reflection.AssemblyFileVersion("$assemblyVersion")]
namespace SaigSetup
{
    internal static class BuildInfo
    {
        public const string ProductVersion = "$Version";
    }
}
"@ | Set-Content -LiteralPath $versionInfo -Encoding ascii

$uninstaller = Join-Path $work "SAIG-Uninstall.exe"
& $csc `
    /nologo `
    /target:winexe `
    /platform:anycpu `
    /optimize+ `
    "/win32icon:$icon" `
    "/out:$uninstaller" `
    /reference:System.dll `
    /reference:System.Core.dll `
    /reference:System.Drawing.dll `
    /reference:System.Windows.Forms.dll `
    (Join-Path $scriptRoot "Uninstall.cs") `
    $versionInfo

if ($LASTEXITCODE -ne 0) {
    throw "Uninstaller compilation failed with exit code $LASTEXITCODE"
}

$setup = Join-Path $output ("SAIG-City-Agent-Setup-" + $Version + ".exe")
& $csc `
    /nologo `
    /target:winexe `
    /platform:anycpu `
    /optimize+ `
    "/win32icon:$icon" `
    "/out:$setup" `
    "/resource:$payload,Payload.zip" `
    "/resource:$uninstaller,Uninstaller.exe" `
    /reference:System.dll `
    /reference:System.Core.dll `
    /reference:System.Drawing.dll `
    /reference:System.IO.Compression.dll `
    /reference:System.IO.Compression.FileSystem.dll `
    /reference:System.Windows.Forms.dll `
    (Join-Path $scriptRoot "Setup.cs") `
    $versionInfo

if ($LASTEXITCODE -ne 0) {
    throw "Setup compilation failed with exit code $LASTEXITCODE"
}

$setupItem = Get-Item -LiteralPath $setup
$setupHash = (Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash
Write-Output "SETUP_OK length=$($setupItem.Length) sha256=$setupHash"
Write-Output "SETUP_PATH=$setup"
