--- cmdline.nvim - Standalone cmdline replacement with icons and syntax highlighting
--- Extracted from noice.nvim by folke
---@module 'cmdline'
local Config = require("cmdline.config")
local Cmdline = require("cmdline.cmdline")
local View = require("cmdline.view")
local Message = require("cmdline.message")
local Treesitter = require("cmdline.treesitter")
local Util = require("cmdline.util")

local M = {}

M._attached = false

--- Cmdline message singleton
local message = Message:new()

--- Update the cmdline display
function M.update()
  local c = Cmdline.active
  local view = View.get()

  if c then
    message:clear()
    message.fix_cr = false
    message.title = nil

    -- Format the cmdline content into the message block
    c:format(message)

    -- Show in the popup view
    local format = c:get_format()
    view:show(message, format.kind)

    -- Hide real cursor on older Neovim
    if not Cmdline.real_cursor then
      M._hide_cursor()
    end
  else
    -- Hide the popup
    view:hide()

    -- Restore real cursor on older Neovim
    if not Cmdline.real_cursor then
      M._show_cursor()
    end
  end

  Util.redraw()
end

-- Set the update function reference in cmdline module
Cmdline.update = M.update

-- Cursor management for older Neovim
M._guicursor = nil

function M._hide_cursor()
  if M._guicursor == nil then
    M._guicursor = vim.go.guicursor
  end
  vim.schedule(function()
    if M._guicursor then
      vim.go.guicursor = "a:CmdlineHiddenCursor"
    end
  end)
end

function M._show_cursor()
  if M._guicursor then
    if not Util.is_exiting() then
      vim.schedule(function()
        if M._guicursor and not Util.is_exiting() then
          vim.go.guicursor = "a:"
          vim.cmd.redrawstatus()
          vim.go.guicursor = M._guicursor
          M._guicursor = nil
        end
      end)
    end
  end
end

local HANDLERS = {
  cmdline_show = function(event, content, pos, firstc, prompt, indent, level, hl_id)
    Cmdline.on_show(event, content, pos, firstc, prompt, indent, level, hl_id)
  end,
  cmdline_hide = function(event, level, abort)
    Cmdline.on_hide(event, level, abort)
  end,
  cmdline_pos = function(event, pos, level)
    Cmdline.on_pos(event, pos, level)
  end,
  cmdline_special_char = function(event)
    Cmdline.on_special_char(event)
  end,
  cmdline_block_show = function(event)
    Cmdline.on_block_show(event)
  end,
  cmdline_block_append = function(event)
    Cmdline.on_block_append(event)
  end,
  cmdline_block_hide = function(event)
    Cmdline.on_block_hide(event)
  end,
}

--- Check if Neovim's built-in ui2 cmdline is currently active
---@return boolean
local function is_ui2_active()
  local ui2 = package.loaded["vim._core.ui2"]
  return ui2 ~= nil
    and ui2.wins ~= nil
    and type(ui2.wins.cmd) == "number"
    and vim.api.nvim_win_is_valid(ui2.wins.cmd)
end

--- Handle cmdline events from vim.ui_attach
local function on_cmdline(event, ...)
  if Util.is_exiting() then
    return
  end

  local handler = HANDLERS[event]
  if handler then
    Util.try(handler, event, ...)
    return true -- we handled this event
  end
end

--- Enable the cmdline replacement
function M.enable()
  if M._attached then
    return
  end

  if is_ui2_active() then
    vim.schedule(function()
      vim.notify("cmdline.nvim disabled: Neovim built-in ui2 cmdline is active", vim.log.levels.WARN, {
        title = "cmdline.nvim",
      })
    end)
    return
  end

  M._attached = true

  ---@diagnostic disable-next-line: redundant-parameter
  vim.ui_attach(Config.ns, { ext_cmdline = true }, function(event, ...)
    if Util.is_exiting() then
      return
    end
    return on_cmdline(event, ...)
  end)

  -- Cleanup on exit
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = vim.api.nvim_create_augroup("cmdline_cleanup", { clear = true }),
    callback = function()
      if M._attached then
        pcall(M.disable)
      end
    end,
  })
end

--- Disable the cmdline replacement
function M.disable()
  if not M._attached then
    return
  end
  M._attached = false

  -- Restore cursor if hidden
  if M._guicursor then
    pcall(function()
      vim.go.guicursor = "a:"
      vim.cmd.redrawstatus()
      vim.go.guicursor = M._guicursor
      M._guicursor = nil
    end)
  end

  -- Hide the popup and clear parser cache
  View.get():hide()
  Treesitter.clear()

  -- Detach from UI events
  pcall(vim.ui_detach, Config.ns)

  -- Clear augroups
  pcall(vim.api.nvim_del_augroup_by_name, "cmdline_cleanup")
end

--- Setup the plugin
---@param opts? CmdlineConfig
function M.setup(opts)
  Config.setup(opts)

  if not Config.options.enabled then
    return
  end

  -- Schedule loading after VimEnter
  if vim.v.vim_did_enter == 0 then
    vim.api.nvim_create_autocmd("VimEnter", {
      once = true,
      callback = function()
        M.enable()
      end,
    })
  else
    vim.schedule(M.enable)
  end
end

return M
