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

REQUIRED_BINS=(bash git mktemp chmod grep sed awk find sort wc printf)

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

add_spec "Rust · theme · host tools" "cargo-fmt" "T003" check_unimplemented
add_spec "Rust · theme · host tools" "cargo-clippy" "T003" check_unimplemented
add_spec "Rust · theme · host tools" "cargo-test" "T003" check_unimplemented
add_spec "Rust · theme · host tools" "render byte-stable" "T003" check_unimplemented
add_spec "Rust · theme · host tools" "generated-in-sync" "T003" check_unimplemented
add_spec "Rust · theme · host tools" "theme check" "T003" check_unimplemented
add_spec "Rust · theme · host tools" "hyprland-verify-config" "T003" check_unimplemented
add_spec "Rust · theme · host tools" "terminal trio" "T004" check_unimplemented
add_spec "Rust · theme · host tools" "fonts-vietnamese" "T004" check_unimplemented

add_spec "Core IPC + lifecycle" "daemon lifecycle" "T006" check_unimplemented
add_spec "Core IPC + lifecycle" "IPC client" "T009" check_unimplemented
add_spec "Core IPC + lifecycle" "telemetry" "T016" check_unimplemented

add_spec "OSD sources" "OSD sources" "T008" check_unimplemented
add_spec "OSD sources" "launcher handoff" "T007" check_unimplemented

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
