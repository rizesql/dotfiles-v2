-- A course is one document: main.typ includes every note. Compiled alone, a note can't
-- see the labels of the others, so every cross-note link would be an error. Rooting at
-- the nearest main.typ and pinning it makes the server compile the whole course.
---@type vim.lsp.Config
return {
  root_markers = { "main.typ", ".git" },
  settings = {
    formatterMode = "typstyle",
    -- Reflow prose to the first guide line (lua/options.lua), not just code.
    formatterPrintWidth = 90,
    formatterProseWrap = true,
  },
  on_init = function(client)
    local main = client.root_dir and vim.fs.joinpath(client.root_dir, "main.typ")
    if main and vim.uv.fs_stat(main) then
      client:request("workspace/executeCommand", {
        command = "tinymist.pinMain",
        arguments = { main },
      })
    end
  end,
}
