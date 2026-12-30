#!/bin/bash
# Update Hugo and Pagefind (x86-64 Linux), from the settings of publish.sh. Run as root on the machine that builds.
#   update-tools.sh            show the installed and latest versions, change nothing
#   update-tools.sh install    download, check the sums, build the site with both versions, then install
#   update-tools.sh back       put the previous versions back
set -euo pipefail
unset HUGO PAGEFIND STATE
# shellcheck source=/dev/null
. "${CONF:-/etc/hugo-publish.conf}"
: "${STATE:=/var/lib/hugo-publish}" "${HUGO:?full path of hugo}" "${PAGEFIND:?full path of pagefind}"
last(){ curl -fsS -m 20 -o /dev/null -w '%{redirect_url}' "https://github.com/$1/releases/latest" | sed 's#.*/v##'; }
if [ "${1:-}" = back ]; then
  for x in "$HUGO" "$PAGEFIND"; do [ ! -e "$x.previous" ] || { mv -f "$x.previous" "$x"; echo "$x: previous version back"; }; done; exit 0
fi
H0=$("$HUGO" version | sed -E 's/^hugo v([0-9.]+).*/\1/'); P0=$("$PAGEFIND" --version | sed 's/[^0-9.]//g')
H=$(last gohugoio/hugo); P=$(last Pagefind/pagefind)
[[ $H =~ ^[0-9.]+$ && $P =~ ^[0-9.]+$ ]] || { echo "cannot read the latest versions"; exit 1; }
echo "Hugo      installed $H0, latest $H"; echo "Pagefind  installed $P0, latest $P"
[ "${1:-}" = install ] || exit 0
[ "$H0 $P0" != "$H $P" ] || { echo "nothing to do"; exit 0; }
D=$(mktemp -d /var/tmp/update-tools.XXXXXX); trap 'rm -rf "$D"' EXIT; cd "$D"; mkdir bin
f=hugo_${H}_linux-amd64.tar.gz; u=https://github.com/gohugoio/hugo/releases/download/v$H
curl -fsSLO "$u/$f"; curl -fsSL "$u/hugo_${H}_checksums.txt" | grep " $f\$" > hugo.sum; sha256sum -c hugo.sum; tar -xzf "$f" -C bin hugo
f=pagefind-v$P-x86_64-unknown-linux-musl.tar.gz; u=https://github.com/Pagefind/pagefind/releases/download/v$P
curl -fsSLO "$u/$f"; curl -fsSLO "$u/$f.sha256"; sha256sum -c "$f.sha256"; tar -xzf "$f" -C bin pagefind
build(){ HUGO_RESOURCEDIR=$D/res "$1" --source "$STATE/src" --destination "$D/$2" --quiet --noBuildLock --buildDrafts --buildFuture; }
build "$HUGO" old; build "$D/bin/hugo" new
a=$(find old -name '*.html' | wc -l); b=$(find new -name '*.html' | wc -l); echo "pages: $a with the old version, $b with the new one"
[ "$a" = "$b" ] || { echo "different number of pages: nothing installed, read the release notes of Hugo"; exit 1; }
bin/pagefind --site new --quiet; [ -s new/pagefind/pagefind.js ]
echo "pages whose content changes: $(diff -rq --exclude=pagefind old new | wc -l)"
for x in "$HUGO" "$PAGEFIND"; do cp -p "$x" "$x.previous"; done
install -m 755 bin/hugo "$HUGO.new"; mv -f "$HUGO.new" "$HUGO"; install -m 755 bin/pagefind "$PAGEFIND.new"; mv -f "$PAGEFIND.new" "$PAGEFIND"
echo "installed, look at the review site after the next publication. Go back: $0 back"
