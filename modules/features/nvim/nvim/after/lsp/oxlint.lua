-- Vite+ bundles oxlint inside its own node_modules, where lspconfig doesn't look, and
-- only `vp lint` reads the `lint` block of vite.config.ts. lspconfig's root_dir already
-- finds that config; this swaps the command.

---@type vim.lsp.Config
return {
  cmd = function(dispatchers, config)
    local root = config.root_dir
    local vp = root and vim.fs.joinpath(root, "node_modules/.bin/vp")
    if vp and vim.fn.executable(vp) == 1 then
      return vim.lsp.rpc.start({ vp, "lint", "--lsp" }, dispatchers, { cwd = root })
    end
    local oxlint = root and vim.fs.joinpath(root, "node_modules/.bin/oxlint")
    if not (oxlint and vim.fn.executable(oxlint) == 1) then
      oxlint = "oxlint"
    end
    return vim.lsp.rpc.start({ oxlint, "--lsp" }, dispatchers, { cwd = root })
  end,
}
