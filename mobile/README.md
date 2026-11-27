# HarmonyOS Client

Current version: `1.1.91 / 1000101 / build 52`

See [DISCLAIMER.md](../DISCLAIMER.md) for product, third-party service,
location/speech, data and HAP distribution boundaries.

## Build

Requirements:

- DevEco Studio
- HarmonyOS SDK
- ohpm
- hvigor

Generate a local build configuration without any real key:

```powershell
python tools\release\prepare_amap_public_config.py
```

Then:

```powershell
cd mobile
ohpm install --all
$env:DEVECO_SDK_HOME = "E:\DecEco Studio\sdk"
$env:JAVA_HOME = "E:\DecEco Studio\jbr"
hvigorw assembleHap --mode module -p module=entry@default -p product=default --no-daemon
```

Without signing configuration, the build output is:

```text
entry/build/default/outputs/default/entry-default-unsigned.hap
```

## Install

The public HAP is debug-signed and device-limited:

```powershell
hdc list targets
hdc install -r SAIG-City-Agent-HarmonyOS-1.1.91-debug-device-limited.hap
hdc shell aa start -a EntryAbility -b com.example.saigcityagent
```

It is not a store package that can be installed on every consumer device.

## Map and model keys

- The source archive does not contain a real AMap key.
- A Release HAP may use an AMap client key bound to the current
  `Bundle Name + signing identity`.
- Changing the signature or package identity requires updating the map key and
  rebuilding.
- The DeepSeek key is entered by the user in Settings and is not written to
  source or logs.

## Boundaries

- The package name remains `com.example.saigcityagent`, suitable for
  demonstration and invitation testing.
- Live transport, fares, opening hours and availability require verification
  against external sources.
- Does not call, order, pay or perform irreversible system actions without
  explicit user confirmation.
