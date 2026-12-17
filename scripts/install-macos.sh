#!/usr/bin/env bash
# Native (no Docker) install on macOS: prerequisites, then scripts/setup.sh.
#   - git, python3: Xcode Command Line Tools
#   - uv: Homebrew
#   - deno: pinned release, checksum-verified, into ~/.local/bin
#
# Idempotent: safe to re-run. Options are passed to setup.sh (--force, --no-mcp, --no-smoke-test).
#
# Overridable environment:
#   DENO_DIR_BIN  where deno goes (default: ~/.local/bin)
set -euo pipefail

DENO_VERSION="2.9.8"  # same version as the Dockerfile's denoland/deno image
DENO_SHA256_aarch64="9f0bf660393da2eaff044cdc7444cb08c73f235849b61d224d825a194ce7c98e"
DENO_SHA256_x86_64="4b2f5edd2639b7470f034238b321d7002d8dfb4726d8558f52c17afac370eb2c"
DENO_DIR_BIN="${DENO_DIR_BIN:-$HOME/.local/bin}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

log()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || die "macOS only; on Linux use scripts/install.sh"

# --- git, python3 ----------------------------------------------------------------
# /usr/bin/git and /usr/bin/python3 are stubs until the Command Line Tools are installed.
if ! xcode-select -p >/dev/null 2>&1; then
  die "Xcode Command Line Tools missing. Run: xcode-select --install, then re-run this script"
fi
for tool in git python3 curl unzip shasum; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool not found"
done
log "git, python3 present"

# --- uv ------------------------------------------------------------------------------
if command -v uv >/dev/null 2>&1; then
  log "uv present: $(uv --version)"
elif command -v brew >/dev/null 2>&1; then
  log "installing uv (brew)"
  brew install uv
else
  die "uv not found. Install it (brew install uv, or see https://docs.astral.sh/uv/) and re-run"
fi

# --- deno ----------------------------------------------------------------------------
case "$(uname -m)" in
  arm64)  deno_arch="aarch64"; deno_sha="$DENO_SHA256_aarch64" ;;
  x86_64) deno_arch="x86_64";  deno_sha="$DENO_SHA256_x86_64" ;;
  *) die "unsupported architecture: $(uname -m)" ;;
esac
have=""
command -v deno >/dev/null 2>&1 && have="$(deno --version 2>/dev/null | head -1 | awk '{print $2}')"
if [ "$have" = "$DENO_VERSION" ]; then
  log "deno present: $have"
else
  [ -n "$have" ] && warn "deno $have found, installing pinned $DENO_VERSION into $DENO_DIR_BIN"
  log "installing deno $DENO_VERSION ($deno_arch)"
  tmp="$(mktemp -d)"
  [ -n "$tmp" ] && [ -d "$tmp" ] || die "mktemp failed"
  cleanup() { rm -f "$tmp/deno.zip" "$tmp/deno"; rmdir "$tmp" 2>/dev/null || true; }
  trap cleanup EXIT
  curl -fsSL -o "$tmp/deno.zip" \
    "https://github.com/denoland/deno/releases/download/v${DENO_VERSION}/deno-${deno_arch}-apple-darwin.zip"
  echo "$deno_sha  $tmp/deno.zip" | shasum -a 256 -c - >/dev/null || die "deno.zip checksum mismatch"
  unzip -o -q "$tmp/deno.zip" deno -d "$tmp"
  mkdir -p "$DENO_DIR_BIN"
  install -m 0755 "$tmp/deno" "$DENO_DIR_BIN/deno"
  export PATH="$DENO_DIR_BIN:$PATH"
  [ "$(deno --version | head -1 | awk '{print $2}')" = "$DENO_VERSION" ] || die "deno $DENO_VERSION not first in PATH"
  log "deno installed: $DENO_DIR_BIN/deno"
fi

case ":$PATH:" in
  *":$DENO_DIR_BIN:"*) ;;
  *) warn "$DENO_DIR_BIN is not in your PATH. setup.sh only needs it for this run; to keep deno, add to your shell rc:
     export PATH=\"$DENO_DIR_BIN:\$PATH\"" ;;
esac

log "prerequisites OK, running setup.sh"
exec "$REPO_ROOT/scripts/setup.sh" "$@"
