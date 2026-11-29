#!/bin/bash
# Regression test for the temp-file handling of install.sh.
#
# install.sh downloads the release archive and extracts it under a temporary
# directory. The original implementation used predictable names
# ("$TMP_DIR/fail2ban-scripts.tar.gz", "$TMP_DIR/fail2ban-scripts-root"):
# even though the parent directory came from mktemp -d, a predictable child
# path can be pre-created by a local attacker (or left behind by a previous
# interrupted run) and is then followed, which lets an attacker control the
# archive that gets extracted and the directory that receives the scripts.
#
# The hardened version derives every child path with mktemp (randomized names)
# and no longer trusts the archive filename to contain $LATEST_TAG: the
# extracted release directory is discovered with find.
#
# This test extracts the download/extract section of install.sh and runs it
# against a locally built archive with a curl stub, then checks that the
# scripts and VERSION land in the expected place.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

fail=0
TMP="$(mktemp -d /tmp/opencode/fail2ban-install-test.XXXXXX 2>/dev/null || mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# --- build a fake release archive -----------------------------------------
TAG="v9.9.9"
REL_SRC="$TMP/relsrc/fail2ban-scripts-$TAG"
mkdir -p "$REL_SRC/scripts"
printf '#!/bin/bash\necho deploy\n' > "$REL_SRC/scripts/deploy.sh"
printf '#!/bin/bash\necho telegram\n' > "$REL_SRC/scripts/fail2ban-telegram.sh"
printf '9.9.9\n' > "$REL_SRC/VERSION"
ARCHIVE="$TMP/release.tar.gz"
tar -czf "$ARCHIVE" -C "$TMP/relsrc" "fail2ban-scripts-$TAG"

# --- curl stub: copies the local archive to the -o target ------------------
STUB_BIN="$TMP/bin"
mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/curl" <<EOF
#!/bin/sh
out=""
while [ \$# -gt 0 ]; do
  case "\$1" in
    -o) out="\$2"; shift 2 ;;
    *) shift ;;
  esac
done
[ -n "\$out" ] || exit 1
cp "$ARCHIVE" "\$out"
EOF
chmod +x "$STUB_BIN/curl"

# --- extract the download/extract block from install.sh --------------------
# Everything from "TMP_DIR=" up to (excluding) the first chmod line.
SECTION="$TMP/section.sh"
awk '
  /^TMP_DIR=/ { inside = 1 }
  inside && /^chmod / { exit }
  inside { print }
' install.sh > "$SECTION"

if [[ ! -s "$SECTION" ]]; then
  echo "FAIL could not extract the download/extract section of install.sh"
  exit 1
fi

# The hardened section must use randomized child paths, never a predictable
# "$TMP_DIR/fail2ban-scripts.tar.gz" / *-root path.
if grep -qE '(^|[ "/])\$TMP_DIR/fail2ban-scripts(-root)?(\.tar\.gz|/|")' "$SECTION"; then
  echo "FAIL install.sh still uses a predictable child path under TMP_DIR"
  grep -nE '\$TMP_DIR/fail2ban-scripts' "$SECTION"
  fail=1
else
  echo "OK   install.sh no longer uses predictable child paths under TMP_DIR"
fi
if ! grep -q 'mktemp' "$SECTION"; then
  echo "FAIL the section does not build its child paths with mktemp"
  fail=1
fi

# --- run the section in a scratch install dir -----------------------------
INSTALL_DIR="$TMP/install"
mkdir -p "$INSTALL_DIR/scripts"
RUN="$TMP/run.sh"
{
  echo 'set -euo pipefail'
  echo 'REPO="example/fail2ban-scripts"'
  echo "LATEST_TAG=\"$TAG\""
  echo "TMP_DIR=\"\$(mktemp -d)\""
  echo "cd \"$INSTALL_DIR\""
  # shellcheck disable=SC2005
  sed 's/^TMP_DIR=.*//' "$SECTION"
} > "$RUN"

if ! PATH="$STUB_BIN:$PATH" bash "$RUN" >"$TMP/run.log" 2>&1; then
  echo "FAIL running the install.sh section failed"
  sed 's/^/     | /' "$TMP/run.log"
  fail=1
fi

if [[ -f "$INSTALL_DIR/scripts/deploy.sh" && -f "$INSTALL_DIR/scripts/fail2ban-telegram.sh" ]]; then
  echo "OK   the release scripts were copied into scripts/"
else
  echo "FAIL the release scripts were not copied into scripts/"
  ls -R "$INSTALL_DIR" 2>/dev/null | sed 's/^/     | /'
  fail=1
fi
if [[ "$(cat "$INSTALL_DIR/VERSION" 2>/dev/null)" == "9.9.9" ]]; then
  echo "OK   VERSION was copied from the extracted release"
else
  echo "FAIL VERSION was not copied from the extracted release"
  fail=1
fi

# --- a tag mismatch must still be handled by discovery, not by the name ----
# Rename the top directory inside the archive so it does NOT match the tag:
# the hardened section must still find it via the fail2ban-scripts-* glob.
BADSRC="$TMP/badsrc/fail2ban-scripts-unexpected"
mkdir -p "$BADSRC/scripts"
printf '#!/bin/bash\necho deploy\n' > "$BADSRC/scripts/deploy.sh"
printf '9.9.9\n' > "$BADSRC/VERSION"
ARCHIVE="$TMP/bad.tar.gz"
tar -czf "$ARCHIVE" -C "$TMP/badsrc" "fail2ban-scripts-unexpected"

INSTALL_DIR2="$TMP/install2"
mkdir -p "$INSTALL_DIR2/scripts"
RUN2="$TMP/run2.sh"
{
  echo 'set -euo pipefail'
  echo 'REPO="example/fail2ban-scripts"'
  echo "LATEST_TAG=\"$TAG\""
  echo "TMP_DIR=\"\$(mktemp -d)\""
  echo "cd \"$INSTALL_DIR2\""
  sed 's/^TMP_DIR=.*//' "$SECTION"
} > "$RUN2"

if PATH="$STUB_BIN:$PATH" bash "$RUN2" >"$TMP/run2.log" 2>&1 \
   && [[ -f "$INSTALL_DIR2/scripts/deploy.sh" ]]; then
  echo "OK   discovery finds the release dir even if its name differs from the tag"
else
  echo "FAIL discovery did not find the release dir when the name differs from the tag"
  sed 's/^/     | /' "$TMP/run2.log"
  fail=1
fi

if [[ "$fail" -eq 0 ]]; then
  echo "install.sh temp-path checks passed."
else
  echo "install.sh temp-path checks FAILED."
fi
exit "$fail"
