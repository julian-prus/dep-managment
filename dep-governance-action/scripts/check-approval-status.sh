#!/usr/bin/env bash
# check-approval-status.sh
# Polls the parent POM repository to check whether the dependency-approval PR
# for a given child PR has been merged, closed (rejected), or is still open.
# Updates the child PR commit status accordingly.
#
# Usage:
#   check-approval-status.sh <child-repo> <child-pr-number> \
#       <parent-org> <parent-repo> <child-head-sha> <child-org>
#
# Environment variables:
#   GOVERNANCE_GITHUB_TOKEN   GitHub PAT with repo access (required)
#
# Exit codes:
#   0  Always (informational script; errors are non-fatal)

set -euo pipefail

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------
CHILD_REPO="${1:?Usage: $0 <child-repo> <child-pr-number> <parent-org> <parent-repo> <child-head-sha> <child-org>}"
CHILD_PR_NUMBER="${2:?child-pr-number required}"
PARENT_ORG="${3:?parent-org required}"
PARENT_REPO="${4:?parent-repo required}"
CHILD_HEAD_SHA="${5:?child-head-sha required}"
CHILD_ORG="${6:?child-org required}"

GITHUB_TOKEN="${GOVERNANCE_GITHUB_TOKEN:?GOVERNANCE_GITHUB_TOKEN environment variable must be set}"
API_BASE="https://api.github.com"
BRANCH_PATTERN="deps/add-${CHILD_REPO}-pr-${CHILD_PR_NUMBER}-"

# ---------------------------------------------------------------------------
# Helper: GitHub API call
# ---------------------------------------------------------------------------
github_api() {
  local method="$1"
  local path="$2"
  local data="${3:-}"

  local curl_args=(
    -s -f
    -H "Authorization: Bearer ${GITHUB_TOKEN}"
    -H "Accept: application/vnd.github+json"
    -H "X-GitHub-Api-Version: 2022-11-28"
    -X "${method}"
    "${API_BASE}${path}"
  )

  if [[ -n "${data}" ]]; then
    curl_args+=(-H "Content-Type: application/json" -d "${data}")
  fi

  curl "${curl_args[@]}" || true
}

# ---------------------------------------------------------------------------
# Helper: Update commit status on child repo
# ---------------------------------------------------------------------------
update_commit_status() {
  local state="$1"
  local description="$2"
  local target_url="${3:-}"

  local payload
  payload=$(jq -n \
    --arg state "${state}" \
    --arg description "${description}" \
    --arg context "dep-governance/approval" \
    --arg url "${target_url}" \
    '{state: $state, description: $description, context: $context, target_url: $url}')

  github_api POST "/repos/${CHILD_ORG}/${CHILD_REPO}/statuses/${CHILD_HEAD_SHA}" "${payload}" > /dev/null
  echo "Updated commit status to '${state}': ${description}"
}

# ---------------------------------------------------------------------------
# Helper: Post comment on child PR
# ---------------------------------------------------------------------------
post_child_pr_comment() {
  local body="$1"
  local payload
  payload=$(jq -n --arg body "${body}" '{body: $body}')
  github_api POST "/repos/${CHILD_ORG}/${CHILD_REPO}/issues/${CHILD_PR_NUMBER}/comments" "${payload}" > /dev/null
  echo "Posted comment on child PR #${CHILD_PR_NUMBER}"
}

# ---------------------------------------------------------------------------
# Main: Search parent repo for matching dependency-approval PRs
# ---------------------------------------------------------------------------
echo "Checking approval status for ${CHILD_ORG}/${CHILD_REPO} PR #${CHILD_PR_NUMBER} ..."
echo "Searching for branch pattern: ${BRANCH_PATTERN}"

# Search for PRs (open + closed) whose head branch matches our pattern
SEARCH_RESPONSE=$(github_api GET \
  "/repos/${PARENT_ORG}/${PARENT_REPO}/pulls?state=all&per_page=100&sort=updated&direction=desc" \
  || echo '[]')

if [[ -z "${SEARCH_RESPONSE}" ]] || [[ "${SEARCH_RESPONSE}" == "[]" ]]; then
  echo "No PRs found on ${PARENT_ORG}/${PARENT_REPO}. Status remains pending."
  exit 0
fi

# Filter PRs whose head.ref starts with our branch pattern
MATCHING_PR=$(echo "${SEARCH_RESPONSE}" | jq -c \
  --arg pattern "${BRANCH_PATTERN}" \
  '[.[] | select(.head.ref | startswith($pattern))] | sort_by(.updated_at) | reverse | .[0]' \
  2>/dev/null || echo 'null')

if [[ "${MATCHING_PR}" == "null" ]] || [[ -z "${MATCHING_PR}" ]]; then
  echo "No matching parent POM PR found for branch pattern '${BRANCH_PATTERN}'."
  echo "Status remains pending."
  exit 0
fi

PR_NUMBER=$(echo "${MATCHING_PR}" | jq -r '.number')
PR_STATE=$(echo "${MATCHING_PR}" | jq -r '.state')
PR_MERGED=$(echo "${MATCHING_PR}" | jq -r '.merged_at // "null"')
PR_URL=$(echo "${MATCHING_PR}" | jq -r '.html_url')

echo "Found parent POM PR #${PR_NUMBER} — state: ${PR_STATE}, merged_at: ${PR_MERGED}"

# ---------------------------------------------------------------------------
# Decision: update child status based on parent PR state
# ---------------------------------------------------------------------------
if [[ "${PR_MERGED}" != "null" ]]; then
  # PR was merged — unblock the child PR
  echo "Parent POM PR #${PR_NUMBER} has been merged. Unblocking child PR..."
  update_commit_status "success" \
    "Dependencies approved in ${PARENT_ORG}/${PARENT_REPO}#${PR_NUMBER}" \
    "${PR_URL}"
  post_child_pr_comment \
    "✅ Dependencies approved in ${PARENT_ORG}/${PARENT_REPO}#${PR_NUMBER}. This PR is now unblocked."

elif [[ "${PR_STATE}" == "closed" ]]; then
  # PR was closed without merging — rejected
  echo "Parent POM PR #${PR_NUMBER} was closed/rejected."
  update_commit_status "failure" \
    "Dependency request rejected in ${PARENT_ORG}/${PARENT_REPO}#${PR_NUMBER}" \
    "${PR_URL}"
  post_child_pr_comment \
    "❌ The dependency approval request (${PARENT_ORG}/${PARENT_REPO}#${PR_NUMBER}) was rejected. Please review the feedback on the parent POM PR and either remove the dependency or open a new approval request."

else
  # PR is still open — still pending
  echo "Parent POM PR #${PR_NUMBER} is still open. Status remains pending."
fi

exit 0
