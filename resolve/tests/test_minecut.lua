-- Standalone tests for resolve/minecut.lua. No Resolve or test framework needed:
--   luajit resolve/tests/test_minecut.lua
--   lua5.1 resolve/tests/test_minecut.lua

local script = arg and arg[0] or "resolve/tests/test_minecut.lua"
local test_dir = script:match("^(.*)[/\\][^/\\]+$") or "."
local resolve_dir = test_dir:match("^(.*)[/\\][^/\\]+$") or "."
package.path = resolve_dir .. "/?.lua;" .. package.path
local mc = require("minecut")

local passed = 0
local failed = 0

local function test(name, body)
  local ok, err = pcall(body)
  if ok then
    passed = passed + 1
    print("PASS " .. name)
  else
    failed = failed + 1
    print("FAIL " .. name .. ": " .. tostring(err))
  end
end

local function equal(actual, expected, label)
  if actual ~= expected then
    error((label or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
  end
end

local function contains(text, fragment, label)
  if not tostring(text):find(fragment, 1, true) then
    error((label or "text") .. ": expected to find " .. string.format("%q", fragment) ..
      " in " .. string.format("%q", tostring(text)), 2)
  end
end

local function raises(fragment, body)
  local ok, err = pcall(body)
  equal(ok, false, "expected error")
  contains(tostring(type(err) == "table" and err.message or err), fragment)
end

local function temp_dir()
  local base = os.getenv("TMPDIR") or "/tmp"
  local path = string.format("%s/minecut-lua-test-%d-%d", base, os.time(), math.random(1000000000))
  assert(mc.mkdir_p(path))
  return path
end

local function join(...)
  local pieces = { ... }
  local result = pieces[1]
  for index = 2, #pieces do result = mc.path_join(result, pieces[index]) end
  return result
end

local function read(path)
  local data, err = mc.read_file(path)
  assert(data, err)
  return data
end

local function write(path, data)
  assert(mc.write_file(path, data))
end


test("safe range matches Resolve truncation at 30 fps", function()
  local starts = {
    [123] = 122, [245] = 244, [246] = 244, [247] = 244,
    [490] = 489, [492] = 491, [494] = 493,
    [505] = 504, [507] = 506, [509] = 508,
  }
  for frame, expected in pairs(starts) do
    local start, finish = mc.resolve_safe_range(frame, frame + 20, 30)
    equal(start, expected, "start " .. frame)
    equal(math.floor(start / 30 * 30), start, "safe start")
    equal(math.floor(finish / 30 * 30), finish, "safe end")
  end
end)

test("safe range moves an end upward and preserves content", function()
  local ends = {
    [123] = 124, [245] = 248, [246] = 248, [247] = 248,
    [490] = 491, [492] = 493, [494] = 495,
    [505] = 506, [507] = 508, [509] = 510,
  }
  for frame, expected in pairs(ends) do
    local start, finish = mc.resolve_safe_range(0, frame, 30)
    equal(start, 0)
    equal(finish, expected, "end " .. frame)
    assert(finish >= frame)
  end
  local start, finish = mc.resolve_safe_range(39, 60, 30)
  equal(start, 39)
  equal(finish, 60)
end)


test("JSON decodes a real engine plan", function()
  local plan = mc.json.decode(read(join(test_dir, "fixtures", "plan.json")))
  equal(plan.schema_version, 1)
  equal(plan.source_name, "clip1-kL9NUMOu5bc.mp4")
  equal(plan.fps.value, 30)
  equal(plan.analyzed_range.start, 0)
  equal(plan.analyzed_range["end"], 878)
  equal(plan.params.rms_sensitivity, 0.75)
  equal(plan.params.remove_duplicates, true)
  equal(plan.events[1].frame, 2)
  equal(#plan.events, 23)
  equal(#plan.ranges, 21)
  equal(plan.ranges[1].start, 19)
  equal(plan.ranges[1]["end"], 40)
  equal(plan.ranges[1].event_frame, 25)
  equal(plan.stats.matched, 23)
  equal(plan.stats.duplicates_removed, 2)
  equal(mc.json.decode(mc.json.encode(plan)).stats.duplicates_removed, 2)
end)

test("JSON handles escapes, unicode, null and malformed input", function()
  local value = mc.json.decode([[{"text":"a\n\u00e9\ud83d\ude00","nil":null,"array":[true,false,-1.25e2]}]])
  equal(value.text, "a\n\195\169\240\159\152\128")
  equal(value["nil"], mc.json.null)
  equal(value.array[1], true)
  equal(value.array[2], false)
  equal(value.array[3], -125)
  raises("JSON", function() mc.json.decode('{"broken":}') end)
  raises("trailing data", function() mc.json.decode("{} {}") end)
end)


test("engine command prefers native binary and quotes spaces", function()
  local home = temp_dir()
  local engine = join(home, "engine with spaces")
  assert(mc.mkdir_p(engine))
  local binary = join(engine, mc._IS_WINDOWS and "minecut.exe" or "minecut")
  write(binary, "binary")
  local cfg = { engine_dir = engine, work_dir = join(home, "work") }
  local command = mc.engine_command(cfg)
  equal(command[1], binary)
  local source = { path = join(home, "clip with spaces.mp4"), start = 12, ["end"] = 120 }
  cfg.ffmpeg = join(home, "ffmpeg")
  cfg.ffprobe = join(home, "ffprobe")
  write(cfg.ffmpeg, "ffmpeg")
  write(cfg.ffprobe, "ffprobe")
  local analyze = mc.analyze_command(cfg, source, {
    threshold = 0.8, before = 0.2, after = 0.5, unit = "seconds",
    remove_duplicates = false, keep_every = 2,
  })
  local expected = {
    binary, "analyze", source.path, "--start", "12", "--end", "120",
    "--out", join(cfg.work_dir, "clip with spaces"), "--ffmpeg", cfg.ffmpeg,
    "--ffprobe", cfg.ffprobe, "--unit", "seconds", "--before", "0.2",
    "--after", "0.5", "--rms-sensitivity", "0.8", "--keep-every", "2",
    "--no-remove-duplicates",
  }
  equal(#analyze, #expected, "argv length")
  for index, value in ipairs(expected) do equal(analyze[index], value, "argv " .. index) end
  for _, argument in ipairs(analyze) do
    equal(argument:find("--min-score", 1, true), nil)
  end
  if not mc._IS_WINDOWS then
    equal(mc.shell_quote("a b'c"), "'a b'\\''c'")
  end
end)

test("process wrapper captures output and the real exit status", function()
  if mc._IS_WINDOWS then return end
  local work = temp_dir()
  local output, status = mc._execute_command("printf 'hello world'; exit 7", work)
  contains(output, "hello world")
  equal(status, 7)
  output, status = mc._execute_command({ "/bin/sh", "-c", "printf ok" }, work)
  contains(output, "ok")
  equal(status, 0)
  local directory = join(work, "directory with spaces")
  assert(mc.mkdir_p(directory))
  local script = join(directory, "arg writer's script.sh")
  local arguments = join(directory, "received arguments.txt")
  write(script, "#!/bin/sh\nprintf '%s\\n' \"$@\" > " .. mc.shell_quote(arguments) .. "\n")
  local _, chmod_status = mc._execute_command({ "/bin/chmod", "+x", script }, work)
  equal(chmod_status, 0)
  output, status = mc._execute_command({ script, "one two", "three'four", "five;six" }, work)
  equal(status, 0, output)
  equal(read(arguments), "one two\nthree'four\nfive;six\n")
end)

test("configuration merges panel then installer settings", function()
  local old_home = mc.MINECUT_HOME
  local home = temp_dir()
  mc.MINECUT_HOME = home
  local ok, err = pcall(function()
    write(join(home, "minecut-panel.json"), '{"threshold":0.6,"before":0.1}')
    write(join(home, "minecut.json"), '{"threshold":0.9,"ffmpeg":"/tmp/ffmpeg"}')
    local cfg = mc.load_config()
    equal(cfg.threshold, 0.9)
    equal(cfg.before, 0.1)
    equal(cfg.after, 0.5)
    equal(cfg.ffmpeg, "/tmp/ffmpeg")
    equal(cfg.engine_dir, join(home, "engine"))
  end)
  mc.MINECUT_HOME = old_home
  assert(ok, err)
end)


test("status pluralizes breaks and duplicates", function()
  equal(mc.status_text(1, 0), "1 break, 0 duplicates removed")
  equal(mc.status_text(23, 1), "23 breaks, 1 duplicate removed")
  equal(mc.status_text(0, 2), "0 breaks, 2 duplicates removed")
end)


local FakeItem = {}
FakeItem.__index = FakeItem
function FakeItem.new(media, start, duration)
  return setmetatable({ media = media, start = start, duration = duration }, FakeItem)
end
function FakeItem:GetMediaPoolItem() return self.media end
function FakeItem:GetSourceStartFrame() return self.start end
function FakeItem:GetDuration() return self.duration end
function FakeItem:GetName() return "clip.mp4" end

local FakeMediaItem = {}
FakeMediaItem.__index = FakeMediaItem
function FakeMediaItem.new(path)
  return setmetatable({ path = path, markers = {}, deleted = {} }, FakeMediaItem)
end
function FakeMediaItem:GetName() return mc.path_basename(self.path) end
function FakeMediaItem:GetClipProperty(key)
  local properties = {
    ["File Path"] = self.path,
    ["File Name"] = mc.path_basename(self.path),
    Frames = "900",
  }
  if key == nil then return properties end
  return properties[key]
end
function FakeMediaItem:GetMarkers()
  local result = {}
  for index, marker in ipairs(self.markers) do
    result[index] = { customData = marker[6] }
  end
  return result
end
function FakeMediaItem:AddMarker(frame, color, name, note, duration, custom)
  self.markers[#self.markers + 1] = { frame, color, name, note, duration, custom }
  return true
end
function FakeMediaItem:DeleteMarkerByCustomData(custom)
  self.deleted[#self.deleted + 1] = custom
  for index = #self.markers, 1, -1 do
    if self.markers[index][6] == custom then table.remove(self.markers, index) end
  end
  return true
end

local FakeTimeline = {}
FakeTimeline.__index = FakeTimeline
function FakeTimeline.new(items)
  return setmetatable({ items = items or {}, markers = {}, start_frame = 0 }, FakeTimeline)
end
function FakeTimeline:GetItemListInTrack(kind, track)
  if kind == "video" and track == 1 then return self.items end
  return {}
end
function FakeTimeline:GetCurrentVideoItem() return self.items[1] end
function FakeTimeline:GetStartFrame() return self.start_frame end
function FakeTimeline:GetSetting() return "30" end
function FakeTimeline:AddMarker(frame, color, name, note, duration, custom)
  self.markers[#self.markers + 1] = { frame, color, name, note, duration, custom }
  return true
end

local FakeMediaPool = {}
FakeMediaPool.__index = FakeMediaPool
function FakeMediaPool.new(options)
  return setmetatable({
    fail_create = options and options.fail_create or false,
    fail_import = options and options.fail_import or false,
    created = {}, imported = {},
  }, FakeMediaPool)
end
function FakeMediaPool:CreateEmptyTimeline(name)
  if self.fail_create then return nil end
  self.created[#self.created + 1] = { name = name, infos = {} }
  self.timeline = FakeTimeline.new()
  return self.timeline
end
function FakeMediaPool:AppendToTimeline(clip_infos)
  local created = self.created[#self.created]
  for _, info in ipairs(clip_infos) do
    created.infos[#created.infos + 1] = info
    self.timeline.items[#self.timeline.items + 1] = FakeItem.new(
      info.mediaPoolItem, info.startFrame, info.endFrame - info.startFrame)
  end
  return self.timeline.items
end
function FakeMediaPool:ImportTimelineFromFile(path, options)
  self.imported[#self.imported + 1] = { path = path, options = options }
  if self.fail_import then return nil end
  local document = mc.json.decode(read(path))
  local items = {}
  for _, clip in ipairs(document.tracks.children[1].children) do
    local start = clip.source_range.start_time.time
    local duration = clip.source_range.duration.time
    items[#items + 1] = FakeItem.new(nil, math.floor(start * 30 + 0.5), math.floor(duration * 30 + 0.5))
  end
  return FakeTimeline.new(items)
end
function FakeMediaPool:GetSelectedClips() return {} end

local FakeProject = {}
FakeProject.__index = FakeProject
function FakeProject.new(timeline, pool)
  return setmetatable({ timeline = timeline, current = timeline, pool = pool, saved = false }, FakeProject)
end
function FakeProject:GetName() return "minecut-test" end
function FakeProject:GetCurrentTimeline() return self.timeline end
function FakeProject:GetMediaPool() return self.pool end
function FakeProject:GetSetting() return "30" end
function FakeProject:SetCurrentTimeline(timeline) self.current = timeline end

local FakeProjectManager = {}
FakeProjectManager.__index = FakeProjectManager
function FakeProjectManager.new(project) return setmetatable({ project = project }, FakeProjectManager) end
function FakeProjectManager:GetCurrentProject() return self.project end
function FakeProjectManager:SaveProject() self.project.saved = true return true end

local FakeResolve = {}
FakeResolve.__index = FakeResolve
function FakeResolve.new(project)
  return setmetatable({ manager = FakeProjectManager.new(project) }, FakeResolve)
end
function FakeResolve:GetProjectManager() return self.manager end
function FakeResolve:GetProductName() return "DaVinci Resolve Studio" end
function FakeResolve:GetVersionString() return "21.0.0" end
function FakeResolve:Fusion() return self.fusion end

local function widget(properties, children)
  local result = properties or {}
  result.children = children
  return result
end

local function fake_ui()
  local ui = {}
  for _, kind in ipairs({ "VGroup", "HGroup", "Label", "LineEdit", "ComboBox", "CheckBox", "Button" }) do
    ui[kind] = function(_, properties, children)
      local view = widget(properties, children)
      view.WidgetType = kind
      return view
    end
  end
  return ui
end

local function collect_widgets(layout, views)
  views = views or {}
  if layout.ID then views[layout.ID] = layout end
  for _, child in ipairs(layout.children or {}) do collect_widgets(child, views) end
  return views
end

local function fake_dispatcher(ui, resolve)
  local dispatcher = { ui = ui, resolve = resolve }
  function dispatcher:AddWindow(properties, layout)
    local views = collect_widgets(layout)
    local combo = views.unitCombo
    function combo:AddItems(items)
      self.Items = items
      self.CurrentIndex = 0
      self.CurrentText = items[1]
    end
    local window = { On = setmetatable({}, {
      __index = function(table, key)
        local value = {}
        rawset(table, key, value)
        return value
      end,
    }), views = views, visible = false }
    function window:GetItems() return self.views end
    function window:Show() self.visible = true end
    function window:Hide() self.visible = false end
    self.window = window
    return window
  end
  function dispatcher:RunLoop()
    self.ran = true
    local window = self.window
    if self.configure then self.configure(window) end
    window.On.analyzeBtn.Clicked({})
    window.On.createBtn.Clicked({})
    window.On.minecutWin.Close({})
  end
  function dispatcher:ExitLoop() self.exited = true end
  return dispatcher
end

local function setup(options)
  local directory = temp_dir()
  local media = FakeMediaItem.new(join(directory, "clip.mp4"))
  local pool = FakeMediaPool.new(options)
  local source_timeline = FakeTimeline.new({ FakeItem.new(media, 0, 900) })
  local project = FakeProject.new(source_timeline, pool)
  local resolve = FakeResolve.new(project)
  local cfg = {
    work_dir = join(directory, "work"),
    engine_dir = join(directory, "engine"),
    require_test_project = false,
    save_after_build = options and options.save_after_build or false,
    threshold = 0.75,
  }
  return resolve, media, pool, project, cfg, directory
end

local function write_plan(directory, overrides)
  local plan = {
    plan_id = "abc123",
    source_name = "clip.mp4",
    source_path = join(directory, "clip.mp4"),
    fps = { num = 30, den = 1, value = 30 },
    analyzed_range = { start = 0, ["end"] = 900 },
    params = { rms_sensitivity = 0.75 },
    events = {
      { frame = 45, score = 0.9 },
      { frame = 150, score = 0.88 },
    },
    ranges = {
      { start = 39, ["end"] = 60, event_frame = 45, event_index = 0, score = 0.9 },
      { start = 144, ["end"] = 165, event_frame = 150, event_index = 1, score = 0.88 },
    },
    stats = { matched = 2, clips = 2, duplicates_removed = 0 },
  }
  for key, value in pairs(overrides or {}) do plan[key] = value end
  local path = join(directory, "plan.json")
  write(path, mc.json.encode(plan))
  return path
end

local function silent_log() end

test("builder creates an empty timeline and appends every range", function()
  local resolve, media, pool, project, cfg, directory = setup()
  local result = mc.build_from_plan(resolve, write_plan(directory), cfg, silent_log)
  equal(result.verified, true)
  equal(result.clips, 2)
  equal(result.events, 2)
  equal(result.duplicates_removed, 0)
  assert(result.timeline_name:find("^minecut %- Break %- %d%d%d%d%d%d$"))
  equal(#pool.created, 1)
  equal(#pool.created[1].infos, 2)
  equal(pool.created[1].infos[1].startFrame, 39)
  equal(pool.created[1].infos[1].endFrame, 60)
  equal(pool.created[1].infos[2].startFrame, 144)
  equal(pool.created[1].infos[2].endFrame, 165)
  equal(media.markers[1][1], 45)
  equal(media.markers[2][1], 150)
  equal(project.current.markers[1][1], 6)
  equal(project.current.markers[2][1], 27)
end)

test("builder clamps ranges to source and analyzed range", function()
  local resolve, _, pool, _, cfg, directory = setup()
  local plan_path = write_plan(directory, {
    analyzed_range = { start = 50, ["end"] = 155 },
    ranges = {
      { start = 0, ["end"] = 80, event_frame = 45 },
      { start = 140, ["end"] = 200, event_frame = 150 },
      { start = 300, ["end"] = 400, event_frame = 350 },
    },
  })
  local source_timeline = resolve.manager.project.timeline
  source_timeline.items[1].start = 50
  source_timeline.items[1].duration = 105
  local result = mc.build_from_plan(resolve, plan_path, cfg, silent_log)
  equal(result.clips, 2)
  equal(pool.created[1].infos[1].startFrame, 50)
  equal(pool.created[1].infos[1].endFrame, 80)
  equal(pool.created[1].infos[2].startFrame, 140)
  equal(pool.created[1].infos[2].endFrame, 155)
end)

test("builder applies safe ranges after clamping", function()
  local resolve, _, pool, _, cfg, directory = setup()
  local plan_path = write_plan(directory, {
    ranges = {
      { start = 123, ["end"] = 245, event_frame = 150 },
      { start = 490, ["end"] = 509, event_frame = 500 },
    },
  })
  mc.build_from_plan(resolve, plan_path, cfg, silent_log)
  equal(pool.created[1].infos[1].startFrame, 122)
  equal(pool.created[1].infos[1].endFrame, 248)
  equal(pool.created[1].infos[2].startFrame, 489)
  equal(pool.created[1].infos[2].endFrame, 510)
end)

test("builder refuses a mismatched plan", function()
  local resolve, _, pool, _, cfg, directory = setup()
  local path = write_plan(directory, { source_name = "other.mp4" })
  raises("does not match", function() mc.build_from_plan(resolve, path, cfg, silent_log) end)
  equal(#pool.created, 0)
end)

test("builder reports no breaks with Threshold instructions", function()
  local resolve, _, pool, _, cfg, directory = setup()
  local path = write_plan(directory, { ranges = mc.json.array(), events = mc.json.array() })
  raises("No breaks found. Lower Threshold under More settings and choose Analyze again.", function()
    mc.build_from_plan(resolve, path, cfg, silent_log)
  end)
  equal(#pool.created, 0)
end)

test("builder uses OTIO fallback when empty timeline creation fails", function()
  local resolve, _, pool, _, cfg, directory = setup({ fail_create = true })
  local result = mc.build_from_plan(resolve, write_plan(directory), cfg, silent_log)
  equal(result.otio_fallback, true)
  equal(#pool.imported, 1)
  equal(result.clips, 2)
  equal(result.verified, true)
  equal(#result.problems, 0)
end)

test("failed build still leaves preview markers", function()
  local resolve, media, _, _, cfg, directory = setup({ fail_create = true, fail_import = true })
  raises("Resolve rejected", function()
    mc.build_from_plan(resolve, write_plan(directory), cfg, silent_log)
  end)
  equal(#media.markers, 2)
  equal(media.markers[1][1], 45)
  equal(media.markers[2][1], 150)
end)

test("source markers are deleted and re-added idempotently", function()
  local resolve, media, _, _, cfg, directory = setup()
  local path = write_plan(directory)
  mc.build_from_plan(resolve, path, cfg, silent_log)
  mc.build_from_plan(resolve, path, cfg, silent_log)
  equal(#media.markers, 2)
  equal(#media.deleted, 2)
  equal(media.markers[1][6], "minecut:abc123:0")
  equal(media.markers[2][6], "minecut:abc123:1")
end)

test("timeline markers include timeline start frame", function()
  local resolve, _, pool, _, cfg, directory = setup()
  local original_create = pool.CreateEmptyTimeline
  pool.CreateEmptyTimeline = function(self, name)
    local timeline = original_create(self, name)
    timeline.start_frame = 100
    return timeline
  end
  mc.build_from_plan(resolve, write_plan(directory), cfg, silent_log)
  equal(pool.timeline.markers[1][1], 106)
  equal(pool.timeline.markers[2][1], 127)
end)

test("save uses project manager rather than project SaveProject", function()
  local resolve, _, _, project, cfg, directory = setup({ save_after_build = true })
  mc.build_from_plan(resolve, write_plan(directory), cfg, silent_log)
  equal(project.saved, true)
end)

test("verification reports item count and frame mismatches", function()
  local resolve, _, pool, _, cfg, directory = setup()
  local original_append = pool.AppendToTimeline
  pool.AppendToTimeline = function(self, infos)
    local items = original_append(self, infos)
    self.timeline.items[1].start = self.timeline.items[1].start + 1
    table.remove(self.timeline.items)
    return items
  end
  local result = mc.build_from_plan(resolve, write_plan(directory), cfg, silent_log)
  equal(result.verified, false)
  contains(table.concat(result.problems, "; "), "V1 item count 1 != planned clips 2")
  contains(table.concat(result.problems, "; "), "source start 40 != planned 39")
end)

test("headless writes last-result.json", function()
  local resolve, _, _, _, cfg, directory = setup()
  local old_analyze = mc.analyze_source
  mc.analyze_source = function()
    return write_plan(directory), mc.json.decode(read(join(directory, "plan.json")))
  end
  local ok, err = pcall(function()
    local result = mc.run_headless(resolve, cfg)
    equal(result.clips, 2)
    local saved = mc.json.decode(read(join(cfg.work_dir, "last-result.json")))
    equal(saved.timeline_name, result.timeline_name)
    equal(saved.clips, 2)
    equal(saved.events, 2)
    equal(saved.duplicates_removed, 0)
    equal(saved.verified, true)
    equal(#saved.problems, 0)
  end)
  mc.analyze_source = old_analyze
  assert(ok, err)
end)

test("panel analyzes and creates through UIManager callbacks", function()
  local resolve, _, pool, _, cfg, directory = setup()
  local ui = fake_ui()
  local dispatcher = fake_dispatcher(ui, resolve)
  dispatcher.configure = function(window)
    local views = window.views
    views.thresholdEdit.Text = "0.8"
    views.unitCombo.CurrentText = "Frames"
    views.keepEdit.Text = "2"
    views.dupCheck.Checked = false
  end
  resolve.fusion = { UIManager = ui }
  local old_home = mc.MINECUT_HOME
  local old_analyze = mc.analyze_source
  mc.MINECUT_HOME = directory
  mc.analyze_source = function(source, config, params)
    equal(params, nil)
    equal(config.threshold, 0.8)
    equal(config.unit, "frames")
    equal(config.keep_every, 2)
    equal(config.remove_duplicates, false)
    local path = write_plan(directory, {
      stats = { matched = 1, clips = 2, duplicates_removed = 0 },
    })
    return path, mc.json.decode(read(path))
  end
  local ok, err = pcall(function()
    local shown = mc.run_panel(resolve, cfg, {
      UIDispatcher = function(received_ui)
        equal(received_ui, ui)
        return dispatcher
      end,
    })
    equal(shown, true)
    equal(dispatcher.ran, true)
    equal(dispatcher.exited, true)
    local views = dispatcher.window.views
    equal(views.statusText.Text:find("^Created minecut %- Break %-"), 1)
    equal(views.createBtn.Enabled, true)
    equal(#pool.created, 1)
    local saved = mc.json.decode(read(join(directory, "minecut-panel.json")))
    equal(saved.threshold, 0.8)
    equal(saved.unit, "frames")
    equal(saved.keep_every, 2)
    equal(saved.remove_duplicates, false)
  end)
  mc.analyze_source = old_analyze
  mc.MINECUT_HOME = old_home
  assert(ok, err)
end)

test("headless file execution runs analyze and build once", function()
  if mc._IS_WINDOWS then return end
  local resolve, _, pool, _, _, directory = setup()
  local home = join(directory, "home with spaces")
  local engine = join(home, "engine")
  local work = join(home, "work")
  local out_dir = join(work, "clip")
  assert(mc.mkdir_p(out_dir))
  local binary = join(engine, "minecut")
  assert(mc.mkdir_p(engine))
  local plan_path = write_plan(directory)
  write(binary, table.concat({
    "#!/bin/sh",
    "printf '%s\\n' \"$@\" > " .. mc.shell_quote(join(directory, "engine-args.txt")),
    "while [ \"$#\" -gt 0 ]; do",
    "  if [ \"$1\" = \"--out\" ]; then shift; out=$1; fi",
    "  shift",
    "done",
    "cp " .. mc.shell_quote(plan_path) .. " \"$out/plan.json\"",
    "printf 'fake engine analyzed\\n'",
  }, "\n") .. "\n")
  local _, chmod_status = mc._execute_command({ "/bin/chmod", "+x", binary }, work)
  equal(chmod_status, 0)
  write(join(home, "minecut.json"), mc.json.encode({
    engine_dir = engine,
    work_dir = work,
    ffmpeg = "/bin/true",
    ffprobe = "/bin/true",
    threshold = 0.75,
  }))
  local old = {
    headless = rawget(_G, "MINECUT_HEADLESS"),
    resolve = rawget(_G, "resolve"),
    no_autorun = rawget(_G, "MINECUT_NO_AUTORUN"),
  }
  local wrapper = join(directory, "run-headless.lua")
  write(wrapper, table.concat({
    "MINECUT_HOME = " .. string.format("%q", home),
    "MINECUT_HEADLESS = true",
    "resolve = ...",
    "dofile(" .. string.format("%q", join(resolve_dir, "minecut.lua")) .. ")",
  }, "\n") .. "\n")
  _G.MINECUT_HEADLESS = nil
  _G.MINECUT_NO_AUTORUN = nil
  _G.resolve = nil
  local chunk = assert(loadfile(wrapper))
  local ok, err = pcall(chunk, resolve)
  _G.MINECUT_HEADLESS = old.headless
  _G.MINECUT_NO_AUTORUN = old.no_autorun
  _G.resolve = old.resolve
  assert(ok, err)
  equal(#pool.created, 1)
  local saved = mc.json.decode(read(join(work, "last-result.json")))
  equal(saved.clips, 2)
  equal(saved.events, 2)
  equal(saved.duplicates_removed, 0)
  equal(saved.verified, true)
  equal(#saved.problems, 0)
  contains(read(join(directory, "engine-args.txt")), "--rms-sensitivity\n0.75")
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
