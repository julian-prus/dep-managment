#!/usr/bin/env bash
# extract-deps.sh
# Resolves all dependencies for a Maven project and classifies each as direct or transitive.
#
# Usage:
#   extract-deps.sh <project-dir> [output-file] [dep-tree-file]
#
# Arguments:
#   project-dir    Path to the Maven project root (must contain pom.xml).
#   output-file    Path for the output file (default: deps-extracted.txt).
#   dep-tree-file  Pre-generated dependency:tree output (skip mvn call, used in tests).
#
# Output format (one dependency per line):
#   groupId:artifactId:version:scope:direct|transitive
#
# Exit codes:
#   0  Success
#   1  Missing arguments or project directory not found
#   2  Maven execution failed

set -euo pipefail

# ─── Arguments ────────────────────────────────────────────────────────────────

PROJECT_DIR="${1:?Error: project-dir is required. Usage: extract-deps.sh <project-dir> [output-file] [dep-tree-file]}"
OUTPUT_FILE="${2:-deps-extracted.txt}"
DEP_TREE_INPUT="${3:-}"

if [[ ! -d "$PROJECT_DIR" ]]; then
    echo "Error: project directory not found: $PROJECT_DIR" >&2
    exit 1
fi

# ─── Maven invocation (skipped when a pre-built tree file is supplied) ────────

TREE_FILE="$(mktemp /tmp/dep-tree-XXXXXX.txt)"
trap 'rm -f "$TREE_FILE"' EXIT

if [[ -n "$DEP_TREE_INPUT" ]]; then
    cp "$DEP_TREE_INPUT" "$TREE_FILE"
else
    echo "Resolving dependency tree for $PROJECT_DIR ..." >&2
    mvn -f "$PROJECT_DIR/pom.xml" \
        dependency:tree \
        -DoutputType=text \
        "-DoutputFile=$TREE_FILE" \
        -q || { echo "Error: mvn dependency:tree failed" >&2; exit 2; }
fi

# ─── Parser ───────────────────────────────────────────────────────────────────
# Maven dependency:tree text output format:
#
#   [INFO] com.example:service-a:jar:1.0.0
#   [INFO] +- org.slf4j:slf4j-api:jar:1.7.36:compile
#   [INFO] |  \- ch.qos.logback:logback-classic:jar:1.2.11:compile
#   [INFO] \- com.fasterxml.jackson.core:jackson-databind:jar:2.13.3:compile
#   [INFO]    +- com.fasterxml.jackson.core:jackson-annotations:jar:2.13.3:compile
#
# Depth detection:
#   - Strip the "[INFO] " prefix (7 chars).
#   - The remaining prefix before the first `+- ` or `\- ` token indicates depth.
#   - Empty prefix → project root (skip).
#   - Prefix contains only `+- ` or `\- ` (3 chars) → direct dependency (depth 1).
#   - Longer prefix (pipes, spaces) → transitive dependency (depth > 1).

parse_dep_tree() {
    local tree_file="$1"
    declare -A seen

    while IFS= read -r raw_line; do
        # Strip [INFO] prefix if present (handles both raw mvn output and plain text fixtures)
        local line="${raw_line#\[INFO\] }"

        # Skip lines that don't contain a dependency marker
        if [[ ! "$line" =~ [+\\][-][[:space:]] ]]; then
            continue
        fi

        # Extract the prefix (everything before the +- or \- token)
        local prefix="${line%%[+\\]-*}"
        # The token itself and the coordinate follow
        local coord_part="${line#*[+\\]- }"
        # Remove trailing annotations like "(version managed ...)" or "(omitted for ...)"
        coord_part="${coord_part%% \(*}"
        coord_part="$(echo "$coord_part" | tr -d '[:space:]')"

        # Coordinates: groupId:artifactId:packaging:version:scope
        # (sometimes packaging is absent for BOMs: groupId:artifactId:version:scope)
        local groupId artifactId version scope dep_type
        IFS=: read -r groupId artifactId rest1 rest2 rest3 <<< "$coord_part"

        # Determine if packaging field is present (5-field vs 4-field format)
        if [[ -n "$rest3" ]]; then
            # 5-field: groupId:artifactId:packaging:version:scope
            version="$rest2"
            scope="$rest3"
        elif [[ -n "$rest2" ]]; then
            # 4-field: groupId:artifactId:version:scope
            version="$rest1"
            scope="$rest2"
        else
            # Incomplete line — skip
            continue
        fi

        # Classify depth: prefix is empty or only whitespace for root;
        # prefix length of 0 after trimming tree chars → direct; longer → transitive.
        local stripped_prefix
        stripped_prefix="$(echo "$prefix" | tr -d '| \t')"
        if [[ -z "$stripped_prefix" ]]; then
            dep_type="direct"
        else
            dep_type="transitive"
        fi

        local key="${groupId}:${artifactId}:${version}:${scope}"
        if [[ -z "${seen[$key]+_}" ]]; then
            seen[$key]="$dep_type"
            printf '%s:%s:%s:%s:%s\n' "$groupId" "$artifactId" "$version" "$scope" "$dep_type"
        fi
    done < "$tree_file"
}

# ─── Output ───────────────────────────────────────────────────────────────────

parse_dep_tree "$TREE_FILE" | sort > "$OUTPUT_FILE"

dep_count="$(wc -l < "$OUTPUT_FILE" | tr -d ' ')"
echo "Extracted ${dep_count} dependencies to ${OUTPUT_FILE}" >&2
