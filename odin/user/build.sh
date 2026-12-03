#!/usr/bin/env bash
# Rebuilds the User Library shared object into the parent directory (next to volt).
set -euo pipefail
Root="$(cd "$(dirname "$0")" && pwd)"
OutDir="$(dirname "$Root")"
Odin_bin="${ODIN:-odin}"
case "$(uname -s)" in
  Darwin) Out="$OutDir/user.dylib" ;;
  *) Out="$OutDir/user.so" ;;
esac
"$Odin_bin" build "$Root" -build-mode:shared "-out:$Out" -vet -strict-style
echo "Built $Out"
