#!/usr/bin/env bats
# test_generate_report.bats
# Unit tests for scripts/generate-report.sh
#
# Run with: bats tests/unit/test_generate_report.bats

SCRIPT="${BATS_TEST_DIRNAME}/../../scripts/generate-report.sh"
FIXTURES="${BATS_TEST_DIRNAME}/../fixtures"

setup() {
    TEST_DIR="$(mktemp -d)"
    SCANS_DIR="${TEST_DIR}/scans"
    OUTPUT_FILE="${TEST_DIR}/pr-report.md"
    mkdir -p "$SCANS_DIR"

    # Create a sample scan JSON for a direct dep with a vulnerability
    cat > "${SCANS_DIR}/scan-some-lib.json" <<'EOF'
{
  "groupId": "com.example",
  "artifactId": "some-lib",
  "version": "2.3.1",
  "latestVersion": "2.4.0",
  "isLatest": false,
  "license": "Apache-2.0",
  "type": "DIRECT",
  "vulnerabilities": [
    {
      "id": "GHSA-xxxx-yyyy-zzzz",
      "severity": "HIGH",
      "summary": "Remote code execution in some-lib < 2.4.0",
      "fixedIn": "2.4.0"
    }
  ],
  "ossIndexUrl": "https://ossindex.sonatype.org/component/pkg:maven/com.example/some-lib@2.3.1",
  "mavenCentralUrl": "https://search.maven.org/artifact/com.example/some-lib/2.3.1/jar"
}
EOF

    # Create a sample scan JSON for a transitive dep with no vulnerabilities
    cat > "${SCANS_DIR}/scan-transitive-lib.json" <<'EOF'
{
  "groupId": "org.example",
  "artifactId": "transitive-lib",
  "version": "1.0.0",
  "latestVersion": "1.0.0",
  "isLatest": true,
  "license": "MIT",
  "type": "TRANSITIVE",
  "vulnerabilities": [],
  "ossIndexUrl": "https://ossindex.sonatype.org/component/pkg:maven/org.example/transitive-lib@1.0.0",
  "mavenCentralUrl": "https://search.maven.org/artifact/org.example/transitive-lib/1.0.0/jar"
}
EOF
}

teardown() {
    rm -rf "$TEST_DIR"
}

# ─── Structure tests ──────────────────────────────────────────────────────────

@test "produces a non-empty Markdown file" {
    run "$SCRIPT" "$SCANS_DIR" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    [ -f "$OUTPUT_FILE" ]
    [ "$(wc -c < "$OUTPUT_FILE")" -gt 100 ]
}

@test "report contains the header section" {
    run "$SCRIPT" "$SCANS_DIR" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "New Dependency Approval Request" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "report includes the author" {
    run "$SCRIPT" "$SCANS_DIR" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "@octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "report includes the child repo and PR number" {
    run "$SCRIPT" "$SCANS_DIR" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "service-a" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "#42" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "report includes all required table fields" {
    run "$SCRIPT" "$SCANS_DIR" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "Requested version" "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep "Latest version"    "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep "Is latest"         "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep "License"           "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep "Vulnerabilities"   "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep "Maven Central"     "$OUTPUT_FILE"; [ "$status" -eq 0 ]
    run grep "OSS Index"         "$OUTPUT_FILE"; [ "$status" -eq 0 ]
}

@test "report includes the reviewer checklist" {
    run "$SCRIPT" "$SCANS_DIR" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "Reviewer Checklist" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "\- \[ \]" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

# ─── Dependency-specific content ─────────────────────────────────────────────

@test "report includes the direct dependency coordinate" {
    run "$SCRIPT" "$SCANS_DIR" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "com.example:some-lib:2.3.1" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "report labels direct dep with DIRECT badge" {
    run "$SCRIPT" "$SCANS_DIR" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "DIRECT" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "report labels transitive dep with TRANSITIVE badge" {
    run "$SCRIPT" "$SCANS_DIR" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "TRANSITIVE" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "report includes the transitive dependency coordinate" {
    run "$SCRIPT" "$SCANS_DIR" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "org.example:transitive-lib:1.0.0" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "report shows isLatest as No for outdated dep" {
    run "$SCRIPT" "$SCANS_DIR" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "❌ No" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "report shows isLatest as Yes for up-to-date dep" {
    run "$SCRIPT" "$SCANS_DIR" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "✅ Yes" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "report includes vulnerability details block for dep with vulns" {
    run "$SCRIPT" "$SCANS_DIR" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "GHSA-xxxx-yyyy-zzzz" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

@test "report handles single dep correctly" {
    single_scan="${TEST_DIR}/single-scan"
    mkdir -p "$single_scan"
    cp "${SCANS_DIR}/scan-some-lib.json" "${single_scan}/scan-some-lib.json"

    run "$SCRIPT" "$single_scan" "service-b" "7" "devuser" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    run grep "com.example:some-lib:2.3.1" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}

# ─── Error handling ───────────────────────────────────────────────────────────

@test "fails when scans-dir does not exist" {
    run "$SCRIPT" "/nonexistent/scans" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 1 ]
}

@test "fails when required arguments are missing" {
    run "$SCRIPT"
    [ "$status" -ne 0 ]
}

@test "produces valid Markdown with no scan files" {
    empty_scans="${TEST_DIR}/empty-scans"
    mkdir -p "$empty_scans"

    run "$SCRIPT" "$empty_scans" "service-a" "42" "octocat" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
    [ -f "$OUTPUT_FILE" ]
    run grep "New Dependency Approval Request" "$OUTPUT_FILE"
    [ "$status" -eq 0 ]
}
