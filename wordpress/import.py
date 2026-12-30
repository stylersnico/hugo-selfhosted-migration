#!/usr/bin/env python3
"""WordPress export (export-posts.php) -> Hugo content, one HTML file per article, same addresses.
Usage: import.py posts.json SITE_DIR --host www.example.com [--content content/en]

A file you have edited by hand is never overwritten: remove its line "imported: true".
Approved comments go to data/comments/<WordPress id>.json, to be shown as plain text by your theme."""
import argparse, html, json, os, re, unicodedata

a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
a.add_argument('export'); a.add_argument('site')
a.add_argument('--host', required=True, help='address of the blog, without https://')
a.add_argument('--content', default='content', help='content folder of the language of the blog')
a = a.parse_args()
SITE = r'https?://(?:www\.)?' + re.escape(re.sub(r'^www\.', '', a.host))


def front_matter(fields):
    # JSON values are valid YAML
    return '---\n' + ''.join(f'{k}: {json.dumps(v, ensure_ascii=False)}\n' for k, v in fields.items() if v not in (None, '', [])) + '---\n'


def write(path, text):
    path = os.path.join(a.site, path)
    if os.path.exists(path) and 'imported: true' not in open(path, encoding='utf-8').read(5000):
        print('kept, edited by hand:', path); return
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', encoding='utf-8') as f: f.write(text)


def slugify(title):
    t = unicodedata.normalize('NFKD', title).encode('ascii', 'ignore').decode().lower()
    return re.sub(r'[^a-z0-9]+', '-', t).strip('-')


def summary(body, size=180):
    t = html.unescape(re.sub(r'<[^>]+>', ' ', re.sub(r'(?s)<pre.*?</pre>', '', body)))
    t = re.sub(r'\s+', ' ', t).strip()
    return t if len(t) <= size else t[:size].rsplit(' ', 1)[0] + '…'


def local_links(t):
    """https://www.example.com/x -> /x"""
    t = re.sub(r'((?:href|src)=["\'])' + SITE + r'(?=[/"\'])', r'\1', t)
    return re.sub(r'(href=)(["\'])\2', r'\1\2/\2', t)


def youtube(video):
    return (f'<div class="video"><iframe loading="lazy" src="https://www.youtube-nocookie.com/embed/{video}" '
            'title="YouTube" allowfullscreen></iframe></div>')


def clean(t):
    # YouTube: bare addresses (WordPress embeds), iframes and old Flash players
    t = re.sub(r'(?m)(?:^|(?<=>))\s*https?://(?:youtu\.be/|(?:www\.)?youtube\.com/watch\?v=)([\w-]{11})[^\s<]*\s*(?=<|$)', lambda m: youtube(m[1]), t)
    t = re.sub(r'(?s)<iframe\b[^>]*?youtube\.com/embed/([\w-]{11}).*?</iframe>', lambda m: youtube(m[1]), t)
    t = re.sub(r'(?s)<object\b(?:(?!</object>).)*?youtube\.com/v/([\w-]{11})(?:(?!</object>).)*</object>', lambda m: youtube(m[1]), t)
    t = re.sub(r'(?s)<script\b.*?</script>', '', t)
    t = local_links(t)
    # link to the attachment page of an image -> the image itself
    t = re.sub(r'(<a\b[^>]*href=")/\d{4}/\d\d/[^/"]+/[^/"]+/("[^>]*>\s*<img\b[^>]*src=")([^"]+)', r'\1\3\2\3', t)
    t = re.sub(r'<img (?![^>]*loading=)', '<img loading="lazy" decoding="async" ', t)
    t = re.sub(r'<img[^>]*icon_smile\.gif[^>]*>', '🙂', t)
    # the title of the article is the only h1
    t = re.sub(r'(?s)<h1\b([^>]*)>(.*?)</h1>', r'<h2\1>\2</h2>', t)
    t = re.sub(r'<(p|h[2-6])\b[^>]*>(?:&nbsp;|\s)*</\1>\s*', '', t)
    return t.strip() + '\n'


data = json.load(open(a.export, encoding='utf-8')); done = comments = 0
for p in data['posts']:
    body = clean(p['html']); slug = p['slug'] or slugify(p['title'])
    if p['type'] == 'page':
        if p['path'] == '/': write(f'{a.content}/_index.html', front_matter(dict(title=p['title'], imported=True)) + body)
        elif p['path']:
            write(f'{a.content}/{p["path"].strip("/")}.html', front_matter(dict(title=p['title'], date=p['date'], url=p['path'], imported=True)) + body)
        continue
    description = p['description'] or ''
    if '%%' in description: description = ''     # Yoast template, not a text
    write(f'{a.content}/posts/{p["date"][:4]}/{slug}.html', front_matter(dict(
        title=p['title'], date=p['date'], lastmod=p['modified'], draft=p['status'] == 'draft',
        url=p['path'] or f'/{p["date"][:4]}/{p["date"][5:7]}/{slug}/', author=p['author'],
        description=description or p['excerpt'] or summary(body), image=re.sub(SITE, '', p['image']) if p['image'] else None,
        categories=p['cats'], tags=p['tags'], wpid=p['id'], imported=True)) + body)
    done += 1
    if p['comments']:
        for c in p['comments']: c['html'] = local_links(c['html'])
        path = os.path.join(a.site, 'data/comments', f'{p["id"]}.json'); os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w', encoding='utf-8') as f: json.dump(p['comments'], f, ensure_ascii=False, indent=1)
        comments += len(p['comments'])
for kind, folder in (('cats', 'categories'), ('tags', 'tags')):
    for slug, t in data[kind].items():
        if t['count']: write(f'{a.content}/{folder}/{slug}/_index.md', front_matter(dict(title=t['name'], url=t['path'], description=t['description'], imported=True)))
print(done, 'articles,', comments, 'comments')
