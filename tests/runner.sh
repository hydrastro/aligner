#!/usr/bin/env bash
# Run after `make test-binaries aligner-c`; `make test` does this automatically.
# Optional argument selects one of the seven stages below.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
BUILD="${BUILDDIR:-build}"
[[ "$BUILD" = /* ]] || BUILD="$ROOT/$BUILD"
CFMT="$BUILD/aligner"
LOSSLESS="$BUILD/lossless_test"
PARSER_TEST="$BUILD/parser_test"
stage="${1:-all}"

if [ ! -x "$CFMT" ]; then
    echo "build $CFMT first (run make)" >&2
    exit 2
fi
TMP_RUN="$(mktemp -d "$BUILD/test-run.XXXXXX")"
trap 'rm -rf "$TMP_RUN"' EXIT

# Use the same compiler, dependency and instrumentation flags as the Makefile.
# These are flag lists, split into arrays without evaluating shell code.
read -r -a compiler <<< "${CC:-cc}"
read -r -a cflags <<< "${CFLAGS:--std=c99 -Wall -Wextra -Wpedantic -O2 -g}"
read -r -a cppflags <<< "${CPPFLAGS:-}"
read -r -a ldflags <<< "${LDFLAGS:-}"
read -r -a ldlibs <<< "${LDLIBS:-}"
read -r -a dsa_cflags <<< "${DSA_CFLAGS:-}"
read -r -a dsa_libs <<< "${DSA_LIBS:--ldsa -lm}"

PASS=0
FAIL=0
note_pass() { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
note_fail() { FAIL=$((FAIL+1)); printf '  FAIL %s — %s\n' "$1" "$2"; }

run_lexer_tests() {
    echo 'stage: lexer'
    for f in "$ROOT"/tests/corpus/*.c "$ROOT"/src/*.c; do
        if "$LOSSLESS" "$f" > "$TMP_RUN/lexer.log" 2>&1; then
            note_pass "lossless: ${f#$ROOT/}"
        else
            note_fail "lossless: ${f#$ROOT/}" "$(cat "$TMP_RUN/lexer.log")"
        fi
    done
}

run_parser_tests() {
    echo 'stage: parser'
    for f in "$ROOT"/tests/corpus/*.c "$ROOT"/src/*.c; do
        if "$PARSER_TEST" "$f" > "$TMP_RUN/parser.log" 2>&1; then
            note_pass "parse: ${f#$ROOT/}"
        else
            note_fail "parse: ${f#$ROOT/}" "$(cat "$TMP_RUN/parser.log")"
        fi
    done
}

run_integration_tests() {
    echo 'stage: integration'
    local f base orig_rc fmt_rc
    for f in "$ROOT"/tests/corpus/*.c; do
        base="$TMP_RUN/$(basename "$f" .c)"
        if ! "${compiler[@]}" -std=c11 -w -o "$base.orig" "$f" 2>"$base.orig.log"; then
            note_fail "integration: ${f#$ROOT/}" "original failed to compile: $(head -3 "$base.orig.log")"
            continue
        fi
        orig_rc=0
        "$base.orig" > "$base.orig.out" 2>"$base.orig.err" || orig_rc=$?
        if ! "$CFMT" "$f" > "$base.fmt.c" 2>"$base.fmt.err"; then
            note_fail "integration: ${f#$ROOT/}" "aligner failed: $(cat "$base.fmt.err")"
            continue
        fi
        if ! "${compiler[@]}" -std=c11 -w -o "$base.fmt" "$base.fmt.c" 2>"$base.fmt.log"; then
            note_fail "integration: ${f#$ROOT/}" "formatted source failed to compile: $(head -3 "$base.fmt.log")"
            continue
        fi
        fmt_rc=0
        "$base.fmt" > "$base.fmt.out" 2>"$base.fmt.run.err" || fmt_rc=$?
        if [ "$orig_rc" = "$fmt_rc" ] && cmp -s "$base.orig.out" "$base.fmt.out"; then
            note_pass "integration: ${f#$ROOT/} (stdout and exit status match)"
        else
            note_fail "integration: ${f#$ROOT/}" "stdout or exit status differs ($orig_rc vs $fmt_rc)"
        fi
    done
}

run_idempotence_tests() {
    echo 'stage: idempotence'
    local f
    for f in "$ROOT"/tests/corpus/*.c; do
        if "$CFMT" "$f" > "$TMP_RUN/first.c" &&
           "$CFMT" "$TMP_RUN/first.c" > "$TMP_RUN/second.c" &&
           cmp -s "$TMP_RUN/first.c" "$TMP_RUN/second.c"; then
            note_pass "idempotent: ${f#$ROOT/}"
        else
            note_fail "idempotent: ${f#$ROOT/}" 'formatting failed or output changed'
        fi
    done
}

compare_corpus() {
    local label="$1" binary="$2" f matches=0
    for f in "$ROOT"/tests/corpus/*.c; do
        if ! "$CFMT" "$f" > "$TMP_RUN/reference.c" ||
           ! "$binary" "$f" > "$TMP_RUN/candidate.c" ||
           ! cmp -s "$TMP_RUN/reference.c" "$TMP_RUN/candidate.c"; then
            note_fail "$label: equivalence" "failed or mismatched output for ${f#$ROOT/}"
            return
        fi
        matches=$((matches+1))
    done
    note_pass "$label: equivalence ($matches corpus files byte-identical)"
}

run_self_format_tests() {
    echo 'stage: self-format'
    local f
    mkdir -p "$TMP_RUN/src"
    cp "$ROOT"/src/*.h "$TMP_RUN/src/"
    for f in "$ROOT"/src/*.c; do
        if ! "$CFMT" "$f" > "$TMP_RUN/src/$(basename "$f")"; then
            note_fail 'self-format' "failed to format ${f#$ROOT/}"
            return
        fi
    done
    if ! "${compiler[@]}" "${cppflags[@]}" "${dsa_cflags[@]}" -I"$TMP_RUN/src" \
        "${cflags[@]}" "${ldflags[@]}" -o "$TMP_RUN/self-format" "$TMP_RUN"/src/*.c \
        "${ldlibs[@]}" "${dsa_libs[@]}" > "$TMP_RUN/self-format.log" 2>&1; then
        note_fail 'self-format: build' "$(head -5 "$TMP_RUN/self-format.log")"
        return
    fi
    note_pass 'self-format: build'
    compare_corpus self-format "$TMP_RUN/self-format"
}

run_amalgam_tests() {
    echo 'stage: amalgam'
    if [ ! -x "$BUILD/aligner-amalgam" ]; then
        note_fail 'amalgam: build' "run make aligner-c first"
        return
    fi
    note_pass 'amalgam: build (libc only)'
    compare_corpus amalgam "$BUILD/aligner-amalgam"
}

run_self_hosted_tests() {
    echo 'stage: self-hosted'
    if "$CFMT" "$BUILD/aligner.c" > "$TMP_RUN/regenerated.c" &&
       cmp -s "$TMP_RUN/regenerated.c" "$ROOT/aligner.c"; then
        note_pass 'self-hosted: committed source matches regeneration'
    else
        note_fail 'self-hosted: source sync' 'run make self-host to regenerate aligner.c'
    fi
    if ! "${compiler[@]}" "${cflags[@]}" "${ldflags[@]}" -o "$TMP_RUN/self-hosted" \
        "$ROOT/aligner.c" "${ldlibs[@]}" > "$TMP_RUN/self-build.log" 2>&1; then
        note_fail 'self-hosted: build' "$(head -5 "$TMP_RUN/self-build.log")"
        return
    fi
    note_pass 'self-hosted: build (libc only)'
    compare_corpus self-hosted "$TMP_RUN/self-hosted"
    if "$TMP_RUN/self-hosted" "$ROOT/aligner.c" > "$TMP_RUN/fixed-point.c" &&
       cmp -s "$TMP_RUN/fixed-point.c" "$ROOT/aligner.c"; then
        note_pass 'self-hosted: source is a fixed point'
    else
        note_fail 'self-hosted: fixed point' 'formatting its own source changed the file'
    fi
}

case "$stage" in
    all) run_lexer_tests; run_parser_tests; run_integration_tests; run_idempotence_tests
         run_self_format_tests; run_amalgam_tests; run_self_hosted_tests ;;
    lexer) run_lexer_tests ;;
    parser) run_parser_tests ;;
    integration) run_integration_tests ;;
    idempotence) run_idempotence_tests ;;
    self-format) run_self_format_tests ;;
    amalgam) run_amalgam_tests ;;
    self-hosted) run_self_hosted_tests ;;
    *) echo "unknown stage: $stage" >&2; exit 2 ;;
esac
printf '\ntests: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
