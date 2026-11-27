# City AI Receptionist Static Experience

This independently developed competition demonstration does not imply official
certification, partnership or endorsement. See [DISCLAIMER.md](../DISCLAIMER.md)
for the complete boundaries.

This is a standalone, backend-free product preview:

- It does not connect to a Host and does not use `fetch` or WebSocket.
- It does not call a model API and does not require an API key.
- Input is used only to match built-in scenarios on this page and is not stored
  or transmitted.
- All local visuals are project-original SVG assets or renders derived from
  them.
- It contains no official SAIG character artwork, images extracted from official
  PDF/DOCX files or other restricted third-party media.

Open locally:

```text
Double-click index.html
```

This directory can also be published as a GitHub Pages site. Transport times,
places and routes are static examples and are not live transport, availability,
opening-status or price commitments.

## Verification

```powershell
node --check site/app.js
python -m unittest runtime.tests.test_static_experience -v
```
