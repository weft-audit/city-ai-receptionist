# Third-Party Notices

The project source is noncommercial, but it uses third-party
dependencies under their own licenses. Their licenses are not replaced
by the project LICENSE.

## Windows/Python dependencies

| Component | Version | License |
|---|---:|---|
| Python runtime | 3.14.7 | PSF License Version 2; bundled-component notices in `python/LICENSE.txt` |
| annotated-doc | 0.0.7 | MIT |
| annotated-types | 0.8.0 | MIT |
| anyio | 4.16.0 | MIT |
| certifi | 2026.11.20 | MPL-2.0 |
| click | 8.5.1 | BSD-3-Clause |
| fastapi | 0.142.2 | MIT |
| h11 | 0.16.0 | MIT |
| httpcore | 1.0.9 | BSD-3-Clause |
| httpx | 0.28.1 | BSD-3-Clause |
| idna | 3.20 | BSD-3-Clause |
| opentelemetry-api | 1.45.2 | Apache-2.0 |
| pydantic | 2.13.5 | MIT |
| pydantic-core | 2.46.5 | MIT |
| starlette | 1.10.0 | BSD-3-Clause |
| typing-extensions | 4.16.0 | PSF-2.0 |
| typing-inspection | 0.4.5 | MIT |
| tzdata | 2026.6 | Apache-2.0 |
| uvicorn | 0.54.0 | BSD-3-Clause |
| websockets | 16.1.1 | BSD-3-Clause |

## HarmonyOS development and mapping dependencies

- `@ohos/hypium@1.0.29`: Apache-2.0
- `@ohos/hamock@1.0.0`: Apache-2.0
- `@ohos/crypto-js@2.0.4`: MIT
- `@amap/amap_lbs_common@11.2.1`: Apache-2.0 package license
- `@amap/amap_lbs_location@11.2.1`: Apache-2.0 package license
- `@amap/amap_lbs_map3d@11.2.1`: Apache-2.0 package license
- `@amap/amap_lbs_search@11.2.1`: Apache-2.0 package license

The AMap package license does not grant rights to map data, online
services, API quotas or trademarks. Those remain subject to AMap's
applicable service terms.

## External services

The repository may call external services such as DeepSeek, AMap,
12306 public pages, Open-Meteo, Photon and OSRM. Their software,
data, availability and usage terms are independent of this repository.

When distributing a bundled runtime or application package, retain the
license and notice files included with the bundled dependencies.
