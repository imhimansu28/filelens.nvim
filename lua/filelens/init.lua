-- filelens.nvim: view PDFs, Office documents, images, and SVGs cleanly inside Neovim instead of binary garbage.
local M = {}

local docs = require 'filelens.docs'
local image = require 'filelens.image'

local defaults = {
  max_image_width = 80, -- Maximum image preview width in terminal columns at 100% zoom.
  command = 'FileLens', -- Set to false to disable the user command.
  doc_extensions = { 'pdf', 'docx', 'doc', 'xlsx', 'pptx', 'odt', 'rtf', 'epub' },
  image_extensions = { 'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'tiff', 'tif', 'ico', 'heic', 'heif', 'svg' },
}

local config = vim.deepcopy(defaults)

---@param ext string
---@return 'doc'|'image'|nil
local function classify(ext)
  if vim.tbl_contains(config.doc_extensions, ext) then
    return 'doc'
  end
  if vim.tbl_contains(config.image_extensions, ext) then
    return 'image'
  end
  return nil
end

---@param bufnr integer
local function bind_keys(bufnr, path, kind, ext)
  local function map(lhs, rhs, desc)
    vim.keymap.set('n', lhs, rhs, { buffer = bufnr, silent = true, desc = 'FileLens: ' .. desc })
  end

  map('q', '<cmd>bdelete<CR>', 'Close preview')
  map('o', function()
    vim.ui.open(path)
  end, 'Open in system app')
  map('r', function()
    M.open(bufnr, path)
  end, 'Reload preview')

  if kind == 'image' then
    map('+', function()
      vim.b[bufnr].filelens_zoom = math.min(2.0, (vim.b[bufnr].filelens_zoom or 1.0) + 0.25)
      M.open(bufnr, path)
    end, 'Zoom in')
    map('-', function()
      vim.b[bufnr].filelens_zoom = math.max(0.25, (vim.b[bufnr].filelens_zoom or 1.0) - 0.25)
      M.open(bufnr, path)
    end, 'Zoom out')
    map('0', function()
      vim.b[bufnr].filelens_zoom = 1.0
      M.open(bufnr, path)
    end, 'Reset zoom')
  end

  if ext == 'svg' then
    map('s', function()
      M.toggle_raw(bufnr)
    end, 'Toggle raw SVG source')
  end
end

---Render `path` into `bufnr` if it matches a configured document or image extension.
---@param bufnr? integer
---@param path? string
function M.open(bufnr, path)
  bufnr = (not bufnr or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr
  path = path or vim.b[bufnr].filelens_path or vim.api.nvim_buf_get_name(bufnr)
  if not path or path == '' then
    return
  end

  local ext = vim.fn.fnamemodify(path, ':e'):lower()
  local kind = classify(ext)
  if not kind then
    return
  end

  vim.b[bufnr].filelens_path = path
  vim.b[bufnr].filelens_kind = kind
  vim.b[bufnr].filelens_ext = ext
  vim.b[bufnr].filelens_raw = false

  if kind == 'doc' then
    docs.render(bufnr, path, ext)
  else
    image.render(bufnr, path, ext, {
      max_width = config.max_image_width,
      zoom = vim.b[bufnr].filelens_zoom or 1.0,
    })
  end

  bind_keys(bufnr, path, kind, ext)
end

---Toggle between visual preview and editable raw text source (useful for `.svg`).
---@param bufnr? integer
function M.toggle_raw(bufnr)
  bufnr = (not bufnr or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr
  local path = vim.b[bufnr].filelens_path or vim.api.nvim_buf_get_name(bufnr)
  if not path or path == '' then
    return
  end

  if vim.b[bufnr].filelens_raw then
    M.open(bufnr, path)
    return
  end

  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then
    vim.notify('Failed to read ' .. path, vim.log.levels.ERROR, { title = 'FileLens' })
    return
  end

  vim.bo[bufnr].modifiable = true
  vim.bo[bufnr].readonly = false
  vim.bo[bufnr].buftype = ''
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.bo[bufnr].modified = false
  vim.bo[bufnr].filetype = vim.b[bufnr].filelens_ext == 'svg' and 'xml' or ''
  vim.b[bufnr].filelens_raw = true
end

---@param opts? table
function M.setup(opts)
  config = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})

  local patterns = {}
  for _, ext in ipairs(config.doc_extensions) do
    table.insert(patterns, '*.' .. ext)
  end
  for _, ext in ipairs(config.image_extensions) do
    table.insert(patterns, '*.' .. ext)
  end

  local group = vim.api.nvim_create_augroup('filelens', { clear = true })
  vim.api.nvim_create_autocmd('BufReadCmd', {
    group = group,
    pattern = patterns,
    callback = function(args)
      M.open(args.buf, args.match)
    end,
  })

  if type(config.command) == 'string' and config.command ~= '' then
    pcall(vim.api.nvim_del_user_command, config.command)
    local actions = {
      reload = function()
        M.open(0)
      end,
      open = function()
        local path = vim.b[0].filelens_path or vim.api.nvim_buf_get_name(0)
        if path ~= '' then
          vim.ui.open(path)
        end
      end,
      raw = function()
        M.toggle_raw(0)
      end,
    }
    vim.api.nvim_create_user_command(config.command, function(cmd_opts)
      local sub = cmd_opts.args ~= '' and cmd_opts.args:lower() or 'reload'
      local fn = actions[sub]
      if not fn then
        vim.notify('Usage: :' .. config.command .. ' [reload|open|raw]', vim.log.levels.ERROR, { title = 'FileLens' })
        return
      end
      fn()
    end, {
      nargs = '?',
      complete = function()
        return { 'reload', 'open', 'raw' }
      end,
      desc = 'Reload preview, open in system app, or toggle raw source',
    })
  end
end

return M
