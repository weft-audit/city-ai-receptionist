# City AI Receptionist

> A city AI receptionist at the front end, backed by an agent runtime that
> connects models and city services. Local knowledge-base retrieval and
> deterministic responses are fallbacks for missing keys, offline operation or
> third-party service failures.

This is an independently developed, cross-platform city-service AI
demonstration with a Windows Host, a native HarmonyOS client and a static
offline experience. It was prepared for the 2026 SAIG competition context.
References to `SAIG`, `数命` and `SPU` are factual descriptions only and do not
imply official certification, authorization, partnership or endorsement.

See [DISCLAIMER.md](DISCLAIMER.md) for the complete product, third-party service,
AI-output and distribution boundaries.

## Current versions

| Platform | Version | Notes |
|---|---|---|
| GitHub release | `v1.1.74` | Source and Release version |
| Windows | `1.1.74-windows` | Unsigned demo installer |
| HarmonyOS | `1.1.91 / 1000101 / build 52` | Debug-signed and device-limited |
| Static experience | `1.1.1` | No Host, API key or network requests |

## Product positioning

City AI Receptionist is not a static landing page and not a one-turn chatbot.
It coordinates city knowledge, route constraints, multi-turn tasks, speech,
location, maps, optional external retrieval, action confirmation and audit
records inside one traceable request path.

When a model key and network access are available, models and city services are
the primary path. Local knowledge-base retrieval and deterministic behavior keep
the demo usable when those dependencies are unavailable.

## User-facing capabilities

### 1. City understanding and explanations

- Explains Wuhan history, geography, neighborhoods, attractions, food and
  community information.
- Covers public `数命 SPU`, `SPU` and `SAIG` context within the competition
  scenario.
- Separates static local knowledge from information that requires live
  verification. Official competition files and visual assets are not included
  in the source distribution.

### 2. Routes and on-site decisions

- Plans routes around time, companions, older adults and children, walking
  limits, queues and weather.
- Replans within the same task when user constraints change and exposes why the
  route changed.
- Distinguishes attractions, restaurants, leisure, transport and community
  visits.

### 3. Multi-turn dialogue

- Carries context across the current session and supports follow-up questions,
  edits to the previous request and answer regeneration.
- Asks for clarification when intent is ambiguous instead of inventing critical
  facts.
- Supports Chinese and English single-language modes, message timestamps and
  readable on-screen responses.

### 4. Speech interaction

- Supported HarmonyOS devices can use speech input, spoken responses and
  stop-control.
- On-screen text and short spoken summaries are generated separately so long
  answers are not forced into TTS.
- Speech, microphone and audio-focus behavior depends on the device, permissions
  and OS version.

### 5. Location, maps and city services

- Supports foreground location, coarsened addresses, nearby places, routes and
  map entry points on mobile.
- Prefers AMap, with task-specific fallback to local knowledge, public pages or
  other available sources.
- Never automatically hails a vehicle, places an order, buys a ticket, books a
  room or makes a payment. Final actions in third-party pages remain user-driven.

### 6. Evidence, judgments and action safety

- Separates answers, recommendations, links and pending actions through task
  state, evidence state and action permissions.
- Marks the verification boundary for weather, fares, availability, opening
  hours and other dynamic information; failures are not presented as success.
- External actions are previewed, confirmed and cancellable, and are recorded in
  the local audit trail.

### 7. Sessions and data

- New Session switches context while preserving older sessions. Clear Current
  Session Data is a separate, confirmed action.
- Local knowledge, routes, assets and session state are stored or restored
  according to each platform's capabilities.
- The DeepSeek key is used only in the current Host process and is not written
  to source, browser storage, ordinary logs or session snapshots.

### 8. Two-role reception workspace

- Provides visitor and receptionist views over the same reception case.
- Supports reply drafts, human approval, email links, simulated messages,
  escalation and follow-up tasks.
- Uses short-lived staff sessions, action approval boundaries and a hash-chained
  audit ledger.
- Real WeChat, email, OA, inventory and payment integrations are not included;
  simulated states are never presented as sent messages.

## Architecture

```text
Text / speech / location
        |
        v
Session and short-term context
        |
        v
Intent recognition and task state machine
        |
        v
Local knowledge + optional maps, web search and city services
        |
        v
Evidence state and action-permission checks
        |
        v
Deterministic response or DeepSeek
        |
        v
Output guard, source boundary and short speech projection
        |
        v
UI / speech / map / pending action
        |
        v
Session snapshot and audit events
```

The system separates what was retrieved, what the model said and what the
application is allowed to do. The model may organize user-visible content, but it
cannot independently promote unverified facts to authoritative conclusions or
bypass action confirmation and third-party service boundaries.

## Runtime surfaces

| Surface | Main implementation | Default boundary |
|---|---|---|
| Windows Host | Python, FastAPI, local Web UI, WebSocket, local JSON and audit records | Listens on `127.0.0.1` only by default |
| HarmonyOS client | Native ArkTS / ArkUI UI, embedded local task core and optional Host connection | Location, speech, maps and installation depend on device and permissions |
| Static experience | Standalone HTML, CSS and JavaScript | No Host, model API or external network requests |

The mobile client is a first-class product surface, while the Windows Host is a
replaceable execution backend. The mobile local mode does not require the Windows
Host to start. All surfaces share product boundaries without pretending to have
identical capabilities.

## Capability states

### Available directly

- Local city knowledge, deterministic answers and seeded routes.
- Multi-turn sessions, New Session and Clear Current Session Data.
- Action confirmation, source display and local audit records.
- The static experience when no API key is available.

### Conditional

- DeepSeek responses require a valid key, network access and provider quota.
- AMap, nearby-place search and map entry points require a supported device,
  permissions, network access and valid configuration.
- Web search, weather, live transport and ticket information depend on external
  services; failures must surface as fallback or unknown states.
- Speech input, spoken output and location are available only on supported
  devices, permissions and foreground states.
- Connecting the HarmonyOS client to the Windows Host is optional and is not a
  prerequisite for mobile startup.

### Platform-limited

- Mobile speech, foreground location, map behavior and HAP installation depend
  on HarmonyOS device capabilities.
- Windows packaging and the local Host depend on the Windows build.
- The static experience demonstrates offline preset interactions and does not
  prove that live model or third-party services are available.

## Technical highlights

- **Local knowledge fallback:** local knowledge, routes, deterministic responses
  and session management remain available when model keys, networks or external
  services are unavailable.
- **Replaceable model layer:** deterministic mode and DeepSeek coexist; model
  failures are never presented as successful responses.
- **Stateful task runtime:** routes, tickets, reception workflows and actions use
  structured task state instead of relying only on prompts.
- **Separated evidence and action layers:** retrieval results, source evidence,
  generated text and action permissions are handled independently.
- **Explicit dynamic-data boundaries:** live data carries source, time and failure
  state, and is not replaced with model guesses.
- **Local persistence and audit:** session snapshots, audit events and pending
  actions can be restored and traced locally.
- **Windows local protection:** permitted sensitive local state uses Windows
  DPAPI; model keys do not enter source or session snapshots.
- **Shared cross-platform contracts:** Windows and HarmonyOS share product
  semantics while retaining platform-specific capabilities.
- **Graceful degradation:** unavailable external services fall back to local
  capabilities, explicit missing-data states or verifiable entry points.

## Quick start

### Windows

The release page provides two forms:

1. `SAIG-City-Agent-Setup-1.1.74-windows.exe` installs for the current user.
2. `SAIG-City-Agent-Windows-1.1.74-windows.zip` runs after extraction by opening
   `SAIG-City-Agent.exe`.

The Windows package includes its own Python runtime and does not require a
system Python installation.

The installer is not trusted-code-signed and may trigger SmartScreen. Verify the
SHA256 published in the Release before choosing **More info > Run anyway**.

### Run the Windows Host from source

Python 3.14 is required:

```powershell
py -3.14 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r runtime\requirements-windows.lock
$env:PYTHONNOUSERSITE = "1"
.\.venv\Scripts\python.exe -s -m runtime.run
```

Open `http://127.0.0.1:8766`. You can also run `START-WINDOWS.cmd` from the
repository root.

### HarmonyOS

The Release HAP uses a debug signature and is limited to devices with developer
mode and debugging enabled:

```powershell
hdc list targets
hdc install -r SAIG-City-Agent-HarmonyOS-1.1.91-debug-device-limited.hap
hdc shell aa start -a EntryAbility -b com.example.saigcityagent
```

Source builds require DevEco Studio, the HarmonyOS SDK, ohpm and hvigor. See
[mobile/README.md](mobile/README.md).

### Static experience

Extract `SAIG_STATIC_EXPERIENCE_1.1.1_20261127.zip` and open `index.html`.
The static experience does not connect to a Host, call a model API or require an
API key.

## External services and data boundaries

- Without a DeepSeek key, the Host uses local deterministic knowledge and route
  capabilities.
- The DeepSeek key exists only in the current Host process memory and is not
  written to source, browser storage, ordinary logs or session snapshots.
- Source archives do not contain personal signing material. A Release HAP may
  contain an AMap client identifier; it is not a server secret and can be
  extracted. Bind it to the `Bundle Name + signing identity` and apply quota
  restrictions in the AMap console.
- Re-signing or changing the package identity requires updating the map key.
- Enabling DeepSeek, AMap, web search, weather, location or speech may send the
  data required for the request to the corresponding third party. Cost, quota,
  privacy and availability are governed by that provider.
- Failed, timed-out or unsupported dynamic-data requests must produce a fallback,
  missing-data or unknown state instead of a fabricated answer.

## Repository layout

```text
runtime/   Windows Host, Web UI, local knowledge and Python tests
mobile/    HarmonyOS ArkTS/ArkUI client
site/      Backend-free static experience
assets/    Original project SVG assets
content/   City knowledge and route runtime data
tools/     Windows build, installer and release-verification tools
```

## Tests and verification

```powershell
python -m unittest discover -s runtime/tests -q
node --check runtime/web/app.js
node --check runtime/web/reception.js
node --check site/app.js
```

Current candidate verification:

- Windows: installation, launch and `/health` passed with product version
  `1.1.74-windows`.
- HarmonyOS: signature verification, overwrite installation, launch and a real
  model request passed on the tested device.
- Static experience: no Host or network requests and no horizontal overflow in
  the tested mobile viewport.
- Public packages contain no official competition character artwork or images
  extracted from official documents.

## Known limitations

- This is a local demonstration, not a production SaaS or public multi-tenant
  deployment.
- The Windows installer is not trusted-code-signed and may trigger SmartScreen.
- The HarmonyOS HAP is debug-signed and device-limited, and uses the placeholder
  bundle name `com.example.saigcityagent`. It is not a universal installation
  package or a production store build.
- Background location is not requested by default. Location, microphone and
  speech behavior depends on device, permissions and foreground state.
- Maps, weather, transport, opening hours and availability must be verified with
  live or official sources.
- WeChat, email, ticket and other external actions currently provide controlled
  demonstrations, pending actions or third-party links. No real sending,
  ordering, reservation, ticket purchase or payment is promised.
- Sessions and audit are designed for a single-user demo. Production-grade
  encryption, organization identity, retention policy, cross-device sync and
  tenant isolation are not complete.
- Capability availability differs by platform, OS version, network, API key,
  quota and backend state. Use the capability-state table and platform
  instructions.
- AMap and model-service quotas, availability and terms are controlled by their
  providers.
- Competition names, factual summaries and videos remain subject to event rules
  and third-party rights. This repository does not contain official competition
  PDFs, DOCX files, character artwork or extracted official images.

## Licensing and assets

Project-owned code, documentation and original visuals use the **PolyForm
Noncommercial License 1.0.0**. This is source-available, not an OSI open-source
license.

- Noncommercial use is governed by [LICENSE](LICENSE).
- Commercial use requires separate written permission; see
  [COMMERCIAL-LICENSE.md](COMMERCIAL-LICENSE.md).
- Third-party dependencies retain their own licenses; see
  [LICENSE-INVENTORY.md](LICENSE-INVENTORY.md) and
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- Official competition materials, competition videos and original rule files
  are not included. Local knowledge retains only concise factual summaries
  required at runtime and is not a copy of official source material.
- The provenance and scope of original visual assets are documented in
  [ASSET-RIGHTS.md](ASSET-RIGHTS.md).
- Independent-project, AI-output, third-party service, package and competition
  boundaries are documented in [DISCLAIMER.md](DISCLAIMER.md).

## Security

Do not submit DeepSeek or AMap keys, signing private keys, real sessions,
contact details or precise locations in issues, logs or screenshots. See
[SECURITY.md](SECURITY.md).
