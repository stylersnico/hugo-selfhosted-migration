#!/usr/bin/env python3
"""Check the internal links and images of a built site.
Usage: check-links.py BUILD_DIR [--map legacy.map] [--ignore /isso/ /wp-content/uploads/]

--map: a link that nginx redirects (build-map.py) is not broken."""
import argparse, collections, html, os, re, sys
from urllib.parse import unquote, urlsplit

a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
a.add_argument('build'); a.add_argument('--ignore', nargs='*', default=[], help='prefixes served by something else')
a.add_argument('--map', help='table written by build-map.py')
a = a.parse_args(); broken = collections.defaultdict(set); links = pages = 0
moved = set(re.findall(r'(?m)^    "(/[^"]*)" ', open(a.map, encoding='utf-8').read())) if a.map else set()
for folder, _, files in os.walk(a.build):
    for f in files:
        if not f.endswith('.html'): continue
        name = os.path.join(folder, f); t = open(name, encoding='utf-8').read(); pages += 1
        t = re.sub(r'(?s)<pre.*?</pre>', '', t)
        for x in re.findall(r'(?:href|src)=(?:"([^"]*)"|\'([^\']*)\'|([^\s>"\']+))', t):
            u = html.unescape(''.join(x))
            if not u.startswith('/') or u.startswith(('//', *a.ignore)): continue
            links += 1; p = a.build.rstrip('/') + unquote(urlsplit(u).path)
            if (unquote(urlsplit(u).path).rstrip('/') or '/') in moved: continue
            if not (os.path.isfile(p) or os.path.isfile(os.path.join(p, 'index.html'))): broken[u].add(name[len(a.build.rstrip('/')):])
print(pages, 'pages,', links, 'internal links,', len(broken), 'broken')
for u, where in sorted(broken.items()): print(' ', u, '<-', sorted(where)[0], f'(+{len(where) - 1})' if len(where) > 1 else '')
sys.exit(bool(broken))
