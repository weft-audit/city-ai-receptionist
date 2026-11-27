# Windows Host

This directory contains the FastAPI Host, local knowledge retrieval, routing,
session ledger and tests used by the Windows/Web front end.

See [DISCLAIMER.md](../DISCLAIMER.md) for product, third-party service, data and
package boundaries.

## Start

Python 3.14:

```powershell
py -3.14 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r runtime\requirements-windows.lock
$env:PYTHONNOUSERSITE = "1"
.\.venv\Scripts\python.exe -s -m runtime.run
```

Alternatively, run `START-WINDOWS.cmd` from the repository root.

The default address is `http://127.0.0.1:8766`. The Host binds only to the local
loopback interface.

## Modes

- Default: local knowledge-base retrieval, deterministic route handling and
  action boundaries when no model key is available.
- DeepSeek: enter a key under **Settings > Desktop Host > DeepSeek**.
- The key is retained only in the current Host process memory and must be
  entered again after the Host restarts.

## Tests

```powershell
python -m unittest discover -s runtime/tests -q
```

## Layout

```text
saig_host/     Host, model integration, retrieval, sessions and audit implementation
data/          Local knowledge, routes and demonstration data
web/           Windows/Web front end
tests/         Automated tests
```

## Boundaries

- Does not automatically order, pay, unlock doors or perform irreversible
  device operations.
- Dynamic prices, weather, transport, opening hours and availability must show
  their verification boundary.
- Does not contain DeepSeek keys, AMap client keys, signing private keys or
  personal data.
- The Windows installer and launcher are not currently trusted-code-signed.
