#!/usr/bin/env bash
# Generates mocks for every fixture in Fixtures/Swift6 and compiles each fixture + its
# mock to SIL in Swift 6 language mode. Prints one line per fixture. SIL, not -typecheck,
# because region-based isolation errors ("sending ... risks causing data races") are
# only diagnosed on SIL.
#
# Usage: scripts/swift6-matrix.sh [extra swiftc flags, e.g. -default-isolation MainActor]
# Fixtures listed in Fixtures/Swift6/expected-failures.txt are expected to fail. SWIFT6_MATRIX_EXPECTED
# names another list, e.g. Fixtures/Swift6/expected-failures-default-mainactor.txt for that mode.
# Fixtures/Swift6/expected-failures-swift-X.Y.txt adds the fixtures that fail only on Swift X.Y, in every mode, and
# Fixtures/Swift6/expected-failures-legacy.txt the ones whose pre-6.2 mocks fail (Swift 6.0, 6.1, CUCKOO_LEGACY_CONCURRENCY).
# A line may name the error the fixture must fail with, `name: text`; it then counts as a new failure unless every
# error is located in the fixture or its mock and contains that text, so an expected failure can't hide another.
# A fixture whose mock compiles with warnings matches the text against those warnings instead.
# A fixture with `#if DEBUG` branches is also compiled with `-D DEBUG`.
# A fixture fails when swiftc reports an error or exits non-zero, or when the generated mock has a warning: the
# zero-warnings rule covers generated mocks, in every mode this script runs.
# Exit code: 0 if every fixture behaves as expected, 1 on a new failure or an
# expected failure that now passes (remove it from the list), 2 if the build fails.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${SWIFT6_MATRIX_WORK:-$ROOT/.build/swift6-matrix}"
mkdir -p "$WORK/gen" "$WORK/logs"

for args in "--product CuckooGenerator" "--target Cuckoo"; do
  # shellcheck disable=SC2086
  if ! swift build --package-path "$ROOT" ${SWIFT_BUILD_FLAGS:-} $args > "$WORK/logs/build.log" 2>&1; then
    cat "$WORK/logs/build.log"
    exit 2
  fi
done
BIN="$(swift build --package-path "$ROOT" ${SWIFT_BUILD_FLAGS:-} --show-bin-path)"
GEN="$BIN/CuckooGenerator"

# Module search paths differ between build systems. Search only the directory holding
# Cuckoo.swiftmodule: the native build system also keeps every target's module map under
# $BIN, and duplicates (CTOML and CTOML-tool) fail with "redefinition of module".
MOD_DIR="$(find "$BIN" -maxdepth 2 -name Cuckoo.swiftmodule -print -quit)"
if [[ -n "$MOD_DIR" ]]; then
  MOD_FLAGS=(-I "$(dirname "$MOD_DIR")" -F "$BIN")
else
  MOD_FLAGS=(-I "$BIN" -I "$BIN/Modules" -F "$BIN")
fi
if [[ -d "$ROOT/.build/out/Products/Debug" ]]; then
  MOD_FLAGS+=(-I "$ROOT/.build/out/Products/Debug" -F "$ROOT/.build/out/Products/Debug")
fi
if command -v xcrun >/dev/null; then
  # Name the SDK explicitly: an inherited SDKROOT can point at a Command Line Tools SDK that
  # doesn't exist, and then the platform path (with Testing and XCTest) can't be resolved.
  SDK="$(xcrun --sdk macosx --show-sdk-path)" || exit 2
  P="$(xcrun --sdk macosx --show-sdk-platform-path)/Developer" || exit 2
  SWIFTC=(xcrun --sdk macosx swiftc -sdk "$SDK")
  MOD_FLAGS+=(-F "$P/Library/Frameworks" -I "$P/usr/lib" -target "$(uname -m)-apple-macos13")
else
  SWIFTC=(swiftc)
fi

EXPECTED_FAILURES="$(grep -v '^#' "${SWIFT6_MATRIX_EXPECTED:-$ROOT/Fixtures/Swift6/expected-failures.txt}" 2>/dev/null || true)"
SWIFT_VERSION="$("${SWIFTC[@]}" --version 2>&1 | sed -nE 's/.*Swift version ([0-9]+\.[0-9]+).*/\1/p' | head -1)"
VERSION_EXPECTED="$ROOT/Fixtures/Swift6/expected-failures-swift-$SWIFT_VERSION.txt"
if [[ -f "$VERSION_EXPECTED" ]]; then
  EXPECTED_FAILURES+=$'\n'"$(grep -v '^#' "$VERSION_EXPECTED" || true)"
fi
# Mocks for compilers before Swift 6.2, which CUCKOO_LEGACY_CONCURRENCY also makes the newest one write.
LEGACY_EXPECTED="$ROOT/Fixtures/Swift6/expected-failures-legacy.txt"
if [[ -n "${CUCKOO_LEGACY_CONCURRENCY:-}" || "$SWIFT_VERSION" == "6.0" || "$SWIFT_VERSION" == "6.1" ]] && [[ -f "$LEGACY_EXPECTED" ]]; then
  EXPECTED_FAILURES+=$'\n'"$(grep -v '^#' "$LEGACY_EXPECTED" || true)"
fi

# A module built with `-default-isolation MainActor` says so in its Cuckoofile, so the mocks match its types.
OPTIONS=""
if [[ " $* " == *" -default-isolation MainActor "* ]]; then
  OPTIONS=$'\n[modules.Fix.options]\ndefaultIsolation = "MainActor"'
fi

status=0
for f in "$ROOT"/Fixtures/Swift6/*.swift; do
  n="$(basename "$f" .swift)"
  cat > "$WORK/Cuckoofile.toml" <<EOF
[modules.Fix]
imports = ["Foundation"]
sources = ["$f"]
output = "$WORK/gen/$n.mock.swift"$OPTIONS
EOF
  # A failed generation would otherwise compile the previous run's mock.
  rm -f "$WORK/gen/$n.mock.swift"
  if ! "$GEN" --configuration "$WORK/Cuckoofile.toml" > "$WORK/logs/$n.gen.log" 2>&1; then
    printf "%-5s %-36s %s\n" "FAIL" "$n" "generator failed: $(grep -m1 "error:" "$WORK/logs/$n.gen.log" | cut -c1-90)"
    status=1
    continue
  fi
  # A fixture that must fail keeps its failing code under `#if CUCKOO_MUST_FAIL`. Without it, the fixture and its
  # mock must compile cleanly first: a type error stops swiftc before its SIL passes, so the mock's region-isolation
  # errors would otherwise never be checked. (That pass skips the `-D DEBUG` one and the per-version expected-failure
  # lists: no must-fail fixture needs them.)
  must_fail=()
  if grep -qE '^[[:space:]]*#if CUCKOO_MUST_FAIL' "$f"; then
    must_fail=(-D CUCKOO_MUST_FAIL)
    if ! "${SWIFTC[@]}" -wmo -emit-sil -o /dev/null -swift-version 6 "${MOD_FLAGS[@]}" -module-name Fix "$@" \
      "$f" "$WORK/gen/$n.mock.swift" > "$WORK/logs/$n.clean.log" 2>&1 \
      || grep -qF "$WORK/gen/$n.mock.swift:" "$WORK/logs/$n.clean.log"; then
      printf "%-5s %-36s %s\n" "FAIL" "$n" "doesn't compile cleanly without CUCKOO_MUST_FAIL: $(grep -m1 -E ': (error|warning): ' "$WORK/logs/$n.clean.log" | sed -E 's/.*(error|warning): //' | cut -c1-60)"
      status=1
      continue
    fi
  fi
  "${SWIFTC[@]}" -wmo -emit-sil -o /dev/null -swift-version 6 "${MOD_FLAGS[@]}" -module-name Fix "$@" ${must_fail[@]+"${must_fail[@]}"} \
    "$f" "$WORK/gen/$n.mock.swift" > "$WORK/logs/$n.tc.log" 2>&1
  exit_code=$?
  # A fixture with `#if DEBUG` branches compiles a second time with DEBUG defined, so both branches of the mock do.
  if grep -qE '^[[:space:]]*#(if|elseif).*DEBUG' "$f"; then
    "${SWIFTC[@]}" -wmo -emit-sil -o /dev/null -swift-version 6 "${MOD_FLAGS[@]}" -module-name Fix "$@" ${must_fail[@]+"${must_fail[@]}"} -D DEBUG \
      "$f" "$WORK/gen/$n.mock.swift" >> "$WORK/logs/$n.tc.log" 2>&1 || exit_code=$?
  fi
  # swiftc's diagnostics, `path:line:column: error: …`, not the lines that quote them under the source.
  errors="$(grep -cE '^[^[:space:]|].*:[0-9]+:[0-9]+: error: ' "$WORK/logs/$n.tc.log")"
  # Only the mock's warnings: a fixture may keep a warning on purpose, such as a call to a deprecated member.
  mock_warnings="$(grep -F "$WORK/gen/$n.mock.swift:" "$WORK/logs/$n.tc.log" | grep -c ": warning:")"
  first="$(grep -m1 -E '^[^[:space:]|].*:[0-9]+:[0-9]+: error: ' "$WORK/logs/$n.tc.log" | sed -E 's/.*error: //' | cut -c1-90)"
  no_mock=0
  if ! grep -qE '(^|[[:space:]])(class|actor|struct) Mock' "$WORK/gen/$n.mock.swift"; then
    # A generator that silently emits nothing would otherwise pass every fixture that compiles on its own, and
    # every listed one: it fails whatever the expected-failure lists say.
    no_mock=1; errors="?"; first="the generated file declares no mock"
  elif [[ "$errors" == "0" && "$exit_code" != "0" ]]; then
    errors="?"; first="swiftc exited with $exit_code and printed no error"
  elif [[ "$errors" == "0" && "$mock_warnings" != "0" ]]; then
    errors="?"; first="$mock_warnings warning(s) in the mock: $(grep -F "$WORK/gen/$n.mock.swift:" "$WORK/logs/$n.tc.log" | grep -m1 ": warning:" | sed -E 's/.*warning: //' | cut -c1-60)"
  fi
  expected_line="$(grep -E "^$n(:|$)" <<< "$EXPECTED_FAILURES" | head -1)"
  if [[ "$no_mock" == 1 ]]; then
    result="FAIL"; status=1
  elif [[ -n "$expected_line" ]]; then
    expected_message=""
    [[ "$expected_line" == *:* ]] && expected_message="$(sed -E 's/^[^:]*:[[:space:]]*//' <<< "$expected_line")"
    # `name: [fixture] text`: a fixture that must fail fails in its own code, not in its mock.
    in_fixture_only=0
    if [[ "$expected_message" == "[fixture] "* ]]; then
      in_fixture_only=1; expected_message="${expected_message#"[fixture] "}"
    fi
    if [[ "$errors" == "0" ]]; then
      result="XPASS"; status=1
    elif [[ -n "$expected_message" ]]; then
      # The errors in the fixture or its mock, matched by path as text: a path may hold regex characters.
      # A fixture that fails only for its mock's warnings, such as one that must keep a warning on an older Swift,
      # matches its message against those warnings.
      kind="error"
      [[ "$errors" == "?" && "$mock_warnings" != "0" && "$exit_code" == "0" ]] && kind="warning"
      mock_path="$WORK/gen/$n.mock.swift:"
      [[ "$in_fixture_only" == 1 ]] && mock_path="$f:"
      located="$(awk -v fixture="$f:" -v mock="$mock_path" \
        'index($0, fixture) == 1 || index($0, mock) == 1' "$WORK/logs/$n.tc.log" | grep -E ":[0-9]+:[0-9]+: $kind: ")"
      located_count="$(grep -c . <<< "$located")"
      matching_count="$(grep -cF -- "$expected_message" <<< "$located")"
      expected_count="$errors"
      [[ "$kind" == "warning" ]] && expected_count="$mock_warnings"
      if [[ "$kind" == "error" && "$mock_warnings" != "0" ]]; then
        result="FAIL"; status=1; first="$mock_warnings warning(s) in the mock besides the expected error"
      elif [[ "$located_count" == "$expected_count" && "$matching_count" == "$located_count" ]]; then
        result="xfail"
      else
        # In `[fixture]` mode the mock's errors aren't in `located`, and they're what made the counts differ.
        unexpected="$( {
          grep -vF -- "$expected_message" <<< "$located"
          [[ "$in_fixture_only" == 1 ]] && grep -F "$WORK/gen/$n.mock.swift:" "$WORK/logs/$n.tc.log" | grep -E ":[0-9]+:[0-9]+: $kind: "
        } | head -1 | sed -E "s/.*$kind: //" | cut -c1-60)"
        result="FAIL"; status=1; first="not only the expected error ($expected_message): ${unexpected:-$first}"
      fi
    else
      result="xfail"
    fi
  else
    if [[ "$errors" == "0" ]]; then result="ok"; else result="FAIL"; status=1; fi
  fi
  printf "%-5s %-36s errors=%-3s %s\n" "$result" "$n" "$errors" "$first"
done
echo "Logs: $WORK/logs"
exit $status
