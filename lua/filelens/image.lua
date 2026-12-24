-- 24-bit truecolor Unicode half-block (▀) image renderer for Neovim buffers.
-- Works in any truecolor terminal without Kitty/Sixel protocol dependencies.
local M = {}

local ns = vim.api.nvim_create_namespace 'filelens-image'
local hl_cache = {}

---@param bytes integer
---@return string
local function format_size(bytes)
  if bytes >= 1024 * 1024 then
    return string.format('%.1f MB', bytes / (1024 * 1024))
  elseif bytes >= 1024 then
    return string.format('%.1f KB', bytes / 1024)
  end
  return string.format('%d B', bytes)
end

---@param n integer
---@return integer
local function quantize(n)
  -- Quantize to 32 steps per channel to keep highlight groups fast while staying visually smooth.
  return math.floor(n / 8) * 8
end

---@param r1 integer
---@param g1 integer
---@param b1 integer
---@param r2 integer
---@param g2 integer
---@param b2 integer
---@return string
local function pixel_hl(r1, g1, b1, r2, g2, b2)
  local fg = string.format('#%02x%02x%02x', quantize(r1), quantize(g1), quantize(b1))
  local bg = string.format('#%02x%02x%02x', quantize(r2), quantize(g2), quantize(b2))
  local key = fg .. bg
  local group = hl_cache[key]
  if not group then
    group = 'FileLensPx_' .. fg:sub(2) .. '_' .. bg:sub(2)
    vim.api.nvim_set_hl(0, group, { fg = fg, bg = bg })
    hl_cache[key] = group
  end
  return group
end

---@param data string
---@param pos integer
---@return integer
local function u16(data, pos)
  local b1, b2 = data:byte(pos, pos + 1)
  return b1 + b2 * 256
end

---@param data string
---@param pos integer
---@return integer
local function u32(data, pos)
  local b1, b2, b3, b4 = data:byte(pos, pos + 3)
  return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
end

---@param data string
---@param pos integer
---@return integer
local function i32(data, pos)
  local val = u32(data, pos)
  return val >= 2147483648 and (val - 4294967296) or val
end

-- Return the active Normal background RGB for alpha-blending transparent PNGs/SVGs.
---@return integer, integer, integer
local function normal_bg_rgb()
  local bg = vim.api.nvim_get_hl(0, { name = 'Normal', link = false }).bg
  if not bg then
    return vim.o.background == 'light' and 249 or 24, vim.o.background == 'light' and 245 or 24, vim.o.background == 'light' and 215 or 24
  end
  return math.floor(bg / 65536) % 256, math.floor(bg / 256) % 256, bg % 256
end

-- Parse an uncompressed 24-bit or 32-bit BMP (BI_RGB or BI_BITFIELDS) into width, height, and pixel getter.
---@param bmp_path string
---@return integer|nil, integer|nil, (fun(x: integer, y: integer): integer, integer, integer)|nil
local function read_bmp(bmp_path)
  local f = io.open(bmp_path, 'rb')
  if not f then
    return nil, nil, nil
  end
  local data = f:read '*a'
  f:close()
  if not data or #data < 54 or data:sub(1, 2) ~= 'BM' then
    return nil, nil, nil
  end

  local offset = u32(data, 11)
  local width = i32(data, 19)
  local raw_height = i32(data, 23)
  local bpp = u16(data, 29)
  local compression = u32(data, 31)
  -- macOS `sips` writes 32-bit RGBA PNGs as BI_BITFIELDS (compression=3) BGRA BMPs.
  local valid_comp = compression == 0 or (compression == 3 and bpp == 32)
  if width <= 0 or raw_height == 0 or (bpp ~= 24 and bpp ~= 32) or not valid_comp then
    return nil, nil, nil
  end

  local top_down = raw_height < 0
  local height = math.abs(raw_height)
  local bytes_per_px = bpp / 8
  local stride = math.floor((width * bytes_per_px + 3) / 4) * 4
  local bg_r, bg_g, bg_b = normal_bg_rgb()

  local function get_rgb(x, y)
    local row = top_down and y or (height - 1 - y)
    local idx = offset + row * stride + x * bytes_per_px + 1
    if bpp == 32 then
      local b, g, r, a = data:byte(idx, idx + 3)
      r, g, b, a = r or 0, g or 0, b or 0, a or 255
      if a < 255 then
        local alpha = a / 255
        r = math.floor(r * alpha + bg_r * (1 - alpha) + 0.5)
        g = math.floor(g * alpha + bg_g * (1 - alpha) + 0.5)
        b = math.floor(b * alpha + bg_b * (1 - alpha) + 0.5)
      end
      return r, g, b
    end
    local b, g, r = data:byte(idx, idx + 2)
    return r or 0, g or 0, b or 0
  end

  return width, height, get_rgb
end

-- Convert any image (including SVG) to a resized uncompressed BMP in `tmpdir`.
---@param path string
---@param ext string
---@param max_px integer
---@param tmpdir string
---@return string|nil
local function to_bmp(path, ext, max_px, tmpdir)
  local out_bmp = tmpdir .. '/preview.bmp'
  local source = path

  if ext == 'svg' then
    if vim.fn.executable 'qlmanage' == 1 then
      -- macOS QuickLook renders SVG cleanly to PNG before sips converts to BMP.
      local res = vim.system({ 'qlmanage', '-t', '-s', tostring(max_px * 2), '-o', tmpdir, path }):wait()
      local rendered = tmpdir .. '/' .. vim.fn.fnamemodify(path, ':t') .. '.png'
      if res.code == 0 and vim.uv.fs_stat(rendered) then
        source = rendered
      end
    end
  end

  if vim.fn.executable 'sips' == 1 then
    local res = vim.system({ 'sips', '-Z', tostring(max_px), '-s', 'format', 'bmp', source, '--out', out_bmp }):wait()
    if res.code == 0 and vim.uv.fs_stat(out_bmp) then
      return out_bmp
    end
  end

  local magick = vim.fn.executable 'magick' == 1 and 'magick' or (vim.fn.executable 'convert' == 1 and 'convert' or nil)
  if magick then
    local res = vim.system({ magick, source, '-resize', string.format('%dx%d>', max_px, max_px), '-type', 'TrueColor', 'BMP3:' .. out_bmp }):wait()
    if res.code == 0 and vim.uv.fs_stat(out_bmp) then
      return out_bmp
    end
  end

  return nil
end

---@param path string
---@param ext string
---@return string
local function image_meta(path, ext)
  local stat = vim.uv.fs_stat(path)
  local parts = { ext:upper() }
  if stat then
    table.insert(parts, format_size(stat.size))
  end
  if ext ~= 'svg' and vim.fn.executable 'sips' == 1 then
    local res = vim.system({ 'sips', '-g', 'pixelWidth', '-g', 'pixelHeight', path }, { text = true }):wait()
    if res.code == 0 then
      local w = (res.stdout or ''):match 'pixelWidth:%s*(%d+)'
      local h = (res.stdout or ''):match 'pixelHeight:%s*(%d+)'
      if w and h then
        table.insert(parts, 1, w .. 'x' .. h)
      end
    end
  end
  return table.concat(parts, ' | ')
end

---Render an image into `bufnr` using 24-bit truecolor half-block (`▀`) cells.
---@param bufnr integer
---@param path string
---@param ext string
---@param opts { max_width: integer, zoom: number }
function M.render(bufnr, path, ext, opts)
  local win_w = math.max(20, vim.api.nvim_win_get_width(0) - 4)
  local max_px = math.max(16, math.min(160, math.floor(math.min(opts.max_width, win_w) * opts.zoom)))

  local tmpdir = vim.fn.tempname()
  vim.fn.mkdir(tmpdir, 'p')
  local bmp_path = to_bmp(path, ext, max_px, tmpdir)
  local w, h, get_rgb = nil, nil, nil
  if bmp_path then
    w, h, get_rgb = read_bmp(bmp_path)
  end
  vim.fn.delete(tmpdir, 'rf')

  local name = vim.fn.fnamemodify(path, ':t')
  local svg_hint = ext == 'svg' and ', `[s]` raw SVG' or ''
  local header = {
    string.format(' %s  (%s)  [%d%%]', name, image_meta(path, ext), math.floor(opts.zoom * 100)),
    string.format(' [+]/[-] zoom, [0] reset, [o] open in app%s, [r] reload, [q] close', svg_hint),
    ' ' .. string.rep('─', math.min(72, win_w)),
    '',
  }

  local lines = vim.deepcopy(header)
  local highlights = {}

  if w and h and get_rgb then
    local row_text = ' ' .. string.rep('▀', w)
    for y = 0, h - 1, 2 do
      local buf_row = #lines
      table.insert(lines, row_text)
      local y2 = math.min(y + 1, h - 1)
      local col = 1
      for x = 0, w - 1 do
        local r1, g1, b1 = get_rgb(x, y)
        local r2, g2, b2 = get_rgb(x, y2)
        local hl = pixel_hl(r1, g1, b1, r2, g2, b2)
        -- `▀` is 3 UTF-8 bytes.
        table.insert(highlights, { buf_row, col, col + 3, hl })
        col = col + 3
      end
    end
  else
    table.insert(lines, ' Could not render preview (requires macOS `sips`/`qlmanage` or ImageMagick `magick`).')
    table.insert(lines, ' Press `o` to open in your system viewer.')
  end

  vim.bo[bufnr].modifiable = true
  vim.bo[bufnr].readonly = false
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

  for _, item in ipairs(highlights) do
    vim.api.nvim_buf_set_extmark(bufnr, ns, item[1], item[2], { end_col = item[3], hl_group = item[4] })
  end

  vim.bo[bufnr].buftype = 'nofile'
  vim.bo[bufnr].swapfile = false
  vim.bo[bufnr].modified = false
  vim.bo[bufnr].modifiable = false
  vim.bo[bufnr].readonly = true
  vim.bo[bufnr].filetype = 'filelens'
end

return M
