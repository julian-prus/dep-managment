#!/usr/bin/env bats
# test_extract_deps.bats
# Unit tests for scripts/extract-deps.sh
#
# Run with: bats tests/unit/test_extract_deps.bats

SCRIPT="${BATS_TEST_DIRNAME}/../../scripts/extract-deps.sh"
FIXTURES="${BATS_TEST_DIRNAME}/../fixtures"

setup() {
    TEST_DIR="$(mktemp -d)"
    OUTPUT_FILE="${TEST_DIR}/out.txt"
    # Create a minimal pom.xml so the project dir is valid
    echo '<project/>' > "${TEST_DIR}/pom.xml"
}

teardown() {
    rm -rf "$TEST_DIR"
}

# ─── Parsing tests (use fixture dep-tree file, no Maven required) ─────────────

@test "parses a sample dependency:tree file and writes output" {
    run "$SCRIPT" "$TEST_DIR" "$OUTPUT_FILE" "$FIXTURES/sample-dep-tree.txt"
    [ "$status" -eq 0 ]
    [ -f "$OUTPUT_FILE" ]
    [ "$(wc -l < "$OUTPUT_FILE")" -gt 0 ]
}

@test "output lines have five colon-separated fields" {
    run "$SCRIPT" "$TEST_DIR" "$OUTPUT_FILE" "$FIXTURES/sample-dep-tree.txt"
    [ "$status" -eq 0 ]
    while IFS= read -r line; do
        # Count colons — should be exactly 4 (5 fields)
        colon_count="${line//[^:]}"
        [ "${#colon_count}" -eq 4 ]
    done < "$OUTPUT_FILE"
}

@test "classifies direct dependencies correctly" {
    run "$SCRIPT" "$TEST_DIR" "$OUTPUT_FILE" "$FIXTURES/sample-dep-tree.txt"
    [ "$status" -eq 0 ]
    # slf4j-api is a top-level dep → should be direct
    run grep "org.slf4j:slf4j-api" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    [[ "$output" == *":direct" ]]
}

@test "classifies transitive dependencies correctly" {
    run "$SCRIPT" "$TEST_DIR" "$OUTPUT_FILE" "$FIXTURES/sample-dep-tree.txt"
    [ "$status" -eq 0 ]
    # logback-core is pulled in by logback-classic → should be transitive
    run grep "ch.qos.logback:logback-core" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    [[ "$output" == *":transitive" ]]
}

@test "deduplicates repeated dependencies" {
    run "$SCRIPT" "$TEST_DIR" "$OUTPUT_FILE" "$FIXTURES/sample-dep-tree.txt"
    [ "$status" -eq 0 ]
    # slf4j-api appears twice in the fixture (once direct, once as transitive duplicate)
    count="$(grep -c "org.slf4j:slf4j-api" "$OUTPUT_FILE" || true)"
    [ "$count" -eq 1 ]
}

@test "output is sorted" {
    run "$SCRIPT" "$TEST_DIR" "$OUTPUT_FILE" "$FIXTURES/sample-dep-tree.txt"
    [ "$status" -eq 0 ]
    sorted="$(sort "$OUTPUT_FILE")"
    actual="$(cat "$OUTPUT_FILE")"
    [ "$sorted" = "$actual" ]
}

@test "handles an empty dependency tree" {
    empty_tree="${TEST_DIR}/empty-tree.txt"
    echo "[INFO] com.example:empty-project:jar:1.0.0" > "$empty_tree"

    run "$SCRIPT" "$TEST_DIR" "$OUTPUT_FILE" "$empty_tree"
    [ "$status" -eq 0 ]
    [ -f "$OUTPUT_FILE" ]
    [ "$(wc -l < "$OUTPUT_FILE" | tr -d ' ')" -eq 0 ]
}

@test "fails when project directory does not exist" {
    run "$SCRIPT" "/nonexistent/path" "$OUTPUT_FILE"
    [ "$status" -eq 1 ]
}

@test "fails when no arguments are provided" {
    run "$SCRIPT"
    [ "$status" -ne 0 ]
}

@test "default output file is deps-extracted.txt in current directory" {
    cd "$TEST_DIR"
    run "$SCRIPT" "$TEST_DIR" "" "$FIXTURES/sample-dep-tree.txt"
    # When output-file arg is empty, script uses default 'deps-extracted.txt'
    [ "$status" -eq 0 ]
    [ -f "${TEST_DIR}/deps-extracted.txt" ] || [ -f "deps-extracted.txt" ]
}

@test "includes compile-scoped dependencies" {
    run "$SCRIPT" "$TEST_DIR" "$OUTPUT_FILE" "$FIXTURES/sample-dep-tree.txt"
    [ "$status" -eq 0 ]
    run grep ":compile:" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "includes test-scoped dependencies" {
    run "$SCRIPT" "$TEST_DIR" "$OUTPUT_FILE" "$FIXTURES/sample-dep-tree.txt"
    [ "$status" -eq 0 ]
    run grep ":test:" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}
