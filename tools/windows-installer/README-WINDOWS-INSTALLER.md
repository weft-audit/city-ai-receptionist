# City AI Receptionist Windows Installer

## Build

```powershell
& tools/windows-installer/build.ps1 `
  -PayloadZip <clean-package.zip> `
  -Version 1.1.70-windows `
  -OutputDirectory <output-directory>
```

The installer is per-user and does not require administrator rights. It:

- extracts the embedded package to
  `%LOCALAPPDATA%\Programs\SAIG-City-Agent`;
- creates Desktop and Start Menu shortcuts;
- registers an HKCU uninstall entry;
- installs `SAIG-Uninstall.exe`;
- can run silently with `--silent`.

The uninstaller removes the install directory, shortcuts and HKCU registration,
including Host session and audit files stored inside that install directory.

## Signing

```powershell
& tools/windows-installer/sign.ps1 `
  -FilePath <exe> `
  -CertificateThumbprint <trusted-certificate-thumbprint>
```

The script accepts only a code-signing certificate in
`Cert:\CurrentUser\My`. It requires a private key and a currently valid
certificate, signs with SHA-256 and timestamps the result.

A self-signed certificate can support local experimentation, but it is not a
substitute for a publicly trusted code-signing certificate and does not remove
SmartScreen reputation warnings.
