param(
    [string]$CompletionMarker = ""
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$form = New-Object System.Windows.Forms.Form
$form.Text = "SAIG AMap Key"
$form.StartPosition = "CenterScreen"
$form.TopMost = $true
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
$form.MaximizeBox = $false
$form.MinimizeBox = $false
$form.ClientSize = New-Object System.Drawing.Size(560, 190)

$label = New-Object System.Windows.Forms.Label
$label.Text = "Paste the public AMap SDK key. It will not appear in chat or logs."
$label.AutoSize = $false
$label.Location = New-Object System.Drawing.Point(20, 18)
$label.Size = New-Object System.Drawing.Size(520, 38)
$form.Controls.Add($label)

$keyBox = New-Object System.Windows.Forms.TextBox
$keyBox.Location = New-Object System.Drawing.Point(20, 62)
$keyBox.Size = New-Object System.Drawing.Size(520, 30)
$keyBox.UseSystemPasswordChar = $true
$form.Controls.Add($keyBox)

$hint = New-Object System.Windows.Forms.Label
$hint.Text = "The value stays in memory, then is written only to a gitignored build config."
$hint.AutoSize = $false
$hint.Location = New-Object System.Drawing.Point(20, 98)
$hint.Size = New-Object System.Drawing.Size(520, 32)
$form.Controls.Add($hint)

$cancel = New-Object System.Windows.Forms.Button
$cancel.Text = "Cancel"
$cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
$cancel.Location = New-Object System.Drawing.Point(350, 140)
$cancel.Size = New-Object System.Drawing.Size(90, 34)
$form.Controls.Add($cancel)

$ok = New-Object System.Windows.Forms.Button
$ok.Text = "Inject"
$ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
$ok.Location = New-Object System.Drawing.Point(450, 140)
$ok.Size = New-Object System.Drawing.Size(90, 34)
$form.Controls.Add($ok)
$form.AcceptButton = $ok
$form.CancelButton = $cancel

$status = "CANCELLED"
try {
    $result = $form.ShowDialog()
    if ($result -eq [System.Windows.Forms.DialogResult]::OK) {
        $key = $keyBox.Text.Trim()
        if ($key.Length -lt 10) {
            [System.Windows.Forms.MessageBox]::Show(
                "The key is too short.",
                "SAIG AMap Key",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
            $status = "INVALID"
        }
        else {
            $env:SAIG_AMAP_PUBLIC_KEY = $key
            try {
                python (Join-Path $PSScriptRoot "prepare_amap_public_config.py") `
                    --require-key
                if ($LASTEXITCODE -ne 0) {
                    throw "prepare_amap_public_config.py failed"
                }
                $status = "INJECTED"
            }
            finally {
                Remove-Item Env:\SAIG_AMAP_PUBLIC_KEY -ErrorAction SilentlyContinue
                $key = ""
                $keyBox.Clear()
            }
        }
    }
}
finally {
    $form.Dispose()
    if (![string]::IsNullOrWhiteSpace($CompletionMarker)) {
        $parent = Split-Path -Parent $CompletionMarker
        if (![string]::IsNullOrWhiteSpace($parent)) {
            New-Item -ItemType Directory -Force -Path $parent | Out-Null
        }
        Set-Content `
            -LiteralPath $CompletionMarker `
            -Value "status=$status`ncompleted_at=$([DateTime]::UtcNow.ToString('o'))" `
            -Encoding utf8
    }
}
