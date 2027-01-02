#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 || ! -f "$1/sdk/qmldir" ]]; then
    echo "Usage: bash tests/run_editor_smoke.sh /path/to/serpantinum/src/quickshell" >&2
    exit 2
fi

plugin_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf -- "$test_dir"' EXIT
cp -r -- "$1" "$test_dir/shell"
chmod u+w "$test_dir/shell"
mkdir -m 700 "$test_dir/runtime" "$test_dir/shell/plugin"
cp -- "$plugin_dir/Editor.qml" "$plugin_dir/Classic.qml" "$plugin_dir/Overlay.qml" "$plugin_dir/KeybindsPopup.qml" "$plugin_dir/PluginActions.js" "$test_dir/shell/plugin/"
cp -- "$plugin_dir/tests/editor_smoke.qml" "$test_dir/shell/"

env -u WAYLAND_DISPLAY -u DISPLAY QT_QPA_PLATFORM=offscreen \
    XDG_RUNTIME_DIR="$test_dir/runtime" XDG_CACHE_HOME="$test_dir/cache" \
    XDG_CONFIG_HOME="$test_dir/config" XDG_DATA_HOME="$test_dir/data" \
    XDG_STATE_HOME="$test_dir/state" \
    timeout 15s quickshell --no-color -p "$test_dir/shell/editor_smoke.qml" 2>&1 |
    tee "$test_dir/editor.log"
grep -Fq "EDITOR TESTS PASSED" "$test_dir/editor.log"
