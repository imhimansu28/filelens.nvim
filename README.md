# filelens.nvim

View **PDFs**, **Office documents** (`.docx`, `.doc`, `.xlsx`, `.pptx`, `.odt`, `.rtf`, `.epub`), and **images / SVGs** (`.png`, `.jpg`, `.jpeg`, `.webp`, `.gif`, `.bmp`, `.tiff`, `.ico`, `.heic`, `.svg`) directly inside Neovim — instead of raw binary garbage.

- **Documents** are converted cleanly to Markdown in a readonly buffer (`filetype = 'markdown'`, so in-place Markdown renderers like `mdlens.nvim` automatically style headings and tables!).
- **Images & SVGs** are rendered in-place using **24-bit truecolor Unicode half-blocks (`▀`)**, which works in any truecolor terminal (`shellpresso`, iTerm2, Ghostty, Kitty, Alacritty, tmux, SSH) with no Kitty/Sixel protocol dependency.

## Supported Formats & Tools

| Format | Extraction / Rendering |
|---|---|
| `.pdf` | `pdftotext` + `pdfinfo` (Poppler) |
| `.xlsx`, `.pptx` | Built-in zero-dependency Python 3 stdlib (`zipfile` + `xml`) → Markdown tables / slides |
| `.docx`, `.odt`, `.rtf`, `.epub`, `.doc` | `pandoc` (GFM Markdown), macOS `textutil`, or Python stdlib fallback |
| `.png`, `.jpg`, `.webp`, `.gif`, `.bmp`, `.tiff`, `.heic`, `.ico` | macOS `sips` or ImageMagick `magick`/`convert` → 24-bit half-block preview |
| `.svg` | macOS `qlmanage` + `sips` or ImageMagick `magick` → preview, plus `s` to edit raw XML |

## Requirements

- **Neovim >= 0.10** with `termguicolors` enabled and a truecolor terminal (`COLORTERM=truecolor`).
- Optional system tools depending on which file types you open (on macOS, `sips`, `qlmanage`, `textutil`, and `python3` work out of the box; install `poppler` for PDFs and `pandoc` for rich Word/EPUB conversion).

## Installation

### Native `vim.pack` (Neovim 0.12+)

```lua
vim.pack.add { 'https://github.com/imhimansu28/filelens.nvim' }
require('filelens').setup()
```

### `lazy.nvim`

```lua
{
  'imhimansu28/filelens.nvim',
  opts = {},
}
```

### Local Development / Manual `runtimepath`

```lua
vim.opt.runtimepath:prepend '/path/to/filelens.nvim'
require('filelens').setup()
```

## Configuration

All options are optional. Defaults:

```lua
require('filelens').setup {
  max_image_width = 80, -- Max preview width in terminal columns at 100% zoom.
  command = 'FileLens', -- Set to false to skip creating a user command.
  doc_extensions = { 'pdf', 'docx', 'doc', 'xlsx', 'pptx', 'odt', 'rtf', 'epub' },
  image_extensions = { 'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'tiff', 'tif', 'ico', 'heic', 'heif', 'svg' },
}
```

## Keymaps & Commands

Inside any `filelens.nvim` preview buffer:

| Key | Context | Action |
|---|---|---|
| `o` | All previews | Open original file in system default app (`vim.ui.open`) |
| `r` | All previews | Reload / re-render from disk |
| `q` | All previews | Close preview buffer |
| `+` / `-` / `0` | Images & SVG | Zoom in / zoom out / reset zoom (100%) |
| `s` | `.svg` | Toggle between visual preview and editable raw XML source |

Commands: `:FileLens reload`, `:FileLens open`, `:FileLens raw`.

## Running Tests

Run the standalone headless test suite in a clean Neovim environment (`-u NONE`):

```sh
nvim --headless -u NONE -c 'set rtp^=.' -l tests/filelens_spec.lua
```

## Limitations

- **Image resolution**: Terminal half-block (`▀`) rendering is limited to 1×2 pixels per character cell — great for quick inspection, not pixel-exact design review (press `o` to open full-resolution in Preview).
- **Scanned PDFs**: `pdftotext` only extracts embedded text; image-only scanned PDFs show a hint to press `o`.
- **Readonly previews**: Office/PDF previews are readonly; `.svg` supports toggling to editable raw XML via `s`.
- **Legacy `.xls`/`.ppt` (binary OLE)**: Only modern OpenXML `.xlsx`/`.pptx` are extracted via the Python stdlib helper (`.doc` is supported on macOS via `textutil`).

## License

MIT — see [LICENSE](LICENSE).
