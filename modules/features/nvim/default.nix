{
  flake.modules.nvim = { pkgs, config, ... }: {
    environment.systemPackages = [
      pkgs.neovim
      pkgs.tree-sitter

      # lua
      pkgs.lua-language-server
      pkgs.stylua

      # web. Servers only: linters, formatters and astro-ls come from each project's
      # node_modules (plugin/lsp.lua, plugin/conform.lua).
      pkgs.vtsls
      pkgs.vscode-langservers-extracted
      pkgs.css-variables-language-server
      pkgs.tailwindcss-language-server

      # typst. tinymist formats with its bundled typstyle; websocat carries
      # typst-preview.nvim's link to the preview server (plugin/typst.lua).
      pkgs.typst
      pkgs.tinymist
      pkgs.websocat

      # markdown. marksman resolves links and headings; rumdl lints and formats, reflowing
      # prose to the first guide line (rumdl.toml).
      pkgs.marksman
      pkgs.rumdl
    ];

    xdg.configFile."nvim".source = "${config.dotfiles.checkout}/modules/features/nvim/nvim";
    xdg.configFile."rumdl/rumdl.toml".source = ./rumdl.toml;
  };
}
