#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"

for tool in moon node python3 curl; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "missing required tool: $tool" >&2
    exit 1
  fi
done
if ! node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 22 ? 0 : 1)'; then
  echo "Node.js 22 or newer is required" >&2
  exit 1
fi

browser=""
if [[ -n "${BROWSER:-}" ]]; then
  browser=$(command -v "$BROWSER" || true)
  if [[ -z "$browser" ]]; then
    echo "browser not found: $BROWSER" >&2
    exit 1
  fi
else
  for candidate in google-chrome google-chrome-stable chromium chromium-browser microsoft-edge microsoft-edge-stable; do
    if browser=$(command -v "$candidate" 2>/dev/null); then
      break
    fi
  done
  if [[ -z "$browser" && "$(uname -s)" == "Darwin" ]]; then
    for candidate in \
      "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge" \
      "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"; do
      if [[ -x "$candidate" ]]; then
        browser=$candidate
        break
      fi
    done
  fi
  if [[ -z "$browser" ]]; then
    echo "no Chrome/Edge browser found; set BROWSER to its executable path" >&2
    exit 1
  fi
fi

http_port=${HTTP_PORT:-8765}
cdp_port=${CDP_PORT:-9333}
if ! [[ "$http_port" =~ ^[0-9]{1,5}$ ]] || (( 10#$http_port < 1 || 10#$http_port > 65535 )); then
  echo "HTTP_PORT must be an integer from 1 to 65535" >&2
  exit 1
fi
if ! [[ "$cdp_port" =~ ^[0-9]{1,5}$ ]] || (( 10#$cdp_port < 1 || 10#$cdp_port > 65535 )); then
  echo "CDP_PORT must be an integer from 1 to 65535" >&2
  exit 1
fi
if (( http_port == cdp_port )); then
  echo "HTTP_PORT and CDP_PORT must differ" >&2
  exit 1
fi

port_free() {
  node -e 'const s = require("node:net").createServer(); s.once("error", () => process.exit(1)); s.listen(Number(process.argv[1]), "127.0.0.1", () => s.close(() => process.exit(0)));' "$1"
}
if ! port_free "$http_port"; then
  echo "HTTP_PORT $http_port is in use" >&2
  exit 1
fi
if ! port_free "$cdp_port"; then
  echo "CDP_PORT $cdp_port is in use" >&2
  exit 1
fi

echo "building JS demos"
moon build --target js
for demo in hello drag kanban bench glass fallback camera whiteboard paths; do
  cp "_build/js/debug/build/cmd/$demo/$demo.js" "cmd/$demo/$demo.js"
done

work_dir=$(mktemp -d "${TMPDIR:-/tmp}/moon-stage-e2e.XXXXXX")
http_log="$work_dir/http.log"
browser_log="$work_dir/browser.log"
server_pid=""
browser_pid=""
accept_pid=""

child_running() {
  local pid=${1:-}
  local info parent state
  [[ -n "$pid" ]] || return 1
  info=$(ps -o ppid=,stat= -p "$pid" 2>/dev/null) || return 1
  read -r parent state <<<"$info"
  [[ "$parent" == "$$" && "$state" != Z* ]]
}

stop_child() {
  local pid=${1:-}
  local attempt
  if child_running "$pid"; then
    kill "$pid" 2>/dev/null || true
  fi
  for (( attempt = 0; attempt < 30; attempt++ )); do
    child_running "$pid" || break
    sleep 0.1
  done
  if child_running "$pid"; then
    kill -KILL "$pid" 2>/dev/null || true
  fi
  if [[ -n "$pid" ]]; then
    wait "$pid" 2>/dev/null || true
  fi
}

cleanup() {
  local status=$?
  trap - EXIT
  trap '' INT TERM
  stop_child "$accept_pid"
  stop_child "$browser_pid"
  stop_child "$server_pid"
  if (( status != 0 )); then
    for log in "$http_log" "$browser_log"; do
      if [[ -f "$log" ]]; then
        echo "--- $log ---" >&2
        tail -n 40 "$log" >&2 || true
      fi
    done
  fi
  rm -rf -- "$work_dir"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

wait_ready() {
  local url=$1
  local pid=$2
  local log=$3
  local label=$4
  for (( attempt = 0; attempt < 300; attempt++ )); do
    if ! kill -0 "$pid" 2>/dev/null; then
      echo "$label exited before becoming ready" >&2
      tail -n 40 "$log" >&2 || true
      return 1
    fi
    if curl -sf --connect-timeout 1 --max-time 2 "$url" >/dev/null; then
      return 0
    fi
    sleep 0.1
  done
  echo "$label did not become ready: $url" >&2
  tail -n 40 "$log" >&2 || true
  return 1
}

run_acceptance() {
  local deadline=$((SECONDS + 90))
  while child_running "$accept_pid"; do
    if (( SECONDS >= deadline )); then
      echo "acceptance timed out after 90 seconds" >&2
      return 1
    fi
    sleep 0.2
  done
  wait "$accept_pid"
}

python3 -m http.server "$http_port" --bind 127.0.0.1 --directory "$root" >"$http_log" 2>&1 &
server_pid=$!
"$browser" \
  --headless=new \
  --no-sandbox \
  --disable-gpu \
  --remote-debugging-port="$cdp_port" \
  --user-data-dir="$work_dir/profile" \
  --no-first-run \
  --no-default-browser-check \
  --enable-features=CanvasDrawElement \
  about:blank >"$browser_log" 2>&1 &
browser_pid=$!

wait_ready "http://127.0.0.1:$http_port/cmd/paths/index.html" "$server_pid" "$http_log" "HTTP server"
wait_ready "http://127.0.0.1:$cdp_port/json/version" "$browser_pid" "$browser_log" "browser"

echo "browser: $browser"
echo "http: http://127.0.0.1:$http_port"
echo "cdp: http://127.0.0.1:$cdp_port"
BASE_URL="http://127.0.0.1:$http_port" CDP_PORT="$cdp_port" node e2e/accept.mjs &
accept_pid=$!
run_acceptance
echo "local acceptance complete"
