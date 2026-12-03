#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
kit=${ROC_UI:-"$root/../roc/roc-ui"}
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp "$kit"/*.roc "$stage"
cp "$root"/Studio/{Panel,Ink,Theme,Readout,I18n}.roc "$stage"
cp -R "$kit/assets" "$stage/"
compiler=${ROC:-$(command -v roc || echo "$kit/../.tools/roc-macos_apple_silicon-0.1.0/roc")}
for file in Panel Ink; do
    binary=$(echo "$file" | tr '[:upper:]' '[:lower:]')
    "$compiler" build --output="$1/$binary" "$stage/$file.roc" >"$stage/log" 2>&1 || { cat "$stage/log"; exit 1; }
    cat "$stage/log"
    grep -q '^0 errors' "$stage/log"
done
cp "$kit/metal/Pass.metal" "$1/"
