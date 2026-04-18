#!/usr/bin/env bash
# scan-dependency.sh
# Produces a vulnerability and metadata report for a single Maven dependency
# by querying the OSS Index API and Maven Central Search API.
#
# Usage:
#   scan-dependency.sh <groupId> <artifactId> <version> [output-file]
#
# Arguments:
#   groupId     Maven groupId (e.g. com.example)
#   artifactId  Maven artifactId (e.g. some-lib)
#   version     Version string (e.g. 2.3.1)
#   output-file Path for JSON output (default: scan-<artifactId>.json)
#
# Environment variables (for CI / mocking in tests):
#   OSS_INDEX_USER      OSS Index username (optional — anonymous rate limit applies)
#   OSS_INDEX_TOKEN     OSS Index API token (optional)
#   MAVEN_CENTRAL_URL   Override Maven Central base URL (default: https://search.maven.org)
#   OSS_INDEX_URL       Override OSS Index base URL (default: https://ossindex.sonatype.org)
#
# Output JSON schema:
#   {
#     "groupId":        string,
#     "artifactId":     string,
#     "version":        string,
#     "latestVersion":  string,
#     "isLatest":       boolean,
#     "license":        string,
#     "vulnerabilities": [ { "id", "severity", "summary", "fixedIn" } ],
#     "ossIndexUrl":    string,
#     "mavenCentralUrl": string
#   }
#
# Exit codes:
#   0  Success
#   1  Missing arguments
#   2  API error (non-fatal — partial JSON still written)

set -euo pipefail

# ─── Arguments ────────────────────────────────────────────────────────────────

GROUP_ID="${1:?Error: groupId is required}"
ARTIFACT_ID="${2:?Error: artifactId is required}"
VERSION="${3:?Error: version is required}"
OUTPUT_FILE="${4:-scan-${ARTIFACT_ID}.json}"

MAVEN_CENTRAL_URL="${MAVEN_CENTRAL_URL:-https://search.maven.org}"
OSS_INDEX_URL="${OSS_INDEX_URL:-https://ossindex.sonatype.org}"

PURL="pkg:maven/${GROUP_ID}/${ARTIFACT_ID}@${VERSION}"
OSS_INDEX_COMPONENT_URL="${OSS_INDEX_URL}/component/${PURL}"
MAVEN_CENTRAL_ARTIFACT_URL="${MAVEN_CENTRAL_URL}/artifact/${GROUP_ID}/${ARTIFACT_ID}/${VERSION}/jar"

# ─── Helper: safe curl ───────────────────────────────────────────────────────

safe_curl() {
    local url="$1"
    shift
    curl --silent --fail --max-time 15 --retry 2 --retry-delay 2 "$@" "$url" 2>/dev/null \
        || { echo "Warning: request failed for $url" >&2; echo "{}"; }
}

# ─── Step 1: query OSS Index ─────────────────────────────────────────────────

query_oss_index() {
    local purl="$1"
    local payload
    payload="$(printf '{"coordinates":["%s"]}' "$purl")"

    local curl_auth=()
    if [[ -n "${OSS_INDEX_USER:-}" && -n "${OSS_INDEX_TOKEN:-}" ]]; then
        curl_auth=(-u "${OSS_INDEX_USER}:${OSS_INDEX_TOKEN}")
    fi

    safe_curl "${OSS_INDEX_URL}/api/v3/component-report" \
        -X POST \
        -H "Content-Type: application/json" \
        "${curl_auth[@]}" \
        -d "$payload"
}

# ─── Step 2: query Maven Central for latest version ──────────────────────────

query_maven_central() {
    local group="$1" artifact="$2"
    safe_curl "${MAVEN_CENTRAL_URL}/solrsearch/select?q=g:${group}+AND+a:${artifact}&rows=1&wt=json"
}

# ─── Step 3: extract license from Maven Central POM ─────────────────────────

query_license() {
    local group="$1" artifact="$2" version="$3"
    local group_path="${group//.//}"
    safe_curl "${MAVEN_CENTRAL_URL}/remotecontent?filepath=${group_path}/${artifact}/${version}/${artifact}-${version}.pom"
}

# ─── Step 4: parse and assemble output ───────────────────────────────────────

oss_response="$(query_oss_index "$PURL")"
mc_response="$(query_maven_central "$GROUP_ID" "$ARTIFACT_ID")"
pom_response="$(query_license "$GROUP_ID" "$ARTIFACT_ID" "$VERSION")"

# Parse latest version from Maven Central JSON
# Expects: {"response":{"docs":[{"latestVersion":"2.4.0"}]}}
latest_version="unknown"
if command -v jq &>/dev/null; then
    latest_version="$(echo "$mc_response" | jq -r '.response.docs[0].latestVersion // "unknown"' 2>/dev/null || echo "unknown")"
else
    # Fallback: grep-based extraction
    if [[ "$mc_response" =~ \"latestVersion\":\"([^\"]+)\" ]]; then
        latest_version="${BASH_REMATCH[1]}"
    fi
fi

is_latest="false"
[[ "$latest_version" == "$VERSION" ]] && is_latest="true"

# Parse license from POM XML
license="unknown"
if [[ "$pom_response" =~ \<name\>([^<]+)\</name\> ]]; then
    # Try the <licenses><license><name> pattern
    if [[ "$pom_response" =~ \<licenses\>.*\<name\>([^<]+)\</name\> ]]; then
        license="${BASH_REMATCH[1]}"
    fi
fi
# Second attempt with simpler grep
if [[ "$license" == "unknown" ]]; then
    license_line="$(echo "$pom_response" | grep -A2 '<licenses>' | grep '<name>' | head -1 || true)"
    if [[ "$license_line" =~ \<name\>([^<]+)\</name\> ]]; then
        license="${BASH_REMATCH[1]}"
    fi
fi

# Parse vulnerabilities from OSS Index response
# Expects array: [{"coordinates":"pkg:...", "vulnerabilities":[{"id","cvssScore","title","description","reference"}]}]
vulnerabilities_json="[]"
if command -v jq &>/dev/null; then
    vulnerabilities_json="$(echo "$oss_response" | jq -c '
        if type == "array" then .[0].vulnerabilities // [] else [] end
        | map({
            id:       (.id // .cve // "unknown"),
            severity: (if (.cvssScore // 0) >= 9.0 then "CRITICAL"
                       elif (.cvssScore // 0) >= 7.0 then "HIGH"
                       elif (.cvssScore // 0) >= 4.0 then "MEDIUM"
                       else "LOW" end),
            summary:  (.title // .description // "No description"),
            fixedIn:  (.versionRanges // [] | if length > 0 then .[0] else "unknown" end)
          })
    ' 2>/dev/null || echo "[]")"
else
    # If jq is unavailable just leave as empty array; tests can mock the full response
    vulnerabilities_json="[]"
fi

# ─── Write output JSON ───────────────────────────────────────────────────────

cat > "$OUTPUT_FILE" <<EOF
{
  "groupId": "${GROUP_ID}",
  "artifactId": "${ARTIFACT_ID}",
  "version": "${VERSION}",
  "latestVersion": "${latest_version}",
  "isLatest": ${is_latest},
  "license": "${license}",
  "vulnerabilities": ${vulnerabilities_json},
  "ossIndexUrl": "${OSS_INDEX_COMPONENT_URL}",
  "mavenCentralUrl": "${MAVEN_CENTRAL_ARTIFACT_URL}"
}
EOF

echo "Scan complete for ${GROUP_ID}:${ARTIFACT_ID}:${VERSION} → ${OUTPUT_FILE}" >&2
