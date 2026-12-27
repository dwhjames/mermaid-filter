-- Spike 2: server-side rendering with the `mermaid` CLI (Mermaid v13-beta).
--
-- Usage:
--
--   pandoc -s -t html5 --lua-filter lua/mermaid-v13.lua input.md -o out.html
--   pandoc -t docx     --lua-filter lua/mermaid-v13.lua input.md -o out.docx
--   pandoc -t plain    --lua-filter lua/mermaid-v13.lua input.md -o out.txt
--
-- Unlike spike 1 (mermaid-client.lua), diagrams are rendered at build
-- time by the `mermaid` npm package's `render` subcommand -- no
-- headless Chrome, no Puppeteer, no CDN, no JavaScript at view time.
-- It currently supports only two output formats, and the dispatch is
-- built around exactly those two:
--
--   FORMAT                              rendering
--   ----------------------------------- ----------------------------------------
--   html* (and other HTML writers)      inline SVG RawBlock, no script needed,
--                                       so fragments work too; click links
--                                       and captions survive
--   plain, or format=ascii              ASCII art CodeBlock
--   docx, pptx, epub*, odt, latex,     mediabag Image (SVG); the writer embeds
--   beamer, markdown*, commonmark,     or references the file. LaTeX gets
--   rst, org, asciidoc*, docbook*      \includesvg (see caveats below)
--   everything else (json, native, …)  CodeBlock left untouched
--
-- Why not one path for all formats (the upstream filter's bug)?
-- RawBlock('html', …) is silently dropped by LaTeX (#33), and an
-- <img src="hash.svg"> kills click links and needs --extract-media.
-- FORMAT dispatch is what a Lua filter is for.
--
-- Options (block attribute overrides MERMAID_FILTER_* env var; the
-- names are the upstream filter's, so existing configs mostly carry):
--
--   theme=dark        per-diagram Mermaid frontmatter `config: { theme: … }`,
--                     unless the diagram already has frontmatter
--   format=svg|ascii  explicit output format; anything else (e.g. the
--                     upstream `png`/`pdf`, which v13-beta cannot do)
--                     warns and leaves the block untouched
--   width=300         HTML: max-width wrapper; ASCII: --width columns.
--                     Ignored for mediabag images (SVG is resolution-
--                     independent; the writer decides the display size)
--   caption="…"       Figure + figcaption (HTML) / Figure (other writers);
--                     no caption -> bare block, never an empty Figure
--   #fig:example      id on the Figure/Div (HTML) or Figure (other writers)
--   imageClass=…      class on the Figure/Div
--
--   MERMAID_FILTER_CMD_MERMAID   command to run (default: `mermaid`)
--   MERMAID_FILTER_CACHE_DIR     cache directory (default:
--                                $TMPDIR/mermaid-filter-v13-cache or
--                                /tmp/mermaid-filter-v13-cache)
--   MERMAID_FILTER_CACHE=0       disable the on-disk sha1 cache
--   MERMAID_FILTER_FAIL_ON_ERROR=1
--                                abort the build on a render error instead
--                                of warning and leaving the source as a
--                                code block (the default; the build must
--                                never silently drop a diagram)
--
-- background= and scale= are ignored: `mermaid render` has no such flags
-- (they were Puppeteer/mmdc knobs). Errors from the CLI go to stderr
-- and the block falls through as a highlighted code block.
--
-- Caveats (v13-beta, 2026-12):
--   * Beta API: `render --format` may change; pin `mermaid@13-beta`.
--   * LaTeX output needs `--extract-media` (to write the .svg next to
--     the .tex) and the `svg-latex` LaTeX package at PDF-compile time.
--     Until then, mmdc -> PDF (spike plan phase 3) remains the PDF path.
--   * DOCX warns without rsvg-convert (it embeds the SVG but cannot
--     build the PNG fallback Word uses for display in some clients).
--   * No PNG/PDF output from this CLI, so `format=png|pdf` is rejected.
--   * securityLevel stays at Mermaid's default ('strict'): http/https
--     click links render; JS click callbacks do not.

local system = require 'pandoc.system'

-- HTML writers that Pandoc emits as HTML (not just ^html*).
local HTML_WRITERS = {
  html = true, html4 = true, html5 = true, chunkedhtml = true,
  revealjs = true, s5 = true, slidy = true, dzslides = true,
  slideous = true,
}

-- Writers that can carry an SVG through the mediabag as an Image.
local IMAGE_WRITERS = {
  docx = true, pptx = true, epub = true, epub2 = true, epub3 = true,
  odt = true, fodt = true, latex = true, beamer = true,
  markdown = true, markdown_github = true, markdown_mmd = true,
  markdown_phpextra = true, markdown_strict = true,
  commonmark = true, rst = true, org = true,
  asciidoc = true, asciidoc_legacy = true, asciidoctor = true,
  docbook = true, docbook4 = true, docbook5 = true,
}

local function env(name, default)
  local v = os.getenv(name)
  if v == nil or v == '' then return default end
  return v
end

local function truthy(v)
  return v == '1' or v == 'true'
end

local function valid_theme(theme)
  return theme ~= nil and theme:match('^[a-zA-Z][a-zA-Z0-9_-]*$') ~= nil
end

local function valid_width(width)
  return width ~= nil and width:match('^%d+$') ~= nil and tonumber(width) > 0
end

-- theme=dark -> prepend Mermaid frontmatter, unless the diagram
-- already starts with its own --- ... --- block. Only simple,
-- YAML-safe theme names are accepted; anything else is ignored
-- rather than interpolated into YAML (same guard as spike 1).
local function with_theme(text, theme)
  if not theme or theme == 'default' then return text end
  if not valid_theme(theme) then
    io.stderr:write('mermaid-filter: ignoring invalid theme=' .. theme .. '\n')
    return text
  end
  if text:match('^%s*---') then return text end
  return '---\nconfig:\n  theme: ' .. theme .. '\n---\n' .. text
end

-- Decide what to do with this block, or nil to leave it untouched.
-- An explicit format= wins; otherwise dispatch on FORMAT.
local function dispatch(el)
  local format = el.attributes.format or env('MERMAID_FILTER_FORMAT', 'svg')
  if format ~= 'svg' and format ~= 'ascii' then
    io.stderr:write('mermaid-filter: unsupported format=' .. format ..
      ' (v13-beta renders svg|ascii only); leaving block unchanged\n')
    return nil
  end
  if format == 'ascii' then return 'ascii' end
  if HTML_WRITERS[FORMAT] then return 'html' end
  if FORMAT == 'plain' then return 'ascii' end
  if IMAGE_WRITERS[FORMAT] then return 'image' end
  return nil
end

-- In-memory + on-disk cache, keyed by sha1 of the exact input fed to
-- the CLI (theme frontmatter included), the format, and the ASCII
-- width. Disk cache makes repeated builds of a large document cheap;
-- entries are content-addressed, so a stale hit is impossible.
local memory_cache = {}
local cache_dir = env('MERMAID_FILTER_CACHE_DIR', nil)
local cache_enabled = env('MERMAID_FILTER_CACHE', '1') ~= '0'
  and env('MERMAID_FILTER_CACHE', '1') ~= 'false'
if cache_enabled then
  cache_dir = cache_dir or ((os.getenv('TMPDIR') or '/tmp') .. '/mermaid-filter-v13-cache')
  pcall(system.make_directory, cache_dir, true)
end

local function render(source, format, width)
  local key = pandoc.utils.sha1(source .. '\0' .. format .. '\0' .. (width or ''))
  if memory_cache[key] then return memory_cache[key] end

  if cache_enabled then
    local ok, contents = pcall(system.read_file, cache_dir .. '/' .. key .. '.' .. format)
    if ok and type(contents) == 'string' and contents ~= '' then
      memory_cache[key] = contents
      return contents
    end
  end

  local args = { 'render', '-', '--format', format }
  if format == 'ascii' and valid_width(width) then
    args[#args + 1] = '--width'
    args[#args + 1] = width
  end
  -- argv array, no shell: attribute values can never become a command.
  local ok, out = pcall(pandoc.pipe, env('MERMAID_FILTER_CMD_MERMAID', 'mermaid'), args, source)
  if not (ok and type(out) == 'string' and out ~= '') then
    return nil
  end

  memory_cache[key] = out
  if cache_enabled then
    local fh = io.open(cache_dir .. '/' .. key .. '.' .. format, 'wb')
    if fh then fh:write(out); fh:close() end
  end
  return out
end

local function render_or_fallthrough(el, source, format, width)
  local out = render(source, format, width)
  if out then return out end
  io.stderr:write('mermaid-filter: `mermaid render` failed for a ' ..
    FORMAT .. ' diagram; leaving source unchanged\n')
  if truthy(env('MERMAID_FILTER_FAIL_ON_ERROR', '0')) then
    error('mermaid-filter: render failed (MERMAID_FILTER_FAIL_ON_ERROR=1)')
  end
  return nil
end

-- caption= -> Figure with id/caption; no caption -> bare block, never
-- an empty Figure (the upstream #39/#124 crossref trap). Shared by the
-- HTML and mediabag paths; `block` differs (RawBlock vs Para{Image}).
local function with_caption(block, el, classes)
  local caption = el.attributes.caption
  if caption and caption ~= '' then
    return pandoc.Figure(
      { block },
      pandoc.Caption(
        { pandoc.Plain{ pandoc.Str(caption) } },
        { pandoc.Str(caption) }
      ),
      pandoc.Attr(el.identifier, classes, {})
    )
  end
  return block
end

function CodeBlock(el)
  if not el.classes:includes('mermaid') then return nil end

  local kind = dispatch(el)
  if not kind then return nil end

  local theme = el.attributes.theme or env('MERMAID_FILTER_THEME', nil)
  local width = el.attributes.width or env('MERMAID_FILTER_WIDTH', nil)
  local source = with_theme(el.text, theme)

  if kind == 'ascii' then
    local out = render_or_fallthrough(el, source, 'ascii', width)
    if not out then return nil end
    return pandoc.CodeBlock(out, pandoc.Attr(el.identifier, {}, {}))
  end

  local out = render_or_fallthrough(el, source, 'svg', nil)
  if not out then return nil end

  local classes = {}
  if el.attributes.imageClass then classes = { el.attributes.imageClass } end

  if kind == 'html' then
    -- Inline SVG: self-contained (fragments work, --embed-resources
    -- irrelevant), click links stay live, no script, no-JS safe.
    -- No id is injected into the SVG: the renderer emits none, so
    -- repeated diagrams cannot collide on id="my-svg".
    local raw = pandoc.RawBlock('html', out)
    if valid_width(width) then
      raw = pandoc.Div({ raw }, pandoc.Attr('', {}, { style = 'max-width: ' .. width .. 'px; overflow-x: auto' }))
    end
    local block = with_caption(raw, el, classes)
    if el.attributes.caption and el.attributes.caption ~= '' then
      return block
    end
    if el.identifier ~= '' then
      -- with_caption returned the bare (possibly width-wrapped) block;
      -- give it the id in a Div.
      return pandoc.Div({ block }, pandoc.Attr(el.identifier, classes, {}))
    end
    return block
  end

  -- kind == 'image': writers that cannot take a RawBlock. The SVG is
  -- keyed by content hash so identical diagrams share one mediabag
  -- entry, and the id lives only on the Figure (an id on both the
  -- Figure and the Image would duplicate it in HTML/markdown output).
  local fname = pandoc.utils.sha1(out) .. '.svg'
  pandoc.mediabag.insert(fname, 'image/svg+xml', out)
  local caption = el.attributes.caption or ''
  local img = pandoc.Image(
    { pandoc.Str(caption) }, fname, '',
    pandoc.Attr('', classes, {})
  )
  return with_caption(pandoc.Para{ img }, el, classes)
end
