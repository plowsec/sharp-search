#!/usr/bin/env bash
# Installs the system-level prerequisites for the non-Docker sharp-search setup:
#   git, curl, ca-certificates, unzip (apt), uv, deno (pinned version)
#
# Idempotent: safe to re-run. Installs into ~/.local/bin where possible, no sudo needed
# for uv/deno; sudo (password prompt is fine) is used only for missing apt packages.
#
# After this, run scripts/setup.sh to install sharp-search itself and register it with Pi.
set -euo pipefail

DENO_VERSION="${DENO_VERSION:-2.9.8}"  # same version as the Dockerfile's denoland/deno image
UV_INSTALLER="https://astral.sh/uv/install.sh"

log()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# --- sudo handling -----------------------------------------------------------
if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
elif sudo -n true 2>/dev/null; then
  SUDO="sudo"
else
  SUDO="sudo"  # will prompt for a password when actually needed
fi

# --- apt packages -------------------------------------------------------------
missing_pkgs=()
for pkg in git curl ca-certificates unzip; do
  dpkg -s "$pkg" >/dev/null 2>&1 || missing_pkgs+=("$pkg")
done
if [ "${#missing_pkgs[@]}" -gt 0 ]; then
  log "apt-get installing: ${missing_pkgs[*]}"
  if command -v apt-get >/dev/null 2>&1; then
    $SUDO apt-get update -qq && $SUDO apt-get install -y -qq "${missing_pkgs[@]}"
  else
    die "missing packages: ${missing_pkgs[*]} — install them with your package manager"
  fi
else
  log "apt packages present: git curl ca-certificates unzip"
fi

# --- uv ------------------------------------------------------------------------
if command -v uv >/dev/null 2>&1; then
  log "uv present: $(uv --version)"
else
  log "installing uv"
  curl -LsSf "$UV_INSTALLER" | sh
  # The installer puts uv in ~/.local/bin (or ~/.cargo/bin).
  export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
  command -v uv >/dev/null 2>&1 || die "uv installed but not found in PATH — re-login or check PATH"
  log "uv installed: $(uv --version)"
fi

# --- deno ----------------------------------------------------------------------
deno_ok=0
if command -v deno >/dev/null 2>&1; then
  have="$(deno --version 2>/dev/null | head -1 | awk '{print $2}')"
  [ "$have" = "$DENO_VERSION" ] && deno_ok=1
  [ "$deno_ok" -eq 1 ] && log "deno present: $have" || warn "deno $have found, installing pinned $DENO_VERSION"
fi
if [ "$deno_ok" -eq 0 ]; then
  case "$(uname -m)" in
    x86_64)  deno_arch="x86_64" ;;
    aarch64) deno_arch="aarch64" ;;
    *) die "unsupported architecture: $(uname -m)" ;;
  esac
  log "installing deno $DENO_VERSION ($deno_arch)"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL -o "$tmp/deno.zip" \
    "https://github.com/denoland/deno/releases/download/v${DENO_VERSION}/deno-${deno_arch}-unknown-linux-gnu.zip"
  unzip -o -q "$tmp/deno.zip" -d "$tmp"
  if [ "$(id -u)" -eq 0 ]; then
    install -m 0755 "$tmp/deno" /usr/local/bin/deno
  else
    mkdir -p "$HOME/.local/bin"
    install -m 0755 "$tmp/deno" "$HOME/.local/bin/deno"
  fi
  export PATH="$HOME/.local/bin:$PATH"
  command -v deno >/dev/null 2>&1 || die "deno installed but not found in PATH"
  deno --version | head -1
fi

# --- PATH hint -------------------------------------------------------------------
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) warn "$HOME/.local/bin is not in your PATH. Add this to your shell rc:
     export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
esac

log "system prerequisites OK"
