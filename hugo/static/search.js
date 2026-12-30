// Search page on top of Pagefind: everything happens in the browser. A separate file, so that the Content-Security-Policy
// can refuse inline scripts. /search/?q=word works, which is where the old WordPress searches (?s=word) are sent.
const form = document.getElementById('search'), count = document.getElementById('search-count'), list = document.getElementById('search-results');
const pagefind = import('/pagefind/pagefind.js'); let last = 0;
async function run() {
  const words = form.q.value.trim(), me = ++last;
  history.replaceState(null, '', words ? '?q=' + encodeURIComponent(words) : location.pathname);
  if (!words) { list.textContent = count.textContent = ''; return; }
  const found = await (await pagefind).debouncedSearch(words, {}, 200);
  if (!found || me !== last) return;                       // the visitor kept typing
  const pages = await Promise.all(found.results.slice(0, 30).map(r => r.data()));
  if (me !== last) return;
  count.textContent = found.results.length + ' result(s)'; list.textContent = '';
  for (const page of pages) {
    const item = document.createElement('li'), link = document.createElement('a'), text = document.createElement('p');
    link.href = page.url; link.textContent = page.meta.title; text.innerHTML = page.excerpt;   // escaped by Pagefind
    item.append(link, text); list.append(item);
  }
}
form.oninput = run; form.onsubmit = e => { e.preventDefault(); run(); };
form.q.value = new URLSearchParams(location.search).get('q') || ''; run();
