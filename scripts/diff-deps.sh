#!/usr/bin/env bash
# diff-deps.sh
# Computes the set of dependencies introduced in a PR branch that are not yet
# declared in the parent POM's <dependencyManagement> section.
#
# Usage:
#   diff-deps.sh <deps-pr.txt> <deps-base.txt> <parent-pom.xml> [output-file]
#
# Arguments:
#   deps-pr.txt     Output of extract-deps.sh for the PR branch.
#   deps-base.txt   Output of extract-deps.sh for the base branch.
#   parent-pom.xml  The org-parent-pom pom.xml to check against.
#   output-file     Path for the JSON output (default: new-unapproved-deps.json).
#
# Output:
#   JSON array written to <output-file>:
#   [
#     {
#       "groupId": "com.example",
#       "artifactId": "some-lib",
#       "version": "2.3.1",
#       "scope": "compile",
#       "type": "DIRECT",
#       "introducedIn": "<deps-pr.txt source path>"
#     },
#     ...
#   ]
#
# Exit codes:
#   0  Success (even when unapproved deps are found — check output file)
#   1  Missing/invalid arguments

set -euo pipefail

# ─── Arguments ────────────────────────────────────────────────────────────────

DEPS_PR="${1:?Error: deps-pr.txt is required}"
DEPS_BASE="${2:?Error: deps-base.txt is required}"
PARENT_POM="${3:?Error: parent-pom.xml is required}"
OUTPUT_FILE="${4:-new-unapproved-deps.json}"

for f in "$DEPS_PR" "$DEPS_BASE" "$PARENT_POM"; do
    if [[ ! -f "$f" ]]; then
        echo "Error: file not found: $f" >&2
        exit 1
    fi
done

# ─── Step 1: find deps present in PR but not in base ─────────────────────────
# Input lines: groupId:artifactId:version:scope:direct|transitive
# We compare on groupId:artifactId:version (ignore scope/type changes).

new_deps_file="$(mktemp /tmp/new-deps-XXXXXX.txt)"
trap 'rm -f "$new_deps_file"' EXIT

# Extract the coordinate prefix (first 3 colon-delimited fields) from each file
cut -d: -f1-3 "$DEPS_BASE" | sort -u > /tmp/base-coords.txt
cut -d: -f1-3 "$DEPS_PR"   | sort -u > /tmp/pr-coords.txt

# Find coords in PR but not in base
comm -23 /tmp/pr-coords.txt /tmp/base-coords.txt > /tmp/delta-coords.txt

rm -f /tmp/base-coords.txt /tmp/pr-coords.txt

# ─── Step 2: extract approved coordinates from parent POM ────────────────────
# Parse <groupId> and <artifactId> pairs inside <dependencyManagement>.

extract_parent_coords() {
    local pom="$1"
    local in_mgmt=0
    local groupId="" artifactId=""

    while IFS= read -r line; do
        # Track when we enter/leave dependencyManagement
        if [[ "$line" =~ \<dependencyManagement\> ]]; then
            in_mgmt=1
        fi
        if [[ "$line" =~ \</dependencyManagement\> ]]; then
            in_mgmt=0
        fi

        if [[ $in_mgmt -eq 1 ]]; then
            if [[ "$line" =~ \<groupId\>([^<]+)\</groupId\> ]]; then
                groupId="${BASH_REMATCH[1]}"
            fi
            if [[ "$line" =~ \<artifactId\>([^<]+)\</artifactId\> ]]; then
                artifactId="${BASH_REMATCH[1]}"
            fi
            if [[ -n "$groupId" && -n "$artifactId" ]]; then
                echo "${groupId}:${artifactId}"
                groupId=""
                artifactId=""
            fi
        fi
    done < "$pom"
}

extract_parent_coords "$PARENT_POM" | sort -u > /tmp/approved-coords.txt

# ─── Step 3: filter new deps against approved list ───────────────────────────

unapproved_count=0
json_entries=()

while IFS= read -r coord; do
    [[ -z "$coord" ]] && continue
    g="${coord%%:*}"
    rest="${coord#*:}"
    a="${rest%%:*}"
    ga="${g}:${a}"

    # Is this groupId:artifactId already in the parent POM?
    if grep -qxF "$ga" /tmp/approved-coords.txt 2>/dev/null; then
        continue
    fi

    # Find the full line in the PR deps file to get scope and type
    full_line="$(grep "^${coord}:" "$DEPS_PR" | head -1)"
    if [[ -z "$full_line" ]]; then
        # version upgrade or edge case — try without version match
        full_line="$(grep "^${g}:${a}:" "$DEPS_PR" | head -1)"
    fi

    scope="compile"
    dep_type="DIRECT"
    if [[ -n "$full_line" ]]; then
        scope="$(echo "$full_line" | cut -d: -f4)"
        raw_type="$(echo "$full_line" | cut -d: -f5)"
        dep_type="${raw_type^^}"  # uppercase: direct→DIRECT, transitive→TRANSITIVE
    fi

    version="${coord##*:}"

    json_entry="$(printf '  {\n    "groupId": "%s",\n    "artifactId": "%s",\n    "version": "%s",\n    "scope": "%s",\n    "type": "%s",\n    "introducedIn": "%s"\n  }' \
        "$g" "$a" "$version" "$scope" "$dep_type" "$DEPS_PR")"
    json_entries+=("$json_entry")
    (( unapproved_count++ )) || true
done < /tmp/delta-coords.txt

rm -f /tmp/approved-coords.txt /tmp/delta-coords.txt

# ─── Step 4: write JSON output ───────────────────────────────────────────────

{
    echo "["
    for i in "${!json_entries[@]}"; do
        if (( i < ${#json_entries[@]} - 1 )); then
            echo "${json_entries[$i]},"
        else
            echo "${json_entries[$i]}"
        fi
    done
    echo "]"
} > "$OUTPUT_FILE"

echo "Found ${unapproved_count} unapproved dependency/dependencies. Output: ${OUTPUT_FILE}" >&2
exit 0
