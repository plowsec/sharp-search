#!/usr/bin/env bash
# Sets up sharp-search natively on this machine (no Docker), Linux or macOS:
#   1. SearXNG at a pinned commit + Python venv (search backend)
#   2. the challenge binary (Deno-compiled bot-check solver) into src/challenge
#   3. three local adaptations to src/server.py (idempotent patches)
#   4. registers the MCP server with Claude Code (claude mcp add -s user) and Pi (pi mcp add), if found
#   5. smoke test: MCP handshake + live search + live fetch
#
# Run from anywhere; paths are resolved relative to this script's repo.
# Idempotent: safe to re-run. Needs uv + deno: scripts/install.sh (Linux) or
# scripts/install-macos.sh (macOS, which runs this script).
#
# Options:
#   --force          rebuild the challenge binary even if it exists
#   --no-mcp         skip MCP registration
#   --no-smoke-test  skip the live search/fetch test
#
# Overridable environment:
#   SEARXNG_COMMIT   SearXNG commit to pin (default: the one from the 2026.11.23 Docker image)
#   SEARXNG_HOME     where SearXNG + venv live (default: ~/.local/share/sharp-search/searxng)
#   SEARXNG_REPO     SearXNG git URL (default: https://github.com/searxng/searxng)
#   PYTHON_VERSION   venv Python (default: 3.13; uv downloads a managed build if absent)
#   GRANIAN_VERSION  default: read from the pinned SearXNG's requirements-server.txt
set -euo pipefail

SEARXNG_COMMIT="${SEARXNG_COMMIT:-a7163d091037cae586c444b05f22ecca162bb492}"
SEARXNG_HOME="${SEARXNG_HOME:-$HOME/.local/share/sharp-search/searxng}"
SEARXNG_REPO="${SEARXNG_REPO:-https://github.com/searxng/searxng}"
PYTHON_VERSION="${PYTHON_VERSION:-3.13}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

FORCE=0 MCP=1 SMOKE=1
for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    --no-mcp) MCP=0 ;;
    --no-smoke-test) SMOKE=0 ;;
    *) echo "unknown option: $arg (see header of this script)"; exit 2 ;;
  esac
done

log()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# --- prerequisites ---------------------------------------------------------------
for tool in uv deno python3 git; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool not found — run scripts/install.sh first"
done
[ -f "$REPO_ROOT/src/server.py" ] || die "$REPO_ROOT does not look like a sharp-search checkout"

# --- 1. SearXNG ------------------------------------------------------------------
log "SearXNG at $SEARXNG_HOME (commit ${SEARXNG_COMMIT:0:9})"
checkout_commit() {
  if ! git -C "$SEARXNG_HOME" checkout -q "$SEARXNG_COMMIT" 2>/dev/null; then
    warn "commit not in shallow history, deepening clone"
    git -C "$SEARXNG_HOME" fetch --quiet --unshallow 2>/dev/null || git -C "$SEARXNG_HOME" fetch --quiet --depth 5000 origin
    git -C "$SEARXNG_HOME" checkout -q "$SEARXNG_COMMIT"
  fi
}
if [ -d "$SEARXNG_HOME/.git" ]; then
  git -C "$SEARXNG_HOME" fetch --quiet origin
  checkout_commit
else
  rm -rf "$SEARXNG_HOME"
  mkdir -p "$(dirname "$SEARXNG_HOME")"
  git clone --quiet --depth 300 "$SEARXNG_REPO" "$SEARXNG_HOME"
  checkout_commit
fi

# --- venv + dependencies -----------------------------------------------------------
VENV="$SEARXNG_HOME/.venv"
if [ ! -x "$VENV/bin/python" ]; then
  log "creating venv (python $PYTHON_VERSION)"
  uv venv --python "$PYTHON_VERSION" "$VENV"
fi
GRANIAN_PIN="$(sed -n 's/^granian==//p' "$SEARXNG_HOME/requirements-server.txt" 2>/dev/null | head -1)"
GRANIAN_VERSION="${GRANIAN_VERSION:-${GRANIAN_PIN:-2.8.8}}"
log "installing Python dependencies (granian pinned to $GRANIAN_VERSION)"
uv pip install --python "$VENV/bin/python" -q -r "$SEARXNG_HOME/requirements.txt" "granian==$GRANIAN_VERSION"

# --- 2. challenge binary -------------------------------------------------------------
if [ "$FORCE" -eq 0 ] && [ -x "$REPO_ROOT/src/challenge" ]; then
  log "challenge binary present, skipping (use --force to rebuild)"
else
  log "compiling challenge binary (Deno)"
  (
    cd "$REPO_ROOT/challenge"
    deno install --frozen
    deno compile --frozen --no-prompt \
      --allow-env=WS_NO_BUFFER_UTIL,WS_NO_UTF_8_VALIDATE \
      --output ../src/challenge challenge.mjs
  )
fi

# --- 3. patch src/server.py ------------------------------------------------------------
# The upstream file expects Docker: SearXNG at /usr/local/searxng, GRANIAN_INTERFACE=wsgi
# inherited from the SearXNG image, and the engine cleaned up by container exit.
# All three differ for a native install.
log "patching src/server.py (idempotent)"
python3 - "$REPO_ROOT/src/server.py" "$SEARXNG_HOME" <<'PYEOF'
import sys

path, home = sys.argv[1], sys.argv[2]
src = open(path).read()

old = 'SEARXNG = "/usr/local/searxng"'
new = (f'# Local (non-Docker) install: SearXNG lives under {home}.\n'
       f'SEARXNG = os.environ.get("SHARP_SEARCH_SEARXNG", os.path.expanduser({home!r}))')
if 'os.environ.get("SHARP_SEARCH_SEARXNG"' in src:
    print("  patch 1 (SEARXNG path): already applied")
elif old in src:
    src = src.replace(old, new, 1)
    print("  patch 1 (SEARXNG path): applied")
else:
    sys.exit("  patch 1 FAILED: expected line not found — server.py may have changed upstream, fix by hand")

if 'GRANIAN_INTERFACE' in src:
    print("  patch 2 (GRANIAN_INTERFACE): already applied")
else:
    old2 = '"GRANIAN_PORT": str(SEARXNG_PORT), "SEARXNG_SECRET"'
    new2 = '"GRANIAN_PORT": str(SEARXNG_PORT), "GRANIAN_INTERFACE": "wsgi", "SEARXNG_SECRET"'
    if old2 in src:
        src = src.replace(old2, new2, 1)
        print("  patch 2 (GRANIAN_INTERFACE): applied")
    else:
        sys.exit("  patch 2 FAILED: expected env line not found — server.py may have changed upstream, fix by hand")

if 'stop_engine' in src:
    print("  patch 3 (engine cleanup): already applied")
else:
    replacements = (
        ('    # Docker stops containers with SIGTERM, which PID 1 ignores without a handler.\n'
         '    signal.signal(signal.SIGTERM, lambda *_: os._exit(0))',
         '    # Docker stops containers with SIGTERM, which PID 1 ignores without a handler.\n'
         '    # Outside Docker the engine must be stopped too, or it would outlive this process.\n'
         '    signal.signal(signal.SIGTERM, lambda *_: (stop_engine(), os._exit(0)))',
         'SIGTERM handler'),
        ('def main():',
         'def stop_engine():\n'
         '    with engine_lock:\n'
         '        if engine is not None and engine.poll() is None:\n'
         '            engine.terminate()\n'
         '\n'
         '\n'
         'def main():',
         'stop_engine definition'),
        ('        out = protocol_output()\n'
         '        start_engine()\n'
         '        serve_stdio(out)',
         '        out = protocol_output()\n'
         '        start_engine()\n'
         '        try:\n'
         '            serve_stdio(out)\n'
         '        finally:\n'
         '            stop_engine()',
         'stdio shutdown'),
    )
    for old, new, what in replacements:
        if old not in src:
            sys.exit(f"  patch 3 FAILED: {what} not found — server.py may have changed upstream, fix by hand")
        src = src.replace(old, new, 1)
    print("  patch 3 (engine cleanup): applied")

open(path, "w").write(src)
PYEOF

# --- 4. register with Claude Code and Pi --------------------------------------------------------
SETTINGS="$REPO_ROOT/searxng/settings.yml"
registered=()
if [ "$MCP" -eq 1 ] && command -v claude >/dev/null 2>&1; then
  log "registering MCP server with Claude Code (user scope)"
  # add fails if the name exists; remove first so a re-run picks up new paths.
  claude mcp remove -s user sharp-search >/dev/null 2>&1 || true
  claude mcp add -s user sharp-search \
    -e "SEARXNG_SETTINGS_PATH=$SETTINGS" \
    -- "$VENV/bin/python" "$REPO_ROOT/src/server.py"
  registered+=(claude)
fi
PI_BIN="$(command -v pi || true)"
if [ -z "$PI_BIN" ] && [ -x "$HOME/.pi/agent/bin/pi" ]; then
  PI_BIN="$HOME/.pi/agent/bin/pi"
fi
if [ "$MCP" -eq 1 ]; then
  if [ -n "$PI_BIN" ]; then
    log "registering MCP server with Pi"
    "$PI_BIN" mcp add sharp-search \
      --exposure direct \
      --description "Web search and page fetching as Markdown, passing bot challenges. No API keys." \
      --env "SEARXNG_SETTINGS_PATH=$REPO_ROOT/searxng/settings.yml" \
      -- "$VENV/bin/python" "$REPO_ROOT/src/server.py"
    registered+=(pi)
  else
    warn "pi CLI not found — skipping MCP registration. Run later:"
    warn "  pi mcp add sharp-search --exposure direct --env SEARXNG_SETTINGS_PATH=$SETTINGS -- $VENV/bin/python $REPO_ROOT/src/server.py"
  fi
  command -v claude >/dev/null 2>&1 || warn "claude CLI not found — skipping. Run later:
  claude mcp add -s user sharp-search -e SEARXNG_SETTINGS_PATH=$SETTINGS -- $VENV/bin/python $REPO_ROOT/src/server.py"
fi

# --- 5. smoke test -------------------------------------------------------------------------
if [ "$SMOKE" -eq 1 ]; then
  log "smoke test: MCP handshake + live search + fetch"
  # Each reply has its own deadline inside the test; timeout (absent on macOS) is a backstop.
  smoke=("$VENV/bin/python" - "$VENV/bin/python" "$REPO_ROOT")
  command -v timeout >/dev/null 2>&1 && smoke=(timeout 150 "${smoke[@]}")
  SEARXNG_SETTINGS_PATH="$SETTINGS" "${smoke[@]}" <<'PYEOF'
import json, os, select, subprocess, sys, time

venv_python, repo = sys.argv[1], sys.argv[2]
proc = subprocess.Popen([venv_python, "src/server.py"], cwd=repo,
                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
pending, counter = {}, [0]

def send(method, params=None, name=None, arguments=None):
    counter[0] += 1
    msg = {"jsonrpc": "2.0", "id": counter[0], "method": method}
    msg["params"] = {"name": name, "arguments": arguments} if method == "tools/call" else (params or {})
    pending[counter[0]] = time.monotonic()
    proc.stdin.write(json.dumps(msg) + "\n"); proc.stdin.flush()

def wait_rid(rid, timeout):
    while time.monotonic() - pending[rid] < timeout:
        if proc.poll() is not None:
            sys.exit("server died:\n" + proc.stderr.read()[-800:])
        ready, _, _ = select.select([proc.stdout], [], [], 1)
        if ready:
            line = proc.stdout.readline()
            if not line:
                sys.exit("server closed stdout:\n" + proc.stderr.read()[-800:])
            m = json.loads(line)
            if m.get("id") == rid:
                return m
    sys.exit("timeout waiting for a reply; server stderr:\n" + proc.stderr.read()[-800:])

send("initialize", {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "smoke", "version": "0"}})
info = wait_rid(1, 10)["result"]["serverInfo"]
print(f"  initialize: {info['name']} {info['version']}")

send("tools/list")
tools = [t["name"] for t in wait_rid(2, 10)["result"]["tools"]]
assert tools == ["search", "fetch"], tools
print(f"  tools: {tools}")

send("tools/call", name="search", arguments={"query": "ubuntu linux", "limit": 1})
t0 = time.monotonic()
r = wait_rid(3, 90)["result"]
text = r["content"][0]["text"]
assert not r.get("isError") and "1." in text, text
print(f"  search 'ubuntu linux' ({time.monotonic()-t0:.1f}s): {text.splitlines()[0][:70]}")

send("tools/call", name="fetch", arguments={"url": "https://example.com"})
t0 = time.monotonic()
r = wait_rid(4, 60)["result"]
assert not r.get("isError") and "Example Domain" in r["content"][0]["text"]
print(f"  fetch example.com ({time.monotonic()-t0:.1f}s): OK")

proc.stdin.close(); proc.wait(timeout=15)
print("  smoke test passed")
PYEOF
fi

# --- done -------------------------------------------------------------------------------------
log "setup complete"
cat <<EOF

  repo:            $REPO_ROOT
  searxng:         $SEARXNG_HOME (commit ${SEARXNG_COMMIT:0:9})
  venv:            $VENV
  challenge:       $REPO_ROOT/src/challenge
  mcp server:      sharp-search (registered with: ${registered[*]:-none})

Next: start a new Claude Code session (or pi, or /reload in a running pi session).
The first search takes a few extra seconds while SearXNG starts.
EOF
