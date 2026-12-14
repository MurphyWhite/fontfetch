#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
Scripts/build.sh
open dist/FontFetch.app
