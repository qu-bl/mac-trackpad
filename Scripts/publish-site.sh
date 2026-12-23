#!/bin/sh
# Publish only the exact docs tree already on origin/main. No force pushes.
set -eu
cd "$(dirname "$0")/.."
remote=origin
if [ "$(git branch --show-current)" != main ] || [ -n "$(git status --porcelain)" ]; then
    echo '请在工作区干净且已提交的 main 分支上发布。' >&2
    exit 1
fi
git fetch --no-tags "$remote" refs/heads/main
main=$(git rev-parse FETCH_HEAD)
test "$(git rev-parse HEAD)" = "$main" || {
    echo '本地提交与远端 main 不一致。请先同步。' >&2; exit 1;
}
node Scripts/site.mjs
tree=$(git rev-parse "$main:docs")
git fetch --no-tags "$remote" refs/heads/gh-pages
current=$(git rev-parse FETCH_HEAD)
if [ "$tree" = "$(git rev-parse "$current^{tree}")" ]; then
    echo '官网内容与 main/docs 一致，无需重复发布。'
    exit 0
fi
last=$(git log -1 --format=%B "$current" | sed -n 's/^Publish website from main\/docs at \([a-f0-9]*\)$/\1/p')
if [ -z "$last" ] || ! git merge-base --is-ancestor "$last" "$main" || \
    [ "$(git rev-parse "$last:docs")" != "$(git rev-parse "$current^{tree}")" ]; then
    echo '检测到独立修改或缺少历史记录。请在完整克隆中核对 gh-pages。' >&2
    exit 1
fi
commit=$(git commit-tree "$tree" -p "$current" -m "Publish website from main/docs at $main")
git push "$remote" "$commit:refs/heads/gh-pages"
