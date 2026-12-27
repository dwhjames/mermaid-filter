# Spike 2: server-rendered SVG/ASCII via the `mermaid` CLI (v13-beta) — done, 2026-12-27

`mermaid-v13.lua` renders at build time with `mermaid render` (npm
`mermaid` 13.0.0-beta.8): no headless Chrome, no Puppeteer, no CDN,
no JavaScript at view time. The CLI only does `svg` and `ascii`, so
the dispatch is built around exactly those two formats.

| File | Purpose |
|---|---|
| `mermaid-v13.lua` | The filter. |
| `test-v13.md` | Test matrix document. |
| `test-v13.sh` | Structural checks (27 pass). Run `./lua/test-v13.sh`. |

```console
pandoc -s -t html5 --lua-filter lua/mermaid-v13.lua input.md -o out.html
pandoc -t docx     --lua-filter lua/mermaid-v13.lua input.md -o out.docx
pandoc -t plain    --lua-filter lua/mermaid-v13.lua input.md -o out.txt
```

Dispatch (explicit `format=` wins over FORMAT):

| Target | Behaviour |
|---|---|
| `html*` and other HTML writers | Inline SVG `RawBlock`. Self-contained: fragments work (no `header-includes` needed), click links stay live, no-JS safe. No `id` is injected into the SVG, so repeats cannot collide on `id="my-svg"`. |
| `plain`, or `format=ascii` anywhere | ASCII art `CodeBlock`; `width=` becomes `--width` columns. |
| `docx`, `pptx`, `epub*`, `odt`, `latex`, `beamer`, `markdown*`, `commonmark`, `rst`, `org`, `asciidoc*`, `docbook*` | Mediabag `Image` (content-hashed `.svg`). LaTeX gets `\includesvg`; the id lives only on the `Figure`, never duplicated on the `Image`. |
| Everything else (`json`, `native`, …) | `CodeBlock` untouched. |
| Render error | Warning to stderr, source left as a highlighted code block — never a silent drop. `MERMAID_FILTER_FAIL_ON_ERROR=1` aborts instead. |

Options reuse the upstream attribute/env names: `theme=` → per-diagram
frontmatter (same YAML-safe guard as spike 1; `dark` verified
server-side by `#23254a`), `caption=` → `Figure`, `#fig:` → id,
`imageClass=`, `width=` (HTML max-width wrapper / ASCII `--width`).
`background=`/`scale=` are ignored — `mermaid render` has no such flags
(they were Puppeteer knobs). `format=png|pdf` is rejected with a
warning: v13-beta has no PNG/PDF output. Cache: in-memory + on-disk,
keyed by `sha1(source + format + width)` (`MERMAID_FILTER_CACHE_DIR`,
`MERMAID_FILTER_CACHE=0` to disable). Command via
`MERMAID_FILTER_CMD_MERMAID`. All CLI calls go through `pandoc.pipe`
with an argv array — no shell anywhere.

Caveats, verified not assumed:

- **LaTeX needs `--extract-media` + the `svg-latex` package** at
  PDF-compile time. Until an `mmdc`→PDF fallback lands (spike plan
  phase 3), PDF via this filter is not yet end-to-end.
- **DOCX warns without `rsvg-convert`** (SVG embedded, no PNG
  fallback for some Word clients). `pptx`/`epub`/`odt` embed the
  SVG directly with no warning.
- **Beta**: pin `mermaid@13-beta`; `render --format` may change.
  Diagram types/plugins are whatever the beta bundle ships.
- `securityLevel` stays at Mermaid's default (`strict`), as in spike 1.

Comparison with spike 1: spike 1 is faster (no subprocess) and
supports every diagram type the browser bundle loads; spike 2 works
offline, in fragments, with no JS, and on non-HTML writers. The two
are complementary, not competitors — pick per target format.

---

# Spike 1: HTML-only, client-side Mermaid (CDN)

Status: **done, 2026-12-26** — structural checks and headless-Chrome
rendering both pass. This is a spike, not a replacement for
`lib/filter.js`; non-HTML targets are untouched by design.

## Files

| File | Purpose |
|---|---|
| `mermaid-client.lua` | The filter. No dependencies beyond Pandoc's embedded Lua. |
| `test.md` | Test matrix document. |
| `test.sh` | Structural checks on what Pandoc emits (run `./lua/test.sh` from repo root). |

## Usage

```console
pandoc -s -t html5 --lua-filter lua/mermaid-client.lua input.md -o out.html
```

`-s` is required: the script is injected via `header-includes`,
which Pandoc drops in non-standalone output (verified — fragments
contain the `<pre class="mermaid">` blocks but no script).

## Decisions taken (answering the plan's open questions)

- **CDN accepted, pinned:** `https://cdn.jsdelivr.net/npm/mermaid@13/dist/mermaid.esm.min.mjs`
  (jsDelivr, `mermaid@13`). Verified reachable and rendering.
  Consequence: diagrams need network access at *view* time, and
  `--embed-resources` does **not** inline this module import
  (verified — the CDN URL is still present in the embedded output).
  Self-hosting would need the whole `dist/` tree (`chunks/` load
  relative to the entry point).
- **HTML-only:** `FORMAT` must match `^html`. Anything else
  (LaTeX, JSON, …) falls through unchanged. This guard is load-bearing:
  without it, raw HTML is silently dropped by LaTeX.
- **Per-diagram `theme=`** (`theme=dark`, …) becomes Mermaid
  frontmatter (`config: { theme: dark }`), unless the diagram already
  has frontmatter. Verified in-browser: dark sequence uses
  `--mermaid-mainBkg:#23254a`, light uses `#f0f1fe`.
- **`caption=` → `Figure`** (id + `<figcaption>`); no caption → a
  `Div`/`RawBlock` carrying the id if one was given. No empty-caption
  `Figure`s (the upstream #39/#124 crossref trap).
- **`width=`** constrains a wrapping `<div style="max-width: …">`.
  **`background=` and `scale=` are ignored** — no client equivalent;
  SVG is resolution-independent. `imageClass` becomes a class on the
  `Figure`/`Div`.
- **`securityLevel` left at Mermaid's default (`strict`):**
  `click` http/https links work in the rendered SVG (verified);
  JS click callbacks do not. Do not relax this for untrusted input.
- Source is HTML-escaped when emitted as `<pre class="mermaid">`
  (raw, because Pandoc's normal HTML writer syntax-highlights code
  blocks into `<code>` spans instead).

## Results

`./lua/test.sh` — 19/19 structural checks pass, including:
script injected exactly once, six `<pre class="mermaid">` blocks,
escaping, `Figure`/`figcaption`, theme frontmatter, `width` div,
UTF-8, non-mermaid blocks untouched, LaTeX fall-through, fragment
limitation documented.

Headless Chrome (`--virtual-time-budget=20000 --dump-dom`,
network available) on the generated HTML:

- 6 rendered `<svg>`s: flowchart ×2, sequence ×2, gitGraph, and an
  `aria-roledescription="error"` card for the deliberately invalid
  diagram — the build itself still exits 0 (errors are browser-side).
- `click B "https://example.org"` → `href="https://example.org"` in
  the SVG.
- `<figure id="fig:demo">` + `<figcaption>` survive rendering.
- With `--disable-javascript`: 0 SVGs, all 6 source blocks visible —
  the no-JS fallback is readable Mermaid source.

Build cost: one `pandoc` invocation, no Node/Chrome at build time,
no cache needed. The trade-off is a runtime dependency on the CDN
and on JavaScript being enabled.

## What still needs doing (after Spike 2)

- `mmdc` fallback via `pandoc.pipe` (argv, no shell) for `latex*`/PDF
  (PDF output) — the one path spike 2 cannot do end-to-end (see
  LaTeX caveat above). `docx`/`odt`/`pptx`/`epub` no longer need PNG
  for SVG-capable writers, but a PNG fallback for DOCX (no
  `rsvg-convert`) may still be worth it.
- Reuse the `doits` option allowlist more fully (e.g. `loc=`/`filename=`
  as env-only, as in `doits`) if this becomes a real filter.
- Decide whether `background=`/`scale=` are worth mapping
  (e.g. `themeVariables`) or formally dropped for the client path.
- Print: browser print works after JS runs; headless/JS-less
  print-to-PDF pipelines still get source from spike 1 (spike 2
  handles print correctly, being static SVG).
