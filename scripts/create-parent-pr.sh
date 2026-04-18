#!/usr/bin/env bash
# create-parent-pr.sh
# Opens a dependency-approval PR on the org-parent-pom repository.
# For each unapproved dependency it:
#   1. Clones org-parent-pom (or uses an existing clone).
#   2. Creates a branch: deps/add-<child-repo>-pr-<number>-<timestamp>.
#   3. Adds each dependency to <dependencyManagement> in pom.xml.
#   4. Commits and pushes.
#   5. Opens a PR via the GitHub API with the generated report as the body.
#   6. Assigns reviewers and adds labels.
#   7. Prints the new PR URL to stdout.
#
# Usage:
#   create-parent-pr.sh <new-unapproved-deps.json> <report.md> \
#       <child-org> <child-repo> <child-pr-number> \
#       <parent-org> <parent-repo> \
#       [reviewers-csv]
#
# Environment variables:
#   GOVERNANCE_GITHUB_TOKEN   GitHub PAT / App token with repo access (required).
#   GIT_USER_NAME             Git commit author name  (default: dep-governance-bot).
#   GIT_USER_EMAIL            Git commit author email (default: bot@dep-governance).
#   PARENT_POM_CLONE_DIR      Where to clone the parent repo (default: /tmp/org-parent-pom).
#   GITHUB_API_URL            Override GitHub API base URL (default: https://api.github.com).
#
# Exit codes:
#   0  Success — PR URL printed to stdout
#   1  Missing required arguments or environment variables
#   2  Git or GitHub API error

set -euo pipefail

# ─── Arguments ────────────────────────────────────────────────────────────────

DEPS_JSON="${1:?Error: new-unapproved-deps.json is required}"
REPORT_MD="${2:?Error: report.md is required}"
CHILD_ORG="${3:?Error: child-org is required}"
CHILD_REPO="${4:?Error: child-repo is required}"
CHILD_PR="${5:?Error: child-pr-number is required}"
PARENT_ORG="${6:?Error: parent-org is required}"
PARENT_REPO="${7:?Error: parent-repo is required}"
REVIEWERS_CSV="${8:-}"

GITHUB_TOKEN="${GOVERNANCE_GITHUB_TOKEN:?Error: GOVERNANCE_GITHUB_TOKEN env var is required}"
GIT_USER_NAME="${GIT_USER_NAME:-dep-governance-bot}"
GIT_USER_EMAIL="${GIT_USER_EMAIL:-bot@dep-governance}"
CLONE_DIR="${PARENT_POM_CLONE_DIR:-/tmp/${PARENT_REPO}}"
GITHUB_API_URL="${GITHUB_API_URL:-https://api.github.com}"

for f in "$DEPS_JSON" "$REPORT_MD"; do
    if [[ ! -f "$f" ]]; then
        echo "Error: file not found: $f" >&2
        exit 1
    fi
done

# ─── Step 1: clone or update the parent POM repo ─────────────────────────────

PARENT_CLONE_URL="https://x-access-token:${GITHUB_TOKEN}@github.com/${PARENT_ORG}/${PARENT_REPO}.git"

if [[ -d "$CLONE_DIR/.git" ]]; then
    echo "Updating existing clone at $CLONE_DIR ..." >&2
    git -C "$CLONE_DIR" fetch --quiet origin
    git -C "$CLONE_DIR" checkout --quiet main
    git -C "$CLONE_DIR" reset --quiet --hard origin/main
else
    echo "Cloning ${PARENT_ORG}/${PARENT_REPO} to $CLONE_DIR ..." >&2
    rm -rf "$CLONE_DIR"
    git clone --quiet "$PARENT_CLONE_URL" "$CLONE_DIR"
fi

git -C "$CLONE_DIR" config user.name  "$GIT_USER_NAME"
git -C "$CLONE_DIR" config user.email "$GIT_USER_EMAIL"

# ─── Step 2: create branch ───────────────────────────────────────────────────

TIMESTAMP="$(date -u '+%Y%m%d%H%M%S')"
BRANCH="deps/add-${CHILD_REPO}-pr-${CHILD_PR}-${TIMESTAMP}"
git -C "$CLONE_DIR" checkout --quiet -b "$BRANCH"

echo "Created branch: $BRANCH" >&2

# ─── Step 3: insert dependencies into pom.xml ────────────────────────────────

POM_PATH="${CLONE_DIR}/pom.xml"

insert_dependency() {
    local pom="$1" group="$2" artifact="$3" version="$4"

    # Build the XML block to insert (4-space indent to match parent POM style)
    local xml_block
    xml_block="$(cat <<XML

            <!-- Added by dep-governance-bot — ${CHILD_ORG}/${CHILD_REPO}#${CHILD_PR} -->
            <dependency>
                <groupId>${group}</groupId>
                <artifactId>${artifact}</artifactId>
                <version>${version}</version>
            </dependency>
XML
)"

    # Insert just before the closing </dependencies> tag inside <dependencyManagement>
    # We use awk to insert before the last </dependencies> that is inside </dependencyManagement>
    awk -v block="$xml_block" '
        /<\/dependencies>/ && !inserted && found_mgmt {
            print block
            inserted=1
        }
        /<dependencyManagement>/ { found_mgmt=1 }
        /<\/dependencyManagement>/ { found_mgmt=0; inserted=0 }
        { print }
    ' "$pom" > "${pom}.tmp"

    mv "${pom}.tmp" "$pom"
}

# Parse deps from JSON using jq (required for create-parent-pr.sh)
if ! command -v jq &>/dev/null; then
    echo "Error: jq is required by create-parent-pr.sh" >&2
    exit 1
fi

dep_count="$(jq 'length' "$DEPS_JSON")"
echo "Inserting ${dep_count} dependencies into pom.xml ..." >&2

while IFS= read -r dep; do
    g="$(echo "$dep" | jq -r '.groupId')"
    a="$(echo "$dep" | jq -r '.artifactId')"
    v="$(echo "$dep" | jq -r '.version')"
    insert_dependency "$POM_PATH" "$g" "$a" "$v"
    echo "  + ${g}:${a}:${v}" >&2
done < <(jq -c '.[]' "$DEPS_JSON")

# ─── Step 4: commit and push ─────────────────────────────────────────────────

git -C "$CLONE_DIR" add pom.xml
git -C "$CLONE_DIR" commit --quiet -m "chore(deps): add ${dep_count} dep(s) from ${CHILD_ORG}/${CHILD_REPO}#${CHILD_PR}

Auto-generated by dep-governance-bot.
Source PR: ${CHILD_ORG}/${CHILD_REPO}#${CHILD_PR}
Branch: ${BRANCH}"

git -C "$CLONE_DIR" push --quiet origin "$BRANCH"
echo "Pushed branch $BRANCH to origin" >&2

# ─── Step 5: open PR via GitHub API ──────────────────────────────────────────

pr_body="$(cat "$REPORT_MD")"

# Escape special characters for JSON embedding
pr_body_escaped="$(echo "$pr_body" | python3 -c 'import sys,json; print(json.dumps(sys.stdin.read()))' 2>/dev/null \
    || echo "$pr_body" | sed 's/\\/\\\\/g; s/"/\\"/g; s/$/\\n/' | tr -d '\n')"

pr_payload="$(jq -n \
    --arg title "chore(deps): approve ${dep_count} dependency/dependencies from ${CHILD_REPO}#${CHILD_PR}" \
    --arg body "$pr_body" \
    --arg head "$BRANCH" \
    --arg base "main" \
    '{title: $title, body: $body, head: $head, base: $base}')"

pr_response="$(curl --silent --fail \
    -X POST \
    -H "Authorization: Bearer ${GITHUB_TOKEN}" \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "${GITHUB_API_URL}/repos/${PARENT_ORG}/${PARENT_REPO}/pulls" \
    -d "$pr_payload")" || { echo "Error: failed to create PR via GitHub API" >&2; exit 2; }

PR_NUMBER="$(echo "$pr_response" | jq -r '.number')"
PR_URL="$(echo "$pr_response"   | jq -r '.html_url')"

echo "Created PR #${PR_NUMBER}: ${PR_URL}" >&2

# ─── Step 6: add labels ──────────────────────────────────────────────────────

labels_payload='{"labels":["dependency-approval","auto-generated"]}'
curl --silent --fail \
    -X POST \
    -H "Authorization: Bearer ${GITHUB_TOKEN}" \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "${GITHUB_API_URL}/repos/${PARENT_ORG}/${PARENT_REPO}/issues/${PR_NUMBER}/labels" \
    -d "$labels_payload" > /dev/null \
    || echo "Warning: could not add labels to PR #${PR_NUMBER}" >&2

# ─── Step 7: assign reviewers ────────────────────────────────────────────────

if [[ -n "$REVIEWERS_CSV" ]]; then
    reviewers_json="$(echo "$REVIEWERS_CSV" | tr ',' '\n' | jq -R . | jq -sc '.')"
    reviewers_payload="$(jq -n --argjson r "$reviewers_json" '{reviewers: $r}')"
    curl --silent \
        -X POST \
        -H "Authorization: Bearer ${GITHUB_TOKEN}" \
        -H "Accept: application/vnd.github+json" \
        -H "X-GitHub-Api-Version: 2022-11-28" \
        "${GITHUB_API_URL}/repos/${PARENT_ORG}/${PARENT_REPO}/pulls/${PR_NUMBER}/requested_reviewers" \
        -d "$reviewers_payload" > /dev/null \
        || echo "Warning: could not assign reviewers to PR #${PR_NUMBER}" >&2
fi

# ─── Output ───────────────────────────────────────────────────────────────────

echo "$PR_URL"
