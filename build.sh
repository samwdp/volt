#!/usr/bin/env bash
# Builds the Odin tree on macOS/Linux. Usage: ./build.sh [build|run|run-hidden|test|play] [out-dir]
set -euo pipefail

Root="$(cd "$(dirname "$0")" && pwd)"
Task="${1:-build}"
OutDir="${2:-}"
Odin_bin="${ODIN:-odin}"
Out="${OutDir:-$Root/build}"
Flags=(
  "-collection:clients=$Root/clients"
  "-collection:libs=$Root/libs"
  "-collection:user=$Root/user"
  -vet
  -strict-style
)

mkdir -p "$Out"

# Prefer Odin-vendored SDL shared libs when present; otherwise rely on system libs.
OdinRoot="$(dirname "$(command -v "$Odin_bin" || true)")"
copy_sdl() {
  local name="$1"
  for cand in \
    "$OdinRoot/vendor/sdl3/$name" \
    "$OdinRoot/vendor/sdl3/ttf/$name" \
    "$OdinRoot/vendor/sdl3/image/$name"
  do
    if [[ -f "$cand" ]]; then
      cp -f "$cand" "$Out/"
    fi
  done
}
case "$(uname -s)" in
  Darwin)
    copy_sdl "libSDL3.dylib"
    copy_sdl "libSDL3_ttf.dylib"
    copy_sdl "libSDL3_image.dylib"
    UserLib="user.dylib"
    TsLib="tree-sitter.dylib"
    ;;
  *)
    copy_sdl "libSDL3.so"
    copy_sdl "libSDL3_ttf.so"
    copy_sdl "libSDL3_image.so"
    UserLib="user.so"
    TsLib="tree-sitter.so"
    ;;
esac

build_user_libraries() {
  "$Odin_bin" build "$Root/user" -build-mode:shared "-out:$Out/$UserLib" "${Flags[@]}"
  "$Odin_bin" build "$Root/fixtures/user_wrong_abi" -build-mode:shared "-out:$Out/user_wrong_abi.${UserLib##*.}" "${Flags[@]}" || true
}

build_tree_sitter() {
  local dll="$Out/$TsLib"
  local ts="$Root/vendor/tree-sitter"
  local newest
  newest="$(find "$ts" -type f \( -name '*.c' -o -name '*.h' \) -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -1 | cut -d' ' -f2- || true)"
  if [[ -f "$dll" && -n "$newest" && "$dll" -nt "$newest" ]]; then
    return 0
  fi
  local cc="${CC:-cc}"
  # -std=c11 hides POSIX/glibc extensions (fdopen, le16toh) that tree-sitter needs.
  "$cc" -O2 -shared -fPIC -std=c11 -D_DEFAULT_SOURCE "-I$ts/include" "-I$ts/src" "$ts/src/lib.c" -o "$dll"
}

build_volt_webview() {
  local vw="$Root/vendor/volt_webview"
  local cc="${CC:-cc}"
  case "$(uname -s)" in
    Darwin)
      "$cc" -O2 -shared -fobjc-arc -framework WebKit -framework Cocoa \
        -I"$vw" -o "$Out/libvolt_webview.dylib" "$vw/volt_webview_macos.m"
      ;;
    *)
      if ! command -v pkg-config >/dev/null || ! pkg-config --exists webkit2gtk-4.1; then
        echo "build.sh: webkit2gtk-4.1 not found; browser host will be Unavailable" >&2
        return 0
      fi
      # shellcheck disable=SC2046
      "$cc" -O2 -shared -fPIC -std=c11 -I"$vw" \
        $(pkg-config --cflags --libs webkit2gtk-4.1) \
        -o "$Out/libvolt_webview.so" "$vw/volt_webview_linux.c"
      ;;
  esac
}

copy_runtime_tree() {
  local name
  for name in config themes assets grammars snippets user; do
    if [[ -d "$Root/$name" ]]; then
      rm -rf "$Out/$name"
      cp -R "$Root/$name" "$Out/$name"
    fi
  done
}

build_volt_exe() {
  "$Odin_bin" build "$Root/volt" "-out:$Out/volt" "${Flags[@]}"
}

build_all() {
  build_tree_sitter
  build_volt_webview
  build_volt_exe
  build_user_libraries
  copy_runtime_tree
}

case "$Task" in
  build) build_all ;;
  run) build_all; exec "$Out/volt" ;;
  run-hidden) build_all; exec "$Out/volt" --shell-hidden ;;
  test)
    "$Odin_bin" test "$Root/libs/buffer" "-out:$Out/buffer_test" "${Flags[@]}"
    "$Odin_bin" test "$Root/libs/host" "-out:$Out/host_test" "${Flags[@]}"
    "$Odin_bin" test "$Root/user/calculator" "-out:$Out/calculator_test" "${Flags[@]}"
    "$Odin_bin" test "$Root/libs/markdown" "-out:$Out/markdown_test" "${Flags[@]}"
    ;;
  play)
    build_tree_sitter
    build_user_libraries
    copy_runtime_tree
    "$Odin_bin" test "$Root/plays" "-out:$Out/plays" -define:ODIN_TEST_THREADS=1 "${Flags[@]}"
    ;;
  *)
    echo "usage: $0 [build|run|run-hidden|test|play] [out-dir]" >&2
    exit 2
    ;;
esac
