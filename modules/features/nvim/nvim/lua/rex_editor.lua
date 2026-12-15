-- nvim's half of editing from a Rex popup (lazygit, the pi review picker). The
-- Rex half, modules/features/rex/config/rizesql/editor.lua, finds this nvim by
-- the socket it listens on and calls M.open over RPC. M.open opens the file in
-- a tab of its own and remembers the popup's block. When that tab closes, or
-- nvim quits with it still open, nvim runs editor_return on the popup's block,
-- which brings the popup back.
--
-- An nvim that editor.lua starts because none was running gets the popup in
-- REX_EDIT_BACK and goes back to it when it quits.

local M = {}

-- must match editor.lua. Under HOME rather than TMPDIR: a unix socket path is
-- capped at 104 bytes on macOS, and TMPDIR alone takes 49.
local SOCKETS = vim.fs.normalize("~/.cache/rex-nvim")

---@type table<integer, string> tabpage handle -> popup block id
local back_of_tab = {}

---@param block_id string
local function editor_return(block_id)
  local rex = vim.env.REX_BIN_DIR and (vim.env.REX_BIN_DIR .. "/rex") or "rex"
  local ok, job = pcall(vim.system, { rex, "do", "-b", block_id, "editor_return" })
  return ok and job or nil
end

--- Called by editor.lua through `nvim --server … --remote-expr`. Scheduled, so
--- the edit runs outside the RPC's expression evaluation, where opening a tab
--- isn't allowed.
---@param args { file: string, line: integer, back: string }
---@return integer
function M.open(args)
  vim.schedule(function()
    if vim.fn.mode():sub(1, 1) == "i" then
      vim.cmd.stopinsert()
    end
    -- a string: vim.cmd.tabedit counts +LINE as a second file and refuses it.
    vim.cmd(("tabedit +%d %s"):format(args.line or 1, vim.fn.fnameescape(args.file)))
    back_of_tab[vim.api.nvim_get_current_tabpage()] = args.back
  end)
  return 1
end

function M.setup()
  local block = vim.env.REX_BLOCK
  if not block then
    return
  end

  -- one nvim per pane owns the socket: the newest, since that's the one in
  -- the pane's foreground. A leftover file from an nvim that crashed is
  -- replaced too. A nested nvim takes it over and doesn't hand it back.
  vim.fn.mkdir(SOCKETS, "p", tonumber("700", 8))
  local sock = SOCKETS .. "/" .. block:gsub("^block:", "")
  if not pcall(vim.fn.serverstart, sock) then
    os.remove(sock)
    pcall(vim.fn.serverstart, sock)
  end

  local group = vim.api.nvim_create_augroup("rex_editor", {})

  vim.api.nvim_create_autocmd("TabClosed", {
    group = group,
    callback = function()
      for tab, back in pairs(back_of_tab) do
        if not vim.api.nvim_tabpage_is_valid(tab) then
          back_of_tab[tab] = nil
          editor_return(back)
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      -- the popup that was edited from last, so quitting returns to one popup.
      local back = vim.env.REX_EDIT_BACK
      for _, b in pairs(back_of_tab) do
        back = b
      end
      -- waits, or nvim exits before rex has the request.
      local job = back and editor_return(back)
      if job then
        job:wait(2000)
      end
    end,
  })
end

return M
