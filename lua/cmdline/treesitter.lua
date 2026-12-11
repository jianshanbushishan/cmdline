--- Treesitter-based syntax highlighting for cmdline.nvim
--- Adapted from noice.nvim's text/treesitter.lua
local LanguageTree = require("vim.treesitter.languagetree")

local M = {}
M.queries = {}
M._lang_cache = {}
M._parsers = {}
M._hl_cache = {}

local PARSER_OPTS = { injections = { php = "", html = "" } }

---@param lang string
---@return vim.treesitter.Query?
function M.get_query(lang)
  if M.queries[lang] == nil then
    M.queries[lang] = vim.treesitter.query.get(lang, "highlights") or false
  end
  return M.queries[lang] or nil
end

---@param ft string
---@return string
function M.get_lang(ft)
  return vim.treesitter.language.get_lang(ft) or ft
end

---@param lang string
---@return boolean
function M.has_lang(lang)
  lang = M.get_lang(lang)
  if M._lang_cache[lang] == nil then
    local ok, ret = pcall(vim.treesitter.language.add, lang)
    M._lang_cache[lang] = ok and ret and true or false
  end
  return M._lang_cache[lang]
end

---@param hl_name string
---@return integer
local function get_hl_id(hl_name)
  local id = M._hl_cache[hl_name]
  if id == nil then
    id = vim.api.nvim_get_hl_id_by_name(hl_name)
    M._hl_cache[hl_name] = id
  end
  return id
end

---@param buf integer
---@param lang string
---@return vim.treesitter.LanguageTree
local function get_parser(buf, lang)
  local entry = M._parsers[buf]
  if entry and entry.lang == lang and vim.api.nvim_buf_is_valid(buf) then
    entry.parser:invalidate(true)
    return entry.parser
  end

  if entry and entry.parser then
    pcall(entry.parser.destroy, entry.parser)
  end

  local parser = LanguageTree.new(buf, lang, PARSER_OPTS)
  M._parsers[buf] = { lang = lang, parser = parser }
  return parser
end

--- Clear cached highlight IDs
function M.clear_hl_cache()
  M._hl_cache = {}
end

--- Clear cached parsers and highlight IDs
function M.clear()
  for buf, entry in pairs(M._parsers) do
    if entry and entry.parser then
      pcall(entry.parser.destroy, entry.parser)
    end
    M._parsers[buf] = nil
  end
  M._hl_cache = {}
end

--- Highlights a region of the buffer with a given language using treesitter
---@param buf integer? buffer to highlight
---@param ns number namespace
---@param range {[1]:number, [2]:number, [3]:number, [4]:number} {start_row, start_col, end_row, end_col}
---@param lang string treesitter language
function M.highlight(buf, ns, range, lang)
  lang = M.get_lang(lang):lower()
  buf = (buf == 0 or buf == nil) and vim.api.nvim_get_current_buf() or buf

  local parser = get_parser(buf, lang)

  ---@diagnostic disable-next-line: invisible
  parser:set_included_regions({ { range } })
  parser:parse(true)

  parser:for_each_tree(function(tstree, tree)
    if not tstree then
      return
    end

    local tree_lang = tree:lang()
    local highlighter_query = M.get_query(tree_lang)
    if not highlighter_query then
      return
    end

    local iter = highlighter_query:iter_captures(tstree:root(), buf, range[1], range[3])

    for capture, node, metadata in iter do
      local start_row, start_col, end_row, end_col = node:range()
      local name = highlighter_query.captures[capture]
      if not vim.startswith(name, "_") and name ~= "spell" then
        local hl = get_hl_id("@" .. name .. "." .. tree_lang)
        if hl > 0 then
          pcall(vim.api.nvim_buf_set_extmark, buf, ns, start_row, start_col, {
            end_line = end_row,
            end_col = end_col,
            hl_group = hl,
            priority = (tonumber(metadata.priority) or 100) + 10,
            conceal = metadata.conceal,
          })
        end
      end
    end
  end)
end

return M
