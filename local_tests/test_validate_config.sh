#!/bin/bash
# Regression test for scripts/validate_config.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

fail=0
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# --- helper: create a test config.local ---
make_config() {
  local file="$1"
  shift
  printf '%s\n' "$@" > "$file"
}

# --- 1. missing required secrets ---
echo "=== test 1: missing required secrets ==="
make_config "$TMP/missing.conf" \
  "TELEGRAM_BOT_TOKEN_NOTIFY=123456:token" \
  "TELEGRAM_CHAT_ID_NOTIFY=123456" \
  "# missing TELEGRAM_BOT_TOKEN_IGNOREHOST" \
  "TELEGRAM_CHAT_ID_IGNOREHOST=123456" \
  "FAIL2BAN_UI_CALLBACK_SECRET=__CALLBACK_SECRET__"

output="$(bash scripts/validate_config.sh --secrets "$TMP/missing.conf" --quiet 2>&1 || true)"
if echo "$output" | grep -q "required secret.*TELEGRAM_BOT_TOKEN_IGNOREHOST.*missing"; then
  echo "  OK   missing secret detected"
else
  echo "  FAIL missing secret not detected"
  fail=1
fi

# --- 2. placeholder values ---
echo "=== test 2: placeholder values ==="
make_config "$TMP/placeholder.conf" \
  "TELEGRAM_BOT_TOKEN_NOTIFY=__TELEGRAM_BOT_TOKEN_NOTIFY__" \
  "TELEGRAM_CHAT_ID_NOTIFY=123456" \
  "TELEGRAM_BOT_TOKEN_IGNOREHOST=123456:token" \
  "TELEGRAM_CHAT_ID_IGNOREHOST=123456" \
  "FAIL2BAN_UI_CALLBACK_SECRET=__CALLBACK_SECRET__"

output="$(bash scripts/validate_config.sh --secrets "$TMP/placeholder.conf" --quiet 2>&1 || true)"
if echo "$output" | grep -q "still has placeholder value"; then
  echo "  OK   placeholder detected"
else
  echo "  FAIL placeholder not detected"
  fail=1
fi

# --- 3. placeholder with 'placeholder' prefix ---
echo "=== test 3: placeholder prefix ==="
make_config "$TMP/placeholder2.conf" \
  "TELEGRAM_BOT_TOKEN_NOTIFY=placeholder.duckdns.org" \
  "TELEGRAM_CHAT_ID_NOTIFY=123456" \
  "TELEGRAM_BOT_TOKEN_IGNOREHOST=123456:token" \
  "TELEGRAM_CHAT_ID_IGNOREHOST=123456" \
  "FAIL2BAN_UI_CALLBACK_SECRET=__CALLBACK_SECRET__"

output="$(bash scripts/validate_config.sh --secrets "$TMP/placeholder2.conf" --quiet 2>&1 || true)"
if echo "$output" | grep -q "still has placeholder value"; then
  echo "  OK   placeholder prefix detected"
else
  echo "  FAIL placeholder prefix not detected"
  fail=1
fi

# --- 4. valid config ---
echo "=== test 4: valid config ==="
make_config "$TMP/valid.conf" \
  "TELEGRAM_BOT_TOKEN_NOTIFY=123456:token" \
  "TELEGRAM_CHAT_ID_NOTIFY=123456" \
  "TELEGRAM_BOT_TOKEN_IGNOREHOST=123456:token" \
  "TELEGRAM_CHAT_ID_IGNOREHOST=123456" \
  "FAIL2BAN_UI_CALLBACK_SECRET=__CALLBACK_SECRET__" \
  "AUTO_UPDATE_ENABLED=true" \
  "AUTO_UPDATE_CHECK_INTERVAL_HOURS=24" \
  "LOG_ROTATE_ENABLED=true" \
  "LOG_ROTATE_MAX_AGE=7" \
  "LOG_ROTATE_MAX_SIZE=500" \
  "ALLOWED_DOMAINS=['example.com']" \
  "ALLOWED_HOSTS=['.isp.it']"

if bash scripts/validate_config.sh --secrets "$TMP/valid.conf" --quiet >/dev/null 2>&1; then
  echo "  OK   valid config passes"
else
  echo "  FAIL valid config rejected"
  fail=1
fi

# --- 5. invalid boolean ---
echo "=== test 5: invalid boolean ==="
make_config "$TMP/bad_bool.conf" \
  "TELEGRAM_BOT_TOKEN_NOTIFY=123456:token" \
  "TELEGRAM_CHAT_ID_NOTIFY=123456" \
  "TELEGRAM_BOT_TOKEN_IGNOREHOST=123456:token" \
  "TELEGRAM_CHAT_ID_IGNOREHOST=123456" \
  "FAIL2BAN_UI_CALLBACK_SECRET=__CALLBACK_SECRET__" \
  "AUTO_UPDATE_ENABLED=maybe"

output="$(bash scripts/validate_config.sh --secrets "$TMP/bad_bool.conf" --quiet 2>&1 || true)"
if echo "$output" | grep -q "AUTO_UPDATE_ENABLED.*must be true"; then
  echo "  OK   invalid boolean detected"
else
  echo "  FAIL invalid boolean not detected"
  fail=1
fi

# --- 6. invalid integer ---
echo "=== test 6: invalid integer ==="
make_config "$TMP/bad_int.conf" \
  "TELEGRAM_BOT_TOKEN_NOTIFY=123456:token" \
  "TELEGRAM_CHAT_ID_NOTIFY=123456" \
  "TELEGRAM_BOT_TOKEN_IGNOREHOST=123456:token" \
  "TELEGRAM_CHAT_ID_IGNOREHOST=123456" \
  "FAIL2BAN_UI_CALLBACK_SECRET=__CALLBACK_SECRET__" \
  "LOG_ROTATE_MAX_AGE=not-a-number"

output="$(bash scripts/validate_config.sh --secrets "$TMP/bad_int.conf" --quiet 2>&1 || true)"
if echo "$output" | grep -q "LOG_ROTATE_MAX_AGE.*positive integer"; then
  echo "  OK   invalid integer detected"
else
  echo "  FAIL invalid integer not detected"
  fail=1
fi

# --- 7. invalid list ---
echo "=== test 7: invalid list ==="
make_config "$TMP/bad_list.conf" \
  "TELEGRAM_BOT_TOKEN_NOTIFY=123456:token" \
  "TELEGRAM_CHAT_ID_NOTIFY=123456" \
  "TELEGRAM_BOT_TOKEN_IGNOREHOST=123456:token" \
  "TELEGRAM_CHAT_ID_IGNOREHOST=123456" \
  "FAIL2BAN_UI_CALLBACK_SECRET=__CALLBACK_SECRET__" \
  "ALLOWED_DOMAINS=not-a-list"

output="$(bash scripts/validate_config.sh --secrets "$TMP/bad_list.conf" --quiet 2>&1 || true)"
if echo "$output" | grep -q "ALLOWED_DOMAINS.*Python-style list"; then
  echo "  OK   invalid list detected"
else
  echo "  FAIL invalid list not detected"
  fail=1
fi

# --- 8. unknown key (typo detection) ---
echo "=== test 8: unknown key ==="
make_config "$TMP/unknown.conf" \
  "TELEGRAM_BOT_TOKEN_NOTIFY=123456:token" \
  "TELEGRAM_CHAT_ID_NOTIFY=123456" \
  "TELEGRAM_BOT_TOKEN_IGNOREHOST=123456:token" \
  "TELEGRAM_CHAT_ID_IGNOREHOST=123456" \
  "FAIL2BAN_UI_CALLBACK_SECRET=__CALLBACK_SECRET__" \
  "TELEGAM_BOT_TOKEN_NOTIFY=typo"  # intentional typo

output="$(bash scripts/validate_config.sh --secrets "$TMP/unknown.conf" --quiet 2>&1 || true)"
if echo "$output" | grep -q "unknown key.*TELEGAM_BOT_TOKEN_NOTIFY"; then
  echo "  OK   unknown key (typo) detected"
else
  echo "  FAIL unknown key not detected"
  fail=1
fi

# --- 9. permissions warning ---
echo "=== test 9: permissions warning ==="
make_config "$TMP/perms.conf" \
  "TELEGRAM_BOT_TOKEN_NOTIFY=123456:token" \
  "TELEGRAM_CHAT_ID_NOTIFY=123456" \
  "TELEGRAM_BOT_TOKEN_IGNOREHOST=123456:token" \
  "TELEGRAM_CHAT_ID_IGNOREHOST=123456" \
  "FAIL2BAN_UI_CALLBACK_SECRET=__CALLBACK_SECRET__"
chmod 644 "$TMP/perms.conf"

output="$(bash scripts/validate_config.sh --secrets "$TMP/perms.conf" --quiet 2>&1 || true)"
if echo "$output" | grep -q "recommended mode is 600"; then
  echo "  OK   loose permissions warned"
else
  echo "  FAIL loose permissions not warned"
  fail=1
fi

# --- 10. empty list is valid ---
echo "=== test 10: empty list ==="
make_config "$TMP/empty_list.conf" \
  "TELEGRAM_BOT_TOKEN_NOTIFY=123456:token" \
  "TELEGRAM_CHAT_ID_NOTIFY=123456" \
  "TELEGRAM_BOT_TOKEN_IGNOREHOST=123456:token" \
  "TELEGRAM_CHAT_ID_IGNOREHOST=123456" \
  "FAIL2BAN_UI_CALLBACK_SECRET=__CALLBACK_SECRET__" \
  "ALLOWED_DOMAINS=[]"

if bash scripts/validate_config.sh --secrets "$TMP/empty_list.conf" --quiet >/dev/null 2>&1; then
  echo "  OK   empty list accepted"
else
  echo "  FAIL empty list rejected"
  fail=1
fi

# --- 11. list with string elements ---
echo "=== test 11: list with strings ==="
make_config "$TMP/list_str.conf" \
  "TELEGRAM_BOT_TOKEN_NOTIFY=123456:token" \
  "TELEGRAM_CHAT_ID_NOTIFY=123456" \
  "TELEGRAM_BOT_TOKEN_IGNOREHOST=123456:token" \
  "TELEGRAM_CHAT_ID_IGNOREHOST=123456" \
  "FAIL2BAN_UI_CALLBACK_SECRET=__CALLBACK_SECRET__" \
  "ALLOWED_DOMAINS=['home.example.org', 'vpn.example.net']"

if bash scripts/validate_config.sh --secrets "$TMP/list_str.conf" --quiet >/dev/null 2>&1; then
  echo "  OK   list with strings accepted"
else
  echo "  FAIL list with strings rejected"
  fail=1
fi

if [[ $fail -eq 0 ]]; then
  echo
  echo "✅ validate_config.sh tests passed."
  exit 0
fi

echo
echo "❌ validate_config.sh tests failed."
exit 1