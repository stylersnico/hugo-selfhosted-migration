#!/usr/bin/env python3
"""Wiki.js pages (Git storage) -> Hugo content under /wiki/, links and images included.
Usage: import.py WIKI_REPO SITE_DIR --host wiki.example.com --lang fr [--other en ...]

WIKI_REPO is a clone of the repository Wiki.js synchronises to: pages of the main language at the root, the others in a
folder named after the language. With several languages, pages go to content/<language>/wiki/, else to content/wiki/.
A file you have edited by hand is never overwritten: remove its line "imported: true"."""
import argparse, json, os, re, shutil, sys
from urllib.parse import unquote

a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
a.add_argument('wiki'); a.add_argument('site')
a.add_argument('--host', required=True, help='address of the wiki, without https://')
a.add_argument('--lang', required=True, help='main language of the wiki (and of the new site: it has no prefix)')
a.add_argument('--other', nargs='*', default=[], help='other languages')
a = a.parse_args()
content = lambda lang: f'content/{lang}' if a.other else 'content'

pages, assets = {}, []
for folder, _, files in os.walk(a.wiki):
    if '.git' in folder.split(os.sep): continue
    for f in files:
        rel = os.path.relpath(os.path.join(folder, f), a.wiki)
        if rel in ('README.md', 'LICENSE'): continue
        if f.endswith(('.md', '.html')):
            first, _, rest = rel.partition('/')
            lang, name = (first, rest) if first in a.other else (a.lang, rel)
            pages[lang, os.path.splitext(name)[0]] = rel
        elif re.search(r'\.(png|jpe?g|webp|gif|svg|pdf|zip)$', f, re.I): assets.append(rel)
# Wiki.js ignores case in addresses, files do not
known = {name.lower(): name for _, name in pages}; files = {x.lower(): x for x in assets}; missing = set()


def new_address(url, lang):
    """/en/folder/page -> /en/wiki/folder/page/ ; None if nothing has this address"""
    path, _, anchor = url.partition('#'); path = unquote(path).strip('/'); anchor = '#' + anchor if anchor else ''
    m = re.match('(' + '|'.join(map(re.escape, [a.lang, *a.other])) + r')(?:/|$)(.*)', path)
    if path.lower() in files: return '/wiki/' + files[path.lower()] + anchor
    if m: lang, path = m[1], m[2]
    if path.lower() in files: return '/wiki/' + files[path.lower()] + anchor
    prefix = '' if lang == a.lang else '/' + lang
    if path in ('', 'home'): return prefix + '/wiki/'
    if path.lower() in known: return f'{prefix}/wiki/{known[path.lower()]}/{anchor}'
    missing.add(url); return None


def front_matter(fields):
    return '---\n' + ''.join(f'{k}: {json.dumps(v, ensure_ascii=False)}\n' for k, v in fields.items() if v not in (None, '', [])) + '---\n'


def write(path, text):
    path = os.path.join(a.site, path)
    if os.path.exists(path) and 'imported: true' not in open(path, encoding='utf-8').read(5000):
        print('kept, edited by hand:', path); return
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', encoding='utf-8') as f: f.write(text)


def unquote_yaml(v):
    v = v.strip()
    if v[:1] == '"': return json.loads(v)
    return v[1:-1].replace("''", "'") if v[:1] == "'" else v


sections = set()
for (lang, name), rel in sorted(pages.items()):
    text = open(os.path.join(a.wiki, rel), encoding='utf-8').read()
    m = re.match(r'(?s)<!--\n(.*?)\n-->\n?(.*)', text) if rel.endswith('.html') else re.match(r'(?s)---\n(.*?)\n---\n?(.*)', text)
    if not m: print('no header, skipped:', rel); continue
    head = {k: unquote_yaml(v) for k, v in re.findall(r'(?m)^(\w+):[ \t]*(.*)$', m[1])}; body = m[2].strip() + '\n'
    host = r'https?://' + re.escape(a.host)
    body = re.sub(host + r'(/[^)\s"\'<>`]*)?', lambda x: new_address(x[1] or '/', lang) or x[0], body)
    body = re.sub(r'(\]\(|(?:href|src)=["\'])(/(?!/)[^)\s"\']*)', lambda x: x[1] + (x[2] if re.match(r'/(?:\w\w/)?wiki/', x[2]) else new_address(x[2], lang) or x[2]), body)
    fields = dict(title=head.get('title') or name, description=head.get('description'), date=head.get('dateCreated') or head.get('date'), lastmod=head.get('date'),
                  draft=head.get('published') == 'false', tags=[t.strip() for t in head.get('tags', '').split(',') if t.strip()], imported=True)
    ext = os.path.splitext(rel)[1]
    if name == 'home': write(f'{content(lang)}/wiki/_index{ext}', front_matter(dict(title=fields['title'], description=fields['description'], imported=True)) + body); continue
    # no slash at the start of "url": Hugo would leave out the language, and one language would overwrite the other
    write(f'{content(lang)}/wiki/{name}{ext}', front_matter(dict(fields, url=f'wiki/{name}/')) + body)
    parts = name.split('/')[:-1]
    sections |= {(lang, '/'.join(parts[:i + 1])) for i in range(len(parts))}
for lang, s in sorted(sections):
    if (lang, s) not in pages:     # a page can have the name of a folder
        write(f'{content(lang)}/wiki/{s}/_index.md', front_matter(dict(title=s.split('/')[-1].replace('-', ' ').capitalize(), url=f'wiki/{s}/', imported=True)))
for x in assets:
    target = os.path.join(a.site, 'static/wiki', x); os.makedirs(os.path.dirname(target), exist_ok=True)
    shutil.copy2(os.path.join(a.wiki, x), target); os.chmod(target, 0o644)
print(len(pages), 'pages,', len(assets), 'files')
for x in sorted(missing): print('no page or file for this link:', x)
