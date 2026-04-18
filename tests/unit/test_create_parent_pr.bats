#!/usr/bin/env bats
# test_create_parent_pr.bats
# Unit tests for scripts/create-parent-pr.sh
#
# These tests focus on the local operations (git, pom.xml manipulation, branch naming)
# by mocking git push and the GitHub API curl calls.  The actual API call is replaced
# by setting GITHUB_API_URL to a local mock server that returns a canned PR response.
#
# Run with: bats tests/unit/test_create_parent_pr.bats

SCRIPT="${BATS_TEST_DIRNAME}/../../scripts/create-parent-pr.sh"
FIXTURES="${BATS_TEST_DIRNAME}/../fixtures"

# ─── Mock helpers ─────────────────────────────────────────────────────────────

start_mock_api() {
    local port="$1"
    local response_dir="$2"
    python3 - "$port" "$response_dir" &>/dev/null &
    MOCK_API_PID=$!
    sleep 0.3
}

stop_mock_api() {
    if [[ -n "${MOCK_API_PID:-}" ]]; then
        kill "$MOCK_API_PID" 2>/dev/null || true
        MOCK_API_PID=""
    fi
}

setup() {
    TEST_DIR="$(mktemp -d)"
    DEPS_JSON="${TEST_DIR}/new-unapproved-deps.json"
    REPORT_MD="${TEST_DIR}/pr-report.md"

    # Minimal unapproved deps JSON
    cat > "$DEPS_JSON" <<'EOF'
[
  {
    "groupId": "com.example",
    "artifactId": "some-lib",
    "version": "2.3.1",
    "scope": "compile",
    "type": "DIRECT",
    "introducedIn": "service-a/pom.xml"
  }
]
EOF

    echo "# Test PR Report" > "$REPORT_MD"

    # Set up a bare git repo to act as the remote "org-parent-pom"
    REMOTE_REPO="${TEST_DIR}/remote-parent-pom.git"
    git init --bare --quiet "$REMOTE_REPO"

    # Seed the remote with an initial commit containing a valid pom.xml
    SEED_DIR="$(mktemp -d)"
    git -C "$SEED_DIR" init --quiet
    git -C "$SEED_DIR" config user.email "test@test.com"
    git -C "$SEED_DIR" config user.name  "Test"
    cp "$FIXTURES/sample-parent-pom.xml" "${SEED_DIR}/pom.xml"
    git -C "$SEED_DIR" add pom.xml
    git -C "$SEED_DIR" commit --quiet -m "initial"
    git -C "$SEED_DIR" remote add origin "$REMOTE_REPO"
    git -C "$SEED_DIR" push --quiet origin HEAD:main
    git -C "$SEED_DIR" symbolic-ref HEAD refs/heads/main 2>/dev/null || true
    rm -rf "$SEED_DIR"

    # Where the script will clone the parent repo
    CLONE_DIR="${TEST_DIR}/cloned-parent-pom"

    # Mock API server port
    MOCK_PORT=18770

    # Mock GitHub API: simple Python server that returns a canned PR response
    python3 -c "
import http.server, json, sys

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        length = int(self.headers.get('Content-Length', 0))
        self.rfile.read(length)
        body = json.dumps({'number': 99, 'html_url': 'https://github.com/test-org/org-parent-pom/pull/99'})
        self.send_response(201)
        self.send_header('Content-Type', 'application/json')
        self.end_headers()
        self.wfile.write(body.encode())

port = int(sys.argv[1]) if len(sys.argv) > 1 else 18770
httpd = http.server.HTTPServer(('127.0.0.1', port), Handler)
httpd.serve_forever()
" "$MOCK_PORT" &>/dev/null &
    MOCK_API_PID=$!
    sleep 0.3

    export TEST_DIR DEPS_JSON REPORT_MD REMOTE_REPO CLONE_DIR MOCK_PORT
}

teardown() {
    stop_mock_api
    rm -rf "$TEST_DIR"
}

# ─── pom.xml manipulation ─────────────────────────────────────────────────────

@test "inserts dependency XML into pom.xml" {
    run env \
        GOVERNANCE_GITHUB_TOKEN="test-token" \
        PARENT_POM_CLONE_DIR="$CLONE_DIR" \
        GITHUB_API_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" \
        "$DEPS_JSON" "$REPORT_MD" \
        "test-org" "service-a" "42" \
        "test-org" "org-parent-pom"

    # Check inserted dep in the cloned pom.xml
    run grep "some-lib" "${CLONE_DIR}/pom.xml"
    [ "$status" -eq 0 ]
}

@test "inserted XML has correct groupId element" {
    run env \
        GOVERNANCE_GITHUB_TOKEN="test-token" \
        PARENT_POM_CLONE_DIR="$CLONE_DIR" \
        GITHUB_API_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" \
        "$DEPS_JSON" "$REPORT_MD" \
        "test-org" "service-a" "42" \
        "test-org" "org-parent-pom"

    run grep "<groupId>com.example</groupId>" "${CLONE_DIR}/pom.xml"
    [ "$status" -eq 0 ]
}

@test "inserted XML has correct artifactId element" {
    run env \
        GOVERNANCE_GITHUB_TOKEN="test-token" \
        PARENT_POM_CLONE_DIR="$CLONE_DIR" \
        GITHUB_API_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" \
        "$DEPS_JSON" "$REPORT_MD" \
        "test-org" "service-a" "42" \
        "test-org" "org-parent-pom"

    run grep "<artifactId>some-lib</artifactId>" "${CLONE_DIR}/pom.xml"
    [ "$status" -eq 0 ]
}

@test "inserted XML has correct version element" {
    run env \
        GOVERNANCE_GITHUB_TOKEN="test-token" \
        PARENT_POM_CLONE_DIR="$CLONE_DIR" \
        GITHUB_API_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" \
        "$DEPS_JSON" "$REPORT_MD" \
        "test-org" "service-a" "42" \
        "test-org" "org-parent-pom"

    run grep "<version>2.3.1</version>" "${CLONE_DIR}/pom.xml"
    [ "$status" -eq 0 ]
}

@test "modified pom.xml remains well-formed XML" {
    run env \
        GOVERNANCE_GITHUB_TOKEN="test-token" \
        PARENT_POM_CLONE_DIR="$CLONE_DIR" \
        GITHUB_API_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" \
        "$DEPS_JSON" "$REPORT_MD" \
        "test-org" "service-a" "42" \
        "test-org" "org-parent-pom"

    # xmllint or python to validate
    if command -v xmllint &>/dev/null; then
        run xmllint --noout "${CLONE_DIR}/pom.xml"
        [ "$status" -eq 0 ]
    elif command -v python3 &>/dev/null; then
        run python3 -c "import xml.etree.ElementTree as ET; ET.parse('${CLONE_DIR}/pom.xml')"
        [ "$status" -eq 0 ]
    fi
}

# ─── Branch naming ────────────────────────────────────────────────────────────

@test "creates a branch matching the expected pattern" {
    run env \
        GOVERNANCE_GITHUB_TOKEN="test-token" \
        PARENT_POM_CLONE_DIR="$CLONE_DIR" \
        GITHUB_API_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" \
        "$DEPS_JSON" "$REPORT_MD" \
        "test-org" "service-a" "42" \
        "test-org" "org-parent-pom"

    # The branch should follow: deps/add-<child-repo>-pr-<number>-<timestamp>
    branches="$(git -C "$CLONE_DIR" branch -a)"
    [[ "$branches" =~ deps/add-service-a-pr-42 ]]
}

# ─── Multiple dependencies ────────────────────────────────────────────────────

@test "inserts multiple dependencies when JSON contains more than one entry" {
    multi_deps="${TEST_DIR}/multi-deps.json"
    cat > "$multi_deps" <<'EOF'
[
  {
    "groupId": "com.example",
    "artifactId": "some-lib",
    "version": "2.3.1",
    "scope": "compile",
    "type": "DIRECT",
    "introducedIn": "service-a/pom.xml"
  },
  {
    "groupId": "org.other",
    "artifactId": "another-lib",
    "version": "1.5.0",
    "scope": "compile",
    "type": "TRANSITIVE",
    "introducedIn": "service-a/pom.xml"
  }
]
EOF

    run env \
        GOVERNANCE_GITHUB_TOKEN="test-token" \
        PARENT_POM_CLONE_DIR="$CLONE_DIR" \
        GITHUB_API_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" \
        "$multi_deps" "$REPORT_MD" \
        "test-org" "service-a" "42" \
        "test-org" "org-parent-pom"

    run grep "some-lib"    "${CLONE_DIR}/pom.xml"; [ "$status" -eq 0 ]
    run grep "another-lib" "${CLONE_DIR}/pom.xml"; [ "$status" -eq 0 ]
}

# ─── Error handling ───────────────────────────────────────────────────────────

@test "fails when GOVERNANCE_GITHUB_TOKEN is not set" {
    run env -u GOVERNANCE_GITHUB_TOKEN \
        PARENT_POM_CLONE_DIR="$CLONE_DIR" \
        GITHUB_API_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" \
        "$DEPS_JSON" "$REPORT_MD" \
        "test-org" "service-a" "42" \
        "test-org" "org-parent-pom"
    [ "$status" -ne 0 ]
}

@test "fails when deps JSON file does not exist" {
    run env \
        GOVERNANCE_GITHUB_TOKEN="test-token" \
        PARENT_POM_CLONE_DIR="$CLONE_DIR" \
        GITHUB_API_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" \
        "/nonexistent.json" "$REPORT_MD" \
        "test-org" "service-a" "42" \
        "test-org" "org-parent-pom"
    [ "$status" -eq 1 ]
}

@test "fails when report Markdown file does not exist" {
    run env \
        GOVERNANCE_GITHUB_TOKEN="test-token" \
        PARENT_POM_CLONE_DIR="$CLONE_DIR" \
        GITHUB_API_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" \
        "$DEPS_JSON" "/nonexistent.md" \
        "test-org" "service-a" "42" \
        "test-org" "org-parent-pom"
    [ "$status" -eq 1 ]
}

@test "outputs the PR URL to stdout" {
    run env \
        GOVERNANCE_GITHUB_TOKEN="test-token" \
        PARENT_POM_CLONE_DIR="$CLONE_DIR" \
        GITHUB_API_URL="http://127.0.0.1:${MOCK_PORT}" \
        "$SCRIPT" \
        "$DEPS_JSON" "$REPORT_MD" \
        "test-org" "service-a" "42" \
        "test-org" "org-parent-pom"

    [ "$status" -eq 0 ]
    [[ "$output" == *"https://github.com"* ]]
}
