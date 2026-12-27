#!/usr/bin/env bash
set -euo pipefail

revision=614241f622f53c4eeff9890bdc4f31cfecc418b3
base="https://huggingface.co/intfloat/multilingual-e5-small/resolve/$revision"
dir="${BCELL_HOME:-$HOME/.local/share/bcell}/models/multilingual-e5-small"
bcell="$(cd "$(dirname "$0")/.." && pwd)/bcell"

fetch() { # name sha256
  local sum="$2  $dir/$1"
  if sha256sum --check --status <<<"$sum" 2>/dev/null; then
    echo "$1: already there"
    return
  fi
  curl -fL --progress-bar "$base/$1" -o "$dir/$1.part"
  sha256sum --check --status <<<"$2  $dir/$1.part" || { echo "$1: checksum mismatch" >&2; exit 1; }
  mv "$dir/$1.part" "$dir/$1"
}

mkdir -p "$dir"
fetch model.safetensors 1a55775f53449dac10a2bcbc312469fac40b96d53198c407081a831f81c98477
fetch tokenizer.json 0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39
"$bcell" model prepare
