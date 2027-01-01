# Fail2ban Scripts

Helper scripts for fail2ban on Proxmox/LXC hosts: Telegram ban/unban
notifications, ignore-host whitelisting, log/backup rotation, version
checking/auto-update, and secret redaction for safe deployment.

## Scripts

| Script | Purpose | Key behaviour |
|---|---|---|
| `scripts/fail2ban-telegram.sh` | Send formatted Telegram ban/unban/start/stop notifications | Validates IPv4/IPv6, reverse DNS + geo lookup concurrently, HTML-escapes user input |
| `scripts/ignorehost.sh` | Whitelist IPs belonging to allowed domains/hosts | Concurrent DNS lookups, sends Telegram ignore notifications |
| `scripts/log_rotate.sh` | Rotate/delete old or large log and backup files | Scans data dir root only (`-maxdepth 1`), dry-run mode, respects `LOG_ROTATE_ENABLED` |
| `scripts/version_check.sh` | Check GitHub releases and auto-update scripts | Throttled once per interval, lock-guarded, installs into the live data dir |
| `scripts/deploy.sh` | Render + deploy scripts/config into a fail2ban data directory | Injects secrets from `config.local`, refuses to deploy into a git tree |
| `scripts/redact.sh` | Replace real secrets with placeholder tokens for safe commits | Reads `config.local`, byte-level substitution |
| `scripts/run_tests.sh` | Run the local test suite | Executes `local_tests/*.sh` |

## Configuration

All machine-specific settings live in `config.local` (gitignored, mode `0600`):

- `TELEGRAM_BOT_TOKEN_NOTIFY` / `TELEGRAM_CHAT_ID_NOTIFY` — notify bot
- `TELEGRAM_BOT_TOKEN_IGNOREHOST` / `TELEGRAM_CHAT_ID_IGNOREHOST` — ignore bot
- `FAIL2BAN_UI_CALLBACK_SECRET` — Fail2Ban-UI callback secret
- `AUTO_UPDATE_ENABLED` / `AUTO_UPDATE_CHECK_INTERVAL_HOURS` — auto-update
- `LOG_ROTATE_ENABLED` / `LOG_ROTATE_MAX_AGE` / `LOG_ROTATE_MAX_SIZE` — rotation
- `ALLOWED_DOMAINS` / `ALLOWED_HOSTS` — ignore-host whitelists

Copy `config.local.example` to `config.local` and customize.

## Security

- Never commit real secrets; `config.local` is gitignored.
- Secrets are injected at deploy time by `scripts/deploy.sh`.
- Validate scripts with `bash -n script.sh` before committing.

<!-- changelog below -->

## Changelog

### v0.14.3
- Merge PR #69: cache hostname and script version to avoid repeated calls in fail2ban-telegram.sh (performance)

### v0.14.2
- Merge PR #67: keep partial geo location in ignorehost.sh when ipapi.co omits a field
- Merge PR #68: harden hostname suffix extraction in is_allowed_host

### v0.14.1
- Merge PR #64: validate `--dest` directory exists before use in `install.sh` (fail fast)
- Merge PR #65: refuse symlinked `config.local` in `validate_config.sh` (CWE-59)
- Merge PR #66: single Python invocation for list validation in `validate_config.sh`

### v0.14.0
- Merge PR #63: add `-h`/`--help` to `fail2ban-telegram.sh` with a usage message and zero exit status
- Merge PR #62: show a clean geo-location fallback in Telegram ban alerts when city/region/country are missing

### v0.13.2
- Merge PR #60: cache `expected_secret_keys()` in `version_check.sh` to avoid repeated secret/key-file parsing during deployment (performance)

### v0.13.1
- Merge PR #59: `version_check.sh` now reads `AUTO_UPDATE_CHECK_INTERVAL_HOURS` as decimal (`10#` prefix), so zero-padded values like `08` no longer break the auto-update check with `value too great for base`

### v0.13.0
- Merge PR #58: add `scripts/validate_config.sh` to validate `config.local` (required secrets, placeholder detection, boolean/int/list format checks, unknown-key typo warnings, permissions check) with regression tests

### v0.12.5
- Merge PR #57: keep Telegram bot token out of `curl` argv in `fail2ban-telegram.sh` and `version_check.sh` (pass URL via `-K -` stdin config); add `local_tests/test_telegram_token_argv.sh` regression guard
- Merge PR #56: avoid 10ms polling loop during concurrent DNS checks in `ignorehost.sh` (use condition wait/notify)

### v0.12.4
- Merge PR #55: restore strict IP validation in `fail2ban-telegram.sh` and consolidate the non-public IP guard into a shared `is_public_ip()` helper
- `ignorehost.sh`: skip reverse DNS for private, loopback, link-local, reserved and multicast addresses

### v0.12.3
- Merge PR #52: strict suffix match in ignorehost.sh to block look-alike domains
- Telegram unban: include jail name in callback

### v0.12.2
- Auto-update now refreshes telegram.local (no Fail2Ban-UI)

### v0.12.1
- Telegram: show "unknown" instead of 0s when ban duration is unavailable

### v0.12.0
- Merge PR #51: Replace loose IP regex with strict python3 ipaddress parser; block private/loopback/reserved targets
- Telegram ban message: show ban duration and recidivist flag; unban message: show how long the IP was banned

### v0.11.4
- Merge PR #50: Avoid reverse DNS lookup for private/reserved IPs to prevent host info leak

### v0.11.3
- Merge PR #45, #46: Initialize `FORCE=0` in install.sh to fix unbound variable under `set -u`

### v0.11.2
- Merge PR #44: Add `--max-time 60` timeout to release archive download in install.sh to prevent indefinite hang

### v0.11.0
- Merge PR #42: ⚡ Bolt: add `--force` flag and semver validation to install.sh

### v0.10.2
- Merge PR #41: 🎨 Palette: Add `--help`/`-h` flags to install.sh for discoverability

### v0.10.1
- Merge PR #40: 🛡️ Sentinel: Fix race condition and symlink protection in log_rotate.sh

### v0.10.0
- Merge PR #39: ⚡ Bolt: pure POSIX sh UUID generation in UI custom action

### v0.9.2
- Merge PR #38: Bolt: Replace 'cmd && cmd || true' with explicit if (SC2015)

### v0.8.1
- Add comprehensive installation instructions with custom path support and auto-update documentation
- Add `install.sh` with `--dest` parameter for custom installation directory
- Document auto-update workflow with `version_check.sh --dest`

### v0.8.0
- Merge PR #24: Bolt: Replace sub-process pipeline with sed in expected_secret_keys (performance)
- Merge PR #25: Sentinel: Validate IP before geo lookup to prevent SSRF/injection (security)
- Merge PR #26: Sentinel: Guard IPv4 octet validation against IPv6 and non-numeric input (security)
- Merge PR #27: Fix: skip octet validation for IPv6 addresses (security)
- Merge PR #28: Sentinel: Harden IP octet validation against leading zeros and octal interpretation (security)
- Merge PR #29: Forge: Add strict error handling with set -euo pipefail to log_rotate.sh (robustness)
- Merge PR #30: Sentinel: Fix Telegram HTTP status check to use exact code, not substring match (security)

### Installation

#### Quick one-liner

```bash
# Install into /data/fail2ban-scripts (or set FAIL2BAN_DATA_DIR)
curl -sSL https://raw.githubusercontent.com/spupuz/fail2ban-scripts/main/install.sh | bash

# Install into a custom directory
curl -sSL https://raw.githubusercontent.com/spupuz/fail2ban-scripts/main/install.sh | bash -- -d /path/to/fail2ban/data
```

This will:
- Download the latest release
- Copy scripts to `$INSTALL_DIR/scripts/`
- Set executable permissions
- Create `config.local` from the example (if missing)
- **Auto-updates will run against this same directory** via `scripts/version_check.sh --dest $INSTALL_DIR`

#### Manual installation

```bash
# 1. Clone or download the repository
git clone https://github.com/spupuz/fail2ban-scripts.git
cd fail2ban-scripts

# 2. Make scripts executable
chmod +x scripts/*.sh

# 3. Choose your installation directory (this is where auto-updates will look)
#    - Default: /data/fail2ban-scripts
#    - Custom: set FAIL2BAN_DATA_DIR=/path/to/dir or use ./scripts/deploy.sh --dest /path/to/dir
cp config.local.example config.local
chmod 600 config.local
# Edit config.local with your secrets:
#   - TELEGRAM_BOT_TOKEN_NOTIFY, TELEGRAM_CHAT_ID_NOTIFY
#   - TELEGRAM_BOT_TOKEN_IGNOREHOST, TELEGRAM_CHAT_ID_IGNOREHOST
#   - FAIL2BAN_UI_CALLBACK_SECRET
#   - AUTO_UPDATE_ENABLED, LOG_ROTATE_ENABLED, etc.

# 4. Deploy to your chosen fail2ban data directory
./scripts/deploy.sh --apply --dest /path/to/fail2ban/data --secrets ./config.local

# 5. Verify auto-update works
scripts/version_check.sh --dest /path/to/fail2ban/data

# 6. Reload fail2ban
fail2ban-client reload
```

#### Using the install script directly with custom path

```bash
# Using the bundled install script with custom destination
curl -sSL https://raw.githubusercontent.com/spupuz/fail2ban-scripts/main/install.sh | bash -- -d /path/to/your/fail2ban/data

# Or with environment variable
FAIL2BAN_DATA_DIR=/path/to/your/fail2ban/data bash -c "$(curl -sSL https://raw.githubusercontent.com/spupuz/fail2ban-scripts/main/install.sh)"
```

### How auto-updates work

The automatic update process (`scripts/version_check.sh`) operates as follows:

1. **Runs daily** (or when `--force` is used) checking GitHub for newer releases
2. **Downloads** the new release archive and installs scripts into the directory specified with `--dest`
3. **If `--dest` is set** (e.g., the directory where you installed the scripts):
   - Scripts are rendered with secrets and replaced in-place
   - VERSION file is updated
   - Telegram notifications show the new running version
4. **If `--dest` is NOT set**:
   - Only the local VERSION is updated (no file deployment)
   - Use `scripts/deploy.sh --apply --dest <dir>` manually to deploy installed updates

**Recommendation**: Choose your installation directory carefully and always use the same `--dest` path for both installation and auto-updates. This ensures `version_check.sh` and `deploy.sh` operate on the same files.

### Example workflow

```bash
# Initial installation into custom directory
curl -sSL https://raw.githubusercontent.com/spupuz/fail2ban-scripts/main/install.sh | bash -- -d /etc/fail2ban/data

# Later, when a new version is available:
scripts/version_check.sh --dest /etc/fail2ban/data   # installs + deploys new version
# OR
./scripts/deploy.sh --apply --dest /etc/fail2ban/data --secrets /etc/fail2ban/data/config.local  # manual deploy

# To check without deploying
scripts/version_check.sh --check --dest /etc/fail2ban/data
```

### Post-installation

- Check `scripts/fail2ban-telegram.sh start` works to verify Telegram connectivity
- Run `bash scripts/run_tests.sh` to verify all local tests pass
- Configure your fail2ban jail to use the custom actions in `action.d/telegram.local`

### v0.9.1
- Merge PR #37: Sentinel: Fix local privilege escalation via predictable temporary file paths in install.sh (security)
- Merge PR #36: Sentinel: Replace fragile grep -oP release parsing in install.sh with python3 JSON (robustness)
- Merge PR #35: Bolt: Consolidate external binary pipeline into single awk command in version_check.sh (performance)

### v0.9.0
- Merge PR #34: Add script reference table and config docs to README
- Merge PR #33: Parse GitHub releases JSON with python3 for robust parsing
- Merge PR #32: Escape user-controlled domain in Telegram HTML message
- Merge PR #31: Escape user-controlled IP in Telegram HTML message

### v0.7.0
- Merge PR #23: Validate IP octet range in fail2ban-telegram (security/sanity)
- Merge PR #22: Add IPv4/IPv6 validation via ipaddress module (security)
- Merge PR #21: Warn about insecure secrets file permissions and cleanup temp files (security)
- Merge PR #19: Bolt: Optimize bash file reading (performance)
- Merge PR #18: IP octet validation (security)
- Merge PR #17: Max age validation (validation)
- Bump VERSION to 0.7.0
- Update changelog with new entry