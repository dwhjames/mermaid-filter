-- Spike 1: HTML-only, client-side Mermaid rendering.
--
-- Usage (standalone HTML only; header-includes are dropped in fragments):
--
--   pandoc -s -t html5 --lua-filter lua/mermaid-client.lua input.md -o out.html
--
-- What it does, and what it deliberately does not do:
--   * HTML writers only (FORMAT matches ^html): a ```mermaid CodeBlock
--     becomes an escaped <pre class="mermaid"> that Mermaid renders in
--     the browser. The Mermaid script is injected once per document
--     via header-includes, from a pinned CDN build (see below).
--   * Non-HTML writers: CodeBlocks are left completely untouched.
--     (A RawBlock('html', ...) here would be silently dropped by
--     LaTeX — the upstream filter's #33 failure mode.)
--   * No mmdc, no Node, no shell, no caching, no PNG/SVG/PDF output.
--     Non-HTML targets are Spike 2's FORMAT-dispatch problem.
--
-- Decisions taken for the spike (see lua/README.md):
--   * CDN: jsDelivr, pinned to mermaid@13. Offline/CSP use is out of scope.
--   * Standalone (-s) required: header-includes do not survive fragments.
--   * caption= -> Figure (id + <figcaption>); no caption -> Div/Para
--     carrying the id, if any. No empty-caption Figures (upstream #39).
--   * theme= (e.g. theme=dark) -> per-diagram Mermaid frontmatter
--     `config: { theme: ... }`, unless the diagram already has
--     frontmatter. background= / scale= have no client equivalent and
--     are ignored in this spike; width= constrains a wrapping Div.
--   * securityLevel stays at Mermaid's default ('strict'): http/https
--     click links work; JS click callbacks do not. Do not relax this
--     in a filter that processes untrusted Markdown.

local MERMAID_CDN = 'https://cdn.jsdelivr.net/npm/mermaid@13/dist/mermaid.esm.min.mjs'
local seen = false

local function esc_text(s)
  return (s:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'))
end

local function esc_attr(s)
  return esc_text(s):gsub('"', '&quot;')
end

local function is_html()
  return FORMAT:match('^html') ~= nil
end

-- theme=dark -> prepend Mermaid frontmatter, unless the diagram
-- already starts with its own --- ... --- block. Only simple,
-- YAML-safe theme names are accepted; anything else is ignored
-- rather than interpolated into YAML.
local function with_theme(text, theme)
  if not theme or theme == 'default' then return text end
  if not theme:match('^[a-zA-Z][a-zA-Z0-9_-]*$') then return text end
  if text:match('^%s*---') then return text end
  return '---\nconfig:\n  theme: ' .. theme .. '\n---\n' .. text
end

function CodeBlock(el)
  if not is_html() then return nil end
  if not el.classes:includes('mermaid') then return nil end
  seen = true

  local body = esc_text(with_theme(el.text, el.attributes.theme))
  local raw = pandoc.RawBlock('html', '<pre class="mermaid">' .. body .. '</pre>')

  -- width= only constrains the container; SVG rendering itself is
  -- resolution-independent, so there is no client-side `scale`.
  local width = el.attributes.width
  if width and width:match('^%d+$') then
    raw = pandoc.Div({ raw }, pandoc.Attr('', {}, { style = 'max-width: ' .. width .. 'px; overflow-x: auto' }))
  end

  local classes = {}
  if el.attributes.imageClass then classes = { el.attributes.imageClass } end

  local caption = el.attributes.caption
  if caption and caption ~= '' then
    return pandoc.Figure(
      { raw },
      pandoc.Caption(
        { pandoc.Plain{ pandoc.Str(caption) } },
        { pandoc.Str(caption) }
      ),
      pandoc.Attr(el.identifier, classes, {})
    )
  end

  if el.identifier ~= '' then
    return pandoc.Div({ raw }, pandoc.Attr(el.identifier, classes, {}))
  end
  -- RawBlock is a Block, not an Inline, so it cannot go inside a Para;
  -- return it bare. (The caption case above is the Figure case.)
  return raw
end

-- Inject the CDN script exactly once, and only when at least one
-- diagram was converted. Runs after all CodeBlocks (traversal order:
-- Blocks -> Inlines -> Meta -> Pandoc), so `seen` is final here.
function Pandoc(doc)
  if seen and is_html() then
    local inc = doc.meta['header-includes'] or pandoc.MetaList{}
    inc:insert(pandoc.RawBlock('html',
      '<script type="module">\n'
      .. "  import '" .. MERMAID_CDN .. "';\n"
      .. '</script>'))
    doc.meta['header-includes'] = inc
  end
  return doc
end
