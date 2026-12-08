local vim_util = require("chword.vim_util")

local M = {}

local DEFAULT_REPO = "ZWindL/chword.nvim"

local function run_cmd(cmd, cwd)
  local ok, obj_or_err = pcall(vim.system, cmd, { cwd = cwd, text = true })
  if not ok then
    return false, "", tostring(obj_or_err)
  end
  local res = obj_or_err:wait()
  return res.code == 0, vim.trim(res.stdout or ""), vim.trim(res.stderr or "")
end

---Infer `owner/repo` from git origin remote URL when available.
---@param root string
---@return string
function M.detect_repo(root)
  if vim.env.CHWORD_REPO and vim.env.CHWORD_REPO ~= "" then
    return vim.env.CHWORD_REPO
  end
  if vim.fn.executable("git") == 1 then
    local ok, url = run_cmd({ "git", "remote", "get-url", "origin" }, root)
    if ok and url ~= "" then
      local slug = url:match("github%.com[:/]([%w%._%-]+/[%w%._%-]+)")
      if slug then
        return (slug:gsub("%.git$", ""))
      end
    end
  end
  return DEFAULT_REPO
end

---Detect exact git tag on HEAD (e.g. `v0.1.0`), or nil if not on a tagged release.
---@param root string
---@return string?
function M.detect_tag(root)
  if vim.fn.executable("git") ~= 1 then
    return nil
  end
  local ok, tag = run_cmd({ "git", "describe", "--tags", "--exact-match" }, root)
  if ok and tag ~= "" then
    return tag
  end
  return nil
end

---Construct download URLs for the prebuilt binary and optional SHA256SUMS.txt.
---@param repo string
---@param asset string
---@param version? string
---@return string asset_url
---@return string checksums_url
function M.release_urls(repo, asset, version)
  local base
  if version and version ~= "" and version ~= "latest" then
    base = string.format("https://github.com/%s/releases/download/%s", repo, version)
  else
    base = string.format("https://github.com/%s/releases/latest/download", repo)
  end
  return base .. "/" .. asset, base .. "/SHA256SUMS.txt"
end

---Compute lowercase SHA-256 hex digest of `file_path` using OS-native CLI tools.
---@param file_path string
---@return string?
local function compute_sha256(file_path)
  if vim.fn.executable("sha256sum") == 1 then
    local ok, out = run_cmd({ "sha256sum", file_path })
    if ok then
      return out:match("^(%x+)")
    end
  elseif vim.fn.executable("shasum") == 1 then
    local ok, out = run_cmd({ "shasum", "-a", "256", file_path })
    if ok then
      return out:match("^(%x+)")
    end
  elseif vim.fn.executable("certutil") == 1 then
    local ok, out = run_cmd({ "certutil", "-hashfile", file_path, "SHA256" })
    if ok then
      for line in out:gmatch("[^\r\n]+") do
        local hex = line:gsub("%s+", "")
        if #hex == 64 and hex:match("^%x+$") then
          return hex:lower()
        end
      end
    end
  end
  return nil
end

local function parse_expected_sha256(checksums_text, asset_name)
  for line in checksums_text:gmatch("[^\r\n]+") do
    local hash, name = line:match("^(%x+)%s+%*?(.+)$")
    if hash and name == asset_name then
      return hash:lower()
    end
  end
  return nil
end

local function download_with_curl(url, dest_path, extra_args)
  local curl_bin = vim_util.is_windows() and (vim.fn.executable("curl.exe") == 1 and "curl.exe" or "curl") or "curl"
  if vim.fn.executable(curl_bin) ~= 1 then
    return false, "`curl` not found in PATH"
  end

  local cmd = {
    curl_bin,
    "-fsSL",
    "--retry",
    "2",
    "--connect-timeout",
    "15",
  }
  for _, arg in ipairs(extra_args or {}) do
    cmd[#cmd + 1] = arg
  end
  cmd[#cmd + 1] = "-o"
  cmd[#cmd + 1] = dest_path
  cmd[#cmd + 1] = url

  local ok, _, err = run_cmd(cmd)
  if not ok then
    return false, err ~= "" and err or ("curl failed for " .. url)
  end
  return true, nil
end

local function download_with_powershell(url, dest_path)
  local ps_bin = vim.fn.executable("pwsh") == 1 and "pwsh"
    or (vim.fn.executable("powershell") == 1 and "powershell" or nil)
  if not ps_bin then
    return false, "powershell not found in PATH"
  end

  -- Escape single quotes for PowerShell single-quoted string literals.
  local safe_url = url:gsub("'", "''")
  local safe_dst = dest_path:gsub("'", "''")
  local script = string.format(
    "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; "
      .. "Invoke-WebRequest -UseBasicParsing -Uri '%s' -OutFile '%s'",
    safe_url,
    safe_dst
  )
  local ok, _, err = run_cmd({ ps_bin, "-NoProfile", "-NonInteractive", "-Command", script })
  if not ok then
    return false, err ~= "" and err or ("PowerShell download failed for " .. url)
  end
  return true, nil
end

local function download_file(url, dest_path)
  local ok, err = download_with_curl(url, dest_path)
  if ok then
    return true, nil
  end

  if vim_util.is_windows() then
    -- Windows Schannel curl often fails on CRL/OCSP checks behind proxies; retry with --ssl-no-revoke.
    local retry_ok = download_with_curl(url, dest_path, { "--ssl-no-revoke" })
    if retry_ok then
      return true, nil
    end
    -- Final fallback on Windows: native PowerShell Invoke-WebRequest.
    local ps_ok, ps_err = download_with_powershell(url, dest_path)
    if ps_ok then
      return true, nil
    end
    return false, string.format("%s; PowerShell fallback failed: %s", tostring(err), tostring(ps_err))
  end

  return false, err
end

---Download a prebuilt shared library from GitHub Releases into `lua/chword/`.
---@param opts? { repo?: string, version?: string, verify_checksum?: boolean }
---@return boolean ok
---@return string message
function M.download_prebuilt(opts)
  opts = opts or {}
  local root = vim_util.plugin_root()
  local triple, asset = vim_util.prebuilt_target()
  if not triple or not asset then
    return false, "no prebuilt binary available for this OS/architecture"
  end

  local repo = opts.repo or M.detect_repo(root)
  local version = opts.version or M.detect_tag(root)
  local asset_url, sums_url = M.release_urls(repo, asset, version)

  local dst_path = vim_util.join_path(root, "lua", "chword", vim_util.lib_filename())
  local tmp_path = dst_path .. ".tmp"
  local sums_tmp = dst_path .. ".sha256.tmp"

  local ok, err = download_file(asset_url, tmp_path)
  if not ok then
    pcall(vim.uv.fs_unlink, tmp_path)
    return false, string.format("failed to download %s (%s)", asset_url, tostring(err))
  end

  local stat = vim.uv.fs_stat(tmp_path)
  if not stat or stat.size < 1024 then
    pcall(vim.uv.fs_unlink, tmp_path)
    return false, "downloaded artifact is empty or truncated"
  end

  -- Verify SHA-256 when checksum file is published alongside the release.
  if opts.verify_checksum ~= false then
    local sums_ok = download_file(sums_url, sums_tmp)
    if sums_ok then
      local lines = vim.fn.readfile(sums_tmp)
      pcall(vim.uv.fs_unlink, sums_tmp)
      local expected = parse_expected_sha256(table.concat(lines, "\n"), asset)
      if expected then
        local actual = compute_sha256(tmp_path)
        if actual and actual ~= expected then
          pcall(vim.uv.fs_unlink, tmp_path)
          return false, string.format("SHA-256 mismatch for %s (expected %s, got %s)", asset, expected, actual)
        end
      end
    else
      pcall(vim.uv.fs_unlink, sums_tmp)
    end
  end

  if not vim_util.is_windows() then
    pcall(vim.uv.fs_chmod, tmp_path, 493) -- 0755
  end

  pcall(vim.uv.fs_unlink, dst_path)
  local rename_ok, rename_err = vim.uv.fs_rename(tmp_path, dst_path)
  if not rename_ok then
    pcall(vim.uv.fs_unlink, tmp_path)
    local hint = vim_util.is_windows() and " (if chword.dll is currently loaded, restart Neovim and retry)" or ""
    return false, "failed to install downloaded binary: " .. tostring(rename_err) .. hint
  end

  return true, string.format("downloaded prebuilt %s (%s) -> %s", asset, version or "latest", dst_path)
end

---Compile the Rust cdylib from source using `cargo build --release`.
---@return boolean ok
---@return string message
function M.build_from_source()
  local root = vim_util.plugin_root()
  if vim.fn.executable("cargo") ~= 1 then
    return false, "`cargo` not found in PATH (install Rust from https://rustup.rs)"
  end

  local ok, _, err = run_cmd({ "cargo", "build", "--release" }, root)
  if not ok then
    return false, "cargo build failed: " .. err
  end

  local fname = vim_util.lib_filename()
  local src_lib = vim_util.join_path(root, "target", "release", fname)
  local dst_lib = vim_util.join_path(root, "lua", "chword", fname)

  local copy_ok, copy_err = vim.uv.fs_copyfile(src_lib, dst_lib)
  if not copy_ok then
    local hint = vim_util.is_windows() and " (if chword.dll is currently loaded, restart Neovim and retry)" or ""
    return false, string.format("failed to copy %s -> %s (%s)%s", src_lib, dst_lib, tostring(copy_err), hint)
  end

  return true, "built from source -> " .. dst_lib
end

---Install the native library: tries prebuilt GitHub Release first, then falls back to Cargo.
---@param opts? { repo?: string, version?: string, force_source?: boolean, verify_checksum?: boolean }
function M.build(opts)
  opts = opts or {}
  local force_source = opts.force_source or vim.env.CHWORD_BUILD_FROM_SOURCE == "1"

  if not force_source then
    local dl_ok, dl_msg = M.download_prebuilt(opts)
    if dl_ok then
      require("chword.ffi").reset()
      print("[chword.nvim] " .. dl_msg)
      return
    end
    print("[chword.nvim] Prebuilt download skipped (" .. dl_msg .. "), falling back to local cargo build...")
  end

  local src_ok, src_msg = M.build_from_source()
  if not src_ok then
    error("[chword.nvim] " .. src_msg)
  end

  require("chword.ffi").reset()
  print("[chword.nvim] " .. src_msg)
end

return M
