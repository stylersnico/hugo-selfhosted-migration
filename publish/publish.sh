#!/bin/bash
# Build a Hugo site from a Git repository and publish it, with an atomic switch. Run by hugo-publish.timer.
#   public   published articles only
#   review   the same plus drafts and scheduled articles, not indexed (optional, REVIEW_DIR)
# Any failure leaves the online version untouched and the systemd unit failed, so your monitoring can see it.
# Usage: publish.sh [force]     Settings: /etc/hugo-publish.conf, or the file named by CONF.
set -euo pipefail
# settings come from the file only: a HOST left in the environment would send the site elsewhere
unset REPO_URL BRANCH STATE HUGO PAGEFIND HOST OWNER PUBLIC_DIR REVIEW_DIR REVIEW_URL MIN_PAGES KEEP BUILD_USER OFFLINE_ALERT
# shellcheck source=/dev/null
. "${CONF:-/etc/hugo-publish.conf}"
: "${REPO_URL:?}" "${BRANCH:=main}" "${STATE:=/var/lib/hugo-publish}" "${HUGO:=hugo}" "${PAGEFIND:=}" "${HOST:=}" "${OWNER:=}"
: "${PUBLIC_DIR:?}" "${REVIEW_DIR:=}" "${REVIEW_URL:=}" "${MIN_PAGES:=1}" "${KEEP:=3}" "${BUILD_USER:=}" "${OFFLINE_ALERT:=360}"
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10)
FORCE=${1:-}; SRC=$STATE/src
umask 022; mkdir -p "$STATE"
exec 9>"$STATE/lock"; flock -n 9 || { echo "already running"; exit 0; }

on_web(){ if [ -n "$HOST" ]; then "${SSH[@]}" "$HOST" "$1"; else bash -c "$1"; fi; }

[ -d "$SRC/.git" ] || git clone -q --branch "$BRANCH" "$REPO_URL" "$SRC"
# repository unreachable: go on with the last known version, so that scheduled articles still come out. It is an error only
# after OFFLINE_ALERT minutes: the Git server is allowed to restart
offline=0
if timeout 300 git -C "$SRC" fetch -q origin "$BRANCH"; then touch "$STATE/fetched"; git -C "$SRC" checkout -q --detach FETCH_HEAD
else echo "repository unreachable, building the last known version"
  [ -n "$(find "$STATE/fetched" -mmin "-$OFFLINE_ALERT" 2>/dev/null)" ] || offline=1; fi
commit=$(git -C "$SRC" rev-parse --short HEAD)

build(){   # name, folder on the web server, Hugo options...
  local name=$1 dest=$2 work=$STATE/$1 pages release; shift 2
  local run=(env "HOME=$work/home" "HUGO_RESOURCEDIR=$work/resources")
  mkdir -p "$work"; rm -rf "$work/new"; mkdir -p "$work/new" "$work/home" "$work/resources" "$work/cache"
  if [ -n "$BUILD_USER" ]; then
    chown "$BUILD_USER" "$work/new" "$work/home" "$work/resources" "$work/cache"
    run=(runuser -u "$BUILD_USER" -- "${run[@]}")
  fi
  "${run[@]}" "$HUGO" --source "$SRC" --destination "$work/new" --cacheDir "$work/cache" --logLevel error --noBuildLock --quiet "$@" \
    || { echo "$name: build failed, nothing published"; return 1; }
  pages=$(find "$work/new" -name index.html | wc -l)
  [ "$pages" -ge "$MIN_PAGES" ] && [ -s "$work/new/index.html" ] || { echo "$name: only $pages pages, nothing published"; return 1; }
  # the settings of the review site must never reach the public one, nor the opposite
  if grep -qx 'Disallow: /' "$work/new/robots.txt" 2>/dev/null; then [ "$name" = review ]; else [ "$name" = public ]; fi \
    || { echo "$name: robots.txt does not match, see params.preview in the README"; return 1; }
  if [ "$FORCE" != force ] && [ -d "$work/current" ] && diff -rq "$work/new" "$work/current" >/dev/null; then
    echo "$name: no change ($commit)"; rm -rf "$work/new"; return 0
  fi
  rm -rf "$work/send"; cp -a "$work/new" "$work/send"
  if [ -n "$PAGEFIND" ]; then "$PAGEFIND" --site "$work/send" --quiet || { echo "$name: search index failed"; return 1; }; fi
  release=$(date +%Y%m%d-%H%M%S)
  local previous   # the real folder: recent versions of rsync refuse some symbolic links
  previous=$(on_web "mkdir -p '$dest/releases' && { [ ! -e '$dest/current' ] || readlink -f '$dest/current'; }") || return 1
  # shellcheck disable=SC2054
  local options=(-rlt --delete --chmod=D755,F644)
  [ -z "$previous" ] || options+=("--link-dest=$previous/")
  [ -z "$OWNER" ] || options+=(-og "--chown=$OWNER")
  [ -z "$HOST" ] || options+=(-e "${SSH[*]}")
  rsync "${options[@]}" "$work/send/" "${HOST:+$HOST:}$dest/releases/$release/" \
    || { echo "$name: sending failed, nothing published"; on_web "rm -rf '$dest/releases/$release'"; return 1; }
  # "mv -T" replaces the link in one step: no visitor sees a half copied site
  on_web "set -e; cd '$dest'; ln -sfn releases/$release .new; mv -T .new current; ls -1d releases/2* | head -n -$KEEP | xargs -r rm -rf" || return 1
  rm -rf "$work/current" "$work/send"; mv "$work/new" "$work/current"
  echo "$name: published $release ($pages pages, $commit)"
}

# no "|| exit" here: it would turn off "set -e" inside build, and a full disk would publish half a site
build public "$PUBLIC_DIR"
if [ -n "$REVIEW_DIR" ]; then
  export HUGO_PARAMS_PREVIEW=true
  build review "$REVIEW_DIR" --buildDrafts --buildFuture --baseURL "${REVIEW_URL:?}"
fi
exit $offline
