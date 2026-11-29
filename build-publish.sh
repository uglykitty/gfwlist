#!/bin/bash
# 快进本地 master，然后在临时 worktree 将 publish rebase 到 master。
# 列表冲突采用 master 版本，再合并自定义规则并重新生成订阅。
# publish 最终只领先 master 两个提交：发布配置、生成的列表。
# --push 普通推送 master，并用显式 lease 更新 publish。
#
# 用法: ./build-publish.sh [--push]
#       ./build-publish.sh --continue-rebase
# 环境变量: UPSTREAM_URL=https://github.com/gfwlist/gfwlist.git  UPSTREAM_BRANCH=master
#           REMOTE=origin  PUBLISH=publish  CUSTOM=custom-domains.txt
#           MASTER=master
# 上游直接按 URL 拉取（不添加 remote），推送到 REMOTE（自己的 fork）。
# master 只做快进，非快进由 git 拒绝并报错退出，不会强推。
set -euo pipefail

cd "$(dirname "$0")"
root=$(pwd)
UPSTREAM_URL=${UPSTREAM_URL:-https://github.com/gfwlist/gfwlist.git}
UPSTREAM_BRANCH=${UPSTREAM_BRANCH:-master}
REMOTE=${REMOTE:-origin}
PUBLISH=${PUBLISH:-publish}
CUSTOM=${CUSTOM:-custom-domains.txt}
MASTER=${MASTER:-master}
MSG="gfwlist + custom rules"

resolve_list_conflicts() {
  local base=$1
  local files=()
  local file
  for file in list.txt gfwlist.txt; do
    if [ -n "$(git ls-files --unmerged -- "$file")" ]; then
      files+=("$file")
    fi
  done
  [ "${#files[@]}" -gt 0 ] || return 1
  git restore --source="$base" --staged --worktree -- "${files[@]}"
}

if [ "$#" -eq 1 ] && [ "$1" = --continue-rebase ]; then
  rebase_head=$(git rev-parse --git-path rebase-merge/head-name)
  [ -f "$rebase_head" ] || rebase_head=$(git rev-parse --git-path rebase-apply/head-name)
  if [ ! -f "$rebase_head" ] || [ "$(cat "$rebase_head")" != "refs/heads/$PUBLISH" ]; then
    echo "Error: no rebase in progress for $PUBLISH" >&2
    exit 1
  fi
  if ! resolve_list_conflicts "refs/heads/$MASTER"; then
    echo "Error: could not resolve a list.txt or gfwlist.txt conflict" >&2
    exit 1
  fi
  exec git rebase --continue
fi

PUSH=0
for arg in "$@"; do
  case "$arg" in
    --push) PUSH=1 ;;
    *) echo "Usage: $0 [--push] | --continue-rebase"; exit 1 ;;
  esac
done

for cmd in date file git openssl perl; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "Error: You must have $cmd command installed!"; exit 1; }
done
[ -f "$CUSTOM" ] || { echo "Error: $CUSTOM not found"; exit 1; }
[ -f README-publish.md ] || { echo "Error: README-publish.md not found"; exit 1; }
[ -f apollyon/addChecksum.pl ] || git submodule update --init apollyon

# 1. 快进 master，记录 publish 初始位置和远端 lease。
publish_ref="refs/heads/$PUBLISH"
old_publish=$(git rev-parse -q --verify "$publish_ref" || true)
current_branch=$(git symbolic-ref -q HEAD || true)
if [ "$current_branch" = "$publish_ref" ]; then
  git diff --quiet HEAD || { echo "Error: working tree is dirty" >&2; exit 1; }
fi
if [ "$PUSH" = 1 ]; then
  remote_publish=$(git ls-remote --heads "$REMOTE" "$publish_ref")
  remote_publish=${remote_publish%%[[:space:]]*}
fi

git fetch -q "$UPSTREAM_URL" "$UPSTREAM_BRANCH"
UPSTREAM=$(git rev-parse FETCH_HEAD)
if ! git merge-base --is-ancestor "$UPSTREAM" "refs/heads/$MASTER" 2>/dev/null; then
  if [ "$current_branch" = "refs/heads/$MASTER" ]; then
    git merge -q --ff-only "$UPSTREAM" || { echo "Error: $MASTER cannot be fast-forwarded to upstream"; exit 1; }
  else
    git fetch -q . "$UPSTREAM:refs/heads/$MASTER" || { echo "Error: $MASTER cannot be fast-forwarded to upstream"; exit 1; }
  fi
fi
BASE=$(git rev-parse "refs/heads/$MASTER")

work=$(mktemp -d)
cleanup() { git -C "$root" worktree remove --force "$work/wt" 2>/dev/null || true; rm -rf "$work"; }
trap cleanup EXIT

git worktree add -q --detach "$work/wt" "${old_publish:-$BASE}"
cd "$work/wt"

if [ -n "$old_publish" ]; then
  rebase_action=(--merge "$BASE")
  while ! GIT_EDITOR=true git -c rerere.enabled=false -c rebase.updateRefs=false rebase "${rebase_action[@]}"; do
    if ! resolve_list_conflicts "$BASE" || [ -n "$(git ls-files --unmerged)" ]; then
      echo "Error: publish could not be rebased onto $MASTER; local $PUBLISH was not updated" >&2
      exit 1
    fi
    rebase_action=(--continue)
    if git diff --cached --quiet; then
      rebase_action=(--skip)
    fi
  done
fi

# 以 master 的完整树为准，只加入发布配置和生成的列表。
git read-tree --reset -u "$BASE"
cp -p "$root/build-publish.sh" build-publish.sh
cp "$root/README-publish.md" README-publish.md
cp "$root/$CUSTOM" custom-domains.txt
git add build-publish.sh README-publish.md custom-domains.txt
config_tree=$(git write-tree)

# 2. 合并自定义规则：跳过已存在的，仿照 list.txt 的分段格式包在 Custom List Start/End 之间，插在 EOF 注释行之前
grep -v '^[[:space:]]*$' "$root/$CUSTOM" | grep -v '^!' > "$work/rules" || true
: > "$work/new"
while IFS= read -r rule; do
  grep -qxF -- "$rule" list.txt || echo "$rule" >> "$work/new"
done < "$work/rules"
if [ -s "$work/new" ]; then
  {
    echo '!###############Custom List Start###############'
    cat "$work/new"
    echo '!################Custom List End################'
  } > "$work/block"
  mv "$work/block" "$work/new"
  eof=$(grep -n '^!-*EOF-*$' list.txt | tail -1 | cut -d: -f1 || true)
  if [ -n "$eof" ]; then
    { head -n $((eof-1)) list.txt; cat "$work/new"; tail -n +"$eof" list.txt; } > "$work/list.txt"
  else
    { cat list.txt; cat "$work/new"; } > "$work/list.txt"
  fi
  mv "$work/list.txt" list.txt
fi

# 3. 与 workflow 相同：更新日期/checksum（在副本上做，不污染 list.txt）并转 base64
cp list.txt "$work/check.txt"
# Last Modified 取 master 提交时间而非当前时间，保证无变化时结果可重复
timestamp=$(git log -1 --format=%ct "$BASE")
case "$(uname -s)" in
  Darwin)
    touch_time=$(date -u -r "$timestamp" +%Y%m%d%H%M.%S)
    TZ=UTC0 touch -t "$touch_time" "$work/check.txt"
    ;;
  *)
    touch -d "@$timestamp" "$work/check.txt"
    ;;
esac
perl "$root/apollyon/addChecksum.pl" "$work/check.txt" || { echo "Error: Failed to update checksum"; exit 1; }
if [ "$(file -b "$work/check.txt" | grep -o "ASCII text")" != "ASCII text" ]; then
  echo "Error: list.txt invalid, please make sure:"
  echo "1. there is no non-ASCII characters;"
  echo "2. configure your text editor to use unix style line break."
  exit 1
fi
openssl base64 -in "$work/check.txt" | tr -d '\r' > gfwlist.txt

# 4. 将 rebase 后的内容整理为两个提交。内容和父提交一致时复用旧提交。
git add list.txt gfwlist.txt
publish_tree=$(git write-tree)
previous_config=
if [ -n "$old_publish" ]; then
  previous_config=$(git rev-parse -q --verify "$old_publish^" || true)
fi
if [ -n "$previous_config" ] &&
   [ "$(git rev-list --parents -n 1 "$previous_config")" = "$previous_config $BASE" ] &&
   [ "$(git rev-parse "$previous_config^{tree}")" = "$config_tree" ]; then
  config_commit=$previous_config
else
  config_commit=$(git commit-tree "$config_tree" -p "$BASE" -m "Add publish build script and configuration")
fi
if [ -n "$old_publish" ] &&
   [ "$(git rev-list --parents -n 1 "$old_publish")" = "$old_publish $config_commit" ] &&
   [ "$(git rev-parse "$old_publish^{tree}")" = "$publish_tree" ]; then
  commit=$old_publish
else
  commit=$(git commit-tree "$publish_tree" -p "$config_commit" -m "$MSG")
fi

if [ "$commit" != "$old_publish" ]; then
  if [ "$current_branch" = "$publish_ref" ]; then
    git -C "$root" reset -q --keep "$commit"
  else
    git update-ref "$publish_ref" "$commit" "$old_publish"
  fi
fi
echo "$PUBLISH -> $(git rev-parse --short "$commit"): $MSG"

# 5. 发布时允许改写 publish，master 仍使用普通推送。
if [ "$PUSH" = 1 ]; then
  git push "$REMOTE" "refs/heads/$MASTER:refs/heads/$MASTER"
  git push --force-with-lease="$publish_ref:$remote_publish" "$REMOTE" "$commit:$publish_ref"
fi
