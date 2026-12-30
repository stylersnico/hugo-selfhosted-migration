#!/usr/bin/env python3
"""Ask a server for the old addresses, and list those that do not end on a page.
Usage: replay.py access.log|urls.json|list.txt ... --base https://www.example.com [--connect 192.0.2.10:443]

Sources: nginx or Apache access logs (only what used to work: 200, 301, 302, 304), urls.json (export-urls.php), or one
address per line. --connect asks another server under the same name: test the new one before the DNS or the proxy changes.
Use it on your own server only."""
import argparse, collections, concurrent.futures, gzip, http.client, json, re, socket, ssl, sys, threading
from urllib.parse import quote, urljoin, urlsplit

a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
a.add_argument('sources', nargs='+'); a.add_argument('--base', required=True); a.add_argument('--connect')
a.add_argument('--jobs', type=int, default=8); a.add_argument('--insecure', action='store_true', help='do not check the certificate')
a = a.parse_args(); base = urlsplit(a.base); local = threading.local(); seen = collections.Counter()

for name in a.sources:
    if name.endswith('.json'):
        w = json.load(open(name, encoding='utf-8'))
        for p in w['posts']:
            u = urlsplit(p['url']); seen[u.path + ('?' + u.query if u.query else '')] += 1; seen[f'/?p={p["id"]}'] += 1
        for t in w['terms']: seen[urlsplit(t['url']).path] += 1
        continue
    with (gzip.open if name.endswith('.gz') else open)(name, 'rt', encoding='utf-8', errors='replace') as f:
        for line in f:
            m = re.search(r'"(?:GET|HEAD) (/\S*) HTTP/[^"]*" (\d{3})', line)
            if m:
                if m[2] in ('200', '301', '302', '304'): seen[m[1]] += 1
            elif line.startswith('/'): seen[line.split()[0]] += 1


def ask(address):
    for again in (True, False):
        try:
            c = getattr(local, 'c', None)
            if c is None:
                if base.scheme == 'https': c = http.client.HTTPSConnection(base.netloc, timeout=20, context=ssl._create_unverified_context() if a.insecure else None)
                else: c = http.client.HTTPConnection(base.netloc, timeout=20)
                if a.connect:
                    host, _, port = a.connect.rpartition(':')
                    c._create_connection = lambda _, *x, **y: socket.create_connection((host, int(port)), 20)
                local.c = c
            c.request('GET', address, headers={'User-Agent': 'replay.py'}); r = c.getresponse(); r.read()
            return r.status, r.getheader('Location')
        except (http.client.HTTPException, OSError) as e:
            if getattr(local, 'c', None): local.c.close()
            local.c = None
            if not again: return type(e).__name__, None


def follow(first):
    address = quote(first, safe="/%:@!&'()*+,;=~-._?#[]$")
    for _ in range(6):
        status, target = ask(address)
        if status not in (301, 302, 307, 308) or not target: return first, status, address
        u = urlsplit(urljoin(f'{base.scheme}://{base.netloc}{address}', target))
        if u.hostname != base.hostname: return first, 'elsewhere', target
        address = quote(u.path, safe="/%:@!&'()*+,;=~-._") + ('?' + u.query if u.query else '')
    return first, 'loop', address


with concurrent.futures.ThreadPoolExecutor(a.jobs) as pool: results = list(pool.map(follow, seen))
print(len(results), 'addresses:', ', '.join(f'{n} x {s}' for s, n in collections.Counter(str(r[1]) for r in results).most_common()))
bad = sorted((r for r in results if r[1] not in (200, 'elsewhere')), key=lambda r: -seen[r[0]])
for first, status, end in bad: print(f'{seen[first]:6} {status} {first}' + (f' -> {end}' if end != first else ''))
sys.exit(bool(bad))
