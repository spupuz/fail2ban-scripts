## 2024-05-18 - Missing Timeouts on External API Calls

**Vulnerability:** External network calls (Telegram API, ipapi.co, and DNS lookups) in fail2ban scripts lacked timeouts.
**Learning:** These scripts are executed synchronously by fail2ban. If external services hang, they block the action queue, causing a Denial of Service (DoS) of the security mechanism.
**Prevention:** Always add explicit timeouts to network calls (e.g. `curl --max-time`, `urllib.request.urlopen` with `timeout`, `socket.setdefaulttimeout`) in fail2ban action scripts.

## 2026-10-24 - Command Injection via Bash Arithmetic Evaluation

**Vulnerability:** Bash arithmetic contexts (e.g. `$(( var ))`) evaluate unquoted variables as arithmetic expressions, which can execute embedded command substitutions (e.g., `a[$(malicious_command)]`). In `scripts/log_rotate.sh`, user-controlled values `MAX_AGE` and `MAX_SIZE_MB` were evaluated directly, allowing command injection.
**Learning:** Bash's arithmetic expansion is dangerous with untrusted input because it performs recursive evaluation of strings as code, even without explicit `eval`.
**Prevention:** Always validate that shell variables contain only numeric digits (e.g. using `[[ "$var" =~ ^[0-9]+$ ]]`) *before* using them in arithmetic contexts `$(( ... ))` or `(( ... ))`.

## 2026-10-26 - Bash string interpolation code/JSON injection
**Vulnerability:** Bash variables were interpolated directly into executable strings (`python3 -c "print('$1')"`) or structured formats (JSON templates using `printf`), exposing the application to code execution or JSON injection vulnerabilities if the variables contained quotes or unescaped control characters like newlines.
**Learning:** String interpolation of variables in contexts where they will be evaluated as code or syntax structures bypasses validation and can lead to injection attacks. In the JSON case, newlines broke the JSON format, causing silent failures.
**Prevention:** Never use string interpolation (e.g., `'$var'`) to pass arguments to scripts or data structures. Instead, use parameter arrays (like `sys.argv[1]` in Python and passing the bash argument as a script parameter `"$1"`) or libraries specifically designed to encode the data format securely (like `json.dumps()` in Python instead of `printf` for JSON).

## 2026-10-27 - Command Injection via Fail2ban Tag Interpolation

**Vulnerability:** In `action.d/ui-custom-action.conf`, the attacker-controlled `<fq-hostname>` tag (resolved via reverse DNS) was interpolated directly into the `jq` arguments of the `actionban` and `actionunban` shell commands. This allowed command injection if an attacker configured a malicious PTR record containing shell metacharacters.
**Learning:** Fail2ban action tags (like `<fq-hostname>`) are directly substituted as strings into the action command *before* shell execution. Any unescaped single quotes within the substituted string can break out of shell quoting, leading to critical RCE vulnerabilities.
**Prevention:** Avoid interpolating attacker-controlled tags directly into shell commands. Remove them from the action definition (e.g., replace with safe static values like `'Not checked'`) or resolve them securely within an invoked script.

## 2024-10-29 - Prevent JSON Injection in Fallback Payload Generation
**Vulnerability:** JSON injection vulnerability in `version_check.sh` due to string interpolation in a `printf` fallback for Telegram message formatting.
**Learning:** Even fallback code paths must use safe serialization methods. Simple string replacement (e.g., escaping quotes) fails to account for all JSON syntax requirements (like control characters), allowing malicious payloads to break the JSON structure.
**Prevention:** Never use string interpolation (`printf`, `echo`) to construct structured formats (JSON, XML). Always use dedicated serialization tools like `json.dumps` (Python) or `jq --arg` (Bash) which handle proper encoding natively.

## 2024-11-04 - Local Privilege Escalation via Predictable Temporary File Paths

**Vulnerability:** In `install.sh`, downloaded archives and extracted root directory were hardcoded to predictable paths (`/tmp/fail2ban-scripts.tar.gz` and `/tmp/fail2ban-scripts-root`). Since `/tmp/` is world-writable, an attacker could pre-create these paths as symlinks to sensitive system locations.
**Learning:** Any predictable file path in world-writable directories (like `/tmp/` or `/var/tmp/`) is vulnerable to symlink attacks, allowing arbitrary file creation, overwrite, or modification by malicious local actors, which is particularly severe in scripts run as root.
**Prevention:** Always use `mktemp` (for files) or `mktemp -d` (for directories) to securely generate randomized temporary paths. Always add a `trap 'rm -rf "$TMP_DIR"' EXIT` to automatically clean them up upon script termination.

## 2026-11-29 - Incomplete Fix: Predictable Children of a Randomized TMP_DIR

**Vulnerability:** The 2024-11-04 fix moved `install.sh` onto `mktemp -d`, but only for the *parent* directory. Every child path stayed predictable: `$TMP_DIR/fail2ban-scripts.tar.gz`, `$TMP_DIR/fail2ban-scripts-root`, and the extracted tree was addressed as `$TMP_DIR/fail2ban-scripts-root/fail2ban-scripts-$LATEST_TAG`. A randomized parent does not stop an attacker or a stale interrupted run from pre-creating those exact children (as symlinks or dirs) between `mktemp -d` returning and the first write. The archive that gets extracted, and the directory that receives the scripts, were therefore still attacker-influenced, and a tag name that differed from the archive's top directory broke extraction outright.
**Learning:** `mktemp -d` only randomizes the leaf it creates. Using it as a base and then hardcoding child names rebuilds the whole predictable-path problem one level down. Also, trusting an archive's internal top-level dir name to match `$LATEST_TAG` couples the extraction to a remote naming convention that can change.
**Prevention:** Derive *every* temp path under a randomized base with `mktemp`/`mktemp -d` too, never a literal child name. Discover the archive's extracted root with `find "$EXTRACT_DIR" -maxdepth 1 -type d -name '<prefix>-*'` and fail closed when it is empty. A static test must reject any `$TMP_DIR/<literal>` path in the download/extract section and must prove discovery works when the internal dir name differs from the tag.

## 2026-11-18 - Leaked RETURN Trap in send_msg() Temp-File Cleanup

**Vulnerability:** `scripts/fail2ban-telegram.sh` installed `trap 'rm -f "$dns_tmp" "$geo_tmp"' RETURN` inside `send_msg()` to guarantee cleanup of the concurrent DNS/GeoIP temp files. A bash `RETURN` trap is **not scoped to the function that installs it**: once set, it fires again every time the *caller* returns, and every time any later callee returns. On that second firing `dns_tmp`/`geo_tmp` are out of scope, so the trap expands to `rm -f "" ""` and aborts the caller under `set -u` exactly as it returns a value. Production impact was bounded (fail2ban calls the script top-level, so the caller is the top-level `case` and the shell exits), which is why the bug survived — no current call graph exercised it.
**Learning:** `trap ... RETURN` is a global, not a function-scoped cleanup mechanism. `trap - RETURN` also does not reliably save/restore nested handlers. The only portable pattern is to delete resources explicitly before each return path, and to guard early returns with a single `return`-level cleanup you control.
**Prevention:** Never install a `RETURN` trap inside a function to scope cleanup to that function. Use explicit `rm -f` on every return path, or restructure so the resource's owner is the outermost scope. Detect the class with a static guard that rejects `trap ... RETURN` inside a function body, and with a test that invokes the function under `set -Eeuo pipefail` from a caller that has its own locals — a stray trap then fails with `unbound variable`.
