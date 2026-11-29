#!/bin/bash
# Run the application build or its Release tests from any working directory.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

case "${1:-}" in
  "")
    [ "$#" -eq 0 ] || { echo "Usage: bash build.sh [--test|--help]" >&2; exit 2; }
    exec bash MageController/scripts/build-app.sh
    ;;
  --test)
    [ "$#" -eq 1 ] || { echo "Usage: bash build.sh [--test|--help]" >&2; exit 2; }
    exec swift test --package-path MageController -c release
    ;;
  --help)
    echo "Usage: bash build.sh [--test|--help]"
    echo "App: MageController/dist/MAGE Controller.app"
    echo "Set MAGE_ADHOC_SIGN=1 for builds without a signing certificate."
    ;;
  *)
    echo "Usage: bash build.sh [--test|--help]" >&2
    exit 2
    ;;
esac
