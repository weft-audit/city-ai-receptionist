param(
    [Parameter(Mandatory = $true)]
    [string]$FilePath,
    [Parameter(Mandatory = $true)]
    [string]$CertificateThumbprint,
    [string]$TimestampUrl = "http://timestamp.digicert.com"
)

$ErrorActionPreference = "Stop"
$target = (Resolve-Path -LiteralPath $FilePath).Path
$thumbprint = ($CertificateThumbprint -replace "\s", "").ToUpperInvariant()
$certificate = Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert |
    Where-Object { $_.Thumbprint -eq $thumbprint } |
    Select-Object -First 1

if ($null -eq $certificate) {
    throw "CODE_SIGNING_CERTIFICATE_NOT_FOUND: $thumbprint"
}
if (!$certificate.HasPrivateKey) {
    throw "CODE_SIGNING_PRIVATE_KEY_NOT_AVAILABLE: $thumbprint"
}
if ($certificate.NotAfter -le (Get-Date)) {
    throw "CODE_SIGNING_CERTIFICATE_EXPIRED: $thumbprint"
}

$signtoolCandidates = Get-ChildItem `
    "C:\Program Files (x86)\Windows Kits\10\bin" `
    -Recurse `
    -Filter signtool.exe |
    Where-Object { $_.FullName -match "\\x64\\signtool\.exe$" } |
    Sort-Object FullName -Descending
$signtool = $signtoolCandidates | Select-Object -First 1
if ($null -eq $signtool) {
    throw "SIGNTOOL_NOT_FOUND"
}

& $signtool.FullName sign `
    /sha1 $thumbprint `
    /fd SHA256 `
    /tr $TimestampUrl `
    /td SHA256 `
    $target
if ($LASTEXITCODE -ne 0) {
    throw "SIGNTOOL_SIGN_FAILED: $LASTEXITCODE"
}

& $signtool.FullName verify /pa /v $target
if ($LASTEXITCODE -ne 0) {
    throw "SIGNTOOL_VERIFY_FAILED: $LASTEXITCODE"
}

$signature = Get-AuthenticodeSignature -LiteralPath $target
Write-Output "SIGNATURE_STATUS=$($signature.Status)"
Write-Output "SIGNER_SUBJECT=$($signature.SignerCertificate.Subject)"
Write-Output "FILE_SHA256=$((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash)"
