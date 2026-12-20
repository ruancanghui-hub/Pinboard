#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source script/env.sh
swiftpin test "$@"
