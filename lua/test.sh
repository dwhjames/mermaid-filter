#!/bin/bash
# Spike 1 structural checks. Browser rendering is checked separately
# (see lua/README.md); this script only asserts what pandoc emits.
set -eu
cd "$(dirname "$0")/.."
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

pandoc -s -t html5 --lua-filter lua/mermaid-client.lua lua/test.md -o "$OUT/out.html"
pandoc -t html5 --lua-filter lua/mermaid-client.lua lua/test.md -o "$OUT/frag.html"
pandoc -t latex --lua-filter lua/mermaid-client.lua lua/test.md -o "$OUT/out.tex"
pandoc -s --embed-resources -t html5 --lua-filter lua/mermaid-client.lua lua/test.md -o "$OUT/embed.html"

OUT="$OUT" python3 - <<'PY'
import os, pathlib, sys
out = pathlib.Path(os.environ['OUT'])
html = (out / 'out.html').read_text()
frag = (out / 'frag.html').read_text()
tex = (out / 'out.tex').read_text()
embed = (out / 'embed.html').read_text()

def check(name, cond):
    print(('PASS' if cond else 'FAIL'), name)
    if not cond: sys.exit(1)

check('standalone HTML has exactly one CDN script', html.count('mermaid@13') == 1)
check('script is a module import', "import 'https://cdn.jsdelivr.net/npm/mermaid@13/dist/mermaid.esm.min.mjs'" in html)
check('six <pre class="mermaid"> blocks', html.count('<pre class="mermaid">') == 6)
check('captioned block is a Figure with id', '<figure id="fig:demo">' in html)
check('figcaption present with escaped caption', '<figcaption>A &lt;diagram&gt;</figcaption>' in html)
check('no empty figcaption', '<figcaption></figcaption>' not in html)
check('diagram source is HTML-escaped', '&lt;x&gt;' in html and '[Start <x>]' not in html)
check('theme=dark becomes frontmatter', 'theme: dark' in html)
check('width=300 wraps in a max-width div', 'style="max-width: 300px; overflow-x: auto"' in html)
check('id without caption is a Div', '<div id="gitdemo">' in html)
check('UTF-8 source preserved', '試験機' in html)
check('invalid diagram still emitted as source', 'this is not a diagram' in html)
check('non-mermaid JS block untouched', '<span class="kw">const</span> x' in html and 'sourceCode js' in html)
check('fragment: pre blocks present', frag.count('<pre class="mermaid">') == 6)
check('fragment: no script (header-includes dropped, known limitation)', 'mermaid@13' not in frag)
check('latex: flowchart preserved as code, no raw HTML', 'flowchart' in tex and '<pre class="mermaid"' not in tex)
check('latex: no CDN script', 'mermaid@13' not in tex)
check('embed-resources: pre blocks still present', embed.count('<pre class="mermaid">') == 6)
print('INFO embed-resources: CDN URL still present:', 'mermaid@13' in embed,
      '| script inlined as data URI:', 'data:text/javascript' in embed)
print('ALL STRUCTURAL CHECKS PASSED')
PY
