if vim.g.loaded_chword then
  return
end
vim.g.loaded_chword = 1

require("chword").register_plug_mappings()
