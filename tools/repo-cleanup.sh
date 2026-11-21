#!/usr/bin/env bash
# Remove known generated outputs. Keep source files and local dependencies.
set -euo pipefail
cd "$(dirname "$0")/.."
exec make distclean "$@"
