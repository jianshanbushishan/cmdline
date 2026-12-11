--- Cmdline event handler and formatter for cmdline.nvim
local Config = require("cmdline.config")
local CmdlineText = require("cmdline.text")
local Util = require("cmdline.util")

local M = {}

-- Special character used by Neovim for force-redraws.
-- When cmdline_show contains this character, it's an internal redraw, not a real user input.
M.SPECIAL = "Þ"

---@class CmdlineState
---@field event? string
---@field content {[1]: integer, [2]: string, [3]?: integer}[]
---@field pos number
---@field firstc string
---@field prompt string
---@field indent number
---@field level number
---@field hl_id? number

---@class CmdlineInstance
---@field state CmdlineState
---@field offset integer
---@field _text string?
local CmdlineInstance = {}
CmdlineInstance.__index = CmdlineInstance

---@class CmdlineFormat
---@field name "cmdline"|"search_down"|"search_up"
---@field kind CmdlineKind
---@field conceal boolean
---@field icon string
---@field icon_hl_group string
---@field title string
---@field lang? string

---@param state CmdlineState
---@return CmdlineInstance
function CmdlineInstance:new(state)
  local instance = setmetatable({}, self)
  instance.state = state or {}
  instance.offset = 0
  instance._text = nil
  return instance
end

--- Get full cmdline text
---@return string
function CmdlineInstance:get()
  if self._text == nil then
    local parts = {}
    local content = self.state.content or {}
    for i = 1, #content do
      parts[i] = content[i][2]
    end
    self._text = table.concat(parts)
  end
  return self._text
end

--- Determine the fixed display kind for the current cmdline
---@return CmdlineFormat
function CmdlineInstance:get_format()
  if self.state.firstc == "/" or self.state.firstc == "?" then
    self.offset = 1
    return {
      name = self.state.firstc == "/" and "search_down" or "search_up",
      kind = "search",
      conceal = true,
      icon = self.state.firstc == "/" and Config.options.icons.search_down or Config.options.icons.search_up,
      icon_hl_group = "CmdlineIconSearch",
      title = " Search ",
      lang = "regex",
    }
  end

  local line = self.state.firstc .. self:get()
  local lua_patterns = {
    "^:%s*lua%s+",
    "^:%s*lua%s*=%s*",
    "^:%s*=%s*",
  }
  for _, pattern in ipairs(lua_patterns) do
    local _, to = line:find(pattern)
    if to and self.state.pos >= to - 1 then
      self.offset = to
      return {
        name = "cmdline",
        kind = "cmdline",
        conceal = true,
        icon = Config.options.icons.cmdline,
        icon_hl_group = "CmdlineIcon",
        title = " Lua ",
        lang = "lua",
      }
    end
  end

  self.offset = 0
  return {
    name = "cmdline",
    kind = "cmdline",
    conceal = self.state.firstc == ":",
    icon = Config.options.icons.cmdline,
    icon_hl_group = "CmdlineIcon",
    title = " Command ",
    lang = self.state.firstc == ":" and "vim" or nil,
  }
end

--- Get cmdline display width
function CmdlineInstance:width()
  return vim.api.nvim_strwidth(self:get())
end

--- Get cmdline byte length
function CmdlineInstance:length()
  return #self:get()
end

---@type table<number, CmdlineInstance>
M.cmdlines = {}
M.active = nil
M.real_cursor = vim.api.nvim__redraw ~= nil
M.position = nil
M.skipped = false

--- Get the last (highest level) cmdline instance
---@return CmdlineInstance?
function M.last()
  local keys = vim.tbl_keys(M.cmdlines)
  if #keys == 0 then
    return nil
  end
  local last_level = math.max(1, unpack(keys))
  return M.cmdlines[last_level]
end

--- Format the cmdline content into a message block
---@param block CmdlineBlock
function CmdlineInstance:format(block)
  local format = self:get_format()
  block:clear()
  block.title = format.title
  block.fix_cr = false

  -- Add icon
  if format.icon ~= "" then
    block:append(CmdlineText.virtual_text(format.icon, format.icon_hl_group))
    block:append(" ")
  end

  -- Render prompt text inline for prompt-based cmdlines.
  if self.state.prompt ~= "" then
    block:append(self.state.prompt, "CmdlinePrompt")
  end

  -- Add first character unless concealed
  if not format.conceal then
    block:append(self.state.firstc)
  end

  -- Add command text after offset
  local cmd = self:get():sub(self.offset > 0 and self.offset or 1)
  block:append(cmd)

  -- Add syntax highlight marker
  if format.lang then
    block:append(CmdlineText.syntax(format.lang, 1, -#cmd))
  end

  -- Add cursor marker
  local cursor = CmdlineText.cursor(-self:length() + self.state.pos)
  cursor.on_render = M.on_render
  cursor.enabled = not M.real_cursor
  block:append(cursor)
end

--- Handle cmdline_show event
---@param event string
---@param content table
---@param pos number
---@param firstc string
---@param prompt string
---@param indent number
---@param level number
---@param hl_id? number
function M.on_show(event, content, pos, firstc, prompt, indent, level, hl_id)
  local c = CmdlineInstance:new({
    event = event,
    content = content,
    pos = pos,
    firstc = firstc,
    prompt = prompt,
    indent = indent,
    level = level,
    hl_id = hl_id,
  })

  -- Skip force-redraw events triggered by internal Neovim mechanisms.
  -- These contain the SPECIAL character and are not real user input.
  if c:get():find(M.SPECIAL, 1, true) then
    M.skipped = true
    return
  end

  M.skipped = false

  local last = M.cmdlines[level]
  if
    not last
    or c:get() ~= last:get()
    or pos ~= last.state.pos
    or firstc ~= last.state.firstc
    or prompt ~= last.state.prompt
    or indent ~= last.state.indent
    or level ~= last.state.level
    or hl_id ~= last.state.hl_id
  then
    M.active = c
    M.cmdlines[level] = c
    M.update()
  end
end

--- Handle cmdline_hide event
---@param _ string
---@param level number
---@param _abort? boolean
function M.on_hide(_, level, _abort)
  if M.cmdlines[level] then
    M.cmdlines[level] = nil
    M.active = M.last()
    M.update()
  end
end

--- Handle cmdline_pos event
function M.on_pos(_, pos, level)
  if M.skipped then
    return
  end
  local c = M.cmdlines[level]
  if c and c.state.pos ~= pos then
    M.cmdlines[level].state.pos = pos
    M.update()
  end
end

--- Handle cmdline_special_char event (no-op)
function M.on_special_char() end

--- Handle cmdline_block events (no-op)
function M.on_block_show() end
function M.on_block_append() end
function M.on_block_hide() end

--- Called when the cmdline is rendered in a buffer
---@param _ CmdlineText
---@param buf number
---@param line number
---@param byte number
function M.on_render(_, buf, line, byte)
  local win = vim.fn.bufwinid(buf)
  if win == -1 then
    return
  end

  local last = M.last()
  if not last then
    return
  end

  local cmdline_start = byte - (last:length() - last.offset)
  local cursor_pos = byte - last:length() + last.state.pos
  local ok, pos = pcall(vim.fn.screenpos, win, line, cmdline_start)
  if not ok then
    return
  end

  M.position = {
    cursor = cursor_pos,
    buf = buf,
    win = win,
    bufpos = {
      row = line,
      col = cmdline_start,
    },
    screenpos = {
      row = pos.row,
      col = pos.col - 1,
    },
  }
  vim.g.ui_cmdline_pos = {
    M.position.screenpos.row,
    M.position.screenpos.col - 1,
  }
  pcall(M.fix_cursor)
end

--- Fix cursor position in the popup window
function M.fix_cursor()
  if not M.position then
    return
  end
  local win = M.position.win
  if not win or not vim.api.nvim_win_is_valid(win) then
    return
  end
  if M.real_cursor then
    vim.api.nvim_win_set_cursor(win, { M.position.bufpos.row, M.position.cursor })
    pcall(vim.api.nvim__redraw, { cursor = true, win = win, flush = true })
  end
end

--- Get the cmdline window if it's still valid
---@return number?
function M.win()
  return M.position
    and M.position.win
    and vim.api.nvim_win_is_valid(M.position.win)
    and M.position.win
    or nil
end

--- Update the cmdline display (will be overridden by init.lua)
M.update = function() end

return M
