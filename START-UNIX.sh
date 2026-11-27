#!/usr/bin/env sh
set -eu
cd "$(dirname "$0")"

if [ ! -x ".venv/bin/python" ]; then
  if command -v python3.14 >/dev/null 2>&1; then
    python3.14 -m venv .venv
  else
    python3 -m venv .venv
  fi
  .venv/bin/python -m pip install --disable-pip-version-check -r runtime/requirements.txt
fi

PYTHONNOUSERSITE=1 .venv/bin/python -s -m runtime.run
