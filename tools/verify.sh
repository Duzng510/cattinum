#!/usr/bin/env bash
# Headless verification gate for cattinum: reports PASS / FAIL / SKIP, never repairs.
set -u -o pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

LIVE=0
BREAK_TARGET=""
while [ $# -gt 0 ]; do
  case "$1" in
    --live)
      LIVE=1
      shift
      ;;
    --break)
      if [ $# -lt 2 ]; then
        echo "usage: bash tools/verify.sh [--live] [--break <row>]" >&2
        exit 1
      fi
      BREAK_TARGET="$2"
      shift 2
      ;;
    -h|--help)
      echo "usage: bash tools/verify.sh [--live] [--break <row>]"
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if ! command -v git >/dev/null 2>&1; then
  echo "FAIL | Hygiene | tooling-audit | required binary missing: git"
  echo "GATE: FAIL (1 check(s) failed, 0 pass, 0 skip)"
  exit 1
fi

if ! git rev-parse --verify -q HEAD >/dev/null 2>&1; then
  echo "SKIP (pre-init) | gate | repository has no commit yet"
  echo "GATE: SKIP (pre-init)"
  exit 2
fi

OUT="$ROOT/tools/out"
REG="$ROOT/docs/TASKS.md"
STATUSES="TODO DOING DONE DROPPED"

cleanup() {
  rm -rf -- "${OUT:?}/break"
}
trap cleanup EXIT

RE_MACHINE_PATH='(/home\b|/Users\b|[A-Za-z]:\\|/tmp\b)'
RE_ESCAPING_PATH='\.\./\.\.'
RE_SECRETS='-----BEGIN [A-Z ]*PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|xox[abprs]-[A-Za-z0-9-]{10,}|\bsk-[A-Za-z0-9]{20,}|AIza[0-9A-Za-z_-]{35}'

SCAN_EXCLUDE="docs/SPEC.md docs/HOUSE_RULES.md tools/verify.sh"
ALL_TRACKED=()
SCAN_FILES=()
mapfile -d '' -t ALL_TRACKED < <(git ls-files -z)
for f in "${ALL_TRACKED[@]}"; do
  case "$f" in
    docs/SPEC.md|docs/HOUSE_RULES.md|tools/verify.sh) ;;
    *) SCAN_FILES+=("$f") ;;
  esac
done

row_status() {
  local id="$1" line rest
  [ -f "$REG" ] || return 0
  line="$(grep -m1 -E "^\|[[:space:]]*${id}[[:space:]]*\|" "$REG" 2>/dev/null || true)"
  [ -n "$line" ] || return 0
  rest="${line#*|}"
  rest="${rest#*|}"
  rest="${rest#*|}"
  rest="${rest%%|*}"
  rest="${rest#"${rest%%[![:space:]]*}"}"
  rest="${rest%"${rest##*[![:space:]]}"}"
  printf '%s' "$rest"
}

# ---- scan primitives (rc 0 = clean, rc 1 = findings printed as file:line) ----

scan_regex() {
  local re="$1"
  shift
  [ "${SCANNER_BLIND:-0}" = "1" ] && return 0
  local found=0 f hits
  for f in "$@"; do
    [ -f "$f" ] || continue
    hits="$(grep -InHE -e "$re" -- "$f" 2>/dev/null | cut -d: -f1,2 || true)"
    if [ -n "$hits" ]; then
      printf '%s\n' "$hits"
      found=1
    fi
  done
  return "$found"
}

env_file_hits() {
  local f b found=0
  for f in "$@"; do
    b="$(basename -- "$f")"
    case "$b" in
      .env|.env.*)
        if [ "$b" != ".env.example" ]; then
          printf '%s (forbidden env file)\n' "$f"
          found=1
        fi
        ;;
    esac
  done
  return "$found"
}

find_empty_dirs() {
  local base="$1" out
  out="$(cd "$base" 2>/dev/null && find . \( -name .git -o -path ./tools/out -o -path ./core/target \) -prune -o -type d -empty -print 2>/dev/null)"
  if [ -n "$out" ]; then
    printf '%s\n' "$out"
    return 1
  fi
  return 0
}

# ---- Hygiene checks ----

# The daemon lifecycle row has to watch a real process reach a real state, so it needs three tools the
# product never calls: `stat -c %a` grades the socket directory's mode, `sleep` is the only tick inside
# `daemon_wait`, and `timeout` bounds both the stdio run and the second-daemon probe so a hung daemon
# fails the row instead of the job. `daemon_wait` waits on a state the OS reports, never on a count.
# `cat`, `mv` and `rmdir` are here because the launcher row executes scripts/start-session.sh, whose
# atomic write is `mktemp` + `mv`, whose pidfile trust reads `cat` and whose teardown ends in `rmdir`:
# a host without one of them must read `required binary missing`, not a step failing for a reason that
# points somewhere else. The bootstrap row adds four more because the install path is entirely made of
# them: `ln` creates the link, `readlink` and `realpath` decide whether a destination is this repo's, and
# `sha256sum` is how the row proves the manifest is byte-stable across two applies. Other coreutils the
# gate calls (`cp cut env head mkdir rm tail tr`) stay undeclared — this list names what absence is
# reported for, it is not a command inventory.
REQUIRED_BINS=(bash git cargo mktemp chmod grep sed awk find sort wc printf stat sleep timeout cat mv rmdir ln readlink realpath sha256sum)

check_tooling_audit() {
  local missing=() b
  for b in "${REQUIRED_BINS[@]}"; do
    command -v "$b" >/dev/null 2>&1 || missing+=("$b")
  done
  if [ ${#missing[@]} -gt 0 ]; then
    printf 'required binary missing: %s\n' "${missing[*]}"
    return 1
  fi
  printf '%d required binaries present\n' "${#REQUIRED_BINS[@]}"
  return 0
}

check_no_machine_paths() {
  local out
  if out="$(scan_regex "$RE_MACHINE_PATH" "${SCAN_FILES[@]}")"; then
    printf '%d tracked files scanned (excluded: %s)\n' "${#SCAN_FILES[@]}" "$SCAN_EXCLUDE"
    return 0
  fi
  printf 'absolute machine path pattern in: %s\n' "${out//$'\n'/ }"
  return 1
}

check_no_escaping_paths() {
  local out
  if out="$(scan_regex "$RE_ESCAPING_PATH" "${SCAN_FILES[@]}")"; then
    printf '%d tracked files scanned (excluded: %s)\n' "${#SCAN_FILES[@]}" "$SCAN_EXCLUDE"
    return 0
  fi
  printf 'repo-escaping relative path pattern in: %s\n' "${out//$'\n'/ }"
  return 1
}

check_no_secrets() {
  local out="" envhits="" rc=0
  out="$(scan_regex "$RE_SECRETS" "${SCAN_FILES[@]}")" || rc=1
  envhits="$(env_file_hits "${SCAN_FILES[@]}")" || rc=1
  if [ "$rc" -ne 0 ]; then
    printf 'secret or env-file finding: %s %s\n' "${out//$'\n'/ }" "${envhits//$'\n'/ }"
    return 1
  fi
  printf '%d tracked files scanned for secret patterns and env files\n' "${#SCAN_FILES[@]}"
  return 0
}

check_no_gitkeep_or_empty_dirs() {
  local findings=() f d out
  for f in "${SCAN_FILES[@]}"; do
    case "$f" in
      *.gitkeep) findings+=("forbidden file: $f") ;;
    esac
  done
  if ! out="$(find_empty_dirs .)"; then
    while IFS= read -r d; do
      [ -n "$d" ] && findings+=("empty directory: $d")
    done <<< "$out"
  fi
  if [ ${#findings[@]} -gt 0 ]; then
    printf '%s\n' "${findings[@]}"
    return 1
  fi
  printf 'no .gitkeep and no empty directories\n'
  return 0
}

SKELETON_FILES=(
  AGENTS.md docs/HOUSE_RULES.md README.md CONTRIBUTING.md LICENSE SECURITY.md
  .editorconfig docs/SPEC.md .github/workflows/gate.yml docs/TASKS.md
  docs/isolation-and-testing.md tools/verify.sh .gitignore
)

check_required_skeleton_files_impl() {
  local root="${1:-.}" missing=() f
  for f in "${SKELETON_FILES[@]}"; do
    [ -e "$root/$f" ] || missing+=("$f")
  done
  if [ ${#missing[@]} -gt 0 ]; then
    printf 'missing required skeleton file(s): %s\n' "${missing[*]}"
    return 1
  fi
  printf '%d required skeleton files present\n' "${#SKELETON_FILES[@]}"
  return 0
}

check_required_skeleton_files() {
  check_required_skeleton_files_impl "."
}

check_registry_format_impl() {
  local reg="${1:-$REG}" errs
  if [ ! -f "$reg" ]; then
    echo "missing registry: docs/TASKS.md"
    return 1
  fi
  errs="$(awk -F'|' -v statuses="$STATUSES" '    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    function is_status(s) { return index(" " statuses " ", " " s " ") > 0 }
    BEGIN { hdr = 0; last = 0; bad = 0 }
    {
      line = $0
      if (line !~ /^\|/) next
      if (line ~ /^\|[[:space:]:|-]+$/) next
      if (!hdr) {
        if (NF == 6 && $1 == "" && $6 == "" && trim($2) == "ID" && trim($3) == "Task" && trim($4) == "Status" && trim($5) == "Notes/PR") {
          hdr = 1
        } else {
          print "bad header row: expected | ID | Task | Status | Notes/PR |"
          bad = 1
          hdr = 1
        }
        next
      }
      if (NF != 6 || $1 != "" || $6 != "") {
        print "row is not a four-column table line: " trim($2)
        bad = 1
        next
      }
      id = trim($2)
      task = trim($3)
      st = trim($4)
      if (id !~ /^T[0-9][0-9][0-9]$/) {
        print "bad row id: " id
        bad = 1
        next
      }
      if (task == "") {
        print "empty Task for " id
        bad = 1
      }
      if (!is_status(st)) {
        print "bad Status for " id ": " st
        bad = 1
        next
      }
      num = substr(id, 2) + 0
      if (num <= last) {
        print "row IDs must be unique and ascending at " id
        bad = 1
      }
      last = num
    }
    END {
      if (!hdr) {
        print "missing registry header | ID | Task | Status | Notes/PR |"
        bad = 1
      }
      exit bad
    }
  ' "$reg" 2>/dev/null)"
  local rc=$?
  if [ "$rc" -ne 0 ] || [ -n "$errs" ]; then
    if [ -n "$errs" ]; then
      printf '%s\n' "${errs//$'\n'/; }"
    else
      printf 'registry format check could not run (awk exit %d)\n' "$rc"
    fi
    return 1
  fi
  printf 'registry has exactly four columns and valid statuses\n'
  return 0
}

check_registry_format() {
  check_registry_format_impl "$REG"
}

check_self_test() {
  local d="$OUT/selftest" errs=()
  mkdir -p "$d"
  printf 'leak: /home/leakuser/project/file.txt\n' > "$d/leak-machine.txt"
  printf 'escape: ../../outside/tree\n' > "$d/leak-escaping.txt"
  printf 'token: ghp_AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\n' > "$d/leak-secret.txt"
  printf 'NAME=value\n' > "$d/.env"
  printf 'nothing to see here\n' > "$d/clean.md"

  SCANNER_BLIND=0
  [ "$BREAK_TARGET" = "self-test" ] && SCANNER_BLIND=1

  if scan_regex "$RE_MACHINE_PATH" "$d/leak-machine.txt" >/dev/null; then
    errs+=("machine-path scanner missed its planted leak")
  fi
  if scan_regex "$RE_ESCAPING_PATH" "$d/leak-escaping.txt" >/dev/null; then
    errs+=("escaping-path scanner missed its planted leak")
  fi
  if scan_regex "$RE_SECRETS" "$d/leak-secret.txt" >/dev/null; then
    errs+=("secret scanner missed its planted leak")
  fi
  if env_file_hits "$d/.env" >/dev/null; then
    errs+=("env-file scanner missed its planted file")
  fi
  scan_regex "$RE_MACHINE_PATH" "$d/clean.md" >/dev/null || errs+=("clean control flagged as machine-path")
  scan_regex "$RE_ESCAPING_PATH" "$d/clean.md" >/dev/null || errs+=("clean control flagged as escaping-path")
  scan_regex "$RE_SECRETS" "$d/clean.md" >/dev/null || errs+=("clean control flagged as secret")
  SCANNER_BLIND=0

  if [ ${#errs[@]} -gt 0 ]; then
    local joined="" e
    for e in "${errs[@]}"; do
      joined+="${joined:+; }$e"
    done
    printf '%s\n' "$joined"
    return 1
  fi
  printf 'planted leaks caught (machine-path, escaping-path, secret, env-file); clean control silent\n'
  return 0
}

check_licence_impl() {
  local root="${1:-.}" first readme_line word_lic word_readme
  if [ ! -f "$root/LICENSE" ]; then
    echo "LICENSE missing"
    return 1
  fi
  first="$(head -n 1 "$root/LICENSE" | tr -d '\r')"
  if [ "$first" != "All Rights Reserved" ]; then
    echo "LICENSE first line is '$first', expected 'All Rights Reserved'"
    return 1
  fi
  if [ ! -f "$root/README.md" ]; then
    echo "README.md missing"
    return 1
  fi
  readme_line="$(awk '/^## Licence[[:space:]]*$/{f=1;next} f&&NF{print;exit}' "$root/README.md")"
  if [ -z "$readme_line" ]; then
    echo "README.md has no line under '## Licence'"
    return 1
  fi
  word_lic="$(printf '%s' "$first" | awk '{print tolower($1)}')"
  word_readme="$(printf '%s' "$readme_line" | sed 's/^[[:space:]]*//' | awk '{print tolower($1)}' | tr -cd '[:alnum:]_')"
  if [ "$word_readme" != "$word_lic" ]; then
    echo "README '## Licence' first word '$word_readme' does not match LICENSE first word '$word_lic'"
    return 1
  fi
  printf "LICENSE starts with 'All Rights Reserved'; README '## Licence' first word matches\n"
  return 0
}

check_licence() {
  check_licence_impl "."
}

DOCS_MAP_ITEMS=(
  "docs/architecture.md|T005"
  "docs/keybinds.md|T005"
  "docs/ipc-protocol.md|T006"
  "docs/benchmarks.md|T016"
  "docs/adr/0001-*|T005"
  "docs/adr/0002-*|T005"
  "docs/adr/0003-*|T005"
  "docs/adr/0004-*|T002"
  "docs/adr/0005-*|T016"
  "docs/adr/0006-*|T005"
  "docs/adr/0007-*|T006"
)

check_docs_map_impl() {
  local root="${1:-.}" item path owner st failed=() skipped=() ok=0
  for item in "${DOCS_MAP_ITEMS[@]}"; do
    path="${item%%|*}"
    owner="${item##*|}"
    if [ -e "$root/$path" ] || compgen -G "$root/$path" >/dev/null; then
      ok=$((ok + 1))
      continue
    fi
    if [ "${ALL_DONE_BREAK:-0}" = "1" ]; then
      failed+=("$path ($owner)")
      continue
    fi
    st="$(row_status "$owner")"
    case "$st" in
      DOING|DONE) failed+=("$path ($owner)") ;;
      *) skipped+=("$path ($owner)") ;;
    esac
  done
  if [ ${#failed[@]} -gt 0 ]; then
    printf 'missing due docs: %s\n' "${failed[*]}"
    return 1
  fi
  printf 'docs map ok: %d present, %d deferred to later rows\n' "$ok" "${#skipped[@]}"
  return 0
}

check_docs_map() {
  check_docs_map_impl "."
}

# ---- No polling ----

no_polling_impl() {
  local files=("$@") hits
  if [ ${#files[@]} -eq 0 ]; then
    printf 'no tracked shell scripts to scan\n'
    return 0
  fi
  hits="$(awk '
    function is_open(l) { return l ~ /(^|[[:space:];])(while[[:space:]]+(true|:)|until[[:space:]])/ }
    function has_do(l) { return l ~ /(^|[[:space:];])do([[:space:];]|$)/ }
    function has_done(l) { return l ~ /(^|[[:space:];])done([[:space:];]|$)/ }
    function has_sleep(l) { return l ~ /(^|[[:space:];])sleep([[:space:];]|$)/ }
    FNR == 1 { inloop = 0; depth = 0 }
    {
      n_do = gsub(/(^|[[:space:];])do([[:space:];]|$)/, "&")
      n_done = gsub(/(^|[[:space:];])done([[:space:];]|$)/, "&")
      if (!inloop && is_open($0) && (has_do($0) || $0 ~ /do[[:space:]]*$/)) {
        inloop = 1
        start = FNR
        depth = n_do - n_done
        if ($0 ~ /do[[:space:]]*$/) depth = 1
        if (has_sleep($0)) print FILENAME ":" FNR
        if (depth <= 0) inloop = 0
        next
      }
      if (inloop) {
        if (has_sleep($0)) print FILENAME ":" FNR
        depth += n_do - n_done
        if (depth <= 0) inloop = 0
      }
    }
  ' "${files[@]}")"
  if [ -n "$hits" ]; then
    printf 'unbounded loop with sleep in: %s\n' "${hits//$'\n'/ }"
    return 1
  fi
  printf 'scanned %d shell file(s); no unbounded sleep loops\n' "${#files[@]}"
  return 0
}

check_no_polling() {
  local files=() f
  for f in "${SCAN_FILES[@]}"; do
    case "$f" in
      *.sh) files+=("$f") ;;
    esac
  done
  no_polling_impl "${files[@]}"
}

# ---- Rust · theme · host tools ----

CORE_MANIFEST="core/Cargo.toml"
GENERATED_FILES="hypr/config/animations.lua hypr/config/appearance.lua hypr/config/profiles/beauty.lua hypr/config/profiles/eco.lua quickshell/theme/Theme.qml terminal/fastfetch/cattinum.jsonc terminal/ghostty/config terminal/ghostty/profiles/beauty.conf terminal/ghostty/profiles/eco.conf terminal/starship.toml"

# `cargo` carries no "Applies when" clause in the spec's skip table, so once its owning row is
# open a missing toolchain is a FAIL rather than a silent green.
require_cargo() {
  command -v cargo >/dev/null 2>&1 && return 0
  printf 'cargo is missing, so the Rust group cannot be measured (toolchain install is owner-run)\n'
  return 1
}

strip_root() {
  sed -e "s|$ROOT/||g"
}

brief() {
  printf '%s' "$1" | strip_root | awk 'NF' | head -3
}

theme_run() {
  cargo run --quiet --manifest-path "$CORE_MANIFEST" -- theme "$1" --root "$2"
}

# A blind checker stands in for the failure this group exists to catch: drift that exits 0.
theme_check_at() {
  local root="$1"
  if [ "${THEME_CHECK_BLIND:-0}" = "1" ]; then
    printf 'stale: hypr/config/appearance.lua\n'
    return 0
  fi
  theme_run check "$root"
}

# A throwaway tree holding only the theme source. It fills a sandbox that has none yet, so a caller
# that plants a mutated source on purpose keeps it; a row that must start clean clears its sandboxes.
theme_seed_sandbox() {
  local sb="$1"
  [ -f "$sb/theme/catppuccin-mocha.toml" ] && return 0
  rm -rf -- "$sb"
  mkdir -p "$sb/theme"
  cp theme/catppuccin-mocha.toml "$sb/theme/catppuccin-mocha.toml"
}

check_cargo_fmt_impl() {
  local crate="${1:-core}" out
  require_cargo || return 1
  if [ ! -f "$crate/Cargo.toml" ]; then
    printf 'no manifest at %s/Cargo.toml\n' "$crate"
    return 1
  fi
  if out="$(cargo fmt --manifest-path "$crate/Cargo.toml" -- --check 2>&1)"; then
    printf 'rustfmt clean over %s\n' "$crate"
    return 0
  fi
  printf 'rustfmt wants changes in %s:\n%s\n' "$crate" "$(brief "$out")"
  return 1
}

check_cargo_fmt() {
  check_cargo_fmt_impl core
}

check_cargo_clippy_impl() {
  local crate="${1:-core}" out
  require_cargo || return 1
  if out="$(cargo clippy --manifest-path "$crate/Cargo.toml" --all-targets -- -D warnings 2>&1)"; then
    printf 'clippy --all-targets -D warnings clean over %s\n' "$crate"
    return 0
  fi
  printf 'clippy reported:\n%s\n' "$(printf '%s\n' "$out" | strip_root | grep -E '^(error|warning)' | head -3)"
  return 1
}

check_cargo_clippy() {
  check_cargo_clippy_impl core
}

check_cargo_test_impl() {
  local crate="${1:-core}" out rc
  require_cargo || return 1
  out="$(cargo test --manifest-path "$crate/Cargo.toml" 2>&1)"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    printf 'cargo test exited %s:\n%s\n' "$rc" "$(printf '%s\n' "$out" | strip_root | grep -E '(FAILED$|panicked at|^error)' | head -3)"
    return 1
  fi
  printf 'cargo test: %s\n' "$(printf '%s\n' "$out" | awk '/^test result:/ {t++; p+=$4; f+=$6} END {printf "%d target(s), %d passed, %d failed", t, p, f}')"
  return 0
}

check_cargo_test() {
  check_cargo_test_impl core
}

check_render_byte_stable_impl() {
  local a="${1:-$OUT/render-a}" b="${2:-$OUT/render-b}" out rc f missing=()
  require_cargo || return 1
  theme_seed_sandbox "$a"
  theme_seed_sandbox "$b"
  out="$(theme_run render "$a" 2>&1)" || { printf 'first render failed:\n%s\n' "$(brief "$out")"; return 1; }
  out="$(theme_run render "$b" 2>&1)" || { printf 'second render failed:\n%s\n' "$(brief "$out")"; return 1; }
  for f in $GENERATED_FILES; do
    [ -s "$a/$f" ] || missing+=("$f")
  done
  if [ ${#missing[@]} -gt 0 ]; then
    printf 'renderer produced nothing for: %s\n' "${missing[*]}"
    return 1
  fi
  if ! out="$(diff -r "$a" "$b" 2>&1)"; then
    printf 'two renders of one theme source differ:\n%s\n' "$(printf '%s\n' "$out" | strip_root | head -3)"
    return 1
  fi
  printf '%d generated files written twice, byte-identical\n' "$(printf '%s\n' $GENERATED_FILES | wc -l)"
  return 0
}

check_render_byte_stable() {
  rm -rf -- "$OUT/render-a" "$OUT/render-b"
  check_render_byte_stable_impl
}

check_generated_in_sync_impl() {
  local root="${1:-.}" out rc
  require_cargo || return 1
  out="$(theme_check_at "$root" 2>&1)"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    printf 'theme check exited %s:\n%s\n' "$rc" "$(brief "$out")"
    return 1
  fi
  printf 'generated tree under %s matches the theme source\n' "$root"
  return 0
}

check_generated_in_sync() {
  check_generated_in_sync_impl .
}

check_theme_check_impl() {
  local sb="$OUT/theme-contract" out rc errs=()
  require_cargo || return 1
  rm -rf -- "$sb"
  theme_seed_sandbox "$sb"
  out="$(theme_run render "$sb" 2>&1)" || { printf 'could not seed the sandbox:\n%s\n' "$(brief "$out")"; return 1; }

  theme_check_at "$sb" >/dev/null 2>&1
  rc=$?
  [ "$rc" -eq 0 ] || errs+=("in-sync tree exited $rc, expected 0")

  printf -- '-- hand edit\n' >> "$sb/hypr/config/appearance.lua"
  theme_check_at "$sb" >/dev/null 2>&1
  rc=$?
  [ "$rc" -eq 4 ] || errs+=("edited generated file exited $rc, expected 4")

  rm -f "$sb/quickshell/theme/Theme.qml"
  theme_check_at "$sb" >/dev/null 2>&1
  rc=$?
  [ "$rc" -eq 4 ] || errs+=("deleted generated file exited $rc, expected 4")

  printf 'hl.config({})\n' > "$sb/hypr/config/profiles/lunar.lua"
  theme_check_at "$sb" >/dev/null 2>&1
  rc=$?
  [ "$rc" -eq 4 ] || errs+=("unowned profile file exited $rc, expected 4")

  printf 'this is not toml [[[\n' > "$sb/theme/catppuccin-mocha.toml"
  theme_check_at "$sb" >/dev/null 2>&1
  rc=$?
  [ "$rc" -eq 1 ] || errs+=("unreadable theme source exited $rc, expected 1 and never 4")

  if [ ${#errs[@]} -gt 0 ]; then
    printf '%s\n' "${errs[*]}"
    return 1
  fi
  printf 'theme check exits 0 in sync, 4 on drift (edited, deleted, unowned profile), 1 on a broken source\n'
  return 0
}

check_theme_check() {
  check_theme_check_impl
}

check_hyprland_verify_impl() {
  local entry="${1:-hypr/hyprland.lua}"
  if ! command -v hyprland >/dev/null 2>&1; then
    printf 'hyprland binary absent\n'
    return 2
  fi
  if [ ! -f "$entry" ]; then
    printf 'hyprland entry config %s is missing\n' "$entry"
    return 1
  fi
  local sb="$OUT/hypr-verify" p out rc bad=() sig
  rm -rf -- "$sb"
  mkdir -p "$sb/state/cattinum" "$sb/runtime"
  for p in beauty eco; do
    printf '%s\n' "$p" > "$sb/state/cattinum/profile"
    # $sb is already absolute: "$PWD/$sb" doubles the tree and the config then reads a profile file
    # that was never written, so the second iteration silently verifies the first one's profile.
    out="$(XDG_STATE_HOME="$sb/state" XDG_RUNTIME_DIR="$sb/runtime" hyprland --verify-config --config "$entry" 2>&1)"
    rc=$?
    if [ "$rc" -ne 0 ] || ! printf '%s\n' "$out" | grep -q '^config ok$'; then
      bad+=("$p exited $rc: $(printf '%s\n' "$out" | strip_root | grep -v '^[[:space:]]*$' | tail -1)")
    fi
    # The entry config stamps its own signature through the launcher (T007), and that write is the
    # only file the config parse makes: graded here, it cannot land in the live runtime dir unnoticed.
    sig="$(cat "$sb/runtime/cattinum/hypr.sig" 2>/dev/null)"
    if [ -n "$sig" ] && [ "$sig" != "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
      bad+=("$p stamped a signature that is not the environment's: $sig")
    fi
  done
  if [ ${#bad[@]} -gt 0 ]; then
    printf 'hyprland --verify-config rejected the tree: %s\n' "${bad[*]}"
    return 1
  fi
  printf 'hyprland --verify-config prints config ok for beauty and eco in an isolated XDG_RUNTIME_DIR\n'
  return 0
}

check_hyprland_verify_config() {
  check_hyprland_verify_impl
}

# ---- terminal trio + Vietnamese font coverage ----

TRIO_GHOSTTY_FILES="terminal/ghostty/config terminal/ghostty/profiles/beauty.conf terminal/ghostty/profiles/eco.conf"
TRIO_STARSHIP_FILE="terminal/starship.toml"
TRIO_FASTFETCH_FILE="terminal/fastfetch/cattinum.jsonc"

# The host tools read user configuration of their own, and the repo is not that user's rice, so
# every probe runs against a throwaway HOME/XDG tree with nothing inherited from the session.
trio_run() {
  local sb="$1"
  shift
  rm -rf -- "$sb"
  mkdir -p "$sb/home/.config" "$sb/home/.local/share" "$sb/home/.cache" "$sb/home/.local/state" "$sb/runtime"
  env -i \
    PATH="$PATH" \
    HOME="$sb/home" \
    XDG_CONFIG_HOME="$sb/home/.config" \
    XDG_DATA_HOME="$sb/home/.local/share" \
    XDG_CACHE_HOME="$sb/home/.cache" \
    XDG_STATE_HOME="$sb/home/.local/state" \
    XDG_RUNTIME_DIR="$sb/runtime" \
    "$@"
}

check_terminal_trio_impl() {
  local root="${1:-.}" base sb f out rc m declared avail
  local measured=() absent=() problems=()
  base="$(cd "$root" 2>/dev/null && pwd)" || { printf 'no tree at %s\n' "$root"; return 1; }
  sb="$OUT/terminal-trio"
  for f in $TRIO_GHOSTTY_FILES "$TRIO_STARSHIP_FILE" "$TRIO_FASTFETCH_FILE"; do
    [ -s "$base/$f" ] || problems+=("generated terminal file missing: $f")
  done
  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[*]}"
    return 1
  fi

  if command -v ghostty >/dev/null 2>&1; then
    measured+=(ghostty)
    for f in $TRIO_GHOSTTY_FILES; do
      out="$(trio_run "$sb" ghostty +validate-config --config-file="$base/$f" 2>&1)"
      rc=$?
      # A key the validator does not know prints a line and still exits 0, so any output is a rejection.
      if [ "$rc" -ne 0 ] || [ -n "$out" ]; then
        problems+=("ghostty rejected $f: $(brief "$out")")
      fi
    done
  else
    absent+=(ghostty)
  fi

  if command -v starship >/dev/null 2>&1; then
    measured+=(starship)
    out="$(trio_run "$sb" env STARSHIP_CONFIG="$base/$TRIO_STARSHIP_FILE" starship module directory 2>&1)"
    rc=$?
    # starship exits 0 whatever the config holds and writes its complaint to stderr instead.
    if [ "$rc" -ne 0 ] || printf '%s' "$out" | grep -qiE 'unable to parse|could not find color palette'; then
      problems+=("starship refused $TRIO_STARSHIP_FILE: $(brief "$out")")
    fi
  else
    absent+=(starship)
  fi

  if command -v fastfetch >/dev/null 2>&1; then
    measured+=(fastfetch)
    # An unknown module name is dropped without a word, so the module list is the only place
    # the miss surfaces. "json" is the config's own document type, not a module.
    avail="$(trio_run "$sb" fastfetch --list-modules 2>&1 \
      | sed -n 's/^[[:space:]]*[0-9]*)[[:space:]]*\([A-Za-z]*\).*/\1/p' | tr 'A-Z' 'a-z')"
    declared="$(sed -n 's/.*"type"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p
      s/^[[:space:]]*"\([^"]*\)"[[:space:]]*,*[[:space:]]*$/\1/p' "$base/$TRIO_FASTFETCH_FILE" \
      | grep -v '^json$' | sort -u)"
    for m in $declared; do
      printf '%s\n' "$avail" | grep -qx "$m" \
        || problems+=("fastfetch has no module \"$m\" that $TRIO_FASTFETCH_FILE declares")
    done
    out="$(trio_run "$sb" fastfetch --config "$base/$TRIO_FASTFETCH_FILE" 2>&1)"
    rc=$?
    [ "$rc" -eq 0 ] || problems+=("fastfetch exited $rc on $TRIO_FASTFETCH_FILE: $(brief "$out")")
  else
    absent+=(fastfetch)
  fi

  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[*]}"
    return 1
  fi
  if [ ${#measured[@]} -eq 0 ]; then
    printf 'no terminal host tool on PATH (ghostty, starship, fastfetch)\n'
    return 2
  fi
  if [ ${#absent[@]} -gt 0 ]; then
    printf 'measured %s; not measured: %s absent from PATH\n' "${measured[*]}" "${absent[*]}"
    return 2
  fi
  printf 'ghostty validates the base config and both profiles, starship parses its config, fastfetch runs and knows every declared module\n'
  return 0
}

check_terminal_trio() {
  check_terminal_trio_impl .
}

# Which families the shell must be able to spell is a theme decision; whether they can is a host fact.
theme_font_families() {
  local root="$1"
  sed -n 's/^ui = "\([^"]*\)"$/\1/p; s/^mono = "\([^"]*\)"$/\1/p' "$root/theme/catppuccin-mocha.toml" \
    | awk 'NF && !seen[$0]++ {print}'
}

check_fonts_vietnamese_impl() {
  local root="${1:-.}" fam
  local declared=() missing=() uncovered=()
  if ! command -v fc-list >/dev/null 2>&1; then
    printf 'fc-list is not on PATH\n'
    return 2
  fi
  while IFS= read -r fam; do
    declared+=("$fam")
  done < <(theme_font_families "$root")
  if [ ${#declared[@]} -eq 0 ]; then
    printf 'the theme source declares no font family, so nothing can be checked\n'
    return 1
  fi
  for fam in "${declared[@]}"; do
    if [ -z "$(fc-list ":family=$fam" 2>/dev/null)" ]; then
      missing+=("$fam")
    elif [ -z "$(fc-list ":lang=vi:family=$fam" 2>/dev/null)" ]; then
      uncovered+=("$fam")
    fi
  done
  if [ ${#uncovered[@]} -gt 0 ]; then
    printf 'font family installed without Vietnamese coverage: %s\n' "${uncovered[*]}"
    return 1
  fi
  if [ ${#missing[@]} -gt 0 ]; then
    printf 'font family not installed: %s\n' "${missing[*]}"
    return 2
  fi
  printf 'fontconfig reports Vietnamese coverage for %s\n' "${declared[*]}"
  return 0
}

check_fonts_vietnamese() {
  check_fonts_vietnamese_impl .
}

# ---- Core IPC + lifecycle ----

# The gate never opens `core.sock` itself: a client belongs to T009 and a socket client would be a new
# read source. Liveness is proven by the daemon's own bind rule — a second start refuses while a
# listener holds the name — and the frames over a socket connection are measured by `cargo-test`.
DAEMON_SB="tools/out/daemon"
DAEMON_BIN=""
DAEMON_RT=""
DAEMON_SOCK=""
DAEMON_LAST_PID=""
DAEMON_TICKS=100

# Bounded, not polling: the harness waits for a state only the OS reports (a socket exists, a child
# exited) and gives up with a FAIL after DAEMON_TICKS. Product code still must not poll.
daemon_wait() {
  local i
  for ((i = 0; i < DAEMON_TICKS; i++)); do
    eval "$1" && return 0
    sleep 0.05
  done
  return 1
}

daemon_live() {
  kill -0 "$1" 2>/dev/null
}

# 0 only when the daemon took the signal, exited on its own, and exited 0.
daemon_stop() { # $1 = pid, $2 = signal
  local pid="$1" sig="$2" status i
  kill -"$sig" "$pid" 2>/dev/null || return 1
  for ((i = 0; i < DAEMON_TICKS; i++)); do
    daemon_live "$pid" || break
    sleep 0.05
  done
  daemon_live "$pid" && return 1
  wait "$pid"
  status=$?
  [ "$status" -eq 0 ]
}

# 0 when a fresh `daemon` run refuses the bus, which is only possible while a listener holds the name.
daemon_second_refused() {
  local out rc
  out="$(XDG_RUNTIME_DIR="$DAEMON_RT" timeout 10 "$DAEMON_BIN" daemon </dev/null 2>&1)"
  rc=$?
  [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'held by a running daemon'
}

# Starts a daemon and waits for `ready`; the pid lands in DAEMON_LAST_PID.
daemon_start() {
  XDG_RUNTIME_DIR="$DAEMON_RT" "$DAEMON_BIN" daemon </dev/null >"$DAEMON_SB/daemon.log" 2>&1 &
  DAEMON_LAST_PID=$!
  daemon_wait "$1"
}

# The built cattinum-core, cached in DAEMON_BIN so two rows share one compile. On failure the reason is
# printed where the path would be, so a caller can pass it straight through as its own detail line.
daemon_binary() {
  local crate="${1:-core}" out bin
  if [ -n "$DAEMON_BIN" ] && [ -x "$DAEMON_BIN" ]; then
    printf '%s\n' "$DAEMON_BIN"
    return 0
  fi
  out="$(cargo build --manifest-path "$crate/Cargo.toml" --message-format=json 2>&1)" || {
    printf 'the daemon binary does not build:\n%s\n' "$(printf '%s\n' "$out" | strip_root | grep -E '^error' | head -3)"
    return 1
  }
  bin="$(printf '%s\n' "$out" | sed -n 's|.*"executable":"\([^"]*/cattinum-core\)".*|\1|p' | tail -1)"
  if [ ! -x "$bin" ]; then
    printf 'cargo built but reported no cattinum-core executable\n'
    return 1
  fi
  DAEMON_BIN="$bin"
  printf '%s\n' "$bin"
}

daemon_cleanup() {
  local p
  for p in $(jobs -p); do
    kill -TERM "$p" 2>/dev/null
  done
  wait 2>/dev/null
}

check_daemon_lifecycle_impl() {
  local crate="${1:-core}" out bin rc field pid problems=()

  require_cargo || return 1
  bin="$(daemon_binary "$crate")" || {
    printf '%s\n' "$bin"
    return 1
  }
  # The helper runs in a substitution, so its own cache assignment would be lost here.
  DAEMON_BIN="$bin"
  DAEMON_RT="$ROOT/$DAEMON_SB/runtime"
  DAEMON_SOCK="$DAEMON_RT/cattinum/core.sock"
  rm -rf -- "$DAEMON_SB"
  mkdir -p "$DAEMON_RT"

  # 1. the NDJSON contract over the pipes. The command substitution reaps the child, so a run that
  # ends here leaves no process behind by construction.
  printf '%s\n' '{"type":"hello","id":1}' '{"type":"snapshot","id":"s"}' 'nope' '{"type":"nope","id":9}' \
    >"$DAEMON_SB/ask.ndjson"
  out="$(timeout 10 "$bin" daemon --stdout <"$DAEMON_SB/ask.ndjson" 2>&1)"
  rc=$?
  [ "$rc" -eq 0 ] || problems+=("daemon --stdout exited $rc instead of stopping on stdin EOF")
  for field in '"reply":{"hello"' '"mode":"stdio"' '"reply":{"snapshot"' '"pid":' '"code":"parse_error"' '"code":"unknown_type"'; do
    printf '%s\n' "$out" | grep -qF "$field" || problems+=("stdio never replied with $field")
  done
  printf '%s\n' "$out" | grep -qF '"socket"' && problems+=("stdio named a socket it does not own")

  # 2. the crate stays one unsafe call wide, with the deny lint it is an exception to.
  local sites
  sites="$(grep -ro '#\[allow(unsafe_code)\]' "$crate/src" 2>/dev/null | wc -l)"
  [ "$sites" -eq 1 ] || problems+=("$sites unsafe_code allow site(s), expected the one poll call")
  grep -q 'SAFETY:' "$crate/src"/*.rs || problems+=("an unsafe allow without a SAFETY comment")
  grep -qE 'unsafe_code[[:space:]]*=[[:space:]]*"deny"' "$crate/Cargo.toml" ||
    problems+=("the crate no longer denies unsafe_code")

  # 3. socket mode: a private directory, a name the second daemon cannot steal, a clean SIGTERM.
  if ! daemon_start 'daemon_live "$DAEMON_LAST_PID" && [ -S "$DAEMON_SOCK" ]'; then
    problems+=("core.sock never appeared: $(head -1 "$DAEMON_SB/daemon.log" 2>/dev/null)")
  else
    pid="$DAEMON_LAST_PID"
    [ "$(stat -c '%a' "$DAEMON_RT/cattinum")" = "700" ] || problems+=("the socket directory is not private")
    daemon_second_refused || problems+=("a second daemon took the bus from the live one")
    daemon_stop "$pid" TERM || problems+=("SIGTERM did not stop the daemon with exit 0")
    [ ! -e "$DAEMON_SOCK" ] || problems+=("core.sock survived SIGTERM")

    # 4. a killed daemon has no chance to clean up, so the next start has to take the name over.
    if ! daemon_start 'daemon_live "$DAEMON_LAST_PID" && [ -S "$DAEMON_SOCK" ]'; then
      problems+=("a start after a clean stop was refused")
    else
      pid="$DAEMON_LAST_PID"
      kill -KILL "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
      if [ ! -S "$DAEMON_SOCK" ]; then
        problems+=("the killed daemon left no stale socket, so nothing was measured")
      else
        # 4a. the takeover: a daemon that cannot re-bind over the corpse exits at once with a message,
        # one that takes the name blocks in `poll()` until `timeout` stops it (124). An inode would
        # prove nothing — measured on this ext4 filesystem, five corpse→takeover cycles reused inode
        # 8265907 every single time, so waiting for a different number can never finish.
        out="$(XDG_RUNTIME_DIR="$DAEMON_RT" timeout 3 "$DAEMON_BIN" daemon </dev/null 2>&1)"
        rc=$?
        if [ "$rc" -ne 124 ] || [ -n "$out" ]; then
          problems+=("a stale core.sock blocked the next start (rc $rc): $(printf '%s' "$out" | head -1)")
        else
          # 4b. the takeover run left its own corpse, because `timeout` kills with SIGKILL and
          # SIGKILL does not unlink. Removing that corpse here is what makes this check honest:
          # from an absent name, a socket on this path can only be one the daemon under test bound,
          # so the refusal asked for next is evidence about *that* daemon. Asking it while a stale
          # name still sat there let the probe itself take over, steal the bus from the daemon it
          # was checking, which exited on `held by a running daemon` and reddened a working tree.
          # Frame serving over the rebound socket stays `cargo test`'s proof: the gate never opens
          # `core.sock`.
          rm -f "$DAEMON_SOCK"
          if daemon_start 'daemon_live "$DAEMON_LAST_PID" && [ -S "$DAEMON_SOCK" ]'; then
            daemon_second_refused || problems+=("a second daemon took the bus after the takeover")
            daemon_stop "$DAEMON_LAST_PID" INT ||
              problems+=("SIGINT did not stop the daemon with exit 0")
            [ ! -e "$DAEMON_SOCK" ] || problems+=("core.sock survived SIGINT")
          else
            problems+=("no daemon started after a successful takeover run")
          fi
        fi
      fi
    fi
  fi

  daemon_cleanup
  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi
  printf 'daemon: stdio replies+errors, SIGTERM and SIGINT clean, core.sock unlinked, stale socket taken over by a live listener, 1 unsafe site\n'
  return 0
}

check_daemon_lifecycle() {
  check_daemon_lifecycle_impl core
}

# ---- launcher handoff ----

# The launcher is measured against stubs on PATH, and the isolation of that measurement is itself
# asserted: the row reads /proc/<daemon pid>/cmdline back and requires argv[0] to be the stub, so a
# real core/target/*/cattinum-core present on this machine could never be used by accident.
LAUNCH_SB="tools/out/launcher"
LAUNCH_SCRIPT=""
LAUNCH_STUB=""
LAUNCH_HOME=""
LAUNCH_RT=""
LAUNCH_STATE=""
LAUNCH_CONFIG=""
LAUNCH_DATA=""
LAUNCH_LOG=""
LAUNCH_SIG=""
LAUNCH_SYSFS=""
LAUNCH_HYPRLAND="block"
LAUNCH_GUARDBIN=""
LAUNCH_GUARDLOG=""

# The creating and destructive names, recorded and refused: a refusal to run a guard is only evidence
# when the argv it would have used is captured. `/` is not expected to be unwritable — this row can run
# as root — so the fault is graded on the command the launcher asked for, never on a permission error.
launcher_guard_bin() { # $1 = directory
  local name
  mkdir -p "$1"
  for name in mktemp rm rmdir; do
    cat >"$1/$name" <<'GUARD'
#!/usr/bin/env bash
{
  printf '%s' "${0##*/}"
  for arg in "$@"; do printf '\t%s' "$arg"; done
  printf '\n'
} >>"$GUARD_LOG"
exit 127
GUARD
    chmod 755 "$1/$name"
  done
}

launcher_stub_core() { # $1 = path
  cat >"$1" <<'STUB'
#!/usr/bin/env bash
# The launcher trusts a pidfile by argv[0], and a real daemon is an ELF whose argv[0] is its own
# path. A script would report the interpreter there, so the stub re-execs under its own name to
# present the same signature the rule inspects.
if [ "${STUB_ARGV:-}" != "set" ]; then
  export STUB_ARGV=set
  exec -a "$0" bash "$0" "$@"
fi
printf 'core\t%s\t%s\tenv=%s\n' "$0" "$$" "${CATTINUM_BACKLIGHT:-<unset>}" >>"$STUB_LOG"
[ "${1:-}" = daemon ] || exit 1
case "${2:-}" in --stdout) exit 0 ;; esac
trap 'printf "core-term\t%s\n" "$$" >>"$STUB_LOG"; exit 0' TERM INT
while :; do sleep 0.05; done
STUB
  chmod 755 "$1"
}

launcher_stub_hyprland() { # $1 = path
  cat >"$1" <<'STUB'
#!/usr/bin/env bash
printf 'hyprland\t%s\t%s\t%s\n' "$0" "$$" "$*" >>"$STUB_LOG"
case "${STUB_HYPRLAND:-block}" in
  block)
    trap 'printf "hyprland-term\t%s\n" "$$" >>"$STUB_LOG"; exit 0' TERM INT
    while :; do sleep 0.05; done
    ;;
esac
exit 0
STUB
  chmod 755 "$1"
}

# env -i, a fabricated HOME, every XDG directory inside the sandbox: the same seam
# docs/isolation-and-testing.md requires of the trio probes. /usr/bin:/bin is on PATH so coreutils
# resolve, and it holds no cattinum-core — the stub directory is first, and check 4 proves the
# launcher really ran that file rather than a binary sitting in the tree.
launcher_run() { # $1 = preset CATTINUM_BACKLIGHT (empty to leave it unset), then the script arguments
  local preset="$1"
  shift
  env -i "HOME=$LAUNCH_HOME" "PATH=$LAUNCH_STUB:/usr/bin:/bin" "XDG_CONFIG_HOME=$LAUNCH_CONFIG" \
    "XDG_DATA_HOME=$LAUNCH_DATA" "XDG_STATE_HOME=$LAUNCH_STATE" "XDG_RUNTIME_DIR=$LAUNCH_RT" \
    "STUB_LOG=$LAUNCH_LOG" "STUB_HYPRLAND=$LAUNCH_HYPRLAND" \
    "HYPRLAND_INSTANCE_SIGNATURE=$LAUNCH_SIG" \
    ${preset:+"CATTINUM_BACKLIGHT=$preset"} bash "$LAUNCH_SCRIPT" \
    --backlight-sysfs "$LAUNCH_SYSFS" "$@"
}

# The same launcher run with $XDG_RUNTIME_DIR taken away, and the argv-recording shims ahead of the
# stubs on PATH: what this measures is the command the launcher asked the shell for, not the damage it
# could do. $1 = "unset" or "empty", then the script arguments; stdout and stderr come back together.
launcher_run_no_rt() {
  local state="$1" rt=()
  shift
  [ "$state" = "empty" ] && rt=("XDG_RUNTIME_DIR=")
  : >"$LAUNCH_GUARDLOG"
  : >"$LAUNCH_LOG"
  env -i "HOME=$LAUNCH_HOME" "PATH=$LAUNCH_GUARDBIN:$LAUNCH_STUB:/usr/bin:/bin" \
    "XDG_CONFIG_HOME=$LAUNCH_CONFIG" "XDG_DATA_HOME=$LAUNCH_DATA" "XDG_STATE_HOME=$LAUNCH_STATE" \
    ${rt[@]+"${rt[@]}"} "STUB_LOG=$LAUNCH_LOG" "STUB_HYPRLAND=block" \
    "GUARD_LOG=$LAUNCH_GUARDLOG" "HYPRLAND_INSTANCE_SIGNATURE=$LAUNCH_SIG" \
    timeout 10 bash "$LAUNCH_SCRIPT" --backlight-sysfs "$LAUNCH_SYSFS" "$@" 2>&1
}

# The stubs block by design, so a launcher that got past its guard has to be bounded, and whatever it
# started has to be reaped by name: the row is judging the refusal, not inheriting a hung gate.
launcher_reap_log() {
  local pid
  while IFS= read -r pid; do
    [ -n "$pid" ] && daemon_live "$pid" && kill -KILL "$pid" 2>/dev/null
  done < <(awk -F'\t' '$1=="core" || $1=="hyprland" {print $3}' "$LAUNCH_LOG")
}

# Bounded join, then reap: a bare `wait` on a child the launcher never stopped would hang the gate.
launcher_join() { # $1 = pid; the exit status is the caller's $?
  local pid="$1" i
  for ((i = 0; i < DAEMON_TICKS; i++)); do
    daemon_live "$pid" || break
    sleep 0.05
  done
  daemon_live "$pid" && kill -KILL "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
}

launcher_prepare() { # $1 = absolute repo root under test
  LAUNCH_SCRIPT="$1/scripts/start-session.sh"
  LAUNCH_HOME="$ROOT/$LAUNCH_SB/home"
  LAUNCH_RT="$ROOT/$LAUNCH_SB/runtime"
  LAUNCH_STATE="$ROOT/$LAUNCH_SB/state"
  LAUNCH_CONFIG="$ROOT/$LAUNCH_SB/config"
  LAUNCH_DATA="$ROOT/$LAUNCH_SB/data"
  LAUNCH_STUB="$ROOT/$LAUNCH_SB/stubbin"
  LAUNCH_LOG="$ROOT/$LAUNCH_SB/stub.log"
  LAUNCH_SYSFS="$ROOT/$LAUNCH_SB/sysfs"
  LAUNCH_GUARDBIN="$ROOT/$LAUNCH_SB/guardbin"
  LAUNCH_GUARDLOG="$ROOT/$LAUNCH_SB/guard.log"
  LAUNCH_SIG="gate-sig-$$"
  rm -rf -- "$LAUNCH_SB"
  mkdir -p "$LAUNCH_HOME" "$LAUNCH_RT/cattinum" "$LAUNCH_STATE" "$LAUNCH_CONFIG" \
    "$LAUNCH_DATA" "$LAUNCH_STUB" "$LAUNCH_SYSFS"
  launcher_guard_bin "$LAUNCH_GUARDBIN"
  launcher_stub_core "$LAUNCH_STUB/cattinum-core"
  launcher_stub_hyprland "$LAUNCH_STUB/start-hyprland"
  : >"$LAUNCH_LOG"
}

launcher_device() { # $1 = sysfs dir, $2 = name, $3 = max_brightness, $4 = type
  local dir="$1/$2"
  mkdir -p "$dir"
  printf '12\n' >"$dir/actual_brightness"
  printf '%s\n' "$3" >"$dir/max_brightness"
  [ -z "$4" ] || printf '%s\n' "$4" >"$dir/type"
}

# One launcher run against a fabricated /sys/class/backlight. The value the row reads back is the one
# the daemon child was handed in its environment, which is how the OSD gets it (docs/SPEC.md §0 note 3).
launcher_backlight() { # $1 = name, $2 = preset, $3 = expected, $4 = stderr pattern, $5 = devices
  local name="$1" preset="$2" want="$3" warn="$4" devices="$5" err got spec
  local -a specs=()
  LAUNCH_SYSFS="$ROOT/$LAUNCH_SB/sysfs-$name"
  rm -rf -- "$LAUNCH_SYSFS"
  mkdir -p "$LAUNCH_SYSFS"
  IFS=, read -ra specs <<<"$devices"
  for spec in "${specs[@]}"; do
    [ -n "$spec" ] || continue
    launcher_device "$LAUNCH_SYSFS" "${spec%%:*}" "$(cut -d: -f2 <<<"$spec")" "$(cut -d: -f3 <<<"$spec")"
  done
  : >"$LAUNCH_LOG"
  err="$(launcher_run "$preset" 2>&1 >/dev/null)"
  got="$(awk -F'\t' '$1=="core"{print $4}' "$LAUNCH_LOG" | tail -1)"
  [ "$got" = "env=$want" ] || {
    printf 'backlight %s: the daemon was handed "%s", expected "%s"\n' "$name" "$got" "env=$want"
    return 1
  }
  [ -z "$warn" ] || grep -qE -- "$warn" <<<"$err" || {
    printf 'backlight %s: left the name %s but logged nothing about it: %s\n' "$name" "$want" "$err"
    return 1
  }
  return 0
}

check_launcher_handoff_impl() {
  local root="${1:-.}" repo_dir rowlabel want got out rc lpid dpid hpid state problems=() row
  local -a fields=()
  repo_dir="$(cd -- "$root" && pwd)"
  if [ ! -f "$repo_dir/scripts/start-session.sh" ]; then
    printf 'scripts/start-session.sh is missing from %s\n' "$root"
    return 1
  fi
  launcher_prepare "$repo_dir"

  # 1. --stamp records the compositor's signature: a 0600 file inside a 0700 directory, created here
  # because nothing else may make it (docs/SPEC.md §3 gives the launcher that file).
  LAUNCH_HYPRLAND=exit
  out="$(launcher_run '' --stamp 2>&1)"
  rc=$?
  [ "$rc" -eq 0 ] || problems+=("--stamp exited $rc: $(printf '%s' "$out" | head -1)")
  [ "$(cat "$LAUNCH_RT/cattinum/hypr.sig" 2>/dev/null)" = "$LAUNCH_SIG" ] ||
    problems+=("--stamp wrote the wrong signature")
  [ "$(stat -c '%a' "$LAUNCH_RT/cattinum/hypr.sig" 2>/dev/null)" = "600" ] ||
    problems+=("hypr.sig is not 0600")
  [ "$(stat -c '%a' "$LAUNCH_RT/cattinum")" = "700" ] ||
    problems+=("the stamped runtime directory is not 0700")

  # 2. a signature that cannot name a session is refused instead of written: the file that was there
  # keeps its content, so a half-written sig can never aim a reload at an instance that is gone.
  for want in "empty:" "whitespace:two lines" "newline:$(printf 'two\nlines')"; do
    rowlabel="${want%%:*}"
    LAUNCH_SIG="${want#*:}"
    printf 'sentinel\n' >"$LAUNCH_RT/cattinum/hypr.sig"
    out="$(launcher_run '' --stamp 2>&1)"
    rc=$?
    [ "$rc" -ne 0 ] || problems+=("--stamp accepted a $rowlabel signature")
    [ "$(cat "$LAUNCH_RT/cattinum/hypr.sig")" = "sentinel" ] ||
      problems+=("--stamp overwrote hypr.sig with a $rowlabel value")
  done

  # 3. the signature reaches the file from inside the session, which is the only place it is known.
  # The command string is concatenated at runtime, so the two halves are asked for separately.
  grep -qE "hl[.]exec_cmd[(].*--stamp" "$repo_dir/hypr/hyprland.lua" &&
    grep -qF "/scripts/start-session.sh" "$repo_dir/hypr/hyprland.lua" ||
    problems+=("hypr/hyprland.lua never calls the launcher with --stamp")

  # 4-5. launch mode against the stubs: stale signature removed before the handoff, the handoff
  # naming the repo config, the bus held by the PATH stub, and the session exit reaping all of it.
  LAUNCH_HYPRLAND=block
  LAUNCH_SIG="fresh-instance"
  : >"$LAUNCH_LOG"
  printf 'crashed-session-sig\n' >"$LAUNCH_RT/cattinum/hypr.sig"
  launcher_run '' >"$ROOT/$LAUNCH_SB/launcher.log" 2>&1 &
  lpid=$!
  if ! daemon_wait 'grep -q "^hyprland" "$LAUNCH_LOG" && grep -q "^core" "$LAUNCH_LOG"'; then
    problems+=("the launcher never handed off: $(head -1 "$ROOT/$LAUNCH_SB/launcher.log")")
  else
    want="-- --config $repo_dir/hypr/hyprland.lua"
    got="$(awk -F'\t' '$1=="hyprland"{print $4}' "$LAUNCH_LOG" | tail -1)"
    [ "$got" = "$want" ] || problems+=("the handoff ran \"$got\" instead of \"$want\"")
    [ ! -e "$LAUNCH_RT/cattinum/hypr.sig" ] ||
      problems+=("the launcher handed off with a stale hypr.sig still in place")
    hpid="$(awk -F'\t' '$1=="hyprland"{print $3}' "$LAUNCH_LOG" | tail -1)"
    dpid="$(awk -F'\t' '$1=="core"{print $3}' "$LAUNCH_LOG" | tail -1)"
    [ "$(cat "$LAUNCH_RT/cattinum/core.pid" 2>/dev/null)" = "$dpid" ] ||
      problems+=("core.pid does not name the daemon the launcher started")
    got="$(tr '\0' '\n' <"/proc/$dpid/cmdline" 2>/dev/null | head -1)"
    [ "$got" = "$LAUNCH_STUB/cattinum-core" ] ||
      problems+=("the daemon the launcher started is \"$got\", not the stub on PATH")

    kill -TERM "$hpid" 2>/dev/null || problems+=("the session stub is not running")
    daemon_wait '! daemon_live "$hpid"' || problems+=("the session stub never exited")
    daemon_wait '! daemon_live "$lpid"' || problems+=("the launcher outlived the session it started")
    launcher_join "$lpid"
    rc=$?
    [ "$rc" -eq 0 ] || problems+=("the launcher exited $rc after the session ended")
    daemon_live "$dpid" && problems+=("the daemon outlived the session")
    grep -q '^core-term' "$LAUNCH_LOG" || problems+=("the daemon was never sent SIGTERM")
    [ ! -e "$LAUNCH_RT/cattinum/core.pid" ] || problems+=("core.pid survived teardown")
    [ ! -d "$LAUNCH_RT/cattinum" ] || problems+=("teardown left the runtime directory behind")
  fi

  LAUNCH_HYPRLAND=exit

  # 6. the pidfile is trusted by argv, both directions. A recycled pid (this one is a `sleep`) must
  # start a daemon; a live pid whose argv is the daemon must not start a second one.
  sleep 300 &
  dpid=$!
  mkdir -p "$LAUNCH_RT/cattinum"
  printf '%s\n' "$dpid" >"$LAUNCH_RT/cattinum/core.pid"
  : >"$LAUNCH_LOG"
  launcher_run '' >/dev/null 2>&1
  got="$(awk -F'\t' '$1=="core"{print $3}' "$LAUNCH_LOG" | tail -1)"
  { [ -n "$got" ] && [ "$got" != "$dpid" ]; } ||
    problems+=("a pidfile whose argv is not cattinum-core started no daemon")
  daemon_live "$dpid" || problems+=("the launcher stopped a process it did not start")
  kill -TERM "$dpid" 2>/dev/null
  launcher_join "$dpid"

  mkdir -p "$LAUNCH_RT/cattinum"
  : >"$LAUNCH_LOG"
  : >"$LAUNCH_LOG.pre"
  STUB_LOG="$LAUNCH_LOG.pre" "$LAUNCH_STUB/cattinum-core" daemon &
  hpid=$!
  # The stub replaces its own image before it logs, so that line is what makes its /proc argv final;
  # writing the pidfile any earlier would race the exec and report a mismatch the launcher must not see.
  if ! daemon_wait 'grep -q "^core" "$LAUNCH_LOG.pre"'; then
    problems+=("the pre-started daemon never came up, so the adopt case measured nothing")
  fi
  printf '%s\n' "$hpid" >"$LAUNCH_RT/cattinum/core.pid"
  launcher_run '' >/dev/null 2>&1
  grep -q '^hyprland' "$LAUNCH_LOG" ||
    problems+=("the adopt case never reached the handoff, so it proved nothing about the pidfile")
  ! grep -q '^core' "$LAUNCH_LOG" || problems+=("a second daemon started while the pidfile named a live one")
  daemon_wait '! daemon_live "$hpid"' || problems+=("the adopted daemon was left running")
  launcher_join "$hpid"
  grep -q '^core-term' "$LAUNCH_LOG.pre" || problems+=("the adopted daemon was never sent SIGTERM")

  # 7. backlight resolution, one branch per row, against a fabricated sysfs tree.
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    IFS='|' read -ra fields <<<"$row"
    if ! out="$(launcher_backlight "${fields[0]:-}" "${fields[1]:-}" "${fields[2]:-}" \
      "${fields[3]:-}" "${fields[4]:-}")"; then
      problems+=("$out")
    fi
  done <<'CASES'
none||<unset>||
single||intel_backlight||intel_backlight:100:raw
max-zero||<unset>||webcam0:0:raw
tie||<unset>|aux.*panel|panel:100:raw,aux:50:raw
ranked||gpu||lcd:100:platform,gpu:80:raw
preset-kept|panel|panel||panel:100:raw,aux:50:raw
preset-missing|no-such-device|<unset>|no-such-device|panel:100:raw
preset-dark|webcam0|<unset>|webcam0|webcam0:0:raw
CASES

  # 8. an unknown flag fails closed instead of launching a half-configured session.
  out="$(launcher_run '' --frobnicate 2>&1)"
  rc=$?
  [ "$rc" -ne 0 ] || problems+=("--frobnicate exited $rc instead of refusing")
  printf '%s' "$out" | grep -qF 'usage: bash scripts/start-session.sh' ||
    problems+=("the unknown flag printed no usage line")

  # 9. no $XDG_RUNTIME_DIR — absent or empty — means no session directory, in either branch. The shape
  # this exists to catch is a guard that reports and does not stop: `die` inside a command substitution
  # ends the subshell, the script carries on with an empty path, and every "$SESSION_DIR/..." below
  # names the root of the filesystem instead. The shims on PATH hold the argv the launcher asked for,
  # so the verdict comes from that command and not from whether / happens to be writable.
  for state in unset empty; do
    for row in --stamp launch; do
      mkdir -p "$LAUNCH_RT/cattinum"
      printf 'sentinel\n' >"$LAUNCH_RT/cattinum/hypr.sig"
      if [ "$row" = "--stamp" ]; then
        out="$(launcher_run_no_rt "$state" --stamp)"
      else
        out="$(launcher_run_no_rt "$state")"
      fi
      rc=$?
      launcher_reap_log
      [ "$rc" -ne 0 ] || problems+=("XDG_RUNTIME_DIR $state, $row: exited $rc instead of refusing")
      printf '%s' "$out" | grep -qF 'XDG_RUNTIME_DIR' ||
        problems+=("XDG_RUNTIME_DIR $state, $row: stopped without naming the variable: $(printf '%s' "$out" | head -1)")
      grep -qE '^(core|hyprland)' "$LAUNCH_LOG" &&
        problems+=("XDG_RUNTIME_DIR $state, $row: spawned a stub anyway: $(head -1 "$LAUNCH_LOG")")
      [ -s "$LAUNCH_GUARDLOG" ] &&
        problems+=("XDG_RUNTIME_DIR $state, $row: asked the shell for $(head -1 "$LAUNCH_GUARDLOG" | tr '\t' ' ')")
      [ "$(cat "$LAUNCH_RT/cattinum/hypr.sig" 2>/dev/null)" = "sentinel" ] ||
        problems+=("XDG_RUNTIME_DIR $state, $row: wrote hypr.sig after refusing")
    done
  done

  daemon_cleanup
  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi
  printf 'launcher: stub on PATH proven by /proc argv, hypr.sig stamped+refused+cleared before handoff, handoff argv recorded, SIGTERM teardown reaps the daemon and removes the runtime dir, pidfile trusted by argv both ways, backlight resolved, unknown flag refused, absent or empty XDG_RUNTIME_DIR refused in both branches with no create/delete argv recorded\n'
  return 0
}

check_launcher_handoff() {
  check_launcher_handoff_impl .
}

# One throwaway crate per cargo break fixture, with the repo root's siblings so the
# path-dependent tests of the real crate still pass inside it.
break_clone_crate() {
  local base="$OUT/break/rust-clone"
  rm -rf -- "$base"
  mkdir -p "$base/core"
  cp core/Cargo.toml core/Cargo.lock "$base/core/"
  cp -r core/src core/tests "$base/core/"
  cp -r theme hypr quickshell terminal "$base/"
  printf '%s' "${base#"$ROOT"/}/core"
}

# ---- T008: the shell widgets ----

# QuickShell 0.3.2 ships every plugin statically: each qmldir carries `linktarget` and no .so exists on
# the box, so qmllint works from the installed .qmltypes alone. Three warnings are properties of that
# tree rather than of the file being linted, and each is pinned by its own message below:
#   - the window interfaces are exported with `isCreatable: false` although the runtime creates them, so
#     any PanelWindow/FloatingWindow/PopupWindow declaration is reported as uncreatable;
#   - a list property whose element type is not exported declaratively (`Hyprland.workspaces`, whose
#     element type is `UntypedObjectModel`) is reported as an unresolved type;
#   - qmllint does not read a linted file's own directory qmldir when the file is given by path, so a
#     singleton definition says its qmldir omits it even though every consumer resolves it.
# Everything else fails the row. `[missing-property]` in particular is the class no scanner can replace:
# it is what catches a member renamed on the library side, and it only appears while the type resolves,
# which is why the row also proves itself red against a planted member name.
QML_LINT_NOISE='Type (PanelWindow|FloatingWindow|PopupWindow) is not creatable|not declared as singleton in qmldir but using pragma Singleton|This is likely due to a missing dependency entry'

# The public Quickshell.Hyprland module carries an empty `Module {}` in its own typeinfo file: its types
# live in Quickshell.Hyprland._Ipc and reach QML through the plugin that is statically linked here. With
# no plugin binary to read, qmllint fails that import and stops resolving every Hyprland member, so the
# row points the public module name at the typeinfo that actually holds it. Nothing is invented: the
# bytes come from the installed tree, and a member renamed there stops resolving for the row too.
qml_hyprland_shim() { # $1 = installed qml dir, $2 = shim dir
  local src="$1/Quickshell/Hyprland/_Ipc" types
  types="$(ls "$src"/*.qmltypes 2>/dev/null | head -1)"
  [ -n "$types" ] || return 1
  rm -rf -- "$2"
  mkdir -p "$2/Quickshell/Hyprland" || return 1
  cp "$types" "$2/Quickshell/Hyprland/module.qmltypes" || return 1
  printf 'module Quickshell.Hyprland\ntypeinfo module.qmltypes\n' > "$2/Quickshell/Hyprland/qmldir" || return 1
  return 0
}

qml_lint_bin() {
  local c
  for c in /usr/lib/qt6/bin/qmllint "$(command -v qmllint 2>/dev/null)"; do
    [ -n "$c" ] && [ -x "$c" ] || continue
    "$c" --version 2>/dev/null | grep -qE 'qmllint (6|7)\.' || continue
    printf '%s' "$c"
    return 0
  done
  return 1
}

# The import path is the host's type info plus the shim: a directory import such as `import "state"`
# resolves relative to the linted file, which is why the same two entries serve the repo and a break
# copy alike (measured: the four plants bite with no copy-specific `-I`).

qml_lint_file() { # $1 = file; reads QML_LINT_BIN and QML_LINT_INCLUDES
  local hits
  # -a: qmllint echoes the offending source line, so a message with a multibyte character in a
  # comment would otherwise make grep call its own input binary and drop the rest of the output.
  # An Error: line is kept too: a file the linter cannot read at all is not a clean file.
  hits="$("$QML_LINT_BIN" "${QML_LINT_INCLUDES[@]}" "$1" 2>&1 \
    | grep -a -E '^(Warning|Error):' | grep -avE "$QML_LINT_NOISE" || true)"
  [ -n "$hits" ] || return 0
  printf '%s\n' "$hits"
  return 1
}

qml_handwritten() { # $1 = root; hand-written QML, i.e. everything the theme generator does not own
  local f
  while IFS= read -r f; do
    [ "$f" = "$1/quickshell/theme/Theme.qml" ] || printf '%s\n' "$f"
  done < <(qml_all_qml "$1")
}

qml_all_qml() { # $1 = root
  [ -d "$1/quickshell" ] || return 0
  find "$1/quickshell" -name '*.qml' -print | sort
}

# Qt gives every handler an implicit parameter (`data` on a MouseArea, the buffer argument a parser
# hands its read signal) and every Item an implicit `data` property. Reading the implicit name inside a
# handler body is the bug: it silently shadows whatever the object two levels up holds, and it reads as
# nothing at all when the shadow is missing. A declaration line (`data: [...]`) is the default property
# working as documented and must not be flagged, which is why this walks bodies, not lines.
QML_PARAM_AWK='
function strip(s) { gsub(/"[^"]*"/, "S", s); gsub(/\/\/.*/, "", s); return s }
function implicit(s) {
  return (s ~ /(^|[^A-Za-z0-9_.])data([^A-Za-z0-9_]|$)/ || s ~ /(^|[^A-Za-z0-9_.])mouse([^A-Za-z0-9_]|$)/)
}
FNR == 1 { inbody = 0; depth = 0 }
{
  line = strip($0)
  if (inbody) {
    opn = gsub(/\{/, "{", line); clos = gsub(/\}/, "}", line)
    if (implicit(line)) printf "%s:%d: handler body reads an implicit Qt parameter\n", FILENAME, FNR
    depth += opn - clos
    if (depth <= 0) inbody = 0
    next
  }
  if (line ~ /^[ \t]*(on[A-Z][A-Za-z0-9_]*[ \t]*:|function[ \t])/) {
    opn = gsub(/\{/, "{", line); clos = gsub(/\}/, "}", line)
    if (opn > clos) { depth = opn - clos; inbody = 1; next }
    if (implicit(line)) printf "%s:%d: handler body reads an implicit Qt parameter\n", FILENAME, FNR
  }
}
'

# A delegate/model/highlight clause attached to an object that is not a view is a config-load abort: the
# shell refuses to build the component and the session is a black screen. qmllint only sees it while the
# enclosing type resolves, and the enclosing types here are exactly the ones that do not resolve (the
# window module is uncreatable to the linter, and a Hyprland list property has no declarative element
# type), so this owns the check. The stack is built from real braces with strings and comments removed,
# because a JS object literal inside a function body is not an object declaration.
QML_CLAUSE_AWK='
function strip(s) { gsub(/"[^"]*"/, "T", s); gsub(/\/\/.*/, "", s); return s }
function isview(t) {
  return (t == "Repeater" || t == "ListView" || t == "GridView" || t == "ColumnView" || t == "PathView" \
          || t == "TableView" || t == "TreeView" || t == "Instantiator" || t == "Variants")
}
BEGIN { top = 0 }
{
  line = strip($0)
  if (match(line, /^[ \t]*(delegate|model|highlight|footer|header)[ \t]*:/)) {
    owner = ""
    for (i = top; i >= 1; i--) if (kind[i] == "object") { owner = name[i]; break }
    clause = line
    sub(/^[ \t]*/, "", clause)
    sub(/[ \t]*:.*/, "", clause)
    if (owner == "") printf "%s:%d: %s clause outside any object\n", FILENAME, FNR, clause
    else if (!isview(owner)) printf "%s:%d: %s clause on %s, which is not a view\n", FILENAME, FNR, clause, owner
  }
  n = length(line)
  for (i = 1; i <= n; i++) {
    ch = substr(line, i, 1)
    if (ch == "{") {
      j = i - 1
      while (j >= 1 && substr(line, j, 1) ~ /[ \t]/) j--
      if (j >= 1 && substr(line, j, 1) == ":") tok = ""
      else {
        k = j
        while (k >= 1 && substr(line, k, 1) ~ /[A-Za-z0-9_.]/) k--
        tok = substr(line, k + 1, j - k)
      }
      top++
      if (tok ~ /^[A-Z]/) { kind[top] = "object"; name[top] = tok }
      else { kind[top] = "block"; name[top] = "" }
    } else if (ch == "}" && top > 0) top--
  }
}
'

qml_view_clauses() { # $@ = files; prints every clause that is not inside a view
  awk "$QML_CLAUSE_AWK" "$@"
}

qml_implicit_params() { # $@ = files; prints every handler body reading an implicit parameter
  awk "$QML_PARAM_AWK" "$@"
}

# The Positioners (Row/Column/Grid/Flow) compute their implicit size from their children, so Qt marks
# implicitWidth/implicitHeight read-only on them. Assigning one is not a warning the shell survives: the
# engine refuses the component, every call site reports "Type X unavailable" and the config never loads.
# qmllint 6.12.1 reads the same file and stays silent (verified against the live defect the owner hit),
# so the check cannot be delegated to the linter. Only a clause of the Positioner itself is a problem —
# a child Item may declare its own implicit size — which is why the owner comes off the brace stack
# rather than off the line, with strings and comments removed first.
QML_POSITIONER_AWK='
function strip(s) { gsub(/"[^"]*"/, "T", s); gsub(/\/\/.*/, "", s); return s }
function ispositioner(t) {
  return (t == "Row" || t == "Column" || t == "Grid" || t == "Flow" || t == "Rows" || t == "Columns")
}
FNR == 1 { top = 0 }
{
  line = strip($0)
  if (match(line, /^[ \t]*implicit(Width|Height)[ \t]*:/)) {
    owner = ""
    for (i = top; i >= 1; i--) if (kind[i] == "object") { owner = name[i]; break }
    if (ispositioner(owner)) {
      prop = line
      sub(/^[ \t]*/, "", prop)
      sub(/[ \t]*:.*/, "", prop)
      printf "%s:%d: %s assigned on %s, whose implicit size is read-only\n", FILENAME, FNR, prop, owner
    }
  }
  n = length(line)
  for (i = 1; i <= n; i++) {
    ch = substr(line, i, 1)
    if (ch == "{") {
      j = i - 1
      while (j >= 1 && substr(line, j, 1) ~ /[ \t]/) j--
      if (j >= 1 && substr(line, j, 1) == ":") tok = ""
      else {
        k = j
        while (k >= 1 && substr(line, k, 1) ~ /[A-Za-z0-9_.]/) k--
        tok = substr(line, k + 1, j - k)
      }
      top++
      if (tok ~ /^[A-Z]/) { kind[top] = "object"; name[top] = tok }
      else { kind[top] = "block"; name[top] = "" }
    } else if (ch == "}" && top > 0) top--
  }
}
'

qml_positioner_sizes() { # $@ = files; prints every implicit size assigned on a Positioner
  awk "$QML_POSITIONER_AWK" "$@"
}

check_positioner_size_impl() {
  local root="${1:-.}" d="$OUT/qml-selftest" hits problems=() f
  mkdir -p "$d" || { printf 'cannot write the QML self-test sandbox\n'; return 1; }
  # The two positives are the shapes the live defect took; the three negatives are what the scanner must
  # not grow teeth for, because each of them is legal QML that appears in this shell.
  printf 'import QtQuick\nRow {\n    spacing: 12\n    padding: 6\n    implicitHeight: 28 + padding * 2\n    Rectangle { width: 10; height: 28 }\n}\n' > "$d/pos-row-height.qml"
  printf 'import QtQuick\nColumn {\n    implicitWidth: 320\n}\n' > "$d/pos-column-width.qml"
  printf 'import QtQuick\nItem {\n    implicitHeight: 34\n    Row { spacing: 6 }\n}\n' > "$d/pos-item-ok.qml"
  printf 'import QtQuick\nRow {\n    Rectangle {\n        implicitHeight: 30\n    }\n}\n' > "$d/pos-child-ok.qml"
  printf 'import QtQuick\nRow {\n    padding: 6\n    // implicitHeight: 34\n}\n' > "$d/pos-comment-ok.qml"

  for f in pos-row-height pos-column-width; do
    hits="$(qml_positioner_sizes "$d/$f.qml")"
    [ -n "$hits" ] || problems+=("the scanner let a read-only size assignment through in $f")
  done
  for f in pos-item-ok pos-child-ok pos-comment-ok; do
    hits="$(qml_positioner_sizes "$d/$f.qml")"
    [ -z "$hits" ] || problems+=("the scanner flagged $f: $hits")
  done
  local files=()
  while IFS= read -r q; do files+=("$q"); done < <(qml_all_qml "$root")
  [ ${#files[@]} -gt 0 ] || { printf 'no QML under %s while T008 is open\n' "$root"; return 1; }
  hits="$(qml_positioner_sizes "${files[@]}")"
  [ -z "$hits" ] || problems+=("repo QML: $hits")

  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi
  printf 'positioner size: %d QML files scanned, no implicit size written on a Positioner (self-test flags a Row height and a Column width, passes an Item, a child Rectangle and a comment)\n' "${#files[@]}"
  return 0
}

check_positioner_size() {
  check_positioner_size_impl .
}

# ---- the singleton names the shell declares, against the names QtQuick already owns ----

# `import QtQuick` exports a type named `Palette` (`QQuickPalette`, registered inside libQt6Quick, which is
# why it appears in no installed `.qmltypes` to grep). The ambient name wins over a singleton of the same
# name declared by a directory the file imports, and reversing the two import lines does not change the
# winner (measured on this host against the shipped `theme/qmldir`). The symptom is not an error: the
# component mounts, every member read comes back `undefined`, and the widget renders with library defaults
# while the only evidence is a runtime warning per assignment site. No static scan can see a name the
# runtime owns, so the row asks the runtime: a name declared by a shell `qmldir` must read as `undefined`
# under a probe that imports QtQuick and nothing from this repo.
qml_probe_bin() {
  local c
  for c in /usr/lib/qt6/bin/qmltestrunner "$(command -v qmltestrunner 2>/dev/null)"; do
    [ -n "$c" ] && [ -x "$c" ] || continue
    printf '%s' "$c"
    return 0
  done
  return 1
}

check_singleton_names_impl() {
  local root="${1:-.}" runner dir probe out payload n name seen rc sep problems=() names=()
  runner="$(qml_probe_bin)" || { printf 'no Qt6 qmltestrunner on this host\n'; return 2; }
  while IFS= read -r n; do
    [ -n "$n" ] && names+=("$n")
  done < <(grep -h '^singleton ' "$root"/quickshell/*/qmldir 2>/dev/null \
    | awk '$1 == "singleton" && $2 ~ /^[A-Za-z_][A-Za-z0-9_]*$/ { print $2 }' | sort -u)
  [ ${#names[@]} -gt 0 ] || { printf 'no singleton declared in %s/quickshell/*/qmldir while T008 is open\n' "$root"; return 1; }

  dir="$OUT/qml-singleton"
  rm -rf -- "$dir"
  mkdir -p "$dir" || { printf 'cannot write the singleton-name sandbox\n'; return 1; }
  probe="$dir/probe.qml"
  {
    printf 'import QtQuick\nimport QtTest\n\nTestCase {\n    name: "SingletonNames"\n\n'
    printf '    function test_probe() {\n        var names = ['
    sep=""
    for n in "${names[@]}" Qt; do
      printf '%s"%s"' "$sep" "$n"
      sep=","
    done
    printf '];\n        for (var i = 0; i < names.length; i++)\n'
    printf '            console.log("QMLNAME " + names[i] + " " + eval("typeof " + names[i]));\n    }\n}\n'
  } > "$probe" || { printf 'cannot write the QtQuick probe\n'; return 1; }

  # env -i: the verdict must come from the installed Qt6 table, not from a QML import path this session
  # happens to carry. offscreen because a runner that needs a display is a runner this gate cannot start.
  out="$(env -i PATH="$PATH" HOME="$HOME" QT_QPA_PLATFORM=offscreen "$runner" -input "$probe" 2>&1)"
  rc=$?
  rm -rf -- "$dir"

  [ "$rc" -eq 0 ] || { printf 'the QtQuick runner exited %d\n' "$rc"; return 1; }
  printf '%s\n' "$out" | grep -q 'Using QtTest library 6\.' || {
    printf 'no Qt6 test runner behind %s\n' "$runner"
    return 2
  }
  # QtTest prefixes every console line with its own record (`QDEBUG : runner::Suite::fn() qml: `), so the
  # payload is taken by shape rather than by field position.
  payload="$(printf '%s\n' "$out" | grep -a -o 'QMLNAME [A-Za-z_][A-Za-z0-9_]* [a-z]*' || true)"
  # The control is what keeps the row from passing on an empty answer: the probe must have evaluated and
  # must be able to report a name as taken.
  printf '%s\n' "$payload" | grep -qx 'QMLNAME Qt object' || {
    printf 'the QtQuick probe printed no verdict\n'
    return 1
  }

  for name in "${names[@]}"; do
    seen="$(printf '%s\n' "$payload" | awk -v want="$name" '$2 == want { print $3 }' | head -1)"
    if [ -z "$seen" ]; then
      problems+=("$name: the probe printed no line for it")
    elif [ "$seen" != "undefined" ]; then
      problems+=("$name is exported by QtQuick (typeof $name = $seen), so the shell cannot use it as a singleton name")
    fi
  done
  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi
  printf 'singleton names: %d qmldir singleton name(s) read as undefined under a bare QtQuick import (Qt control reads object, runner is Qt6, no repo import in the probe)\n' "${#names[@]}"
  return 0
}

check_singleton_names() {
  check_singleton_names_impl .
}

# ---- the geometry a layer surface is actually given: the anchors form and the window's own size ----
#
# `anchors` on a QuickShell window is a value type of four bools (quickshell-window.qmltypes declares
# left/right/top/bottom), so `anchors: ["top", "left", "right"]` assigns nothing: the surface stays
# unanchored and the compositor centres it. Both faults are invisible to qmllint — a JS list is not
# type-checked against a value type, and a clause that was never written is not a wrong clause — and
# both were measured on a live session: the bar arrived as a 100x100 surface at the centre of the screen
# with the pills clipped at its edge. The row reads the window bodies themselves, so it needs no Qt
# binary and runs on CI. Only clauses at the window's own level count; a card inside the window is
# allowed to set its height. Nested window declarations are not graded (none exist in this tree).
QML_WINDOW_AWK='
function strip(s) { gsub(/"[^"]*"/, "S", s); gsub(/\/\/.*/, "", s); return s }
FNR == 1 { win = ""; depth = 0; blk = 0 }
{
  # Block comments are blanked with state: a clause inside one must not hide from the scan, and a clause
  # commented out must not raise a hit.
  raw = $0
  if (blk) {
    if (match(raw, /\*\//)) { raw = substr(raw, RSTART + RLENGTH); blk = 0 } else { raw = "" }
  }
  if (match(raw, /\/\*/)) {
    head = substr(raw, 1, RSTART - 1); rest = substr(raw, RSTART + 2)
    if (match(rest, /\*\//)) raw = head substr(rest, RSTART + RLENGTH); else { raw = head; blk = 1 }
  }
  line = strip(raw)
  if (line ~ /anchors[ \t]*:[ \t]*\[/)
    printf "%s:%d: anchors written as a list, which anchors nothing (the type is four bools: anchors.top: true)\n", FILENAME, FNR
  opn = gsub(/\{/, "{", line); clos = gsub(/\}/, "}", line)
  if (win == "") {
    if (line ~ /^[ \t]*(PanelWindow|FloatingWindow)[ \t]*\{/) {
      win = line
      sub(/^[ \t]*/, "", win); sub(/[ \t]*\{.*/, "", win)
      windline = FNR; startdepth = depth; has_w = 0; has_h = 0; badsize = ""
    }
  } else {
    if (win == "FloatingWindow" && depth > startdepth && line ~ /WlrLayershell[ \t]*\./)
      printf "%s:%d: FloatingWindow carries a WlrLayershell attachment, which has no layer-shell surface to bind and aborts the config load without an error\n", FILENAME, FNR
    if (depth == startdepth + 1) {
      if (line ~ /^[ \t]*implicitWidth[ \t]*:/) has_w = 1
      if (line ~ /^[ \t]*implicitHeight[ \t]*:/) has_h = 1
      if (line ~ /^[ \t]*width[ \t]*:/) badsize = (badsize == "" ? "width" : badsize ", width")
      if (line ~ /^[ \t]*height[ \t]*:/) badsize = (badsize == "" ? "height" : badsize ", height")
    }
    if (depth + opn - clos <= startdepth) {
      if (!has_w) printf "%s:%d: %s declares no implicitWidth, so the surface keeps the 100x100 default\n", FILENAME, windline, win
      if (!has_h) printf "%s:%d: %s declares no implicitHeight, so the surface keeps the 100x100 default\n", FILENAME, windline, win
      if (badsize != "") printf "%s:%d: %s sets %s directly; QuickShell sizes a window from its implicit size\n", FILENAME, windline, win, badsize
      win = ""
    }
  }
  depth += opn - clos
}
END { if (win != "") printf "%s:%d: the %s block never closed, so its size clauses were not read\n", FILENAME, windline, win }
'

check_window_geometry_impl() {
  local root="${1:-.}" hits nwin
  local files=()
  while IFS= read -r f; do files+=("$f"); done < <(qml_all_qml "$root")
  [ ${#files[@]} -gt 0 ] || { printf 'no QML under %s while T008 is open\n' "$root"; return 1; }
  nwin="$(grep -hE '^[[:space:]]*(PanelWindow|FloatingWindow)[[:space:]]*\{' "${files[@]}" 2>/dev/null | wc -l)"
  [ "$nwin" -gt 0 ] || { printf 'no window object declared under %s/quickshell while T008 is open\n' "$root"; return 1; }
  hits="$(awk "$QML_WINDOW_AWK" "${files[@]}" 2>&1)"
  if [ -n "$hits" ]; then
    printf '%s\n' "$hits"
    return 1
  fi
  printf 'window geometry: %d QML file(s) and %d window object(s), every window naming implicitWidth and implicitHeight at its own level, no anchors list, no direct window size, no WlrLayershell on a FloatingWindow\n' "${#files[@]}" "$nwin"
  return 0
}

check_window_geometry() {
  check_window_geometry_impl .
}

check_osd_sources_impl() {
  local root="${1:-.}" lint types shim f hits problems=() n hex dup primed spawns=()
  lint="$(qml_lint_bin)" || { printf 'no Qt6 qmllint on this host\n'; return 2; }
  types="$(dirname "$(dirname "$(readlink -f "$lint")")")/qml"
  [ -f "$types/Quickshell/quickshell-core.qmltypes" ] || { printf 'QuickShell installed type info absent\n'; return 2; }
  shim="$OUT/qml/shim"
  qml_hyprland_shim "$types" "$shim" || { printf 'QuickShell Hyprland type info absent under %s\n' "$types"; return 2; }
  QML_LINT_BIN="$lint"
  QML_LINT_INCLUDES=(-I "$shim" -I "$types")

  local files=()
  while IFS= read -r f; do files+=("$f"); done < <(qml_all_qml "$root")
  [ ${#files[@]} -gt 0 ] || { printf 'no QML under %s while T008 is open\n' "$root"; return 1; }

  for f in "${files[@]}"; do
    if ! hits="$(qml_lint_file "$f")"; then
      problems+=("$(printf '%s' "$hits" | tr '\n' ' ')")
    fi
  done

  local hw=()
  while IFS= read -r f; do hw+=("$f"); done < <(qml_handwritten "$root")
  for f in bar/Bar.qml osd/Osd.qml shell.qml; do
    [ -f "$root/quickshell/$f" ] || problems+=("quickshell/$f is missing")
  done

  # §6 makes the OSD listen to the device, not the keybind: the two Pipewire defaults are the audio
  # half and the kernel backlight attributes are the panel half.
  local osd="$root/quickshell/osd/Osd.qml"
  if [ -f "$osd" ]; then
    grep -q 'Pipewire.defaultAudioSink' "$osd" || problems+=("Osd.qml does not watch the default audio sink")
    grep -q 'Pipewire.defaultAudioSource' "$osd" || problems+=("Osd.qml does not watch the default audio source")
    grep -q 'FileView' "$osd" || problems+=("Osd.qml reads no file source")
    grep -q 'actual_brightness' "$osd" || problems+=("Osd.qml does not read the backlight attribute")
    grep -q 'max_brightness' "$osd" || problems+=("Osd.qml does not read the backlight maximum")
    grep -q 'CATTINUM_BACKLIGHT' "$osd" || problems+=("Osd.qml does not read the device name the launcher exported")
    # The first read of a device is a baseline. Deleting the guard turns login into a flash of every
    # card, so the guard has to be reachable before the one call site that shows a card.
    primed="$(grep -n 'seen\[kind\] === undefined' "$osd" | head -1 | cut -d: -f1)"
    n="$(grep -n 'Ui.showOsd(' "$osd" | head -1 | cut -d: -f1)"
    [ -n "$primed" ] && [ -n "$n" ] && [ "$primed" -lt "$n" ] \
      || problems+=("the baseline guard does not precede the card call site in Osd.qml")
  fi

  # One place asks for a card, and counting that place is the business of the row that owns the state
  # singleton (`UI state`, T010) rather than of the widget sources graded here.

  # The shell spawns nothing: the helpers that need a missing binary are Hyprland binds and stay silent
  # there (§6), so a Process here would be a key route through the shell plus a subprocess per event.
  # One file is excepted by name, on the owner's ruling: §214 makes the notification server ask the
  # session bus who holds the name before that server may exist, and QuickShell gives QML no way to read
  # a D-Bus reply without a process. The exception is one path wide — `spawn-outside-exempt` plants a
  # Process in a file that is not it, and the row has to say so.
  local spawns=()
  for f in "${hw[@]}"; do
    case "$f" in
      */notifications/Notifications.qml) continue ;;
    esac
    spawns+=("$f")
  done
  n="$(grep -rlE 'Process[[:space:]]*\{' "${spawns[@]}" 2>/dev/null | wc -l)"
  [ "$n" -eq 0 ] || problems+=("the shell spawns a process in $n file(s)")
  n="$(grep -rlE 'repeat:[[:space:]]*true' "${hw[@]}" 2>/dev/null | wc -l)"
  [ "$n" -eq 0 ] || problems+=("a repeating timer (periodic wake-up in QML, §5) in $n file(s)")

  # The frame vocabulary — Reserved names and the request set — is graded by the `IPC client` row, which
  # owns CoreClient.qml; this row stays on the widget sources that feed the OSD.

  # Colours come from the generated palette only. An inline hex is a colour the theme source does not
  # know about, and the profile switch would leave it behind.
  hex="$(grep -rnoE '#[0-9a-fA-F]{6}' "${hw[@]}" 2>/dev/null | wc -l)"
  [ "$hex" -eq 0 ] || problems+=("$hex inline hex colour(s) outside the generated palette")

  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi
  printf 'osd sources: %d QML files clean under qmllint, Pipewire sink+source and both backlight attributes watched, baseline guard before the card call site in Osd.qml, no shell subprocess outside the one named exception, no repeating timer, no inline colour\n' "${#files[@]}"
  return 0
}

check_osd_sources() {
  check_osd_sources_impl .
}

check_qml_parameters_impl() {
  local root="${1:-.}" d="$OUT/qml-selftest" hits problems=()
  mkdir -p "$d" || { printf 'cannot write the QML self-test sandbox\n'; return 1; }
  printf 'import QtQuick\nItem {\n    data: [Rect {}\n    ]\n}\n' > "$d/declared-data.qml"
  printf 'import QtQuick\nItem {\n    onClicked: root.apply(data)\n}\n' > "$d/handler-data.qml"
  printf 'import QtQuick\nMouseArea {\n    onClicked: console.log(mouse.x)\n}\n' > "$d/handler-mouse.qml"
  printf 'import QtQuick\nItem {\n    function apply(payload) { return payload.length }\n}\n' > "$d/named-param.qml"

  hits="$(qml_implicit_params "$d/declared-data.qml" "$d/named-param.qml")"
  [ -z "$hits" ] || problems+=("the scanner flagged a data declaration or a named parameter: $hits")
  hits="$(qml_implicit_params "$d/handler-data.qml")"
  [ -n "$hits" ] || problems+=("the scanner missed a handler reading implicit data")
  hits="$(qml_implicit_params "$d/handler-mouse.qml")"
  [ -n "$hits" ] || problems+=("the scanner missed a handler reading implicit mouse")
  local hw=()
  while IFS= read -r f; do hw+=("$f"); done < <(qml_handwritten "$root")
  [ ${#hw[@]} -gt 0 ] || { printf 'no hand-written QML under %s while T008 is open\n' "$root"; return 1; }
  hits="$(qml_implicit_params "${hw[@]}")"
  [ -z "$hits" ] || problems+=("repo QML: $hits")

  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi
  printf 'qml parameters: %d hand-written QML files scanned, handler bodies only (a data declaration and a named parameter both pass the self-test)\n' "${#hw[@]}"
  return 0
}

check_qml_parameters() {
  check_qml_parameters_impl .
}

check_view_clauses_impl() {
  local root="${1:-.}" d="$OUT/qml-selftest" hits problems=() seen
  mkdir -p "$d" || { printf 'cannot write the QML self-test sandbox\n'; return 1; }
  printf 'import QtQuick\nItem {\n    width: 10\n    delegate: Text { text: "a" }\n}\n' > "$d/clause-outside-view.qml"
  printf 'import QtQuick\nRepeater {\n    model: 3\n    delegate: Text { text: "a" }\n}\n' > "$d/repeater-ok.qml"
  printf 'import QtQuick\nListView {\n    model: 3\n    delegate: Text { text: "a" }\n    highlight: Rectangle {}\n}\n' > "$d/listview-ok.qml"
  printf 'import QtQuick\nItem {\n    Row {\n        Repeater {\n            model: 3\n            delegate: Text { text: "a" }\n        }\n    }\n}\n' > "$d/nested-ok.qml"
  # A JS object literal is not an object declaration: the clause below belongs to the Repeater even
  # though a function body with its own braces sits between them.
  printf 'import QtQuick\nItem {\n    Repeater {\n        model: root.pick({ "a": 1 })\n        delegate: Text { text: "a" }\n    }\n    function pick(o) { return o.a }\n}\n' > "$d/brace-noise-ok.qml"

  hits="$(qml_view_clauses "$d/clause-outside-view.qml")"
  [ -n "$hits" ] || problems+=("the scanner missed a delegate clause on a non-view object")
  for f in repeater-ok listview-ok nested-ok brace-noise-ok; do
    hits="$(qml_view_clauses "$d/$f.qml")"
    [ -z "$hits" ] || problems+=("the scanner flagged $f: $hits")
  done
  local files=()
  while IFS= read -r f; do files+=("$f"); done < <(qml_all_qml "$root")
  [ ${#files[@]} -gt 0 ] || { printf 'no QML under %s while T008 is open\n' "$root"; return 1; }
  hits="$(qml_view_clauses "${files[@]}")"
  [ -z "$hits" ] || problems+=("repo QML: $hits")
  # The clause count is what keeps this from passing by having nothing to say: a scanner over a tree
  # with no views would be green whether or not it can see a view at all.
  seen="$(grep -rhoE '^[[:space:]]*(delegate|model|highlight)[[:space:]]*:' "${files[@]}" 2>/dev/null | wc -l)"
  [ "$seen" -gt 0 ] || problems+=("no delegate/model/highlight clause found in the repo, so the scanner had nothing to grade")

  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi
  printf 'view clauses: %d QML files scanned, %d delegate/model/highlight clause(s) all inside a view (self-test catches a clause on an Item and passes Repeater, ListView, a nested view and a JS object literal)\n' "${#files[@]}" "$seen"
  return 0
}

check_view_clauses() {
  check_view_clauses_impl .
}

# ---- T009: the IPC client measured against the contract, not against itself ----
#
# SPEC §243 accepts this row when the frames "khớp docs/ipc-protocol.md, không tự định nghĩa lại", and
# §273 names what it must catch: each side inventing its own frame is trial-and-error again. Every
# expectation below is therefore *read out of* one of the three artifacts — the document, the Rust schema
# that answers, the QML that asks — and compared against the other two, and the frames the extraction
# assembles then go through a daemon that is not this file. Nothing here hardcodes a frame name, a field,
# an error code or the socket suffix: a rename on one side reddens the row, and a rename on all three
# still has to survive the round trip. QML cannot be executed on this host (QuickShell ships static
# linktargets only, so no runner can import Quickshell.Io), which is why the client is graded as source
# and the daemon as a live process rather than two programs talking to each other.
IPC_DOC="docs/ipc-protocol.md"
IPC_QML="quickshell/services/CoreClient.qml"
IPC_RS="core/src/protocol.rs"
IPC_ENV_RS="core/src/env.rs"

ipc_flat() { printf '[%s]' "$(printf '%s\n' "$1" | grep -v '^$' | tr '\n' ' ' | sed 's/ $//')"; }

ipc_section() { # $1 = file, $2 = heading text; that section's body
  awk -v h="## $2" 'index($0, h) == 1 { on = 1; next } /^## / { on = 0 } on' "$1"
}

ipc_table_rows() { # stdin = markdown; the body rows of the first table, so a header cell cannot count
  awk '/^\| --- /{ on = 1; next } on && /^\|/ { print } on && !/^\|/ { on = 0 }'
}

ipc_doc_requests() { # the Requests table's names
  ipc_section "$1" Requests | grep -oE '^\| `\{"type":"[a-z_]+"' | grep -oE '"[a-z_]+"$' | tr -d '"' | sort -u
}

ipc_doc_request_keys() { # the keys the first Requests row serialises
  ipc_section "$1" Requests | grep -m1 -E '^\| `\{"type":"' | grep -oE '"[a-z_]+":' | tr -d '":' | sort -u
}

ipc_doc_reply_kinds() { # the objects that may sit inside "reply"
  ipc_section "$1" Replies | grep -oE '"reply":\{"[a-z_]+"' | sed -E 's/.*\{"//' | tr -d '"' | sort -u
}

ipc_doc_envelope() { # the reply envelope's keys, in the order the prose writes them
  ipc_section "$1" Replies | grep -m1 -oE '^`\{"type":"reply".*' | grep -oE '"[a-z_]+":' | tr -d '":'
}

ipc_doc_fields() { # one "name presence" line per row of the Replies field table
  ipc_section "$1" Replies | grep -E '^\| `[a-z_]+` \| (both|hello|snapshot) \|' \
    | sed -E 's/^\| `([a-z_]+)` \| ([a-z]+) \|.*/\1 \2/'
}

ipc_doc_field_row() { # $1 = file, $2 = field; the raw row, kept for its qualifier prose
  grep -m1 -E "^\| \`$2\` \|" "$1"
}

ipc_doc_codes() { # the Errors table's codes
  ipc_section "$1" Errors | ipc_table_rows | grep -oE '^\| `[a-z_]+` \|' | sed -E 's/^\| `([a-z_]+)`.*/\1/' | sort -u
}

ipc_doc_reserved() { # the names the document parks in Reserved
  grep -m1 'live in \*Reserved\*' "$1" | sed 's/ live in.*//' | grep -oE '`[a-z_]+`' | tr -d '`'
}

ipc_doc_socket() { # the socket path's suffix below $XDG_RUNTIME_DIR
  ipc_section "$1" Transport | grep -oE '\$XDG_RUNTIME_DIR/[a-z_./]+' | head -1 | sed 's|^\$XDG_RUNTIME_DIR/||'
}

ipc_rs_requests() { # Request::kind's arms are the names the daemon accepts
  awk '/pub fn kind\(&self\)/,/^    \}$/' "$1" | grep -oE '=> "[a-z_]+"' | sed -E 's/=> "//; s/"//' | sort -u
}

ipc_rs_codes() { # Reject::code's arms are the codes it can emit
  awk '/fn code\(self\)/,/^    \}$/' "$1" | grep -oE '=> "[a-z_]+"' | sed -E 's/=> "//; s/"//' | sort -u
}

ipc_rs_kinds() { # Body's variants, lowercased the way #[serde(rename_all = "snake_case")] does
  awk '/^enum Body/,/^}$/' "$1" | grep -oE '^    [A-Z][A-Za-z]* \{' | sed -E 's/^    //; s/ \{//; s/^./\l&/' | sort -u
}

ipc_rs_fields() { # $1 = protocol.rs, $2 = Body variant in wire case; the emitted field names
  # Scoped to the Body enum: Request carries the same variant names on one line each, and an unscoped
  # scan stops at the first closing brace and reports no fields at all.
  awk -v v="$2" '
    BEGIN { cap = toupper(substr(v, 1, 1)) substr(v, 2) }
    /^enum Body/,/^}/ {
      if (index($0, "    " cap " {") == 1) { on = 1; next }
      if (on && /^[ \t]*\}/) exit
      if (on && $0 ~ /^[ \t]+[a-z_]+:/) { name = $1; sub(/:/, "", name); print name }
    }
  ' "$1"
}

ipc_rs_socket() { # the path the daemon binds, from the two constants that compose it
  local app sock
  app="$(grep -m1 -oE 'pub const APP_DIR: &str = "[^"]+"' "$1" | sed -E 's/.*"([^"]+)"/\1/')"
  sock="$(grep -m1 -oE 'pub const SOCKET_NAME: &str = "[^"]+"' "$1" | sed -E 's/.*"([^"]+)"/\1/')"
  [ -n "$app" ] && [ -n "$sock" ] || return 1
  printf '%s/%s\n' "$app" "$sock"
}

ipc_rs_number() { # $1 = file, $2 = const; a literal or a product of literals, nothing else
  local rhs
  rhs="$(grep -m1 -oE "pub const $2: [a-zA-Z0-9_]+ = [^;]+;" "$1" | sed -E 's/.* = ([^;]+);/\1/')"
  printf '%s' "$rhs" | grep -qE '^ *[0-9]+([ */()+-]+[0-9]+)* *$' || return 1
  printf '%s\n' "$((rhs))"
}

ipc_qml_requests() { # the names this client puts on the wire
  grep -oE 'send\(\{ *"type": *"[a-z_]+"' "$1" | grep -oE '"[a-z_]+"$' | tr -d '"' | sort -u
}

ipc_qml_keys() { # the request object's keys, in the order the client serialises them
  grep -m1 'JSON.stringify(' "$1" | grep -oE '"[a-z_]+":' | tr -d '":'
}

ipc_qml_envelope() { # which envelope keys the client reads back
  grep -oE 'frame\.[a-z_]+' "$1" | sed 's/^frame\.//' | sort -u
}

ipc_qml_kinds() { # which reply bodies the client branches on
  grep -oE 'frame\.reply\.[a-z_]+' "$1" | sed 's/^frame\.reply\.//' | grep -v '^$' | sort -u
}

ipc_qml_reads() { # every "<kind>.<field>" the client dereferences
  grep -oE 'frame\.reply\.[a-z_]+\.[a-z_]+' "$1" | sed 's|^frame\.reply\.||' | sort -u
}

ipc_qml_protocol_pin() {
  grep -m1 -oE 'expectedProtocol: *[0-9]+' "$1" | grep -oE '[0-9]+'
}

ipc_qml_socket() { # the literal suffix the client appends to the runtime dir
  grep -m1 -oE '"/[a-z_./]+\.sock"' "$1" | tr -d '"' | sed 's|^/||'
}

set_eq() { # $1 $2 = newline lists compared as sets
  [ "$(printf '%s\n' "$1" | grep -v '^$' | sort -u)" = "$(printf '%s\n' "$2" | grep -v '^$' | sort -u)" ]
}

ipc_minus() { # $1 = list, $2 = names to drop
  local drop name
  drop="$(printf '%s\n' "$2" | grep -v '^$' || true)"
  while read -r name; do
    [ -n "$name" ] || continue
    printf '%s\n' "$drop" | grep -qx "$name" || printf '%s\n' "$name"
  done <<EOF
$1
EOF
}

ipc_frame() { # $1 = key order, $2 = id, $3 = type; one NDJSON request line in the client's own shape
  local key out='{'
  for key in $1; do
    case "$key" in
      id) out="$out\"id\":$2," ;;
      type) out="$out\"type\":\"$3\"," ;;
      *) return 1 ;;
    esac
  done
  printf '%s}\n' "${out%,}"
}

ipc_reserved_hits() { # $1 = root, stdin = Reserved names; file:line for a use in hand-written QML
  local names
  names="$(paste -sd'|' || true)"
  [ -n "$names" ] || return 0
  # Comments are stripped: the files are allowed to say which names are reserved and why. This is the
  # scan T008 carried, moved here by the owner's ruling because AGENTS.md keys a step to the row that
  # owns the artifact, and the frame vocabulary is this row's contract rather than a widget's.
  find "$1/quickshell" -name '*.qml' -not -path "$1/quickshell/theme/*" -print0 2>/dev/null \
    | xargs -0 awk -v n="$names" '
        { line = $0; sub(/\/\/.*/, "", line)
          if (line ~ "(^|[^A-Za-z0-9_])(" n ")([^A-Za-z0-9_]|$)") printf "%s:%d ", FILENAME, FNR }
      ' 2>/dev/null | sed "s|$1/||g"
}

check_ipc_client_impl() {
  local root="${1:-.}" problems=() f
  local doc="$root/$IPC_DOC" qml="$root/$IPC_QML" rs="$root/$IPC_RS" envrs="$root/$IPC_ENV_RS"
  for f in "$doc" "$qml" "$rs" "$envrs"; do
    [ -f "$f" ] || problems+=("missing $f")
  done

  local dreq rreq qreq dkind rkind qkind denv qenv dkeys qkeys codes rcodes
  dreq="$(ipc_doc_requests "$doc")"
  rreq="$(ipc_rs_requests "$rs")"
  qreq="$(ipc_qml_requests "$qml")"
  dkind="$(ipc_doc_reply_kinds "$doc")"
  rkind="$(ipc_rs_kinds "$rs")"
  qkind="$(ipc_qml_kinds "$qml")"
  denv="$(ipc_doc_envelope "$doc")"
  qenv="$(ipc_qml_envelope "$qml")"
  dkeys="$(ipc_doc_request_keys "$doc")"
  qkeys="$(ipc_qml_keys "$qml")"
  codes="$(ipc_doc_codes "$doc")"
  rcodes="$(ipc_rs_codes "$rs")"
  # An empty extraction would make the set comparisons below vacuously true, so every list has to be
  # non-empty on its own before any of them is compared to another.
  local label
  for label in "the Requests table:$dreq" "Request::kind:$rreq" "CoreClient's send calls:$qreq" \
    "the Replies examples:$dkind" "enum Body:$rkind" "CoreClient's branches:$qkind" \
    "the envelope prose:$denv" "CoreClient's frame reads:$qenv" \
    "the request keys in the table:$dkeys" "the keys CoreClient serialises:$qkeys" \
    "the Errors table:$codes" "Reject::code:$rcodes"; do
    [ -n "${label#*:}" ] || problems+=("${label%%:*} yielded nothing, so the row would grade nothing")
  done

  set_eq "$rreq" "$dreq" || problems+=("protocol.rs answers $(ipc_flat "$rreq") but $IPC_DOC's Requests table lists $(ipc_flat "$dreq")")
  set_eq "$qreq" "$dreq" || problems+=("$IPC_QML sends $(ipc_flat "$qreq") but $IPC_DOC's Requests table lists $(ipc_flat "$dreq")")
  set_eq "$rkind" "$dkind" || problems+=("protocol.rs emits reply kinds $(ipc_flat "$rkind") but $IPC_DOC shows $(ipc_flat "$dkind")")
  set_eq "$qkind" "$dkind" || problems+=("$IPC_QML branches on $(ipc_flat "$qkind") but $IPC_DOC shows $(ipc_flat "$dkind")")
  set_eq "$rcodes" "$codes" || problems+=("protocol.rs can emit $(ipc_flat "$rcodes") but $IPC_DOC's Errors table lists $(ipc_flat "$codes")")
  set_eq "$(printf '%s\n' "$denv")" "$(printf '%s\n' "$qenv")" \
    || problems+=("$IPC_QML reads envelope keys $(ipc_flat "$qenv") but $IPC_DOC describes $(ipc_flat "$denv")")
  # JSON key order is not part of the contract — the daemon looks names up — so only the set is graded.
  set_eq "$dkeys" "$qkeys" \
    || problems+=("$IPC_QML serialises request keys $(ipc_flat "$qkeys") but $IPC_DOC's table shows $(ipc_flat "$dkeys")")

  # The socket path: §273 forbids a client that re-derives it, so the suffix has to be the document's and
  # the daemon's own, anchored on the runtime dir rather than an absolute path baked into QML.
  local dpath rpath qpath
  dpath="$(ipc_doc_socket "$doc")"
  rpath="$(ipc_rs_socket "$envrs")"
  qpath="$(ipc_qml_socket "$qml")"
  for label in "the $IPC_DOC Transport table:$dpath" "the constants in $IPC_ENV_RS:$rpath" "the client literal:$qpath"; do
    [ -n "${label#*:}" ] || problems+=("${label%%:*} gave no socket suffix, so §273's rule would go unmeasured")
  done
  [ -z "$dpath" ] || [ -z "$rpath" ] || [ "$dpath" = "$rpath" ] \
    || problems+=("$IPC_DOC says the socket is $dpath but env.rs composes $rpath")
  [ -z "$dpath" ] || [ -z "$qpath" ] || [ "$qpath" = "$dpath" ] \
    || problems+=("$IPC_QML concatenates $qpath but $IPC_DOC says $dpath")
  grep -qF 'XDG_RUNTIME_DIR' "$qml" || problems+=("$IPC_QML does not anchor the socket on XDG_RUNTIME_DIR")
  # One home for the name: outside env.rs only comments may spell it out.
  local hardcoded
  hardcoded="$(grep -rnF 'core.sock' "$root/core/src" 2>/dev/null | grep -vF '/env.rs:' \
    | grep -vE ':[0-9]+: *(//|///|\*)' | cut -d: -f1-2 | tr '\n' ' ')"
  [ -z "$hardcoded" ] || problems+=("a Rust file outside env.rs hardcodes the socket name at $hardcoded")

  # The protocol pin: a client that trusts whatever revision answers it has nothing to check, so the
  # number has to exist in the source and equal protocol::PROTOCOL.
  local pin rproto
  pin="$(ipc_qml_protocol_pin "$qml")"
  rproto="$(ipc_rs_number "$rs" PROTOCOL)"
  [ -n "$pin" ] || problems+=("$IPC_QML pins no expectedProtocol, so a daemon on another revision would be interpreted")
  [ -n "$rproto" ] || problems+=("$IPC_RS exposes no numeric PROTOCOL for the pin to be checked against")
  [ -n "$pin" ] && [ -n "$rproto" ] && [ "$pin" != "$rproto" ] \
    && problems+=("the client expects protocol $pin while protocol::PROTOCOL is $rproto")

  # The id echo: without a pending-request table a stray or torn line could declare the daemon alive.
  grep -qE 'waiting\[frame\.id\]' "$qml" \
    || problems+=("$IPC_QML accepts a reply without matching its id against a request it sent")
  # …and the release has to precede the reply dispatch, because the document's error shape echoes an id
  # as well and carries no reply body at all.
  local release answer
  release="$(grep -n -m1 'delete root\.waiting\[frame\.id\]' "$qml" | cut -d: -f1)"
  answer="$(grep -nE 'frame\.reply\.[a-z_]' "$qml" | head -1 | cut -d: -f1)"
  [ -n "$release" ] || problems+=("$IPC_QML never releases a pending id, so every request would leak one")
  [ -n "$answer" ] || problems+=("$IPC_QML reads no reply body, so the release order could not be measured")
  if [ -n "$release" ] && [ -n "$answer" ] && [ "$release" -gt "$answer" ]; then
    problems+=("a pending id is released only after the reply bodies are dispatched, so an error answer strands it")
  fi

  # Reserved names belong to rows that do not exist yet.
  local reserved hits name
  reserved="$(ipc_doc_reserved "$doc")"
  [ -n "$reserved" ] || problems+=("$IPC_DOC lists no Reserved name, so the scan has nothing to guard")
  hits="$(printf '%s\n' $reserved | ipc_reserved_hits "$root")"
  [ -z "$hits" ] || problems+=("a Reserved frame name is used in code at $hits")
  for name in $reserved; do
    printf '%s\n' "$dreq" | grep -qx "$name" \
      && problems+=("$IPC_DOC parks $name in Reserved while its Requests table answers it: the scan would be self-contradictory")
  done

  # Fields: the document's table, the Rust schema and the client's dereferences must agree. The
  # qualifier prose ("absent in stdio mode") is read out of the row rather than hardcoded here.
  local hfields="" sfields="" sansent="" name present row
  while read -r name present; do
    [ -n "$name" ] || continue
    case "$present" in
      both) hfields="$hfields$name"$'\n'; sfields="$sfields$name"$'\n' ;;
      hello) hfields="$hfields$name"$'\n' ;;
      snapshot) sfields="$sfields$name"$'\n' ;;
      *) problems+=("the Replies table gives $name a presence the row cannot interpret: $present") ;;
    esac
    row="$(ipc_doc_field_row "$doc" "$name")"
    case "$row" in *'absent in stdio mode'*) sansent="$sansent$name"$'\n' ;; esac
  done < <(ipc_doc_fields "$doc")
  [ -n "$hfields" ] || problems+=("the Replies table yielded no fields, so the round trip would assert nothing")
  local kind fields want have reads
  for kind in $dkind; do
    case "$kind" in
      hello) fields="$hfields" ;;
      *) fields="$sfields" ;;
    esac
    want="$(ipc_rs_fields "$rs" "$kind")"
    have="$(printf '%s\n' "$fields" | grep -v '^$' | sort -u)"
    set_eq "$want" "$have" \
      || problems+=("$IPC_DOC declares the $kind reply carries $(ipc_flat "$have") but $IPC_RS emits $(ipc_flat "$want")")
  done
  reads="$(ipc_qml_reads "$qml")"
  [ -n "$reads" ] || problems+=("$IPC_QML dereferences no reply field, so the field checks would grade nothing")
  local n2
  while read -r n2; do
    [ -n "$n2" ] || continue
    kind="${n2%%.*}"
    name="${n2#*.}"
    case "$kind" in
      hello) fields="$hfields" ;;
      *) fields="$sfields" ;;
    esac
    printf '%s\n' "$fields" | grep -qx "$name" \
      || problems+=("the client reads $kind.$name, which $IPC_DOC does not declare for that reply")
    printf '%s\n' "$(ipc_rs_fields "$rs" "$kind")" | grep -qx "$name" \
      || problems+=("the client reads $kind.$name, which $IPC_RS never emits")
  done < <(printf '%s\n' "$reads")

  # The live half: frames assembled from the document's names in the client's own key order, answered by
  # the built binary. That is what separates a three-way grep match from a contract that works.
  local bin maxframe
  require_cargo || return 1
  bin="$(daemon_binary)" || { printf '%s\n' "$bin"; return 1; }
  maxframe="$(ipc_rs_number "$rs" MAX_FRAME_BYTES)"
  [ -n "$maxframe" ] || problems+=("$IPC_RS exposes no numeric MAX_FRAME_BYTES, so the oversized frame cannot be sized")
  [ ${#problems[@]} -eq 0 ] || { printf '%s\n' "${problems[@]}"; return 1; }

  local sb="$OUT/ipc-client" ask out n=0 first bogus
  rm -rf -- "$sb"
  mkdir -p "$sb"
  ask="$sb/ask.ndjson"
  out="$sb/answers.ndjson"
  : >"$ask"
  for kind in $dreq; do
    n=$((n + 1))
    ipc_frame "$qkeys" "$n" "$kind" >>"$ask" \
      || problems+=("the client serialises a request key no part of the contract names, so a frame could not be assembled")
  done
  first="$(printf '%s\n' "$dreq" | head -1)"
  bogus="no-such-request-name"
  printf '%s\n' "$dreq" | grep -qx "$bogus" \
    && problems+=("the probe name for unknown_type is a real request, so that code could not be reproduced")
  printf 'not json at all\n' >>"$ask"
  printf '{"type":"%s","id":99}\n' "$bogus" >>"$ask"
  {
    printf '{"type":"'
    head -c "$maxframe" /dev/zero | tr '\0' 'a'
    printf '"}\n'
  } >>"$ask"
  # Last, so an answer to it is proof the bus survived the oversized frame instead of dropping the peer.
  ipc_frame "$qkeys" "$((n + 1))" "$first" >>"$ask"
  if ! timeout 30 "$bin" daemon --stdout <"$ask" >"$out" 2>"$sb/stderr.log"; then
    problems+=("the daemon exited non-zero on contract frames (stderr: $(head -c 160 "$sb/stderr.log" | tr '\n' ' '))")
  fi
  local seen line code open_after
  seen="$(grep -oE '"code":"[a-z_]+"' "$out" 2>/dev/null | sed -E 's/.*"([a-z_]+)"/\1/' | sort -u)"
  for code in $codes; do
    printf '%s\n' "$seen" | grep -qx "$code" \
      || problems+=("the daemon never produced $code, which $IPC_DOC promises for an input this run sent")
  done
  for kind in $dkind; do
    line="$(grep -m1 -F "\"reply\":{\"$kind\":" "$out" 2>/dev/null || true)"
    [ -n "$line" ] || { problems+=("the live daemon sent no $kind reply"); continue; }
    case "$kind" in
      hello) fields="$hfields" ;;
      *) fields="$(ipc_minus "$sfields" "$sansent")" ;;
    esac
    for name in $(printf '%s\n' "$fields" | grep -v '^$'); do
      printf '%s' "$line" | grep -qF "\"$name\":" \
        || problems+=("the live $kind reply omits $name, which $IPC_DOC says is present")
    done
    if [ "$kind" = "snapshot" ]; then
      for name in $(printf '%s\n' "$sansent" | grep -v '^$'); do
        printf '%s' "$line" | grep -qF "\"$name\":" \
          && problems+=("the live stdio snapshot carries $name, which $IPC_DOC says is absent in stdio mode")
      done
    fi
  done
  open_after="$(grep -cF "\"reply\":{\"$first\":" "$out" 2>/dev/null || true)"
  [ "${open_after:-0}" -ge 2 ] \
    || problems+=("the daemon stopped answering after an oversized frame, but $IPC_DOC says the connection stays open")

  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi
  printf 'ipc client: %d request names, %d reply kinds and %d error codes agree across %s, %s and %s; %d envelope keys and %d request keys pinned to the prose; live daemon answered both kinds with every field the doc declares, reproduced all %d codes, refused a %s-byte frame and kept the bus open; client reads only declared fields and releases a pending id before it dispatches a body; socket suffix %s shared by doc, env.rs and client; protocol pin %s equals protocol::PROTOCOL; no Reserved name in code\n' \
    "$(printf '%s\n' "$dreq" | wc -l | tr -d ' ')" "$(printf '%s\n' "$dkind" | wc -l | tr -d ' ')" \
    "$(printf '%s\n' "$codes" | wc -l | tr -d ' ')" "$IPC_DOC" "$IPC_RS" "$IPC_QML" \
    "$(printf '%s\n' "$denv" | wc -l | tr -d ' ')" "$(printf '%s\n' "$dkeys" | wc -l | tr -d ' ')" \
    "$(printf '%s\n' "$codes" | wc -l | tr -d ' ')" "$maxframe" "$qpath" "$pin"
  return 0
}

check_ipc_client() {
  check_ipc_client_impl .
}

# ---- T010: the state singleton, counted from the widgets that consume it ----

UI_STATE_QML="quickshell/state/Ui.qml"
UI_STATE_DIR="quickshell/state"

# The names the singleton publishes. QML puts the type between the keyword and the name, and `readonly`
# in front of the keyword, so the name is the token after the type either way.
ui_state_props() {
  awk '$1 == "property" || ($1 == "readonly" && $2 == "property") {
    name = ($1 == "readonly") ? $4 : $3
    sub(/:.*/, "", name)
    if (name != "") print name
  }' "$1" | sort -u
}

ui_state_fns() {
  awk '$1 == "function" { sub(/\(.*/, "", $2); print $2 }' "$1" | sort -u
}

# Uses of `Ui.<name>` in the given files, line by line. An assignment is not a read: a widget that
# writes the singleton's state directly is a second owner of that state, not a consumer of it. `==` is
# a comparison, so it stays a read, which is why the operator has to be followed by a non-`=`.
ui_state_reads() {
  local name="$1"
  shift
  grep -rn "Ui\.$name\b" "$@" 2>/dev/null \
    | grep -vE "Ui\.$name\b[[:space:]]*[-+*/%!&|^]?=[^=]" | wc -l | tr -d ' '
}

ui_state_writes() {
  local name="$1"
  shift
  grep -rn "Ui\.$name\b" "$@" 2>/dev/null \
    | grep -cE "Ui\.$name\b[[:space:]]*[-+*/%!&|^]?=[^=]" | tr -d ' '
}

check_ui_state_impl() {
  local root="${1:-.}"
  local ui="$root/$UI_STATE_QML"
  local problems=()

  [ -f "$ui" ] || { printf 'quickshell/state/Ui.qml is missing while T010 is open\n'; return 1; }

  local outside=() f
  while IFS= read -r f; do
    [ "$f" = "$ui" ] || outside+=("$f")
  done < <(qml_handwritten "$root")
  [ ${#outside[@]} -gt 0 ] || { printf 'no QML outside the state singleton under %s\n' "$root"; return 1; }

  # The one caller has to resolve `Ui`, and a singleton that is not registered is an unresolved import
  # at session start rather than a lint error, so the registration is part of what this row measures.
  grep -qE '^[[:space:]]*pragma Singleton' "$ui" \
    || problems+=("$UI_STATE_QML has no 'pragma Singleton', so every reader would get its own copy")
  local qmldir="$root/$UI_STATE_DIR/qmldir"
  [ -f "$qmldir" ] || problems+=("$UI_STATE_DIR/qmldir is missing")
  grep -qE '^singleton[[:space:]]+Ui\b' "$qmldir" 2>/dev/null \
    || problems+=("$UI_STATE_DIR/qmldir does not register Ui as a singleton")

  # §244: exactly one place asks for a card. A second caller means another widget started deciding flash
  # policy, and the singleton is no longer the only record of what was asked for.
  local caller caller_file
  caller="$(grep -rn 'Ui\.showOsd(' "${outside[@]}" 2>/dev/null || true)"
  local ncaller
  ncaller="$(printf '%s\n' "$caller" | grep -c 'Ui\.showOsd(' | tr -d ' ')"
  [ "$ncaller" -eq 1 ] || problems+=("$ncaller Ui.showOsd call sites, expected exactly 1")
  caller_file="$(printf '%s\n' "$caller" | head -1 | cut -d: -f1 | sed "s|$root/||")"

  # Dead state: a property nothing outside the file reads is a value only its own writer believes in,
  # and a function nobody calls is the same thing with an argument list.
  local props fns nprop dead prop fn nfn unused w
  props="$(ui_state_props "$ui")"
  fns="$(ui_state_fns "$ui")"
  [ -n "$props" ] || problems+=("no declared properties found in $UI_STATE_QML, so the dead-state check grades nothing")
  [ -n "$fns" ] || problems+=("no declared functions found in $UI_STATE_QML, so the dead-state check grades nothing")
  dead=""
  for prop in $props; do
    nprop="$(ui_state_reads "$prop" "${outside[@]}")"
    if [ "$nprop" -eq 0 ]; then
      w="$(ui_state_writes "$prop" "${outside[@]}")"
      if [ "$w" -gt 0 ]; then
        problems+=("Ui.$prop is written by a widget but never read outside $UI_STATE_QML")
      else
        dead="$dead $prop"
      fi
    fi
  done
  [ -z "$dead" ] || problems+=("$(printf '%s' "$dead" | wc -w | tr -d ' ') declared property/properties read nowhere outside $UI_STATE_QML:$(printf '%s' "$dead")")
  unused=""
  for fn in $fns; do
    [ "$(grep -rh "Ui\.$fn(" "${outside[@]}" 2>/dev/null | wc -l | tr -d ' ')" -gt 0 ] || unused="$unused $fn"
  done
  [ -z "$unused" ] || problems+=("$(printf '%s' "$unused" | wc -w | tr -d ' ') function(s) of the singleton called from no widget:$(printf '%s' "$unused")")

  # The architecture gives this file "that a card was asked for" and takes away the device: a widget that
  # is not the OSD has to be able to dim or reflow off these properties without the singleton itself
  # reaching Pipewire, sysfs, a socket or a subprocess. Comments are stripped first — this file explains
  # the rule in prose, and a word in a comment is not a read.
  local reach="" token code
  code="$(sed 's://.*::' "$ui")"
  for token in 'import Quickshell' 'Quickshell\.' 'Pipewire' 'FileView' 'Hyprland' 'Socket' 'Process' 'Timer' 'Qt\.openUrlExternally'; do
    printf '%s\n' "$code" | grep -qE "$token" && reach="$reach $token"
  done
  [ -z "$reach" ] || problems+=("the state singleton reaches the shell or a device:$(printf '%s' "$reach")")

  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi
  printf 'ui state: 1 Ui.showOsd caller in %s, %d properties and %d functions all used outside the file, singleton Ui registered, no device read and no Timer/Process/Socket in %s\n' \
    "$caller_file" "$(printf '%s\n' "$props" | grep -c .)" "$(printf '%s\n' "$fns" | grep -c .)" "$UI_STATE_QML"
  return 0
}

check_ui_state() {
  check_ui_state_impl .
}

# ---- T011: the notification guard, measured against a bus of its own ----

NC_QML="quickshell/notifications/Notifications.qml"
NC_DOC="docs/tasks/T011-notifications.md"

nc_code() { # $1 = file; the file without line comments, so no law grades prose
  sed 's://.*::' "$1"
}

nc_iface() { # $1 = file; the name the guard asks about, read out of its own declaration
  nc_code "$1" | grep -m1 -oE 'iface:[[:space:]]*"[^"]+"' | sed -E 's/.*"(.*)"/\1/'
}

nc_argv() { # $1 = file; the argv the probe runs, one token per line
  nc_code "$1" | tr '\n' ' ' \
    | grep -oE 'command:[[:space:]]*\[[^]]*\]' | head -1 \
    | sed -e 's/^command:[[:space:]]*\[//' -e 's/\][[:space:]]*$//' -e 's/"//g' \
    | tr ',' '\n' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | grep -v '^$'
}

nc_line() { # $1 = file, $2 = ERE; the first line number that matches
  grep -nE -- "$2" "$1" 2>/dev/null | head -1 | cut -d: -f1
}

# The mirror of the comparison the file performs: busctl answers an `as` reply as space-separated quoted
# tokens, so an owner is a whole token and nothing else. `--break` plants the substring form and the
# whole-token form, which is what keeps this mirror and the file from drifting apart quietly.
nc_holds() { # $1 = reply, $2 = name
  printf '%s\n' "$1" | tr ' \t' '\n\n' | grep -qxF -- "\"$2\""
}

# One Timer block per output line, with the braces counted after the comments go, so a handler written
# two lines under its opener is still inside the text this row grades. A block that closes on its own
# line is printed as that line.
nc_timer_bodies() { # $1 = file
  nc_code "$1" | awk '
    {
      line = $0
      if (capturing) {
        buf = buf " " line
        depth += gsub(/\{/, "{", line) - gsub(/\}/, "}", line)
        if (depth <= 0) {
          print buf
          capturing = 0
          buf = ""
        }
        next
      }
      if (line ~ /(^|[ \t])Timer[ \t]*\{/) {
        depth = gsub(/\{/, "{", line) - gsub(/\}/, "}", line)
        buf = line
        if (depth > 0) capturing = 1
        else {
          print buf
          buf = ""
        }
      }
    }'
}

# One private session bus, one answer per question, and the bus socket inside the sandbox so nothing here
# can reach the session this shell runs in. $3 = the stub directory that goes first on PATH ("-" for the
# real busctl), $4 = the reply file the stub prints; the environment is built here because `env -i` would
# otherwise wipe the two variables the stub reads.
nc_ask() { # $1 = sandbox, $2 = address, $3 = stub bin dir or "-", $4 = stub reply or "-", $5.. = argv
  local sb="$1" addr="$2" stub="$3" reply="$4" path="$PATH"
  shift 4
  [ "$stub" = "-" ] || path="$stub:$PATH"
  if [ "$reply" = "-" ]; then
    env -i PATH="$path" HOME="$sb" XDG_RUNTIME_DIR="$sb" DBUS_SESSION_BUS_ADDRESS="$addr" \
      timeout 20 "$@" 2>"$sb/stderr.log"
  else
    env -i PATH="$path" HOME="$sb" XDG_RUNTIME_DIR="$sb" DBUS_SESSION_BUS_ADDRESS="$addr" \
      NC_ASKLOG="$sb/ask.log" NC_REPLY="$reply" timeout 20 "$@" 2>>"$sb/stderr.log"
  fi
}

check_notification_claim_impl() {
  local root="${1:-.}"
  local qml="$root/$NC_QML" doc="$root/$NC_DOC"
  local problems=() iface argv av=() first tok substring forced n

  [ -f "$qml" ] || { printf 'quickshell/notifications/Notifications.qml is missing while T011 is open\n'; return 1; }

  # §245's first clause: the interface name has to be in the file where the guard uses it.
  iface="$(nc_iface "$qml")"
  [ -n "$iface" ] \
    || problems+=("$NC_QML declares no 'iface' string literal, so §245's greppable interface name is not there to grep")
  if [ -n "$iface" ]; then
    n="$(nc_code "$qml" | grep -cF -- "\"$iface\"")"
    [ "$n" -eq 1 ] \
      || problems+=("$iface is written as a literal $n times, expected 1: the ask, the decision and the log must read one name")
  fi

  # §245's second clause: the same name is recorded in the task doc that closes the row.
  [ -f "$doc" ] || problems+=("$NC_DOC is missing, so the interface the shell claims is recorded nowhere")
  if [ -n "$iface" ] && [ -f "$doc" ]; then
    grep -qF -- "$iface" "$doc" \
      || problems+=("$NC_DOC does not name $iface, which §245 asks the task doc to record")
  fi

  # The ask: §214 makes the shell ask ListNames before it may own anything, and it asks by name so the
  # session's PATH decides which busctl ran (the same law §214 pins the autostart registrations to).
  argv="$(nc_argv "$qml")"
  [ -n "$argv" ] || problems+=("no command list found in $NC_QML, so there is no ask to run in the sandbox")
  first="$(printf '%s\n' "$argv" | head -1)"
  if [ -n "$first" ]; then
    case "$first" in
      */*) problems+=("the bus ask names a path ($first) instead of a binary the session resolves") ;;
    esac
    [ "$first" = "busctl" ] \
      || problems+=("the bus ask runs '$first' rather than the busctl whose reply shape this row measures")
  fi
  for tok in 'org.freedesktop.DBus' '/org/freedesktop/DBus' 'ListNames'; do
    printf '%s\n' "$argv" | grep -qxF -- "$tok" \
      || problems+=("the ask does not carry $tok, so it is not the question §214 names")
  done
  forced=""
  for tok in RequestName ReleaseName StartServiceByName ReplaceExisting --replace allow-replacement; do
    printf '%s\n' "$argv" | grep -qxF -- "$tok" && forced="$forced $tok"
  done
  [ -z "$forced" ] || problems+=("the ask also carries a name-ownership argument:$(printf '%s' "$forced")")
  grep -qF 'RequestName' "$qml" \
    && problems+=("$NC_QML calls RequestName itself, so the shell claims the name instead of leaving that to the server object")

  # The matcher: whole tokens only. A substring test would make the shell yield to
  # org.freedesktop.Notifications.Debug, and a bare equality never matches a quoted reply at all.
  local matcher quote_rule
  matcher="$(nc_code "$qml" | tr -d '[:space:]')"
  substring=""
  for tok in 'indexOf(' 'includes(' 'search(' 'match(' 'startsWith('; do
    printf '%s' "$matcher" | grep -qF -- "$tok" && substring="$substring $tok"
  done
  [ -z "$substring" ] || problems+=("the guard matches the reply by substring:$(printf '%s' "$substring")")
  # The comparison value the file builds is `'"' + name + '"'` with the whitespace removed, which is the
  # only form a busctl `as` reply can match: the tokens it prints carry the quote characters.
  quote_rule="='\"'+name+'\"'"
  printf '%s' "$matcher" | grep -qF -- "$quote_rule" \
    || problems+=("the guard does not compare a reply token against the interface name wrapped in the quote characters busctl prints")

  # The order that makes the deferral real: ask, read the answer, and only then let the server exist.
  local asked taken claim logged ret ctor comp loader
  asked="$(nc_line "$qml" 'root\.asked = true')"
  taken="$(nc_line "$qml" 'root\.ownerTaken = true')"
  claim="$(nc_line "$qml" 'root\.mayClaim = true')"
  ctor="$(nc_line "$qml" 'NotificationServer[[:space:]]*\{')"
  for tok in "the ask-answered flag being set:$asked" "the deferral being recorded:$taken" \
    "the claim being permitted:$claim" "one NotificationServer construction:$ctor"; do
    [ -n "${tok#*:}" ] || problems+=("${tok%%:*} is absent from $NC_QML, so the ordering law measures nothing")
  done
  if [ -n "$asked" ] && [ -n "$taken" ] && [ -n "$claim" ]; then
    [ "$asked" -lt "$taken" ] \
      || problems+=("$NC_QML permits the claim before it records that the ask answered, so a name that is taken would still be claimed")
    [ "$taken" -lt "$claim" ] \
      || problems+=("$NC_QML permits the claim before it tests the answer, so the ask decides nothing")
    logged="$(nc_line "$qml" 'console\.[a-z]+')"
    ret="$(nc_line "$qml" '^[[:space:]]*return;')"
    [ -n "$logged" ] || problems+=("deferring leaves no log line, which §214 asks for next to the yield")
    if [ -n "$logged" ] && [ -n "$ret" ]; then
      { [ "$taken" -lt "$logged" ] && [ "$logged" -lt "$ret" ]; } \
        || problems+=("the log line is not inside the branch that yields to the existing owner")
    fi
    if [ -n "$ret" ]; then
      [ "$ret" -lt "$claim" ] \
        || problems+=("the branch that yields does not return before the claim is permitted")
    fi
  fi
  grep -qE 'active:[[:space:]]*root\.mayClaim' "$qml" \
    || problems+=("the server's loader is not gated on the flag the ask sets, so the guard decides nothing at runtime")
  n="$(nc_code "$qml" | grep -cE 'NotificationServer[[:space:]]*\{')"
  [ "$n" -eq 1 ] || problems+=("$n NotificationServer constructions, expected exactly 1")
  comp="$(nc_line "$qml" '^[[:space:]]*Component[[:space:]]*\{')"
  if [ -n "$ctor" ]; then
    { [ -n "$comp" ] && [ "$comp" -lt "$ctor" ]; } \
      || problems+=("NotificationServer is constructed outside the deferred Component, so it is built at config load whatever the bus answers")
  fi

  # A periodic re-ask would be the wake-up §208 bans, and it would also make the deferral a coin flip.
  grep -qE 'repeat:[[:space:]]*true' "$qml" \
    && problems+=("$NC_QML re-asks on a repeating timer")
  # §208's object is a wake-up that re-reads the world, not the countdown of an event the bus already
  # handed over, and the deadline turns out to be this file's own job: QuickShell 0.3.2 delivers
  # expireTimeout and closes nothing itself, so a card asked to die in 3s stayed up for 12s. A Timer is
  # therefore allowed here only as a one-shot that starts no process, opens no socket and re-asks nothing.
  local body
  while IFS= read -r body; do
    [ -n "$body" ] || continue
    printf '%s\n' "$body" | grep -qE 'repeat:[[:space:]]*false' \
      || problems+=("a Timer in $NC_QML does not say repeat: false, so it re-arms instead of expiring once")
    printf '%s\n' "$body" | grep -qE 'Process|Socket|probe\.running' \
      && problems+=("a Timer in $NC_QML starts a process or re-runs the bus ask, which is the polling §208 bans")
  done < <(nc_timer_bodies "$qml")
  # The clause the shipped defect walked past: everything above is about the bus name, so a card that
  # never expired kept the row green. Both halves of a deadline have to be written down to be one.
  grep -qE 'expireTimeout' "$qml" \
    || problems+=("$NC_QML never reads expireTimeout, so a card has no deadline to keep")
  grep -qE '\.expire\(\)' "$qml" \
    || problems+=("$NC_QML never calls expire(), so a notification leaves only when a client or a click says so")

  local daemon
  daemon="$(command -v dbus-daemon 2>/dev/null)" \
    || { problems+=("dbus-daemon is missing, and §200's optional-tool list has no row naming it, so this is a FAIL rather than a SKIP"); printf '%s\n' "${problems[@]}"; return 1; }
  command -v busctl >/dev/null 2>&1 \
    || { problems+=("busctl is missing, and §200's optional-tool list has no row naming it, so this is a FAIL rather than a SKIP"); printf '%s\n' "${problems[@]}"; return 1; }

  [ ${#problems[@]} -eq 0 ] || { printf '%s\n' "${problems[@]}"; return 1; }

  # ---- the live half: a session bus this row owns, in a directory of its own ----
  local sb="$OUT/notification-claim" addr dbpid rc=0 free claimreply held decoy tries
  rm -rf -- "$sb"
  mkdir -p "$sb/tmp" "$sb/bin" || { printf 'cannot build the bus sandbox under tools/out\n'; return 1; }
  addr="unix:path=$sb/bus"
  dbpid="$("$daemon" --session --address="$addr" --fork --print-pid 2>"$sb/daemon.err" | tail -1)"
  if [ -z "$dbpid" ]; then
    printf 'the private bus did not start: %s\n' "$(head -c 200 "$sb/daemon.err" | tr '\n' ' ')"
    rm -rf -- "$sb"
    return 1
  fi
  tries=0
  while [ "$tries" -lt 50 ] && [ ! -S "$sb/bus" ]; do
    tries=$((tries + 1))
    sleep 0.1
  done
  if [ ! -S "$sb/bus" ]; then
    printf 'the private bus never listened on %s\n' "$sb/bus"
    kill "$dbpid" 2>/dev/null
    rm -rf -- "$sb"
    return 1
  fi

  mapfile -t av < <(printf '%s\n' "$argv")
  # The file's own argv, against a bus nobody has claimed. `org.freedesktop.DBus` is the positive
  # control: it is a name the bus genuinely owns right now, so the quoted-token shape the guard tests
  # for is the shape a real reply actually has, not one this row invented.
  free="$(nc_ask "$sb" "$addr" - - "${av[@]}")"
  [ -n "$free" ] || { printf 'the private bus gave no answer to the ask the file runs (%s)\n' "$(head -c 160 "$sb/stderr.log" | tr '\n' ' ')"; rc=1; }
  if [ "$rc" -eq 0 ]; then
    nc_holds "$free" 'org.freedesktop.DBus' \
      || { printf 'the reply from a real bus does not carry an owned name as a quoted token, so the guard tests a shape that does not exist\n'; rc=1; }
  fi
  if [ "$rc" -eq 0 ]; then
    nc_holds "$free" "$iface" \
      && { printf 'a fresh private bus already reports %s as owned, so the row cannot measure the claim path\n' "$iface"; rc=1; }
  fi
  # And the name really was free: requesting it the way a server would reports primary ownership.
  if [ "$rc" -eq 0 ]; then
    claimreply="$(nc_ask "$sb" "$addr" - - busctl --user --no-pager call org.freedesktop.DBus \
      /org/freedesktop/DBus org.freedesktop.DBus RequestName su "$iface" 0)"
    [ "$claimreply" = "u 1" ] \
      || { printf 'the private bus answered RequestName with "%s" instead of "u 1", so the claim path is not what the guard opens\n' "$claimreply"; rc=1; }
    # Measured, and the reason the taken half needs a stub: the requester drops the name as it exits, so
    # no closed tool can be seen holding it. The row states that instead of pretending otherwise.
    held="$(nc_ask "$sb" "$addr" - - "${av[@]}")"
    nc_holds "$held" "$iface" \
      && { printf 'the private bus still reports %s as owned after the requester exited, so the stub is not what this row measures\n' "$iface"; rc=1; }
  fi

  # The other half of the branch: the same argv, the same reply shape, this time with the name held.
  # A stub busctl first on PATH supplies the ownership fact no closed tool can hold open long enough
  # to be seen (measured: busctl, gdbus and dbus-send all release the name as they exit).
  local stubreply taken_reply decoy_reply logged_ask
  if [ "$rc" -eq 0 ]; then
    printf '%s\n' '#!/bin/sh' 'printf "%s " "$@" >> "$NC_ASKLOG"' 'printf "\n" >> "$NC_ASKLOG"' 'cat "$NC_REPLY"' > "$sb/bin/busctl"
    chmod +x "$sb/bin/busctl"
    taken_reply="$(printf '%s ' "$free" | tr '\n' ' ')"
    taken_reply="$taken_reply \"$iface\""
    decoy_reply="$(printf '%s ' "$free" | tr '\n' ' ')"
    decoy_reply="$decoy_reply \"$iface.Echo\""
    printf '%s\n' "$taken_reply" > "$sb/taken.txt"
    : >"$sb/ask.log"
    stubreply="$(nc_ask "$sb" "$addr" "$sb/bin" "$sb/taken.txt" "${av[@]}")"
    logged_ask="$(head -1 "$sb/ask.log")"
    [ -n "$logged_ask" ] || { printf 'the stub busctl never ran, so the file argv is not what the guard would execute\n'; rc=1; }
    # argv[0] is the program, so the stub sees the rest. Comparing them is what proves the tokens the file
    # declares are the tokens a process actually received, rather than a command this row typed by hand.
    [ "$logged_ask" = "$(printf '%s\n' "$argv" | tail -n +2 | tr '\n' ' ')" ] \
      || { printf 'the ask that reached the bus was "%s", not the argv %s declares\n' "$logged_ask" "$NC_QML"; rc=1; }
    [ "$stubreply" = "$taken_reply" ] \
      || { printf 'the stub answer came back altered, so the taken branch was not measured\n'; rc=1; }
    nc_holds "$stubreply" "$iface" \
      || { printf 'the token rule does not report an owned name in the reply shape a real bus gives, so the taken branch is unreachable\n'; rc=1; }
    printf '%s\n' "$decoy_reply" > "$sb/decoy.txt"
    decoy="$(nc_ask "$sb" "$addr" "$sb/bin" "$sb/decoy.txt" "${av[@]}")"
    nc_holds "$decoy" "$iface" \
      && { printf 'the token rule matches %s.Echo, so the shell would yield to a name that is not its interface\n' "$iface"; rc=1; }
  fi

  kill "$dbpid" 2>/dev/null
  tries=0
  while [ "$tries" -lt 30 ] && kill -0 "$dbpid" 2>/dev/null; do
    tries=$((tries + 1))
    sleep 0.1
  done
  if kill -0 "$dbpid" 2>/dev/null; then
    printf 'the private bus is still running after the row finished\n'
    rc=1
  fi
  rm -rf -- "$sb"
  [ "$rc" -eq 0 ] || return 1

  printf 'notification claim: %s named once in %s and recorded in %s; the ask is a busctl ListNames on org.freedesktop.DBus by name with no ownership argument and no RequestName in the file; a private session bus owned by this row answered that argv with an owned token and without the interface, and RequestName returned primary owner; through a stub busctl the same argv returned the real reply shape with the name held, which the token rule reports as taken and ignores as %s.Echo; the server is constructed once inside a deferred Component, the loader opens it only after the ask answered, the yield logs and returns before the claim, the card deadline is a one-shot Timer that starts nothing, and no bus process is left\n' \
    "$iface" "$NC_QML" "$NC_DOC" "$iface"
  return 0
}

check_notification_claim() {
  check_notification_claim_impl .
}

# ---- Bootstrap + session entry ----

# The install table in §7 and the plan that implements it live in two files, so the row reads the table
# and requires scripts/bootstrap.sh to agree with it: a destination settled on either side alone reddens
# here. Every measurement runs in a fabricated $HOME under tools/out/ — the row never links into the real
# config tree, and neither script ever sees the owner's HOME (§7 makes both owner-only).
BOOT_DOC="docs/architecture.md"
BOOT_BIN_REL="core/target/release/cattinum-core"
BOOT_SB="$OUT/bootstrap"

boot_tree() { # $1 = directory -> one hash over every path, type and link text below it
  find "$1" -printf '%y %P %l\n' 2>/dev/null | LC_ALL=C sort | sha256sum | cut -d' ' -f1
}

boot_home() { # $1 = case name -> a fresh fabricated $HOME, printed
  local h="$BOOT_SB/$1"
  rm -rf -- "$h"
  mkdir -p "$h/.config" "$h/.local/state"
  printf '%s' "$h"
}

BOOT_EXTRA=()

boot_run() { # $1 = repo, $2 = home, $3 = script, $4.. = flags; the stub dir leads PATH, no XDG_* leaks in
  local repo="$1" home="$2" script="$3"
  shift 3
  env -i PATH="$BOOT_SB/bin:$PATH" HOME="$home" ${BOOT_EXTRA[@]+"${BOOT_EXTRA[@]}"} \
    timeout 30 bash "$repo/$script" "$@"
}

boot_first() { # $1 = text -> its first line, so a failure names what the script actually answered
  printf '%s\n' "$1" | head -1
}

boot_code() { # $1 = script -> the body with blank lines and full-line comments gone
  grep -vE '^[[:space:]]*(#|$)' "$1"
}

boot_rows() { # $1 = bootstrap output -> "state<TAB>source<TAB>destination" per destination it planned
  awk '$3 == "->" { printf "%s\t%s\t%s\n", $1, $2, $4 }' <<<"$1"
}

boot_source_of() { # $1 = bootstrap output, $2 = source cell -> the path the plan resolved that row to
  awk -v want="$2" '
    $3 == "->" { printing = ($2 == want); next }
    printing && $1 == "source:" { print $2; exit }
  ' <<<"$1"
}

# Only a settled, symlinked row can enter the plan, and that is the shape the table shows: an XDG
# destination plus a yes in the decision column. "stay in the repo" and the undecided row are excluded
# by that shape, so a destination the owner settles becomes a plan row or this row says so.
boot_doc_pairs() { # $1 = architecture.md -> "repo source<TAB>destination variable form" per settled link
  awk -F'|' '
    { for (i = 1; i <= NF; i++) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", $i); gsub(/`/, "", $i) } }
    $3 ~ /^\$XDG_/ && $4 ~ /^yes/ { sub(/\/$/, "", $2); printf "%s\t%s\n", $2, $3 }
  ' "$1"
}

boot_dest_of() { # $1 = destination from the table, $2 = fabricated $HOME -> the path it resolves to
  case "$1" in
    '$XDG_CONFIG_HOME/'*) printf '%s/.config/%s' "$2" "${1#'$XDG_CONFIG_HOME/'}" ;;
    '$XDG_STATE_HOME/'*) printf '%s/.local/state/%s' "$2" "${1#'$XDG_STATE_HOME/'}" ;;
    *) return 1 ;;
  esac
}

boot_hash() { # $1 = file -> its sha256, empty when the file is absent so a missing manifest reads once
  [ -f "$1" ] || return 0
  sha256sum <"$1" | cut -d' ' -f1
}

boot_manifest_of() { printf '%s/.local/state/cattinum/bootstrap-manifest.tsv' "$1"; }

boot_linked() { # $1 = manifest, $2 = destination -> the state recorded for that pair, empty when unrecorded
  [ -f "$1" ] || return 0
  awk -F'\t' -v d="$2" 'NF == 3 && $3 == d { print $1 }' "$1"
}

check_bootstrap_impl() {
  local root="${1:-.}"
  local repo doc problems=() stub h out rc rows manifest state src dest rel var i n code
  local stage ch nb noh rh hash_before hash_after man_hash tree_hypr tree_docs
  local -a b_rel=() b_var=()

  repo="$(cd -- "$root" 2>/dev/null && pwd)" \
    || {
      printf 'the bootstrap row has no tree to run in\n'
      return 1
    }
  doc="$repo/$BOOT_DOC"
  [ -f "$doc" ] || {
    printf 'the install table in %s cannot be read, so the plan has nothing to be checked against\n' "$BOOT_DOC"
    return 1
  }
  for stub in scripts/bootstrap.sh scripts/rollback.sh; do
    [ -f "$repo/$stub" ] || problems+=("$stub is missing while T012 is open")
  done
  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi

  # The static half: three commands the install path may never reach for, whatever the sandbox says.
  for stub in scripts/bootstrap.sh scripts/rollback.sh; do
    code="$(boot_code "$repo/$stub")"
    printf '%s\n' "$code" | grep -qE '(^|[^[:alnum:]_])sudo([^[:alnum:]_]|$)' \
      && problems+=("$stub reaches for sudo, which §7 keeps out of the install path")
    printf '%s\n' "$code" | grep -qE '(^|[^[:alnum:]_])git([^[:alnum:]_]|$)' \
      && problems+=("$stub shells out to git, so the undo would rewrite the repo rather than the links")
    printf '%s\n' "$code" | grep -qE '\brm[[:space:]]+(-[[:alnum:]]+[[:space:]]+)*-[[:alnum:]]*r[[:alnum:]]*' \
      && problems+=("$stub removes a whole tree, and §7 lets it unlink only what it linked")
  done
  boot_code "$repo/scripts/rollback.sh" | grep -qF 'checkout' \
    && problems+=('scripts/rollback.sh undoes with checkout, which leaves files it never tracked on disk')
  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi

  rm -rf -- "$BOOT_SB"
  mkdir -p "$BOOT_SB/bin" || {
    printf 'cannot write the bootstrap sandbox\n'
    return 1
  }
  : >"$BOOT_SB/calls.log"
  for stub in sudo git; do
    {
      printf '#!/usr/bin/env bash\n'
      printf 'printf "%%s\\t%%s\\n" "%s" "$*" >>"%s"\n' "$stub" "$BOOT_SB/calls.log"
      printf 'exit 0\n'
    } >"$BOOT_SB/bin/$stub"
    chmod +x "$BOOT_SB/bin/$stub"
  done
  tree_hypr="$(boot_tree "$repo/hypr")"
  tree_docs="$(boot_tree "$repo/docs")"

  # The scripts run against a staged tree, not the checkout: §7's artifact rule is only about a binary
  # existing at that path, and the row must not put a fake `cattinum-core` into the real `core/target/`
  # (scripts/start-session.sh would find it) nor build one, which SPEC §7 keeps behind a named yes. `cmp`
  # below is what makes the stage honest — the bytes this row executes are the tracked bytes.
  stage="$BOOT_SB/stage"
  mkdir -p "$stage/scripts" "$stage/hypr" "$stage/core/target/release" || {
    printf 'cannot stage the tree the install runs against\n'
    return 1
  }
  cp "$repo/scripts/bootstrap.sh" "$repo/scripts/rollback.sh" "$stage/scripts/" || {
    printf 'cannot stage the install scripts\n'
    return 1
  }
  cp -R "$repo/hypr/." "$stage/hypr/" || {
    printf 'cannot stage the hypr source the plan links\n'
    return 1
  }
  printf '#!/bin/sh\nexit 0\n' >"$stage/core/target/release/cattinum-core"
  chmod +x "$stage/core/target/release/cattinum-core"
  for stub in scripts/bootstrap.sh scripts/rollback.sh; do
    cmp -s "$repo/$stub" "$stage/$stub" \
      || problems+=("the staged $stub is not the tracked file, so the row would measure a fixture")
  done
  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi

  # ---- the dry run, and the plan against the table ----
  h="$(boot_home dryrun)"
  hash_before="$(boot_tree "$h")"
  out="$(boot_run "$stage" "$h" scripts/bootstrap.sh 2>&1)"
  rc=$?
  hash_after="$(boot_tree "$h")"
  [ "$rc" -eq 0 ] || problems+=("the dry run on an empty home exits $rc: $(boot_first "$out")")
  [ "$hash_before" = "$hash_after" ] \
    || problems+=('the dry run changed the fabricated $HOME, so it is not the writes=no mode it announces')
  printf '%s\n' "$out" | grep -qF 'writes=no' || problems+=('the dry run does not announce that it writes nothing')
  printf '%s\n' "$out" | grep -qF 'manifest: absent' \
    || problems+=('the dry run does not report which manifest it would have written')
  [ ! -e "$(boot_manifest_of "$h")" ] || problems+=('the dry run left a manifest behind')

  while IFS=$'\t' read -r rel var; do
    [ -n "$rel" ] || continue
    b_rel+=("$rel")
    b_var+=("$var")
  done <<<"$(boot_doc_pairs "$doc")"
  if [ ${#b_rel[@]} -eq 0 ]; then
    printf '%s settles no destination shaped as an XDG path with a yes decision, so the plan has nothing to be checked against\n' "$BOOT_DOC"
    return 1
  fi
  rows="$(boot_rows "$out")"
  for i in "${!b_rel[@]}"; do
    rel="${b_rel[$i]}"
    if ! dest="$(boot_dest_of "${b_var[$i]}" "$h")"; then
      problems+=("the table settles ${b_var[$i]}, which this row cannot resolve inside a fabricated \$HOME")
      continue
    fi
    state="$(printf '%s\n' "$rows" | awk -F'\t' -v s="$rel" '$2 == s { print $1; exit }')"
    [ "$state" = "CREATE" ] \
      || problems+=("the table settles a link from $rel but the plan carries no CREATE row for that source (it reads '${state:-none}')")
    src="$(boot_source_of "$out" "$rel")"
    [ -n "$src" ] && [ "$(realpath -- "$src" 2>/dev/null)" = "$(realpath -- "$stage/$rel" 2>/dev/null)" ] \
      || problems+=("the plan resolves $rel to '${src:-nothing}' instead of $rel in the tree it installs from")
    n="$(printf '%s\n' "$rows" | awk -F'\t' -v s="$rel" '$2 == s { print $3; exit }')"
    [ "$n" = "$dest" ] || problems+=("the plan links '${n:-nothing}' where the table settles $dest")
  done
  n="$(printf '%s\n' "$rows" | grep -c .)"
  [ "$n" -eq "${#b_rel[@]}" ] \
    || problems+=("the plan carries $n destination(s) but the install table settles ${#b_rel[@]}")

  # The fallback is only half the rule; an explicit XDG root has to be the one the plan uses.
  BOOT_EXTRA=("XDG_CONFIG_HOME=$h/xdgconfig")
  out="$(boot_run "$stage" "$h" scripts/bootstrap.sh 2>&1)"
  rc=$?
  BOOT_EXTRA=()
  [ "$rc" -eq 0 ] || problems+=("the dry run with an explicit XDG_CONFIG_HOME exits $rc: $(boot_first "$out")")
  printf '%s\n' "$out" | grep -qF "$h/xdgconfig/" \
    || problems+=('the plan resolves a destination through $HOME/.config although XDG_CONFIG_HOME was set')
  [ "$hash_after" = "$(boot_tree "$h")" ] \
    || problems+=('the dry run with an explicit XDG_CONFIG_HOME changed the fabricated $HOME')

  # ---- the artifact guard, measured where the artifact genuinely is absent ----
  nb="$BOOT_SB/no-binary"
  noh="$(boot_home nobin)"
  mkdir -p "$nb/scripts" "$nb/hypr" || {
    printf 'cannot stage the no-binary copy of the scripts\n'
    return 1
  }
  cp "$repo/scripts/bootstrap.sh" "$repo/scripts/rollback.sh" "$nb/scripts/" \
    || {
      printf 'cannot copy the scripts into the no-binary stage\n'
      return 1
    }
  out="$(boot_run "$nb" "$noh" scripts/bootstrap.sh --apply 2>&1)"
  rc=$?
  [ "$rc" -eq 3 ] \
    || problems+=("--apply without $BOOT_BIN_REL exits $rc, §7 reserves exit 3 for that refusal: $(boot_first "$out")")
  printf '%s\n' "$out" | grep -qF "$BOOT_BIN_REL" \
    || problems+=("the artifact refusal does not name the binary it wants: $(boot_first "$out")")
  printf '%s\n' "$out" | grep -qF 'cargo build --release' \
    || problems+=('the artifact refusal does not hand over the command that builds the artifact')
  for i in "${!b_rel[@]}"; do
    dest="$(boot_dest_of "${b_var[$i]}" "$noh")" || continue
    [ ! -L "$dest" ] || problems+=('--apply linked a destination after refusing for the missing artifact')
  done
  [ ! -e "$(boot_manifest_of "$noh")" ] \
    || problems+=('--apply recorded a manifest after refusing for the missing artifact')

  # ---- apply, then apply again ----
  h="$(boot_home apply)"
  manifest="$(boot_manifest_of "$h")"
  out="$(boot_run "$stage" "$h" scripts/bootstrap.sh --apply 2>&1)"
  rc=$?
  [ "$rc" -eq 0 ] || problems+=("--apply on an empty home exits $rc: $(boot_first "$out")")
  [ -f "$manifest" ] || problems+=('--apply linked destinations without recording a manifest')
  n="$(awk -F'\t' 'NF == 3' "$manifest" 2>/dev/null | grep -c .)"
  [ "${n:-0}" -eq "${#b_rel[@]}" ] \
    || problems+=("the manifest holds $n pair(s) for a plan of ${#b_rel[@]}")
  for i in "${!b_rel[@]}"; do
    dest="$(boot_dest_of "${b_var[$i]}" "$h")" || continue
    [ -L "$dest" ] || problems+=("--apply left $dest unlinked")
    [ "$(realpath -- "$dest" 2>/dev/null)" = "$(realpath -- "$stage/${b_rel[$i]}" 2>/dev/null)" ] \
      || problems+=("$dest does not resolve to ${b_rel[$i]} in this checkout")
    state="$(boot_linked "$manifest" "$dest")"
    [ "$state" = "linked" ] \
      || problems+=("a pair this run created is recorded as '${state:-nothing}', so the undo cannot claim it")
  done
  hash_before="$(boot_tree "$h")"
  man_hash="$(boot_hash "$manifest")"
  out="$(boot_run "$stage" "$h" scripts/bootstrap.sh --apply 2>&1)"
  rc=$?
  [ "$rc" -eq 0 ] || problems+=("the second --apply exits $rc: $(boot_first "$out")")
  printf '%s\n' "$out" | grep -qF ' OK ' \
    || problems+=('the second --apply does not read the link it made as OK, so applying is not idempotent')
  [ "$(boot_hash "$manifest")" = "$man_hash" ] \
    || problems+=('the manifest is not byte-stable across two applies, so an undo cannot be checked against it')
  [ "$(boot_tree "$h")" = "$hash_before" ] || problems+=('the second --apply changed the tree')

  # ---- status over an applied home ----
  out="$(boot_run "$stage" "$h" scripts/bootstrap.sh --status 2>&1)"
  rc=$?
  [ "$rc" -eq 0 ] || problems+=("--status on an applied home exits $rc: $(boot_first "$out")")
  printf '%s\n' "$out" | grep -qF 'LINKED' || problems+=('--status does not report the link it can see on disk')
  printf '%s\n' "$out" | grep -qF 'agree' || problems+=('--status reads the plan, the disk and the manifest without a verdict')
  [ "$(boot_tree "$h")" = "$hash_before" ] || problems+=('the status call changed the fabricated $HOME')

  # ---- the conflict guard ----
  for i in "${!b_rel[@]}"; do
    ch="$(boot_home "conflict-dir-$i")"
    dest="$(boot_dest_of "${b_var[$i]}" "$ch")" || continue
    mkdir -p "$dest/owner-file"
    printf 'keep me\n' >"$dest/owner-file/notes.txt"
    hash_before="$(boot_tree "$ch")"
    out="$(boot_run "$stage" "$ch" scripts/bootstrap.sh 2>&1)"
    rc=$?
    printf '%s\n' "$out" | grep -qF 'CONFLICT' \
      || problems+=("a real directory at $dest is not labelled CONFLICT: $(boot_first "$out")")
    [ "$rc" -ne 0 ] || problems+=('the plan exits 0 although a destination collides with what the owner has')
    out="$(boot_run "$stage" "$ch" scripts/bootstrap.sh --apply 2>&1)"
    rc=$?
    printf '%s\n' "$out" | grep -qF 'nothing linked' \
      || problems+=("--apply over a collision does not say the whole batch was refused: $(boot_first "$out")")
    [ -z "$(find "$ch" -name '*.bak' -print -quit 2>/dev/null)" ] \
      || problems+=('--apply copied the colliding destination aside instead of refusing it')
    [ "$rc" -ne 0 ] || problems+=("--apply over a colliding $dest reports success, so the batch is not refused")
    [ ! -e "$(boot_manifest_of "$ch")" ] || problems+=('--apply recorded a manifest for a batch it refused')
    [ -f "$dest/owner-file/notes.txt" ] || problems+=("--apply overwrote what was already at $dest")
    [ "$(boot_tree "$ch")" = "$hash_before" ] \
      || problems+=("--apply over a colliding $dest touched the fabricated \$HOME")

    ch="$(boot_home "conflict-link-$i")"
    dest="$(boot_dest_of "${b_var[$i]}" "$ch")" || continue
    mkdir -p "$ch/elsewhere"
    ln -s "$ch/elsewhere" "$dest"
    out="$(boot_run "$stage" "$ch" scripts/bootstrap.sh --apply 2>&1)"
    rc=$?
    [ "$rc" -ne 0 ] || problems+=("--apply accepted a destination already linked somewhere else: $dest")
    [ "$(realpath -- "$dest" 2>/dev/null)" = "$(realpath -- "$ch/elsewhere")" ] \
      || problems+=('--apply retargeted a foreign link it had only reported as a conflict')
    [ ! -e "$(boot_manifest_of "$ch")" ] || problems+=('--apply recorded a manifest for a link it never made')
  done

  # ---- the undo ----
  rh="$(boot_home undo)"
  out="$(boot_run "$stage" "$rh" scripts/bootstrap.sh --apply 2>&1)"
  [ $? -eq 0 ] || problems+=("the undo case never reached an applied home: $(boot_first "$out")")
  out="$(boot_run "$stage" "$rh" scripts/rollback.sh 2>&1)"
  rc=$?
  [ "$rc" -eq 0 ] || problems+=("rollback over a clean install exits $rc: $(boot_first "$out")")
  printf '%s\n' "$out" | grep -qF ' removed,' || problems+=('rollback does not count what it removed')
  for i in "${!b_rel[@]}"; do
    dest="$(boot_dest_of "${b_var[$i]}" "$rh")" || continue
    [ ! -e "$dest" ] && [ ! -L "$dest" ] || problems+=("rollback left $dest behind")
    [ -e "$stage/${b_rel[$i]}" ] || problems+=("rollback deleted ${b_rel[$i]} from the staged tree, which it only ever linked")
  done
  [ ! -e "$(boot_manifest_of "$rh")" ] || problems+=('rollback kept the manifest after undoing its last pair')
  out="$(boot_run "$stage" "$rh" scripts/bootstrap.sh --status 2>&1)"
  rc=$?
  [ "$rc" -eq 0 ] || problems+=("--status after a full undo exits $rc: $(boot_first "$out")")
  printf '%s\n' "$out" | grep -qF 'ABSENT' || problems+=('--status after a full undo does not see the destination gone')
  printf '%s\n' "$out" | grep -qF 'agree' || problems+=('--status after a full undo leaves the manifest in disagreement')

  # A pair that was already correct on disk predates this repo, so undoing the install must not undo it.
  rh="$(boot_home adopted)"
  for i in "${!b_rel[@]}"; do
    dest="$(boot_dest_of "${b_var[$i]}" "$rh")" || continue
    mkdir -p "$(dirname -- "$dest")"
    ln -s "$stage/${b_rel[$i]}" "$dest"
  done
  out="$(boot_run "$stage" "$rh" scripts/bootstrap.sh --apply 2>&1)"
  [ $? -eq 0 ] || problems+=("--apply refused a home whose links were already correct: $(boot_first "$out")")
  for i in "${!b_rel[@]}"; do
    dest="$(boot_dest_of "${b_var[$i]}" "$rh")" || continue
    state="$(boot_linked "$(boot_manifest_of "$rh")" "$dest")"
    [ "$state" = "adopted" ] \
      || problems+=("a link this repo inherited is recorded as '${state:-nothing}'; only a link it created may be undone")
  done
  out="$(boot_run "$stage" "$rh" scripts/rollback.sh 2>&1)"
  rc=$?
  [ "$rc" -eq 0 ] || problems+=("rollback over an adopted pair exits $rc: $(boot_first "$out")")
  for i in "${!b_rel[@]}"; do
    dest="$(boot_dest_of "${b_var[$i]}" "$rh")" || continue
    [ -L "$dest" ] || problems+=("rollback removed $dest, an adopted pair this repo never created")
  done
  out="$(boot_run "$stage" "$rh" scripts/bootstrap.sh --status 2>&1)"
  printf '%s\n' "$out" | grep -qF 'ADOPTED' || problems+=('--status cannot tell an adopted pair from a linked one')

  # Retargeted after the install, and replaced by a real directory, are both cases where the row in the
  # manifest is true about history and false about the disk: undo has to refuse and say so.
  rh="$(boot_home retargeted)"
  boot_run "$stage" "$rh" scripts/bootstrap.sh --apply >/dev/null 2>&1
  mkdir -p "$rh/elsewhere"
  for i in "${!b_rel[@]}"; do
    dest="$(boot_dest_of "${b_var[$i]}" "$rh")" || continue
    [ -L "$dest" ] && rm -- "$dest"
    ln -s "$rh/elsewhere" "$dest"
  done
  out="$(boot_run "$stage" "$rh" scripts/rollback.sh 2>&1)"
  rc=$?
  [ "$rc" -ne 0 ] || problems+=('rollback exited 0 while leaving a link it could not undo in place')
  for i in "${!b_rel[@]}"; do
    dest="$(boot_dest_of "${b_var[$i]}" "$rh")" || continue
    [ "$(realpath -- "$dest" 2>/dev/null)" = "$(realpath -- "$rh/elsewhere")" ] \
      || problems+=('rollback removed a link the owner had retargeted somewhere else')
    [ "$(boot_linked "$(boot_manifest_of "$rh")" "$dest")" = "linked" ] \
      || problems+=('rollback dropped the manifest row it could not honour')
  done

  rh="$(boot_home replaced)"
  boot_run "$stage" "$rh" scripts/bootstrap.sh --apply >/dev/null 2>&1
  for i in "${!b_rel[@]}"; do
    dest="$(boot_dest_of "${b_var[$i]}" "$rh")" || continue
    [ -L "$dest" ] && rm -- "$dest"
    mkdir -p "$dest"
    printf 'owner wrote this\n' >"$dest/real-file"
    hash_before="$(boot_tree "$dest")"
    out="$(boot_run "$stage" "$rh" scripts/rollback.sh 2>&1)"
    rc=$?
    [ "$rc" -ne 0 ] || problems+=('rollback exited 0 over a real directory that no manifest row may authorise removing')
    [ "$(boot_tree "$dest")" = "$hash_before" ] || problems+=('rollback touched a real directory that replaced its link')
  done

  # The manifest outlives the disk it describes whenever the owner unlinks by hand; a fresh install has to
  # earn the `linked` state again rather than inherit the stale `adopted` row.
  rh="$(boot_home relinked)"
  boot_run "$stage" "$rh" scripts/bootstrap.sh --apply >/dev/null 2>&1
  for i in "${!b_rel[@]}"; do
    dest="$(boot_dest_of "${b_var[$i]}" "$rh")" || continue
    [ -L "$dest" ] && rm -- "$dest"
  done
  out="$(boot_run "$stage" "$rh" scripts/bootstrap.sh --apply 2>&1)"
  [ $? -eq 0 ] || problems+=("the install after a hand-removed link failed: $(boot_first "$out")")
  for i in "${!b_rel[@]}"; do
    dest="$(boot_dest_of "${b_var[$i]}" "$rh")" || continue
    state="$(boot_linked "$(boot_manifest_of "$rh")" "$dest")"
    [ "$state" = "linked" ] \
      || problems+=("a link this run recreated is recorded as '${state:-nothing}', so rollback would leave it")
  done
  out="$(boot_run "$stage" "$rh" scripts/rollback.sh 2>&1)"
  rc=$?
  [ "$rc" -eq 0 ] || problems+=("rollback over a relinked pair exits $rc: $(boot_first "$out")")

  # An undo with nothing recorded is a no-op, not a failure.
  rh="$(boot_home nothing)"
  out="$(boot_run "$stage" "$rh" scripts/rollback.sh 2>&1)"
  rc=$?
  [ "$rc" -eq 0 ] || problems+=("rollback without a manifest exits $rc: $(boot_first "$out")")
  printf '%s\n' "$out" | grep -qF 'no manifest' || problems+=('rollback without a manifest does not say the state is empty')

  # ---- what must never have happened at all ----
  [ ! -s "$BOOT_SB/calls.log" ] \
    || problems+=("the install path called: $(tr '\n' ';' <"$BOOT_SB/calls.log")")
  [ "$(boot_tree "$repo/hypr")" = "$tree_hypr" ] || problems+=('the install path wrote into the repo source it links')
  [ "$(boot_tree "$repo/docs")" = "$tree_docs" ] || problems+=('the install path wrote into the repo docs')

  if [ ${#problems[@]} -gt 0 ]; then
    printf '%s\n' "${problems[@]}"
    return 1
  fi

  printf 'bootstrap: %d settled destination(s) from %s matched pair-for-pair by the plan, which follows an explicit XDG_CONFIG_HOME; the dry run and the status call leave a fabricated $HOME byte-identical; --apply links the destination to the staged tree, records it as linked, and a second --apply moves neither the tree nor the manifest hash; --apply with no artifact at that path refuses at exit 3 having written nothing; a real directory and a foreign link are both labelled CONFLICT and refuse the whole batch with no manifest and no byte changed; rollback unlinks only what it recorded as linked, keeps an adopted pair, refuses a retargeted link and a replaced directory at exit 1, and leaves --status clean afterwards; a stale manifest row cannot cost a recreated link its provenance; the counting sudo and git stubs on PATH were never called, the scripts the row ran are byte-identical to the tracked files, and the checkout tree is untouched\n' \
    "${#b_rel[@]}" "$BOOT_DOC"
  return 0
}

check_bootstrap() {
  # No cargo here on purpose: the staged artifact is a stub because §7's rule only tests that a binary
  # exists at that path, and building a release daemon for an installer row would put a gated command
  # (docs/SPEC.md §7, named yes) inside every gate run without measuring one byte of the daemon.
  check_bootstrap_impl .
}


# ---- spec table ----

SPEC_GROUP=()
SPEC_NAME=()
SPEC_OWNER=()
SPEC_FN=()

add_spec() {
  SPEC_GROUP+=("$1")
  SPEC_NAME+=("$2")
  SPEC_OWNER+=("$3")
  SPEC_FN+=("$4")
}

add_spec "Hygiene" "tooling-audit" "T001" check_tooling_audit
add_spec "Hygiene" "no-machine-paths" "T001" check_no_machine_paths
add_spec "Hygiene" "no-escaping-paths" "T001" check_no_escaping_paths
add_spec "Hygiene" "no-secrets" "T001" check_no_secrets
add_spec "Hygiene" "no-gitkeep-or-empty-dirs" "T001" check_no_gitkeep_or_empty_dirs
add_spec "Hygiene" "required-skeleton-files" "T001" check_required_skeleton_files
add_spec "Hygiene" "registry-format" "T001" check_registry_format
add_spec "Hygiene" "self-test" "T001" check_self_test
add_spec "Hygiene" "licence" "T002" check_licence
add_spec "Hygiene" "docs map" "T005" check_docs_map

add_spec "No polling" "no-polling" "T001" check_no_polling

add_spec "Rust · theme · host tools" "cargo-fmt" "T003" check_cargo_fmt
add_spec "Rust · theme · host tools" "cargo-clippy" "T003" check_cargo_clippy
add_spec "Rust · theme · host tools" "cargo-test" "T003" check_cargo_test
add_spec "Rust · theme · host tools" "render byte-stable" "T003" check_render_byte_stable
add_spec "Rust · theme · host tools" "generated-in-sync" "T003" check_generated_in_sync
add_spec "Rust · theme · host tools" "theme check" "T003" check_theme_check
add_spec "Rust · theme · host tools" "hyprland-verify-config" "T003" check_hyprland_verify_config
add_spec "Rust · theme · host tools" "terminal trio" "T004" check_terminal_trio
add_spec "Rust · theme · host tools" "fonts-vietnamese" "T004" check_fonts_vietnamese

add_spec "Core IPC + lifecycle" "daemon lifecycle" "T006" check_daemon_lifecycle
add_spec "Core IPC + lifecycle" "IPC client" "T009" check_ipc_client
add_spec "Core IPC + lifecycle" "telemetry" "T016" check_unimplemented

add_spec "OSD sources" "OSD sources" "T008" check_osd_sources
add_spec "OSD sources" "launcher handoff" "T007" check_launcher_handoff
add_spec "OSD sources" "UI state" "T010" check_ui_state

add_spec "QML parameters + view clauses" "QML parameters" "T008" check_qml_parameters
add_spec "QML parameters + view clauses" "view clauses" "T008" check_view_clauses
add_spec "QML parameters + view clauses" "positioner size" "T008" check_positioner_size
add_spec "QML parameters + view clauses" "singleton names" "T008" check_singleton_names
add_spec "QML parameters + view clauses" "window geometry" "T008" check_window_geometry

add_spec "Screenshot + pidfile" "screenshot" "T017" check_unimplemented

add_spec "Autostart parity" "autostart" "T018" check_unimplemented
add_spec "Autostart parity" "notification claim" "T011" check_notification_claim

add_spec "Bootstrap + session entry" "bootstrap" "T012" check_bootstrap
add_spec "Bootstrap + session entry" "session entry" "T021" check_unimplemented

# ---- --break fixtures: plant one fault, run the real check against it ----

break_supported() {
  case "$1" in
    no-machine-paths|no-escaping-paths|no-secrets|no-gitkeep-or-empty-dirs) return 0 ;;
    required-skeleton-files|registry-format|self-test|licence) return 0 ;;
    "docs map"|tooling-audit|no-polling) return 0 ;;
    cargo-fmt|cargo-clippy|cargo-test) return 0 ;;
    "render byte-stable"|generated-in-sync|"theme check") return 0 ;;
    hyprland-verify-config|"terminal trio"|fonts-vietnamese) return 0 ;;
    "daemon lifecycle"|"launcher handoff"|"IPC client") return 0 ;;
    "OSD sources"|"QML parameters"|"view clauses") return 0 ;;
    "positioner size") return 0 ;;
    "singleton names") return 0 ;;
    "window geometry") return 0 ;;
    "UI state") return 0 ;;
    "notification claim") return 0 ;;
    bootstrap) return 0 ;;
  esac
  return 1
}

break_eval() {
  local name="$1"
  mkdir -p "$OUT/break"
  case "$name" in
    no-machine-paths)
      local fx="tools/out/break/leak-machine-path.txt"
      printf 'sample leak: /home/leakuser/project/notes.txt\n' > "$fx"
      scan_regex "$RE_MACHINE_PATH" "$fx"
      ;;
    no-escaping-paths)
      local fx="tools/out/break/leak-escaping-path.txt"
      printf 'sample escape: ../../outside/tree/file\n' > "$fx"
      scan_regex "$RE_ESCAPING_PATH" "$fx"
      ;;
    no-secrets)
      local fx="tools/out/break/leak-secret.txt"
      printf 'token: ghp_AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\n' > "$fx"
      scan_regex "$RE_SECRETS" "$fx"
      ;;
    no-gitkeep-or-empty-dirs)
      local sb="$OUT/break/empty-dir-sandbox"
      mkdir -p "$sb/nested/empty_leaf"
      printf 'x\n' > "$sb/keep.txt"
      find_empty_dirs "$sb"
      ;;
    required-skeleton-files)
      local sb="$OUT/break/skeleton-sandbox"
      mkdir -p "$sb"
      check_required_skeleton_files_impl "$sb"
      ;;
    registry-format)
      local fx="$OUT/break/TASKS-bad.md"
      printf '| ID | Task | Status | Notes/PR |\n| --- | --- | --- | --- |\n| T001 | broken | IN PROGRESS | |\n' > "$fx"
      check_registry_format_impl "$fx"
      ;;
    self-test)
      check_self_test
      ;;
    licence)
      local sb="$OUT/break/licence-sandbox"
      mkdir -p "$sb"
      printf 'MIT License\n' > "$sb/LICENSE"
      printf '# demo\n\n## Licence\n\nMIT\n' > "$sb/README.md"
      check_licence_impl "$sb"
      ;;
    "docs map")
      local sb="$OUT/break/docs-map-sandbox"
      mkdir -p "$sb"
      ALL_DONE_BREAK=1 check_docs_map_impl "$sb"
      ;;
    tooling-audit)
      local sb="$OUT/break/path-sandbox" b p
      mkdir -p "$sb"
      for b in "${REQUIRED_BINS[@]}"; do
        [ "$b" = "awk" ] && continue
        p="$(command -v "$b")" || continue
        ln -sf "$p" "$sb/$b"
      done
      ( PATH="$sb" check_tooling_audit )
      ;;
    no-polling)
      local fx="tools/out/break/poll.sh"
      printf '#!/usr/bin/env bash\nwhile true; do\n  sleep 5\ndone\n' > "$fx"
      no_polling_impl "$fx"
      ;;
    cargo-fmt)
      local crate; crate="$(break_clone_crate)"
      printf '\npub fn gate_break( ) ->i32{42}\n' >> "$crate/src/lib.rs"
      check_cargo_fmt_impl "$crate"
      ;;
    cargo-clippy)
      local crate; crate="$(break_clone_crate)"
      printf '\npub fn gate_break() -> i32 {\n    let unused = 1;\n    return 2;\n}\n' >> "$crate/src/lib.rs"
      check_cargo_clippy_impl "$crate"
      ;;
    cargo-test)
      local crate; crate="$(break_clone_crate)"
      printf '\n#[test]\nfn gate_break_fails() {\n    panic!("planted fault");\n}\n' >> "$crate/tests/render.rs"
      check_cargo_test_impl "$crate"
      ;;
    "daemon lifecycle")
      local crate missed="" fault rc out
      crate="$(break_clone_crate)"
      # Two faults, one per half of the row: the exit path that has to unlink the socket, and the
      # probe that has to tell a live daemon from a corpse. A fixture that only reddens on the
      # first lets the second half rot the moment the unlink test passes again.
      for fault in unlink live-probe; do
        case "$fault" in
          unlink)
            sed -i 's|let _ = fs::remove_file(path);|// planted: the daemon kept the socket open|' "$crate/src/server.rs"
            grep -q 'planted: the daemon kept the socket open' "$crate/src/server.rs" || {
              printf 'the fixture did not reach the shutdown path\n'
              return 1
            }
            ;;
          live-probe)
            sed -i 's#match UnixStream::connect(path) {#match Err::<UnixStream, io::Error>(io::Error::from(io::ErrorKind::ConnectionRefused)) {#' "$crate/src/server.rs"
            grep -q 'io::ErrorKind::ConnectionRefused' "$crate/src/server.rs" || {
              printf 'the fixture did not reach the live/corpse probe\n'
              return 1
            }
            ;;
        esac
        out="$(check_daemon_lifecycle_impl "$crate" 2>&1)"
        rc=$?
        case "$fault" in
          unlink)
            sed -i 's#// planted: the daemon kept the socket open#let _ = fs::remove_file(path);#' "$crate/src/server.rs"
            ;;
          live-probe)
            sed -i 's#match Err::<UnixStream, io::Error>(io::Error::from(io::ErrorKind::ConnectionRefused)) {#match UnixStream::connect(path) {#' "$crate/src/server.rs"
            ;;
        esac
        if [ "$rc" -eq 0 ]; then
          missed="$missed $fault"
        else
          printf '%s -> %s\n' "$fault" "$(printf '%s' "$out" | head -1)"
        fi
      done
      if [ -n "$missed" ]; then
        printf 'the row stayed green with%s planted\n' "$missed"
        return 0
      fi
      return 1
      ;;
    "launcher handoff")
      local fake="$OUT/break/launcher-root" missed="" fault rc out
      for fault in pidfile-argv stale-sig-unlink stamp-guard session-dir-guard; do
        # A fresh copy per fault: these plants delete lines, so restoring them by sed would be a
        # second edit worth testing rather than simply putting the file back.
        rm -rf -- "$fake"
        mkdir -p "$fake/scripts" "$fake/hypr"
        cp "$ROOT/scripts/start-session.sh" "$fake/scripts/start-session.sh"
        cp "$ROOT/hypr/hyprland.lua" "$fake/hypr/hyprland.lua"
        case "$fault" in
          pidfile-argv)
            sed -i 's#pid_is_our_daemon "$pid" || return 1#kill -0 "$pid" 2>/dev/null || return 1#' "$fake/scripts/start-session.sh"
            grep -q 'kill -0 "$pid"' "$fake/scripts/start-session.sh" || {
              printf 'the fixture did not reach the pidfile trust rule\n'
              return 1
            }
            ;;
          stale-sig-unlink)
            sed -i '/^session_dir_set && rm -f -- "\$SESSION_DIR\/hypr\.sig"$/d' "$fake/scripts/start-session.sh"
            grep -qF 'session_dir_set && rm -f -- "$SESSION_DIR/hypr.sig"' "$fake/scripts/start-session.sh" && {
              printf 'the fixture did not reach the pre-handoff signature unlink\n'
              return 1
            }
            ;;
          stamp-guard)
            sed -i '/refusing to write an unsafe signature/d; /refusing to stamp it/d' "$fake/scripts/start-session.sh"
            grep -qE 'unsafe signature|refusing to stamp it' "$fake/scripts/start-session.sh" && {
              printf 'the fixture did not reach the signature guard\n'
              return 1
            }
            ;;
          session-dir-guard)
            # Every layer of the guard goes, not just the caller: any one of them left standing still makes
            # the refusal correct, so the row would rightly stay green and say nothing about this fault.
            sed -i 's#^SESSION_DIR="$(ensure_session_dir)" || exit 1$#SESSION_DIR="$(ensure_session_dir)"#' "$fake/scripts/start-session.sh"
            sed -i '/^\[ -n "$SESSION_DIR" \] || die/d' "$fake/scripts/start-session.sh"
            sed -i 's#^  \[ -n "${SESSION_DIR:-}" \]$#  :#' "$fake/scripts/start-session.sh"
            sed -i 's#^  \[ -n "$1" \] || return 1$#  :#' "$fake/scripts/start-session.sh"
            grep -qF 'SESSION_DIR="$(ensure_session_dir)" || exit 1' "$fake/scripts/start-session.sh" && {
              printf 'the fixture did not reach the session-directory guard\n'
              return 1
            }
            grep -qF '[ -n "$SESSION_DIR" ] || die' "$fake/scripts/start-session.sh" && {
              printf 'the fixture left the caller emptiness check standing\n'
              return 1
            }
            grep -qF '[ -n "${SESSION_DIR:-}" ]' "$fake/scripts/start-session.sh" && {
              printf 'the fixture did not reach the empty-path writers\n'
              return 1
            }
            grep -qF '[ -n "$1" ] || return 1' "$fake/scripts/start-session.sh" && {
              printf 'the fixture did not reach the atomic writer\n'
              return 1
            }
            ;;
        esac
        out="$(check_launcher_handoff_impl "$fake" 2>&1)"
        rc=$?
        if [ "$rc" -eq 0 ]; then
          missed="$missed $fault"
        else
          printf '%s -> %s\n' "$fault" "$(printf '%s' "$out" | head -1)"
        fi
      done
      if [ -n "$missed" ]; then
        printf 'the row stayed green with%s planted\n' "$missed"
        return 0
      fi
      return 1
      ;;
    "OSD sources")
      if ! qml_lint_bin >/dev/null 2>&1; then
        printf 'no Qt6 qmllint on this host: the planted fault cannot be measured\n'
        return 1
      fi
      local fake="$OUT/break/qml-root" missed="" fault rc out want
      for fault in bad-member no-prime hex-colour spawn-outside-exempt; do
        want=""
        # A fresh copy per fault: these plants edit the shipped widgets, and the row lints the tree it is
        # given, so the copy is the restore.
        rm -rf -- "$fake"
        mkdir -p "$fake"
        cp -r quickshell "$fake/quickshell"
        case "$fault" in
          bad-member)
            sed -i 's#Ui\.osdShown#Ui.osdVisivle#' "$fake/quickshell/shell.qml"
            grep -qF 'Ui.osdVisivle' "$fake/quickshell/shell.qml" || {
              printf 'the fixture did not reach the state property read\n'
              return 1
            }
            ;;
          no-prime)
            # The guard becomes a constant false instead of a deleted block: the file still parses, so
            # the row has to fail on the ordering assertion rather than on a syntax error.
            sed -i 's#(root.seen\[kind\] === undefined)#(false)#' "$fake/quickshell/osd/Osd.qml"
            grep -qF 'seen[kind] === undefined' "$fake/quickshell/osd/Osd.qml" && {
              printf 'the fixture did not reach the baseline guard\n'
              return 1
            }
            ;;
          hex-colour)
            # A `%` delimiter: the replacement itself starts with a `#`, which would close an `s#..#`
            # expression and leave sed reporting a bad option instead of planting the colour.
            sed -i 's%^        color: CatPalette.crust$%        color: "#f5e0dc"%' "$fake/quickshell/osd/Osd.qml"
            grep -qF 'color: "#f5e0dc"' "$fake/quickshell/osd/Osd.qml" || {
              printf 'the fixture did not plant an inline colour\n'
              return 1
            }
            ;;
          spawn-outside-exempt)
            # The exempt path is one file wide, so a subprocess anywhere else has to read as a fault. The
            # import keeps the plant lint-clean, which is what forces the row to fail on the spawn law
            # rather than on a syntax complaint about an unknown type.
            sed -i 's#^import Quickshell.Hyprland$#&\nimport Quickshell.Io#' "$fake/quickshell/bar/Bar.qml"
            sed -i 's#^    padding: 6$#&\n    Process { id: gateBreakSpawn }#' "$fake/quickshell/bar/Bar.qml"
            grep -qF 'import Quickshell.Io' "$fake/quickshell/bar/Bar.qml" || {
              printf 'the fixture did not import the process type\n'
              return 1
            }
            grep -qF 'Process { id: gateBreakSpawn }' "$fake/quickshell/bar/Bar.qml" || {
              printf 'the fixture did not plant a subprocess outside the exempt file\n'
              return 1
            }
            want='the shell spawns a process in'
            ;;
        esac
        out="$(check_osd_sources_impl "$fake" 2>&1)"
        rc=$?
        if [ "$rc" -eq 0 ]; then
          missed="$missed $fault"
        elif [ -n "$want" ] && ! printf '%s\n' "$out" | grep -qF "$want"; then
          printf '%s -> the guard named %s never fired, only: %s\n' "$fault" "$want" "$(printf '%s' "$out" | head -2 | tr '\n' ';' | sed 's/;$//')"
          missed="$missed $fault"
        else
          printf '%s -> %s\n' "$fault" "$(printf '%s' "$out" | head -1)"
        fi
      done
      if [ -n "$missed" ]; then
        printf 'the row stayed green with%s planted\n' "$missed"
        return 0
      fi
      return 1
      ;;
    "UI state")
      local fake="$OUT/break/ui-root" missed="" fault rc out ui qmldir want
      # A plant that sed silently skips reads as a green row for the wrong reason, so each one is proven
      # by matching the text it was supposed to write.
      landed() {
        grep -qF "$1" "$2" || {
          printf 'the fixture did not plant %s\n' "$fault"
          return 1
        }
      }
      # Every plant edits the state singleton or one of its consumers, so a fresh copy per fault is the
      # restore. The row is grep-and-count only, so these need no qmllint and no daemon.
      for fault in second-caller dead-property write-only device-import owns-timer not-singleton unregistered; do
        rm -rf -- "$fake"
        mkdir -p "$fake"
        cp -r quickshell "$fake/quickshell"
        ui="$fake/$UI_STATE_QML"
        qmldir="$fake/$UI_STATE_DIR/qmldir"
        case "$fault" in
          second-caller)
            # A duplicate of the shipped call site rather than a new file: the row counts calls across the
            # whole shell, and this is the shape a second widget would actually take.
            sed -i 's#^        Ui\.showOsd(kind, detail, fraction);$#&\n        Ui.showOsd(kind, detail, fraction);#' "$fake/quickshell/osd/Osd.qml"
            [ "$(grep -c 'Ui\.showOsd(' "$fake/quickshell/osd/Osd.qml")" = 2 ] || {
              printf 'the fixture did not add a second caller\n'
              return 1
            }
            want='Ui.showOsd call sites'
            ;;
          dead-property)
            sed -i 's#^    property bool osdShown: false$#&\n    property int osdOrphan: 0#' "$ui"
            landed 'property int osdOrphan: 0' "$ui" || return 1
            want='osdOrphan'
            ;;
          write-only)
            # The reader goes and a direct write appears: osdKind stays declared and stays touched from
            # outside, so only the read/write distinction can catch it.
            sed -i 's#^                text: Ui\.osdKind$#                text: CatPalette.text#' "$fake/quickshell/osd/Osd.qml"
            sed -i 's#^        onTriggered: Ui\.hideOsd()$#        onTriggered: { Ui.osdKind = "orphan"; Ui.hideOsd() }#' "$fake/quickshell/osd/Osd.qml"
            landed 'text: CatPalette.text' "$fake/quickshell/osd/Osd.qml" || return 1
            landed 'Ui.osdKind = "orphan"' "$fake/quickshell/osd/Osd.qml" || return 1
            grep -qF 'text: Ui.osdKind' "$fake/quickshell/osd/Osd.qml" && {
              printf 'the fixture left the osdKind reader in place\n'
              return 1
            }
            want='written by a widget but never read'
            ;;
          device-import)
            sed -i 's#^import QtQuick$#&\nimport Quickshell#' "$ui"
            landed 'import Quickshell' "$ui" || return 1
            want='reaches the shell or a device'
            ;;
          owns-timer)
            sed -i 's#^    function hideOsd() {$#    Timer { id: hideTick; interval: 1000; repeat: false }\n\n    function hideOsd() {#' "$ui"
            landed 'Timer { id: hideTick' "$ui" || return 1
            want='reaches the shell or a device'
            ;;
          not-singleton)
            sed -i '/^pragma Singleton$/d' "$ui"
            grep -qF 'pragma Singleton' "$ui" && {
              printf 'the fixture left the singleton pragma in place\n'
              return 1
            }
            want="has no 'pragma Singleton'"
            ;;
          unregistered)
            sed -i 's#^singleton Ui #Ui #' "$qmldir"
            landed 'Ui 0.0 Ui.qml' "$qmldir" || return 1
            want='does not register Ui as a singleton'
            ;;
        esac
        out="$(check_ui_state_impl "$fake" 2>&1)"
        rc=$?
        if [ "$rc" -eq 0 ]; then
          missed="$missed $fault"
        elif ! printf '%s\n' "$out" | grep -qF "$want"; then
          # A fault that reddens the row for a reason other than its own guard proves nothing about the
          # guard, so say which one went missing instead of claiming a win.
          printf '%s -> the guard named %s never fired, only: %s\n' "$fault" "$want" "$(printf '%s' "$out" | head -2 | tr '\n' ';' | sed 's/;$//')"
          missed="$missed $fault"
        else
          printf '%s -> %s\n' "$fault" "$(printf '%s' "$out" | head -1)"
        fi
      done
      if [ -n "$missed" ]; then
        printf 'the row stayed green with%s planted\n' "$missed"
        return 0
      fi
      return 1
      ;;
    "notification claim")
      local fake="$OUT/break/notification-root" missed="" fault rc out want f nc_landed
      nc_landed() {
        grep -qF "$1" "$2" || {
          printf 'the fixture did not plant %s\n' "$fault"
          return 1
        }
      }
      # Every plant edits the guard file or the doc that records its name, so a fresh copy per fault is the
      # restore. The last one leaves the source laws clean and breaks the sandbox ask instead, which is how
      # the live half proves it is the bus answering and not the row agreeing with itself.
      for fault in no-file no-iface dup-iface no-doc abs-path-ask wrong-verb claim-in-ask \
        claim-before-answer ungated-loader no-component timer-ask timer-poll timer-spawn \
        timer-no-onshot no-expire-call no-timeout-read substring-match bare-equality \
        wrong-bus-target; do
        rm -rf -- "$fake"
        mkdir -p "$fake/docs/tasks"
        cp -r quickshell "$fake/quickshell"
        cp "$NC_DOC" "$fake/$NC_DOC"
        f="$fake/$NC_QML"
        want=""
        case "$fault" in
          no-file)
            rm -f "$f"
            [ ! -f "$f" ] || {
              printf 'the fixture left the guard file in place\n'
              return 1
            }
            want='is missing while T011 is open'
            ;;
          no-iface)
            sed -i '/readonly property string iface:/d' "$f"
            grep -qF 'property string iface:' "$f" && {
              printf 'the fixture left the interface declaration in place\n'
              return 1
            }
            want="declares no 'iface' string literal"
            ;;
          dup-iface)
            sed -i 's#console\.warn("cattinum: " + root.iface +#console.warn("cattinum: " + "org.freedesktop.Notifications" + root.iface +#' "$f"
            nc_landed '"org.freedesktop.Notifications" + root.iface' "$f" || return 1
            want='is written as a literal 2 times'
            ;;
          no-doc)
            rm -f "$fake/$NC_DOC"
            [ ! -f "$fake/$NC_DOC" ] || {
              printf 'the fixture left the task doc in place\n'
              return 1
            }
            want='is missing, so the interface the shell claims is recorded nowhere'
            ;;
          abs-path-ask)
            sed -i 's#"busctl", "--user"#"/usr/bin/busctl", "--user"#' "$f"
            nc_landed '"/usr/bin/busctl"' "$f" || return 1
            want='names a path'
            ;;
          wrong-verb)
            sed -i 's#"org.freedesktop.DBus", "ListNames"#"org.freedesktop.DBus", "GetConnectionUnixUser"#' "$f"
            grep -qF '"ListNames"' "$f" && {
              printf 'the fixture left the ListNames call in place\n'
              return 1
            }
            want='the ask does not carry ListNames'
            ;;
          claim-in-ask)
            sed -i 's#"org.freedesktop.DBus", "ListNames"#"org.freedesktop.DBus", "ListNames", "RequestName"#' "$f"
            nc_landed '"ListNames", "RequestName"' "$f" || return 1
            want='the ask also carries a name-ownership argument'
            ;;
          claim-before-answer)
            # The flag still gets set and the server is still gated on it; only the order moves, which is
            # the shape of a guard that defers nothing because it decides before it reads the answer.
            sed -i '/^        root\.asked = true;$/d' "$f"
            sed -i 's#^        root\.mayClaim = true;$#&\n        root.asked = true;#' "$f"
            grep -qF 'root.asked = true;' "$f" || {
              printf 'the fixture lost the ask-answered flag\n'
              return 1
            }
            [ "$(grep -n 'root.mayClaim = true;' "$f" | head -1 | cut -d: -f1)" -lt \
              "$(grep -n 'root.asked = true;' "$f" | head -1 | cut -d: -f1)" ] || {
              printf 'the fixture did not move the flag behind the claim\n'
              return 1
            }
            want='permits the claim before it records that the ask answered'
            ;;
          ungated-loader)
            sed -i 's#active: root\.mayClaim#active: true#' "$f"
            nc_landed 'active: true' "$f" || return 1
            want='not gated on the flag the ask sets'
            ;;
          no-component)
            sed -i '/^    Component {$/d' "$f"
            grep -qE '^[[:space:]]*Component \{' "$f" && {
              printf 'the fixture left the deferred Component in place\n'
              return 1
            }
            want='constructed outside the deferred Component'
            ;;
          timer-ask)
            sed -i 's#^    Loader {#    Timer { id: nag; interval: 5000; repeat: true; onTriggered: probe.running = true }\n\n    Loader {#' "$f"
            nc_landed 'Timer { id: nag' "$f" || return 1
            want='re-asks on a repeating timer'
            ;;
          timer-poll)
            # The repeat flag is gone and the polling is not: a one-shot that re-runs the ask is still a
            # wake-up, which is the difference this row now has to draw instead of banning the type.
            sed -i 's#^    Loader {#    Timer { id: nag; interval: 5000; repeat: false; onTriggered: probe.running = true }\n\n    Loader {#' "$f"
            nc_landed 'repeat: false; onTriggered: probe.running = true' "$f" || return 1
            want='starts a process or re-runs the bus ask'
            ;;
          timer-spawn)
            # Written without a command list on purpose: the argv this row extracts is the first one in the
            # file, so a planted `command: [...]` would be reported as a broken ask rather than as a Timer
            # that starts a subprocess, and the plant would name the wrong guard.
            sed -i 's#^    Loader {#    Timer { id: nag; interval: 5000; repeat: false; onTriggered: nagProc.running = true; property Process nagProc: Process { } }\n\n    Loader {#' "$f"
            nc_landed 'property Process nagProc: Process { }' "$f" || return 1
            want='starts a process or re-runs the bus ask'
            ;;
          timer-no-onshot)
            # The deadline form with the one thing missing: nothing says the timer stops after it fires.
            sed -i 's#^    Loader {#    Timer {\n        id: nag\n        interval: 5000\n        onTriggered: console.log("tick")\n    }\n\n    Loader {#' "$f"
            nc_landed 'onTriggered: console.log("tick")' "$f" || return 1
            want='does not say repeat: false'
            ;;
          no-expire-call)
            # dismiss() closes the card too, but tells the client the user answered it, so the expiry a
            # client asked for is not the expiry that happened.
            sed -i 's#card\.modelData\.expire()#card.modelData.dismiss()#' "$f"
            grep -qF 'card.modelData.expire()' "$f" && {
              printf 'the fixture left the expire() call in place\n'
              return 1
            }
            want='never calls expire()'
            ;;
          no-timeout-read)
            sed -i 's/expireTimeout/timeoutMs/g' "$f"
            grep -qF 'expireTimeout' "$f" && {
              printf 'the fixture left expireTimeout in place\n'
              return 1
            }
            want='never reads expireTimeout'
            ;;
          substring-match)
            sed -i 's#word === token#reply.indexOf(name) !== -1#' "$f"
            nc_landed 'reply.indexOf(name)' "$f" || return 1
            want='matches the reply by substring'
            ;;
          bare-equality)
            # The other way a matcher can be wrong: comparing the raw name against a token the bus prints
            # with quote characters around it never matches, so the guard would claim over an owner.
            sed -i $'s#const token = \'\\"\' + name + \'\\"\';#const token = name;#' "$f"
            nc_landed 'const token = name;' "$f" || return 1
            want='wrapped in the quote characters busctl prints'
            ;;
          wrong-bus-target)
            sed -i 's#"org.freedesktop.DBus", "ListNames"#"org.freedesktop.DBus.Unknown", "ListNames"#' "$f"
            nc_landed '"org.freedesktop.DBus.Unknown"' "$f" || return 1
            want='the private bus gave no answer'
            ;;
        esac
        out="$(check_notification_claim_impl "$fake" 2>&1)"
        rc=$?
        if [ "$rc" -eq 0 ]; then
          missed="$missed $fault"
        elif ! printf '%s\n' "$out" | grep -qF "$want"; then
          printf '%s -> the guard named %s never fired, only: %s\n' "$fault" "$want" "$(printf '%s' "$out" | head -2 | tr '\n' ';' | sed 's/;$//')"
          missed="$missed $fault"
        else
          printf '%s -> %s\n' "$fault" "$(printf '%s' "$out" | head -1)"
        fi
      done
      if [ -n "$missed" ]; then
        printf 'the row stayed green with%s planted\n' "$missed"
        return 0
      fi
      return 1
      ;;
    "IPC client")
      local fake="$OUT/break/ipc-root" missed="" fault rc out
      for fault in rename-request protocol-pin invented-field socket-literal doc-drift late-release reserved-frame; do
        # A fresh copy per fault: every plant edits one of the three artifacts the row reads. The live
        # round trip always runs the shipped binary, so it keeps measuring a daemon the plants never touch.
        rm -rf -- "$fake"
        mkdir -p "$fake/docs" "$fake/core"
        cp -r quickshell "$fake/quickshell"
        cp "$IPC_DOC" "$fake/$IPC_DOC"
        cp -r core/src "$fake/core/src"
        case "$fault" in
          rename-request)
            sed -i 's#"type": "snapshot" });#"type": "snapshots" });#' "$fake/$IPC_QML"
            grep -qF '"snapshots"' "$fake/$IPC_QML" || {
              printf 'the fixture did not rename the request the client sends\n'
              return 1
            }
            ;;
          protocol-pin)
            sed -i 's#expectedProtocol: 1#expectedProtocol: 2#' "$fake/$IPC_QML"
            grep -qF 'expectedProtocol: 2' "$fake/$IPC_QML" || {
              printf 'the fixture did not move the protocol pin\n'
              return 1
            }
            ;;
          invented-field)
            sed -i 's#root.snapshot = frame.reply.snapshot;#root.snapshot = frame.reply.snapshot; root.snapCpu = frame.reply.snapshot.cpu_percent;#' "$fake/$IPC_QML"
            grep -qF 'snapshot.cpu_percent' "$fake/$IPC_QML" || {
              printf 'the fixture did not add a field the contract never declares\n'
              return 1
            }
            ;;
          socket-literal)
            sed -i 's#"/cattinum/core.sock"#"/cattinum/bar.sock"#' "$fake/$IPC_QML"
            grep -qF '"/cattinum/bar.sock"' "$fake/$IPC_QML" || {
              printf 'the fixture did not re-derive the socket path (§273)\n'
              return 1
            }
            ;;
          doc-drift)
            # The document is a measured input, not a citation: a table row removed here has to be missed
            # by the comparison, which is what proves the other five plants are reading a real source.
            sed -i '/^| `{"type":"snapshot"/d' "$fake/$IPC_DOC"
            grep -qF '"type":"snapshot"' "$fake/$IPC_DOC" && {
              printf 'the fixture did not remove the request from the table\n'
              return 1
            }
            ;;
          late-release)
            # The release moves inside the hello branch: an error answer then leaves its id pending, and
            # the row has to notice the order rather than only the presence of the guard.
            sed -i 's#        delete root.waiting\[frame.id\];##; s#        if (frame.reply.hello) {#        if (frame.reply.hello) {\n            delete root.waiting[frame.id];#' "$fake/$IPC_QML"
            local rel ans
            rel="$(grep -n -m1 'delete root\.waiting' "$fake/$IPC_QML" | cut -d: -f1)"
            ans="$(grep -n -m1 'frame\.reply\.hello' "$fake/$IPC_QML" | cut -d: -f1)"
            { [ -n "$rel" ] && [ -n "$ans" ] && [ "$rel" -gt "$ans" ]; } || {
              printf 'the fixture did not move the id release behind the dispatch\n'
              return 1
            }
            ;;
          reserved-frame)
            sed -i 's#return root.send({ "type": "snapshot" });#root.send({ "type": "subscribe" }); return root.send({ "type": "snapshot" });#' "$fake/quickshell/services/CoreClient.qml"
            grep -qF '"type": "subscribe"' "$fake/quickshell/services/CoreClient.qml" || {
              printf 'the fixture did not emit a Reserved frame\n'
              return 1
            }
            ;;
        esac
        out="$(check_ipc_client_impl "$fake" 2>&1)"
        rc=$?
        if [ "$rc" -eq 0 ]; then
          missed="$missed $fault"
        else
          # Two lines, not one: a plant here usually trips more than one comparison, and the row needs to
          # show which guard it means (the Reserved plant also trips the name-set check).
          printf '%s -> %s\n' "$fault" "$(printf '%s' "$out" | head -2 | tr '\n' ';' | sed 's/;$//')"
        fi
      done
      if [ -n "$missed" ]; then
        printf 'the row stayed green with%s planted\n' "$missed"
        return 0
      fi
      return 1
      ;;
    "QML parameters")
      local fake="$OUT/break/qml-param-root"
      rm -rf -- "$fake"
      mkdir -p "$fake"
      cp -r quickshell "$fake/quickshell"
      sed -i 's#        onTriggered: Ui.hideOsd()#        onTriggered: console.log(data.length)#' "$fake/quickshell/osd/Osd.qml"
      grep -qF 'console.log(data.length)' "$fake/quickshell/osd/Osd.qml" || {
        printf 'the fixture did not plant a handler reading the implicit parameter\n'
        return 1
      }
      check_qml_parameters_impl "$fake"
      ;;
    "view clauses")
      local fake="$OUT/break/qml-clause-root"
      rm -rf -- "$fake"
      mkdir -p "$fake"
      cp -r quickshell "$fake/quickshell"
      sed -i 's#^    Repeater {$#    Column {#' "$fake/quickshell/bar/Bar.qml"
      grep -qF '    Column {' "$fake/quickshell/bar/Bar.qml" || {
        printf 'the fixture did not move the clauses off a view\n'
        return 1
      }
      check_view_clauses_impl "$fake"
      ;;
    "positioner size")
      local fake="$OUT/break/qml-positioner-root"
      rm -rf -- "$fake"
      mkdir -p "$fake"
      cp -r quickshell "$fake/quickshell"
      # The literal line the live session died on, restored into the tree the row reads.
      sed -i 's#^    padding: 6$#    padding: 6\n    implicitHeight: 28 + padding * 2#' "$fake/quickshell/bar/Bar.qml"
      grep -qF 'implicitHeight: 28 + padding * 2' "$fake/quickshell/bar/Bar.qml" || {
        printf 'the fixture did not plant a size assignment on the Positioner\n'
        return 1
      }
      out="$(check_positioner_size_impl "$fake" 2>&1)"
      rc=$?
      [ "$rc" -ne 0 ] || { printf 'the row stayed green with the read-only assignment planted\n'; return 0; }
      printf '%s\n' "$out" | grep -qF 'whose implicit size is read-only' || {
        printf 'the guard named positioner-size never fired, only: %s\n' "$(printf '%s' "$out" | head -2 | tr '\n' ';' | sed 's/;$//')"
        return 0
      }
      printf 'positioner-size guard -> %s\n' "$(printf '%s' "$out" | head -1)"
      return 1
      ;;
    "singleton names")
      if ! qml_probe_bin >/dev/null 2>&1; then
        printf 'no Qt6 qmltestrunner on this host: the planted fault cannot be measured\n'
        return 1
      fi
      local fake="$OUT/break/qml-name-root" rc out
      rm -rf -- "$fake"
      mkdir -p "$fake/quickshell/theme" || {
        printf 'cannot write the singleton-name break sandbox\n'
        return 1
      }
      # The name the shell shipped before the live session showed QtQuick owns it. Only a qmldir is
      # copied, because that is the whole input the row reads.
      printf 'module cattinum.theme\n\nsingleton Palette 0.0 Palette.qml\nTheme 0.0 Theme.qml\n' > "$fake/quickshell/theme/qmldir"
      grep -qF 'singleton Palette 0.0 Palette.qml' "$fake/quickshell/theme/qmldir" || {
        printf 'the fixture did not declare a singleton under a name QtQuick owns\n'
        return 1
      }
      out="$(check_singleton_names_impl "$fake" 2>&1)"
      rc=$?
      [ "$rc" -ne 0 ] || { printf 'the row stayed green with the shadowed name planted\n'; return 0; }
      printf '%s\n' "$out" | grep -qF 'Palette is exported by QtQuick' || {
        printf 'the guard named shadowed-singleton never fired, only: %s\n' "$(printf '%s' "$out" | head -2 | tr '\n' ';' | sed 's/;$//')"
        return 0
      }
      printf 'shadowed-singleton guard -> %s\n' "$(printf '%s' "$out" | head -1)"
      return 1
      ;;
    "window geometry")
      local fake="$OUT/break/qml-window-root" missed="" fault rc out want
      for fault in list-anchors no-implicit-size deprecated-size layershell-on-floating; do
        want=""
        # A fresh copy per fault: these plants edit the shipped windows and the row reads the tree it is
        # given, so the copy is the restore.
        rm -rf -- "$fake"
        mkdir -p "$fake"
        cp -r quickshell "$fake/quickshell"
        case "$fault" in
          list-anchors)
            # The exact line the shipped tree carried, restored: it parses, it lints, and it anchors
            # nothing, which is the whole reason the row exists.
            sed -i 's#^        anchors.top: true$#        anchors: ["top", "left", "right"]#' "$fake/quickshell/shell.qml"
            grep -qF 'anchors: ["top", "left", "right"]' "$fake/quickshell/shell.qml" || {
              printf 'the fixture did not plant the list anchors form\n'
              return 1
            }
            want='anchors written as a list'
            ;;
          no-implicit-size)
            # One clause removed, the file left valid: the window then keeps the toolkit default size and
            # clips its own content, which no type check reports.
            sed -i '/^        implicitHeight: bar.implicitHeight$/d' "$fake/quickshell/shell.qml"
            grep -qF 'implicitHeight: bar.implicitHeight' "$fake/quickshell/shell.qml" && {
              printf 'the fixture did not remove the window height clause\n'
              return 1
            }
            want='declares no implicitHeight'
            ;;
          deprecated-size)
            # The form QuickShell 0.3.2 prints "Setting height is deprecated" for, planted at the window's
            # own level so the row has to distinguish it from a card that legitimately sets its height.
            sed -i 's#^        exclusiveZone: bar.implicitHeight$#        height: 40\n        exclusiveZone: bar.implicitHeight#' "$fake/quickshell/shell.qml"
            grep -qF '        height: 40' "$fake/quickshell/shell.qml" || {
              printf 'the fixture did not plant a direct window size\n'
              return 1
            }
            want='sets height directly'
            ;;
          layershell-on-floating)
            # The clause that shipped on the OSD window: it parses, qmllint accepts it, and at runtime it
            # aborts the config cascade so every object declared after it silently stops existing. Planted
            # on the FloatingWindow only, because the same clause on the bar's PanelWindow is legal.
            sed -i 's#^        implicitHeight: 96$#        implicitHeight: 96\n        WlrLayershell.namespace: "probe"#' "$fake/quickshell/shell.qml"
            grep -qF 'WlrLayershell.namespace: "probe"' "$fake/quickshell/shell.qml" || {
              printf 'the fixture did not plant a WlrLayershell clause on the FloatingWindow\n'
              return 1
            }
            want='carries a WlrLayershell attachment'
            ;;
        esac
        out="$(check_window_geometry_impl "$fake" 2>&1)"
        rc=$?
        if [ "$rc" -eq 0 ]; then
          missed="$missed $fault"
        elif [ -n "$want" ] && ! printf '%s\n' "$out" | grep -qF "$want"; then
          printf '%s -> the guard named %s never fired, only: %s\n' "$fault" "$want" "$(printf '%s' "$out" | head -2 | tr '\n' ';' | sed 's/;$//')"
          missed="$missed $fault"
        else
          printf '%s -> %s\n' "$fault" "$(printf '%s' "$out" | head -1)"
        fi
      done
      if [ -n "$missed" ]; then
        printf 'the row stayed green with%s planted\n' "$missed"
        return 0
      fi
      return 1
      ;;
    "render byte-stable")
      local a="$OUT/break/render-a" b="$OUT/break/render-b"
      rm -rf -- "$a" "$b"
      theme_seed_sandbox "$a"
      theme_seed_sandbox "$b"
      sed -i 's/^crust = "#11111b"/crust = "#11111c"/' "$b/theme/catppuccin-mocha.toml"
      grep -q '11111c' "$b/theme/catppuccin-mocha.toml" || { echo "break fixture did not mutate the theme source"; exit 1; }
      check_render_byte_stable_impl "$a" "$b"
      ;;
    generated-in-sync)
      local sb="$OUT/break/sync-sandbox"
      rm -rf -- "$sb"
      mkdir -p "$sb"
      cp -r theme hypr quickshell "$sb/"
      printf -- '-- hand edit\n' >> "$sb/hypr/config/appearance.lua"
      check_generated_in_sync_impl "$sb"
      ;;
    "theme check")
      THEME_CHECK_BLIND=1 check_theme_check_impl
      ;;
    hyprland-verify-config)
      if ! command -v hyprland >/dev/null 2>&1; then
        printf 'hyprland binary absent: the planted fault cannot be measured\n'
        return 1
      fi
      local sb="$OUT/break/hypr-tree"
      rm -rf -- "$sb"
      mkdir -p "$sb"
      cp -r hypr "$sb/hypr"
      sed -i 's/^        border_size = 2,$/        border_size = 2,\n        total_nonsense_key = 1,/' "$sb/hypr/config/appearance.lua"
      grep -q total_nonsense_key "$sb/hypr/config/appearance.lua" || { echo "break fixture did not plant the unknown key"; exit 1; }
      check_hyprland_verify_impl "$sb/hypr/hyprland.lua"
      ;;
    "terminal trio")
      local sb="$OUT/break/trio-tree" missing=() b
      for b in ghostty starship fastfetch; do
        command -v "$b" >/dev/null 2>&1 || missing+=("$b")
      done
      if [ ${#missing[@]} -gt 0 ]; then
        printf '%s absent: the planted faults cannot be measured\n' "${missing[*]}"
        return 1
      fi
      rm -rf -- "$sb"
      mkdir -p "$sb"
      cp -r terminal "$sb/terminal"
      # One fault per tool, each in the shape that tool reports without failing its exit code:
      # ghostty prints a line and exits 0, starship warns on stderr and exits 0, fastfetch drops
      # the module and exits 0. A fixture that only watched exit codes would stay green on all three.
      printf 'total_nonsense_key = 1\n' >> "$sb/terminal/ghostty/config"
      sed -i 's/^\[palettes\.cattinum\]/[palettes.other]/' "$sb/terminal/starship.toml"
      sed -i 's/"type": "disk"/"type": "disk_nonexistent"/' "$sb/terminal/fastfetch/cattinum.jsonc"
      grep -q total_nonsense_key "$sb/terminal/ghostty/config" \
        && grep -q 'palettes.other' "$sb/terminal/starship.toml" \
        && grep -q disk_nonexistent "$sb/terminal/fastfetch/cattinum.jsonc" \
        || { echo "break fixture did not plant all three faults"; exit 1; }
      check_terminal_trio_impl "$sb"
      ;;
    fonts-vietnamese)
      if ! command -v fc-list >/dev/null 2>&1; then
        printf 'fc-list absent: the planted fault cannot be measured\n'
        return 1
      fi
      local sb="$OUT/break/font-tree" all vi fam
      rm -rf -- "$sb"
      mkdir -p "$sb/theme"
      # The fault has to be a family the host really owns but cannot spell tiếng Việt with, so the
      # candidate is read out of fontconfig rather than named here.
      all="$OUT/break/families-all.txt"
      vi="$OUT/break/families-vi.txt"
      fc-list --format='%{family}\n' | tr ',' '\n' | sed 's/^ *//; s/ *$//' | sort -u > "$all"
      fc-list ":lang=vi" --format='%{family}\n' | tr ',' '\n' | sed 's/^ *//; s/ *$//' | sort -u > "$vi"
      fam="$(comm -23 "$all" "$vi" | grep -v '^$' | head -1)"
      [ -n "$fam" ] || { echo "no installed font family on this host lacks Vietnamese coverage"; exit 1; }
      awk -v fam="$fam" '/^ui = / {printf "ui = \"%s\"\n", fam; next} {print}' \
        theme/catppuccin-mocha.toml > "$sb/theme/catppuccin-mocha.toml"
      grep -q "ui = \"$fam\"" "$sb/theme/catppuccin-mocha.toml" || { echo "break fixture did not plant the uncovered family"; exit 1; }
      printf 'planted family without Vietnamese coverage: %s\n' "$fam"
      check_fonts_vietnamese_impl "$sb"
      ;;
    "bootstrap")
      local fake="$OUT/break/bootstrap-root" missed="" fault rc out want bs rb landed
      landed() {
        grep -qF "$1" "$2" || {
          printf 'the fixture did not plant %s\n' "$fault"
          return 1
        }
      }
      # One fresh copy per fault: every plant edits one of the two install scripts, and the row stages from
      # the tree it is handed, so the copy is the restore. Each want names the guard a plant is meant to
      # trip, which is the difference between a row that reddens and a row that notices.
      for fault in sudo-call git-call recursive-remove checkout-undo plan-drift-source plan-drift-dest \
        plan-extra-dest dry-run-writes status-writes artifact-guard conflict-label conflict-accepted \
        auto-backup manifest-unstable stale-provenance adopted-removed retargeted-removed script-missing; do
        rm -rf -- "$fake"
        mkdir -p "$fake/scripts" "$fake/docs" "$fake/hypr/config"
        cp "$ROOT/scripts/bootstrap.sh" "$ROOT/scripts/rollback.sh" "$fake/scripts/"
        cp "$ROOT/docs/architecture.md" "$fake/docs/architecture.md"
        cp -R "$ROOT/hypr/." "$fake/hypr/"
        bs="$fake/scripts/bootstrap.sh"
        rb="$fake/scripts/rollback.sh"
        case "$fault" in
          sudo-call)
            sed -i 's#^    ln -s -- "\$src" "\$dest" || die#    sudo ln -s -- "$src" "$dest" || die#' "$bs"
            landed 'sudo ln -s -- "$src"' "$bs" || return 1
            want='reaches for sudo'
            ;;
          git-call)
            sed -i 's#^MODE=plan$#git rev-parse HEAD >/dev/null 2>/dev/null || true\nMODE=plan#' "$bs"
            landed 'git rev-parse HEAD' "$bs" || return 1
            want='shells out to git'
            ;;
          recursive-remove)
            sed -i 's#^  rm -- "\$dest" || die#  rm -r -- "$dest" || die#' "$rb"
            landed 'rm -r -- "$dest"' "$rb" || return 1
            want='removes a whole tree'
            ;;
          checkout-undo)
            sed -i 's#^  rm -- "\$dest" || die "cannot remove \$dest"$#  git checkout -- "$dest" || rm -f -- "$dest"#' "$rb"
            landed 'git checkout -- "$dest"' "$rb" || return 1
            want='undoes with checkout'
            ;;
          plan-drift-source)
            sed -i 's#^PLAN=("hypr#PLAN=("hyprland#' "$bs"
            landed 'PLAN=("hyprland' "$bs" || return 1
            want='no CREATE row for that source'
            ;;
          plan-drift-dest)
            sed -i 's#\$CONFIG_HOME/hypr")#$CONFIG_HOME/hyprland")#' "$bs"
            landed '$CONFIG_HOME/hyprland")' "$bs" || return 1
            want='the plan links'
            ;;
          plan-extra-dest)
            sed -i 's#^PLAN=(.*)$#&\nPLAN+=("scripts${TAB}$REPO/scripts${TAB}$CONFIG_HOME/cattinum-scripts")#' "$bs"
            landed 'CONFIG_HOME/cattinum-scripts' "$bs" || return 1
            want='but the install table settles'
            ;;
          dry-run-writes)
            sed -i 's#^  binary_ready ||$#  ln -s -- "$REPO/hypr" "$CONFIG_HOME/hypr" 2>/dev/null\n  binary_ready ||#' "$bs"
            landed 'ln -s -- "$REPO/hypr" "$CONFIG_HOME/hypr"' "$bs" || return 1
            want='the dry run changed the fabricated'
            ;;
          status-writes)
            sed -i "s#^  printf 'bootstrap: status.*#  ln -s -- \"\$REPO/hypr\" \"\$CONFIG_HOME/status-probe\" 2>/dev/null#" "$bs"
            landed 'CONFIG_HOME/status-probe' "$bs" || return 1
            want='the status call changed'
            ;;
          artifact-guard)
            sed -i 's#^  \[ -x "\$BIN" \]$#  true#' "$bs"
            grep -qF '  true' "$bs" || {
              printf 'the fixture did not remove the artifact guard\n'
              return 1
            }
            want='§7 reserves exit 3'
            ;;
          conflict-label)
            sed -i 's#      reason="a real file or directory already sits there"#      reason=""#' "$bs"
            grep -qF 'a real file or directory already sits there' "$bs" && {
              printf 'the fixture left the conflict reason in place\n'
              return 1
            }
            want='not labelled CONFLICT'
            ;;
          conflict-accepted)
            sed -i 's#    die "refusing the batch#    note "refusing the batch#' "$bs"
            grep -qF 'die "refusing the batch' "$bs" && {
              printf 'the fixture left the batch refusal fatal\n'
              return 1
            }
            want='so the batch is not refused'
            ;;
          auto-backup)
            sed -i 's#    die "refusing the batch#    cp -a -- "$CONFIG_HOME/hypr" "$CONFIG_HOME/hypr.bak"\n    die "refusing the batch#' "$bs"
            landed 'cp -a -- "$CONFIG_HOME/hypr"' "$bs" || return 1
            want='copied the colliding destination aside'
            ;;
          manifest-unstable)
            sed -i 's#^    mv -f -- "\$tmp" "\$MANIFEST" || {$#    printf "%s\\n" "$(date +%s%N)" >>"$tmp"\n    mv -f -- "$tmp" "$MANIFEST" || {#' "$bs"
            landed 'date +%s%N' "$bs" || return 1
            want='not byte-stable'
            ;;
          stale-provenance)
            sed -i 's#    if \[ "\${STATES\[\$i\]}" = "CREATE" \]; then#    if false; then#' "$bs"
            grep -qF '= "CREATE" ]; then' "$bs" && {
              printf 'the fixture left the provenance rule in place\n'
              return 1
            }
            want='so the undo cannot claim it'
            ;;
          adopted-removed)
            sed -i 's#^  if \[ "\$state" != linked \]; then#  if false; then#' "$rb"
            grep -qF '"$state" != linked' "$rb" && {
              printf 'the fixture left the adopted guard in place\n'
              return 1
            }
            want='adopted pair this repo never created'
            ;;
          retargeted-removed)
            sed -i 's#^  if \[ -z "\$wanted" \].*#  if false; then#' "$rb"
            grep -qF 'resolved" != "$wanted' "$rb" && {
              printf 'the fixture left the retarget guard in place\n'
              return 1
            }
            want='leaving a link it could not undo'
            ;;
          script-missing)
            rm -- "$fake/scripts/rollback.sh"
            want='scripts/rollback.sh is missing'
            ;;
        esac
        out="$(check_bootstrap_impl "$fake" 2>&1)"
        rc=$?
        if [ "$rc" -eq 0 ]; then
          missed="$missed $fault"
        elif ! printf '%s\n' "$out" | grep -qF "$want"; then
          printf '%s -> the guard named %s never fired, only: %s\n' "$fault" "$want" "$(printf '%s' "$out" | head -2 | tr '\n' ';' | sed 's/;$//')"
          missed="$missed $fault"
        else
          printf '%s -> %s\n' "$fault" "$(printf '%s' "$out" | head -1)"
        fi
      done
      if [ -n "$missed" ]; then
        printf 'the row stayed green with%s planted\n' "$missed"
        return 0
      fi
      return 1
      ;;

    *)
      echo "no break fixture for: $name"
      return 1
      ;;
  esac
}

# ---- runner ----

PASS_COUNT=0
SKIP_COUNT=0
FAIL_COUNT=0

emit() {
  local state="$1" group="$2" name="$3" detail="${4:-}"
  detail="${detail//$'\n'/ ; }"
  if [ -n "$detail" ]; then
    printf '%s | %s | %s | %s\n' "$state" "$group" "$name" "$detail"
  else
    printf '%s | %s | %s\n' "$state" "$group" "$name"
  fi
}

run_gate() {
  local i group name owner fn st out rc
  for i in "${!SPEC_NAME[@]}"; do
    group="${SPEC_GROUP[$i]}"
    name="${SPEC_NAME[$i]}"
    owner="${SPEC_OWNER[$i]}"
    fn="${SPEC_FN[$i]}"
    if [ -n "$BREAK_TARGET" ] && [ "$BREAK_TARGET" = "$name" ]; then
      out="$(break_eval "$name" 2>&1)"
      rc=$?
    else
      st="$(row_status "$owner")"
      if [ -z "$st" ]; then
        emit "FAIL" "$group" "$name" "gate step has no owning row $owner in docs/TASKS.md"
        FAIL_COUNT=$((FAIL_COUNT + 1))
        continue
      fi
      case "$st" in
        TODO|DROPPED)
          emit "SKIP ($owner chưa DONE)" "$group" "$name"
          SKIP_COUNT=$((SKIP_COUNT + 1))
          continue
          ;;
      esac
      out="$("$fn" 2>&1)"
      rc=$?
    fi
    case "$rc" in
      0)
        emit "PASS" "$group" "$name" "$out"
        PASS_COUNT=$((PASS_COUNT + 1))
        ;;
      2)
        emit "SKIP ($out)" "$group" "$name"
        SKIP_COUNT=$((SKIP_COUNT + 1))
        ;;
      *)
        emit "FAIL" "$group" "$name" "$out"
        FAIL_COUNT=$((FAIL_COUNT + 1))
        ;;
    esac
  done
}

if [ -n "$BREAK_TARGET" ]; then
  found=0
  for n in "${SPEC_NAME[@]}"; do
    [ "$n" = "$BREAK_TARGET" ] && found=1
  done
  if [ "$found" -ne 1 ]; then
    echo "unknown check for --break: $BREAK_TARGET" >&2
    exit 1
  fi
  if ! break_supported "$BREAK_TARGET"; then
    echo "--break is not supported for: $BREAK_TARGET" >&2
    exit 1
  fi
fi

if [ "$LIVE" -eq 1 ]; then
  echo "NOTE: --live adds no on-session probes yet (they arrive with later rows)"
fi

run_gate

if [ "$FAIL_COUNT" -gt 0 ]; then
  printf 'GATE: FAIL (%d check(s) failed, %d pass, %d skip)\n' "$FAIL_COUNT" "$PASS_COUNT" "$SKIP_COUNT"
  exit 1
fi
printf 'GATE: PASS (%d pass, %d skip)\n' "$PASS_COUNT" "$SKIP_COUNT"
exit 0
