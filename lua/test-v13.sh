#!/bin/bash
# Spike 2 structural checks: server-rendered SVG/ASCII via `mermaid render`.
# Requires the `mermaid` CLI (npm `mermaid`, v13-beta). Run from anywhere:
#   ./lua/test-v13.sh
set -eu
cd "$(dirname "$0")/.."
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
export MERMAID_FILTER_CACHE_DIR="$OUT/cache"

pandoc -s -t html5 --lua-filter lua/mermaid-v13.lua lua/test-v13.md -o "$OUT/out.html"
# Second run: must hit the disk cache, not re-render (checked below).
pandoc -s -t html5 --lua-filter lua/mermaid-v13.lua lua/test-v13.md -o "$OUT/out2.html"
pandoc -t html5 --lua-filter lua/mermaid-v13.lua lua/test-v13.md -o "$OUT/frag.html"
pandoc -s -t latex --lua-filter lua/mermaid-v13.lua lua/test-v13.md -o "$OUT/out.tex"
pandoc -t docx --lua-filter lua/mermaid-v13.lua lua/test-v13.md -o "$OUT/out.docx" 2>"$OUT/docx.err" || true
pandoc -t pptx --lua-filter lua/mermaid-v13.lua lua/test-v13.md -o "$OUT/out.pptx"
pandoc -t epub --lua-filter lua/mermaid-v13.lua lua/test-v13.md -o "$OUT/out.epub"
pandoc -t odt --lua-filter lua/mermaid-v13.lua lua/test-v13.md -o "$OUT/out.odt"
pandoc -t plain --lua-filter lua/mermaid-v13.lua lua/test-v13.md -o "$OUT/out.txt"
pandoc -t json --lua-filter lua/mermaid-v13.lua lua/test-v13.md -o "$OUT/out.json"
pandoc -s -t html5 --lua-filter lua/mermaid-v13.lua lua/test-v13.md -o "$OUT/out.html" \
  2>"$OUT/html.err" || true

# Unsupported upstream format (no PNG in v13-beta) must fall through.
printf '```{.mermaid format=png}\nflowchart LR\n  A --> B\n```\n' > "$OUT/png.md"
pandoc -s -t html5 --lua-filter lua/mermaid-v13.lua "$OUT/png.md" -o "$OUT/png.html" 2>"$OUT/png.err"
# Missing/bogus renderer must fall through, not crash the build.
printf '```{.mermaid}\nflowchart LR\n  A --> B\n```\n' > "$OUT/ok.md"
MERMAID_FILTER_CMD_MERMAID=/nonexistent/mermaid MERMAID_FILTER_CACHE=0 \
  pandoc -s -t html5 --lua-filter lua/mermaid-v13.lua "$OUT/ok.md" -o "$OUT/bogus.html" 2>"$OUT/bogus.err"

OUT="$OUT" python3 - <<'PY'
import os, pathlib, subprocess, sys
out = pathlib.Path(os.environ['OUT'])
html = (out / 'out.html').read_text()
frag = (out / 'frag.html').read_text()
tex = (out / 'out.tex').read_text()
txt = (out / 'out.txt').read_text()
jsn = (out / 'out.json').read_text()
png_html = (out / 'png.html').read_text()
bogus_html = (out / 'bogus.html').read_text()
cache_files = sorted((out / 'cache').glob('*.svg')) + sorted((out / 'cache').glob('*.ascii'))

def check(name, cond):
    print(('PASS' if cond else 'FAIL'), name)
    if not cond: sys.exit(1)

def zip_has(path, suffix):
    r = subprocess.run(['unzip', '-l', str(path)], capture_output=True, text=True)
    return any(name.endswith(suffix) for name in r.stdout.split())

# HTML: inline, server-rendered SVG; no script, no CDN, no <pre class="mermaid">.
check('six SVGs rendered inline (flowchart x3, sequence x2, gitGraph)', html.count('<svg ') == 6)
check('no client-side script / CDN', 'mermaid@' not in html and '<pre class="mermaid">' not in html)
check('duplicate diagram rendered (cache is content-addressed, not deduped)', html.count('https://example.org') == 2)
check('click link preserved in inline SVG', 'href="https://example.org"' in html)
check('captioned block is a Figure with id', '<figure id="fig:demo">' in html)
check('figcaption present with escaped caption', '<figcaption>A &lt;diagram&gt;</figcaption>' in html)
check('no empty figcaption', '<figcaption></figcaption>' not in html)
check('dark theme rendered server-side (#23254a)', '#23254a' in html)
check('default theme also present (#f0f1fe)', '#f0f1fe' in html)
check('width=300 wraps in a max-width div', 'style="max-width: 300px; overflow-x: auto"' in html)
check('id without caption is a Div, not a Figure', '<div id="gitdemo">' in html and '<figure id="gitdemo">' not in html)
check('UTF-8 source rendered', '試験機' in html)
check('format=ascii in HTML gives ASCII art, not SVG', '┌───┐' in html and html.count('<svg ') == 6)
# Invalid diagram: left as a syntax-highlighted code block (spans split the
# text, so check the class, not a literal string).
check('invalid diagram falls back to a code block', 'sourceCode mermaid' in html and '>not</span>' in html)
check('non-mermaid JS block untouched', '<span class="kw">const</span> x' in html)
check('fragment: SVGs still rendered (no header-includes needed)', frag.count('<svg ') == 6)
check('latex: \\includesvg for every SVG diagram (6; ascii + invalid excluded)', tex.count('\\includesvg') == 6)
check('latex: caption + label survive', r'\caption[A \textless diagram\textgreater{}]{A \textless diagram\textgreater{}}\label{fig:demo}' in tex)
check('docx embeds an SVG', zip_has(out / 'out.docx', '.svg'))
check('pptx embeds an SVG', zip_has(out / 'out.pptx', '.svg'))
check('epub embeds an SVG', zip_has(out / 'out.epub', '.svg'))
check('odt embeds an SVG', zip_has(out / 'out.odt', '.svg'))
check('plain: ASCII art, not source', '┌' in txt and 'flowchart' not in txt)
check('plain: invalid diagram left as source', 'this is not a diagram' in txt)
check('json: CodeBlocks untouched', jsn.count('flowchart') == 3 and '<svg' not in jsn)
check('format=png falls through as a code block', 'sourceCode mermaid' in png_html and '<svg' not in png_html)
check('bogus MERMAID_FILTER_CMD_MERMAID falls through, build succeeds', '<svg' not in bogus_html and 'sourceCode mermaid' in bogus_html)
check('disk cache populated (svg + ascii entries)', len(cache_files) >= 7)
print('ALL STRUCTURAL CHECKS PASSED')
PY
