-- minecut for the free edition of DaVinci Resolve: Workspace > Scripts > minecut.
-- Hands the open timeline to the minecut app, then adds the timelines the app makes.
-- It only exports and imports timelines, like the File menu does. The files are
-- described in link.js.

local folder = (os.getenv("USERPROFILE") or os.getenv("HOME")) .. "/.minecut/link/"
local id = os.time()
local function exists(name) return bmd.fileexists(folder .. name) end
local function save(timeline, name) return timeline:Export(folder .. name, resolve.EXPORT_OTIO, resolve.EXPORT_NONE) end

local function project() return resolve:GetProjectManager():GetCurrentProject() end

local original = project()
local projectId = original:GetUniqueId()
local timeline = original:GetCurrentTimeline()
if not timeline then error("minecut: open a timeline first.") end
save(timeline, "timeline-" .. id .. ".otio")

local waited = 0
while not exists("open-" .. id) do
  if waited > 120 then return end -- seconds; the app is not open (PATIENCE in link.js)
  bmd.wait(0.5)
  waited = waited + 0.5
end

local cut = 1
while exists("open-" .. id) do
  local name = id .. "-" .. cut .. ".otio"
  if exists("cut-" .. name) then
    local current = project()
    if not current or current:GetUniqueId() ~= projectId then return end
    local added = current:GetMediaPool():ImportTimelineFromFile(folder .. "cut-" .. name, { timelineName = os.date("minecut - %H%M%S"), importSourceClips = true })
    if added then
      current:SetCurrentTimeline(added)
      save(added, "done-" .. name)
    end
    cut = cut + 1
  end
  bmd.wait(0.3)
end
