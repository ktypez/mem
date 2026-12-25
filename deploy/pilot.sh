#!/usr/bin/env bash
# mem pilot — a safe end-to-end smoke test on a throwaway wiki and port.
# Nothing in the live wiki, the live service, or the systemd units is touched.
#
# Usage: deploy/pilot.sh [--port 3299] [--keep]
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PORT=3299
KEEP=0
while (($#)); do
  case "$1" in
    --port) PORT="$2"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    -h|--help) sed -n '2,6p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

MEM="$REPO_DIR/mem/mem"
MCP="$REPO_DIR/mem-mcp/mem_mcp"
[ -x "$MEM" ] || { echo "missing $MEM — build: (cd $REPO_DIR/mem && blood build --release)" >&2; exit 1; }
[ -x "$MCP" ] || { echo "missing $MCP — build: (cd $REPO_DIR/mem-mcp && blood build --release)" >&2; exit 1; }

WORK="$(mktemp -d)"
WIKI="$WORK/wiki"
mkdir -p "$WIKI"
if command -v openssl >/dev/null 2>&1; then
  TOKEN="pilot-$(openssl rand -hex 12)"
else
  TOKEN="pilot-$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')"
fi
LOG="$WORK/server.log"
PID=""

cleanup() {
  [ -n "$PID" ] && kill "$PID" 2>/dev/null || true
  if [ "$KEEP" = 1 ]; then
    echo "kept: $WORK"
  else
    rm -rf "$WORK"
  fi
}
trap cleanup EXIT

pass() { printf '  ok   %s\n' "$*"; }
fail() { printf '  FAIL %s\n' "$*"; exit 1; }

echo "==> pilot on port $PORT, wiki $WIKI"

# 1. CLI against the throwaway wiki (no server needed)
MEM_WIKI_DIR="$WIKI" "$MEM" add Pilot "pilot fact one" -source pilot >/dev/null
MEM_WIKI_DIR="$WIKI" "$MEM" add Pilot "pilot fact two" -source pilot >/dev/null
MEM_WIKI_DIR="$WIKI" "$MEM" list | grep -q "(1 pages)" && pass "cli list"
MEM_WIKI_DIR="$WIKI" "$MEM" show Pilot | grep -q "pilot fact one" && pass "cli show"
MEM_WIKI_DIR="$WIKI" "$MEM" search "pilot fact" | grep -q "## Pilot" && pass "cli search"
MEM_WIKI_DIR="$WIKI" "$MEM" list -json | grep -q '"count": 1' && pass "cli list -json"

# 2. server on the throwaway wiki and port
MEM_WIKI_DIR="$WIKI" MEM_LISTEN_ADDR="127.0.0.1:$PORT" MEM_API_TOKEN="$TOKEN" "$MEM" server >"$LOG" 2>&1 &
PID=$!
for _ in $(seq 1 50); do
  curl -fsS -m 1 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && break
  sleep 0.1
done
curl -fsS -m 2 "http://127.0.0.1:$PORT/health" | grep -q '"status":"ok"' && pass "health (no auth)"
code="$(curl -sS -m 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/v1/memory/stats")"
[ "$code" = 401 ] && pass "auth required on /v1" || fail "expected 401 without token, got $code"
curl -fsS -m 2 -H "Authorization: Bearer $TOKEN" \
  "http://127.0.0.1:$PORT/v1/memory/search?q=pilot&format=text" | grep -q "hit(s)" && pass "authenticated search"
curl -fsS -m 2 -H "Authorization: Bearer $TOKEN" \
  "http://127.0.0.1:$PORT/v1/wiki/pages/Pilot?format=text" | grep -q "pilot fact two" && pass "page read"
curl -fsS -m 2 -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"body":"written over http","topic":"Pilot"}' \
  "http://127.0.0.1:$PORT/v1/memory/nodes" | grep -q '"appended":true' && pass "http append"

# 3. MCP bridge against the same server
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"memory_search","arguments":{"query":"pilot","limit":2}}}' \
  | MEM_SERVICE_URL="http://127.0.0.1:$PORT" MEM_API_TOKEN="$TOKEN" MEM_SOURCE=pilot MEM_GIT_SYNC=0 \
    timeout 20 "$MCP" >"$WORK/mcp.out" 2>"$WORK/mcp.err" || true
grep -q '"protocolVersion":"2024-11-05"' "$WORK/mcp.out" && pass "mcp initialize"
grep -q 'memory_brief' "$WORK/mcp.out" && pass "mcp tools/list"
grep -q '"isError":false' "$WORK/mcp.out" && pass "mcp tools/call"

echo "==> pilot passed"
