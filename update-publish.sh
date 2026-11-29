#!/bin/bash
# 修订配置、同步官方 master 并生成本地 publish。
set -euo pipefail

cd "$(dirname "$0")"

push=0
case "$#:${1:-}" in
  0:) ;;
  1:--push) push=1 ;;
  *) echo "Usage: $0 [--push]" >&2; exit 1 ;;
esac

CONFIG=${CONFIG:-publish-config}
MASTER=${MASTER:-master}
PUBLISH=${PUBLISH:-publish}
config_ref="refs/heads/$CONFIG"
master_ref="refs/heads/$MASTER"
publish_ref="refs/heads/$PUBLISH"
if [ "$config_ref" = "$master_ref" ] ||
   [ "$(git symbolic-ref -q HEAD || true)" != "refs/heads/$CONFIG" ]; then
  echo "Error: the current branch must be $CONFIG and distinct from $MASTER" >&2
  exit 1
fi

if [ "$publish_ref" = "$config_ref" ] || [ "$publish_ref" = "$master_ref" ]; then
  echo "Error: config, master and publish must be distinct branches" >&2
  exit 1
fi

for operation in rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD sequencer; do
  if [ -e "$(git rev-parse --git-path "$operation")" ]; then
    echo "Error: finish the current Git operation before updating publish" >&2
    exit 1
  fi
done

for branch_ref in "$master_ref" "$publish_ref"; do
  if [ -n "$(git for-each-ref --format='%(worktreepath)' "$branch_ref")" ]; then
    echo "Error: $branch_ref is checked out in another worktree" >&2
    exit 1
  fi
done

if [ "$push" = 1 ]; then
  remote_heads=$(git ls-remote --heads origin "$config_ref" "$publish_ref")
  expected_config=$(awk -v ref="$config_ref" '$2 == ref { print $1 }' <<< "$remote_heads")
  expected_publish=$(awk -v ref="$publish_ref" '$2 == ref { print $1 }' <<< "$remote_heads")
fi

old_master=$(git rev-parse --verify "$master_ref")
old_config=$(git rev-parse --verify "$config_ref")
old_publish=$(git rev-parse --verify "$publish_ref")
changes=$(git stash create "Before update-publish")
backup="refs/heads/backup/update-publish-$(date -u +%Y%m%dT%H%M%SZ)-$$"
git update-ref --stdin <<EOF
create $backup/master $old_master
create $backup/config $old_config
create $backup/publish $old_publish
EOF

rollback() {
  if [ -d "$(git rev-parse --git-path rebase-merge)" ] ||
     [ -d "$(git rev-parse --git-path rebase-apply)" ]; then
    git rebase --abort || return
  fi
  [ "$(git symbolic-ref -q HEAD || true)" = "$config_ref" ] || return 1
  git reset --hard "$backup/config" || return
  git update-ref --stdin <<EOF
update $master_ref $old_master
update $publish_ref $old_publish
EOF
  [ "$?" = 0 ] || return 1
  if [ -n "$changes" ]; then
    git stash apply --index "$changes" || return
  fi
}

finish() {
  local result=$?
  if [ "$result" -ne 0 ]; then
    if rollback; then
      echo "Update failed. Local branches and tracked changes restored. Backups kept at ${backup#refs/heads/}/" >&2
    else
      echo "Update failed and rollback was incomplete. Backups kept at ${backup#refs/heads/}/" >&2
      if [ -n "$changes" ]; then
        echo "Original index and tracked changes snapshot: $changes" >&2
      fi
    fi
    return "$result"
  fi
  git update-ref --stdin <<EOF
delete $backup/master $old_master
delete $backup/config $old_config
delete $backup/publish $old_publish
EOF
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

./amend-publish-config.sh
./sync-upstream-master.sh
./build-publish-from-config.sh

if [ "$push" = 1 ]; then
  git push --atomic \
    --force-with-lease="$config_ref:$expected_config" \
    --force-with-lease="$publish_ref:$expected_publish" \
    origin "$config_ref:$config_ref" "$publish_ref:$publish_ref"
fi
