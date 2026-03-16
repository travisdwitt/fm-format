# fm-format

A Neovim plugin that formats FileMaker calculations (`.fmfn` files). Requires the [tree-sitter-fm](https://github.com/travisdwitt/tree-sitter-fm) parser.

## Install

### lazy.nvim

```lua
{ "travisdwitt/fm-format", opts = {} }
```

### packer.nvim

```lua
use {
  "travisdwitt/fm-format",
  config = function()
    require("fm-format").setup()
  end,
}
```

### vim-plug

```vim
Plug 'travisdwitt/fm-format'
```

Then in your config:

```lua
require("fm-format").setup()
```

### Manual

Clone the repo into your Neovim packages directory:

```sh
git clone https://github.com/travisdwitt/fm-format.git \
  ~/.local/share/nvim/site/pack/plugins/start/fm-format
```

Then add to your config:

```lua
require("fm-format").setup()
```

## Usage

```
:FmFormat
```

## Options

```lua
require("fm-format").setup({
  indent_size = 2,       -- spaces per indent level
  print_width = 80,      -- line width before wrapping
  space_in_parens = true, -- Trim ( $x ) vs Trim($x)
  format_on_save = false, -- auto-format .fmfn files on save
})
```

All options shown are defaults.
