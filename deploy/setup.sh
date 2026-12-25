#!/usr/bin/env bash
# mem setup — install the Blood mem service on a fresh machine.
#
# What it does:
#   1. installs the Blood binaries (mem, mem-mcp, mem-index) to a prefix
#      (default /usr/local/bin; build them first with `blood build --release`)
#   2. creates the wiki directory (git-backed if --git-remote is given)
#   3. configures the API token: in vaultctl when available (token injected with
#      `vaultctl exec`, never written to a file), otherwise in the env file
#      (mode 0600) — no vaultctl required
#   4. writes /etc/mem/mem.env (config; token only in the no-vaultctl mode)
#   5. installs systemd units: memory.service, mem-organize, mem-health,
#      mem-git-sync, mem-agents-index
#   6. starts the service and runs a health check
#
# Usage:
#   deploy/setup.sh [--prefix DIR] [--wiki-dir DIR] [--env-file FILE]
#                   [--git-remote URL] [--token-file FILE] [--no-vaultctl]
#                   [--no-systemd] [--user USER] [--dry-run]
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PREFIX=/usr/local/bin
WIKI_DIR="$HOME/mem-wiki"
ENV_FILE=/etc/mem/mem.env
GIT_REMOTE=""
TOKEN_FILE=""
WITH_SYSTEMD=1
USE_VAULT=1
SERVICE_USER="${SUDO_USER:-$(id -un)}"
DRY_RUN=0

while (($#)); do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2 ;;
    --wiki-dir) WIKI_DIR="$2"; shift 2 ;;
    --env-file) ENV_FILE="$2"; shift 2 ;;
    --git-remote) GIT_REMOTE="$2"; shift 2 ;;
    --token-file) TOKEN_FILE="$2"; shift 2 ;;
    --user) SERVICE_USER="$2"; shift 2 ;;
    --no-vaultctl) USE_VAULT=0; shift ;;
    --no-systemd) WITH_SYSTEMD=0; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

say() { printf '==> %s\n' "$*"; }

# gen_token prints a random 64-hex-char token; openssl is preferred, then
# /dev/urandom (no extra dependency on a minimal host).
gen_token() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32
  elif [ -r /dev/urandom ]; then
    od -An -N32 -tx1 /dev/urandom | tr -d ' \n'
  else
    echo "cannot generate a token: install openssl or provide --token-file FILE" >&2
    exit 1
  fi
}
if [ "$(id -u)" = 0 ]; then
  SUDO=""
elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
  SUDO="sudo -n"
else
  echo "setup needs root (or passwordless sudo) for system paths; run as root or configure sudo" >&2
  exit 1
fi
run() {
  if [ "$DRY_RUN" = 1 ]; then printf 'DRY-RUN: %s\n' "$*"; return 0; fi
  "$@"
}
run_sudo() {
  if [ "$DRY_RUN" = 1 ]; then printf 'DRY-RUN: %s\n' "$*"; return 0; fi
  $SUDO "$@"
}
write_unit() {
  local path="$1" content
  content="$(cat)"
  if [ "$DRY_RUN" = 1 ]; then
    printf 'DRY-RUN: would write %s\n' "$path"
    return 0
  fi
  printf '%s\n' "$content" | $SUDO tee "$path" >/dev/null
}

# --- 1. binaries -----------------------------------------------------------
say "installing binaries into $PREFIX"
run_sudo install -d -m 0755 "$PREFIX"
for pair in "mem:mem" "mem-mcp:mem_mcp" "mem-index:mem_index"; do
  name="${pair%%:*}"; src="${pair##*:}"
  bin="$REPO_DIR/$name/$src"
  if [ ! -x "$bin" ]; then
    echo "missing $bin — build it first: (cd $REPO_DIR/$name && blood build --release)" >&2
    exit 1
  fi
  run_sudo install -m 0755 "$bin" "$PREFIX/$name"
done
run_sudo install -m 0755 "$REPO_DIR/deploy/scripts/mem-git-sync" "$PREFIX/mem-git-sync"
run_sudo install -m 0755 "$REPO_DIR/deploy/scripts/mem-health" "$PREFIX/mem-health"

# --- 2. wiki directory -----------------------------------------------------
say "preparing wiki directory $WIKI_DIR"
run mkdir -p "$WIKI_DIR"
run chmod 700 "$WIKI_DIR"
if [ -n "$GIT_REMOTE" ]; then
  if [ ! -d "$WIKI_DIR/.git" ]; then
    say "initializing git repo and setting remote $GIT_REMOTE"
    run git -C "$WIKI_DIR" init -q
    run git -C "$WIKI_DIR" remote add origin "$GIT_REMOTE"
    run git -C "$WIKI_DIR" fetch -q origin
    run git -C "$WIKI_DIR" checkout -q -B main origin/main
  fi
  run install -m 0644 "$REPO_DIR/deploy/wiki.gitattributes" "$WIKI_DIR/.gitattributes"
  run install -m 0644 "$REPO_DIR/deploy/wiki.gitignore" "$WIKI_DIR/.gitignore"
fi

# --- 3. token --------------------------------------------------------------
say "configuring API token"
TOKEN=""
USE_VAULTCTL=0
VAULTCTL_BIN=""
if [ "$USE_VAULT" = 1 ]; then
  VAULTCTL_BIN="$(command -v vaultctl 2>/dev/null || true)"
  [ -n "$VAULTCTL_BIN" ] || [ ! -x "$HOME/.local/bin/vaultctl" ] || VAULTCTL_BIN="$HOME/.local/bin/vaultctl"
fi

if [ -n "$TOKEN_FILE" ]; then
  if [ ! -r "$TOKEN_FILE" ]; then echo "token file not readable: $TOKEN_FILE" >&2; exit 1; fi
  TOKEN="$(tr -d '\r\n' < "$TOKEN_FILE")"
  [ -n "$TOKEN" ] || { echo "token file is empty: $TOKEN_FILE" >&2; exit 1; }
fi

if [ -n "$VAULTCTL_BIN" ] && "$VAULTCTL_BIN" status 2>/dev/null | grep -q '"initialized":true'; then
  if [ -n "$TOKEN" ]; then
    say "storing the supplied token in vaultctl as MEM_API_TOKEN"
    if printf '%s' "$TOKEN" | "$VAULTCTL_BIN" set MEM_API_TOKEN --stdin >/dev/null 2>&1; then
      USE_VAULTCTL=1
      TOKEN=""
    else
      say "vaultctl is locked (run 'vaultctl unlock --remember' in a terminal); token goes to the env file"
    fi
  elif "$VAULTCTL_BIN" list 2>/dev/null | grep -qx MEM_API_TOKEN; then
    say "using existing vaultctl entry MEM_API_TOKEN"
    USE_VAULTCTL=1
  else
    TOKEN="$(gen_token)"
    say "generating and storing a new MEM_API_TOKEN in vaultctl"
    if printf '%s' "$TOKEN" | "$VAULTCTL_BIN" set MEM_API_TOKEN --stdin >/dev/null 2>&1; then
      USE_VAULTCTL=1
      TOKEN=""
    else
      say "vaultctl is locked (run 'vaultctl unlock --remember' in a terminal); token goes to the env file"
    fi
  fi
elif [ -z "$TOKEN" ]; then
  TOKEN="$(gen_token)"
  say "vaultctl not used; generating a token for the env file"
fi

# --- 4. env file -----------------------------------------------------------
say "writing $ENV_FILE (non-secret config)"
ENV_TMP="$(mktemp)"
cat > "$ENV_TMP" <<INI
MEM_WIKI_DIR=$WIKI_DIR
MEM_LISTEN_ADDR=127.0.0.1:3200
MEM_TRASH_DAYS=30
INI
if [ -n "${TOKEN:-}" ]; then
  echo "MEM_API_TOKEN=$TOKEN" >> "$ENV_TMP"
fi
if [ "$DRY_RUN" = 1 ]; then
  echo "DRY-RUN: would install $ENV_FILE (mode 0600) with:"
  sed 's/^MEM_API_TOKEN=.*/MEM_API_TOKEN=<redacted>/' "$ENV_TMP"
else
  # Create the parent only if missing; never chmod an existing directory
  # (install -d -m would reset /tmp or /etc to 0755).
  ENV_DIR="$(dirname "$ENV_FILE")"
  if [ ! -d "$ENV_DIR" ]; then
    $SUDO install -d -m 0755 "$ENV_DIR"
  fi
  $SUDO install -m 0600 "$ENV_TMP" "$ENV_FILE"
  # Without vaultctl the service user and its agent processes read the token
  # from this file, so it must be readable by that user (still mode 0600).
  if [ "$USE_VAULTCTL" != 1 ]; then
    SERVICE_GROUP="$(id -gn "$SERVICE_USER" 2>/dev/null || echo "$SERVICE_USER")"
    $SUDO chown "$SERVICE_USER:$SERVICE_GROUP" "$ENV_FILE" 2>/dev/null || true
  fi
fi
$SUDO rm -f "$ENV_TMP" 2>/dev/null || rm -f "$ENV_TMP"

# --- 5. systemd units ------------------------------------------------------
if [ "$WITH_SYSTEMD" = 1 ]; then
  say "installing systemd units"
  if [ "$USE_VAULTCTL" = 1 ] && [ -n "$VAULTCTL_BIN" ]; then
    EXEC_SERVER="$VAULTCTL_BIN exec MEM_API_TOKEN --env MEM_API_TOKEN -- $PREFIX/mem server"
    EXEC_INDEX="$VAULTCTL_BIN exec MEM_API_TOKEN --env MEM_API_TOKEN -- $PREFIX/mem-index --limit 10"
    AFTER_UNITS="network.target vaultctl.service"
  else
    EXEC_SERVER="$PREFIX/mem server"
    EXEC_INDEX="$PREFIX/mem-index --limit 10"
    AFTER_UNITS="network.target"
  fi
  render() {
    sed -e "s|__PREFIX__|$PREFIX|g" -e "s|__REPO_DIR__|$REPO_DIR|g" \
        -e "s|__ENV_FILE__|$ENV_FILE|g" -e "s|__WIKI_DIR__|$WIKI_DIR|g" \
        -e "s|__USER__|$SERVICE_USER|g" -e "s|__MEM_BIN__|$PREFIX/mem|g" \
        -e "s|__EXEC_SERVER__|$EXEC_SERVER|g" \
        -e "s|__EXEC_INDEX__|$EXEC_INDEX|g" \
        -e "s|__AFTER_UNITS__|$AFTER_UNITS|g" \
        "$REPO_DIR/deploy/systemd/$1"
  }
  render memory.service | write_unit /etc/systemd/system/memory.service
  render mem-organize.service | write_unit /etc/systemd/system/mem-organize.service
  render mem-organize.timer | write_unit /etc/systemd/system/mem-organize.timer
  render mem-health.service | write_unit /etc/systemd/system/mem-health.service
  render mem-health.timer | write_unit /etc/systemd/system/mem-health.timer
  USER_UNITS="$(eval echo "~$SERVICE_USER")/.config/systemd/user"
  run install -d -m 0755 "$USER_UNITS"
  for u in mem-git-sync.service mem-git-sync.timer mem-agents-index.service mem-agents-index.timer; do
    render "$u" | write_unit "$USER_UNITS/$u"
  done
  run_sudo systemctl daemon-reload
  run_sudo systemctl enable --now memory.service mem-organize.timer mem-health.timer
  if [ "$SERVICE_USER" = "$(id -un)" ]; then
    run systemctl --user daemon-reload
    run systemctl --user enable --now mem-git-sync.timer mem-agents-index.timer
  else
    echo "note: run as $SERVICE_USER: systemctl --user daemon-reload && systemctl --user enable --now mem-git-sync.timer mem-agents-index.timer"
  fi
  run_sudo systemctl restart memory.service
fi

# --- 6. verify -------------------------------------------------------------
say "verifying"
if [ "$DRY_RUN" = 1 ]; then
  echo "DRY-RUN: would check http://127.0.0.1:3200/health"
else
  sleep 2
  if command -v curl >/dev/null 2>&1; then
    curl -fsS -m 5 "http://127.0.0.1:3200/health" && echo
  fi
fi
say "done — wiki: $WIKI_DIR, env: $ENV_FILE, prefix: $PREFIX"
