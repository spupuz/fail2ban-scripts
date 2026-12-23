#!/bin/bash
# Fail2Ban-Scripts automatic installer
# Installs the scripts into a fail2ban data directory with config.local setup
# Supporta path personalizzato via parametro --dest o variabile d'ambiente FAIL2BAN_DATA_DIR
set -euo pipefail

REPO="spupuz/fail2ban-scripts"
FORCE=0

usage() {
  cat <<'USAGE'
Usage:
  install.sh [--dest DIR] [--force]
  install.sh -h|--help

Options:
  --dest DIR    Install into DIR/fail2ban-scripts (overrides FAIL2BAN_DATA_DIR)
  --force       Skip auto-update check and proceed with installation
  -h, --help    Show this help message
USAGE
  exit "${1:-0}"
}

# Parse arguments
DEST_DIR=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dest) DEST_DIR="${2:?--dest requires a path}"; shift 2 ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage 0 ;;
    *) echo "Unknown option: $1" >&2; usage 1 ;;
  esac
done

# Validate --dest directory exists if provided
if [[ -n "$DEST_DIR" && ! -d "$DEST_DIR" ]]; then
  echo "ERROR: --dest directory '$DEST_DIR' does not exist or is not a directory" >&2
  exit 1
fi

# Determine installation directory: --dest overrides FAIL2BAN_DATA_DIR default
if [[ -n "$DEST_DIR" ]]; then
  INSTALL_DIR="$(cd "$DEST_DIR" 2>/dev/null && pwd)"/fail2ban-scripts
else
  INSTALL_DIR="${FAIL2BAN_DATA_DIR:-/data}/fail2ban-scripts"
fi

echo "📦 Fail2Ban-Scripts installer"
echo "=============================="

# Create installation directory
mkdir -p "$INSTALL_DIR/scripts"
cd "$INSTALL_DIR"

# Download and extract the latest release
LATEST_TAG=$(curl -fsSL --max-time 15 -H "Accept: application/vnd.github+json" "https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null |
  python3 -c 'import json,sys; tag=json.load(sys.stdin).get("tag_name",""); print(tag if tag and tag.strip().startswith("v") and __import__("re").match(r"^v?[0-9]+\.[0-9]+\.[0-9]+$", tag) else "v0.0.1")' 2>/dev/null || echo "v0.0.1")
echo "  Latest version: $LATEST_TAG"

if [[ "$FORCE" -ne 1 && "$LATEST_TAG" == "v0.0.1" ]]; then
  echo "  ⚠️  Could not determine latest version, proceeding anyway (--force mode)"
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Download the release archive
curl -fsSL --max-time 60 "https://github.com/$REPO/archive/$LATEST_TAG.tar.gz" -o "$TMP_DIR/fail2ban-scripts.tar.gz"

# Extract scripts (only the scripts directory and VERSION)
mkdir -p "$TMP_DIR/fail2ban-scripts-root"
tar -xzf "$TMP_DIR/fail2ban-scripts.tar.gz" -C "$TMP_DIR/fail2ban-scripts-root"

# Copy scripts to installation directory
cp -r "$TMP_DIR/fail2ban-scripts-root/fail2ban-scripts-$LATEST_TAG/scripts/"* scripts/
cp "$TMP_DIR/fail2ban-scripts-root/fail2ban-scripts-$LATEST_TAG/VERSION" .

# Set executable permissions on the deployed scripts.
# Use explicit 750 (u+rwx, g+rx, o+rx) instead of `chmod +x`: the latter also
# adds the execute bit to group and others, widening the tight modes (0750)
# that fail2ban expects on its action scripts.
chmod 750 scripts/*.sh

# Setup config.local from example if it doesn't exist
CONFIG_LOCAL="$INSTALL_DIR/config.local"
if [[ ! -f "$CONFIG_LOCAL" ]]; then
  echo "  Creating config.local from example..."
  cp config.local.example "$CONFIG_LOCAL"
  chmod 600 "$CONFIG_LOCAL"
  echo "  ⚠️  Remember to edit $CONFIG_LOCAL with your real secrets!"
fi

echo ""
echo "✅ Installation complete!"
echo "  Directory: $INSTALL_DIR"
echo ""
if [[ -n "$DEST_DIR" ]]; then
  echo "ℹ️  Installed at custom path: $DEST_DIR"
  echo "   Auto-updates will use this directory with: scripts/version_check.sh --dest $DEST_DIR"
fi
cat_nl() { printf '\n%s\n' "$1"; }
cat_nl ""
cat_nl "Next steps:"
cat_nl "  1. Edit $CONFIG_LOCAL with your Telegram bot tokens and chat IDs"
cat_nl "  2. Configure ALLOWED_DOMAINS/ALLOWED_HOSTS as needed"
cat_nl "  3. Verify auto-update: scripts/version_check.sh --dest $INSTALL_DIR"
cat_nl "  4. Reload fail2ban: fail2ban-client reload"
