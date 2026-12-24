-- Document extractor for PDF and Office formats (.pdf, .docx, .doc, .xlsx, .pptx, .odt, .rtf, .epub).
local M = {}

---@param cmd string[]
---@return boolean, string
local function run(cmd)
  local res = vim.system(cmd, { text = true }):wait()
  return res.code == 0, res.stdout or ''
end

---@return string|nil
local function office_script()
  return vim.api.nvim_get_runtime_file('python/extract_office.py', false)[1]
end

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

---@param path string
---@return string[]
local function header_lines(path, extra)
  local stat = vim.uv.fs_stat(path)
  local size = stat and format_size(stat.size) or 'unknown size'
  local name = vim.fn.fnamemodify(path, ':t')
  local meta = extra and (size .. ' | ' .. extra) or size
  return {
    '# ' .. name,
    '',
    string.format('> `%s` (%s) — `[o]` open in app, `[r]` reload, `[q]` close', path, meta),
    '',
    '---',
    '',
  }
end

---@param path string
---@return string[]
local function extract_pdf(path)
  local extra = nil
  if vim.fn.executable 'pdfinfo' == 1 then
    local ok, info = run { 'pdfinfo', path }
    if ok then
      local pages = info:match 'Pages:%s*(%d+)'
      if pages then
        extra = pages .. ' page(s)'
      end
    end
  end

  local lines = header_lines(path, extra)
  if vim.fn.executable 'pdftotext' ~= 1 then
    vim.list_extend(lines, { 'Install `pdftotext` (poppler) to view PDF text inside Neovim, or press `o` to open externally.' })
    return lines
  end

  local ok, text = run { 'pdftotext', '-layout', path, '-' }
  if not ok or vim.trim(text) == '' then
    vim.list_extend(lines, { '*(No extractable text found — this PDF may be scanned images. Press `o` to open externally.)*' })
    return lines
  end

  -- Split form-feed page breaks into readable section headers.
  local pages = vim.split(text, '\f', { plain = true })
  for idx, page in ipairs(pages) do
    local trimmed = vim.trim(page)
    if trimmed ~= '' then
      if #pages > 1 then
        table.insert(lines, string.format('## Page %d', idx))
        table.insert(lines, '')
      end
      vim.list_extend(lines, vim.split(page, '\n', { plain = true }))
      table.insert(lines, '')
    end
  end
  return lines
end

---@param path string
---@param ext string
---@return string[]
local function extract_office(path, ext)
  local lines = header_lines(path, ext:upper())
  local body = nil

  -- Use zero-dependency Python stdlib extractor first for structured XLSX tables and PPTX slides.
  if (ext == 'xlsx' or ext == 'pptx') and vim.fn.executable 'python3' == 1 then
    local script = office_script()
    if script then
      local ok, out = run { 'python3', script, path }
      if ok and vim.trim(out) ~= '' then
        body = out
      end
    end
  end

  -- Pandoc produces clean GitHub-Flavored Markdown for docx, odt, epub, rtf.
  if not body and (ext == 'docx' or ext == 'odt' or ext == 'epub' or ext == 'rtf') and vim.fn.executable 'pandoc' == 1 then
    local ok, out = run { 'pandoc', '-t', 'gfm', '--wrap=none', path }
    if ok and vim.trim(out) ~= '' then
      body = out
    end
  end

  -- macOS built-in textutil handles .doc, .docx, .rtf, .odt without external dependencies.
  if not body and (ext == 'doc' or ext == 'docx' or ext == 'rtf' or ext == 'odt') and vim.fn.executable 'textutil' == 1 then
    local ok, out = run { 'textutil', '-convert', 'txt', '-stdout', path }
    if ok and vim.trim(out) ~= '' then
      body = out
    end
  end

  -- Python stdlib fallback for docx/odt on Linux when pandoc is unavailable.
  if not body and (ext == 'docx' or ext == 'odt') and vim.fn.executable 'python3' == 1 then
    local script = office_script()
    if script then
      local ok, out = run { 'python3', script, path }
      if ok and vim.trim(out) ~= '' then
        body = out
      end
    end
  end

  if not body then
    vim.list_extend(lines, {
      string.format('Could not extract `.%s` (no supported converter found). Press `o` to open in your system app.', ext),
    })
    return lines
  end

  vim.list_extend(lines, vim.split(body, '\n', { plain = true }))
  return lines
end

---Render a PDF or Office document into `bufnr` as readable Markdown.
---@param bufnr integer
---@param path string
---@param ext string
function M.render(bufnr, path, ext)
  local lines = ext == 'pdf' and extract_pdf(path) or extract_office(path, ext)

  vim.bo[bufnr].modifiable = true
  vim.bo[bufnr].readonly = false
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.bo[bufnr].buftype = 'nofile'
  vim.bo[bufnr].swapfile = false
  vim.bo[bufnr].modified = false
  vim.bo[bufnr].modifiable = false
  vim.bo[bufnr].readonly = true
  vim.bo[bufnr].filetype = 'markdown'
end

return M
