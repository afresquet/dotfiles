#!/usr/bin/env bash
# Never rewrite a topic branch, even when it tracks main.
head=$(git rev-parse --verify HEAD) || exit 0
[ "$(git symbolic-ref --quiet HEAD)" = refs/heads/main ] || exit 0
git_dir=$(git rev-parse --absolute-git-dir 2>/dev/null) || exit 0

for state in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply; do
  if [ -e "$git_dir/$state" ]; then
    echo "skipped: a $state is in progress"
    exit 0
  fi
done

upstream=$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null) || {
  echo "skipped: current branch has no upstream"
  exit 0
}
if [ "$upstream" != "origin/main" ]; then
  echo "skipped: main does not track origin/main"
  exit 0
fi
# Fetch public GitHub remotes over HTTPS so no SSH key or agent is needed.
url=$(git remote get-url origin)
case "$url" in
  git@github.com:*) url="https://github.com/${url#git@github.com:}" ;;
  ssh://git@github.com/*) url="https://github.com/${url#ssh://git@github.com/}" ;;
esac

if ! git fetch --quiet "$url" "+refs/heads/main:refs/remotes/origin/main"; then
  echo "skipped: fetch failed"
  exit 0
fi

# The user may have switched branches or started editing during fetch.
tip=$(git rev-parse refs/remotes/origin/main)
[ "$(git symbolic-ref --quiet HEAD)" = refs/heads/main ] || exit 0
[ "$(git rev-parse HEAD)" = "$head" ] || exit 0
if git merge-base --is-ancestor "$tip" "$head"; then
  exit 0
fi
if ! git merge-base --is-ancestor "$head" "$tip"; then
  echo "skipped: main diverged from origin/main"
  exit 0
fi
if [ -n "$(git status --porcelain)" ]; then
  echo "skipped: working tree has changes"
  exit 0
fi
git merge --ff-only --quiet "$tip"
