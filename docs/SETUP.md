# Setup

Install the Blood `mem` service on a fresh machine from a clone of this repo.

## Prerequisites

- Blood 0.0.22+ (`~/.blood/bin` on PATH) and Clang 16+ for native builds.
  Blood's TLS/crypto are unaudited — the service is loopback-only and never
  uses Blood TLS.
- `git`, `curl`, `openssl`; optional `vaultctl` for secret injection.
- sudo for installing binaries and system units.

## 1. Build

```sh
export PATH="$HOME/.blood/bin:$HOME/clang-local/bin:$PATH"
export LD_LIBRARY_PATH="$HOME/clang-local/usr/lib/aarch64-linux-gnu:$HOME/clang-local/usr/lib"
blood test
(cd mem && blood build --release)
(cd mem-mcp && blood build --release)
(cd mem-index && blood build --release)
```

## 2. Run setup

```sh
./deploy/setup.sh --wiki-dir ~/mem-wiki --git-remote git@gitlab-mem:ktypez/mem-wiki.git
```

`deploy/setup.sh`:

1. installs `mem`, `mem-mcp`, `mem-index`, `mem-git-sync`, `mem-health` into
   `/usr/local/bin` (override with `--prefix`).
2. creates the wiki directory (`--wiki-dir`); with `--git-remote` it initializes
   the git repo, fetches the remote and checks out `main`, and installs the
   union-merge `.gitattributes` and derived-file `.gitignore`.
3. configures the API token:
   - if `vaultctl` is initialized, the token lives in the vault entry
     `MEM_API_TOKEN` (created with `openssl rand -hex 32` if missing), and the
     service starts through
     `vaultctl exec MEM_API_TOKEN --env MEM_API_TOKEN -- mem server` so the
     value never lands in a unit or env file;
   - if `vaultctl` is unavailable or locked, the token is written to the env
     file (mode 0600) instead. Use `--token-file FILE` to supply your own token,
     or `--no-vaultctl` to always keep it in the env file (useful for tests on a
     host whose vault holds the real token — never point a test at the real
     vault entry).
4. writes `/etc/mem/mem.env` with non-secret config only:
   `MEM_WIKI_DIR`, `MEM_LISTEN_ADDR=127.0.0.1:3200`, `MEM_TRASH_DAYS=30`.
5. installs system units `memory.service`, `mem-organize.{service,timer}`,
   `mem-health.{service,timer}` and user units `mem-git-sync.{service,timer}`,
   `mem-agents-index.{service,timer}`; enables timers and starts the service.
6. checks `http://127.0.0.1:3200/health`.

Useful flags: `--prefix DIR`, `--env-file FILE`, `--user USER`, `--no-systemd`,
`--no-vaultctl`, `--dry-run`.

## 3. Pilot

```sh
./deploy/pilot.sh
```

Runs a safe end-to-end smoke test on a throwaway wiki and port (3299): CLI
`add/list/show/search/-json`, server `/health`, auth rejection without a token,
authenticated search/page read/append, and the MCP bridge
(`initialize`, `tools/list`, `tools/call`). The live wiki and service are not
touched. `--keep` keeps the temp dir for inspection.

## 4. Configure agent runtimes

Point each MCP-capable runtime at the bridge:

```json
{
  "command": "/path/to/vaultctl",
  "args": ["exec", "MEM_API_TOKEN", "--env", "MEM_API_TOKEN", "--", "/usr/local/bin/mem-mcp"],
  "env": { "MEM_SOURCE": "dsh" }
}
```

`mem-mcp` reads `MEM_SERVICE_URL` (default `http://127.0.0.1:3200`) and
`MEM_API_TOKEN` from the environment, falling back to `~/.hermes/.env` and
`/etc/mem/mem.env`. It triggers `systemctl --user start --no-block
mem-git-sync.service` once on the first tool call and after a successful
`memory_add`/`memory_extract` (`MEM_GIT_SYNC=0` disables).

## 5. Day-2 operations

```sh
mem list | mem show PAGE | mem search QUERY | mem add PAGE TEXT
mem organize
systemctl status memory.service
systemctl --user list-timers 'mem-*'
```

Backup is the GitLab mirror only: `mem-git-sync.timer` commits and pushes the
wiki every 2 minutes, and the MCP bridge triggers it after writes. There is no
encrypted backup path and no HTTP backup/restore endpoint.

## Uninstall

```sh
sudo systemctl disable --now memory.service mem-organize.timer mem-health.timer
sudo rm -f /etc/systemd/system/memory.service /etc/systemd/system/mem-organize.{service,timer} \
           /etc/systemd/system/mem-health.{service,timer}
systemctl --user disable --now mem-git-sync.timer mem-agents-index.timer
sudo rm -f /usr/local/bin/mem /usr/local/bin/mem-mcp /usr/local/bin/mem-index \
           /usr/local/bin/mem-git-sync /usr/local/bin/mem-health
```

The wiki directory is left in place; it is a normal git repo.
