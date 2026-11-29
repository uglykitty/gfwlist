#!/bin/bash
# 将已跟踪文件的改动和已暂存的新文件修订到当前配置分支的唯一配置提交。
set -euo pipefail

cd "$(dirname "$0")"
CONFIG=${CONFIG:-publish-config}
MASTER=${MASTER:-master}
config_ref="refs/heads/$CONFIG"
master_ref="refs/heads/$MASTER"

if [ "$#" -ne 0 ]; then
  echo "Usage: $0" >&2
  exit 1
fi

if [ "$config_ref" = "$master_ref" ] ||
   [ "$(git symbolic-ref -q HEAD || true)" != "$config_ref" ]; then
  echo "Error: the current branch must be $CONFIG and distinct from $MASTER" >&2
  exit 1
fi

head=$(git rev-parse HEAD)
base=$(git merge-base "$master_ref" "$head")
if [ "$(git rev-list --parents -n 1 "$head")" != "$head $base" ]; then
  echo "Error: $CONFIG must contain exactly one configuration commit above its common base with $MASTER" >&2
  exit 1
fi

if git diff --quiet HEAD; then
  echo "Error: no changes to amend" >&2
  exit 1
fi

exec git commit --amend --no-edit --all
