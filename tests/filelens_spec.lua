-- Standalone headless tests for filelens.nvim (run with: nvim --headless -u NONE -c 'set rtp^=.' -l tests/filelens_spec.lua).

local passed, failed = 0, 0

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print('PASS: ' .. name)
  else
    failed = failed + 1
    print('FAIL: ' .. name .. ' -> ' .. tostring(err))
  end
end

local tmpdir = vim.fn.tempname()
vim.fn.mkdir(tmpdir, 'p')

-- Generate real synthetic fixtures (XLSX, PPTX, DOCX, SVG, PNG) using Python stdlib.
local fixture_script = [[
import struct, sys, zipfile, zlib
from pathlib import Path

root = Path(sys.argv[1])

# 1. Minimal valid XLSX with 1 sheet and 2 rows.
with zipfile.ZipFile(root / "sample.xlsx", "w") as zf:
    zf.writestr("xl/workbook.xml", '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sales" sheetId="1" r:id="rId1"/></sheets></workbook>')
    zf.writestr("xl/_rels/workbook.xml.rels", '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>')
    zf.writestr("xl/sharedStrings.xml", '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si><t>Item</t></si><si><t>Price</t></si><si><t>Book</t></si></sst>')
    zf.writestr("xl/worksheets/sheet1.xml", '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row><row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>42</v></c></row></sheetData></worksheet>')

# 2. Minimal valid PPTX with 1 slide.
with zipfile.ZipFile(root / "sample.pptx", "w") as zf:
    zf.writestr("ppt/slides/slide1.xml", '<sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><cSld><spTree><sp><txBody><a:p><a:r><a:t>Quarterly Update</a:t></a:r></a:p><a:p><a:r><a:t>Revenue grew 20%</a:t></a:r></a:p></txBody></sp></spTree></cSld></sld>')

# 3. Minimal valid DOCX.
with zipfile.ZipFile(root / "sample.docx", "w") as zf:
    zf.writestr("word/document.xml", '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>Hello from DOCX</w:t></w:r></w:p></w:body></w:document>')

# 4. Minimal valid SVG.
(root / "sample.svg").write_text('<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64"><rect width="64" height="64" fill="#af3a03"/></svg>\n')

# 5. Minimal valid 4x4 RGB PNG and 4x4 RGBA PNG (with transparency).
def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
raw = b"".join(b"\x00" + b"\xaf\x3a\x03" * 4 for _ in range(4))
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 4, 4, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
(root / "sample.png").write_bytes(png)

raw_rgba = b"".join(b"\x00" + b"\xaf\x3a\x03\x80" * 4 for _ in range(4))
png_rgba = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 4, 4, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw_rgba)) + chunk(b"IEND", b"")
(root / "sample_rgba.png").write_bytes(png_rgba)
]]
local gen = vim.system({ 'python3', '-c', fixture_script, tmpdir }, { text = true }):wait()
assert(gen.code == 0, 'failed to generate fixtures: ' .. (gen.stderr or ''))

local filelens = require 'filelens'

test('setup registers :FileLens command and BufReadCmd autocmd', function()
  filelens.setup()
  assert(vim.fn.exists ':FileLens' == 2, ':FileLens command should exist')
  local acs = vim.api.nvim_get_autocmds { group = 'filelens', event = 'BufReadCmd' }
  assert(#acs > 0, 'BufReadCmd autocmd should be registered')
end)

test('XLSX renders sheet as Markdown table in readonly markdown buffer', function()
  vim.cmd('edit ' .. vim.fn.fnameescape(tmpdir .. '/sample.xlsx'))
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  assert(vim.bo.filetype == 'markdown', 'expected markdown filetype')
  assert(vim.bo.readonly == true and vim.bo.modifiable == false, 'preview should be readonly')
  assert(text:find('## Sheet: Sales', 1, true), 'missing sheet heading: ' .. text)
  assert(text:find('| Item | Price |', 1, true), 'missing table header: ' .. text)
  assert(text:find('| Book | 42 |', 1, true), 'missing table row: ' .. text)
end)

test('PPTX renders slide heading and bullet text', function()
  vim.cmd('edit ' .. vim.fn.fnameescape(tmpdir .. '/sample.pptx'))
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  assert(vim.bo.filetype == 'markdown')
  assert(text:find('## Slide 1', 1, true), 'missing slide heading')
  assert(text:find('Quarterly Update', 1, true), 'missing slide title')
  assert(text:find('Revenue grew 20%', 1, true), 'missing slide bullet')
end)

test('DOCX extracts readable text instead of binary zip garbage', function()
  vim.cmd('edit ' .. vim.fn.fnameescape(tmpdir .. '/sample.docx'))
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  assert(vim.bo.filetype == 'markdown')
  assert(text:find('Hello from DOCX', 1, true), 'missing docx text: ' .. text)
  assert(not text:find('PK\003\004', 1, true), 'raw zip bytes should not appear')
end)

test('PNG renders 24-bit half-block pixels with extmark highlights', function()
  vim.cmd('edit ' .. vim.fn.fnameescape(tmpdir .. '/sample.png'))
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local text = table.concat(lines, '\n')
  local ns = vim.api.nvim_get_namespaces()['filelens-image']
  assert(vim.bo.filetype == 'filelens')
  assert(text:find('sample.png', 1, true), 'missing image header')
  assert(text:find('▀', 1, true), 'expected half-block pixel rows')
  assert(#vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, {}) > 0, 'expected pixel highlight extmarks')
end)

test('RGBA PNG (32-bit BI_BITFIELDS BMP from sips) renders with alpha blending', function()
  vim.cmd('edit ' .. vim.fn.fnameescape(tmpdir .. '/sample_rgba.png'))
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  local ns = vim.api.nvim_get_namespaces()['filelens-image']
  assert(vim.bo.filetype == 'filelens')
  assert(text:find('▀', 1, true), 'expected half-block pixel rows for RGBA PNG')
  assert(#vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, {}) > 0, 'expected pixel highlight extmarks for RGBA PNG')
end)

test('SVG renders preview and toggles to editable raw XML via toggle_raw', function()
  vim.cmd('edit ' .. vim.fn.fnameescape(tmpdir .. '/sample.svg'))
  local preview_text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  assert(preview_text:find('sample.svg', 1, true), 'missing svg header')

  filelens.toggle_raw(0)
  local raw_text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  assert(vim.bo.modifiable == true, 'raw SVG should be editable')
  assert(vim.bo.filetype == 'xml', 'raw SVG should have xml filetype')
  assert(raw_text:find('<svg ', 1, true), 'expected raw SVG XML')

  filelens.toggle_raw(0)
  assert(vim.bo.filetype == 'filelens', 'should toggle back to visual preview')
end)

vim.fn.delete(tmpdir, 'rf')

print(string.format('\nResults: %d passed, %d failed', passed, failed))
if failed > 0 then
  vim.cmd 'cquit 1'
end
