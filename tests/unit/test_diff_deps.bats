#!/usr/bin/env bats
# test_diff_deps.bats
# Unit tests for scripts/diff-deps.sh
#
# Run with: bats tests/unit/test_diff_deps.bats

SCRIPT="${BATS_TEST_DIRNAME}/../../scripts/diff-deps.sh"
FIXTURES="${BATS_TEST_DIRNAME}/../fixtures"

setup() {
    TEST_DIR="$(mktemp -d)"
    OUTPUT_FILE="${TEST_DIR}/new-unapproved-deps.json"
}

teardown() {
    rm -rf "$TEST_DIR"
    rm -f /tmp/base-coords.txt /tmp/pr-coords.txt /tmp/delta-coords.txt /tmp/approved-coords.txt
}

# ─── Core diff logic ──────────────────────────────────────────────────────────

@test "detects new dep in PR that is not in base and not in parent POM" {
    run "$SCRIPT" \
        "$FIXTURES/sample-deps-pr.txt" \
        "$FIXTURES/sample-deps-base.txt" \
        "$FIXTURES/sample-parent-pom.xml" \
        "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    [ -f "$OUTPUT_FILE" ]
    run grep '"some-lib"' "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "detects transitive dep in PR that is not in parent POM" {
    run "$SCRIPT" \
        "$FIXTURES/sample-deps-pr.txt" \
        "$FIXTURES/sample-deps-base.txt" \
        "$FIXTURES/sample-parent-pom.xml" \
        "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep '"transitive-lib"' "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "does not flag approved dependencies as unapproved" {
    run "$SCRIPT" \
        "$FIXTURES/sample-deps-pr.txt" \
        "$FIXTURES/sample-deps-base.txt" \
        "$FIXTURES/sample-parent-pom.xml" \
        "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    # guava is approved in sample-parent-pom.xml — must not appear in output
    run grep '"guava"' "$OUTPUT_FILE"
    [ "$status" -ne 0 ]
}

@test "returns empty JSON array when all PR deps are already approved" {
    # PR deps == base deps == fully approved
    run "$SCRIPT" \
        "$FIXTURES/sample-deps-base.txt" \
        "$FIXTURES/sample-deps-base.txt" \
        "$FIXTURES/sample-parent-pom.xml" \
        "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    [ -f "$OUTPUT_FILE" ]
    content="$(cat "$OUTPUT_FILE")"
    # Should be empty array []
    [[ "$content" =~ ^\[  ]]
    [[ "$content" =~ \]$  ]]
    # No objects inside
    run grep '"groupId"' "$OUTPUT_FILE"
    [ "$status" -ne 0 ]
}

@test "output JSON has required fields for each unapproved dep" {
    run "$SCRIPT" \
        "$FIXTURES/sample-deps-pr.txt" \
        "$FIXTURES/sample-deps-base.txt" \
        "$FIXTURES/sample-parent-pom.xml" \
        "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep '"groupId"' "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep '"artifactId"' "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep '"version"' "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep '"type"' "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep '"introducedIn"' "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "type field is uppercase DIRECT or TRANSITIVE" {
    run "$SCRIPT" \
        "$FIXTURES/sample-deps-pr.txt" \
        "$FIXTURES/sample-deps-base.txt" \
        "$FIXTURES/sample-parent-pom.xml" \
        "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    # All type values must be DIRECT or TRANSITIVE (uppercase)
    if command -v jq &>/dev/null; then
        types="$(jq -r '.[].type' "$OUTPUT_FILE")"
        while IFS= read -r t; do
            [[ "$t" == "DIRECT" || "$t" == "TRANSITIVE" ]]
        done <<< "$types"
    fi
}

@test "does not flag a dep whose version changed but groupId:artifactId is in parent POM" {
    # Create a PR deps file with a version bump of an already-approved dep
    pr_with_bump="${TEST_DIR}/deps-pr-bump.txt"
    cat "$FIXTURES/sample-deps-base.txt" | sed 's/guava:33.2.1-jre/guava:33.3.0-jre/' > "$pr_with_bump"

    run "$SCRIPT" \
        "$pr_with_bump" \
        "$FIXTURES/sample-deps-base.txt" \
        "$FIXTURES/sample-parent-pom.xml" \
        "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep '"guava"' "$OUTPUT_FILE"
    [ "$status" -ne 0 ]
}

# ─── Error handling ───────────────────────────────────────────────────────────

@test "fails when deps-pr.txt does not exist" {
    run "$SCRIPT" "/nonexistent.txt" "$FIXTURES/sample-deps-base.txt" "$FIXTURES/sample-parent-pom.xml" "$OUTPUT_FILE"
    [ "$status" -eq 1 ]
}

@test "fails when deps-base.txt does not exist" {
    run "$SCRIPT" "$FIXTURES/sample-deps-pr.txt" "/nonexistent.txt" "$FIXTURES/sample-parent-pom.xml" "$OUTPUT_FILE"
    [ "$status" -eq 1 ]
}

@test "fails when parent-pom.xml does not exist" {
    run "$SCRIPT" "$FIXTURES/sample-deps-pr.txt" "$FIXTURES/sample-deps-base.txt" "/nonexistent.xml" "$OUTPUT_FILE"
    [ "$status" -eq 1 ]
}

@test "output is valid JSON array" {
    run "$SCRIPT" \
        "$FIXTURES/sample-deps-pr.txt" \
        "$FIXTURES/sample-deps-base.txt" \
        "$FIXTURES/sample-parent-pom.xml" \
        "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    first_char="$(head -c1 "$OUTPUT_FILE")"
    [ "$first_char" = "[" ]
    last_char="$(tail -c2 "$OUTPUT_FILE" | head -c1)"
    [ "$last_char" = "]" ]
}
