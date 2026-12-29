#!/bin/bash
# Validate config.local for completeness and correctness.
# Checks required secrets, format, and common misconfigurations.
#
# Usage:
#   scripts/validate_config.sh               # validate ./config.local
#   scripts/validate_config.sh --secrets FILE  # validate a specific file
#   scripts/validate_config.sh --quiet         # silent unless errors
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_FILE="$REPO_ROOT/config.local"
QUIET=0

usage() {
  sed -n '2,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --secrets) CONFIG_FILE="${2:?--secrets requires a path}"; shift 2 ;;
    --quiet) QUIET=1; shift ;;
    -h|--help) usage 0 ;;
    *) echo "Unknown option: $1" >&2; usage 1 ;;
  esac
done

say()  { [[ "$QUIET" -eq 1 ]] || printf '%s\n' "$*"; }
warn() { printf 'WARN  %s\n' "$*" >&2; }
fail() { printf 'ERROR %s\n' "$*" >&2; }

# Read a value from a KEY=VALUE file. Prints the value or empty.
read_setting() { # $1 = file, $2 = key
  local file="$1" key="$2" value=""
  [[ -f "$file" ]] || { printf '%s' ""; return 0; }
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" == "$key="* ]] || continue
    value="${line#*=}"
    value="${value//[[:space:]]/}"
  done < "$file"
  printf '%s' "$value"
}

# Required secret keys (must be present and not placeholders)
REQUIRED_SECRETS=(
  TELEGRAM_BOT_TOKEN_NOTIFY
  TELEGRAM_CHAT_ID_NOTIFY
  TELEGRAM_BOT_TOKEN_IGNOREHOST
  TELEGRAM_CHAT_ID_IGNOREHOST
  FAIL2BAN_UI_CALLBACK_SECRET
)

# Optional settings with validation rules
# Format: key:validator_function:error_message
OPTIONAL_SETTINGS=(
  "AUTO_UPDATE_ENABLED:validate_boolean:must be true/false/yes/no/on/off/1/0"
  "AUTO_UPDATE_CHECK_INTERVAL_HOURS:validate_positive_int:must be a positive integer"
  "LOG_ROTATE_ENABLED:validate_boolean:must be true/false/yes/no/on/off/1/0"
  "LOG_ROTATE_MAX_AGE:validate_positive_int:must be a positive integer"
  "LOG_ROTATE_MAX_SIZE:validate_positive_int:must be a positive integer"
  "ALLOWED_DOMAINS:validate_list:must be a Python-style list literal"
  "ALLOWED_HOSTS:validate_list:must be a Python-style list literal"
)

validate_boolean() {
  local value="$1"
  case "${value,,}" in
    true|false|yes|no|on|off|1|0) return 0 ;;
    *) return 1 ;;
  esac
}

validate_positive_int() {
  local value="$1"
  [[ "$value" =~ ^[1-9][0-9]*$ ]]
}

validate_list() {
  local value="$1"
  # Use Python to validate list literal (same as ignorehost.sh parser).
  # Single python3 invocation replaces two python3 processes plus a grep
  # subprocess, cutting process creation overhead on every call.
  python3 -c "import ast, sys; v=ast.literal_eval(sys.argv[1]); sys.exit(0 if isinstance(v, list) else 1)" "$value" 2>/dev/null
}

# Check if value is still a placeholder
is_placeholder() {
  local value="$1" key="$2"
  [[ "$value" == "__${key}__" ]] || [[ "$value" == "placeholder"* ]]
}

main() {
  local errors=0 warnings=0

  # 🛡️ Sentinel Security Fix: Refuse to load a symlinked config file (CWE-59)
  # to prevent arbitrary file read/overwrite via a symlink pointing at a
  # secret-bearing file outside the repository.
  if [[ -L "$CONFIG_FILE" ]]; then
    fail "CONFIG_FILE must not be a symlink: $CONFIG_FILE"
    return 1
  fi
  say "Validating config: $CONFIG_FILE"
  [[ -f "$CONFIG_FILE" ]] || { fail "config file not found: $CONFIG_FILE"; return 1; }

  # Check permissions
  local mode
  mode="$(stat -c '%a' "$CONFIG_FILE" 2>/dev/null || echo '')"
  if [[ -n "$mode" && "$mode" != "600" && "$mode" != "400" && "$mode" != "700" ]]; then
    warn "config file $CONFIG_FILE has mode $mode; recommended mode is 600"
    ((++warnings))
  fi

  # Validate required secrets
  for key in "${REQUIRED_SECRETS[@]}"; do
    local value
    value="$(read_setting "$CONFIG_FILE" "$key")"
    if [[ -z "$value" ]]; then
      fail "required secret '$key' is missing"
      ((++errors))
    elif is_placeholder "$value" "$key"; then
      fail "required secret '$key' still has placeholder value"
      ((++errors))
    else
      say "  OK   $key (${#value} chars)"
    fi
  done

  # Validate optional settings
  for entry in "${OPTIONAL_SETTINGS[@]}"; do
    IFS=':' read -r key validator msg <<< "$entry"
    local value
    value="$(read_setting "$CONFIG_FILE" "$key")"
    if [[ -n "$value" ]]; then
      if ! "$validator" "$value"; then
        fail "$key: $msg (got '$value')"
        ((++errors))
      elif is_placeholder "$value" "$key"; then
        warn "$key still has placeholder value"
        ((++warnings))
      else
        say "  OK   $key = $value"
      fi
    else
      say "  (unset) $key"
    fi
  done

  # Check for unknown keys (typos)
  local known_keys=()
  for key in "${REQUIRED_SECRETS[@]}"; do known_keys+=("$key"); done
  for entry in "${OPTIONAL_SETTINGS[@]}"; do
    IFS=':' read -r key _ <<< "$entry"
    known_keys+=("$key")
  done

  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" || "$line" == \#* ]] && continue
    local key="${line%%=*}"
    key="${key//[[:space:]]/}"
    [[ -z "$key" ]] && continue
    local known=0
    for k in "${known_keys[@]}"; do
      [[ "$k" == "$key" ]] && { known=1; break; }
    done
    if [[ "$known" -eq 0 ]]; then
      warn "unknown key in config: '$key' (possible typo?)"
      ((++warnings))
    fi
  done < "$CONFIG_FILE"

  # Summary
  if [[ $errors -gt 0 ]]; then
    fail "Validation failed: $errors error(s), $warnings warning(s)"
    return 1
  elif [[ $warnings -gt 0 ]]; then
    warn "Validation passed with $warnings warning(s)"
    return 0
  else
    say "Validation passed: all required secrets present, all settings valid"
    return 0
  fi
}

main "$@"