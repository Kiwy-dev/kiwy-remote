#!/bin/bash
set -euo pipefail
# Compatibility entry point for the former standalone viewer.
exec "$(dirname "$0")/../build.sh" "$@"
