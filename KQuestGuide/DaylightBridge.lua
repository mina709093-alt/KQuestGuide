-- DaylightUI 연동: 퀘스트 우클릭 메뉴(DaylightUI 추적창, 퀘스트 일지)에 "경로안내" 항목을 추가합니다.
-- 고르면 KQG.RouteQuest(Route.lua)로 그 퀘스트의 목표 위치까지 기존 핀·점선 경로 안내를 시작합니다.
--
-- DaylightUI 공개 API(DaylightUI.API 1.11 이상의 AddQuestMenu)만 사용합니다.
-- DaylightUI 파일은 고치지 않고, DaylightUI 코드도 가져오지 않습니다. 기존 메뉴 항목과 클릭 동작은 그대로입니다.
-- DaylightUI가 없거나, 꺼져 있거나, 버전이 맞지 않으면 아무 일도 하지 않습니다.
-- 이 항목의 함수에서 오류가 나도 DaylightUI가 이 항목만 빼고 나머지 메뉴는 정상 동작합니다.

local K = KQG
if type(K) ~= "table" then return end

local done = false
-- 메뉴에서 눈에 띄게: 보라색 #8A2BE2 (재료 획득처 툴팁의 전체 습득처 안내와 같은 색)
local LABEL = "|cff8A2BE2» 경로안내|r"

local function Setup()
  if done then return end
  local dui = rawget(_G, "DaylightUI")
  local api = type(dui) == "table" and dui.API
  if type(api) ~= "table" or api.major ~= 1 or type(api.minor) ~= "number" or api.minor < 11 then return end
  if type(api.For) ~= "function" then return end
  local me = api.For("KQuestGuide")
  if type(me) ~= "table" or type(me.AddQuestMenu) ~= "function" then return end
  done = true
  me.AddQuestMenu("route", {
    label = LABEL,
    show = function(quest)
      return type(quest) == "table" and K.CanRoute ~= nil and K.CanRoute(quest.questID) == true
    end,
    onClick = function(quest)
      if type(quest) == "table" and K.RouteQuest then K.RouteQuest(quest.questID) end
    end,
  })
end

---------------------------------------------------------------------------
-- (0.94.0) 시작 아이템 아이콘(StarterIcons.lua)을 붙일 DaylightUI 이름표 영역 — 읽기만 합니다.
--   공개 API(GetNameplate · Parts · On)만 쓰고, DaylightUI 프레임은 고치지 않습니다(우리 프레임의 위치 기준으로만 씀).
---------------------------------------------------------------------------
local function Api()
  local dui = rawget(_G, "DaylightUI")
  local api = type(dui) == "table" and dui.API
  if type(api) == "table" and api.major == 1 then return api end
  return nil
end

local function Secret(v)
  local f = rawget(_G, "issecretvalue")
  if type(f) ~= "function" then return false end
  local ok, s = pcall(f, v)
  return not ok or s == true
end

local function Visible(f)
  if type(f) ~= "table" or type(f.IsShown) ~= "function" then return false end
  local ok, on = pcall(f.IsShown, f)
  return ok and not Secret(on) and on == true
end

-- 이름 글자가 체력 막대 위에 있는지(또는 이름만 보이는 이름표인지). 막대 안이나 아래면 false
local function NameOnTop(name, frame)
  if type(name.GetPoint) ~= "function" then return false end
  local ok, point, rel = pcall(name.GetPoint, name, 1)
  if not ok or Secret(point) or Secret(rel) or type(point) ~= "string" then return false end
  return point:sub(1, 6) == "BOTTOM" or (point == "CENTER" and rel == frame)
end

-- 이 유닛의 DaylightUI 이름표에서 아이콘을 붙일 영역. side = true면 옆(체력 막대 먼저). 없으면 nil
K.DaylightPlateAnchor = function(unit, side)
  local api = Api()
  if not api or type(api.GetNameplate) ~= "function" or type(api.Parts) ~= "function" then return nil end
  local ok, frame = pcall(api.GetNameplate, unit)
  if not ok or not Visible(frame) then return nil end
  local okP, parts = pcall(api.Parts, frame)
  if not okP or type(parts) ~= "table" then return nil end
  local health = Visible(parts.health) and parts.health or nil
  local name = Visible(parts.name) and parts.name or nil
  if side then return health or name end
  if name and (not health or NameOnTop(name, frame)) then return name end
  return health
end

-- DaylightUI 이름표는 다시 쓰이므로(풀), 유닛이 붙거나 떨어질 때 그 유닛의 아이콘 위치만 다시 잡음
local watching = false
local function WatchPlates()
  local api = Api()
  if watching or not api or type(api.On) ~= "function" then return end
  watching = true
  local function moved(kind, _, unit, isPreview)
    if kind ~= "nameplate" or isPreview or type(unit) ~= "string" or not K.StarterPlateMoved then return end
    -- 떼어내는 도중일 수 있어 다음 프레임에
    if C_Timer and C_Timer.After then C_Timer.After(0, function() K.StarterPlateMoved(unit) end) end
  end
  api.On("FrameUnitChanged", moved, "KQuestGuide")
  api.On("FrameRemoved", moved, "KQuestGuide")
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function()
  pcall(Setup)
  pcall(WatchPlates)
end)
