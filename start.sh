#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"
: "${RUNTIME_DIR:?RUNTIME_DIR must point to the worker runtime}"
: "${OPENCODE_WEB_DIR:?OPENCODE_WEB_DIR must point to the worker metadata directory}"

PORT="${PORT:-${APP_PORT:-3000}}"
if [[ ! "$PORT" =~ ^[0-9]+$ ]] || (( PORT < 1 || PORT > 65535 )); then
  echo "PORT must be an integer from 1 to 65535." >&2
  exit 1
fi
export PORT

# This project is static HTML; Vite projects are built to dist by default-start.mjs.
STATIC_DIR="$PROJECT_DIR"
if [[ -f "$PROJECT_DIR/package.json" ]]; then
  STATIC_DIR="$PROJECT_DIR/dist"
fi
/usr/bin/time -p mkdir -p "$OPENCODE_WEB_DIR"
/usr/bin/time -p node -e 'const fs=require("node:fs"); const path=require("node:path"); const [project,directory,out]=process.argv.slice(1); fs.writeFileSync(out, JSON.stringify({project:path.resolve(project),directory:path.resolve(directory)}));' \
  "$PROJECT_DIR" "$STATIC_DIR" "$OPENCODE_WEB_DIR/deployment-output.json"

# The runtime installs dependencies and builds supported Vite projects when needed;
# for this dependency-free project it serves index.html directly from PROJECT_DIR.
exec /usr/bin/time -p node "$RUNTIME_DIR/scripts/default-start.mjs"
