# City AI Receptionist v1.1.74

This is an independently developed city-service AI demonstration prepared for
the 2026 SAIG competition context. References to `SAIG`, `数命` and `SPU` are
factual descriptions only and do not imply official certification,
authorization, partnership or endorsement. See
[DISCLAIMER.md](DISCLAIMER.md) for the complete boundaries.

## Platforms

- Windows: `1.1.74-windows`
- HarmonyOS: `1.1.91 / 1000101 / build 52`
- Static experience: `1.1.1`

## Distribution boundaries

- Windows installer is unsigned and may trigger SmartScreen. Verify SHA256
  from the Release page before running it.
- HarmonyOS HAP is debug-signed and device-limited. It is not a universal
  HarmonyOS package or a store-ready production build.
- Static experience does not connect to a Host, request a model API or load
  external network resources.
- AI output can be wrong or outdated. Verify opening hours, prices, transport,
  availability and other dynamic information with official or on-site sources.
- DeepSeek, AMap, search, weather, location and speech features can send the
  data needed for a request to the corresponding third-party service. The
  project does not automatically place orders, pay, book or buy tickets.
- The competition video is a separate deliverable and is not part of the
  software source license.

## Public source cleanup

- Removed internal planning logs and competition-production documents.
- Removed held-out evaluation data from the public source tree.
- Removed the official virtual character from Windows, HarmonyOS and static UI.
- Replaced character artwork with project-original abstract marks.
- Rewrote README around user capabilities, runtime architecture, three
  operating surfaces, availability states, external-service boundaries,
  installation, verification and licensing.
- Added a dedicated disclaimer covering AI output, third-party services,
  package limitations, local data, event materials and licensing.
- Removed broken documentation links and outdated development-state claims.

## Verification

- Python runtime tests: passing.
- Windows portable ZIP: manifest and embedded installer payload verified.
- Windows VM: install, launch and `/health` verified.
- HarmonyOS HAP: signature, install and launch verified.
- Mobile real-model request: owner-confirmed pass.
- Static experience: no Host, API key, WebSocket, fetch or external resource calls.

## License

Project-owned source, documentation and original visuals use the PolyForm
Noncommercial License 1.0.0. This is source-available, not an OSI open-source
license. Commercial use requires separate written permission.

Third-party dependencies and the separate competition video retain their own
terms and are not relicensed by this project.
