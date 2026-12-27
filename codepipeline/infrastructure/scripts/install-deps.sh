#!/usr/bin/env bash
# Shared install step for the verify and deploy buildspecs: Node 24 and the website's
# dependencies. Run from anywhere; paths are resolved from $CODEBUILD_SRC_DIR.
#
# When the first Lambda is added, `sam build` also needs `npm install -g esbuild`, and the
# handler, layer and webapp/ packages need their own `npm ci`.
set -euo pipefail

# CodeBuild images manage Node with `n`. Install 24 unless it's already active.
if [[ "$(node -v)" != v24.* ]]; then
  command -v n >/dev/null || npm install -g n
  n 24
  hash -r
fi
echo "node $(node -v), npm $(npm -v)"

cd "$CODEBUILD_SRC_DIR/webapp/website"
npm ci --no-audit --no-fund
