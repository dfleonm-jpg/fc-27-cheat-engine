#!/usr/bin/env bash
# Regenera FC27.CT y ejecuta las pruebas.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 tools/build_ct.py
python3 tests/run_tests.py
