# Important Notice and Usage Boundaries

Updated: 2026-11-27

This document explains the project's identity, capability limits and public
distribution risks. It does not modify [LICENSE](LICENSE) or any third-party
terms. Where this notice conflicts with a license, provider terms or applicable
law, those terms control.

## 1. Independent project and non-endorsement

City AI Receptionist is an independently developed city-service AI
demonstration prepared for the 2026 SAIG competition context. It is not an
official city-service platform and does not represent the Wuhan municipal
government, SAIG, 数命, SPU event organizers, Huawei, HarmonyOS, AMap, DeepSeek
or any other third party.

`Wuhan` identifies the city-service scope. `SAIG`, `数命` and `SPU` are factual
references to competition context, public information and functionality.
Names, trademarks and brand rights remain with their respective owners. The
project does not use official logos, official character artwork or
near-official visual identity, and does not imply official certification,
authorization, partnership or endorsement.

## 2. AI output and live information

AI output may be incorrect, outdated, incomplete or affected by interpretation
errors. A displayed source, timestamp or audit record means that the system
recorded and processed that information; it does not guarantee absolute
correctness and does not replace user judgment.

Opening hours, prices, availability, transport, weather, reservations, events,
locations and contact information may change without notice. Verify them with
official channels, provider pages or on-site information. This project must not
be used for emergency response, medical, legal, financial or other high-risk
decisions.

## 3. Third-party services and data

Enabling DeepSeek, AMap, web search, weather, location, speech recognition,
speech synthesis or another external capability may send the data required to
complete a request to the corresponding provider. Cost, quota, privacy,
availability, content rules and service quality are controlled by that
provider's terms and operating state.

Users are responsible for the API keys they provide. Public HarmonyOS packages
may contain a client identifier used to initialize maps. A client identifier is
not a server-side secret, but it can be inspected or extracted. Users are
responsible for configuring domains, package identity, signing and quota limits,
and for third-party charges.

## 4. Actions and irreversible operations

This project is currently a controlled demonstration and assistant. It does not
automatically order, pay, purchase tickets, reserve rooms or services, send real
messages or perform other irreversible business actions. Maps, 12306, email and
similar functions may only open third-party pages, generate links or create
pending actions. Final actions require confirmation in the corresponding
service.

Channels marked as simulated, demonstration-only or pending confirmation are not
integrated with real WeChat, email, OA, ticketing, hotel inventory or merchant
transaction systems. The project does not guarantee the outcome of third-party
pages.

## 5. Packages and platform limits

- The Windows installer is not trusted-code-signed and may trigger SmartScreen.
  Verify the SHA256 published with the Release before running it.
- The HarmonyOS HAP may be debug-signed, device-limited and use a placeholder
  Bundle Name. It is not installable on all HarmonyOS devices and is not a
  production app-store package.
- The static experience does not connect to a Host, call a model API or request
  external network resources. It demonstrates preset offline interactions and
  does not prove that a full Host or live third-party service is available.
- Capabilities may differ by platform, OS version, permissions, network and
  service quota. The capability states in the README take precedence over
  marketing summaries.

## 6. Local sessions and privacy boundaries

The current runtime surfaces are designed as a local single-user demo, not as a
production SaaS platform. They do not provide public multi-tenant isolation,
organization-level identity, regulated data hosting or a service-level
agreement. Treat local sessions, logs, audit summaries and exports as data that
may need protection, and apply encryption, backup and deletion appropriate to
the deployment.

New Session and Clear Current Session Data are different operations. Clearing
only affects the exact current-session data covered by that action. It does not
erase data held by third-party services, copies on other devices or files
exported by the user. Background location is not requested by default;
location, microphone and similar permissions are used only when explicitly
enabled by the user and allowed by the platform.

## 7. License and third-party rights

Project-owned code, documentation and original visuals use the
[PolyForm Noncommercial License 1.0.0](LICENSE). This is source-available, not an
OSI open-source license. Commercial use, commercial integration or commercial
redistribution requires separate written permission from the copyright holder;
see [COMMERCIAL-LICENSE.md](COMMERCIAL-LICENSE.md).

The project license does not cover third-party dependencies, trademarks, map
data, model services, official competition materials or other third-party
content. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md),
[LICENSE-INVENTORY.md](LICENSE-INVENTORY.md) and
[ASSET-RIGHTS.md](ASSET-RIGHTS.md).

## 8. Competition materials and video

Official competition PDFs, DOCX files, character artwork, extracted images and
other restricted materials are not distributed with the software source. The
competition submission video is a separate deliverable. It may use materials
provided under the applicable competition rules, but it is not relicensed by
this software repository.

References to competition names and factual descriptions do not grant rights to
reuse competition materials, trademarks, promotional assets or official visual
identity. Public display, distribution, source publication and use of
competition materials remain subject to current rules and any separate
authorization.

## 9. Provided as is

To the extent permitted by applicable law, this project is provided as is and
does not promise error-free, uninterrupted, fit-for-purpose or continuously
available operation. The liability boundary is defined by [LICENSE](LICENSE).

Do not report vulnerabilities or sensitive issues through a public issue. See
[SECURITY.md](SECURITY.md).
