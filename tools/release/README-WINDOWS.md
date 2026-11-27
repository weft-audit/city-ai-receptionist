# City AI Receptionist for Windows

This is an independently developed competition demonstration and does not imply
official certification, partnership or endorsement by SAIG, 数命 or SPU. The
Windows installer is not trusted-code-signed. Verify the SHA256 published with
the Release before running it. See `DISCLAIMER.md` for the complete boundaries.

Current product version: `1.1.74-windows`

Release files:

```text
SAIG-City-Agent-Setup-1.1.74-windows.exe
SAIG-City-Agent-Windows-1.1.74-windows.zip
```

Use `SHA256SUMS.txt` from the same Release for authoritative hashes.

## Start

Installer:

1. Open `SAIG-City-Agent-Setup-1.1.74-windows.exe`.
2. It installs for the current user under
   `%LOCALAPPDATA%\Programs\SAIG-City-Agent`.
3. Launch `SAIG-City-Agent` from the desktop or Start menu.
4. Remove it through Windows Apps or the uninstaller in the install directory.

Portable package:

1. Extract the entire directory.
2. Open `SAIG-City-Agent.exe`.
3. When the local service is ready, the browser opens
   `http://127.0.0.1:8766`.
4. The first run asks whether to create a desktop shortcut.
5. Use the tray icon to reopen the page or exit and stop the local service.

The package bundles Python `3.14.7` and locked dependencies, including
`tzdata 2026.6`, so no system Python installation is required. It does not use
packages from the user profile. It is a runtime package, not the complete source
repository, and contains no development tests, logs or API keys.

## License and assets

- Project-owned source and documentation use `PolyForm-Noncommercial-1.0.0`.
- Commercial use requires separate written permission.
- The public UI uses only a text `AI` mark and original abstract city artwork.
  It contains no character avatar, official blue mascot or image extracted from
  official PDF/DOCX material.
- Third-party dependencies retain their own licenses; see
  `THIRD_PARTY_NOTICES.md` and `ASSET-RIGHTS.md`.

## DeepSeek key

The package does not include a DeepSeek API key. On first launch, the UI states
that local knowledge, routes and maps remain available without one.

To enable DeepSeek, open **Settings > Desktop Host > DeepSeek**:

- **Test connection** validates the key without switching models.
- **Save and enable** switches the current Host after validation succeeds.
- **Switch to local** immediately restores deterministic mode.
- The key exists only in the current Host process memory and must be entered
  again after restart.
- The key is not written to browser storage, the release package, ordinary logs
  or session snapshots.

Do not publish screenshots or recordings containing the key field.

## Capabilities

- City explanations, short routes, dining and leisure, community information,
  and SPU/SAIG questions.
- **New Session** switches context while retaining older snapshots and audit
  ledgers.
- **Clear Current Session Data** deletes the current snapshot and event ledger,
  then creates a blank session. It does not delete model keys, language settings
  or other sessions.
- Main dialogue stream, text `AI` mark, current-location strip, speech controls
  and send controls.
- Delivery cards, route cards, execution state, audit summary and one-action
  confirmation.
- Settings open in a side panel and do not displace the conversation.
- Browser speech input and spoken replies are enabled only when the browser
  supports them.
- Map actions open location entry points only. They do not hail vehicles, order,
  book or pay.

## Stop

Right-click the SAIG tray icon and choose **Exit and stop service**.

## Boundaries

- The desktop Web version is not the mobile HAP and does not embed the HAP.
- Browsers commonly return latitude, longitude and accuracy only; the application
  does not present that as a street address.
- Public addresses, TLS/WSS, domain names and deployment are not included.
- The package contains no API key, development source, runtime logs, session
  snapshots, test evidence or private data beyond the necessary Python runtime.
- The unsigned launcher may trigger Windows SmartScreen. If the file hash is
  correct, choose **More info > Run anyway**.
