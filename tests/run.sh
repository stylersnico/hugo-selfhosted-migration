#!/bin/bash
# Import a tiny WordPress export and a tiny Wiki.js, build the redirects, publish locally, then replay the old addresses.
# Needs hugo, git, rsync and python3; nginx is optional. Everything happens in a temporary folder, on a local port.
# Usage: tests/run.sh      HUGO=/path/to/hugo NGINX_BIN=/path/to/nginx tests/run.sh
# (not "NGINX": nginx reads that variable itself, and then stays in the foreground)
set -uo pipefail
R=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); HUGO=$(command -v "${HUGO:-hugo}") || { echo "hugo not found"; exit 2; }; fail=0
unset NGINX; NGINX_BIN=$(command -v "${NGINX_BIN:-nginx}" || true)
chmod 755 "$T"   # nginx workers do not run as root
trap '[ ! -s "$T/nginx.pid" ] || kill "$(cat "$T/nginx.pid")"; rm -rf "$T"' EXIT
ok(){ local name=$1; shift; if "$@" >"$T/log" 2>&1; then echo "ok    $name"; else echo "FAIL  $name"; sed 's/^/      /' "$T/log" | head -20; fail=1; fi; }
no(){ ! "$@"; }
G=(git -C "$T/site" -c user.name=test -c user.email=test@example.com)

# ---- import
cp -r "$R/tests/site" "$T/site"; cp -r "$R/hugo/." "$T/site/"
ok "WordPress import" python3 "$R/wordpress/import.py" "$R/tests/posts.json" "$T/site" --host www.example.com --content content/fr
printf -- '---\ntitle: Search\nlayout: search\nurl: /search/\n---\n' > "$T/site/content/fr/search.md"; echo '<!doctype html><html><body>{{ block "main" . }}{{ end }}</body></html>' > "$T/site/layouts/baseof.html"
P=$T/site/content/fr/posts
ok "links become local" grep -q 'href="/2021/06/second/"' "$P/2020/first.html"
ok "YouTube without cookies" grep -q 'youtube-nocookie.com/embed/abcdefghijk' "$P/2020/first.html"
ok "scripts removed" no grep -q '<script' "$P/2020/first.html"
ok "image page replaced by the image" grep -q 'href="/wp-content/uploads/a.png"' "$P/2020/first.html"
ok "draft stays a draft, address made from its title" grep -q '^draft: true' "$P/2022/elan-secret.html"
ok "comments kept" grep -q 'Bob' "$T/site/data/comments/5.json"
sed -i '/^imported/d; s/Text/Mine/' "$P/2021/second.html"
ok "second import" python3 "$R/wordpress/import.py" "$R/tests/posts.json" "$T/site" --host www.example.com --content content/fr
ok "a file edited by hand is not overwritten" grep -q Mine "$P/2021/second.html"
ok "Wiki.js import" python3 "$R/wikijs/import.py" "$R/tests/wiki" "$T/site" --host wiki.example.com --lang fr --other en
W=$T/site/content
ok "wiki links, whatever the case" grep -q '(/wiki/linux/ssh/) \[English\](/en/wiki/linux/ssh/#top)' "$W/fr/wiki/_index.md"
ok "wiki images and absolute links" grep -q '(/wiki/linux/shot.png) \[abs\](/wiki/)' "$W/fr/wiki/linux/ssh.md"
ok "wiki title with an apostrophe" grep -q "L'accès SSH" "$W/fr/wiki/linux/ssh.md"

# ---- publish: local repository, local "web server"
"${G[@]}" init -q -b main; "${G[@]}" add -A; "${G[@]}" commit -qm site
cat > "$T/conf" <<C
REPO_URL=$T/site
STATE=$T/state
HUGO=$HUGO
PUBLIC_DIR=$T/www/public
REVIEW_DIR=$T/www/review
REVIEW_URL=https://review.example.com/
MIN_PAGES=5
KEEP=2
OFFLINE_ALERT=0
PAGEFIND=${PAGEFIND:-}
C
export CONF=$T/conf HOST=wrong.invalid; PUB="$R/publish/publish.sh"; C=$T/www/public/current; V=$T/www/review/current
ok "first publication" "$PUB"
ok "article online" test -s "$C/2020/05/first/index.html"
ok "wiki: one page per language, none overwritten" bash -c "grep -q \"accès SSH\" '$C/wiki/linux/ssh/index.html' && grep -q 'SSH access' '$C/en/wiki/linux/ssh/index.html' && test -s '$C/en/wiki/linux/index.html'"
ok "draft and scheduled article not public" no test -e "$C/2022/01/elan-secret" -o -e "$C/2099/01/later"
ok "no trace of the draft in the public files" no grep -rqi 'Not finished\|elan-secret' "$C/"
ok "draft on the review site" test -s "$V/2022/01/elan-secret/index.html"
ok "scheduled article on the review site" test -s "$V/2099/01/later/index.html"
ok "old comment shown in the article" grep -q '<b>Bob</b>' "$C/2020/05/first/index.html"
ok "RSS keeps the WordPress identifier" grep -q '>https://www.example.com/?p=5</guid>' "$C/index.xml"
ok "review site not indexed" grep -qx 'Disallow: /' "$V/robots.txt"
A=$(readlink "$C"); "$PUB" >"$T/log2" 2>&1; ok "nothing to do: nothing published" test "$A" = "$(readlink "$C")"
printf -- '---\ntitle: "broken\n---\n' > "$P/2021/bad.html"; "${G[@]}" add -A; "${G[@]}" commit -qm bad
ok "invalid file: the script fails" no "$PUB"
ok "invalid file: the site does not move" test "$A" = "$(readlink "$C")"
"${G[@]}" rm -qf content/fr/posts/2021/bad.html; "${G[@]}" commit -qm fixed
mv "$T/site" "$T/away"; ok "repository unreachable: reported" no "$PUB"
ok "repository unreachable: the site stays" test -s "$C/index.html"; mv "$T/away" "$T/site"
for _ in 1 2 3; do sleep 1; "$PUB" force >/dev/null 2>&1; done
ok "old versions removed" test "$(find "$T/www/public/releases" -mindepth 1 -maxdepth 1 | wc -l)" = 2

ok "Checkmk: missing timer is critical" bash -c "UNIT=no-such-unit '$R/monitoring/hugo_publish' | grep -q '^2 '"
ok "Checkmk rule readable" python3 -c 'import ast,sys; assert len(ast.literal_eval(open(sys.argv[1]).read())["endpoints"]) == 5' "$R/monitoring/checkmk-httpv2-rule.py"

# ---- redirects
ok "redirect table, every target exists" python3 "$R/redirects/build-map.py" "$R/tests/urls.json" "$C/" "$T/legacy.map" --extra "$R/redirects/extra-links.example.txt"
echo '{"posts":[{"id":1,"type":"post","url":"https://www.example.com/2019/01/gone/","file":null}],"terms":[],"old":[],"authors":[]}' > "$T/gone.json"
ok "a lost article is reported" no python3 "$R/redirects/build-map.py" "$T/gone.json" "$C/" "$T/gone.map"
ok "internal links" bash -c "python3 '$R/check-links.py' '$C/' --ignore /wp-content/ /isso/ | grep -q ' 1 broken'"   # /fr/nowhere, on purpose
printf 'map x y {\n    "/fr/nowhere" "/";\n}\n' > "$T/nowhere.map"; ok "internal links: a redirected one is not broken" python3 "$R/check-links.py" "$C/" --map "$T/nowhere.map" --ignore /wp-content/ /isso/
if [ -z "$NGINX_BIN" ]; then echo "skip  nginx not found, addresses not replayed"; exit $fail; fi
PORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
mkdir -p "$T/www/media" "$T/tmp"; echo png > "$T/www/media/a.png"
local_conf(){ sed -e "s#listen 443 ssl;#listen 127.0.0.1:$PORT;#; /http2 on/d; /ssl_certificate/d; s#/etc/nginx/legacy.map#$T/legacy.map#; s#/var/www/hugo/www.example.com#$T/www/public#; s#/var/www/hugo/media#$T/www/media#; s|# include /etc/nginx/isso-locations.conf|include $R/isso/isso-locations.conf|" "$1"; }
{ echo "pid $T/nginx.pid; error_log $T/error.log; events {} http { access_log off;"
  for x in client_body proxy fastcgi uwsgi scgi; do echo "${x}_temp_path $T/tmp/$x;"; done
  cat "$R/redirects/00-legacy-size.conf"; local_conf "$R/redirects/site.conf.example"; local_conf "$R/redirects/wikijs.conf.example"; local_conf "$R/publish/review.conf.example"; echo "}"; } > "$T/nginx.conf"
ok "nginx configuration" "$NGINX_BIN" -t -c "$T/nginx.conf" -e "$T/error.log"
"$NGINX_BIN" -c "$T/nginx.conf" -e "$T/error.log" 2>/dev/null
visit(){ # host, address, expected code, expected target
  local r; r=$(curl -s -m 5 -o /dev/null -w '%{http_code} %{redirect_url}' -H "Host: $1" "http://127.0.0.1:$PORT$2"); r=${r/http:\/\/127.0.0.1:$PORT/}; r=${r/http:\/\/$1:$PORT/}; r=${r/http:\/\/$1/}
  if [ "$r" = "$3 ${4:-}" ]; then echo "ok    $1$2"; else echo "FAIL  $1$2: $r, expected $3 ${4:-}"; fail=1; fi; }
while read -r host address code target; do
  visit "$host" "$address" "$code" "$target"
  # the page at the end of the redirect must exist too
  case $target in https://www.example.com/*) visit www.example.com "${target#https://www.example.com}" 200;; /wp-content/*|/*) [ "${code#30}" = "$code" ] || [ "$target" = "/?p=5" ] || visit www.example.com "$target" 200;; esac
done <<'L'
www.example.com / 200
www.example.com /2020/05/first/ 200
www.example.com /?p=5 301 /2020/05/first/
www.example.com /?cat=2 301 /category/linux/
www.example.com /?tag=nginx 301 /tag/nginx/
www.example.com /?s=nginx 301 /search/?q=nginx
www.example.com /first/ 301 /2020/05/first/
www.example.com /2021/06/deuxi%C3%A8me/ 301 /2021/06/second/
www.example.com /2020/05/first/image/ 301 /wp-content/uploads/a.png
www.example.com /wp-content/uploads/a.png 200
www.example.com /wp-content/uploads/a-150x150.png 302 /wp-content/uploads/a.png
www.example.com /category/linux/ 200
www.example.com /category/empty/ 301 /categories/
www.example.com /author/me/ 301 /
www.example.com /about-me 301 /about/
www.example.com /feed/ 200
www.example.com /category/linux/feed/ 200
www.example.com /comments/feed/ 301 /feed/
www.example.com /?feed=rss2 301 /feed/
www.example.com /index.php?p=5 301 /?p=5
www.example.com /search/nginx/ 301 /search/?q=nginx
www.example.com /search/?q=nginx 200
www.example.com /2020/05/first/&sa=U&ved=abc 301 /2020/05/first/
www.example.com /2020/05/first/feed/ 301 /2020/05/first/
www.example.com /2020/05/ 301 /posts/
www.example.com /page/99/ 302 /
www.example.com /wp-login.php 404
www.example.com /isso/admin 404
review.example.com / 403
wiki.example.com / 301 https://www.example.com/wiki/
wiki.example.com /en/home 301 https://www.example.com/en/wiki/
wiki.example.com /fr/linux/ssh 301 https://www.example.com/wiki/linux/ssh/
wiki.example.com /en/linux/ssh 301 https://www.example.com/en/wiki/linux/ssh/
wiki.example.com /linux/shot.png 301 https://www.example.com/wiki/linux/shot.png
wiki.example.com /login 301 https://www.example.com/wiki/
L
printf '192.0.2.1 - - [01/Jan/2026:00:00:00 +0000] "GET %s HTTP/2.0" %s 1 "-" "-"\n' /first/ 200 '/?p=5' 301 /never 404 > "$T/access.log"
REPLAY=(python3 "$R/redirects/replay.py" --base http://www.example.com --connect "127.0.0.1:$PORT")
ok "replay of an access log and of the address list" "${REPLAY[@]}" "$T/access.log" "$R/tests/urls.json"
echo /lost-page/ > "$T/lost.txt"; ok "replay: a lost address is reported" no "${REPLAY[@]}" "$T/lost.txt"
[ $fail = 0 ] && echo "all tests passed"; exit $fail
