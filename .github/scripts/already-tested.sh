#!/usr/bin/env bash
# Did this exact code already pass CI in its pull request? Writes tested=true to the step output if so.
# Merging an up-to-date PR leaves `main` with the same files that were just tested, so running again only
# holds a macOS runner. It compares the content (the git tree), not the commit. When in doubt (no PR,
# different content, the API does not answer) it writes nothing and everything runs.
# Usage: GH_TOKEN=… already-tested.sh <workflow file>
set -uo pipefail
workflow=$1 repo=$GITHUB_REPOSITORY
full() { echo "Running everything: $1"; exit 0; }
api() { gh api "$@" 2>/dev/null; }
tree=$(git rev-parse 'HEAD^{tree}') || full "cannot read the commit"
pr=$(api "repos/$repo/commits/$GITHUB_SHA/pulls" --jq '[.[] | select(.merged_at)][0].head.sha // empty') || full "the API does not answer"
[ -n "$pr" ] || full "this commit does not come from a PR"
[ "$(api "repos/$repo/git/commits/$pr" --jq .tree.sha)" = "$tree" ] || full "main is not the same as the PR"
green=$(api "repos/$repo/actions/workflows/$workflow/runs?head_sha=$pr&event=pull_request&status=success" --jq .total_count) || full "the API does not answer"
[ "${green:-0}" -ge 1 ] 2>/dev/null || full "CI is not green in the PR"
echo "Same content as the PR ($pr), which already passed CI: not running again."
echo "tested=true" >> "$GITHUB_OUTPUT"
