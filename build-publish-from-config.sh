#!/bin/bash
# 从本地 publish-config 的已提交内容生成 publish。
set -euo pipefail

cd "$(dirname "$0")"
root=$(pwd)
MASTER=${MASTER:-master}
PUBLISH=${PUBLISH:-publish}
MSG="gfwlist + custom rules"

if [ "$#" -ne 0 ]; then
  echo "Usage: $0" >&2
  exit 1
fi

for cmd in date file git openssl perl; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "Error: You must have $cmd command installed!"; exit 1; }
done
[ -f apollyon/addChecksum.pl ] || git submodule update --init apollyon

publish_ref="refs/heads/$PUBLISH"
old_publish=$(git rev-parse -q --verify "$publish_ref" || true)
current_branch=$(git symbolic-ref -q HEAD || true)
if [ "$current_branch" = "$publish_ref" ]; then
  git diff --quiet HEAD || { echo "Error: working tree is dirty" >&2; exit 1; }
fi

config_ref="refs/heads/${CONFIG:-publish-config}"
if [ "$config_ref" = "$publish_ref" ]; then
  echo "Error: config and publish must be different branches" >&2
  exit 1
fi
config_commit=$(git rev-parse --verify "$config_ref^{commit}")
BASE=$(git merge-base "refs/heads/$MASTER" "$config_commit")

work=$(mktemp -d)
cleanup() { git -C "$root" worktree remove --force "$work/wt" 2>/dev/null || true; rm -rf "$work"; }
trap cleanup EXIT

git worktree add -q --detach "$work/wt" "$config_commit"
cd "$work/wt"

[ -f custom-domains.txt ] || { echo "Error: custom-domains.txt not found" >&2; exit 1; }

# 合并自定义规则：跳过已存在的，仿照 list.txt 的分段格式包在 Custom List Start/End 之间，插在 EOF 注释行之前
grep -v '^[[:space:]]*$' custom-domains.txt | grep -v '^!' > "$work/rules" || true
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

# 与 workflow 相同：更新日期/checksum（在副本上做，不污染 list.txt）并转 base64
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

# 内容和父提交一致时复用旧的生成提交。
git add list.txt gfwlist.txt
publish_tree=$(git write-tree)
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
