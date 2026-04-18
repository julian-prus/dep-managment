#!/usr/bin/env bash
# generate-report.sh
# Generates a Markdown PR body for a parent POM dependency-approval PR,
# combining scan results for all new unapproved dependencies.
#
# Usage:
#   generate-report.sh <scans-dir> <child-repo> <child-pr-number> <author> [output-file]
#
# Arguments:
#   scans-dir        Directory containing one scan-<artifactId>.json per dependency
#                    (output of scan-dependency.sh).
#   child-repo       Name of the child repository (e.g. service-a).
#   child-pr-number  PR number in the child repo (e.g. 42).
#   author           GitHub username of the PR author.
#   output-file      Path for the Markdown output (default: pr-report.md).
#
# Exit codes:
#   0  Success
#   1  Missing arguments or invalid scans-dir

set -euo pipefail

# ─── Arguments ────────────────────────────────────────────────────────────────

SCANS_DIR="${1:?Error: scans-dir is required}"
CHILD_REPO="${2:?Error: child-repo is required}"
CHILD_PR="${3:?Error: child-pr-number is required}"
AUTHOR="${4:?Error: author is required}"
OUTPUT_FILE="${5:-pr-report.md}"

if [[ ! -d "$SCANS_DIR" ]]; then
    echo "Error: scans directory not found: $SCANS_DIR" >&2
    exit 1
fi

TIMESTAMP="$(date -u '+%Y-%m-%d %H:%M UTC')"

# ─── Helper: read JSON field (works with or without jq) ───────────────────────

json_field() {
    local file="$1" field="$2"
    if command -v jq &>/dev/null; then
        jq -r ".${field} // \"unknown\"" "$file" 2>/dev/null || echo "unknown"
    else
        # Fallback regex extraction for simple string fields
        local pattern="\"${field}\":[[:space:]]*\"([^\"]*)\""
        if [[ "$(cat "$file")" =~ $pattern ]]; then
            echo "${BASH_REMATCH[1]}"
        else
            echo "unknown"
        fi
    fi
}

json_bool() {
    local file="$1" field="$2"
    if command -v jq &>/dev/null; then
        jq -r ".${field} // false" "$file" 2>/dev/null || echo "false"
    else
        grep -o "\"${field}\":[[:space:]]*[a-z]*" "$file" | grep -o '[a-z]*$' || echo "false"
    fi
}

json_vuln_count() {
    local file="$1"
    if command -v jq &>/dev/null; then
        jq '.vulnerabilities | length' "$file" 2>/dev/null || echo "0"
    else
        # Count occurrences of "id": as a rough proxy
        grep -c '"id"' "$file" 2>/dev/null || echo "0"
    fi
}

json_vuln_severity_summary() {
    local file="$1"
    if command -v jq &>/dev/null; then
        jq -r '
            .vulnerabilities
            | if length == 0 then "None ✅"
              else
                (group_by(.severity)
                 | map("\(length) \(.[0].severity)")
                 | join(", "))
              end
        ' "$file" 2>/dev/null || echo "unknown"
    else
        local count
        count="$(json_vuln_count "$file")"
        if [[ "$count" -eq 0 ]]; then echo "None ✅"; else echo "${count} (see details)"; fi
    fi
}

vuln_details_block() {
    local file="$1"
    if command -v jq &>/dev/null; then
        jq -r '
            .vulnerabilities[]
            | "- **\(.id)** (\(.severity)): \(.summary). Fixed in: \(.fixedIn // "unknown")."
        ' "$file" 2>/dev/null || true
    fi
}

# ─── Build report ────────────────────────────────────────────────────────────

{
    cat <<HEADER
## 🔍 New Dependency Approval Request

**Requested by:** @${AUTHOR}
**Source:** ${CHILD_REPO}#${CHILD_PR}
**Date:** ${TIMESTAMP}

---

### Dependencies Requiring Approval

HEADER

    scan_files=("$SCANS_DIR"/scan-*.json)
    dep_index=0

    for scan_file in "${scan_files[@]}"; do
        [[ -f "$scan_file" ]] || continue
        (( dep_index++ )) || true

        g="$(json_field "$scan_file" groupId)"
        a="$(json_field "$scan_file" artifactId)"
        v="$(json_field "$scan_file" version)"
        latest="$(json_field "$scan_file" latestVersion)"
        is_latest="$(json_bool "$scan_file" isLatest)"
        license="$(json_field "$scan_file" license)"
        oss_url="$(json_field "$scan_file" ossIndexUrl)"
        mc_url="$(json_field "$scan_file" mavenCentralUrl)"
        vuln_summary="$(json_vuln_severity_summary "$scan_file")"
        vuln_count="$(json_vuln_count "$scan_file")"

        # Determine dep type from scan file name or embedded field
        dep_type="DIRECT"
        if command -v jq &>/dev/null; then
            dep_type="$(jq -r '.type // "DIRECT"' "$scan_file" 2>/dev/null || echo "DIRECT")"
        fi

        if [[ "$dep_type" == "DIRECT" ]]; then
            type_badge="⚠️ DIRECT"
        else
            type_badge="ℹ️ TRANSITIVE"
        fi

        if [[ "$is_latest" == "true" ]]; then
            latest_flag="✅ Yes"
        else
            latest_flag="❌ No (latest: ${latest})"
        fi

        cat <<DEP
#### ${dep_index}. \`${g}:${a}:${v}\` — ${type_badge}

| Field             | Value                                                         |
|-------------------|---------------------------------------------------------------|
| Requested version | ${v}                                                          |
| Latest version    | ${latest}                                                     |
| Is latest?        | ${latest_flag}                                                |
| License           | ${license}                                                    |
| Vulnerabilities   | ${vuln_summary}                                               |
| Used in           | ${CHILD_REPO} (PR #${CHILD_PR})                               |
| Maven Central     | [link](${mc_url})                                             |
| OSS Index         | [link](${oss_url})                                            |

DEP

        if [[ "$vuln_count" -gt 0 ]]; then
            cat <<VULNS
<details>
<summary>Vulnerability Details</summary>

$(vuln_details_block "$scan_file")

</details>

VULNS
        fi
    done

    cat <<FOOTER
---

### Reviewer Checklist

- [ ] Dependency is necessary and justified
- [ ] Version is acceptable (latest preferred)
- [ ] No critical/high vulnerabilities (or risk accepted and documented)
- [ ] License is compatible with org policy
- [ ] Transitive dependencies reviewed

---
*This PR was auto-generated by the dep-governance-action pipeline.*
FOOTER

} > "$OUTPUT_FILE"

echo "Report written to ${OUTPUT_FILE}" >&2
