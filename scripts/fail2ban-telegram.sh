#!/bin/bash

# Sends fancy formatted messages using Telegram
# to alert webmaster of banning with enhanced visual presentation.

# Require one argument, one of the following
# start
# stop
# ban
# unban
# Optional second argument: Ip for ban/unban

# Telegram Bot Credentials
# Secrets are injected at deploy time by scripts/deploy.sh from config.local
API_TOKEN="__TELEGRAM_BOT_TOKEN_NOTIFY__"
CHAT_ID="__TELEGRAM_CHAT_ID_NOTIFY__"
TELEGRAM_URL="https://api.telegram.org/bot${API_TOKEN}/sendMessage"

# Emojis for different actions
EMOJI_START="🚀"
EMOJI_STOP="🛑"
EMOJI_BAN="⛔"
EMOJI_UNBAN="✅"
EMOJI_INFO="ℹ️"
EMOJI_WARNING="⚠️"
EMOJI_ERROR="❌"
EMOJI_LOCATION="📍"
EMOJI_NETWORK="🌐"

# Display usage information
function show_usage {
  local exit_code="${1:-1}"
  echo "Usage: $0 {start|stop|ban|unban} [ip]"
  echo "Send formatted Fail2Ban notifications to Telegram."
  echo ""
  echo "Actions:"
  echo "  start          Notify that Fail2Ban started"
  echo "  stop           Notify that Fail2Ban stopped"
  echo "  ban <ip>       Notify that an IP was banned"
  echo "  unban <ip>     Notify that an IP was unbanned"
  echo ""
  echo "Options:"
  echo "  -h, --help     Show this help message"
  exit "$exit_code"
}

# Validate that $1 is a real IP address using the same strict parser the
# top-level argument check uses (python3 ipaddress). The previous bash regex
# (^[0-9a-fA-F:.]+$) also accepted malformed values such as leading-zero
# octets ("01.2.3.4") and "1.2.3.04", which then reached the DNS resolver and
# the ipapi.co URL — a malformed value must never leave the process.
# Defense in depth: also reject leading zeros in IPv4 octets at bash level
# to ensure consistent behavior across Python versions.
function is_valid_ip {
  local ip="$1"
  
  # First check: reject leading zeros in IPv4 octets (defense in depth)
  # IPv4 format: four octets separated by dots
  if [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    # Check each octet for leading zeros (but allow single "0")
    IFS='.' read -r o1 o2 o3 o4 <<< "$ip"
    for octet in "$o1" "$o2" "$o3" "$o4"; do
      if [[ ${#octet} -gt 1 && ${octet:0:1} == "0" ]]; then
        return 1  # Reject leading zero
      fi
      # Also check range 0-255
      if (( octet > 255 )); then
        return 1
      fi
    done
  fi
  
  # Then use python's strict ipaddress parser
  python3 -c "import ipaddress,sys; ipaddress.ip_address(sys.argv[1])" "$ip" 2>/dev/null
}

# Return success (0) when $1 is a public (globally routable) IP address.
# Non-public addresses (private, loopback, link-local, reserved, multicast)
# return failure (1). This is the single source of truth for "is this IP
# safe to resolve / geo-locate" so the check is not duplicated inline.
function is_public_ip {
  # ipaddress.ip_address raises ValueError for invalid IPs (caught by is_valid_ip first).
  # is_private/is_loopback/is_link_local/is_reserved/is_multicast are True for non-public IPs.
  # We want to return 0 (success) for PUBLIC IPs, so we invert the condition.
  python3 -c "import ipaddress,sys; a=ipaddress.ip_address(sys.argv[1]); raise SystemExit(1 if (a.is_private or a.is_loopback or a.is_link_local or a.is_reserved or a.is_multicast) else 0)" "$1" 2>/dev/null
}

# Perform reverse DNS lookup
function reverse_dns_lookup {
  # Only perform the lookup for a validated IP address to avoid injection.
  if ! is_valid_ip "$1"; then
    echo "Not available"
    return 0
  fi
  # Sentinel: do not resolve (or leak) hostnames for non-public addresses.
  if ! is_public_ip "$1"; then
    echo "Not available"
    return 0
  fi
  python3 -c "import socket, sys; socket.setdefaulttimeout(10); print(socket.gethostbyaddr(sys.argv[1])[0])" "$1" 2>/dev/null || echo "Not available"
}

# Get geographical location
function get_geo_location {
  # Only query the geo API for a validated IP address to avoid SSRF / injection.
  # Use the strict ipaddress parser (rejects leading-zero octets, ports, and
  # any non-IP value) before building the ipapi.co URL.
  if ! is_valid_ip "$1"; then
    echo "Not available"
    return 0
  fi
  # Reject non-public addresses: never query the geo API for private,
  # loopback, link-local, reserved or multicast ranges.
  if ! is_public_ip "$1"; then
    echo "Not available"
    return 0
  fi
  python3 -c "import urllib.request, json, sys; data = json.loads(urllib.request.urlopen('https://ipapi.co/' + sys.argv[1] + '/json/', timeout=10).read()); parts = [str(data.get(k) or '').strip() for k in ('city','region','country_name')]; parts = [p for p in parts if p and p.lower() != 'none']; print(', '.join(parts) if parts else 'Not available')" "$1" 2>/dev/null || echo "Not available"
}

# Get current timestamp
function get_timestamp {
  date '+%Y-%m-%d %H:%M:%S %Z'
}

# Version of the deployed scripts, shown in every message: it tells which
# release is running (and therefore whether the automatic update has already
# been applied). The file is looked up in the fail2ban data directory and,
# as a fallback, next to the scripts themselves.
function get_scripts_version {
  local version_file=""
  if [[ -n "${FAIL2BAN_DATA_DIR:-}" && -f "$FAIL2BAN_DATA_DIR/VERSION" ]]; then
    version_file="$FAIL2BAN_DATA_DIR/VERSION"
  fi
  if [[ -z "$version_file" ]]; then
    version_file="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/VERSION"
  fi
  local version="unknown"
  if [[ -f "$version_file" ]]; then
    read -r version < "$version_file" 2>/dev/null || true
    version="${version//[[:space:]]/}"
    [[ -n "$version" ]] || version="unknown"
  fi
  printf '%s' "$version"
}

# Bolt: Cache hostname and script version at module load to avoid repeated
# subprocess calls (hostname) and filesystem reads (VERSION file) in
# format_message(), which is called for every notification.
CACHED_HOSTNAME=$(hostname)
CACHED_SCRIPTS_VERSION=$(get_scripts_version)

# Format message with better presentation
function format_message {
  local action="$1"
  local ip="$2"
  local reverse_dns="$3"
  local geo_location="$4"
  
  local timestamp=$(get_timestamp)
  local raw_hostname=$CACHED_HOSTNAME
  local scripts_version=$CACHED_SCRIPTS_VERSION

  # Escape user/host-controlled values to prevent HTML injection
  local safe_hostname=$(escape_html "$raw_hostname")

  case "$action" in
    "start")
      echo -e "<b>${EMOJI_START} Fail2ban Service Started</b>\n\n"\
              "<b>🖥️  Server:</b> ${safe_hostname}\n"\
              "<b>🕐 Time:</b> ${timestamp}\n"\
              "<b>📦 Scripts version:</b> ${scripts_version}\n"\
              "<b>📝 Status:</b> Service has been started successfully"
      ;;
    "stop")
      echo -e "<b>${EMOJI_STOP} Fail2ban Service Stopped</b>\n\n"\
              "<b>🖥️  Server:</b> ${safe_hostname}\n"\
              "<b>🕐 Time:</b> ${timestamp}\n"\
              "<b>📦 Scripts version:</b> ${scripts_version}\n"\
              "<b>📝 Status:</b> Service has been stopped"
      ;;
    "ban")
      echo -e "<b>${EMOJI_BAN} IP Address Banned</b>\n\n"\
              "<b>🖥️  Server:</b> ${safe_hostname}\n"\
              "<b>🕐 Time:</b> ${timestamp}\n"\
              "<b>📦 Scripts version:</b> ${scripts_version}\n"\
              "<b>🆔 IP:</b> ${ip}\n"\
              "<b>🌐 Reverse DNS:</b> ${reverse_dns}\n"\
              "<b>📍 Location:</b> ${geo_location}"
      ;;
    "unban")
      echo -e "<b>${EMOJI_UNBAN} IP Address Unbanned</b>\n\n"\
              "<b>🖥️  Server:</b> ${safe_hostname}\n"\
              "<b>🕐 Time:</b> ${timestamp}\n"\
              "<b>📦 Scripts version:</b> ${scripts_version}\n"\
              "<b>🆔 IP:</b> ${ip}\n"\
              "<b>🌐 Reverse DNS:</b> ${reverse_dns}\n"\
              "<b>📍 Location:</b> ${geo_location}"
      ;;
  esac
}

# Escape HTML special characters for Telegram's HTML parse_mode
function escape_html {
  local val="$1"
  # Bolt: Use pure Bash string replacement to avoid spawning sed and subshells,
  # significantly improving performance by eliminating process creation overhead.
  val="${val//&/&amp;}"
  val="${val//</&lt;}"
  val="${val//>/&gt;}"
  val="${val//\"/&quot;}"
  printf '%s' "$val"
}

# Send notification with enhanced formatting
function send_msg {
  local action="$1"
  local ip="$2"
  
  local reverse_dns="Not checked"
  local geo_location="Not checked"
  # Sentinel: declare temp file variables at function scope so they can be
  # cleaned up on all return paths (the RETURN trap bug caused unbound variable
  # errors when the caller returned because the trap fired again with stale locals).
  local dns_tmp=""
  local geo_tmp=""
  
  # Get additional info for ban/unban actions
  if [[ "$action" == "ban" || "$action" == "unban" ]] && [ -n "$ip" ]; then
    # Bolt: Execute DNS lookup and GeoIP requests concurrently using background jobs
    # to avoid sequential blocking, reducing execution latency.
    dns_tmp=$(mktemp)
    geo_tmp=$(mktemp)

    reverse_dns_lookup "$ip" > "$dns_tmp" &
    local dns_pid=$!

    get_geo_location "$ip" > "$geo_tmp" &
    local geo_pid=$!

    wait $dns_pid
    wait $geo_pid

    # Bolt: Replace $(cat ...) with $(<...) to avoid spawning a subshell process
    reverse_dns=$(<"$dns_tmp")
    [[ -n "$reverse_dns" ]] || reverse_dns="Not available"

    geo_location=$(<"$geo_tmp")
    [[ -n "$geo_location" ]] || geo_location="Not available"

    rm -f "$dns_tmp" "$geo_tmp"
    dns_tmp=""
    geo_tmp=""
  fi
  
  # Escape user-controlled inputs to prevent HTML injection in Telegram message
  local safe_ip=$(escape_html "$ip")
  local safe_reverse_dns=$(escape_html "$reverse_dns")
  local safe_geo_location=$(escape_html "$geo_location")

  # Format the message
  local message=$(format_message "$action" "$safe_ip" "$safe_reverse_dns" "$safe_geo_location")
  
  # Send message via Telegram API
  # Bolt: Enforce a timeout to prevent Fail2Ban from blocking indefinitely
  # Sentinel: capture HTTP status separately from body so the success check
  # cannot be fooled by a "200" substring inside the response body.
  # Sentinel: TELEGRAM_URL embeds the bot token. A positional curl argument
  # is world-readable in ps and /proc/<pid>/cmdline, so any local user could
  # hijack the notify bot. Feed the URL through a stdin config (-K -).
  local body_file http_code curl_rc
  body_file=$(mktemp)
  http_code=$(curl --max-time 10 -s -X POST -K - \
    -d chat_id="$CHAT_ID" \
    --data-urlencode text="$message" \
    -d parse_mode="HTML" \
    -o "$body_file" \
    -w "%{http_code}" <<CURLCFG
url = "$TELEGRAM_URL"
CURLCFG
  )
  curl_rc=$?
  rm -f "$body_file"

  # Check if message was sent successfully
  if [[ $curl_rc -ne 0 || "$http_code" != "200" ]]; then
    # Explicit cleanup on error path (curl failed)
    rm -f "$dns_tmp" "$geo_tmp"
    echo "Error: Failed to send Telegram message. curl_rc=$curl_rc HTTP response code: $http_code" >&2
    return 1
  fi
  # Explicit cleanup on success path
  rm -f "$dns_tmp" "$geo_tmp"
  return 0
}

# Trigger the automatic update of the deployed scripts.
#
# The updater (scripts/version_check.sh) is started detached: it must never
# delay the notification nor keep the output pipe open (fail2ban waits for
# the output of the action). It is a no-op when:
#   - FAIL2BAN_DATA_DIR is not set (the scripts are not running inside the
#     deployed fail2ban data directory),
#   - the updater is missing,
#   - the auto-update is disabled or was already performed today.
function trigger_auto_update {
  local data_dir="${FAIL2BAN_DATA_DIR:-}"
  local updater
  [[ -n "$data_dir" ]] || return 0
  updater="$data_dir/scripts/version_check.sh"
  [[ -f "$updater" && -x "$updater" ]] || return 0
  nohup "$updater" --dest "$data_dir" --quiet >/dev/null 2>&1 &
  disown 2>/dev/null || true
  return 0
}

# Trigger the automatic log/backup rotation in the data directory.
#
# The rotator (scripts/log_rotate.sh) is started detached: it must never
# delay the notification nor keep the output pipe open. It is a no-op when:
#   - FAIL2BAN_DATA_DIR is not set (the scripts are not running inside the
#     deployed fail2ban data directory),
#   - the rotator is missing,
#   - the rotation is disabled (LOG_ROTATE_ENABLED=false in config.local).
function trigger_log_rotate {
  local data_dir="${FAIL2BAN_DATA_DIR:-}"
  local rotator
  [[ -n "$data_dir" ]] || return 0
  rotator="$data_dir/scripts/log_rotate.sh"
  [[ -f "$rotator" && -x "$rotator" ]] || return 0
  nohup "$rotator" --dest "$data_dir" --quiet >/dev/null 2>&1 &
  disown 2>/dev/null || true
  return 0
}

# Show help
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_usage 0
fi

# Check for script arguments
if [ $# -lt 1 ]; then
  show_usage
fi

# Validate IP address if provided (supports IPv4 and IPv6)
if [ -n "$2" ]; then
  if ! is_valid_ip "$2"; then
    echo "Error: Invalid IP address format" >&2
    exit 1
  fi
fi

# Take action depending on argument
status=0
case "$1" in
  "start")
    send_msg "start" || status=$?
    ;;
  "stop")
    send_msg "stop" || status=$?
    ;;
  "ban")
    if [ -n "$2" ]; then
      send_msg "ban" "$2" || status=$?
    else
      echo "Error: IP address required for ban action" >&2
      show_usage
    fi
    ;;
  "unban")
    if [ -n "$2" ]; then
      send_msg "unban" "$2" || status=$?
    else
      echo "Error: IP address required for unban action" >&2
      show_usage
    fi
    ;;
  *)
    echo "Error: Invalid action. Must be one of: start, stop, ban, unban" >&2
    show_usage
    ;;
esac

# Give the updater the chance to pull a newer release of the deployed scripts
# (no-op when the auto-update is disabled or already checked today).
trigger_auto_update

# Rotate old/large log and backup files in the data directory
# (no-op when FAIL2BAN_DATA_DIR is unset or the rotator is missing).
trigger_log_rotate

exit "$status"