#!/usr/bin/env bash
set -euo pipefail

if [ -z "${ITAMAE_HOST:-}" ]; then
  echo "使い方: ITAMAE_HOST=<サーバー> scripts/core-test.sh [swift test の引数...]" >&2
  exit 2
fi

cd "$(dirname "$0")/.."
rsync -a --delete --exclude .build ItamaeCore/ "$ITAMAE_HOST:work/Itamae/ItamaeCore/"
rsync -a compose.yaml "$ITAMAE_HOST:work/Itamae/"

# ssh は引数をつなげてリモートのシェルに渡すので、引用し直す
args=""
for a in "$@"; do args+=" $(printf %q "$a")"; done
ssh "$ITAMAE_HOST" "cd work/Itamae && docker compose run --rm dev swift test --package-path ItamaeCore$args"
