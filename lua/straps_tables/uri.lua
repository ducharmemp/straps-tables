local uri = vim.uri
if type(uri) == "table" and uri.from_buf then
  return { from_buf = uri.from_buf }
end
return { from_buf = vim.uri_from_bufnr }
