-- minecut for DaVinci Resolve Studio: Lua panel + timeline builder.
--
-- Resolve's built-in LuaJIT runs this file without a system Python install.
-- The engine is still a separate program: the installer provides its own
-- virtualenv, and a future native engine binary is preferred when present.
--
-- Headless use from Fusion:
--   MINECUT_HEADLESS=true; dofile([[.../minecut.lua]])
-- The headless run analyzes with saved settings, builds, and writes
-- <minecut home>/work/last-result.json.

local chunk_arg = ...
local unpack_values = table.unpack or unpack
local M = {}

local jit_table = rawget(_G, "jit")
local package_config = type(package) == "table" and package.config or "/"
local IS_WINDOWS = (jit_table and jit_table.os == "Windows")
  or package_config:sub(1, 1) == "\\"
  or os.getenv("OS") == "Windows_NT"
local DIR_SEP = IS_WINDOWS and "\\" or "/"
local HOME_DIR = IS_WINDOWS
  and (os.getenv("USERPROFILE") or os.getenv("HOME") or "")
  or (os.getenv("HOME") or os.getenv("USERPROFILE") or "")
local env_home = os.getenv("MINECUT_HOME")
if not env_home then
  local global_home = rawget(_G, "MINECUT_HOME")
  if type(global_home) == "string" then env_home = global_home end
end
M.MINECUT_HOME = env_home or (HOME_DIR .. DIR_SEP .. ".minecut")
M._IS_WINDOWS = IS_WINDOWS

local WIN_ID = "minecutWin"
local TOOL_DIRS = { "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin" }
local PARAM_DEFAULTS = {
  unit = "seconds",
  before = 0.20,
  after = 0.50,
  threshold = 0.75,
  remove_duplicates = true,
  keep_every = 1,
}
M.PARAM_DEFAULTS = PARAM_DEFAULTS


local JSON_NULL = setmetatable({}, { __tostring = function() return "null" end })

local function present(value)
  return value ~= nil and value ~= JSON_NULL
end

local function trunc(number)
  local integer = math.modf(number)
  return integer
end

local function to_int(value, default)
  local number = tonumber(value)
  if number == nil then return default end
  return trunc(number)
end

-- Python's round(), used by the original builder, chooses the even integer
-- at a half. Resolve's frame arithmetic otherwise matches LuaJIT doubles.
local function round_half_even(number)
  local lower = math.floor(number)
  local fraction = number - lower
  if fraction > 0.5 then return lower + 1 end
  if fraction < 0.5 then return lower end
  if lower % 2 == 0 then return lower end
  return lower + 1
end

local function trim(text)
  return (tostring(text):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function starts_with(text, prefix)
  return tostring(text):sub(1, #prefix) == prefix
end

local function list_values(value)
  if not present(value) then return {} end
  if type(value) ~= "table" then return { value } end
  -- Resolve's Lua lists carry an extra non-numeric key next to the numbered
  -- items, so when numbered keys exist, only those are list entries.
  local keys, numeric = {}, {}
  for key in pairs(value) do
    keys[#keys + 1] = key
    if type(key) == "number" then numeric[#numeric + 1] = key end
  end
  if #numeric > 0 then keys = numeric end
  table.sort(keys, function(a, b)
    if type(a) == "number" and type(b) == "number" then return a < b end
    return tostring(a) < tostring(b)
  end)
  local result = {}
  for _, key in ipairs(keys) do result[#result + 1] = value[key] end
  return result
end

local function copy_table(value)
  local result = {}
  for key, item in pairs(value or {}) do result[key] = item end
  return result
end

local function sorted_keys(value)
  local keys = {}
  for key in pairs(value or {}) do keys[#keys + 1] = tostring(key) end
  table.sort(keys)
  return keys
end

local ErrorMT = {
  __tostring = function(err) return err.message end,
}

local function raise(message)
  error(setmetatable({ minecut = true, message = tostring(message) }, ErrorMT), 0)
end

local function error_message(err)
  if type(err) == "table" and err.message then return tostring(err.message) end
  return tostring(err)
end

local function is_minecut_error(err)
  return type(err) == "table" and err.minecut == true
end

local function with_log_hint(message, log_path)
  local text = tostring(message)
  if text:find(log_path, 1, true) then return text end
  if text:sub(-1) == "." then return text .. " See " .. log_path .. "." end
  return text .. ". See " .. log_path .. "."
end


local function path_join(left, right)
  left = tostring(left or "")
  right = tostring(right or "")
  if left == "" then return right end
  if right == "" then return left end
  if right:sub(1, 1) == "/" or right:match("^%a:[/\\]") or right:sub(1, 2) == "\\\\" then
    return right
  end
  local separator = DIR_SEP
  if left:find("\\", 1, true) and not left:find("/", 1, true) then separator = "\\" end
  if left:sub(-1) == "/" or left:sub(-1) == "\\" then return left .. right end
  return left .. separator .. right
end

local function path_basename(path)
  return tostring(path or ""):match("([^/\\]+)$") or tostring(path or "")
end

local function path_dir(path)
  path = tostring(path or "")
  local directory = path:match("^(.*)[/\\][^/\\]+$")
  if directory and directory ~= "" then return directory end
  if path:sub(1, 1) == "/" or path:sub(1, 1) == "\\" then return path:sub(1, 1) end
  return "."
end

local function path_stem(path)
  local name = path_basename(path)
  return name:match("^(.*)%.[^.]+$") or name
end

local function expand_user(path)
  path = tostring(path or "")
  if path == "~" then return HOME_DIR end
  if starts_with(path, "~/") or starts_with(path, "~\\") then
    return HOME_DIR .. path:sub(2)
  end
  return path
end

local function is_file(path)
  if type(path) ~= "string" or path == "" then return false end
  local handle = io.open(path, "rb")
  if not handle then return false end
  handle:close()
  return true
end

local function read_file(path)
  local handle, err = io.open(path, "rb")
  if not handle then return nil, err end
  local data = handle:read("*a")
  handle:close()
  return data
end

local function write_file(path, data)
  local handle, err = io.open(path, "wb")
  if not handle then return nil, err end
  local ok, write_err = handle:write(data)
  handle:close()
  if not ok then return nil, write_err end
  return true
end

local function append_file(path, data)
  local handle, err = io.open(path, "ab")
  if not handle then return nil, err end
  local ok, write_err = handle:write(data)
  handle:close()
  if not ok then return nil, write_err end
  return true
end

local function shell_quote(value)
  value = tostring(value)
  if IS_WINDOWS then
    -- Windows paths cannot contain quotes. Double quotes protect spaces and
    -- shell metacharacters in the installer-provided absolute paths.
    return '"' .. value:gsub('"', '""') .. '"'
  end
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function mkdir_p(path)
  path = expand_user(path)
  if path == "" or path == "." then return true end
  local command
  if IS_WINDOWS then
    command = "if not exist " .. shell_quote(path) .. " mkdir " .. shell_quote(path)
  else
    command = "mkdir -p -- " .. shell_quote(path)
  end
  local ok = os.execute(command)
  return ok == true or ok == 0
end

local function absolute_path(path)
  path = expand_user(path)
  if path:sub(1, 1) == "/" or path:match("^%a:[/\\]") or path:sub(1, 2) == "\\\\" then
    return path
  end
  return path_join(os.getenv("PWD") or ".", path)
end

local function url_quote(path)
  return (tostring(path):gsub("([^%w%-%_%./~])", function(char)
    return string.format("%%%02X", string.byte(char))
  end))
end

M.path_join = path_join
M.path_basename = path_basename
M.path_dir = path_dir
M.path_stem = path_stem
M.expand_user = expand_user
M.is_file = is_file
M.read_file = read_file
M.write_file = write_file
M.mkdir_p = mkdir_p
M.shell_quote = shell_quote


local JSON_ARRAY_MT = {}

local function json_array(value)
  return setmetatable(value or {}, JSON_ARRAY_MT)
end

local function utf8_character(codepoint)
  if codepoint < 0x80 then
    return string.char(codepoint)
  elseif codepoint < 0x800 then
    return string.char(
      0xC0 + math.floor(codepoint / 0x40),
      0x80 + codepoint % 0x40
    )
  elseif codepoint < 0x10000 then
    return string.char(
      0xE0 + math.floor(codepoint / 0x1000),
      0x80 + math.floor(codepoint / 0x40) % 0x40,
      0x80 + codepoint % 0x40
    )
  end
  return string.char(
    0xF0 + math.floor(codepoint / 0x40000),
    0x80 + math.floor(codepoint / 0x1000) % 0x40,
    0x80 + math.floor(codepoint / 0x40) % 0x40,
    0x80 + codepoint % 0x40
  )
end

local function decode_json(text)
  if type(text) ~= "string" then error("JSON input must be a string", 0) end
  local position = 1
  local parse_value

  local function fail(message)
    error("JSON byte " .. position .. ": " .. message, 0)
  end

  local function skip_space()
    while position <= #text do
      local char = text:sub(position, position)
      if not char:match("%s") then break end
      position = position + 1
    end
  end

  local function parse_string()
    if text:sub(position, position) ~= '"' then fail("expected string") end
    position = position + 1
    local pieces = {}
    while position <= #text do
      local char = text:sub(position, position)
      if char == '"' then
        position = position + 1
        return table.concat(pieces)
      end
      if char == "\\" then
        position = position + 1
        local escape = text:sub(position, position)
        position = position + 1
        local escapes = {
          ['"'] = '"', ["\\"] = "\\", ["/"] = "/",
          b = "\b", f = "\f", n = "\n", r = "\r", t = "\t",
        }
        if escapes[escape] then
          pieces[#pieces + 1] = escapes[escape]
        elseif escape == "u" then
          local hex = text:sub(position, position + 3)
          if not hex:match("^%x%x%x%x$") then fail("invalid unicode escape") end
          position = position + 4
          local codepoint = tonumber(hex, 16)
          if codepoint >= 0xD800 and codepoint <= 0xDBFF then
            if text:sub(position, position + 1) ~= "\\u" then
              fail("missing low surrogate")
            end
            position = position + 2
            local low_hex = text:sub(position, position + 3)
            if not low_hex:match("^%x%x%x%x$") then fail("invalid low surrogate") end
            position = position + 4
            local low = tonumber(low_hex, 16)
            if low < 0xDC00 or low > 0xDFFF then fail("invalid low surrogate") end
            codepoint = 0x10000 + (codepoint - 0xD800) * 0x400 + low - 0xDC00
          elseif codepoint >= 0xDC00 and codepoint <= 0xDFFF then
            fail("unexpected low surrogate")
          end
          pieces[#pieces + 1] = utf8_character(codepoint)
        else
          fail("invalid escape")
        end
      elseif char:byte() < 32 then
        fail("control character in string")
      else
        pieces[#pieces + 1] = char
        position = position + 1
      end
    end
    fail("unterminated string")
  end

  local function parse_number()
    local start = position
    if text:sub(position, position) == "-" then position = position + 1 end
    local char = text:sub(position, position)
    if char == "0" then
      position = position + 1
    elseif char:match("[1-9]") then
      position = position + 1
      while text:sub(position, position):match("%d") do position = position + 1 end
    else
      fail("invalid number")
    end
    if text:sub(position, position) == "." then
      position = position + 1
      if not text:sub(position, position):match("%d") then fail("invalid fraction") end
      while text:sub(position, position):match("%d") do position = position + 1 end
    end
    char = text:sub(position, position)
    if char == "e" or char == "E" then
      position = position + 1
      char = text:sub(position, position)
      if char == "+" or char == "-" then position = position + 1 end
      if not text:sub(position, position):match("%d") then fail("invalid exponent") end
      while text:sub(position, position):match("%d") do position = position + 1 end
    end
    local number = tonumber(text:sub(start, position - 1))
    if number == nil then fail("invalid number") end
    return number
  end

  local function parse_array()
    position = position + 1
    local result = json_array()
    skip_space()
    if text:sub(position, position) == "]" then
      position = position + 1
      return result
    end
    while true do
      result[#result + 1] = parse_value()
      skip_space()
      local char = text:sub(position, position)
      if char == "]" then
        position = position + 1
        return result
      elseif char == "," then
        position = position + 1
        skip_space()
      else
        fail("expected ',' or ']'")
      end
    end
  end

  local function parse_object()
    position = position + 1
    local result = {}
    skip_space()
    if text:sub(position, position) == "}" then
      position = position + 1
      return result
    end
    while true do
      if text:sub(position, position) ~= '"' then fail("expected object key") end
      local key = parse_string()
      skip_space()
      if text:sub(position, position) ~= ":" then fail("expected ':'") end
      position = position + 1
      skip_space()
      result[key] = parse_value()
      skip_space()
      local char = text:sub(position, position)
      if char == "}" then
        position = position + 1
        return result
      elseif char == "," then
        position = position + 1
        skip_space()
      else
        fail("expected ',' or '}'")
      end
    end
  end

  parse_value = function()
    skip_space()
    local char = text:sub(position, position)
    if char == '"' then return parse_string() end
    if char == "{" then return parse_object() end
    if char == "[" then return parse_array() end
    if char == "-" or char:match("%d") then return parse_number() end
    if text:sub(position, position + 3) == "true" then
      position = position + 4
      return true
    end
    if text:sub(position, position + 4) == "false" then
      position = position + 5
      return false
    end
    if text:sub(position, position + 3) == "null" then
      position = position + 4
      return JSON_NULL
    end
    fail("unexpected character")
  end

  local value = parse_value()
  skip_space()
  if position <= #text then fail("trailing data") end
  return value
end

local function encode_json_string(value)
  local pieces = { '"' }
  for index = 1, #value do
    local byte = value:byte(index)
    local char = value:sub(index, index)
    if char == '"' or char == "\\" then
      pieces[#pieces + 1] = "\\" .. char
    elseif char == "\b" then pieces[#pieces + 1] = "\\b"
    elseif char == "\f" then pieces[#pieces + 1] = "\\f"
    elseif char == "\n" then pieces[#pieces + 1] = "\\n"
    elseif char == "\r" then pieces[#pieces + 1] = "\\r"
    elseif char == "\t" then pieces[#pieces + 1] = "\\t"
    elseif byte < 32 then pieces[#pieces + 1] = string.format("\\u%04x", byte)
    else pieces[#pieces + 1] = char end
  end
  pieces[#pieces + 1] = '"'
  return table.concat(pieces)
end

local function table_is_array(value)
  if getmetatable(value) == JSON_ARRAY_MT then return true end
  local count = 0
  for key in pairs(value) do
    if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then return false end
    count = count + 1
  end
  return count > 0 and count == #value
end

local function encode_json(value)
  if value == nil or value == JSON_NULL then return "null" end
  local kind = type(value)
  if kind == "string" then return encode_json_string(value) end
  if kind == "number" then
    if value ~= value or value == math.huge or value == -math.huge then
      error("Cannot encode a non-finite number as JSON", 0)
    end
    if value == trunc(value) and math.abs(value) < 1e15 then
      return string.format("%.0f", value)
    end
    return string.format("%.14g", value)
  end
  if kind == "boolean" then return tostring(value) end
  if kind ~= "table" then return encode_json_string(tostring(value)) end
  if table_is_array(value) then
    local pieces = {}
    for index = 1, #value do pieces[#pieces + 1] = encode_json(value[index]) end
    return "[" .. table.concat(pieces, ",") .. "]"
  end
  local keys = {}
  for key in pairs(value) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local pieces = {}
  for _, key in ipairs(keys) do
    pieces[#pieces + 1] = encode_json_string(tostring(key)) .. ":" .. encode_json(value[key])
  end
  return "{" .. table.concat(pieces, ",") .. "}"
end

M.json = {
  decode = decode_json,
  encode = encode_json,
  array = json_array,
  null = JSON_NULL,
}

local function value_or_nil(value)
  if not present(value) then return nil end
  return value
end


local function default_config()
  local cfg = {
    engine_dir = path_join(M.MINECUT_HOME, "engine"),
    work_dir = path_join(M.MINECUT_HOME, "work"),
    ffmpeg = os.getenv("MINECUT_FFMPEG"),
    ffprobe = os.getenv("MINECUT_FFPROBE"),
    require_test_project = false,
    save_after_build = false,
  }
  for key, value in pairs(PARAM_DEFAULTS) do cfg[key] = value end
  if os.getenv("MINECUT_ENGINE_DIR") then cfg.engine_dir = os.getenv("MINECUT_ENGINE_DIR") end
  if os.getenv("MINECUT_WORK_DIR") then cfg.work_dir = os.getenv("MINECUT_WORK_DIR") end
  return cfg
end

local function merge_config(cfg, data)
  if type(data) ~= "table" then return end
  for key, value in pairs(data) do
    if value ~= JSON_NULL then cfg[key] = value end
  end
end

local function ensure_config(cfg)
  local defaults = default_config()
  for key, value in pairs(defaults) do
    if cfg[key] == nil then cfg[key] = value end
  end
  cfg.engine_dir = expand_user(tostring(cfg.engine_dir))
  cfg.work_dir = expand_user(tostring(cfg.work_dir))
  return cfg
end

function M.load_config()
  local cfg = default_config()
  -- Later files win key by key: tools.json (ffmpeg paths, rewritten by every
  -- install), then saved panel choices, then the user's own minecut.json.
  for _, filename in ipairs({ "tools.json", "minecut-panel.json", "minecut.json" }) do
    local text = read_file(path_join(M.MINECUT_HOME, filename))
    if text then
      local ok, data = pcall(decode_json, text)
      if ok then merge_config(cfg, data) end
    end
  end
  return ensure_config(cfg)
end

function M.save_panel_params(params)
  local saved = {}
  for key in pairs(PARAM_DEFAULTS) do saved[key] = params[key] end
  mkdir_p(M.MINECUT_HOME)
  -- Panel persistence is best-effort; a read-only home must not stop a build.
  pcall(function()
    assert(write_file(path_join(M.MINECUT_HOME, "minecut-panel.json"), encode_json(saved) .. "\n"))
  end)
end

local function merged_params(cfg, params)
  local merged = copy_table(PARAM_DEFAULTS)
  for key in pairs(PARAM_DEFAULTS) do
    if present(cfg and cfg[key]) then merged[key] = cfg[key] end
    if present(params and params[key]) then merged[key] = params[key] end
  end
  return merged
end


local function existing_file(path)
  if type(path) ~= "string" or path == "" then return nil end
  path = expand_user(path)
  if is_file(path) then return path end
  return nil
end

function M.find_tool(cfg, name)
  local candidates = {}
  local function add(candidate)
    if present(candidate) and tostring(candidate) ~= "" then
      candidates[#candidates + 1] = candidate
    end
  end
  add(cfg[name])
  add(os.getenv("MINECUT_" .. string.upper(name)))
  local path_value = os.getenv("PATH") or ""
  for directory in path_value:gmatch(IS_WINDOWS and "[^;]+" or "[^:]+") do
    add(path_join(directory, name))
    if IS_WINDOWS then add(path_join(directory, name .. ".exe")) end
  end
  if not IS_WINDOWS then
    for _, directory in ipairs(TOOL_DIRS) do add(path_join(directory, name)) end
  end
  for _, candidate in ipairs(candidates) do
    local found = existing_file(candidate)
    if found then return found end
  end
  raise(name .. " not found. Run the minecut installer again, or set " .. name ..
    " in " .. path_join(M.MINECUT_HOME, "minecut.json") .. ".")
end

function M.engine_command(cfg)
  cfg = ensure_config(cfg)
  local engine_dir = cfg.engine_dir
  local binary_names = IS_WINDOWS and { "minecut.exe", "minecut" } or { "minecut" }
  for _, name in ipairs(binary_names) do
    local binary = existing_file(path_join(engine_dir, name))
    if binary then return { binary } end
  end
  raise("No engine found at " .. engine_dir .. ". Run the minecut installer again.")
end

function M.analyze_command(cfg, source, params, out_dir)
  cfg = ensure_config(cfg)
  local merged = merged_params(cfg, params)
  out_dir = out_dir or path_join(cfg.work_dir, path_stem(source.path))
  local command = M.engine_command(cfg)
  local arguments = {
    "analyze", source.path,
    "--start", tostring(to_int(source.start, 0)),
    "--end", tostring(to_int(source["end"], 0)),
    "--out", out_dir,
    "--ffmpeg", M.find_tool(cfg, "ffmpeg"),
    "--ffprobe", M.find_tool(cfg, "ffprobe"),
    "--unit", tostring(merged.unit),
    "--before", tostring(merged.before),
    "--after", tostring(merged.after),
    "--rms-sensitivity", tostring(merged.threshold),
    "--keep-every", tostring(to_int(merged.keep_every, 1)),
    merged.remove_duplicates and "--remove-duplicates" or "--no-remove-duplicates",
  }
  for _, argument in ipairs(arguments) do command[#command + 1] = argument end
  return command, merged
end

local function display_command(command)
  local quoted = {}
  for _, argument in ipairs(command) do quoted[#quoted + 1] = shell_quote(argument) end
  return table.concat(quoted, " ")
end

local process_counter = 0
local function temporary_path(directory, label)
  process_counter = process_counter + 1
  return path_join(directory, string.format(".minecut-%s-%d-%d-%d.tmp",
    label, os.time(), math.floor(os.clock() * 1000000), process_counter))
end

-- Lua 5.1 and the LuaJIT builds used by Resolve do not consistently expose
-- the child exit code through file:close(). A status file is explicit and
-- works with both implementations. Windows uses a tiny batch wrapper so
-- %errorlevel% is expanded on a separate line, after the engine exits.
local function execute_command(command, work_dir)
  mkdir_p(work_dir)
  if type(command) == "table" then command = display_command(command) end
  local status_path = temporary_path(work_dir, "status")
  local batch_path
  local wrapped
  if IS_WINDOWS then
    batch_path = status_path .. ".bat"
    local batch = "@echo off\r\n" .. command .. " 2>&1\r\n" ..
      "set \"MINECUT_STATUS=%errorlevel%\"\r\n" ..
      "> " .. shell_quote(status_path) .. " echo %MINECUT_STATUS%\r\n" ..
      "exit /b %MINECUT_STATUS%\r\n"
    local ok, err = write_file(batch_path, batch)
    if not ok then return "", -1, err end
    wrapped = "cmd.exe /d /c " .. shell_quote(batch_path)
  else
    wrapped = "( " .. command .. " ) 2>&1; __minecut_status=$?; " ..
      "printf '%s\\n' \"$__minecut_status\" > " .. shell_quote(status_path) ..
      "; exit \"$__minecut_status\""
  end
  local ok, pipe = pcall(io.popen, wrapped, "r")
  if not ok or not pipe then
    os.remove(status_path)
    if batch_path then os.remove(batch_path) end
    return "", -1, error_message(pipe)
  end
  local read_ok, output = pcall(function() return pipe:read("*a") end)
  pcall(function() pipe:close() end)
  if not read_ok then output = "" end
  local status_text = read_file(status_path)
  local status = tonumber(trim(status_text or "")) or -1
  os.remove(status_path)
  if batch_path then os.remove(batch_path) end
  return output or "", status
end

M._execute_command = execute_command

local function log_output(log, output)
  local normalized = tostring(output or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  for line in (normalized .. "\n"):gmatch("(.-)\n") do
    if line ~= "" then log(line) end
  end
end

local function last_output_line(output)
  local last = ""
  local normalized = tostring(output or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  for line in (normalized .. "\n"):gmatch("(.-)\n") do
    if trim(line) ~= "" then last = trim(line) end
  end
  return last
end


function M._log_to(log_path)
  mkdir_p(path_dir(log_path))
  return function(message)
    local text = tostring(message)
    print("minecut: " .. text)
    pcall(function()
      assert(append_file(log_path, os.date("%H:%M:%S") .. " " .. text .. "\n"))
    end)
  end
end

local function console_log(message)
  print("minecut: " .. tostring(message))
end


local function raw_member(object, key)
  if object == nil then return nil end
  local ok, value = pcall(function() return object[key] end)
  if ok then return value end
  return nil
end

local function try_method(object, name, ...)
  local method = raw_member(object, name)
  if type(method) ~= "function" then return false, nil end
  local arguments = { ... }
  local ok, result = pcall(function()
    return method(object, unpack_values(arguments))
  end)
  return ok, result
end

local function read_property(object, key)
  local value = raw_member(object, key)
  if type(value) == "function" then
    local ok, result = pcall(value, object)
    if ok then return result end
  end
  return value
end

local function call_global_resolver(resolver)
  local ok, value = pcall(resolver)
  if ok and value ~= nil then return value end
  local ok_self, value_self = pcall(resolver, resolver)
  if ok_self and value_self ~= nil then return value_self end
  return nil
end

function M.get_resolve()
  local global_resolve = rawget(_G, "resolve")
  if global_resolve ~= nil then
    if type(global_resolve) == "function" then
      local resolved = call_global_resolver(global_resolve)
      if resolved then return resolved end
    else
      return global_resolve
    end
  end
  local resolver = rawget(_G, "Resolve")
  if type(resolver) == "function" then
    local resolved = call_global_resolver(resolver)
    if resolved then return resolved end
  elseif resolver ~= nil then
    return resolver
  end
  local bmd = rawget(_G, "bmd")
  local scriptapp = raw_member(bmd, "scriptapp")
  if type(scriptapp) == "function" then
    local ok, resolved = pcall(scriptapp, "Resolve")
    if not ok or resolved == nil then ok, resolved = pcall(scriptapp, bmd, "Resolve") end
    if ok and resolved then return resolved end
  end
  local fusion = rawget(_G, "fusion") or rawget(_G, "fu")
  if fusion ~= nil then
    local ok, resolved = try_method(fusion, "Resolve")
    if ok and resolved then return resolved end
    local property = read_property(fusion, "Resolve")
    if property ~= nil and type(property) ~= "function" then return property end
  end
  raise("Cannot connect to Resolve. Run this script from Workspace > Scripts > Edit.")
end


local function clip_path(media_item, log)
  local properties = {}
  local ok, snapshot = try_method(media_item, "GetClipProperty")
  if ok and type(snapshot) == "table" then
    properties = copy_table(snapshot)
  end
  -- File Path is the confirmed Resolve Studio 21.0.0 key. Keep the other
  -- keys as diagnostics/fallbacks for older Resolve installations.
  local path_ok, direct_path = try_method(media_item, "GetClipProperty", "File Path")
  if path_ok and present(direct_path) then properties["File Path"] = direct_path end
  if not next(properties) then
    for _, key in ipairs({ "File Path", "File Name", "Path", "Filename", "Frames", "FPS" }) do
      local key_ok, value = try_method(media_item, "GetClipProperty", key)
      if key_ok and present(value) then properties[key] = value end
    end
  end
  log("clip properties: " .. table.concat(sorted_keys(properties), ", "))
  for _, key in ipairs({ "File Path", "File absolute path", "Absolute Path", "Path" }) do
    local value = value_or_nil(properties[key])
    if present(value) and tostring(value) ~= "" then return tostring(value), properties end
  end
  local file_name = value_or_nil(properties["File Name"]) or value_or_nil(properties.Filename) or ""
  for _, key in ipairs({ "Folder Path", "Directory", "Folder", "Parent Folder" }) do
    local folder = value_or_nil(properties[key])
    if present(folder) and tostring(folder) ~= "" and tostring(file_name) ~= "" then
      return path_join(tostring(folder), tostring(file_name)), properties
    end
  end
  return nil, properties
end

function M.find_source_clip(resolve_obj, cfg, log)
  cfg = ensure_config(cfg)
  log = log or console_log
  local manager_ok, manager = try_method(resolve_obj, "GetProjectManager")
  if not manager_ok or not manager then raise("Cannot access the Resolve project manager.") end
  local project_ok, project = try_method(manager, "GetCurrentProject")
  if not project_ok or not project then raise("No project is open in Resolve.") end
  if cfg.require_test_project then
    local name_ok, name = try_method(project, "GetName")
    name = name_ok and name or ""
    if name ~= "minecut-test" then
      raise("Project '" .. tostring(name) .. "' is not the test project. Open 'minecut-test' " ..
        "or set require_test_project to false in " .. path_join(M.MINECUT_HOME, "minecut.json") .. ".")
    end
  end

  local timeline = nil
  local timeline_ok, current_timeline = try_method(project, "GetCurrentTimeline")
  if timeline_ok then timeline = current_timeline end
  local item = nil
  local range_start, range_end = nil, nil
  if timeline then
    local items_ok, items_value = try_method(timeline, "GetItemListInTrack", "video", 1)
    local items = items_ok and list_values(items_value) or {}
    if #items == 1 then
      item = items[1]
    elseif #items > 1 then
      local current_ok, current_item = try_method(timeline, "GetCurrentVideoItem")
      if current_ok then item = current_item end
    end
  end

  local media_item = nil
  if item then
    local media_ok, media = try_method(item, "GetMediaPoolItem")
    if media_ok then media_item = media end
    local start_ok, start_value = try_method(item, "GetSourceStartFrame")
    local duration_ok, duration_value = try_method(item, "GetDuration")
    if start_ok and duration_ok then
      range_start = to_int(start_value)
      local duration = to_int(duration_value)
      if range_start and duration then range_end = range_start + duration end
    end
    local name_ok, item_name = try_method(item, "GetName")
    log("source: timeline item " .. string.format("%q", name_ok and tostring(item_name) or "") ..
      " frames [" .. tostring(range_start) .. ", " .. tostring(range_end) .. ")")
  else
    local pool_ok, pool = try_method(project, "GetMediaPool")
    if pool_ok and pool then
      local selected_ok, selected_value = try_method(pool, "GetSelectedClips")
      local selected = selected_ok and list_values(selected_value) or {}
      if #selected > 0 then
        media_item = selected[1]
        local name_ok, selected_name = try_method(media_item, "GetName")
        log("source: Media Pool selection " .. string.format("%q", name_ok and tostring(selected_name) or ""))
      end
    end
  end
  if not media_item then
    raise("No clip found. Put a clip on V1, then choose Analyze.")
  end

  local path, properties = clip_path(media_item, log)
  if not range_start or not range_end then
    local frames_ok, frames = try_method(media_item, "GetClipProperty", "Frames")
    if frames_ok then range_end = to_int(frames) end
    if not range_end then range_end = to_int(properties.Frames) end
    range_start = 0
  end
  if not range_end then raise("Cannot read the clip length from Resolve.") end

  local pool_ok, media_pool = try_method(project, "GetMediaPool")
  if not pool_ok or not media_pool then raise("Cannot access the Resolve Media Pool.") end
  local work = cfg.work_dir
  mkdir_p(work)
  local properties_ok, encoded = pcall(encode_json, properties)
  if properties_ok then
    pcall(function() assert(write_file(path_join(work, "clipprops.json"), encoded .. "\n")) end)
  end
  local name_ok, name = try_method(media_item, "GetName")
  if not name_ok or not present(name) then name = path_basename(path or "") end
  return {
    project = project,
    media_pool = media_pool,
    media_item = media_item,
    timeline = timeline,
    path = path,
    name = tostring(name),
    start = to_int(range_start, 0),
    ["end"] = to_int(range_end, 0),
  }
end


local function no_breaks_message()
  return "No breaks found. Lower Threshold under More settings and choose Analyze again."
end

function M.analyze_source(source, cfg, params, log)
  cfg = ensure_config(cfg)
  log = log or console_log
  local log_path = path_join(cfg.work_dir, "build.log")
  if not present(source.path) or tostring(source.path) == "" then
    raise("Cannot find the clip file path in Resolve clip properties (see " ..
      path_join(cfg.work_dir, "clipprops.json") .. "). Run minecut analyze in a terminal, then use Create timeline.")
  end
  local out_dir = path_join(cfg.work_dir, path_stem(source.path))
  mkdir_p(out_dir)
  local command = M.analyze_command(cfg, source, params, out_dir)
  log("running: " .. display_command(command))
  local output, status = execute_command(command, cfg.work_dir)
  log_output(log, output)
  if status ~= 0 then
    local detail = last_output_line(output)
    if detail == "" then detail = "Engine failed" end
    raise(with_log_hint(detail, log_path))
  end
  local plan_path = path_join(out_dir, "plan.json")
  local text, read_err = read_file(plan_path)
  if not text then raise(with_log_hint("Cannot read plan " .. plan_path .. ": " .. tostring(read_err), log_path)) end
  local ok, plan = pcall(decode_json, text)
  if not ok or type(plan) ~= "table" then
    raise(with_log_hint("Cannot decode plan " .. plan_path .. ": " .. error_message(plan), log_path))
  end
  if #list_values(plan.ranges) == 0 then raise(no_breaks_message()) end
  return plan_path, plan
end


local function timeline_name()
  return "minecut - Break - " .. os.date("%H%M%S")
end

local function resolve_safe_range(start, finish, fps)
  fps = tonumber(fps)
  if not fps or fps <= 0 then raise("Invalid source frame rate: " .. tostring(fps)) end
  local function lands(frame)
    -- Resolve Studio 21.0.0 uses int(f / fps * fps), in double precision.
    return trunc(frame / fps * fps) == frame
  end
  while start > 0 and not lands(start) do start = start - 1 end
  while not lands(finish) do finish = finish + 1 end
  return start, finish
end

M.resolve_safe_range = resolve_safe_range

local function plural(number, word)
  number = to_int(number, 0)
  return tostring(number) .. " " .. word .. (number == 1 and "" or "s")
end

function M.status_text(breaks, duplicates)
  return plural(breaks, "break") .. ", " .. plural(duplicates, "duplicate") .. " removed"
end

function M.clamp_ranges(plan, source_start, source_end)
  local analyzed = value_or_nil(plan.analyzed_range) or {}
  local low = math.max(to_int(source_start, 0), to_int(value_or_nil(analyzed.start), to_int(source_start, 0)))
  local high = math.min(to_int(source_end, 0), to_int(value_or_nil(analyzed["end"]), to_int(source_end, 0)))
  local fps = tonumber(value_or_nil(plan.fps and plan.fps.value))
  if not fps or fps <= 0 then raise("Plan has no valid fps value.") end
  local ranges = json_array()
  for _, item in ipairs(list_values(plan.ranges)) do
    if type(item) == "table" then
      local first = math.max(low, to_int(value_or_nil(item.start), low))
      local last = math.min(high, to_int(value_or_nil(item["end"]), high))
      if last > first then
        first, last = resolve_safe_range(first, last, fps)
        local range = copy_table(item)
        range.start = first
        range["end"] = last
        ranges[#ranges + 1] = range
      end
    end
  end
  return ranges, fps
end

local function source_markers(source, plan, log)
  local media_item = source.media_item
  local plan_id = value_or_nil(plan.plan_id) or ""
  local prefix = "minecut:" .. tostring(plan_id) .. ":"
  local existing_ok, existing = try_method(media_item, "GetMarkers")
  if existing_ok and type(existing) == "table" then
    for _, marker in pairs(existing) do
      if type(marker) == "table" then
        local data = value_or_nil(marker.customData) or value_or_nil(marker.customdata) or value_or_nil(marker.CustomData) or ""
        if starts_with(tostring(data), "minecut:") then
          pcall(function() media_item:DeleteMarkerByCustomData(tostring(data)) end)
        end
      end
    end
  end
  local added = 0
  for index, event in ipairs(list_values(plan.events)) do
    if type(event) == "table" then
      local frame = to_int(value_or_nil(event.frame))
      if frame and source.start <= frame and frame < source["end"] then
        local score = tonumber(value_or_nil(event.score)) or 0
        local ok, result = try_method(media_item, "AddMarker", frame, "Green", "minecut break",
          string.format("score %.2f", score), 1, prefix .. tostring(index - 1))
        if ok and result then added = added + 1
        else log("warning: AddMarker returned " .. tostring(result) .. " at frame " .. tostring(frame)) end
      end
    end
  end
  return added
end

local function verify_timeline(timeline, ranges, source_fps, project, log)
  local problems = json_array()
  local items_ok, items_value = try_method(timeline, "GetItemListInTrack", "video", 1)
  if not items_ok then
    problems[#problems + 1] = "cannot list V1 items: " .. tostring(items_value)
    return problems
  end
  local items = list_values(items_value)
  if #items ~= #ranges then
    problems[#problems + 1] = "V1 item count " .. #items .. " != planned clips " .. #ranges
  end
  local rate_ok, rate_value = try_method(project, "GetSetting", "timelineFrameRate")
  local timeline_rate = rate_ok and tonumber(tostring(rate_value)) or nil
  timeline_rate = timeline_rate or source_fps
  local same_rate = math.abs(timeline_rate - source_fps) < 0.01
  for position = 1, math.min(#items, #ranges) do
    local item = items[position]
    local planned = ranges[position]
    local start_ok, start_value = try_method(item, "GetSourceStartFrame")
    local duration_ok, duration_value = try_method(item, "GetDuration")
    if not start_ok or not duration_ok then
      problems[#problems + 1] = "clip " .. position .. ": cannot read start/duration"
    else
      local start = to_int(start_value)
      local duration = to_int(duration_value)
      if same_rate then
        if start ~= planned.start then
          problems[#problems + 1] = "clip " .. position .. ": source start " .. tostring(start) ..
            " != planned " .. tostring(planned.start)
        end
        local planned_duration = planned["end"] - planned.start
        if duration ~= planned_duration then
          problems[#problems + 1] = "clip " .. position .. ": duration " .. tostring(duration) ..
            " != planned " .. tostring(planned_duration)
        end
      else
        local got_seconds = duration / timeline_rate
        local wanted_seconds = (planned["end"] - planned.start) / source_fps
        if math.abs(got_seconds - wanted_seconds) > 1.5 / timeline_rate then
          problems[#problems + 1] = string.format("clip %d: duration %.3fs != planned %.3fs (timeline fps differs from source fps)",
            position, got_seconds, wanted_seconds)
        end
      end
      log("  clip " .. position .. ": start " .. tostring(start) .. " duration " .. tostring(duration) ..
        " (planned " .. tostring(planned.start) .. ", " .. tostring(planned["end"] - planned.start) .. "f)")
    end
  end
  return problems
end

local function timeline_markers(timeline, ranges, source_fps, log)
  local base_ok, base_value = try_method(timeline, "GetStartFrame")
  local base = base_ok and to_int(base_value, 0) or 0
  local rate_ok, rate_value = try_method(timeline, "GetSetting", "timelineFrameRate")
  local timeline_rate = rate_ok and tonumber(tostring(rate_value)) or nil
  timeline_rate = timeline_rate or source_fps
  local scale = source_fps ~= 0 and timeline_rate / source_fps or 1.0
  local offset = 0
  local added = 0
  for number, item in ipairs(ranges) do
    local event_frame = to_int(value_or_nil(item.event_frame), item.start)
    local at = base + offset + round_half_even((event_frame - item.start) * scale)
    local score = tonumber(value_or_nil(item.score)) or 0
    local ok, result = try_method(timeline, "AddMarker", at, "Red", "break " .. number,
      string.format("score %.2f", score), 1,
      "minecut:timeline:" .. number .. ":" .. tostring(event_frame))
    if ok and result then added = added + 1 end
    offset = offset + round_half_even((item["end"] - item.start) * scale)
  end
  log("timeline markers added: " .. added .. " (base frame " .. base .. ")")
  return added
end

local function rational_time(seconds, fps)
  return {
    OTIO_SCHEMA = "RationalTime.1",
    time = round_half_even(seconds * 1000000) / 1000000,
    rate = fps,
  }
end

function M.write_otio(path, plan, ranges, name)
  local fps = tonumber(value_or_nil(plan.fps and plan.fps.value))
  local source_path = value_or_nil(plan.source_path) or ""
  local url = "file://" .. url_quote(absolute_path(source_path))
  local function clip(item, label)
    return {
      OTIO_SCHEMA = "Clip.2",
      name = label .. " " .. tostring(item.event_frame),
      media_reference = {
        OTIO_SCHEMA = "ExternalReference.1",
        target_url = url,
        available = true,
      },
      source_range = {
        OTIO_SCHEMA = "TimeRange.1",
        start_time = rational_time(item.start / fps, fps),
        duration = rational_time((item["end"] - item.start) / fps, fps),
      },
    }
  end
  local tracks = json_array()
  for _, kind in ipairs({ "Video", "Audio" }) do
    local children = json_array()
    for _, range in ipairs(ranges) do children[#children + 1] = clip(range, kind) end
    tracks[#tracks + 1] = {
      OTIO_SCHEMA = "Track.1",
      name = kind .. " 1",
      kind = kind,
      children = children,
    }
  end
  local document = {
    OTIO_SCHEMA = "Timeline.1",
    name = name or timeline_name(),
    tracks = { OTIO_SCHEMA = "Stack.1", children = tracks },
  }
  local ok, err = write_file(path, encode_json(document) .. "\n")
  if not ok then raise("Cannot write OTIO fallback " .. path .. ": " .. tostring(err)) end
end

function M.build_from_plan(resolve_obj, plan_path, cfg, log)
  cfg = ensure_config(cfg or M.load_config())
  plan_path = expand_user(tostring(plan_path))
  log = log or M._log_to(path_join(cfg.work_dir, "build.log"))
  local log_path = path_join(cfg.work_dir, "build.log")
  local text, read_err = read_file(plan_path)
  if not text then
    raise(with_log_hint("Cannot read plan " .. plan_path .. ": " .. tostring(read_err) .. ". Run Analyze first", log_path))
  end
  local decode_ok, plan = pcall(decode_json, text)
  if not decode_ok or type(plan) ~= "table" then
    raise(with_log_hint("Cannot read plan " .. plan_path .. ": " .. error_message(plan) .. ". Run Analyze first", log_path))
  end
  local product_ok, product_name = try_method(resolve_obj, "GetProductName")
  local version_ok, version = try_method(resolve_obj, "GetVersionString")
  if product_ok or version_ok then
    log("product: " .. tostring(product_name or "") .. " " .. tostring(version or ""))
  end

  local source = M.find_source_clip(resolve_obj, cfg, log)
  local plan_name = value_or_nil(plan.source_name) or path_basename(value_or_nil(plan.source_path) or "")
  local file_name = present(source.path) and path_basename(source.path) or source.name
  if present(plan_name) and tostring(plan_name) ~= "" and present(file_name) and
      tostring(plan_name) ~= tostring(file_name) and tostring(plan_name) ~= tostring(source.name) then
    raise("Plan does not match this clip (plan: " .. tostring(plan_name) .. ", clip: " ..
      tostring(file_name) .. "). Re-run Analyze on this clip.")
  end

  local ranges, source_fps = M.clamp_ranges(plan, source.start, source["end"])
  if #ranges == 0 then raise(no_breaks_message()) end

  -- Preview markers are deliberately written before the build, so a failed
  -- build still leaves the detections available for review.
  source_markers(source, plan, log)
  local media_pool = source.media_pool
  local project = source.project
  local clip_infos = json_array()
  for _, range in ipairs(ranges) do
    clip_infos[#clip_infos + 1] = {
      mediaPoolItem = source.media_item,
      startFrame = to_int(range.start),
      endFrame = to_int(range["end"]),
    }
  end

  local timeline = nil
  local used_name = timeline_name()
  for attempt = 0, 19 do
    local name = attempt == 0 and used_name or used_name .. "-" .. (attempt + 1)
    local created_ok, created = try_method(media_pool, "CreateEmptyTimeline", name)
    if not created_ok then log("CreateEmptyTimeline raised: " .. tostring(created)) end
    if created_ok and created then
      timeline = created
      used_name = name
      pcall(function() project:SetCurrentTimeline(timeline) end)
      -- CreateTimelineFromClips keeps only the first range when all ranges
      -- share one media item on Resolve 21.0.0. Append every range instead.
      local appended_ok, appended = try_method(media_pool, "AppendToTimeline", clip_infos)
      if not appended_ok or not appended then
        log("warning: AppendToTimeline returned " .. tostring(appended))
      end
      break
    end
  end

  local otio_fallback = false
  if not timeline then
    local otio_path = path_join(path_dir(plan_path), "minecut.otio")
    M.write_otio(otio_path, plan, ranges, used_name)
    log("Timeline build failed; importing " .. otio_path)
    local imported_ok, imported = try_method(media_pool, "ImportTimelineFromFile", otio_path,
      { timelineName = used_name })
    if not imported_ok then
      raise(with_log_hint("Resolve rejected the timeline build and OTIO import (" ..
        error_message(imported) .. ")", log_path))
    end
    if not imported then
      raise(with_log_hint("Resolve rejected the timeline build", log_path))
    end
    timeline = imported
    otio_fallback = true
  end

  local problems = verify_timeline(timeline, ranges, source_fps, project, log)
  timeline_markers(timeline, ranges, source_fps, log)
  local current_ok, current_err = pcall(function() project:SetCurrentTimeline(timeline) end)
  if not current_ok then log("warning: SetCurrentTimeline failed: " .. error_message(current_err)) end
  if cfg.save_after_build then
    -- Resolve 21 has no project:SaveProject(); save through the manager.
    local manager_ok, manager = try_method(resolve_obj, "GetProjectManager")
    local saved_ok, saved_err = false, "project manager unavailable"
    if manager_ok and manager then saved_ok, saved_err = try_method(manager, "SaveProject") end
    if not saved_ok then log("warning: SaveProject failed: " .. error_message(saved_err)) end
  end

  local stats = value_or_nil(plan.stats) or {}
  local matched = to_int(value_or_nil(stats.matched))
  local events = matched or #list_values(plan.events)
  local duplicates = to_int(value_or_nil(stats.duplicates_removed), 0)
  local result = {
    timeline_name = used_name,
    clips = #ranges,
    events = events,
    duplicates_removed = duplicates,
    verified = #problems == 0,
    problems = problems,
    otio_fallback = otio_fallback,
    plan_path = plan_path,
  }
  log("created timeline " .. used_name .. ": " .. plural(result.clips, "clip") .. ", " ..
    M.status_text(result.events, result.duplicates_removed))
  if #problems > 0 then log("verification problems: " .. table.concat(problems, "; ")) end
  return result
end


local function panel_error(err, action, log_path)
  if is_minecut_error(err) then return error_message(err) end
  return action .. " failed (" .. error_message(err) .. "). See " .. log_path .. "."
end

local function combo_text(combo)
  for _, key in ipairs({ "CurrentText", "Text", "Value" }) do
    local value = read_property(combo, key)
    if type(value) == "string" and value ~= "" then return value end
    if type(value) == "number" then return tostring(value) end
  end
  local index = tonumber(read_property(combo, "CurrentIndex"))
  if index == 0 then return "Frames" end
  return "Seconds"
end

local function build_panel_layout(ui, cfg)
  return ui:VGroup({
    ID = "root",
  }, {
    ui:HGroup({
      ID = "timingRow",
    }, {
      ui:Label({ ID = "beforeLabel", Text = "Before", Weight = 0 }),
      ui:LineEdit({ ID = "beforeEdit", Text = tostring(cfg.before) }),
      ui:Label({ ID = "afterLabel", Text = "After", Weight = 0 }),
      ui:LineEdit({ ID = "afterEdit", Text = tostring(cfg.after) }),
      ui:ComboBox({ ID = "unitCombo" }),
    }),
    ui:CheckBox({
      ID = "dupCheck",
      Text = "Remove duplicates",
      Checked = cfg.remove_duplicates ~= false,
    }),
    ui:HGroup({
      ID = "keepRow",
    }, {
      ui:Label({ ID = "keepLabel", Text = "Keep every", Weight = 0 }),
      ui:LineEdit({ ID = "keepEdit", Text = tostring(to_int(cfg.keep_every, 1)) }),
    }),
    ui:Label({ ID = "moreLabel", Text = "More settings", Weight = 0 }),
    ui:HGroup({
      ID = "thresholdRow",
    }, {
      ui:Label({ ID = "thresholdLabel", Text = "Threshold", Weight = 0 }),
      ui:LineEdit({ ID = "thresholdEdit", Text = tostring(cfg.threshold) }),
    }),
    ui:Button({ ID = "analyzeBtn", Text = "Analyze", Weight = 0 }),
    ui:Label({
      ID = "statusText",
      Text = "Put a clip on V1, then choose Analyze.",
      WordWrap = true,
    }),
    ui:Button({ ID = "createBtn", Text = "Create timeline", Enabled = false, Weight = 0 }),
  })
end

function M.run_panel(resolve_obj, cfg, bmd_module)
  cfg = ensure_config(cfg)
  local fusion_ok, fusion = try_method(resolve_obj, "Fusion")
  if not fusion_ok or not fusion then return false end
  local ui = read_property(fusion, "UIManager")
  bmd_module = bmd_module or rawget(_G, "bmd")
  local dispatcher_factory = raw_member(bmd_module, "UIDispatcher")
  if ui == nil or type(dispatcher_factory) ~= "function" then return false end
  local dispatcher_ok, disp = pcall(dispatcher_factory, ui)
  if not dispatcher_ok or not disp then
    dispatcher_ok, disp = pcall(dispatcher_factory, bmd_module, ui)
  end
  if not dispatcher_ok or not disp then return false end

  local log_path = path_join(cfg.work_dir, "build.log")
  local log = M._log_to(log_path)
  local state = { plan_path = nil, busy = false }
  local layout_ok, layout = pcall(build_panel_layout, ui, cfg)
  if not layout_ok then return false end
  local window_ok, window = try_method(disp, "AddWindow", {
    ID = WIN_ID,
    WindowTitle = "minecut",
    Geometry = { 240, 240, 430, 330 },
  }, layout)
  if not window_ok or not window then return false end
  local items_ok, views = try_method(window, "GetItems")
  if not items_ok or type(views) ~= "table" then return false end

  local function combo_items()
    local combo = views.unitCombo
    if combo == nil then return end
    local add_ok = pcall(function() combo:AddItems({ "Frames", "Seconds" }) end)
    if not add_ok then
      pcall(function() combo:AddItem("Frames") end)
      pcall(function() combo:AddItem("Seconds") end)
    end
    local selected = cfg.unit == "frames" and "Frames" or "Seconds"
    pcall(function() combo.CurrentIndex = cfg.unit == "frames" and 0 or 1 end)
    pcall(function() combo.CurrentText = selected end)
    pcall(function() combo.Text = selected end)
  end
  combo_items()

  local function status(text)
    log("panel: " .. text)
    if views.statusText then views.statusText.Text = text end
  end

  local function set_create_enabled(enabled)
    if views.createBtn then views.createBtn.Enabled = enabled end
  end

  local function field(item_id, fallback)
    local found = views[item_id]
    if found == nil then return fallback end
    local text = read_property(found, "Text")
    if type(text) == "number" then text = tostring(text) end
    if type(text) ~= "string" or text == "" then return fallback end
    return text
  end

  local function read_params()
    local params = {
      unit = combo_text(views.unitCombo):find("Frame", 1, true) and "frames" or "seconds",
      before = tonumber(field("beforeEdit", tostring(cfg.before))) or cfg.before,
      after = tonumber(field("afterEdit", tostring(cfg.after))) or cfg.after,
      threshold = tonumber(field("thresholdEdit", tostring(cfg.threshold))) or cfg.threshold,
      remove_duplicates = true,
      keep_every = cfg.keep_every,
    }
    local keep = tonumber(field("keepEdit", "1"))
    if keep then params.keep_every = math.max(1, to_int(keep, 1)) end
    if views.dupCheck ~= nil then
      local checked = read_property(views.dupCheck, "Checked")
      if type(checked) == "boolean" then params.remove_duplicates = checked end
      if type(checked) == "number" then params.remove_duplicates = checked ~= 0 end
    end
    return params
  end

  local function on_analyze()
    if state.busy then return end
    state.busy = true
    state.plan_path = nil
    set_create_enabled(false)
    local ok, err = pcall(function()
      local params = read_params()
      for key, value in pairs(params) do cfg[key] = value end
      M.save_panel_params(params)
      local source = M.find_source_clip(resolve_obj, cfg, log)
      local plan_path, plan = M.analyze_source(source, cfg, nil, log)
      state.plan_path = plan_path
      local stats = value_or_nil(plan.stats) or {}
      status(M.status_text(to_int(value_or_nil(stats.matched), 0),
        to_int(value_or_nil(stats.duplicates_removed), 0)))
      set_create_enabled(true)
    end)
    if not ok then status(panel_error(err, "Analyze", log_path)) end
    state.busy = false
  end

  local function on_create()
    if state.busy then return end
    state.busy = true
    local ok, err = pcall(function()
      local plan_path = state.plan_path
      if not plan_path then
        local source_ok, source = pcall(M.find_source_clip, resolve_obj, cfg, log)
        if source_ok and present(source.path) then
          local candidate = path_join(path_join(cfg.work_dir, path_stem(source.path)), "plan.json")
          if is_file(candidate) then plan_path = candidate end
        end
      end
      if not plan_path then
        status("No plan yet. Choose Analyze first.")
        return
      end
      local result = M.build_from_plan(resolve_obj, plan_path, cfg, log)
      status("Created " .. result.timeline_name .. " (" .. plural(result.clips, "clip") .. ")")
    end)
    if not ok then status(panel_error(err, "Create timeline", log_path)) end
    state.busy = false
  end

  local on = raw_member(window, "On")
  if on == nil then return false end
  local bound = pcall(function()
    raw_member(on, "analyzeBtn").Clicked = on_analyze
    raw_member(on, "createBtn").Clicked = on_create
    raw_member(on, WIN_ID).Close = function() try_method(disp, "ExitLoop") end
  end)
  if not bound then return false end
  local shown_ok = pcall(function() window:Show() end)
  if not shown_ok then return false end
  log("panel shown")
  try_method(disp, "RunLoop")
  pcall(function() window:Hide() end)
  return true
end


local function write_json(path, value)
  mkdir_p(path_dir(path))
  local ok, err = write_file(path, encode_json(value) .. "\n")
  if not ok then raise("Cannot write " .. path .. ": " .. tostring(err)) end
end

function M.run_headless(resolve_obj, cfg)
  cfg = ensure_config(cfg or M.load_config())
  mkdir_p(cfg.work_dir)
  local log = M._log_to(path_join(cfg.work_dir, "build.log"))
  local result_path = path_join(cfg.work_dir, "last-result.json")
  local ok, result = pcall(function()
    local source = M.find_source_clip(resolve_obj, cfg, log)
    local plan_path = M.analyze_source(source, cfg, nil, log)
    return M.build_from_plan(resolve_obj, plan_path, cfg, log)
  end)
  if not ok then
    local message = error_message(result)
    pcall(function()
      write_json(result_path, {
        timeline_name = "", clips = 0, events = 0, duplicates_removed = 0,
        verified = false, problems = json_array({ message }),
      })
    end)
    error(result, 0)
  end
  write_json(result_path, {
    timeline_name = result.timeline_name,
    clips = result.clips,
    events = result.events,
    duplicates_removed = result.duplicates_removed,
    verified = result.verified,
    problems = result.problems,
  })
  return result
end

local function headless_requested()
  local value = rawget(_G, "MINECUT_HEADLESS")
  return value == true or value == "true"
end

function M.main(resolve_obj)
  local cfg = M.load_config()
  local resolve_ok, resolve_or_err = pcall(function()
    return resolve_obj or M.get_resolve()
  end)
  if not resolve_ok then
    print("minecut: " .. error_message(resolve_or_err))
    return 1
  end
  resolve_obj = resolve_or_err
  if not headless_requested() then
    local panel_ok, panel_result = pcall(M.run_panel, resolve_obj, cfg)
    if panel_ok and panel_result then return 0 end
    if not panel_ok then print("minecut: panel error: " .. error_message(panel_result)) end
    print("minecut: UIManager unavailable; using saved settings.")
  end
  local ok, result = pcall(M.run_headless, resolve_obj, cfg)
  if not ok then
    print("minecut: " .. with_log_hint(error_message(result), path_join(cfg.work_dir, "build.log")))
    return 1
  end
  print("minecut: created " .. result.timeline_name .. " (" .. result.clips .. " clips, " ..
    result.events .. " breaks)")
  return 0
end

-- require() supplies a chunk argument; Resolve's dofile()/script execution does
-- not. The explicit no-autorun flag is useful to embedders and test runners.
local function should_auto_run()
  if rawget(_G, "MINECUT_NO_AUTORUN") == true then return false end
  if headless_requested() then return true end
  if chunk_arg ~= nil then return false end
  return rawget(_G, "Resolve") ~= nil or rawget(_G, "resolve") ~= nil
    or rawget(_G, "bmd") ~= nil or rawget(_G, "fusion") ~= nil or rawget(_G, "fu") ~= nil
end

if should_auto_run() then M.main() end

return M
