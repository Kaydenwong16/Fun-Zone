#!/usr/bin/env bash
# Push main to a project's GitHub repos, with the commit author matching each account.
#
# Copy this file to <project>/scripts/push-all.sh and edit the CONFIG block only.
#
#   regular:  PRIMARY_REGULAR    primary account's main repo     author: primary (as committed)
#             SECONDARY_REGULAR  secondary account's main repo   author: secondary (rewritten copy)
#   backup:   PRIMARY_BACKUP     primary account's backup repo   author: primary (as committed)
#             SECONDARY_BACKUP   secondary account's backup repo author: secondary (rewritten copy)
#
# The secondary copy changes only name/email (dates and messages kept), so the rewrite gives the
# same result every run and later pushes are plain fast-forwards.
#
# Usage:  scripts/push-all.sh           the two main repos (default)
#         scripts/push-all.sh backup    the two backup repos
#         scripts/push-all.sh all       all four
#         add --force only after a history rewrite (first push to an existing repo)
set -euo pipefail

# ---- CONFIG ---------------------------------------------------------------
BRANCH=main
PRIMARY_USER=Kaydenwong16          # gh login of the primary account (local commits are authored by it)
SECONDARY_USER=kenwongr1           # gh login of the secondary account
SECONDARY_EMAIL=kenwongr1@users.noreply.github.com
# git remote names
PRIMARY_REGULAR=origin
PRIMARY_BACKUP=backup
SECONDARY_REGULAR=kenwongr1-origin
SECONDARY_BACKUP=kenwongr1-backup
# ---------------------------------------------------------------------------

TARGET=regular
FORCE=""
for arg in "$@"; do
  case "$arg" in
    regular|backup|all) TARGET=$arg ;;
    --force) FORCE="--force" ;;
    *) echo "Unknown argument: $arg (use regular, backup, all, --force)" >&2; exit 2 ;;
  esac
done

case "$TARGET" in
  regular) P_REMOTES=("$PRIMARY_REGULAR");                   S_REMOTES=("$SECONDARY_REGULAR") ;;
  backup)  P_REMOTES=("$PRIMARY_BACKUP");                    S_REMOTES=("$SECONDARY_BACKUP") ;;
  all)     P_REMOTES=("$PRIMARY_REGULAR" "$PRIMARY_BACKUP"); S_REMOTES=("$SECONDARY_REGULAR" "$SECONDARY_BACKUP") ;;
esac

cd "$(git rev-parse --show-toplevel)"
ROOT=$PWD

# Each account pushes with its own gh login, whichever gh account is active.
cred() { echo "!f() { echo username=x-access-token; echo password=\$(gh auth token -u $1); }; f"; }

# Push with retries: github.com sometimes drops connections (SSL_ERROR_SYSCALL).
push_as() {
  local user=$1 dir=$2 url=$3 n
  for n in 1 2 3 4; do
    if out=$(git -C "$dir" -c credential.helper= -c "credential.helper=$(cred "$user")" \
               push $FORCE "$url" "$BRANCH:$BRANCH" 2>&1); then
      echo "$out" | grep -vE '^remote: *$' | sed 's/^/   /'; return 0
    fi
    if echo "$out" | grep -qE 'rejected|non-fast-forward|fetch first'; then
      echo "$out" | sed 's/^/   /' >&2
      echo "   Rejected: the remote history differs. Re-run with --force only after a history rewrite." >&2
      return 1
    fi
    echo "   network error, retry $n..." >&2; sleep $((n * 3))
  done
  echo "$out" >&2; return 1
}

echo "Pushing to $TARGET repos"
for R in "${P_REMOTES[@]}"; do
  echo "→ $R ($PRIMARY_USER)"
  push_as "$PRIMARY_USER" "$ROOT" "$(git remote get-url --push "$R")"
done

echo "→ rewriting author to $SECONDARY_USER for: ${S_REMOTES[*]}"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
git clone -q --bare --single-branch -b "$BRANCH" . "$TMP/repo.git"
FILTER_BRANCH_SQUELCH_WARNING=1 git -C "$TMP/repo.git" filter-branch -f --env-filter "
  export GIT_AUTHOR_NAME='$SECONDARY_USER' GIT_AUTHOR_EMAIL='$SECONDARY_EMAIL'
  export GIT_COMMITTER_NAME='$SECONDARY_USER' GIT_COMMITTER_EMAIL='$SECONDARY_EMAIL'
" -- "$BRANCH" >/dev/null 2>&1
for R in "${S_REMOTES[@]}"; do
  echo "→ $R ($SECONDARY_USER)"
  push_as "$SECONDARY_USER" "$TMP/repo.git" "$(git remote get-url --push "$R")"
done

# Keep local remote-tracking refs in step with what was pushed.
for R in "${P_REMOTES[@]}"; do
  git -c credential.helper= -c "credential.helper=$(cred "$PRIMARY_USER")" fetch -q "$R" 2>/dev/null || true
done
echo "✓ $TARGET repos updated"
