# hugo-selfhosted-migration

Scripts and configuration examples to move a self-hosted **WordPress** blog and a **Wiki.js** wiki to one static
[Hugo](https://gohugo.io/) site, **without losing the old addresses**, then to publish it from any Git repository with a
systemd timer: no CI, no third-party service.

They are cleaned-up versions of what I used for my own site. Provided as is: read them and adapt them, there is no support
and no promise of maintenance. Work on a copy, and keep WordPress and Wiki.js until everything is checked.

The full story, with the choices and the pitfalls, is on my blog:

- English: [Moving from WordPress and Wiki.js to Hugo without losing the old links](https://www.abyssproject.net/en/2026/12/moving-from-wordpress-and-wiki-js-to-hugo-without-losing-the-old-links/)
- French: [Migrer de WordPress et Wiki.js vers Hugo sans perdre les anciens liens](https://www.abyssproject.net/2026/12/migrer-de-wordpress-et-wiki-js-vers-hugo-sans-perdre-les-anciens-liens/)

If you only need to export articles to Markdown, look at these first:
[wordpress-to-hugo-exporter](https://github.com/SchumacherFM/wordpress-to-hugo-exporter),
[wp2hugo](https://github.com/ashishb/wp2hugo).
What this repository adds is the rest: redirects for nginx, the wiki, drafts and scheduled articles, comments, publication.

| Folder | What it does |
|---|---|
| `wordpress/` | Exports articles, pages, drafts, scheduled articles and approved comments, then writes the Hugo content |
| `wikijs/` | Converts the Git repository of Wiki.js, links and images included |
| `redirects/` | Builds the nginx redirect table, checks that every old address leads to a page that exists, and replays your access logs on the new server |
| `check-links.py` | Lists the broken internal links of the built site |
| `hugo/` | Templates: old comments as plain HTML, RSS that does not show old articles as new, search page (Pagefind), images in WebP, `robots.txt` for the review site |
| `publish/` | Builds and publishes with an atomic switch, plus an optional review site with the drafts; updates Hugo and Pagefind |
| `isso/` | [Isso](https://isso-comments.de/) for new comments, in a container with no access to the LAN or the internet |
| `naxsi/` | Exceptions for the [naxsi](https://github.com/wargio/naxsi) firewall, if you use it: article names, search, comments, moderation |
| `monitoring/` | [Checkmk](https://checkmk.com/): a rule for the site (content of the pages, redirect of the old wiki, comments, certificate) and a local check for the timer |
| `tests/` | The whole chain on a tiny site: `tests/run.sh` |

**Not included**: a theme, and the script that switched my own servers, too tied to them.

Needed: Python 3 (standard library only), Hugo, Git, rsync, nginx. [Pagefind](https://pagefind.app/) is optional.

## 1. WordPress

On the WordPress server, with the PHP command line. The scripts only read, and leave out the e-mail and IP addresses of the
people who commented:

```sh
php export-posts.php /var/www/wordpress www.example.com > posts.json
php export-urls.php  /var/www/wordpress www.example.com > urls.json
```

`posts.json` holds your **drafts**: do not leave it in a public folder or repository. Then, on your machine:

```sh
hugo new site my-site --format yaml      # if you do not have a site yet
python3 wordpress/import.py posts.json my-site --host www.example.com
```

Articles stay in HTML, one file each: nothing is lost in a conversion to Markdown, and Hugo reads both. Allow it in
`hugo.yaml`, with the permalinks WordPress had:

```yaml
disablePathToLower: true
enableRobotsTXT: true
permalinks:
  page: {posts: "/:year/:month/:contentbasename/"}
markup:
  goldmark:
    renderer: {unsafe: true}                                     # HTML inside the Markdown of the wiki
    parser: {attribute: {block: true, title: true}}              # {.is-info} blocks of Wiki.js
security:
  allowContent: ["^text/(html|markdown)$"]
```

The import can be run again: a file without its `imported: true` line was edited by hand, and is left alone. Copy
`wp-content/uploads` to the web server yourself.

**Site in several languages**: give each one its folder, and add `--content content/fr` to the import, with the language of the
blog:

```yaml
defaultContentLanguage: fr
languages:
  fr: {weight: 1, contentDir: content/fr}
  en: {weight: 2, contentDir: content/en}
```

## 2. Wiki.js

Turn on the Git storage of Wiki.js, let it synchronise, clone the repository, then:

```sh
python3 wikijs/import.py wiki-clone my-site --host wiki.example.com --lang en                 # one language
python3 wikijs/import.py wiki-clone my-site --host wiki.example.com --lang fr --other en     # several: content/fr, content/en
```

`--lang` is the main language of the wiki: it must be the `defaultContentLanguage` of the site.

The script lists the links that lead to nothing in the clone. Look at them while Wiki.js is still online: eight images of mine
were missing from its Git repository, and it still served them. Download them into the clone, at the same path, and run the
import again.

## 3. Redirects

Build the site, then the table from `urls.json`:

```sh
hugo --source my-site --destination /tmp/build
python3 redirects/build-map.py urls.json /tmp/build legacy.map --extra redirects/extra-links.example.txt
python3 check-links.py /tmp/build --map legacy.map --ignore /wp-content/ /isso/      # served by nginx, not by Hugo
```

`build-map.py` fails if an old address has no page in the new site. On the web server:
`00-legacy-size.conf` in `conf.d`, `legacy.map` in `/etc/nginx/`, then `site.conf.example` and `wikijs.conf.example`, which must be adapted.

Then replay what visitors really ask for, before the switch: `--connect` talks to the new server under the public name.

```sh
python3 redirects/replay.py access.log access.log.1.gz urls.json --base https://www.example.com --connect 192.0.2.10:443
```

It lists the addresses that worked before and are now lost: this is how truncated links on forums are found. Put them in the
`--extra` file, which also accepts lines written by hand, and build the table again.

The old identifiers (`?p=123`), categories, tags, feeds, date archives, image pages and missing thumbnails are covered.

## 4. Publication

Copy what you want from `hugo/` into your site. `rss.xml` needs `params.wordpressURL`, `comments.html` is a partial to call from
the template of your articles. For the search, `search.html` fills the `main` block of your `baseof.html`, and needs a page:

```yaml
---
title: Search
layout: search
url: /search/
---
```

On the machine that builds:

```sh
install -m 755 publish/publish.sh /usr/local/sbin/hugo-publish
install -m 600 publish/hugo-publish.conf.example /etc/hugo-publish.conf     # then edit it
cp publish/hugo-publish.service publish/hugo-publish.timer /etc/systemd/system/
systemctl enable --now hugo-publish.timer
```

Install a copy, as above: do not run the script from the repository it publishes, or whoever can push can run commands as
root. Every 15 minutes it fetches, builds, checks, and publishes if something changed. A scheduled article comes out by
itself, even when the Git server is down (reported as an error after 6 hours, `OFFLINE_ALERT`). If anything fails, the online
version does not move and the unit is in error.

To go back to the previous version, on the web server (stop the timer first):

```sh
cd /var/www/hugo/www.example.com && ls releases
ln -sfn releases/20260101-120000 .new && mv -T .new current
```

**The review site shows your drafts**: restrict it to your LAN or VPN, as in `publish/review.conf.example`. `robots.txt` is not a
protection.

To update Hugo and Pagefind, `publish/update-tools.sh` shows the versions. With `install`, it checks the sums, builds the site
with the old and new versions, and installs nothing if the number of pages differs. `back` returns to the previous versions.

**Back up** the Git repository, and what is not in it: the copy of `wp-content/uploads`, `/srv/isso` (the new comments, and
the configuration with its password) and `/etc/hugo-publish.conf`.

## 5. Comments

`isso/docker-compose.yml` keeps Isso on an internal network. Its only way out is a small relay to your mail server. It can still
reach the machine that runs Docker: the firewall rule to add is at the top of the file. Create
the folders for user 10011, fill in `isso.cfg`, include `isso-locations.conf` in the site, and set `isso: /isso/` in the
`params` of Hugo. The old comments stay plain HTML, and are not imported into Isso.

## 6. Monitoring

A static site that no longer builds still looks fine: it just stops changing. Watch both sides.

**The build**: `publish.sh` ends with an error when anything goes wrong. The unit is then failed,
and the Checkmk agent of that machine reports it in *Systemd Service Summary*, with nothing to set up.

A stopped timer is another matter: nothing fails, and nothing is published. `monitoring/hugo_publish` is a local check for that,
to copy into `/usr/lib/check_mk_agent/local/`. If the service does not appear, an older script of that folder may have opened
another section: add `echo "<<<local:sep(0)>>>"` at the top of this one.

**The site**: `monitoring/checkmk-httpv2-rule.py` is the value of a single "Check HTTP web service" rule with five services.
The same checks by hand, as the site user on the Checkmk server:

```sh
cd ~/lib/nagios/plugins
./check_httpv2 --url https://www.example.com/ --status-code 200 --certificate-levels 20,10 --body-string 'Name of the blog'
./check_httpv2 --url https://wiki.example.com/ --method GET --onredirect ok --status-code 301 \
  --certificate-levels 20,10 --header-strings 'Location:https://www.example.com/wiki/'
```

Try them with a wrong text too: a check that never went red proves nothing. The review site must contain a `noindex` meta tag
in your theme for its check to pass, `robots.txt` alone is not looked at. Checkmk must be able to reach that site.

Not covered: the e-mails of Isso.

## What is tested

`tests/run.sh` imports the samples, publishes them to a temporary folder and replays the old addresses on a real nginx.
Last run with Hugo 0.173.2, Pagefind 1.6.0 and nginx 1.26.3 on Debian 13 (`PAGEFIND=/path/to/pagefind` adds the search index).

Also run by hand, with the files of this repository:

- the commands and settings of parts 1 to 3, on an empty site in one language, then on my real blog and wiki in two languages:
  449 articles, 1,563 comments, 127 wiki pages, 3,781 redirects, none without a target;
- `publish.sh` over SSH, to a second SSH server on the same machine, with `BUILD_USER` and the review site, and with a transfer
  that fails;
- `update-tools.sh` with a real update of Hugo, and the way back;
- the search and the comment form in Chromium, with the Content-Security-Policy of the example;
- Isso 0.14.0, taken from the image of the compose file, with `isso.cfg.example` and `isso-locations.conf`: comment, e-mail,
  moderation link, publication, removal. The same through naxsi, with its core rules and `hugo-whitelist.rules`;
- the firewall rule of the compose file, between two network namespaces.

**Not covered**:

- the compose file as a whole: its syntax is checked, but Isso ran outside Docker, without the mail relay;
- the systemd units: checked by `systemd-analyze verify`, not left running;
- the Checkmk rule: same structure as the one that runs on my own site, but not loaded with these example names.

## License

GPL-3.0, see [LICENSE](LICENSE).
