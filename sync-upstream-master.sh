#!/bin/bash
# 从官方上游同步本地 master，再将当前配置分支 rebase 到 master。
set -euo pipefail

cd "$(dirname "$0")"
UPSTREAM_URL=${UPSTREAM_URL:-https://github.com/gfwlist/gfwlist.git}
UPSTREAM_BRANCH=${UPSTREAM_BRANCH:-master}
MASTER=${MASTER:-master}
CONFIG=${CONFIG:-publish-config}
master_ref="refs/heads/$MASTER"
config_ref="refs/heads/$CONFIG"

fetch_only=0
case "$#:${1:-}" in
  0:) ;;
  1:--fetch-only) fetch_only=1 ;;
  *) echo "Usage: $0 [--fetch-only]" >&2; exit 1 ;;
esac

require_config_branch() {
  if [ "$config_ref" = "$master_ref" ] ||
     [ "$(git symbolic-ref -q HEAD || true)" != "$config_ref" ]; then
    echo "Error: rebase requires the current branch to be $CONFIG and distinct from $MASTER" >&2
    exit 1
  fi
}

if [ "$fetch_only" = 0 ]; then
  require_config_branch
fi

git fetch -q "$UPSTREAM_URL" "refs/heads/$UPSTREAM_BRANCH"
upstream=$(git rev-parse FETCH_HEAD)
if ! git merge-base --is-ancestor "$upstream" "$master_ref" 2>/dev/null; then
  if [ "$(git symbolic-ref -q HEAD || true)" = "$master_ref" ]; then
    git merge -q --ff-only "$upstream"
  else
    git fetch -q . "$upstream:$master_ref"
  fi
fi

if [ "$fetch_only" = 0 ]; then
  require_config_branch
  git -c rebase.updateRefs=false rebase "$master_ref"
fi
