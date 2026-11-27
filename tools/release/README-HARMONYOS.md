# City AI Receptionist for HarmonyOS

This is an independently developed competition demonstration and does not imply
official certification, partnership or endorsement by SAIG, 数命, SPU, Huawei or
AMap. See `DISCLAIMER.md` for the complete boundaries.

## Version

- Product version: `1.1.91`
- versionCode: `1000101`
- buildVersion: `52`
- Bundle Name: `com.example.saigcityagent`
- Current signature: development debug signature

Main HAP:

```text
SAIG-City-Agent-HarmonyOS-1.1.91-debug-device-limited.hap
```

- Size: `55,311,283` bytes
- SHA256: `441A2C0993AA2747FF7FD706D5EF62302628851488155C8848D69F3CEAE9F980`

The fix list below is retained as build history. The current version also
contains session actions, evidence gates and public-safe original visuals.

## License and assets

- Project-owned source and documentation use `PolyForm-Noncommercial-1.0.0`.
- Commercial use requires separate written permission.
- The public HAP uses only a text `AI` mark and original abstract city artwork.
  It contains no character avatar, official blue mascot or image extracted from
  official PDF/DOCX material.
- AMap SDK code is distributed under its Apache-2.0 license. Map data and online
  services remain subject to AMap terms.
- See `THIRD_PARTY_NOTICES.md` and `ASSET-RIGHTS.md`.

## Fixes in this line

- Removes stale action cards when an action is no longer valid.
- AMap key migration failures no longer interrupt language, checkpoint, search
  or task recovery.
- A full-day route budget is `480` minutes; a half-day budget remains `180`
  minutes.
- The home location display is coarsened to country, province, city and district.
- The map page may still show a more precise location when explicitly opened by
  the user.
- Windows and HarmonyOS version boundaries are checked separately and do not
  reuse each other's health state.
- A public AMap client key may be injected at build time; a key saved by the user
  takes precedence.
- The competition HAP can contain a temporary public AMap client key so first
  installation does not require manual map-key entry.
- POI lookup is retried after the map object becomes ready if it was not ready
  when the location callback arrived.
- POI lookup converges after 14 seconds to a state where maps and location remain
  usable instead of hanging indefinitely.
- Build scripts do not read or copy any key file.

## Installation boundaries

### Developer devices

The current HAP uses a development debug signature and can be installed only on
devices with developer mode and debugging enabled:

```powershell
hdc list targets
hdc install -r SAIG-City-Agent-HarmonyOS-1.1.91-debug-device-limited.hap
hdc shell aa start -a EntryAbility -b com.example.saigcityagent
```

### General consumers

The owner has a Huawei developer account. Public mobile testing can use
AppGallery invitation testing or another eligible test-distribution path. The
current debug HAP is guaranteed only for registered devices and must not be
described as a double-click install for every phone.

The lowest-friction judge experience remains a public Web/PWA entry. The native
HAP is retained for developer and AppGallery builds.

## Configuration boundaries

- The AMap SDK key is a client-visible key and can be injected with the
  `SAIG_AMAP_PUBLIC_KEY` environment variable before a release build.
- Generated configuration is excluded by `.gitignore`; build logs reveal only
  presence, never the key.
- A key saved by the user inside the app takes precedence over the build-time
  value.
- The DeepSeek key is not included in the release package and is configured by
  the user.
- Before sharing a key, confirm that it is allowed for the target package and
  signing identity.
- The embedded competition key is client-visible and can be extracted. A final
  key should replace it before any commercial or long-lived distribution.

## Verified

- Python suite: `265/265 PASS`.
- Web JavaScript syntax: PASS.
- Latest complete mobile Hypium result: `43/43 PASS`.
- Main HAP and ohosTest HAP: `BUILD SUCCESSFUL`.
- `1.1.91` main HAP build: `BUILD SUCCESSFUL`.
- `1.1.91` main HAP verification: `verify-app success`.
- `assistant_avatar*` resources in the HAP: `0`.
- The HAP uses abstract `foreground/startIcon` application artwork.
- Known official-asset hash matches: `0`.
- The historical `1.1.89` device baseline is retained. `1.1.91` completed
  overwrite installation and version readback; one launch recheck was blocked by
  the device lock screen.

## Not verified or not promised

- A final foreground-launch confirmation for `1.1.91` after device unlock.
- AppGallery production signing, review and open testing.
- Real incoming calls, Bluetooth switching or higher-priority third-party audio.
- Installation on general consumer devices without developer mode.
- Production security certification or competition qualification.
