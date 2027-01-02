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
# points somewhere else. Other coreutils the gate calls (`cp cut env head mkdir rm tail tr`) stay
# undeclared — this list names what absence is reported for, it is not a command inventory.
REQUIRED_BINS=(bash git cargo mktemp chmod grep sed awk find sort wc printf stat sleep timeout cat mv rmdir)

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

check_unimplemented() {
  printf 'step is registered for its owning row but has no check body yet\n'
  return 1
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
add_spec "Core IPC + lifecycle" "IPC client" "T009" check_unimplemented
add_spec "Core IPC + lifecycle" "telemetry" "T016" check_unimplemented

add_spec "OSD sources" "OSD sources" "T008" check_unimplemented
add_spec "OSD sources" "launcher handoff" "T007" check_launcher_handoff

add_spec "QML parameters + view clauses" "QML parameters" "T008" check_unimplemented
add_spec "QML parameters + view clauses" "view clauses" "T008" check_unimplemented

add_spec "Screenshot + pidfile" "screenshot" "T017" check_unimplemented

add_spec "Autostart parity" "autostart" "T018" check_unimplemented
add_spec "Autostart parity" "notification claim" "T011" check_unimplemented

add_spec "Bootstrap + session entry" "bootstrap" "T012" check_unimplemented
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
    "daemon lifecycle"|"launcher handoff") return 0 ;;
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
