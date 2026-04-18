#!/usr/bin/env bats
# test_scan_dependency.bats
# Unit tests for scripts/scan-dependency.sh
#
# These tests mock the curl-based API calls by overriding MAVEN_CENTRAL_URL
# and OSS_INDEX_URL to point at a local mock server (nc / python http.server),
# or by pre-staging fixture files and using a file:// URL shim.
#
# For simplicity, we use environment variable overrides so the script calls
# a local HTTP server started in setup().
#
# Run with: bats tests/unit/test_scan_dependency.bats

SCRIPT="${BATS_TEST_DIRNAME}/../../scripts/scan-dependency.sh"
FIXTURES="${BATS_TEST_DIRNAME}/../fixtures"

# ─── Mock HTTP server helpers ─────────────────────────────────────────────────

start_mock_server() {
    local port="$1" fixture_dir="$2"
    # Serve fixture files over HTTP using Python's built-in server
    python3 -m http.server "$port" --directory "$fixture_dir" \
        --bind 127.0.0.1 &>/dev/null &
    MOCK_SERVER_PID=$!
    # Wait for server to be ready
    local tries=0
    until curl -s "http://127.0.0.1:${port}/" &>/dev/null || (( tries++ >= 20 )); do
        sleep 0.1
    done
}

stop_mock_server() {
    if [[ -n "${MOCK_SERVER_PID:-}" ]]; then
        kill "$MOCK_SERVER_PID" 2>/dev/null || true
        wait "$MOCK_SERVER_PID" 2>/dev/null || true
        MOCK_SERVER_PID=""
    fi
}

setup() {
    TEST_DIR="$(mktemp -d)"
    OUTPUT_FILE="${TEST_DIR}/scan-result.json"

    # Serve fixture JSON files from a temp dir
    MOCK_DIR="$(mktemp -d)"
    MOCK_PORT=18765

    # OSS Index mock: POST /api/v3/component-report → return ossindex-response.json
    # Python http.server only supports GET, so we serve the fixture at a predictable path
    cp "$FIXTURES/ossindex-response.json"    "${MOCK_DIR}/oss-response.json"
    cp "$FIXTURES/maven-search-response.json" "${MOCK_DIR}/mc-response.json"

    start_mock_server "$MOCK_PORT" "$MOCK_DIR"
    export MOCK_PORT MOCK_DIR
}

teardown() {
    stop_mock_server
    rm -rf "$TEST_DIR" "$MOCK_DIR"
}

# ─── Functional tests with fixture responses ──────────────────────────────────

@test "produces output JSON file" {
    # Override the script's curl calls by exporting custom URLs that point at fixtures
    # We test the parsing logic directly using pre-canned fixture data
    run env \
        OSS_INDEX_URL="http://127.0.0.1:${MOCK_PORT}" \
        MAVEN_CENTRAL_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" "com.example" "some-lib" "2.3.1" "$OUTPUT_FILE"

    # Script may warn about API mismatches but should still produce output
    [ -f "$OUTPUT_FILE" ]
}

@test "output contains required top-level fields" {
    run env \
        OSS_INDEX_URL="http://127.0.0.1:${MOCK_PORT}" \
        MAVEN_CENTRAL_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" "com.example" "some-lib" "2.3.1" "$OUTPUT_FILE"

    [ -f "$OUTPUT_FILE" ]
    run grep '"groupId"'     "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep '"artifactId"'  "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep '"version"'     "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep '"latestVersion"' "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep '"isLatest"'    "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep '"license"'     "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep '"vulnerabilities"' "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep '"ossIndexUrl"' "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep '"mavenCentralUrl"' "$OUTPUT_FILE"; [ "$status" -eq 0 ]
}

@test "embeds correct groupId, artifactId, and version in output" {
    run env \
        OSS_INDEX_URL="http://127.0.0.1:${MOCK_PORT}" \
        MAVEN_CENTRAL_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" "com.example" "some-lib" "2.3.1" "$OUTPUT_FILE"

    [ -f "$OUTPUT_FILE" ]
    run grep '"groupId": "com.example"'    "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep '"artifactId": "some-lib"'    "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep '"version": "2.3.1"'          "$OUTPUT_FILE"; [ "$status" -eq 0 ]
}

@test "ossIndexUrl contains the correct package URL" {
    run env \
        OSS_INDEX_URL="http://127.0.0.1:${MOCK_PORT}" \
        MAVEN_CENTRAL_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" "com.example" "some-lib" "2.3.1" "$OUTPUT_FILE"

    [ -f "$OUTPUT_FILE" ]
    run grep "pkg:maven/com.example/some-lib@2.3.1" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "mavenCentralUrl contains groupId, artifactId, and version" {
    run env \
        OSS_INDEX_URL="http://127.0.0.1:${MOCK_PORT}" \
        MAVEN_CENTRAL_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" "com.example" "some-lib" "2.3.1" "$OUTPUT_FILE"

    [ -f "$OUTPUT_FILE" ]
    run grep "com.example" "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep "some-lib"    "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep "2.3.1"       "$OUTPUT_FILE"; [ "$status" -eq 0 ]
}

@test "vulnerabilities field is a JSON array" {
    run env \
        OSS_INDEX_URL="http://127.0.0.1:${MOCK_PORT}" \
        MAVEN_CENTRAL_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" "com.example" "some-lib" "2.3.1" "$OUTPUT_FILE"

    [ -f "$OUTPUT_FILE" ]
    # The vulnerabilities value must start with [
    vuln_line="$(grep '"vulnerabilities"' "$OUTPUT_FILE")"
    [[ "$vuln_line" =~ \[ ]]
}

@test "isLatest is false when version differs from latestVersion" {
    run env \
        OSS_INDEX_URL="http://127.0.0.1:${MOCK_PORT}" \
        MAVEN_CENTRAL_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" "com.example" "some-lib" "2.3.1" "$OUTPUT_FILE"

    [ -f "$OUTPUT_FILE" ]
    run grep '"isLatest": false' "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

# ─── Error-handling tests ─────────────────────────────────────────────────────

@test "fails with exit code 1 when groupId is missing" {
    run "$SCRIPT"
    [ "$status" -ne 0 ]
}

@test "fails with exit code 1 when artifactId is missing" {
    run "$SCRIPT" "com.example"
    [ "$status" -ne 0 ]
}

@test "fails with exit code 1 when version is missing" {
    run "$SCRIPT" "com.example" "some-lib"
    [ "$status" -ne 0 ]
}

@test "still produces output file when OSS Index returns empty response" {
    # Point at a server that returns an empty JSON array
    empty_dir="$(mktemp -d)"
    echo "[]" > "${empty_dir}/oss-response.json"
    echo "{}" > "${empty_dir}/mc-response.json"

    start_mock_server 18766 "$empty_dir"
    local pid="$MOCK_SERVER_PID"
    sleep 0.2

    run env \
        OSS_INDEX_URL="http://127.0.0.1:18766" \
        MAVEN_CENTRAL_URL="http://127.0.0.1:18766" \
        "$SCRIPT" "com.example" "no-vulns-lib" "1.0.0" "$OUTPUT_FILE"

    kill "$pid" 2>/dev/null || true
    rm -rf "$empty_dir"

    [ -f "$OUTPUT_FILE" ]
    run grep '"vulnerabilities"' "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "still produces output file when API is unreachable" {
    run env \
        OSS_INDEX_URL="http://127.0.0.1:19999" \
        MAVEN_CENTRAL_URL="http://127.0.0.1:19999" \
        "$SCRIPT" "com.example" "some-lib" "2.3.1" "$OUTPUT_FILE"

    # Script should not hard-fail; it logs warnings and writes partial JSON
    [ -f "$OUTPUT_FILE" ]
    run grep '"groupId"' "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}
