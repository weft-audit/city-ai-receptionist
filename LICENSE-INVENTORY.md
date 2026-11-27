# City AI Receptionist License Inventory

This project was prepared for the 2026 SAIG competition context. Event names are
used only for factual identification and do not imply official certification,
authorization, partnership or endorsement. See `DISCLAIMER.md` for the complete
boundary.

This inventory describes what the project publishes, which dependencies it uses
and which rights are not covered by the project license. It is an engineering
summary, not legal advice for a specific transaction.

## 1. Project-owned code and documentation

- License: PolyForm Noncommercial License 1.0.0
- Status: source-available, not MIT, Apache or an OSI-approved open-source license
- Permitted: noncommercial use, research, modification and redistribution under
  the license terms
- Conditions: retain the license and Required Notice; modifications and
  distribution remain subject to the license
- Not permitted: commercial use, integration or redistribution without separate
  written commercial permission
- Commercial permission: see `COMMERCIAL-LICENSE.md`
- Full terms: see `LICENSE`

## 2. Project-original visuals

- `assets/public-original/*.svg`
- `mobile/AppScope/resources/base/media/foreground.png`
- `mobile/entry/src/main/resources/base/media/startIcon.png`
- `runtime/web/media/knowledge_*.jpg`
- `site/media/*`
- Public HarmonyOS resources rendered from these files

These files are distributed under the project license. That license does not
grant rights to official competition materials, third-party trademarks or
photographs. See `ASSET-RIGHTS.md`.

Official SAIG character artwork, competition PDFs/DOCX files, images extracted
from those documents and other brand assets are excluded from the public source,
Windows packages, public HAP and static experience. The competition video is a
separate deliverable and may retain official visuals under the applicable event
rules, but it must not be distributed with the source-software package.

## 3. Windows and Python runtime

- Python runtime: Python 3.14.7 under the PSF License; complete bundled text is
  in `python/LICENSE.txt`
- Python dependencies: MIT, BSD-3-Clause, Apache-2.0, MPL-2.0 and PSF-2.0;
  versions and licenses are listed in `THIRD_PARTY_NOTICES.md`
- Each dependency retains its own `dist-info/licenses` files in the Windows
  package
- `tzdata`: Apache-2.0
- `certifi`: MPL-2.0
- PyInstaller is not used in the current self-contained Windows package; the
  package uses the bundled Python distribution

Recipients may use these dependencies under their respective licenses. Those
licenses are not replaced by the project's PolyForm terms.

## 4. HarmonyOS dependencies

| Component | Version | License |
|---|---:|---|
| `@amap/amap_lbs_common` | 11.2.1 | Apache-2.0 package license |
| `@amap/amap_lbs_location` | 11.2.1 | Apache-2.0 package license |
| `@amap/amap_lbs_map3d` | 11.2.1 | Apache-2.0 package license |
| `@amap/amap_lbs_search` | 11.2.1 | Apache-2.0 package license |
| `@ohos/crypto-js` | 2.0.4 | MIT |
| `@ohos/hypium` | 1.0.29 | Apache-2.0 |
| `@ohos/hamock` | 1.0.0 | Apache-2.0 |

The AMap SDK package license does not grant redistribution rights for map tiles,
POI data, location data, online services, quotas or trademarks. Those services
remain subject to AMap's open-platform terms.

## 5. External services

The project may connect to:

- DeepSeek API;
- AMap map, location, search and URI entry points;
- public 12306 pages;
- Bing RSS;
- Open-Meteo;
- Photon;
- OSRM;
- image or web-search sources such as 360;
- third-party map, web and official ticketing pages opened by the user.

The project license does not cover service data, availability, prices, quotas,
privacy policies, trademarks or terms. Users must verify their accounts and
provider terms before enabling real keys or online capabilities.

## 6. Competition video and audio

- The competition video is a separate deliverable and is not licensed by this
  source repository.
- It may retain event-provided materials and legacy character visuals for the
  corresponding competition submission.
- It must not be uploaded as an open-source software asset to GitHub Releases or
  public software downloads.
- Narration was generated with the local `Microsoft Huihui Desktop` Chinese SAPI
  voice.
- Background atmosphere audio was produced with a deterministic synthesizer and
  does not use third-party music recordings.
- The current video is intended only for the noncommercial competition context.
  Commercial use would require a separate review of Microsoft speech-output and
  operating-system licensing requirements.

## 7. Quick summary

| Use | Currently permitted? |
|---|---|
| Personal study, research or noncommercial demonstration | Yes, with license and NOTICE retained |
| Noncommercial modification and redistribution | Yes, with license and NOTICE retained |
| Internal commercial trial or production deployment | Requires a separate commercial license |
| Paid product, paid service or commercial integration | Requires a separate commercial license |
| Redistribution after removing official assets | Still subject to the project's PolyForm terms |
| Relabeling the project as MIT/Apache/OSI open source | No |
| Redistributing AMap data, tiles or official competition assets | No; this project does not include the public official assets |
| Using project or third-party names to imply endorsement | No |

Any use outside these examples requires separate review of `LICENSE`, dependency
licenses and third-party service terms.
