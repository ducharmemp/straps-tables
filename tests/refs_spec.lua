dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local refs = require("straps_tables.refs")
local uv = vim.uv or vim.loop

local root = uv.fs_realpath(vim.fn.tempname()) or vim.fn.tempname()
vim.fn.mkdir(root, "p")
root = uv.fs_realpath(root)
vim.fn.mkdir(root .. "/other", "p")

local function write(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
  return path
end

local plain = write(root .. "/plain.lua", "local a = 1\nlocal b = 2\nreturn a + b\n")

teardown(function()
  vim.fn.delete(root, "rf")
end)

local function wipe_buffers()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(b) ~= "" then pcall(vim.api.nvim_buf_delete, b, { force = true }) end
  end
end

describe("refs.absolute", function()
  it("expands a bare ~ to the home directory", function()
    assert.are.equal(vim.fs.normalize(vim.fn.expand("~")), refs.absolute("~"))
  end)
end)

describe("refs.check_jump", function()
  after_each(wipe_buffers)

  it("accepts a regular file and returns its real path", function()
    assert.same({ plain }, { refs.check_jump(plain) })
  end)

  it("refuses a missing file, a directory, a FIFO and a file over 4 MiB without blocking", function()
    assert.equals("no such file: " .. root .. "/nothing", select(2, refs.check_jump(root .. "/nothing")))
    vim.fn.mkdir(root .. "/dir", "p")
    assert.equals("not a regular file: " .. root .. "/dir", select(2, refs.check_jump(root .. "/dir")))
    local fifo = root .. "/pipe"
    assert.equals(0, os.execute("mkfifo " .. vim.fn.shellescape(fifo)))
    assert.equals("not a regular file: " .. fifo, select(2, refs.check_jump(fifo)))
    local big = write(root .. "/big.txt", string.rep("x", refs.MAX_BYTES + 1))
    assert.equals(big .. " exceeds 4194304 bytes", select(2, refs.check_jump(big)))
    assert.is_not_nil(refs.check_jump(write(root .. "/limit.txt", string.rep("x", refs.MAX_BYTES))))
  end)

  it("refuses an unreadable file", function()
    local p = write(root .. "/locked.txt", "x\n")
    finally(function() uv.fs_chmod(p, 420) end)
    uv.fs_chmod(p, 0)
    assert.equals("not readable: " .. p, select(2, refs.check_jump(p)))
  end)

  it("refuses a file read through the gzip plugin's autocommands", function()
    vim.cmd("runtime plugin/gzip.vim")
    finally(function()
      pcall(vim.api.nvim_del_augroup_by_name, "gzip")
      vim.g.loaded_gzip = nil
    end)
    local gz = write(root .. "/data.txt.gz", "not really gzip\n")
    assert.matches("data%.txt%.gz is read through an autocommand for %*%.gz$", select(2, refs.check_jump(gz)))
  end)

  it("names the path it was given, not its symlink target", function()
    local link = root .. "/dir-link"
    assert.is_true(uv.fs_symlink(root .. "/other", link))
    finally(function() uv.fs_unlink(link) end)
    assert.equals("not a regular file: " .. link, select(2, refs.check_jump(link)))
  end)

  it("collapses .. before resolving symlinks", function()
    vim.fn.mkdir(root .. "/a/deep", "p")
    local link = root .. "/l"
    assert.is_true(uv.fs_symlink(root .. "/a/deep", link))
    finally(function() uv.fs_unlink(link) end)
    assert.equals(plain, refs.check_jump(link .. "/../plain.lua"))
  end)

  it("returns a loaded buffer whose file became unreadable, grew past 4 MiB or matches a reader autocommand", function()
    local p = write(root .. "/loaded-locked.txt", "x\n")
    local b = vim.fn.bufadd(p)
    vim.fn.bufload(b)
    finally(function() uv.fs_chmod(p, 420) end)
    uv.fs_chmod(p, 0)
    local unreadable = { refs.check_jump(p) }
    uv.fs_chmod(p, 420)
    local big = write(root .. "/loaded-big.txt", "x\n")
    local bb = vim.fn.bufadd(big)
    vim.fn.bufload(bb)
    write(big, string.rep("x", refs.MAX_BYTES + 1))
    local grown = { refs.check_jump(big) }
    local custom = write(root .. "/loaded.custom2", "x\n")
    local cb = vim.fn.bufadd(custom)
    vim.fn.bufload(cb)
    local id = vim.api.nvim_create_autocmd("BufReadCmd", { pattern = "*.custom2", callback = function() end })
    finally(function() vim.api.nvim_del_autocmd(id) end)
    local read_cmd = { refs.check_jump(custom) }
    assert.same({ { p, b }, { big, bb }, { custom, cb } }, { unreadable, grown, read_cmd })
  end)

  it("returns the loaded buffer for a file opened through a symlink", function()
    local link = root .. "/jump-link.lua"
    assert.is_true(uv.fs_symlink(plain, link))
    finally(function() uv.fs_unlink(link) end)
    local b = vim.fn.bufadd(link)
    vim.fn.bufload(b)
    local real, buf = refs.check_jump(plain)
    assert.equals(plain, real)
    assert.equals(b, buf)
  end)
end)

describe("refs.check_jump and the Straps key directory", function()
  it("opens a file in the Straps key directory", function()
    local saved = vim.env.XDG_CONFIG_HOME
    finally(function() vim.env.XDG_CONFIG_HOME = saved end)
    vim.env.XDG_CONFIG_HOME = root .. "/config"
    vim.fn.mkdir(root .. "/config/straps", "p")
    local key = write(root .. "/config/straps/anthropic_api_key", "secret\n")
    assert.equals(key, require("straps.oauth").config_dir() .. "/anthropic_api_key")
    assert.equals(key, refs.check_jump(key))
  end)
end)

describe("refs.check_jump readers", function()
  after_each(wipe_buffers)

  it("refuses a file matched by any BufReadCmd autocommand, outside the known reader groups", function()
    local id = vim.api.nvim_create_autocmd("BufReadCmd", { pattern = "*.custom", callback = function() end })
    finally(function() vim.api.nvim_del_autocmd(id) end)
    local p = write(root .. "/data.custom", "x\n")
    local _, err = refs.check_jump(p)
    assert.equals(p .. " is read through an autocommand for *.custom", err)
  end)
  it("escapes control characters in a shown path and a missing file", function()
    assert.are.equal("/tmp/a\\x1B[7mb\\xC2\\x9B", refs.shown("/tmp/a\27[7mb\194\155"))
    local _, err = refs.check_jump("/nonexistent/a\27[7mb")
    assert.are.equal("no such file: /nonexistent/a\\x1B[7mb", err)
  end)
end)
