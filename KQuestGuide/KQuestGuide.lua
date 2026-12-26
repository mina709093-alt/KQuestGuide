-- KQuestGuide: 한글 퀘스트 길잡이 (WoW: Forever)
-- 퀘스트 데이터는 Questie / QuestieDB (GPLv3 조건) 의 포에버 데이터에서 만들었습니다. NOTICE.txt 참고.
--
-- 하는 일: 지금 있는 지역에서 "받을 수 있는 퀘스트"와 "제출할 퀘스트"를 가까운 순서로 보여 주고,
--          다음 목적지 방향을 화살표로 알려 줍니다. 퀘스트 이름/NPC/지역은 모두 한글입니다.
-- 명령어: /kqg (창 열기/닫기)  /kqg 던전  /kqg 추천  /kqg 레벨링  /kqg 기록  /kqg 수집  /kqg skip  /kqg back  /kqg arrow  /kqg waypoint  /kqg gray  /kqg gray chain  /kqg 자동기준  /kqg 동선  /kqg 보기  /kqg 미리받기  /kqg 정리  /kqg 책  /kqg minimap  /kqg gear  /kqg plan  /kqg debug

local Q = KQG_DATA or {}
local MAP = KQG_MAP or {}

-- 퀘스트 데이터 칸 번호
-- (0.71.1) 칸 번호 상수를 표 F 하나로 묶어 메인 청크 지역 변수를 줄였습니다(Lua 5.1 한도 200).
-- (0.29.0) 안내(브레드크럼) 퀘스트 칸. BreadcrumbData.lua가 채웁니다(QuestieDB 27·28칸).
--   F.BCFOR: 이 퀘스트가 안내하는 퀘스트 번호, F.BCS: 이 퀘스트로 안내하는 퀘스트 번호 목록
local F = { NAME = 1, LVL = 2, MIN = 3, RACES = 4, CLASSES = 5, PREG = 6, PRES = 7, EXCL = 8, NEXT = 9, ZONE = 10,
  START = 11, END = 12, TEXT = 13, FLAGS = 14, PARENT = 15, MAXLVL = 16, BCFOR = 17, BCS = 18 }

local db
local frame, arrow
local dirty = true
local lastCompute = 0
local steps = {}          -- 계산된 단계 목록
local progress = {}       -- 진행 중인 퀘스트 목록 (이 지역)
local suggestions = {}    -- 이 지역에 할 게 없을 때 추천 지역
local curMap = nil
local inLog, logComplete, logIndex = {}, {}, {}
local logElite = {}
local completedSet = nil
local byMap = {}
local pinned = nil        -- 사용자가 목록에서 고른 단계 키
local lastSkip = {}       -- 되돌리기용
local forced = nil        -- 장비 추천 등에서 사용자가 지정한 목적지(화살표가 우선 따라감)

-- 버그 리포트용 기록 ---------------------------------------------------------
local bugs = {}            -- { key, tag, msg, trace, count, time }
local ringLog = {}         -- 최근 동작 기록 (리포트에 같이 담김)
local ReportBug, UpdateBugButton

local function RingPush(t)
  ringLog[#ringLog + 1] = string.format("%.0f ", GetTime and GetTime() or 0) .. tostring(t)
  if #ringLog > 40 then table.remove(ringLog, 1) end
end

local function Print(t)
  local ok = true
  RingPush((tostring(t):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")))
  DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99퀘스트 길잡이|r " .. tostring(t))
end

local function TraceHandler(e)
  local tr = ""
  if debugstack then tr = debugstack(2, 12, 0)
  elseif debug and debug.traceback then tr = debug.traceback("", 2) end
  return { msg = tostring(e), trace = tr }
end

-- 오류가 나도 조용히 넘어가지 않고 기록합니다 (버그 리포트 버튼이 나타남)
local function Guard(tag, fn)
  local ok, res = xpcall(fn, TraceHandler)
  if not ok then
    if type(res) ~= "table" then res = { msg = tostring(res), trace = "" } end
    if ReportBug then ReportBug(tag, res.msg, res.trace) end
    return false
  end
  return true
end

do
  local prev = geterrorhandler and geterrorhandler()
  if seterrorhandler then
    seterrorhandler(function(msg)
      pcall(function()
        if ReportBug and tostring(msg):find("KQuestGuide", 1, true) then
          ReportBug("lua", tostring(msg), (debugstack and debugstack(2, 12, 0)) or "")
        end
      end)
      if prev then return prev(msg) end
    end)
  end
end

-- 유틸 ----------------------------------------------------------------------

local function Bit(mask, bit)
  if not mask or mask == 0 then return true end
  return math.floor(mask / (2 ^ bit)) % 2 == 1
end

local function UiMapOf(area)
  if not area then return nil end
  return MAP[area]
end

local function MapName(uiMap)
  if C_Map and C_Map.GetMapInfo then
    local ok, info = pcall(C_Map.GetMapInfo, uiMap)
    if ok and info and info.name then return info.name end
  end
  return "지역 " .. tostring(uiMap)
end

local playerFaction, playerRaceBit, playerClassBit = "A", 0, 0
local function InitPlayer()
  local f = UnitFactionGroup and UnitFactionGroup("player")
  playerFaction = (f == "Horde") and "H" or "A"
  local ok, _, _, raceID = pcall(UnitRace, "player")
  if ok and raceID then
    if raceID >= 95 then playerRaceBit = raceID - 63 else playerRaceBit = raceID - 1 end
  end
  local ok2, _, _, classID = pcall(UnitClass, "player")
  if ok2 and classID then playerClassBit = classID - 1 end
end

local function IsDone(id)
  if completedSet then return completedSet[id] and true or false end
  if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
    return C_QuestLog.IsQuestFlaggedCompleted(id) and true or false
  end
  if IsQuestFlaggedCompleted then return IsQuestFlaggedCompleted(id) and true or false end
  return false
end

-- 퀘스트 로그 읽기
local function ReadLog()
  inLog, logComplete, logIndex = {}, {}, {}
  logElite = {}
  local n = 0
  if C_QuestLog and C_QuestLog.GetNumQuestLogEntries then
    n = C_QuestLog.GetNumQuestLogEntries()
  elseif GetNumQuestLogEntries then
    n = GetNumQuestLogEntries()
  end
  for i = 1, n do
    local qid, isHeader, complete, group
    if C_QuestLog and C_QuestLog.GetInfo then
      local info = C_QuestLog.GetInfo(i)
      if info then
        qid = info.questID
        isHeader = info.isHeader
        group = info.suggestedGroup
        if C_QuestLog.IsComplete then complete = C_QuestLog.IsComplete(qid) end
      end
    elseif GetQuestLogTitle then
      local _, _, grp, hdr, _, comp, _, id = GetQuestLogTitle(i)
      group = grp
      qid = id
      isHeader = hdr
      complete = (comp == 1)
    end
    if qid and not isHeader and qid > 0 then
      inLog[qid] = true
      logIndex[qid] = i
      if not complete and C_QuestLog and C_QuestLog.GetQuestObjectives then
        -- 완료 표시가 안 와도 목표가 모두 끝났으면 제출 가능으로 본다
        local ok, objs = pcall(C_QuestLog.GetQuestObjectives, qid)
        if ok and type(objs) == "table" and #objs > 0 then
          local all = true
          for _, ob in ipairs(objs) do
            if not ob.finished then all = false break end
          end
          if all then complete = true end
        end
      end
      if complete then logComplete[qid] = true end
      local elite = (type(group) == "number" and group > 1) or (type(group) == "string" and group ~= "")
      if not elite and C_QuestLog and C_QuestLog.GetQuestTagInfo then
        local ok, tag = pcall(C_QuestLog.GetQuestTagInfo, qid)
        if ok and type(tag) == "table" and (tag.isElite or tag.tagID == 1 or tag.tagID == 62 or tag.tagID == 81) then
          elite = true
        end
      end
      if elite then logElite[qid] = true end
    end
  end
  if GetQuestsCompleted then
    local ok, t = pcall(GetQuestsCompleted)
    if ok and type(t) == "table" then completedSet = t else completedSet = nil end
  else
    completedSet = nil
  end
end

-- 위치 / 거리 -----------------------------------------------------------------

local function PlayerPos()
  if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
  local m = C_Map.GetBestMapForUnit("player")
  if not m then return nil end
  local p = C_Map.GetPlayerMapPosition(m, "player")
  if not p then return nil end
  local x, y = p:GetXY()
  if not x or (x == 0 and y == 0) then return m, nil, nil end
  return m, x * 100, y * 100
end

local function WorldXY(uiMap, x, y)
  if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
  local ok, inst, pos = pcall(C_Map.GetWorldPosFromMapPos, uiMap, CreateVector2D(x / 100, y / 100))
  if ok and pos then
    local wx, wy = pos:GetXY()
    return wx, wy
  end
  return nil
end

-- 야드 거리(알 수 있을 때), 방향각
local function Measure(uiMap, tx, ty)
  local m, px, py = PlayerPos()
  if not m or m ~= uiMap or not px then return nil, nil end
  local dx, dy = tx - px, ty - py
  local bearing = math.atan2 and math.atan2(dx * 1.5, -dy) or math.atan(dx * 1.5, -dy)
  local ax, ay = WorldXY(uiMap, px, py)
  local bx, by = WorldXY(uiMap, tx, ty)
  local dist
  if ax and bx then
    dist = math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
  else
    dist = math.sqrt((dx * 1.5) ^ 2 + dy ^ 2) * 10 -- 대략값
  end
  return dist, bearing
end

-- 퀘스트 판정 -----------------------------------------------------------------

local function Hide_Gray()
  return db.hideGray ~= false
end

-- 회색(저레벨) 판정: 게임의 회색 기준(내 레벨 - 퀘스트 레벨 > 회색 범위)과 같게 합니다.
-- 회색 범위는 쓸 수 있는 게임 함수 순서대로 가져오고, 모두 없으면 7(예전 고정 기준과 같음)을 씁니다.
local GRAY_FALLBACK = 7
local grayRange, grayRangeSrc, grayRangeLevel = nil, nil, nil
local function PlainNum(v)
  if type(issecretvalue) == "function" then
    local ok, sec = pcall(issecretvalue, v)
    if ok and sec then return nil end
  end
  if type(v) == "number" and v >= 0 and v < 100 then return v end
  return nil
end
local function GrayRange()
  local lv = UnitLevel("player") or 0
  if grayRange and grayRangeLevel == lv then return grayRange, grayRangeSrc end
  local r, src
  if C_QuestLog and type(C_QuestLog.GetTrivialRange) == "function" then
    local ok, v = pcall(C_QuestLog.GetTrivialRange)
    if ok then r = PlainNum(v) if r then src = "C_QuestLog.GetTrivialRange" end end
  end
  if not r and type(GetQuestGreenRange) == "function" then
    local ok, v = pcall(GetQuestGreenRange, "player")
    if ok then r = PlainNum(v) if r then src = "GetQuestGreenRange" end end
  end
  if not r and type(UnitQuestTrivialLevelRange) == "function" then
    local ok, v = pcall(UnitQuestTrivialLevelRange, "player")
    if ok then r = PlainNum(v) if r then src = "UnitQuestTrivialLevelRange" end end
  end
  if not r then r, src = GRAY_FALLBACK, "기본값" end
  grayRange, grayRangeSrc, grayRangeLevel = r, src, lv
  return r, src
end
local function IsGrayLevel(ql, level)
  if type(ql) ~= "number" or ql <= 0 then return false end
  return level - ql > GrayRange()
end

-- 연계 판정: 이 퀘스트를 끝내야 열리는 퀘스트(다음 퀘스트, 이 퀘스트를 선행으로 요구하는 퀘스트)
local nextOf = {}         -- 퀘스트 번호 -> 이어지는 퀘스트 번호 목록 (BuildIndex에서 만듦)
local chainCache = {}     -- 계산할 때마다 비움
local CHAIN_DEPTH = 8

-- 내가 나중에 받을 수 있는 퀘스트인지 (레벨·선행 제외)
local function CanTakeLater(id, level)
  local r = Q[id]
  if not r then return false end
  if db.skipped[id] or (KQG.autoSkip and KQG.autoSkip[id]) or IsDone(id) then return false end
  if r[F.MAXLVL] and level > r[F.MAXLVL] then return false end
  if r[F.FLAGS] and math.floor(r[F.FLAGS]) % 2 == 1 then return false end
  if r.bl and KQG.Hidden(id) then return false end -- (0.31.1) BlockData.lua: 받을 수 없음·닫힌 축제
  if not Bit(r[F.RACES], playerRaceBit) then return false end
  if not Bit(r[F.CLASSES], playerClassBit) then return false end
  local s = r[F.START]
  local fr = s and s[7]
  if fr and fr ~= "" and not string.find(fr, playerFaction, 1, true) then return false end
  return true
end

-- id 다음으로 이어지는 퀘스트 중 test(번호)가 참인 것이 있는지 (CHAIN_DEPTH 단계까지)
local function ChainHas(id, test)
  local seen, cur = { [id] = true }, { id }
  for _ = 1, CHAIN_DEPTH do
    local nxt = {}
    for _, q in ipairs(cur) do
      for _, n in ipairs(nextOf[q] or {}) do
        if not seen[n] then
          seen[n] = true
          if test(n) then return true end
          nxt[#nxt + 1] = n
        end
      end
    end
    if #nxt == 0 then break end
    cur = nxt
  end
  return false
end

-- 연계를 따라가면 내 레벨에 맞는(회색이 아닌) 받을 수 있는 퀘스트가 나오는지
local function ChainLeadsToFit(id, level)
  local key = id .. ":" .. level
  local v = chainCache[key]
  if v == nil then
    v = ChainHas(id, function(n)
      return CanTakeLater(n, level) and not IsGrayLevel(Q[n][F.LVL], level)
    end)
    chainCache[key] = v
  end
  return v
end

-- 안내에서 뺄 회색 퀘스트인지 (연계 예외 반영)
local function GrayHidden(id, level)
  if not Hide_Gray() then return false end
  local r = Q[id]
  if not r or not IsGrayLevel(r[F.LVL], level) then return false end
  if db.grayChain ~= false and ChainLeadsToFit(id, level) then return false end
  return true
end

local function BuildIndex()
  byMap = {}
  nextOf = {}
  -- a를 끝내면 b가 열림
  local function AddNext(a, b)
    if a == b then return end
    local t = nextOf[a]
    if not t then t = {} nextOf[a] = t end
    t[#t + 1] = b
  end
  for id, r in pairs(Q) do
    local s = r[F.START]
    -- (0.38.1) 시작 좌표가 없는(-1, 인스턴스 안) 퀘스트는 수락 안내로 갈 곳이 없으므로 지역 목록에 넣지 않습니다
    --   (Guide 표는 이 함수보다 아래에서 선언되므로 Guide.XY를 쓰지 않고 직접 검사)
    if s and s[3] and type(s[4]) == "number" and type(s[5]) == "number" and s[4] >= 0 and s[5] >= 0 then
      local m = UiMapOf(s[3])
      if m then
        byMap[m] = byMap[m] or {}
        table.insert(byMap[m], id)
      end
    end
    -- 연계 색인: 다음 퀘스트와, 이 퀘스트를 선행으로 요구하는 퀘스트
    if r[F.NEXT] then AddNext(id, r[F.NEXT]) end
    if r[F.PREG] then for _, p in ipairs(r[F.PREG]) do AddNext(p, id) end end
    if r[F.PRES] then for _, p in ipairs(r[F.PRES]) do AddNext(p, id) end end
    -- (0.29.0) 안내 퀘스트 -> 안내받는 퀘스트 (회색 안내 퀘스트도 연계 예외로 남기기 위해)
    if r[F.BCFOR] then AddNext(id, r[F.BCFOR]) end
  end
  chainCache = {}
  if KQG.FamilyReset then KQG.FamilyReset() end   -- (0.95.1) 같은 계열 색인도 다시 (데이터가 바뀌었을 수 있음)
end

-- 레벨링 엔진 -------------------------------------------------------------------
-- 원칙: 지금 있는 지역이 최우선입니다. 이 지역에서 받을/수행할/제출할 퀘스트를 레벨 적합도와 체인으로 순서를 정합니다.
--  - 다른 지역 추천은 보조 안내(상단 문구)일 뿐, 현재 지역 목록을 지우거나 바꾸지 않습니다.
--  - 이동 추천은 현재 지역의 일이 부족하고, 다른 지역이 확실히 나을 때만 나옵니다.
--  - 순서(1~4순위): 이미 받은 퀘스트 제출/수행 > 새로 받을 적정 레벨 퀘스트 > 이어지는 체인 > 그 밖의 연계 퀘스트
--    5순위: 현재 지역 효율이 낮을 때만 다른 지역 이동 추천(상단 문구)
--  - 경험치 수치는 데이터에 없어서 레벨 차이, 체인, 퀘스트 양으로 효율을 가늠합니다.

local OBJ = KQG_OBJ or {}
local doneCache = {}
local locked = {}         -- 선행이 필요한 퀘스트 안내
local noloc = {}          -- 진행 중이지만 이 지역 목표 위치 데이터가 없는 퀘스트
local levelZone = nil     -- 지금 레벨링할 지역
local zoneRank = {}
local zoneEval = { score = 0, text = "알 수 없음", level = "none" }

local function DoneC(id)
  local v = doneCache[id]
  if v == nil then
    v = IsDone(id) and true or false
    doneCache[id] = v
  end
  return v
end

local function Fit(ql, level)
  if not ql or ql <= 0 then return 0.5 end
  local d = ql - level
  if d >= 5 then return 0.1 end
  if d >= 3 then return 0.5 end
  if d >= 0 then return 1.0 end
  if d >= -2 then return 0.9 end
  if d >= -4 then return 0.6 end
  if d >= -7 then return 0.3 end
  return 0.1
end

-- 종족/직업/진영/레벨/반복/배타 조건 (선행 조건 제외)
local function Basic(id, level)
  local r = Q[id]
  if not r then return false end
  if db.skipped[id] or (KQG.autoSkip and KQG.autoSkip[id]) then return false end   -- (0.57.1) 자동 건너뛰기는 이번 접속 동안만
  if DoneC(id) or inLog[id] then return false end
  -- (0.95.1) 같은 계열(이름·시작 NPC가 같고 번호만 다른 퀘스트)을 들고 있으면 게임이 주지 않음 (Guide.SiblingHeld)
  if KQG.SiblingHeld and KQG.SiblingHeld(id) then return false end
  if (r[F.MIN] or 0) > level then return false end
  if r[F.MAXLVL] and level > r[F.MAXLVL] then return false end
  if r[F.FLAGS] and math.floor(r[F.FLAGS]) % 2 == 1 then return false end
  if r.bl and KQG.Hidden(id) then return false end -- (0.31.1) BlockData.lua: 받을 수 없음·닫힌 축제
  if not Bit(r[F.RACES], playerRaceBit) then return false end
  if not Bit(r[F.CLASSES], playerClassBit) then return false end
  if r[F.EXCL] then
    for _, p in ipairs(r[F.EXCL]) do
      if DoneC(p) or inLog[p] then return false end
    end
  end
  if r[F.NEXT] and (DoneC(r[F.NEXT]) or inLog[r[F.NEXT]]) then return false end
  -- (0.29.0) 안내 퀘스트: 안내하는 퀘스트를 이미 받았거나 끝냈으면 필요 없음 (Questie와 같은 규칙)
  if r[F.BCFOR] and (DoneC(r[F.BCFOR]) or inLog[r[F.BCFOR]]) then return false end
  -- 이 퀘스트로 안내하는 퀘스트를 들고 있으면, 그 퀘스트를 제출하면서 받게 되므로 따로 안내하지 않음
  if r[F.BCS] then
    for _, b in ipairs(r[F.BCS]) do
      if inLog[b] then return false end
    end
  end
  local s = r[F.START]
  if not s or not s[3] then return false end
  local fr = s[7]
  if fr and fr ~= "" and not string.find(fr, playerFaction, 1, true) then return false end
  return true
end

local function PrereqUnmet(r)
  local un = {}
  if r[F.PREG] then
    for _, p in ipairs(r[F.PREG]) do
      if not DoneC(p) then un[#un + 1] = p end
    end
  end
  if r[F.PRES] then
    local any = false
    for _, p in ipairs(r[F.PRES]) do
      if DoneC(p) then any = true break end
    end
    if not any then
      for _, p in ipairs(r[F.PRES]) do un[#un + 1] = p end
    end
  end
  return un
end

-- 레벨 기준 (0.28.0: 목록과 계획이 같은 기준을 씁니다)
-- (0.29.0) 0.28.0 이후 새로 넣은 안내 값과 함수 모음. 이 파일의 바깥 local은 Lua 5.1 제한(200개)에 거의 닿아 있어서
-- 새 이름은 local을 늘리지 말고 이 표에 넣습니다.
local Guide = {}
-- (0.34.0) 이동 단계 문구: SPF가 있으면 SPF 안내 문구 (Extras.lua의 KQG.TravelHint)
function Guide.Travel(noSPF)
  return KQG.TravelHint and KQG.TravelHint(noSPF) or noSPF
end
Guide.ACCEPT_ABOVE = 8    -- 퀘스트 레벨이 내 레벨보다 이만큼 넘게 높으면 아직 수락 안내에 넣지 않음
Guide.HARD_ABOVE = 5      -- 내 레벨보다 이만큼 이상 높으면 어려운 퀘스트(계획에서 뒤로 미루거나 보류)

-- (0.95.1) 같은 계열 퀘스트: 이름과 시작(NPC·물건·오브젝트 번호)이 같고 퀘스트 번호만 다른 것
--   (전장 레벨 구간판 8374/8393/8394…, 8399/8400/8401… 등). 하나를 들고 있으면 게임이 다른 것을 주지 않는데
--   데이터에 배타(F.EXCL)가 없어 "안 받음"으로 보고 다시 받으러 보냈습니다
--   (진행 기록 2026-12-10·12-13: 8374 보유 중 8393 수락 안내 → NPC 앞에서 notoffered 반복, research/quest_guide_state).
--   판단은 여전히 퀘스트 번호로 하고, 이름은 같은 계열을 찾는 데만 씁니다.
Guide.famKey = nil   -- [퀘스트] = 계열 key (처음 쓸 때 만듦, BuildIndex 때 비움)
Guide.famOf = nil    -- [계열 key] = { 퀘스트, ... } (2개 이상인 계열만)
Guide.sibTold = {}   -- 이번 접속에서 진행 기록(h 줄)에 남긴 퀘스트
function Guide.FamilyBuild()
  local keyOf, all = {}, {}
  for qid, r in pairs(Q) do
    local s, nm = r[F.START], r[F.NAME]
    if type(nm) == "string" and nm ~= "" and type(s) == "table" and s[2] ~= nil then
      local k = nm .. "\1" .. tostring(s[1]) .. ":" .. tostring(s[2])
      keyOf[qid] = k
      local t = all[k]
      if t then t[#t + 1] = qid else all[k] = { qid } end
    end
  end
  local fam = {}
  for k, t in pairs(all) do
    if #t > 1 then
      table.sort(t)
      fam[k] = t
    end
  end
  Guide.famKey, Guide.famOf = keyOf, fam
end
-- 같은 계열 중 지금 퀘스트 목록에 있는 다른 퀘스트 번호 (없으면 nil)
function Guide.SiblingHeld(id)
  if not Guide.famOf then Guide.FamilyBuild() end
  local k = Guide.famKey[id]
  local t = k and Guide.famOf[k]
  if not t then return nil end
  for _, other in ipairs(t) do
    if other ~= id and inLog[other] then return other end
  end
  return nil
end
-- 같은 계열 퀘스트 목록 (자기 포함, 계열이 없으면 nil)
function Guide.Family(id)
  if not Guide.famOf then Guide.FamilyBuild() end
  local k = Guide.famKey[id]
  return k and Guide.famOf[k] or nil
end

-- (0.58.0) 대륙 지도인지. 배·비행 중에 접속하면 GetBestMapForUnit이 대륙 지도를 줄 수 있는데,
--   대륙에는 이 지역 퀘스트 자료가 없어 제출 단계만 남고 수락 안내가 사라집니다. 기준 지역으로 잡지 않습니다.
Guide.CONTINENT = { [1414] = true, [1415] = true }   -- 칼림도어, 동부 왕국
function Guide.IsContinent(m)
  if type(m) ~= "number" then return false end
  if Guide.CONTINENT[m] then return true end
  if C_Map and C_Map.GetMapInfo then
    local ok, info = pcall(C_Map.GetMapInfo, m)
    local t = ok and type(info) == "table" and info.mapType or nil
    local want = (Enum and Enum.UIMapType and Enum.UIMapType.Continent) or 2
    if type(t) == "number" and not Guide.Secret(t) and t == want then return true end
  end
  return false
end

-- (0.63.3) 지도가 속한 대륙 (부모 지도를 따라 올라감). 모르면 nil. 점검 보고서 E5
Guide.contCache = {}
function Guide.ContinentOf(m)
  if type(m) ~= "number" then return nil end
  local c = Guide.contCache[m]
  if c then return c end
  local cur, found = m, false
  for _ = 1, 6 do
    if Guide.IsContinent(cur) then found = cur break end
    if not (C_Map and C_Map.GetMapInfo) then break end
    local ok, info = pcall(C_Map.GetMapInfo, cur)
    local pm = ok and type(info) == "table" and info.parentMapID or nil
    if type(pm) ~= "number" or Guide.Secret(pm) or pm == 0 or pm == cur then break end
    cur = pm
  end
  if found then Guide.contCache[m] = found end   -- 찾은 것만 기억 (모르면 다음에 다시 봄)
  return found or nil
end
-- (0.63.3) 다른 지역 선행을 하러 새로 보내는 조건: 이 지역에서 바로 받을 만한 퀘스트가 이 수 이하일 때만,
-- 다른 대륙이면 보내지 않음(창의 "선행" 알약에서 직접 고를 수 있음). 이미 정한 목표(planTarget)는 그대로 이어 갑니다.
Guide.EXT_FEW = 3

-- (0.38.1) 게임이 준 값이 비밀값인지. 비밀값은 비교(==)만 해도 오류가 납니다.
function Guide.Secret(v)
  if type(issecretvalue) ~= "function" then return false end
  local ok, s = pcall(issecretvalue, v)
  return ok and s and true or false
end
-- (0.38.1) 안내에 쓸 수 있는 지도 좌표인지. 자료의 (-1, -1)은 "인스턴스 안이라 좌표 없음"입니다(1,013곳).
function Guide.XY(x, y)
  return type(x) == "number" and type(y) == "number" and x >= 0 and y >= 0 and x <= 100 and y <= 100
end
-- 위치 표(loc = { 종류, 번호, 지역, x, y, ... })가 지도 위 좌표를 가졌는지
function Guide.HasXY(loc)
  return type(loc) == "table" and loc[3] ~= nil and Guide.XY(loc[4], loc[5])
end

-- 지금 받을 수 있는 퀘스트 (선행 충족 + 부모/레벨 회색 설정 반영)
local function Avail(id, level)
  if not Basic(id, level) then return false end
  local r = Q[id]
  if GrayHidden(id, level) then return false end
  if (r[F.LVL] or 0) - level > Guide.ACCEPT_ABOVE then return false end -- 너무 높은 레벨은 아직 추천하지 않음
  if r[F.PARENT] and not inLog[r[F.PARENT]] then return false end
  return #PrereqUnmet(r) == 0
end

-- 앞으로 이어지는 후속 퀘스트들
local function NextChain(id)
  local list, cur, seen = {}, id, {}
  while #list < 8 do
    local r = Q[cur]
    local nx = r and r[F.NEXT]
    if not nx or seen[nx] or not Q[nx] then break end
    seen[nx] = true
    list[#list + 1] = nx
    cur = nx
  end
  return list
end

local function ChainBonus(id, level)
  local sum = 0
  for _, nx in ipairs(NextChain(id)) do
    sum = sum + Fit(Q[nx][F.LVL], level) * 0.25
  end
  if sum > 1 then sum = 1 end
  return sum
end

-- (0.29.0) 선행 사슬의 첫 걸음이 얼마나 먼지 (작을수록 가까움). 같은 지도면 지도 좌표 거리,
-- 다른 지도면 100000, 위치를 모르면 1e9. 내 위치(chainPos)는 Compute가 계산할 때마다 채웁니다.
Guide.chainPos = {}
function Guide.ChainCost(ch)
  local first = ch and ch[1]
  local r = first and Q[first]
  local loc = r and (inLog[first] and r[F.END] or r[F.START])
  local mp = loc and loc[3] and UiMapOf(loc[3])
  if not mp then return 1e9 end
  if mp ~= Guide.chainPos.map or not Guide.chainPos.x or not loc[4] then return 100000 end
  return math.sqrt(((loc[4] - Guide.chainPos.x) * 1.5) ^ 2 + (loc[5] - Guide.chainPos.y) ^ 2)
end

-- 거꾸로 따라가 "처음 받을 퀘스트"부터의 사슬을 만듭니다. 불가능하면 nil.
local function Backchain(id, level, depth)
  if depth > 8 then return nil end
  local r = Q[id]
  if not r then return nil end
  if inLog[id] then return { id } end
  if not Basic(id, level + 12) then return nil end
  local un = PrereqUnmet(r)
  if #un == 0 then return { id } end
  -- (0.29.0) 반드시 할 선행(F.PREG)은 다 했고 "아무거나 하나"(F.PRES)만 남았으면, 첫 걸음이 가장 가까운 쪽을 고릅니다
  local pregLeft = false
  for _, p in ipairs(r[F.PREG] or {}) do
    if not DoneC(p) then pregLeft = true break end
  end
  if not pregLeft and #un > 1 then
    local best, bc
    for _, p in ipairs(un) do
      local sub = Backchain(p, level, depth + 1)
      if sub then
        local c = Guide.ChainCost(sub)
        if not best or c < bc then best, bc = sub, c end
      end
    end
    if best then best[#best + 1] = id end
    return best
  end
  for _, p in ipairs(un) do
    local sub = Backchain(p, level, depth + 1)
    if sub then
      sub[#sub + 1] = id
      return sub
    end
  end
  return nil
end

-- 목표 이름 한글화: 데이터에 영어 이름만 있으면, 퀘스트 로그(게임 클라이언트)가 주는 한글 목표 문구를 쓴다
local OBJ_API_TYPE = { k = "monster", i = "item", o = "object", e = "event" }
local function HasHangul(s)
  return type(s) == "string" and s:find("[\234-\237][\128-\191][\128-\191]") ~= nil
end
local function CleanObjText(t)
  if type(t) ~= "string" or t == "" then return nil end
  t = t:gsub("^%s*%d+%s*/%s*%d+%s*", ""):gsub("[:：]%s*%d+%s*/%s*%d+%s*$", ""):gsub("%s*%(%d+/%d+%)%s*$", "")
  t = t:gsub("%s+처치$", ""):gsub("%s+$", "")
  return t ~= "" and t or nil
end
local function LocalObjNames(qid, rows)
  local names = {}
  if not (C_QuestLog and C_QuestLog.GetQuestObjectives) then return names end
  local need = false
  for _, o in ipairs(rows) do if o[1] ~= "e" and not HasHangul(o[2]) then need = true break end end
  if not need then return names end
  local ok, objs = pcall(C_QuestLog.GetQuestObjectives, qid)
  if not ok or type(objs) ~= "table" or #objs == 0 then return names end
  local byType, order, seenName = {}, {}, {}
  for _, ob in ipairs(objs) do
    local t = ob.type or "?"
    byType[t] = byType[t] or {}
    table.insert(byType[t], CleanObjText(ob.text))
  end
  for i, o in ipairs(rows) do
    if o[1] ~= "e" and not HasHangul(o[2]) then
      local t = OBJ_API_TYPE[o[1]] or "?"
      local list = byType[t]
      if not seenName[o[2]] then
        order[t] = (order[t] or 0) + 1
        seenName[o[2]] = order[t]
      end
      local pick = list and (list[seenName[o[2]]] or (#list == 1 and list[1]))
      if not pick and #objs == 1 then pick = CleanObjText(objs[1].text) end
      names[i] = pick
    end
  end
  return names
end

local function ObjectiveSteps(qid, level)
  local rows = OBJ[qid]
  local out = {}
  if not rows then return out end
  local ko = inLog[qid] and LocalObjNames(qid, rows) or {}
  local dn = (inLog[qid] and KQG.ObjDoneRows) and KQG.ObjDoneRows(qid, rows) or {}   -- (0.55.0) 끝낸 목표는 뺌
  for i, o in ipairs(rows) do
    local map = UiMapOf(o[3])
    if map and not dn[i] and Guide.XY(o[4], o[5]) then   -- (0.38.1) 좌표 없는(-1) 인스턴스 안 목표는 뺌
      local name = (o[1] == "e") and "탐험 지점" or (ko[i] or o[2])
      table.insert(out, { kind = "doing", map = map, loc = { "q", qid, o[3], o[4], o[5], name, nil }, otype = o[1] })
    end
  end
  return out
end

local BuildPlan
local QName
-- 계획 엔진 (수집 계획 + 수행 계획 + 외부 선행 퀘스트) ---------------------------------------
-- 순서: [외부 지역 선행 퀘스트 → 복귀] → 완료한 퀘스트 제출 → 수집 계획(수락 순서) → 수행 계획(목표 동선 묶음) → 다음 지역
-- 수락 순서는 NPC 방문 거리가 짧은 순서(가장 가까운 곳부터 이어서)이고,
-- 수행 순서는 "목표가 가까운 퀘스트를 한 구간으로 묶은 뒤" 거리와 난이도를 함께 보고 정합니다.
-- 난이도가 높은 퀘스트(레벨 +5 이상)는 보류하고 레벨이 오르면 다시 평가합니다.
-- 교통수단(비행/배/포탈)은 이 데이터에 없어서 안내하지 않습니다. 이용 가능하다고 가정하지 않습니다.

local STATE_KO = {
  MOVING_TO_QUEST_GIVER = "퀘스트 NPC로 이동",
  ACCEPTING_QUEST = "퀘스트 수락",
  MOVING_TO_NEXT_QUEST_GIVER = "다음 퀘스트 NPC로 이동",
  TRAVELING_TO_PREREQUISITE_REGION = "선행 퀘스트 지역으로 이동",
  COMPLETING_PREREQUISITE_QUEST = "선행 퀘스트 진행",
  RETURNING_TO_TARGET_REGION = "원래 지역으로 복귀",
  MOVING_TO_OBJECTIVE = "목표 지점으로 이동",
  COMPLETING_OBJECTIVE = "목표 수행",
  MOVING_TO_TURN_IN_NPC = "제출 NPC로 이동",
  TURNING_IN_QUEST = "퀘스트 제출",
  MOVING_TO_NEXT_REGION = "다음 지역으로 이동",
  GRINDING_NEARBY = "근처에서 사냥",   -- (0.99.0) 레벨링 자동 모드 [근처 사냥]
}

local planHist = {}       -- 최근 완료한 단계 (최대 3)
local prevSteps = {}
local planDeferred = {}   -- 난이도 때문에 보류한 퀘스트
local planSkippedN = 0
local function SkipKey(g)
  return tostring(g.key) .. ":" .. table.concat(g.quests or {}, ",")
end
local planMode = "normal"
local anchorMap          -- 기준 지역: 퀘스트 갱신/파티 모드 시작 때만 바뀌고, 지역을 옮겨도 유지된다
-- (0.28.0) 기준 지역 자동 전환: 지난 계산에서 이동을 추천한 지역들(지도 번호 -> true).
-- 이 중 한 곳에 도착하면 그 지역을 새 기준으로 삼습니다. 끄기: /kqg 자동기준 (db.autoAnchor == false)
Guide.autoTargets = {}

-- 이동 추천 지역 모으기: [다음 지역] 단계의 지도와 지역 이동 추천(levelZone, 후보 목록).
-- 다른 지역 선행 퀘스트를 하러 가는 중(external)에는 모으지 않습니다(원래 지역으로 돌아와야 하므로).
function Guide.CollectAutoTargets(list, mode, zone, sugg)
  local t = {}
  if mode == "external" then return t end
  for _, g in ipairs(list or {}) do
    if g.state == "MOVING_TO_NEXT_REGION" and g.map and type(g.key) == "string" and string.sub(g.key, 1, 6) == "region" then
      t[g.map] = true
    end
  end
  if zone then t[zone] = true end
  for _, s in ipairs(sugg or {}) do
    if s.map then t[s.map] = true end
  end
  return t
end

-- (0.29.0) 떠나기 전에 받아 가기: 다음에 갈 지역(zones)의 내 레벨 퀘스트 중
--  - 선행 사슬의 첫 퀘스트가 지금 지역(m)에서 시작하면 그 퀘스트("pre"),
--  - 그 퀘스트로 안내하는 퀘스트(브레드크럼)가 지금 지역에서 시작하면 그 퀘스트("bc")를
-- 지금 받을 퀘스트로 고릅니다. 회색이라도 고릅니다(다음 지역 퀘스트를 여는 데 필요하므로).
-- 결과: 퀘스트 번호 -> { target = 다음 지역 퀘스트, map = 다음 지역, why = "pre" | "bc" }. 끄기: /kqg 미리받기
Guide.prepick = {}
function Guide.PrepickTake(out, q, level, m, target, tm, why)
  if out[q] or inLog[q] then return end
  local qr = Q[q]
  local s = qr and qr[F.START]
  if not (s and s[3] and UiMapOf(s[3]) == m) then return end
  if not Basic(q, level) or #PrereqUnmet(qr) > 0 then return end
  if qr[F.PARENT] and not inLog[qr[F.PARENT]] then return end
  if (qr[F.LVL] or 0) - level > Guide.ACCEPT_ABOVE then return end
  out[q] = { target = target, map = tm, why = why }
end
function Guide.FindPrepick(level, m, zones)
  local out = {}
  if not m or db.prepick == false then return out end
  for _, tm in ipairs(zones or {}) do
    if tm ~= m then
      for _, id in ipairs(byMap[tm] or {}) do
        local r = Q[id]
        if Fit(r[F.LVL], level) >= 0.5 and Basic(id, level) then
          if #PrereqUnmet(r) > 0 then
            local ch = Backchain(id, level, 0)
            if ch and #ch > 1 then Guide.PrepickTake(out, ch[1], level, m, id, tm, "pre") end
          else
            for _, b in ipairs(r[F.BCS] or {}) do Guide.PrepickTake(out, b, level, m, id, tm, "bc") end
          end
        end
      end
    end
  end
  return out
end

-- 지도 좌표(%)를 야드로 바꾸는 배율. 지역마다 크기가 달라서 실제 월드 좌표로 보정합니다.
local scaleX, scaleY = 15, 10

local function CalibrateScale(m)
  scaleX, scaleY = 15, 10
  local x1, y1 = WorldXY(m, 0, 50)
  local x2, y2 = WorldXY(m, 100, 50)
  if x1 and x2 then
    local w = math.sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2)
    if w > 0 then scaleX = w / 100 end
  end
  local x3, y3 = WorldXY(m, 50, 0)
  local x4, y4 = WorldXY(m, 50, 100)
  if x3 and x4 then
    local h = math.sqrt((x3 - x4) ^ 2 + (y3 - y4) ^ 2)
    if h > 0 then scaleY = h / 100 end
  end
end

local function MapDist(x1, y1, x2, y2)
  return math.sqrt(((x1 - x2) * scaleX) ^ 2 + ((y1 - y2) * scaleY) ^ 2)
end

local function NNOrder(items, getXY, sx, sy, penalty)
  local out, rest = {}, {}
  for i, v in ipairs(items) do rest[i] = v end
  local cx, cy = sx, sy
  while #rest > 0 do
    local bi, bc = 1, 1e18
    for i, v in ipairs(rest) do
      local x, y = getXY(v)
      local c = (cx and x) and MapDist(cx, cy, x, y) or 0
      if penalty then c = c + penalty(v) end
      if c < bc then bi, bc = i, c end
    end
    local v = table.remove(rest, bi)
    out[#out + 1] = v
    local x, y = getXY(v)
    if x then cx, cy = x, y end
  end
  return out
end

local function MkStep(kind, state, key, quests, loc)
  local map = loc and loc[3] and UiMapOf(loc[3])
  return { kind = kind, state = state, key = key, quests = quests, loc = loc, map = map }
end

local function SortedQuests(ids)
  table.sort(ids, function(a, b)
    local la, lb = (Q[a] and Q[a][F.LVL]) or 0, (Q[b] and Q[b][F.LVL]) or 0
    if la ~= lb then return la < lb end
    return a < b
  end)
  return ids
end

-- 한 퀘스트의 "지금 할 행동" 단계 (선행 사슬용)
local function SeqStep(cq)
  local r = Q[cq]
  if not r or DoneC(cq) then return nil end
  if inLog[cq] then
    if logComplete[cq] then
      local e = r[F.END]
      if Guide.HasXY(e) then return MkStep("turnin", "COMPLETING_PREREQUISITE_QUEST", "pt" .. cq, { cq }, e) end
    else
      -- (0.38.1) 좌표가 있는 첫 목표 (예전에는 첫 줄만 봐서 인스턴스 안(-1) 목표로 안내할 수 있었음)
      local row
      for _, o in ipairs(OBJ[cq] or {}) do
        if Guide.HasXY(o) then row = o break end
      end
      if row then
        return MkStep("doing", "COMPLETING_PREREQUISITE_QUEST", "pd" .. cq, { cq }, { "q", cq, row[3], row[4], row[5], (row[1] == "e") and "탐험 지점" or row[2], nil })
      end
      local e = r[F.END]
      if Guide.HasXY(e) then return MkStep("doing", "COMPLETING_PREREQUISITE_QUEST", "pd" .. cq, { cq }, e) end
    end
    return nil
  end
  local s = r[F.START]
  if Guide.HasXY(s) then return MkStep("accept", "MOVING_TO_QUEST_GIVER", "pa" .. cq, { cq }, s) end
  return nil
end

-- 현재 지역 퀘스트 중 "다른 지역의 선행 퀘스트"가 필요한 것을 전체 데이터에서 찾는다
local function FindExternal(level, m)
  local t = db.planTarget
  if t then
    local r = Q[t.qid]
    local valid = r and not DoneC(t.qid) and not inLog[t.qid] and not (db.planSkipExt and db.planSkipExt[t.qid])
    if valid and Avail(t.qid, level) then
      if m == t.map then
        valid = false -- 개방 확인됨: 원래 지역에 돌아왔다
      else
        return t, nil -- 개방됨. 복귀만 남음
      end
    end
    if valid then
      local ch = Backchain(t.qid, level, 0)
      if ch and #ch > 1 then return t, ch end
    end
    db.planTarget = nil
  end
  if db.planExternal == false or not m then return nil end
  -- (0.63.3) 이 지역에 바로 받을 만한 퀘스트가 많으면 아직 다른 지역으로 보내지 않음 (점검 보고서 B-4 1085 헛걸음)
  local here = 0
  for _, id in ipairs(byMap[m] or {}) do
    if Fit(Q[id][F.LVL], level) >= 0.5 and Avail(id, level) then
      here = here + 1
      if here > Guide.EXT_FEW then return nil end
    end
  end
  local myCont = Guide.ContinentOf(m)
  local best, bch, bf
  for _, id in ipairs(byMap[m] or {}) do
    local r = Q[id]
    local f = Fit(r[F.LVL], level)
    if f >= 0.5 and Basic(id, level) and not (db.planSkipExt and db.planSkipExt[id]) then
      local un = PrereqUnmet(r)
      if #un > 0 then
        local ch = Backchain(id, level, 0)
        if ch and #ch > 1 and #ch <= 4 then
          local fq = Q[ch[1]]
          local fl = inLog[ch[1]] and fq[F.END] or fq[F.START]
          local fm = fl and fl[3] and UiMapOf(fl[3])
          local fc = myCont and Guide.ContinentOf(fm)
          if fm and fm ~= m and not (fc and fc ~= myCont) and (not bf or f > bf) then
            best, bch, bf = id, ch, f
          end
        end
      end
    end
  end
  if best then
    db.planTarget = { qid = best, map = m }
    return db.planTarget, bch
  end
  return nil
end

local function StepDone(g)
  if not g or not g.quests then return false end
  if g.kind == "accept" then
    for _, id in ipairs(g.quests) do
      if not (inLog[id] or DoneC(id)) then return false end
    end
    return true
  elseif g.kind == "doing" then
    for _, id in ipairs(g.quests) do
      if inLog[id] and not logComplete[id] then return false end
      -- (0.39.0) 아직 안 받은(또는 포기한) 퀘스트의 목표 단계는 끝난 것이 아님 (한 동선 계획의 "수락 후" 단계)
      if not inLog[id] and not DoneC(id) then return false end
    end
    return true
  elseif g.kind == "turnin" then
    for _, id in ipairs(g.quests) do
      if not DoneC(id) then return false end
    end
    return true
  end
  return false
end

local function ClientTurnPoint(qid, m)
  if C_QuestLog and C_QuestLog.GetNextWaypoint then
    local ok, cm, cx, cy = pcall(C_QuestLog.GetNextWaypoint, qid)
    if ok and type(cm) == "number" and type(cx) == "number" and type(cy) == "number" and (not m or cm == m) then
      return cm, cx * 100, cy * 100
    end
  end
  if m and C_QuestLog and C_QuestLog.GetQuestsOnMap then
    local ok, list = pcall(C_QuestLog.GetQuestsOnMap, m)
    if ok and type(list) == "table" then
      for _, q in ipairs(list) do
        if q.questID == qid and type(q.x) == "number" and type(q.y) == "number" then
          return m, q.x * 100, q.y * 100
        end
      end
    end
  end
  return nil
end

-- (0.29.0) 다른 지역 선행을 하러 가는 중에도 미리 받기: 지도 mp에서 받을 미리 받기 퀘스트를
-- NPC별 수락 단계로 묶어 가까운 순서로 돌려줍니다. 고른 퀘스트는 Guide.prepick에도 넣습니다(/kqg debug).
-- pp: FindPrepick 결과, skip: 넣지 않을 퀘스트(선행 사슬)
function Guide.PrepickSteps(pp, mp, skip, sx, sy)
  local hubs, list = {}, {}
  for q, info in pairs(pp) do
    local st = Q[q] and Q[q][F.START]
    if not skip[q] and Guide.HasXY(st) and UiMapOf(st[3]) == mp then
      Guide.prepick[q] = Guide.prepick[q] or info
      local key = "ppacc" .. st[1] .. st[2]
      local g = hubs[key]
      if not g then
        g = MkStep("accept", "MOVING_TO_NEXT_QUEST_GIVER", key, {}, st)
        g.prepick = info
        hubs[key] = g
        list[#list + 1] = g
      end
      g.quests[#g.quests + 1] = q
    end
  end
  for _, g in ipairs(list) do SortedQuests(g.quests) end
  table.sort(list, function(a, b) return a.key < b.key end)   -- pairs 순서에 흔들리지 않게
  return NNOrder(list, function(g) return g.loc[4], g.loc[5] end, sx, sy)
end

BuildPlan = function(level, m)
  if not m then return end
  CalibrateScale(m)
  db.planSkip = db.planSkip or {}
  local pm, px, py = PlayerPos()
  -- (0.58.0) 기준 지도와 다른 지도에 있으면 그 지도 좌표를 기준 지도 좌표로 쓰지 않음(LinePlan ctx 약속: 다른 지도면 nil).
  --   기준 지도 안(동굴 같은 하위 지도 등)이면 기준 지도에서 본 내 위치를 씀(0~1 안일 때만)
  if pm and pm ~= m then
    px, py = nil, nil
    if C_Map and C_Map.GetPlayerMapPosition then
      local ok, p = pcall(C_Map.GetPlayerMapPosition, m, "player")
      if ok and type(p) == "table" and p.GetXY then
        local okx, x, y = pcall(p.GetXY, p)
        if okx and type(x) == "number" and type(y) == "number" and not Guide.Secret(x) and not Guide.Secret(y)
          and x > 0 and x < 1 and y > 0 and y < 1 then
          px, py = x * 100, y * 100
        end
      end
    end
  end
  Guide.planPos = (px and py) and { m, px, py } or nil   -- (0.96.0) 목적지 약속(Commit) 거리 비교용: 기준 지도에서 본 내 위치
  local plan = {}
  planDeferred = {}
  planSkippedN = 0
  planMode = "normal"

  local function Add(g)
    if db.planSkip[SkipKey(g)] then
      planSkippedN = planSkippedN + 1
    else
      plan[#plan + 1] = g
    end
  end

  -- 1) 외부 지역 선행 퀘스트
  local t, chain = FindExternal(level, m)
  if t then
    planMode = "external"
    local seq = {}
    if chain then
      for i = 1, #chain - 1 do
        local g = SeqStep(chain[i])
        if g then
          g.chain = { target = t.qid, map = t.map, idx = i, total = #chain - 1 }
          seq[#seq + 1] = g
        end
      end
    end
    local first = seq[1]
    if first and first.map and first.map ~= m then
      local tr = MkStep("travel", "TRAVELING_TO_PREREQUISITE_REGION", "ptravel" .. t.qid, { chain[1] }, first.loc)
      tr.chain = { target = t.qid, map = t.map, idx = 0, total = #chain - 1 }
      tr.title = "|cfff2b851[이동]|r " .. MapName(first.map) .. "(으)로 이동 (선행 퀘스트: " .. QName(t.qid) .. ")"
      tr.where = Guide.Travel("교통수단 정보가 없어 직접 이동하세요. 비행경로/배를 추천하지 않습니다.")
      Add(tr)
    end
    -- (0.29.0) 선행을 하러 간 지역에서도 미리 받기: 그 지역의 마지막 선행 단계 뒤에 수락 단계를 넣습니다.
    -- 대상 = 다음에 갈 지역들 + 기준 지역(돌아가서 할 퀘스트의 선행·안내 퀘스트도 그 지역에서 받아 가게)
    local skip = { [t.qid] = true }
    for _, q in ipairs(chain or {}) do skip[q] = true end
    local ppZones = { m }
    for _, z in ipairs(Guide.prepickZones or {}) do ppZones[#ppZones + 1] = z end
    for i, g in ipairs(seq) do
      Add(g)
      local nx = seq[i + 1]
      if g.map and g.map ~= m and not (nx and nx.map == g.map) then
        for _, pg in ipairs(Guide.PrepickSteps(Guide.FindPrepick(level, g.map, ppZones), g.map, skip, g.loc[4], g.loc[5])) do
          Add(pg)
        end
      end
    end
    if m ~= t.map or #seq > 0 then
      local tl = Q[t.qid][F.START]
      if Guide.HasXY(tl) then
        local rt = MkStep("travel", "RETURNING_TO_TARGET_REGION", "pret" .. t.qid, { t.qid }, tl)
        rt.chain = { target = t.qid, map = t.map, idx = -1, total = chain and (#chain - 1) or 0 }
        rt.title = "|cfff2b851[복귀]|r " .. MapName(t.map) .. "(으)로 돌아가 " .. QName(t.qid) .. " 수락"
        rt.where = Guide.Travel("교통수단 정보가 없어 직접 이동하세요.")
        Add(rt)
      end
    end
    -- (0.29.0) 돌아온 기준 지역에서 받을 미리 받기 퀘스트 (평소 수락 목록은 이 모드에서 만들지 않으므로)
    if chain then
      local tl = Q[t.qid][F.START]
      for _, pg in ipairs(Guide.PrepickSteps(Guide.prepick, m, skip, tl and tl[4], tl and tl[5])) do Add(pg) end
    end
  end

  -- 2) 완료했지만 제출하지 않은 퀘스트 (이 지역)
  local turn, turnOrder = {}, {}
  for qid in pairs(inLog) do
    -- (0.50.0) 따로 받은 퀘스트(Flow.lua)는 동선에 넣지 않고 보류 목록에 둠
    if logComplete[qid] and KQG.IsExtra and KQG.IsExtra(qid) then
      planDeferred[#planDeferred + 1] = qid
    elseif logComplete[qid] then
      local r = Q[qid]
      local e = r and r[F.END]
      -- 이 서버가 알려주는 실제 제출 위치를 우선 사용 (데이터의 NPC가 다를 수 있음)
      local cm, cx, cy = ClientTurnPoint(qid, m)
      local loc, key
      if cm and cm == m then
        local nm = "퀘스트 제출 NPC"
        if e and e[3] and UiMapOf(e[3]) == m and MapDist(cx, cy, e[4], e[5]) <= 60 then nm = e[6] or nm end
        loc = { "w", qid, nil, cx, cy, nm, nil }
        key = "tw" .. qid
      elseif Guide.HasXY(e) and UiMapOf(e[3]) == m then
        loc = e
        key = "t" .. e[1] .. e[2]
      end
      if loc then
        local g = turn[key]
        if not g then
          g = MkStep("turnin", "MOVING_TO_TURN_IN_NPC", key, {}, loc)
          g.map = m
          turn[key] = g
          turnOrder[#turnOrder + 1] = g
        end
        g.quests[#g.quests + 1] = qid
      end
    end
  end
  -- 2~3) NPC 방문 경로: 완료한 퀘스트 제출과 새 퀘스트 수락을 한 번에 묶어, 가까운 곳부터 이어서 방문한다
  local stops = {}
  for _, g in ipairs(turnOrder) do
    SortedQuests(g.quests)
    stops[#stops + 1] = g
  end
  if planMode ~= "external" or not chain then
    local hubs = {}
    for _, id in ipairs(byMap[m] or {}) do
      -- 목록(Compute 3번)과 같은 조건(Avail)으로 받을 퀘스트를 고릅니다. (0.29.0) 미리 받기 퀘스트도 넣습니다
      -- (0.99.0) 자동 모드: 엔진이 보류한 퀘스트(레벨 높음·정예·연속 사망)는 수락 단계에서 뺌 (A4)
      if (Avail(id, level) or Guide.prepick[id]) and not (Guide.levelAuto and Guide.levelAuto.hold[id]) then
        local st = Q[id][F.START]
        local key = "acc" .. st[1] .. st[2]
        local g = hubs[key]
        if not g then
          g = MkStep("accept", "MOVING_TO_QUEST_GIVER", key, {}, st)
          hubs[key] = g
          stops[#stops + 1] = g
        end
        g.quests[#g.quests + 1] = id
        if Guide.prepick[id] and not g.prepick then g.prepick = Guide.prepick[id] end
      end
    end
    for _, g in pairs(hubs) do
      SortedQuests(g.quests)
      local easy = g.prepick and true or false   -- 미리 받기는 뒤로 미루지 않음
      for _, id in ipairs(g.quests) do
        if (Q[id][F.LVL] or 0) - level < Guide.HARD_ABOVE then easy = true end
      end
      g.hardOnly = not easy
    end
  end
  local partyOn = KQG.PartyRank and KQG.PartyHasOrder and KQG.PartyHasOrder()
  -- (0.39.0) 한 동선 계획(Planner.lua): 수락·목표·제출을 아래 4)에서 한 경로로 정합니다.
  --   그때는 여기 2~3) 순서 정하기를 빈 목록으로 지나가게 합니다. 파티 퀘스트 중이거나 /kqg 동선 예전이면 지금 방식.
  local lineOn = KQG.LinePlan and db.routeMode ~= "classic"   -- (0.53.0) 파티 퀘스트 중에도 한 동선 (기준 순서는 아래 PartySlotOrder)
  local lineStops
  if lineOn then lineStops, stops = stops, {} end
  -- 마을이거나 제출 NPC 근처에 있으면 완료한 퀘스트 제출을 가장 먼저 처리한다
  local resting = IsResting and IsResting() or false
  local near, far = {}, {}
  for _, g in ipairs(stops) do
    local d = (g.kind == "turnin" and px) and MapDist(px, py, g.loc[4], g.loc[5]) or nil
    if d and (d <= 400 or (resting and d <= 900)) then near[#near + 1] = g else far[#far + 1] = g end
  end
  near = NNOrder(near, function(g) return g.loc[4], g.loc[5] end, px, py)
  local fx, fy = px, py
  if #near > 0 then fx, fy = near[#near].loc[4], near[#near].loc[5] end
  far = NNOrder(far, function(g) return g.loc[4], g.loc[5] end, fx, fy, function(g)
    if g.kind == "turnin" then return -300 end
    return g.hardOnly and 600 or 0
  end)
  stops = {}
  for _, g in ipairs(near) do stops[#stops + 1] = g end
  for _, g in ipairs(far) do stops[#stops + 1] = g end
  if partyOn then
    -- 파티 퀘스트: 가장 진행도가 낮은 파티원의 순서를 그대로 따른다
    local dec = {}
    for i, g in ipairs(stops) do
      local best = 999
      for _, qid in ipairs(g.quests or {}) do
        local rk = KQG.PartyRank(qid)
        if rk and rk < best then best = rk end
      end
      dec[i] = { g = g, r = best, i = i }
    end
    table.sort(dec, function(a, b) if a.r ~= b.r then return a.r < b.r end return a.i < b.i end)
    stops = {}
    for _, e in ipairs(dec) do stops[#stops + 1] = e.g end
  end
  local lastX, lastY = px, py
  for i, g in ipairs(stops) do
    if g.kind == "accept" and (i > 1 or #plan > 0) then g.state = "MOVING_TO_NEXT_QUEST_GIVER" end
    Add(g)
    lastX, lastY = g.loc[4], g.loc[5]
  end

  -- 4) 수행 계획: 목표가 가까운 퀘스트를 한 구간으로 묶고, 거리와 난이도로 순서를 정한다
  local items = {}
  for qid in pairs(inLog) do
    if not logComplete[qid] and (OBJ[qid] or KQG.NoDataSpots) then
      local r = Q[qid]
      local pts = {}
      local dn = (OBJ[qid] and KQG.ObjDoneRows) and KQG.ObjDoneRows(qid, OBJ[qid]) or {}   -- (0.55.0) 끝낸 목표의 위치는 뺌
      for oi, o in ipairs(OBJ[qid] or {}) do
        if not dn[oi] and UiMapOf(o[3]) == m and Guide.XY(o[4], o[5]) then pts[#pts + 1] = { x = o[4], y = o[5], name = (o[1] == "e") and "탐험 지점" or o[2], area = o[3] } end
      end
      -- (0.56.0) 목표 자료로 위치를 못 정함(호위·자료 없음·남은 목표 자료 없음): 게임 지도 표시, 호위면 목적지/시작 NPC (Active.lua)
      if #pts == 0 and r and KQG.NoDataSpots then
        local okN, alt = pcall(KQG.NoDataSpots, qid, m)
        if okN and type(alt) == "table" then pts = alt end
      end
      if #pts > 0 then
        local ql = r[F.LVL] or 0
        local hard = (ql - level >= Guide.HARD_ABOVE) or logElite[qid]
        if KQG.PartyActive and KQG.PartyActive() then hard = false end
        if (hard and not (db.planForce and db.planForce[qid])) or (KQG.IsExtra and KQG.IsExtra(qid)) then
          planDeferred[#planDeferred + 1] = qid
        else
          items[#items + 1] = { qid = qid, pts = pts, fit = Fit(ql, level) }
        end
      end
    end
  end
  -- (0.39.0) 한 동선 계획: 수락 NPC, 받은·받을 퀘스트의 목표, 제출을 한 경로로. 계획을 넣었으면 아래 예전 수행 계획은 빈 목록으로 지나감
  if lineOn then
    table.sort(items, function(a, b) return a.qid < b.qid end)   -- pairs 순서에 흔들리지 않게
    local hubList, turnList = {}, {}
    for _, g in ipairs(lineStops) do
      if g.kind == "accept" then hubList[#hubList + 1] = g else turnList[#turnList + 1] = g end
    end
    table.sort(turnList, function(a, b) return tostring(a.key) < tostring(b.key) end)
    local partyAct = KQG.PartyActive and KQG.PartyActive()
    local okL, out = pcall(KQG.LinePlan, {
      m = m, px = px, py = py, hubs = hubList, turns = turnList, items = items,
      Q = Q, OBJ = OBJ, F_END = F.END, inLog = inLog, logComplete = logComplete,
      hard = function(q) return not partyAct and ((Q[q] and Q[q][F.LVL]) or 0) - level >= Guide.HARD_ABOVE end,
      dist = MapDist, mapOf = UiMapOf, xy = Guide.XY, mk = MkStep, sortQ = SortedQuests,
    })
    if okL and type(out) == "table" then
      if partyOn and KQG.PartySlotOrder then out = KQG.PartySlotOrder(out) end
      for i, g in ipairs(out) do
        if g.kind == "accept" and (i > 1 or #plan > 0) then g.state = "MOVING_TO_NEXT_QUEST_GIVER" end
        Add(g)
      end
      items = {}
    else
      -- 오류가 나면 지금 방식으로: 수락·제출은 가까운 순서, 수행은 아래 예전 계획
      if ReportBug then ReportBug("동선", tostring(out), "") end
      for _, g in ipairs(NNOrder(lineStops, function(g) return g.loc[4], g.loc[5] end, px, py)) do Add(g) end
    end
  end
  -- 가까운 목표끼리 같은 구간으로 묶기 (연결 요소)
  local CL = 150
  local used, clusters = {}, {}
  for i = 1, #items do
    if not used[i] then
      local comp, queue = {}, { i }
      used[i] = true
      while #queue > 0 do
        local a = table.remove(queue)
        comp[#comp + 1] = items[a]
        for j = 1, #items do
          if not used[j] then
            local near = false
            for _, p in ipairs(items[a].pts) do
              for _, q2 in ipairs(items[j].pts) do
                if MapDist(p.x, p.y, q2.x, q2.y) <= CL then near = true break end
              end
              if near then break end
            end
            if near then used[j] = true queue[#queue + 1] = j end
          end
        end
      end
      clusters[#clusters + 1] = comp
    end
  end
  local cl = {}
  for ci, comp in ipairs(clusters) do
    local sx, sy, n, fit = 0, 0, 0, 0
    for _, it in ipairs(comp) do
      local p = it.pts[1]
      sx, sy, n, fit = sx + p.x, sy + p.y, n + 1, fit + it.fit
    end
    local cx, cy = sx / n, sy / n
    local rep, rd = nil, 1e18
    for _, it in ipairs(comp) do
      for _, p in ipairs(it.pts) do
        local dd = MapDist(cx, cy, p.x, p.y)
        if dd < rd then rep, rd = p, dd end
      end
    end
    local ids = {}
    for _, it in ipairs(comp) do ids[#ids + 1] = it.qid end
    SortedQuests(ids)
    local g = MkStep("doing", "MOVING_TO_OBJECTIVE", "exec" .. ids[1], ids, { "q", ids[1], rep.area, rep.x, rep.y, rep.name, nil })
    g.avgFit = fit / n
    cl[#cl + 1] = g
  end
  -- 각 구간의 제출 NPC (같은 NPC끼리 묶음)
  for ci, g in ipairs(cl) do
    local tg, tOrder = {}, {}
    for _, qid in ipairs(g.quests) do
      local e = Q[qid][F.END]
      if Guide.HasXY(e) and UiMapOf(e[3]) == m then
        local key = "t" .. e[1] .. e[2] .. "@" .. ci
        local x = tg[key]
        if not x then
          x = MkStep("turnin", "MOVING_TO_TURN_IN_NPC", key, {}, e)
          tg[key] = x
          tOrder[#tOrder + 1] = x
        end
        x.quests[#x.quests + 1] = qid
      end
    end
    g.turns = tOrder
  end
  -- 수행 구간과 제출을 한 경로로 정한다: 구간을 끝내야 그 제출이 후보가 되고,
  -- 이미 멀리 나와 있으면 제출하러 되돌아가지 않고 가까운 다음 구간부터 처리한다.
  local pendDo, pendTurn = {}, {}
  for _, g in ipairs(cl) do pendDo[#pendDo + 1] = g end
  local cx, cy = lastX, lastY
  local function Cost(g, bonus)
    local d = 0
    if cx and cy and g.loc[4] and g.loc[5] then d = MapDist(cx, cy, g.loc[4], g.loc[5]) end
    if partyOn then
      local best = 999
      for _, qid in ipairs(g.quests or {}) do
        local rk = KQG.PartyRank(qid)
        if rk and rk < best then best = rk end
      end
      return best * 1000 + d + bonus
    end
    return d + bonus
  end
  while #pendDo > 0 or #pendTurn > 0 do
    local pick, kind, bc = nil, nil, 1e18
    for i, g in ipairs(pendDo) do
      local c = Cost(g, (1 - g.avgFit) * 400)
      if c < bc then pick, kind, bc = i, "do", c end
    end
    for i, g in ipairs(pendTurn) do
      local c = Cost(g, -150)
      if c < bc then pick, kind, bc = i, "turn", c end
    end
    local g
    if kind == "do" then
      g = table.remove(pendDo, pick)
      for _, x in ipairs(g.turns or {}) do pendTurn[#pendTurn + 1] = x end
    else
      g = table.remove(pendTurn, pick)
    end
    Add(g)
    cx, cy = g.loc[4], g.loc[5]
  end

  -- 5) 할 일이 없으면 다음 지역 (남은 조건을 확인한 뒤)
  --   (0.99.0) 자동 모드(Guide.levelAuto): 목적지 = 엔진 1순위(A1), [여기 머물기]면 이동 단계 없음(A7),
  --   이 지역에 할 만한 퀘스트가 없으면 남은 단계 앞에 이동 단계(A3), 다음 레벨이 조금 남았으면 [근처 사냥](A5)
  local LA = Guide.levelAuto
  if (#plan == 0 or (LA and LA.early and LA.target)) and planMode ~= "external" then
    local pending = 0
    for qid in pairs(inLog) do pending = pending + 1 end
    local target
    if LA then
      target = not LA.noMove and not LA.grind and LA.target ~= m and LA.target or nil
    else
      for _, z in ipairs(zoneRank) do
        if z.map ~= m and z.score >= 6 then target = z.map break end
      end
    end
    if LA and LA.grind and #plan == 0 then
      -- 다음 레벨에 이 지역에서 열리는 퀘스트 하나를 목표로: 근처에서 사냥하고 레벨이 오르면 그 퀘스트를 받음
      local gq
      for _, id in ipairs(byMap[m] or {}) do
        if not Avail(id, level) and Avail(id, level + 1) and Guide.HasXY(Q[id][F.START]) then gq = id break end
      end
      if gq then
        local gr = LA.grind
        local g = MkStep("travel", "GRINDING_NEARBY", "grind" .. m, { gq }, Q[gq][F.START])
        g.title = string.format("|cfff2b851[근처 사냥]|r 약 %d마리 · 몹 %d~%d레벨", gr.kills, gr.mob[1], gr.mob[2])
        g.where = string.format("다음 레벨까지 약 %d분(추정). 레벨이 오르면 이 지역 퀘스트 %d개가 열립니다. 화살표는 그때 받을 퀘스트 NPC입니다.",
          math.max(1, math.floor(gr.minutes + 0.5)), gr.opens)
        g.src = "engine"
        Add(g)
      end
    end
    if target then
      local bestq, bf2
      for _, id in ipairs(byMap[target] or {}) do
        if Avail(id, level) then
          local f = Fit(Q[id][F.LVL], level)
          if not bf2 or f > bf2 then bestq, bf2 = id, f end
        end
      end
      if bestq then
        local g = MkStep("travel", "MOVING_TO_NEXT_REGION", "region" .. target, { bestq }, Q[bestq][F.START])
        g.title = "|cfff2b851[다음 지역]|r " .. MapName(target) .. "(으)로 이동"
        g.where = ((LA and LA.why) and ("레벨링 자동: " .. LA.why .. ".") or "이 지역의 퀘스트를 모두 마쳤습니다.")
          .. (pending > 0 and (" (진행 중 퀘스트 " .. pending .. "개는 다른 지역에서 제출/수행)") or "")
          .. " " .. Guide.Travel("교통수단 정보가 없어 직접 이동하세요.")
        g.src = LA and "engine" or nil
        local n0 = #plan
        Add(g)
        if n0 > 0 and #plan > n0 then table.insert(plan, 1, table.remove(plan)) end   -- (0.99.0) A3: 남은 단계 앞으로
      end
    end
  end

  -- 완료 기록: 이전 계획에 있던 단계 중 실제로 끝난 것
  local keys = {}
  for _, g in ipairs(plan) do keys[g.key] = true end
  for _, g in ipairs(prevSteps) do
    if not keys[g.key] and StepDone(g) and not db.planSkip[SkipKey(g)] then
      table.insert(planHist, g)
      while #planHist > 3 do table.remove(planHist, 1) end
    end
  end
  prevSteps = plan

  if #plan > 0 then
    for _, g in ipairs(plan) do
      if g.map then
        local d, b = Measure(g.map, g.loc[4], g.loc[5])
        g.dist, g.bearing = d, b
      end
    end
    steps = plan
  end
end

local function StateOf(g)
  local st = g.state or "MOVING_TO_QUEST_GIVER"
  local d = g.dist
  if st == "MOVING_TO_QUEST_GIVER" or st == "MOVING_TO_NEXT_QUEST_GIVER" then
    if d and d <= 30 then st = "ACCEPTING_QUEST" end
  elseif st == "MOVING_TO_OBJECTIVE" then
    if d and d <= 60 then st = "COMPLETING_OBJECTIVE" end
  elseif st == "MOVING_TO_TURN_IN_NPC" then
    if d and d <= 30 then st = "TURNING_IN_QUEST" end
  end
  return st
end

-- (0.95.1) 추천 지역 자동 전환 조건: 지나가는 길(비행·경유 도시)에 기준이 바뀌어 가던 목적지를 버리던 문제
--   (진행 기록 2026-12-13 13:42: 가시덤불로 가던 중 스톰윈드 경유 → 스톰윈드 퀘스트로 바뀜).
--   바로 바꿈: 지난 안내 목적지(맨 앞 단계·특별 안내)가 이 지역일 때.
--   그 밖에는 비행 중이 아니고 이 지역에 AUTO_STAY초 넘게 계속 머물렀을 때만. 기다리는 동안 한 번 다시 계산을 예약합니다.
Guide.AUTO_STAY = 60
Guide.autoAt = nil      -- { map = 지도, t = 처음 본 시각 }
function Guide.AutoReady(m)
  local g1 = forced or steps[1]
  if g1 and g1.map == m then Guide.autoAt = nil return true end
  local now = GetTime and GetTime() or 0
  local onTaxi = false
  if type(UnitOnTaxi) == "function" then
    local ok, v = pcall(UnitOnTaxi, "player")
    onTaxi = ok and v == true
  end
  if onTaxi then Guide.autoAt = nil return false end
  local a = Guide.autoAt
  if not a or a.map ~= m then
    Guide.autoAt = { map = m, t = now }
    if C_Timer and C_Timer.After then
      C_Timer.After(Guide.AUTO_STAY + 1, function() dirty = true end)
    end
    return false
  end
  if now - a.t >= Guide.AUTO_STAY then Guide.autoAt = nil return true end
  return false
end

local function Compute()
  lastCompute = GetTime and GetTime() or 0
  Guide.lastSrc, Guide.src = Guide.src, nil   -- (0.95.1) 진행 기록 g 줄 src: 이번 계산을 부른 마지막 이벤트
  local t0 = debugprofilestop and debugprofilestop()   -- (0.39.0) /kqg debug 계산 시간
  dirty = false
  doneCache = {}
  chainCache = {}
  ReadLog()
  if KQG.ObjBegin then KQG.ObjBegin() end   -- (0.55.0) 목표별 상태: 이번 계산 동안의 캐시 (ObjState.lua)
  local level = UnitLevel("player") or 1
  local m, ppx, ppy = PlayerPos()
  Guide.chainPos = { map = m, x = ppx, y = ppy }   -- (0.29.0) 선행 후보 중 가까운 것 고르기(Guide.ChainCost)
  if not m and steps and #steps > 0 then
    -- 지역을 넘어가는 로딩 중에는 위치를 읽을 수 없으므로 기존 안내를 그대로 유지한다
    dirty = true
    return
  end
  curMap = m
  -- 기준 지역: 처음 한 번 현재 지역으로 잡고, 이후에는 갱신 버튼/파티 모드 시작 때만 바꾼다
  -- (0.58.0) 대륙 지도는 기준으로 잡지 않음. 대륙이 기준인데 지역 지도에 들어오면 그 지역으로 (파티 퀘스트 중에는 파티 기능이 정함)
  if not anchorMap and m and not Guide.IsContinent(m) then anchorMap = m; Guide.anchorWhy = "first" end
  if anchorMap and m and m ~= anchorMap and Guide.IsContinent(anchorMap) and not Guide.IsContinent(m)
    and not (KQG.PartyActive and KQG.PartyActive()) then
    anchorMap = m
    Guide.anchorWhy = "continent"   -- (0.63.0) 진행 기록 m 줄의 why
    db.planTarget = nil
    prevSteps = {}
  end
  -- (0.28.0) 이동을 추천한 지역에 도착하면 그 지역을 새 기준으로 삼는다 (파티 퀘스트 중에는 파티 기능이 정함)
  if anchorMap and m and m ~= anchorMap and Guide.autoTargets[m] and db.autoAnchor ~= false
    and not (KQG.PartyActive and KQG.PartyActive()) and Guide.AutoReady(m) then
    anchorMap = m
    Guide.anchorWhy = "auto"
    Guide.autoTargets = {}
    db.planTarget = nil
    prevSteps = {}
    -- 화살표·SPF 안내는 단계 key가 바뀌므로 다음 UpdateArrow에서 새로 걸린다 (지역 이동 때 spfNext도 이미 0)
    Print("|cff7db8ff[기준 지역]|r 추천 지역 " .. MapName(m) .. "에 도착해서 이 지역을 새 기준으로 안내합니다. (끄기: /kqg 자동기준)")
  end
  if anchorMap then m = anchorMap end
  steps, progress, suggestions, locked, noloc = {}, {}, {}, {}, {}

  -- 1) 지역 평가: 현재 지역이 최우선. 다른 지역은 "이동 추천" 안내에만 쓴다.
  local logHere = {}
  for qid in pairs(inLog) do
    local r = Q[qid]
    if r then
      local maps = {}
      local e = r[F.END]
      if e and e[3] and UiMapOf(e[3]) then maps[UiMapOf(e[3])] = true end
      if OBJ[qid] then
        for _, o in ipairs(OBJ[qid]) do
          local om = UiMapOf(o[3])
          if om then maps[om] = true end
        end
      end
      for mp in pairs(maps) do logHere[mp] = (logHere[mp] or 0) + 1 end
    end
  end
  local function ZoneWork(mp)
    local sc, good, chains = 0, 0, 0
    for _, id in ipairs(byMap[mp] or {}) do
      local f = Fit(Q[id][F.LVL], level)
      if f >= 0.5 and Avail(id, level) then
        sc = sc + f
        good = good + 1
        if #NextChain(id) > 0 then
          chains = chains + 1
          sc = sc + ChainBonus(id, level) * 0.5
        end
      end
    end
    return sc, good, chains
  end
  zoneRank = {}
  local seenMap = {}
  for mp in pairs(byMap) do seenMap[mp] = true end
  for mp in pairs(logHere) do seenMap[mp] = true end
  for mp in pairs(seenMap) do
    local work, good, chains = ZoneWork(mp)
    local score = work + (logHere[mp] or 0)
    if score > 0 then zoneRank[#zoneRank + 1] = { map = mp, score = score, good = good, chains = chains } end
  end
  table.sort(zoneRank, function(a, b) return a.score > b.score end)
  zoneEval = { score = 0, good = 0, text = "알 수 없음", level = "none" }
  levelZone = nil
  if m then
    local work, good, chains = ZoneWork(m)
    local score = work + (logHere[m] or 0)
    -- 이 지역 퀘스트들의 평균 레벨 (너무 낮거나 높은지 판단)
    local sum, n = 0, 0
    for _, id in ipairs(byMap[m] or {}) do
      local r = Q[id]
      if (r[F.LVL] or 0) > 0 and Bit(r[F.RACES], playerRaceBit) and Bit(r[F.CLASSES], playerClassBit) then
        sum = sum + r[F.LVL]
        n = n + 1
      end
    end
    local avg = n > 0 and sum / n or level
    zoneEval = { score = score, good = good, chains = chains, logN = logHere[m] or 0, avg = avg }
    if n == 0 and (logHere[m] or 0) == 0 then
      -- 이 지역 퀘스트 정보가 데이터에 없으면 "퀘스트가 없다"고 단정하지 않고 데이터 부족으로 표시
      zoneEval.level, zoneEval.text = "nodata", "데이터 부족 (이 지역 퀘스트 정보 없음)"
    elseif score >= 6 or good >= 4 then
      zoneEval.level, zoneEval.text = "ok", "적정 레벨 / 퀘스트 충분"
    elseif score >= 3 then
      zoneEval.level, zoneEval.text = "mid", "진행 가능한 퀘스트 있음"
    else
      zoneEval.level = "low"
      if avg < level - 6 then zoneEval.text = "경험치 효율 낮음 (퀘스트 레벨이 낮음)"
      elseif avg > level + 4 then zoneEval.text = "퀘스트 레벨이 높음"
      else zoneEval.text = "수행할 퀘스트 부족" end
      -- 이동 추천: 현재 지역이 부족할 때만, 확실히 나은 지역이 있을 때만
      for _, z in ipairs(zoneRank) do
        if z.map ~= m and z.score >= math.max(8, score * 2) and z.good >= 3 then
          levelZone = z.map
          break
        end
      end
    end
  end
  -- (0.97.0) 레벨링 엔진(LevelEngine.lua): 지역 판단을 계산만 합니다(추천만 모드, 안내 순서는 그대로). 오류가 나도 안내는 계속
  if KQG.LevelHook and m then pcall(KQG.LevelHook, m, level, curMap) end
  -- (0.99.0) 자동 모드(L4): 엔진 결과를 이번 계산의 이동 추천·[다음 지역]·보류에 씀. 추천만·꺼짐·판단 없음이면 nil = 예전 계산
  Guide.levelAuto = (KQG.LevelAuto and m) and KQG.LevelAuto() or nil
  if Guide.levelAuto then levelZone = Guide.levelAuto.moveTo end

  -- 2) 진행 중 / 제출
  for qid in pairs(inLog) do
    local r = Q[qid]
    if r then
      local e = r[F.END]
      if logComplete[qid] and Guide.HasXY(e) then
        local em = UiMapOf(e[3])
        if em and (not m or em == m) then
          local key = "t" .. e[1] .. e[2]
          local g
          for _, s in ipairs(steps) do if s.key == key then g = s break end end
          if not g then
            g = { kind = "turnin", key = key, loc = e, map = em, quests = {} }
            table.insert(steps, g)
          end
          table.insert(g.quests, qid)
        end
      elseif not logComplete[qid] then
        table.insert(progress, qid)
        local best
        for _, s in ipairs(ObjectiveSteps(qid, level)) do
          if s.map == m then
            local d = Measure(s.map, s.loc[4], s.loc[5])
            if not best or (d and (not best.d or d < best.d)) then
              s.d = d
              best = s
            end
          end
        end
        if not best then
          local endMap = r[F.END] and r[F.END][3] and UiMapOf(r[F.END][3])
          if not OBJ[qid] or not endMap or endMap == m then table.insert(noloc, qid) end
        end
        if best then
          best.key = "d" .. qid
          best.quests = { qid }
          table.insert(steps, best)
        end
      end
    end
  end

  -- (0.34.4) 3)·4)는 계획(BuildPlan)이 비었을 때만 쓰는 예전 점수 목록입니다. 계획이 있으면 버려지므로
  -- 미리 만들지 않고, BuildPlan 뒤에 계획이 비었을 때만 만듭니다(결과는 예전과 같음).
  local function ScoreList()
    -- 3) 받을 수 있는 퀘스트: 레벨링 지역 + 현재 지역
    local pool = {}
    if m then table.insert(pool, m) end
    local hubs = {}
    for _, mp in ipairs(pool) do
      for _, id in ipairs(byMap[mp] or {}) do
        if Avail(id, level) then
          local r = Q[id]
          local s = r[F.START]
          local key = "a" .. s[1] .. s[2]
          local g = hubs[key]
          if not g then
            g = { kind = "accept", key = key, loc = s, map = mp, quests = {} }
            hubs[key] = g
            table.insert(steps, g)
          end
          table.insert(g.quests, id)
        end
      end
    end

    -- 4) 점수 계산
    for _, g in ipairs(steps) do
      local d, b = Measure(g.map, g.loc[4], g.loc[5])
      g.dist, g.bearing = d, b
      local bestFit, bestChain, bestTier = 0, 0, 4
      for _, id in ipairs(g.quests) do
        local r = Q[id]
        local f = Fit(r[F.LVL], level)
        if f > bestFit then bestFit = f end
        local cb = ChainBonus(id, level)
        if cb > bestChain then bestChain = cb end
        -- 추천 우선순위: 2=새로 받을 적정 레벨 퀘스트, 3=이어지는 체인(선행을 마친 후속), 4=그 밖의 연계 퀘스트
        local hasPre = (r[F.PREG] and #r[F.PREG] > 0) or (r[F.PRES] and #r[F.PRES] > 0)
        local tier = 4
        if f >= 0.5 then tier = hasPre and 3 or 2 end
        if tier < bestTier then bestTier = tier end
      end
      -- (0.35.2) 연계 점수는 chainBonus에 둡니다. g.chain은 연계 안내 표({ target, map, idx, total }) 자리라 숫자를 넣으면 창 표시가 멈춥니다.
      g.fit, g.chainBonus, g.tier = bestFit, bestChain, bestTier
      local near = (d and d <= 120 and bestFit >= 0.5) and true or false
      if g.kind == "turnin" then
        g.score = 400                                  -- 1순위: 이미 받은 퀘스트 완료
      elseif g.kind == "doing" then
        g.score = 300 + 50 * bestFit                   -- 1순위: 이미 받은 퀘스트 진행
      else
        local base = (bestTier == 2) and 200 or (bestTier == 3) and 150 or 80
        g.score = base + 20 * bestFit + 10 * bestChain + (near and 30 or 0)
      end
      if d then g.score = g.score - math.min(d, 3000) / 100 end
      table.sort(g.quests, function(a, b2)
        local la, lb = Q[a][F.LVL] or 0, Q[b2][F.LVL] or 0
        if la ~= lb then return la < lb end
        return a < b2
      end)
    end
    table.sort(steps, function(a, b)
      if a.score ~= b.score then return a.score > b.score end
      return a.key < b.key
    end)
  end

  -- 5) 잠긴 퀘스트: 선행이 필요한 퀘스트의 시작점 안내 (다른 지역 포함)
  local seenStart = {}
  local cand = {}
  for _, id in ipairs(m and byMap[m] or {}) do
    local r = Q[id]
    if Basic(id, level) and Fit(r[F.LVL], level) >= 0.5 and #PrereqUnmet(r) > 0 then
      cand[#cand + 1] = id
    end
  end
  table.sort(cand, function(a, b2) return Fit(Q[a][F.LVL], level) > Fit(Q[b2][F.LVL], level) end)
  for _, id in ipairs(cand) do
    if #locked >= 3 then break end
    local ch = Backchain(id, level, 0)
    if ch and #ch > 1 then
      local first = ch[1]
      if not seenStart[first] then
        seenStart[first] = true
        local fr = Q[first]
        local where = fr[F.START] and fr[F.START][3] and UiMapOf(fr[F.START][3])
        table.insert(locked, { quest = id, chain = ch, first = first, map = where })
      end
    end
  end

  -- 6) 다른 지역 추천(보조): 이동 추천이 나왔을 때만 후보를 보여 준다. 현재 지역 목록은 그대로 둔다.
  if levelZone and Guide.levelAuto then
    -- (0.99.0) 자동: 엔진 후보 지역(1~3순위) (A6)
    for _, z in ipairs(Guide.levelAuto.zones) do
      if z.m ~= m then table.insert(suggestions, { map = z.m, n = z.n }) end
    end
  elseif levelZone then
    for _, z in ipairs(zoneRank) do
      if z.map ~= m and z.score >= math.max(8, (zoneEval.score or 0) * 2) and z.good >= 3 then
        table.insert(suggestions, { map = z.map, n = math.floor(z.score) })
        if #suggestions >= 3 then break end
      end
    end
  end

  -- (0.29.0) 떠나기 전에 받아 가기: 다음에 갈 지역 = 지역 순위에서 점수 6 이상인 다른 지역 3곳
  --   ([다음 지역] 단계는 이 중 첫 번째를 고름), 이동 추천 지역, 후보 목록
  do
    local zones = {}
    if Guide.levelAuto then
      -- (0.99.0) 자동: [다음 지역]으로 갈 엔진 지역과 후보 지역에서 미리 받기 (A6)
      if Guide.levelAuto.target then zones[#zones + 1] = Guide.levelAuto.target end
      for _, z in ipairs(Guide.levelAuto.zones) do if z.m ~= m then zones[#zones + 1] = z.m end end
    else
      for _, z in ipairs(zoneRank) do
        if z.map ~= m and z.score >= 6 then
          zones[#zones + 1] = z.map
          if #zones >= 3 then break end
        end
      end
    end
    if levelZone then zones[#zones + 1] = levelZone end
    for _, s in ipairs(suggestions) do zones[#zones + 1] = s.map end
    Guide.prepickZones = zones   -- (0.29.0) 선행을 하러 간 지역의 미리 받기에도 씀(BuildPlan)
    Guide.prepick = Guide.FindPrepick(level, m, zones)
  end
  local early = steps
  BuildPlan(level, m)
  if steps == early then ScoreList() Guide.rule = "score" else Guide.rule = "plan" end
  -- 이번에 이동을 추천한 지역 (파티원 단계로 바꾸기 전, 내 계산 기준)
  Guide.autoTargets = Guide.CollectAutoTargets(steps, planMode, levelZone, suggestions)
  if KQG.PartyFollowSteps then
    local okF, fs = pcall(KQG.PartyFollowSteps)
    if okF and fs and #fs > 0 then
      for _, g in ipairs(fs) do
        if g.map then
          local d, b = Measure(g.map, g.loc[4], g.loc[5])
          g.dist, g.bearing = d, b
        end
      end
      -- (0.33.0) 공동 계획: 기준 파티원의 순서를 따르되, 기준에게 없는 내 단계도 남김 (Party.lua PartyMerge)
      local k0 = steps[1] and steps[1].key
      steps = KQG.PartyMerge and KQG.PartyMerge(steps, fs) or fs
      planDeferred = {}
      if (steps[1] and steps[1].key) ~= k0 then Guide.rule = "party" end
    end
  end
  -- (0.34.5) 이미 받았거나 끝낸 퀘스트는 수락 단계에서 뺍니다. 공유로 받았거나(수락 창을 거치지 않음),
  -- 파티 기준 파티원의 단계가 늦게 왔을 때 받은 퀘스트를 계속 "수락"으로 안내하던 문제.
  do
    local k0 = steps[1] and steps[1].key
    local kept = {}
    for _, g in ipairs(steps) do
      if g.kind == "accept" and type(g.quests) == "table" then
        local left = {}
        for _, id in ipairs(g.quests) do
          if not inLog[id] and not DoneC(id) and not Guide.SiblingHeld(id) then left[#left + 1] = id end
        end
        if #left > 0 then
          if #left < #g.quests then g.quests = left end
          kept[#kept + 1] = g
        end
      else
        kept[#kept + 1] = g
      end
    end
    steps = kept
    -- (0.54.0) 퀘스트 목록이 가득 찼으면 수락 단계를 뒤로 (Flow.lua FL.FullOrder)
    if KQG.FullOrder then
      local okO, fo = pcall(KQG.FullOrder, steps)
      if okO and type(fo) == "table" then steps = fo end
    end
    if (steps[1] and steps[1].key) ~= k0 then Guide.rule = "filter" end
    Guide.filterMoved = (steps[1] and steps[1].key) ~= k0   -- (0.96.0) 수락 정리·목록 가득이 맨 앞을 바꿈 (Commit 해제)
  end
  if KQG.PartyNeed then
    for _, g in ipairs(steps) do
      local okN, nd = pcall(KQG.PartyNeed, g)
      g.need = okN and nd or nil
    end
  end

  if pinned then
    for i, g in ipairs(steps) do
      if g.key == pinned then
        table.remove(steps, i)
        table.insert(steps, 1, g)
        if i > 1 then Guide.rule = "pin" end
        break
      end
    end
  end
  -- (0.56.0) 진행 고정: 지금 안내 중인 퀘스트의 단계를 맨 앞에 (경로 계산·파티원 순서로 바뀌지 않게, Active.lua)
  if KQG.ActiveApply then
    local k0 = steps[1] and steps[1].key
    local okA, sA, unpin = pcall(KQG.ActiveApply, steps, pinned)
    if okA and type(sA) == "table" then
      steps = sA
      if (steps[1] and steps[1].key) ~= k0 then
        Guide.rule = (KQG.Active and KQG.Active.nearFirst) and "anear" or "act"
      end
      if unpin then pinned = nil end
    elseif not okA and ReportBug then
      ReportBug("고정", tostring(sA), "")
    end
  end
  -- (0.96.0) 목적지 약속(Commit.lua): 수락·제출하러 가는 곳은 해제 조건이 생길 때까지 맨 앞
  if KQG.CommitApply then
    local k0 = steps[1] and steps[1].key
    local A = KQG.Active
    local w = A and A.why
    local ps = KQG.Planner and KQG.Planner.stats
    local okC, sC = pcall(KQG.CommitApply, steps, {
      pinned = pinned, forced = forced, rule = Guide.rule, how = ps and ps.how, map = m, filter = Guide.filterMoved,
      nearFirst = A and A.nearFirst,
      dist = function(g)   -- 기준 지도에서 본 거리(야드). 하위 지도(동굴 등)에서도 재도록. 모르면 g.dist
        local pp = Guide.planPos
        if pp and g.map == pp[1] and type(g.loc) == "table" and type(g.loc[4]) == "number" and type(g.loc[5]) == "number" then
          return MapDist(pp[2], pp[3], g.loc[4], g.loc[5])
        end
        return g.dist
      end,
      activePick = A and A.applied == true and (w == "pick" or w == "escort") and not pinned,
    })
    if okC and type(sC) == "table" then
      steps = sC
      if (steps[1] and steps[1].key) ~= k0 then Guide.rule = "commit" end
    elseif not okC and ReportBug then
      ReportBug("약속", tostring(sC), "")
    end
  end
  if t0 then Guide.computeMs = debugprofilestop() - t0 end
end

-- 문구 --------------------------------------------------------------------------

QName = function(id)
  local r = Q[id]
  if not r then
    if C_QuestLog and C_QuestLog.GetTitleForQuestID then
      local ok, t = pcall(C_QuestLog.GetTitleForQuestID, id)
      if ok and type(t) == "string" and t ~= "" then return t end
    end
    return "퀘스트 " .. id
  end
  local lv = r[F.LVL]
  if lv and lv > 0 then return r[F.NAME] .. " (Lv" .. lv .. ")" end
  return r[F.NAME]
end

local function Coord(loc)
  return string.format("%.0f, %.0f", loc[4] or 0, loc[5] or 0)
end

local function StepTitle(g)
  -- (0.33.0) 파티 모드: 이 단계가 필요한 파티원 이름 (KQG.PartyNeed가 g.need에 넣음)
  local need = (g.need and g.need ~= "") and (" |cff7db8ff필요: " .. g.need .. "|r") or ""
  if g.title then return g.title .. need end
  local first = Q[g.quests[1]] or { [F.NAME] = QName(g.quests[1]) }
  local more = #g.quests - 1
  local tag
  if g.kind == "turnin" then tag = "|cff8cd98c[제출]|r "
  elseif g.kind == "doing" then tag = "|cff7db8ff[수행]|r "
  else tag = "|cfff2b851[수락]|r " end
  if g.chain then tag = tag .. "|cff7db8ff[연계]|r " end
  if g.prepick then tag = tag .. "|cffb8b3a8[미리 받기]|r " end
  if g.planned then tag = tag .. "|cffc2b59e(수락 후)|r " end   -- (0.39.0) 아직 안 받은 퀘스트의 목표·제출
  local t = tag .. first[F.NAME]
  if more > 0 then t = t .. " 외 " .. more .. "개" end
  for _, id in ipairs(g.quests) do
    if logElite[id] then t = t .. " |cfff2b851[정예]|r" break end
  end
  return t .. need
end

-- SPF가 계산한 예상 이동 시간 (첫 단계만, 3초 캐시)
local etaKey, etaVal, etaAt = nil, nil, 0
local function SPFEta(g)
  local sp = rawget(_G, "ShortestPathForever")
  local api = type(sp) == "table" and sp.API or nil
  if not (api and api.Estimate and g and g.map and g.loc) then return nil end
  local key = tostring(g.map) .. ":" .. tostring(g.loc[4]) .. ":" .. tostring(g.loc[5])
  if key == etaKey and GetTime() - etaAt < 3 then return etaVal end
  etaKey, etaAt, etaVal = key, GetTime(), nil
  pcall(function()
    local m, px, py = PlayerPos()
    if not (m and px) then return end
    local sec = api.Estimate(m, px / 100, py / 100, g.map, g.loc[4] / 100, g.loc[5] / 100)
    if type(sec) == "number" then etaVal = sec end
  end)
  return etaVal
end

local function EtaText(sec)
  if not sec then return "" end
  if sec >= 90 then return string.format("  약 %d분", math.floor(sec / 60 + 0.5)) end
  return string.format("  약 %d초", math.floor(sec + 0.5))
end

local function StepWhere(g)
  if g.where then return g.where end
  local nm = g.loc[6]
  if not nm or nm == "" then nm = "목표 지역" end
  local t = nm .. " (" .. Coord(g.loc) .. ")"
  if g.map and g.map ~= curMap then
    t = t .. "  |cffff9966" .. MapName(g.map) .. " 이동 필요|r"
  elseif g.dist then
    t = t .. "  " .. math.floor(g.dist) .. "야드"
  end
  if g == steps[1] then t = t .. EtaText(SPFEta(g)) end
  return t
end

-- 완료 후 이어지는 다음 퀘스트(체인) 한 줄
local function NextLine(g)
  if not g or not g.quests[1] then return nil end
  local r = Q[g.quests[1]]
  if not r then return nil end
  local nx = r[F.NEXT]
  if not nx or not Q[nx] then return nil end
  local nr = Q[nx]
  local s = nr[F.START]
  local where = ""
  if s and s[6] then where = " - " .. s[6] end
  local mp = s and s[3] and UiMapOf(s[3])
  if mp and mp ~= curMap then where = where .. " (" .. MapName(mp) .. ")" end
  return "다음 퀘스트: " .. QName(nx) .. where
end

-- 화살표 --------------------------------------------------------------------------

local lastWpKey
local arrivedKey
local zoneChangeAt = 0   -- 지역 이동(로딩) 직후 안내가 끊기지 않게 다시 거는 시간 창
local function SetWaypoint(g)
  if not (db.waypoint ~= false and g and C_Map and C_Map.SetUserWaypoint and UiMapPoint) then return end
  pcall(function()
    local pt = UiMapPoint.CreateFromCoordinates(g.map, g.loc[4] / 100, g.loc[5] / 100)
    C_Map.SetUserWaypoint(pt)
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
      C_SuperTrack.SetSuperTrackedUserWaypoint(true)
    end
  end)
end

-- (0.65.0) 특별 안내(SetForced)가 꽂은 게임 지도 핀(추적 핀)을 특별 안내가 끝나면 지웁니다.
--   예전에는 핀이 남아서, SPF가 추적 핀을 따라 이전 목적지로 계속 안내했습니다(여정을 지워도 다시 생김).
--   그 사이 사용자나 다른 애드온이 핀을 다른 곳에 꽂았으면(위치가 다르면) 건드리지 않습니다.
function Guide.ClearForcedWp()
  local w = Guide.forcedWp
  Guide.forcedWp = nil
  lastWpKey = nil
  if not (w and C_Map and C_Map.ClearUserWaypoint and C_Map.GetUserWaypoint) then return end
  do
    local ok, same = pcall(function()
      local pt = C_Map.GetUserWaypoint()
      if not pt then return nil end
      local px, py
      if pt.position and pt.position.GetXY then px, py = pt.position:GetXY() else px, py = pt.x, pt.y end
      return pt.uiMapID == w[1] and math.abs(px - w[2]) < 0.002 and math.abs(py - w[3]) < 0.002
    end)
    -- 위치가 같다고 확인된 때만 지움(핀이 없거나, 읽기·비교 실패(비밀값 등)면 남의 핀일 수 있어 그대로 둠)
    if ok and same == true then pcall(C_Map.ClearUserWaypoint) end
  end
end

local function BuildArrow()
  local a = CreateFrame("Frame", "KQGArrow", UIParent)
  a:SetWidth(56)
  a:SetHeight(70)
  a:SetMovable(true)
  a:EnableMouse(true)
  a:SetClampedToScreen(true)
  a:RegisterForDrag("LeftButton")
  a:SetScript("OnDragStart", function(s) s = s or this; s:StartMoving() end)
  a:SetScript("OnDragStop", function(s)
    s = s or this
    s:StopMovingOrSizing()
    local p, _, rp, x, y = s:GetPoint()
    db.arrowPos = { p, rp, x, y }
  end)
  if db.arrowPos then
    a:SetPoint(db.arrowPos[1], UIParent, db.arrowPos[2], db.arrowPos[3], db.arrowPos[4])
  else
    a:SetPoint("TOP", UIParent, "TOP", 0, -160)
  end
  a.tex = a:CreateTexture(nil, "ARTWORK")
  a.tex:SetWidth(48)
  a.tex:SetHeight(48)
  a.tex:SetPoint("TOP", a, "TOP", 0, 0)
  a.tex:SetTexture("Interface\\Minimap\\ROTATING-MINIMAPGUIDEARROW")
  a.text = a:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  a.text:SetPoint("TOP", a.tex, "BOTTOM", 0, -2)
  a:Hide()
  arrow = a
end

-- Shortest Path Forever 연동 (공개 API: ShortestPathForever.API) ---------------------
local SPF_OWNER = "KQuestGuide"
local spfKey, spfNext = nil, 0
local function SPFApi()
  local s = rawget(_G, "ShortestPathForever")
  return type(s) == "table" and type(s.API) == "table" and s.API or nil
end
local function SPFOwned()
  local api = SPFApi()
  if not api or not api.CurrentStop then return false end
  local ok, cur = pcall(api.CurrentStop, SPF_OWNER)
  return ok and cur ~= nil
end
local function SPFArrowOn()
  local d = rawget(_G, "ShortestPathForeverDB")
  return not (type(d) == "table" and d.arrow == false)
end
local KIND_KO = { accept = "수락", turnin = "제출", doing = "수행" }
function Guide.SPFStop(g)
  local qid = g.quests and g.quests[1]
  local title = (KIND_KO[g.kind] or "이동") .. ": " .. (qid and QName(qid) or "")
  if g.loc[6] then title = title .. " - " .. g.loc[6] end
  local stop = { map = g.map, x = g.loc[4] / 100, y = g.loc[5] / 100, title = title, hold = true }
  if g.quests and (g.kind == "doing" or g.kind == "turnin") then
    local ids = {}
    for _, id in ipairs(g.quests) do if type(id) == "number" and id >= 1 then ids[#ids + 1] = id end end
    if #ids > 0 then stop.questIDs = ids end
  end
  return stop
end
-- (0.34.0) 첫 단계 뒤의 단계도 최대 2개 더 보내서 SPF 지도에 다음 목적지 순서를 보여 줍니다.
-- 모든 지점이 hold라서 SPF가 혼자 다음 지점으로 넘기지 않고, 첫 단계가 바뀌면 KQuestGuide가 다시 보냅니다.
local function SPFNavigate(g, more)
  local api = SPFApi()
  if not api or not api.NavigateRoute then return false end
  local ok, res = pcall(function()
    -- 다른 애드온이나 사용자의 길찾기가 진행 중이면 덮어쓰지 않습니다.
    if api.Active and api.Active() and not SPFOwned() then return false end
    local stops = { Guide.SPFStop(g) }
    for _, s in ipairs(more or {}) do stops[#stops + 1] = Guide.SPFStop(s) end
    return api.NavigateRoute(SPF_OWNER, stops)
  end)
  return ok and res == true
end
local function SPFCancel()
  local api = SPFApi()
  if api and api.Cancel and SPFOwned() then pcall(api.Cancel, SPF_OWNER) end
end

local function UpdateArrow()
  if not arrow then return end
  if db.guideOff then
    -- 안내 정지: SPF 경로/내장 핀/화살표를 모두 끄고 다시 시작할 때까지 만들지 않음
    if SPFOwned() then SPFCancel() end
    if spfKey or lastWpKey then
      spfKey, lastWpKey = nil, nil
      if C_Map and C_Map.ClearUserWaypoint then pcall(C_Map.ClearUserWaypoint) end
    end
    arrow:Hide()
    return
  end
  -- (0.34.5) 수락하러 가는 지정 목적지(선행·장비·던전·추천 퀘스트)는 그 퀘스트를 받았거나 끝냈으면 풉니다.
  -- 예전에는 선행(preq)만 풀어서, 공유로 받은 퀘스트도 계속 수락 지점으로 안내했습니다.
  if forced and forced.quests and forced.quests[1]
    and (forced.kind == "accept" or (forced.key and string.sub(forced.key, 1, 4) == "preq")) then
    local all = true
    for _, id in ipairs(forced.quests) do
      if not (inLog[id] or DoneC(id)) then all = false break end
    end
    if all then forced = nil end
  elseif forced and forced.kind == "turnin" and forced.quests and forced.quests[1] then
    -- (0.65.0) 제출하러 가는 지정 목적지(던전 퀘스트 제출·경로 안내 제출 등)는 그 퀘스트를 모두 제출했으면 풉니다.
    local all = true
    for _, id in ipairs(forced.quests) do
      if not DoneC(id) then all = false break end
    end
    if all then forced = nil end
  end
  if Guide.forcedWp and not (forced and forced.map == Guide.forcedWp[1]
      and forced.loc and forced.loc[4] / 100 == Guide.forcedWp[2] and forced.loc[5] / 100 == Guide.forcedWp[3]) then
    Guide.ClearForcedWp()
  end
  local g = forced or steps[1]
  -- (0.38.1) 좌표 없는 목적지(인스턴스 안 -1, 파티원이 보낸 예전 단계 등)는 화살표·SPF·핀을 걸지 않음
  if g and g.loc and g.loc[4] ~= nil and not Guide.XY(g.loc[4], g.loc[5]) then g = nil end
  local spfOwned = SPFOwned()
  if g and g.map and g.loc then
    local key = tostring(g.map) .. ":" .. tostring(g.loc[4]) .. ":" .. tostring(g.loc[5])
    -- (0.34.0) SPF에 같이 보낼 다음 단계 (강제 안내 중이면 보내지 않음)
    local more, mkey = {}, key
    if not forced and db.spfMulti ~= false then
      for i = 2, #steps do
        local s = steps[i]
        if s.map and s.loc and s.loc[4] and s.loc[5] then
          more[#more + 1] = s
          mkey = mkey .. "|" .. tostring(s.map) .. ":" .. tostring(s.loc[4]) .. ":" .. tostring(s.loc[5])
          if #more >= 2 then break end
        end
      end
    end
    if SPFApi() and db.spf ~= false then
      -- 지역을 넘어가는 동안 SPF 경로가 끊기면 같은 목적지로 다시 건다.
      if mkey == spfKey and not spfOwned and GetTime() - zoneChangeAt < 40 then spfKey = nil end
      -- Shortest Path Forever가 있으면 길찾기(도보/비행/배/포털)와 미니맵 경로를 그쪽에 맡깁니다.
      -- 첫 목적지는 그대로이고 뒤의 단계만 바뀌었으면 SPF 경로를 너무 자주 다시 만들지 않게 15초에 한 번만 보냅니다.
      local sameFirst = spfKey and (spfKey == key or string.sub(spfKey, 1, #key + 1) == key .. "|")
      if mkey ~= spfKey and GetTime() >= spfNext and not (sameFirst and GetTime() - (Guide.spfAt or 0) < 15) then
        if SPFNavigate(g, more) then
          spfKey = mkey
          Guide.spfAt = GetTime()
          spfOwned = true
        else
          spfNext = GetTime() + 2
        end
      end
    elseif db.waypoint ~= false then
      if key == lastWpKey and GetTime() - zoneChangeAt < 40 and C_Map and C_Map.GetUserWaypoint then
        local okw, wp = pcall(C_Map.GetUserWaypoint)
        if okw and not wp then lastWpKey = nil end
      end
      if key ~= lastWpKey then
        lastWpKey = key
        SetWaypoint(g)
      end
    end
  elseif spfOwned and not g then
    SPFCancel()
    spfKey, spfOwned = nil, false
  end
  -- 수락 지점에 도착하면 무엇을 해야 하는지 화면 중앙에 한 번 알려 준다
  if g and g.kind == "accept" and g.map and g.loc and db.arriveNotice ~= false then
    local dd = Measure(g.map, g.loc[4], g.loc[5])
    local ak = tostring(g.key) .. ":" .. tostring(g.quests and g.quests[1])
    if dd and dd <= 40 and ak ~= arrivedKey then
      arrivedKey = ak
      local npc = g.loc[6]
      local l1 = "도착!  " .. ((npc and npc ~= "") and (npc .. "에게 말을 걸어 퀘스트를 수락하세요") or "퀘스트를 수락하세요")
      local l2 = "「" .. QName(g.quests[1]) .. "」"
      local c = g.chain
      if c and c.idx and c.idx > 0 then
        l2 = l2 .. "   ◆ 연계 퀘스트 " .. c.idx .. "/" .. c.total .. " (" .. MapName(c.map) .. "의 「" .. QName(c.target) .. "」를 열기 위해)"
      end
      if KQG.Banner then pcall(KQG.Banner, l1, l2, 6)
      elseif UIErrorsFrame and UIErrorsFrame.AddMessage then UIErrorsFrame:AddMessage(l1 .. " " .. l2, 1, 0.82, 0.2, 1, 5) end
    end
  end
  if not g or not g.map then
    arrow:Hide()
    return
  end
  -- SPF가 우리 목적지를 안내 중이면 SPF 화살표가 대신하므로 우리 화살표는 숨깁니다.
  if (spfOwned and SPFArrowOn()) or not db.arrow then
    arrow:Hide()
    return
  end
  local d, b = Measure(g.map, g.loc[4], g.loc[5])
  if not d then
    arrow:Hide()
    return
  end
  g.dist, g.bearing = d, b
  local facing = (GetPlayerFacing and GetPlayerFacing()) or 0
  local rel = b + facing
  if arrow.tex.SetRotation then arrow.tex:SetRotation(-rel) end
  arrow.text:SetText(math.floor(d) .. "야드" .. (forced and forced.label and ("\n" .. forced.label) or ""))
  arrow:Show()
end

-- 창 ------------------------------------------------------------------------------

local ROWS = 5
local DROWS = 4
local drows = {}
local LROWS = 4
local lrows = {}
local LayoutFrame
local rows = {}

-- 지금 무엇을 하러 가는 중인지 한 문장으로
local function ActionText(g)
  if not g or g.kind == "travel" or not g.quests or not g.quests[1] then return nil end
  local npc = g.loc and g.loc[6]
  local more = #g.quests - 1
  local qs = "|cffffffff「" .. QName(g.quests[1]) .. "」" .. (more > 0 and (" 외 " .. more .. "개") or "") .. "|r"
  local to = (npc and npc ~= "") and ("|cffffd100" .. npc .. "|r에게 ") or ""
  if g.kind == "accept" then return to .. qs .. " 퀘스트를 수락하러 가는 중" end
  if g.kind == "turnin" then return to .. qs .. " 퀘스트를 제출하러 가는 중" end
  return qs .. " 퀘스트를 수행하러 가는 중"
end

-- 이 단계가 다른 퀘스트를 열기 위한 연계 퀘스트일 때의 설명
local function ChainBadge(g)
  -- (0.29.0) 미리 받기: 다음 지역 퀘스트의 선행이거나 안내 퀘스트
  local pp = g and g.prepick
  if pp then
    return "|cffb8b3a8◆ 미리 받기|r  " .. MapName(pp.map) .. "의 |cffffffff「" .. QName(pp.target) .. "」|r"
      .. (pp.why == "bc" and "(으)로 안내하는 퀘스트입니다." or "를 열려면 먼저 해야 하는 퀘스트입니다.")
      .. " 이 지역을 떠나기 전에 받아 가세요"
  end
  local c = g and g.chain
  if not c then return nil end
  local target = "|cffffffff「" .. QName(c.target) .. "」|r"
  local zone = MapName(c.map)
  if c.idx and c.idx > 0 then
    return "|cff7db8ff◆ 연계 퀘스트|r  " .. zone .. "의 " .. target .. "를 열기 위해 먼저 해야 합니다 (" .. c.total .. "개 중 " .. c.idx .. "번째)"
  elseif c.idx == 0 then
    return "|cff7db8ff◆ 연계 퀘스트|r  " .. zone .. "의 " .. target .. "를 열려면 다른 지역의 선행 퀘스트를 먼저 해야 합니다"
  end
  return "|cff7db8ff◆ 연계 퀘스트 완료|r  " .. zone .. "로 돌아가 " .. target .. "를 수락합니다"
end

local function ChainText(g)
  -- 이 단계의 첫 퀘스트가 몇 단계 체인의 일부인지
  local id = g.quests[1]
  local nx = NextChain(id)
  if #nx == 0 then return nil end
  return "체인 " .. (#nx + 1) .. "단계 중 시작/진행"
end

local function Refresh()
  if not frame or not frame:IsShown() then return end
  -- (0.41.0) 간단 보기 (Hud.lua). 오류가 나면 이번 접속 동안 예전 화면으로 돌아갑니다.
  if KQG.HudRender and db.view ~= "full" and not Guide.hudBroken then
    local okH, eH = pcall(KQG.HudRender, frame, Guide.Hud)
    if okH then return end
    Guide.hudBroken = true
    ReportBug("창", eH)
  end
  if KQG.HudLeave then
    local okL, left = pcall(KQG.HudLeave, frame)
    if okL and left then UpdateBugButton() end
  end
  local locText = "현재 위치: " .. (curMap and MapName(curMap) or "알 수 없음")
  if anchorMap and curMap and anchorMap ~= curMap then
    locText = locText .. "\n|cff5aaee8기준 지역: " .. MapName(anchorMap) .. "|r (갱신 버튼으로 바꿈)"
  end
  local evl = zoneEval.level
  local evcol = "ffaaaaaa"
  if evl ~= "nodata" and evl ~= "none" then
    local av = zoneEval.avg
    local plv = UnitLevel and UnitLevel("player") or 0
    if av and plv > 0 and av > plv + 4 then evcol = "ffe04a3a"      -- 너무 높음: 빨강
    elseif av and plv > 0 and av < plv - 6 then evcol = "ffe6c229"  -- 너무 낮음: 노랑
    elseif evl == "low" then evcol = "ffe6c229"                      -- 퀘스트 부족: 노랑
    else evcol = "ff2fa26a" end                                      -- 적정: 초록
  end
  local ct = "지역 평가: |c" .. evcol .. zoneEval.text .. "|r"
  if levelZone then ct = ct .. "\n추천 이동 지역: |cfff0a23b" .. MapName(levelZone) .. "|r" end
  if KQG.LevelNote then   -- (0.97.0) 레벨링 엔진 추천 두 줄 (LevelEngine.lua)
    local l1, l2 = KQG.LevelNote()
    if l1 then ct = ct .. "\n|cff3fa58e" .. l1 .. "|r" .. (l2 and ("\n|cffaaaaaa" .. l2 .. "|r") or "") end
  end
  if KQG.PartyNote then
    local pn = KQG.PartyNote()
    if pn then ct = ct .. "\n" .. pn end
  end
  if KQG.XPNote then   -- (0.66.0) 시간당 경험치·다음 레벨까지 (Journal.lua)
    local okX, xn = pcall(KQG.XPNote)
    if okX and type(xn) == "string" then ct = ct .. "\n" .. xn end
  end
  frame.zone:SetText(locText .. "\n" .. ct)
  if levelZone then
    frame.banner:SetText("|cfff0a23b[지역 이동 추천]|r\n현재 지역의 적정 레벨 퀘스트가 부족합니다.\n" .. MapName(levelZone) .. "(으)로 이동하면 더 효율적인 레벨업이 가능합니다.")
  elseif evl == "ok" then
    frame.banner:SetText("|cff4cc38a[현재 지역 진행 추천]|r\n현재 지역에서 수행할 수 있는 퀘스트가 충분합니다.\n현재 지역의 퀘스트를 계속 진행하세요.")
  elseif evl == "mid" then
    frame.banner:SetText("|cfff0a23b[현재 지역 진행 추천]|r\n현재 지역에서 진행할 수 있는 퀘스트가 있습니다.\n남은 퀘스트를 마무리하세요.")
  elseif evl == "nodata" then
    frame.banner:SetText("|cffa7adb4[데이터 부족]|r\n이 지역의 퀘스트 데이터가 없거나 지도 연결이 안 됩니다.\n퀘스트가 없다는 뜻은 아닙니다.")
  elseif evl == "low" then
    frame.banner:SetText("|cfff0a23b[현재 지역 퀘스트 부족]|r\n현재 지역에서 수행할 퀘스트가 적습니다.\n더 나은 이동 지역은 아직 찾지 못했습니다.")
  else
    frame.banner:SetText("")
  end
  local g = steps[1]
  if g then
    frame.cur1:SetText(StepTitle(g))
    frame.cur2:SetText(StepWhere(g))
    do
      local at = (not g.who) and ActionText(g) or nil
      local cb = ChainBadge(g)
      local txt = ""
      if at then txt = at end
      if cb then txt = (txt ~= "" and (txt .. "\n") or "") .. cb end
      frame.curA:SetText(txt)
    end
    local lines = {}
    local brief = {}
    local stt = StateOf(g)
    if g.who then
      -- 파티 퀘스트: 기준 파티원이 하는 일을 보여준다 (같은 퀘스트를 이미 같이 진행 중이면 생략)
      local same = (g.kind == "doing" or g.kind == "turnin") and #g.quests > 0
      for _, id in ipairs(g.quests or {}) do if not inLog[id] then same = false end end
      if not same then
        local npc = (g.loc and g.loc[6] and g.loc[6] ~= "") and g.loc[6] or "목표 지점"
        local nm = "|cff5aaee8" .. g.who .. "|r"
        local act
        if g.kind == "accept" then act = nm .. "(이)가 " .. npc .. "에게 퀘스트를 수락하러 가는 중"
        elseif g.kind == "turnin" then act = nm .. "(이)가 " .. npc .. "에게 퀘스트를 제출하러 가는 중"
        elseif g.kind == "travel" then act = nm .. "(이)가 " .. (g.map and MapName(g.map) or "다른 지역") .. "(으)로 이동하는 중"
        else act = nm .. "(이)가 " .. npc .. "에서 퀘스트를 수행하러 가는 중" end
        lines[#lines + 1] = act
      end
    end
    lines[#lines + 1] = "|cff5aaee8현재 상태: " .. (STATE_KO[stt] or stt) .. "|r"
    if g.kind ~= "travel" then
      for i = 1, math.min(3, #g.quests) do lines[#lines + 1] = QName(g.quests[i]) end
      if #g.quests > 3 then lines[#lines + 1] = "..." end
    else
      lines[#lines + 1] = "대상: " .. QName(g.quests[1])
    end
    if g.kind == "doing" then
      for qi = 1, math.min(2, #g.quests) do
        local objs
        if C_QuestLog and C_QuestLog.GetQuestObjectives then
          local ok, o = pcall(C_QuestLog.GetQuestObjectives, g.quests[qi])
          if ok then objs = o end
        end
        if objs then
          for _, ob in ipairs(objs) do
            if ob.text and ob.text ~= "" and not ob.finished then
              lines[#lines + 1] = "  " .. ob.text
              brief[#brief + 1] = ob.text
            end
          end
        end
      end
    end
    for _, id in ipairs(g.quests) do
      if logElite[id] then
        lines[#lines + 1] = "|cfff0a23b정예 퀘스트 - 파티 진행 필수|r"
        brief[#brief + 1] = "|cfff0a23b정예 퀘스트 - 파티 진행 필수|r"
        break
      end
    end
    local ct = (g.kind == "accept" and not g.title) and ChainText(g) or nil
    if ct then lines[#lines + 1] = "|cff5aaee8" .. ct .. "|r" end
    local nl = (g.kind ~= "travel") and NextLine(g) or nil
    if nl then lines[#lines + 1] = "|cff5aaee8" .. nl .. "|r" end
    if KQG.ExtraLines then
      local okX, ex = pcall(KQG.ExtraLines, g)
      if okX and type(ex) == "table" then for _, l in ipairs(ex) do lines[#lines + 1] = l end end
    end
    frame.cur3:SetText(db.min and table.concat(brief, "\n") or table.concat(lines, "\n"))
    frame.icon:SetTexture(g.kind == "turnin" and "Interface\\GossipFrame\\ActiveQuestIcon"
      or "Interface\\GossipFrame\\AvailableQuestIcon")
    frame.icon:Show()
  else
    frame.icon:Hide()
    if #progress > 0 then
      frame.curA:SetText("")
      frame.cur1:SetText("진행 중인 퀘스트를 하세요")
      frame.cur2:SetText("목표를 달성하면 제출 단계가 나옵니다")
      frame.cur3:SetText("")
    elseif #suggestions > 0 then
      frame.curA:SetText("")
      frame.cur1:SetText("이 지역에서 할 퀘스트가 없습니다")
      frame.cur2:SetText("레벨에 맞는 다른 지역을 추천합니다")
      frame.cur3:SetText("")
    else
      frame.curA:SetText("")
      frame.cur1:SetText("할 수 있는 퀘스트가 없습니다")
      frame.cur2:SetText("레벨/지역을 확인하세요")
      frame.cur3:SetText("")
    end
  end
  -- (0.35.3) 완료 가능 퀘스트: 제출 지역 이름 줄 + 퀘스트 줄 ([연계]/[종료])
  if frame.rrows then
    local okR, groups = false, nil
    if KQG.ReadyList then okR, groups = pcall(KQG.ReadyList) end
    if not okR or type(groups) ~= "table" then groups = {} end
    local rr, idx, shown, total = frame.rrows, 0, 0, 0
    for _, gr in ipairs(groups) do total = total + #gr.items end
    for _, row in ipairs(rr) do row.used, row.qid, row.head = nil, nil, nil end
    for _, gr in ipairs(groups) do
      if idx + 1 < #rr then
        idx = idx + 1
        local row = rr[idx]
        row.used, row.head = true, true
        row.text:SetText("|cff5aaee8" .. gr.name .. "|r  |cffa7adb4" .. #gr.items .. "개|r")
        row.sub:SetText("")
        for _, it in ipairs(gr.items) do
          if idx < #rr then
            idx = idx + 1
            local qr = rr[idx]
            qr.used, qr.qid = true, it.qid
            qr.text:SetText((it.next and "|cff8a9197[연계]|r " or "|cffa7adb4[종료]|r ") .. QName(it.qid))
            local sub = it.npc and it.npc ~= "" and ("제출: " .. it.npc) or "제출 NPC 위치 모름"
            if it.next then sub = sub .. "  /  다음: " .. QName(it.next) end
            qr.sub:SetText(sub)
            shown = shown + 1
          end
        end
      end
    end
    frame.readyN = total
    frame.rhead:SetText("완료 가능 " .. total .. "개" .. (shown < total and (" (" .. shown .. "개 표시)") or "") .. " · 누르면 제출 안내")
  end
  -- 다음 단계 목록
  for i = 1, ROWS do
    local row = rows[i]
    local st = steps[i + 1]
    if st then
      row.step = st
      row.text:SetText(StepTitle(st))
      row.sub:SetText(StepWhere(st))
      row:Show()
    else
      row.step = nil
      row:Hide()
    end
  end
  -- 보류 퀘스트 (누르면 지금 진행)
  for i = 1, DROWS do
    local row = drows[i]
    local qid = planDeferred[i]
    if qid then
      row.qid = qid
      local extra = KQG.IsExtra and KQG.IsExtra(qid)
      row.text:SetText((extra and "|cffa7adb4[따로]|r " or "|cffa7adb4[보류]|r ") .. QName(qid) .. " (Lv" .. tostring(Q[qid] and Q[qid][F.LVL] or "?") .. ")" .. (logElite[qid] and " |cfff0a23b[정예]|r" or ""))
      row.sub:SetText(extra and ("따로 받은 퀘스트  누르면 동선에 넣음")
        or (logElite[qid] and "|cfff0a23b정예 퀘스트 (파티 진행 필수)|r  누르면 지금 진행" or "레벨이 오른 뒤 권장  누르면 지금 진행"))
    else
      row.qid = nil
    end
  end
  frame.dhead:SetText("보류 퀘스트 " .. #planDeferred .. "개 (난이도 높음·따로 받음)")
  local nlock = (planMode ~= "external") and #locked or 0
  for i = 1, LROWS do
    local row = lrows[i]
    local L = (planMode ~= "external") and locked[i] or nil
    if L then
      row.L = L
      local fr = Q[L.first]
      local st0 = fr and fr[F.START]
      local nm = st0 and st0[6] or "?"
      local zn = L.map and (" / " .. MapName(L.map)) or ""
      row.text:SetText("|cff5aaee8[선행]|r " .. QName(L.quest) .. " (Lv" .. tostring(Q[L.quest][F.LVL] or "?") .. ")")
      row.sub:SetText("먼저 " .. QName(L.first) .. " (" .. nm .. zn .. ") 외 " .. (#L.chain - 1) .. "단계  누르면 안내")
    else
      row.L = nil
    end
  end
  frame.lhead:SetText("선행 퀘스트 필요 " .. nlock .. "개")
  -- 선행 필요 / 진행 중 / 추천 지역
  local lines = {}
  if #planHist > 0 then
    table.insert(lines, "|cffa7adb4완료한 단계|r")
    for i = #planHist, 1, -1 do table.insert(lines, " |cff4cc38a✓|r " .. StepTitle(planHist[i])) end
  end
  if #noloc > 0 then
    table.insert(lines, "|cffa7adb4목표 위치 데이터 없음 (직접 확인)|r")
    for i = 1, math.min(3, #noloc) do table.insert(lines, " - " .. QName(noloc[i])) end
  end
  if #suggestions > 0 then
    table.insert(lines, "|cffa7adb4이동 후보 지역 (보조 안내)|r")
    for _, z in ipairs(suggestions) do
      table.insert(lines, " - " .. MapName(z.map) .. " (" .. z.n .. ")")
    end
  end
  frame.extra:SetText(db.min and "" or table.concat(lines, "\n"))
  if db.min then frame.banner:SetText("") end
  LayoutFrame()
end

local function SkipCurrent()
  local g = steps[1]
  if not g or g.kind ~= "accept" then
    Print("건너뛸 수 있는 건 '수락' 단계뿐입니다.")
    return
  end
  lastSkip = {}
  for _, id in ipairs(g.quests) do
    db.skipped[id] = true
    table.insert(lastSkip, id)
  end
  if KQG.Trace and KQG.Trace.Skip then pcall(KQG.Trace.Skip, lastSkip, "manual") end   -- (0.58.0) 진행 기록: 직접 건너뜀
  pinned = nil
  dirty = true
end

local function UndoSkip()
  if #lastSkip == 0 then
    Print("되돌릴 건너뛰기가 없습니다.")
    return
  end
  for _, id in ipairs(lastSkip) do
    db.skipped[id] = nil
    if KQG.autoSkip then KQG.autoSkip[id] = nil end   -- (0.57.1)
  end
  if KQG.Trace and KQG.Trace.ForgetSkip then pcall(KQG.Trace.ForgetSkip, lastSkip) end   -- (0.63.2) 이유·반복 기록도 지움
  lastSkip = {}
  dirty = true
end

-- 지금 있는 위치 기준으로 퀘스트 안내를 처음부터 다시 계산한다 (지역을 옮겼을 때 사용)
local function RefreshQuests()
  do local cm = PlayerPos() if cm then anchorMap = cm; Guide.anchorWhy = "refresh" end end
  if KQG.PartyReanchor then pcall(KQG.PartyReanchor) end
  db.planTarget = nil
  prevSteps = {}
  spfKey, lastWpKey = nil, nil
  spfNext = 0
  if db.guideOff == nil then db.guideOff = false end
  dirty = true
  Compute()
  local where = curMap and MapName(curMap) or "알 수 없음"
  local g = steps[1]
  Print("퀘스트를 갱신했습니다. 현재 위치: " .. where .. " / 안내 단계 " .. #steps .. "개" .. (g and (" / 첫 단계: " .. StepTitle(g)) or ""))
  if Refresh then pcall(Refresh) end
end

local function PlanNext()
  local g0 = steps[1]
  local before = g0 and g0.key
  dirty = true
  Compute()
  local g = steps[1]
  if before and g and g.key ~= before then
    Print("현재 단계를 마쳤습니다. 다음: " .. StepTitle(g))
  elseif g then
    local hint
    if g.kind == "accept" then
      hint = (g.loc[6] or "NPC") .. "에게 가서 퀘스트를 수락하세요" .. (g.dist and (" (" .. math.floor(g.dist) .. "야드)") or "")
    elseif g.kind == "doing" then
      hint = "퀘스트 목표를 달성하세요 (" .. (g.loc[6] or "목표 지점") .. ")"
    elseif g.kind == "turnin" then
      hint = (g.loc[6] or "NPC") .. "에게 가서 퀘스트를 제출하세요"
    else
      hint = "안내된 지역으로 이동하세요"
    end
    Print("아직 완료되지 않았습니다. " .. hint .. ". (필요하면 '단계 건너뛰기')")
  else
    Print("남은 단계가 없습니다.")
  end
  pcall(UpdateArrow)
  if frame and frame:IsShown() then Refresh() end
end

local function PlanSkip()
  local g = steps[1]
  if not g then return end
  db.planSkip = db.planSkip or {}
  db.planSkip[SkipKey(g)] = true
  if KQG.Commit and KQG.Commit.Release then pcall(KQG.Commit.Release, "user") end   -- (0.96.0) 건너뛰면 약속도 풂
  Print("건너뜀: " .. StepTitle(g) .. " (퀘스트는 미완료로 보존됩니다. /kqg plan resetskip 으로 다시 안내)")
  dirty = true
end

local function PlanCommand(arg)
  arg = arg or ""
  if arg == "resetskip" then
    db.planSkip = {}
    db.planSkipExt = {}
    db.planForce = {}
    dirty = true
    Print("건너뛴 단계를 모두 되살렸습니다.")
  elseif arg == "ext" then
    db.planExternal = (db.planExternal == false)
    db.planTarget = nil
    dirty = true
    Print("다른 지역 선행 퀘스트 계획: " .. (db.planExternal == false and "꺼짐" or "켜짐"))
  elseif arg == "skipext" then
    if db.planTarget then
      db.planSkipExt = db.planSkipExt or {}
      db.planSkipExt[db.planTarget.qid] = true
      Print("외부 선행 계획을 건너뜁니다: " .. QName(db.planTarget.qid))
      db.planTarget = nil
      dirty = true
    else
      Print("진행 중인 외부 선행 계획이 없습니다.")
    end
  else
    Print("계획 모드: " .. planMode .. " / 단계 " .. #steps)
    for i = 1, math.min(14, #steps) do
      local g = steps[i]
      local st = StateOf(g)
      Print(i .. ". [" .. (STATE_KO[st] or st) .. "] " .. StepTitle(g) .. " - " .. StepWhere(g))
    end
  end
end

-- (0.83.0) 색은 B안 토큰(Skin.lua S.T)만 씁니다
local C_TEXT = KQG.Skin.T.text
local C_MUTED = KQG.Skin.T.text2

local FONT_R = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Regular.ttf"
local FONT_B = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Bold.ttf"
local function SetF(fs, size, bold)
  pcall(fs.SetFont, fs, bold and FONT_B or FONT_R, size or 12)
  return fs
end

local function Solid(tex, r, g, b, a)
  if tex.SetColorTexture then
    tex:SetColorTexture(r, g, b, a or 1)
  else
    tex:SetTexture("Interface\\Buttons\\WHITE8X8")
    tex:SetVertexColor(r, g, b, a or 1)
  end
end

local function TextH(fs)
  local ok, h = pcall(fs.GetStringHeight, fs)
  if ok and type(h) == "number" and h > 0 then return h end
  return 14
end

local function ApplyBg()
  local f = frame
  if not f then return end
  local a = 1 - (db.transp or 0) / 100
  f.head0:Alpha(a)
  for _, p in ipairs(f.boxes) do p:Alpha(a) end
  if KQG.HudApplyBg then pcall(KQG.HudApplyBg, f) end
end

local function ForceDeferred(qid)
  db.planForce = db.planForce or {}
  db.planForce[qid] = true
  if db.planExtra then db.planExtra[qid] = nil end -- (0.50.0) 따로 받은 퀘스트도 동선에 넣음
  pinned = nil
  if KQG.ActiveSet and inLog[qid] then KQG.ActiveSet(qid, "pick") end   -- (0.56.0) 사용자가 고름 → 진행 고정
  dirty = true
  Print("보류 퀘스트를 진행 목록에 넣었습니다: " .. QName(qid) .. (logElite[qid] and " (정예 - 파티 진행 필수)" or "") .. " (되돌리기: /kqg plan resetskip)")
end

local function GoPrereq(L)
  local fr = Q[L.first]
  local st0 = fr and fr[F.START]
  if not (st0 and st0[3] and UiMapOf(st0[3])) then
    Print("선행 퀘스트의 시작 위치 정보가 없습니다: " .. QName(L.first))
    return
  end
  local g = MkStep("accept", "MOVING_TO_QUEST_GIVER", "preq" .. L.first, { L.first }, st0)
  g.label = "선행: " .. QName(L.first)
  forced = g
  lastWpKey, spfKey = nil, nil
  Print("선행 퀘스트로 안내합니다: " .. QName(L.first) .. " (" .. QName(L.quest) .. "를 받기 위해). 수락하면 자동으로 해제됩니다.")
  pcall(UpdateArrow)
end

-- 단추는 공통 부품(S.NewButton·S.IconButton). label은 예전 이름(다른 곳에서 글을 바꿀 때 씀)
local function FlatButton(parent, text, w, primary, fn)
  local b = KQG.Skin.NewButton(parent, text, primary and "primary" or "secondary", w, 24)
  b.label = b.cText
  b:SetScript("OnClick", fn)
  return b
end

local function IconButton(parent, text, fn)
  local b = KQG.Skin.IconButton(parent, text, fn, 20)
  b.label = b.cText
  return b
end

local function Dark(fs, size, bold)
  SetF(fs, size or 12, bold)
  fs:SetTextColor(C_TEXT[1], C_TEXT[2], C_TEXT[3])
  return fs
end
local function Muted(fs, size)
  SetF(fs, size or 11)
  fs:SetTextColor(C_MUTED[1], C_MUTED[2], C_MUTED[3])
  return fs
end

local PADX, CW = 14, 312

LayoutFrame = function()
  local f = frame
  if not f then return end
  if KQG.HudActive and KQG.HudActive(f) then return end   -- (0.41.0) 간단 보기 중
  local min = db.min and true or false
  f.toggle.label:SetText(min and "+" or "-")
  f.count:Hide()
  if KQG.HeadLogo then KQG.HeadLogo(f.head0) end
  -- (0.83.0) 구역마다 뒤에 카드를 깝니다. Box(위, 아래) = 다음 카드 자리
  local bn = 1 -- 1번은 지금 할 일 카드(f.curBox)
  local function Box(top, bottom)
    bn = bn + 1
    f.boxes[bn]:Place(PADX - 8, top, CW + 16, top - bottom)
  end
  local y = -38 - 8
  local top = y
  if min then
    f.zone:Hide()
    f.banner:Hide()
    f.head:Hide()
    f.extra:Hide()
    f.dhead:Hide()
    f.lhead:Hide()
    f.dtoggle:Hide()
    f.ltoggle:Hide()
    f.ntoggle:Hide()
    f.tlabel:Hide()
    if f.slider then f.slider:Hide() end
  else
    y = y - 8
    f.zone:Show()
    f.zone:ClearAllPoints()
    f.zone:SetPoint("TOPLEFT", f, "TOPLEFT", PADX, y)
    y = y - TextH(f.zone) - 6
    f.banner:Show()
    f.banner:ClearAllPoints()
    f.banner:SetPoint("TOPLEFT", f, "TOPLEFT", PADX, y)
    local bt = f.banner:GetText()
    y = y - ((bt and bt ~= "") and TextH(f.banner) or 0) - 8
    Box(top, y)
    y = y - 8
  end
  -- (0.35.3) 완료 가능 퀘스트: 현재 단계보다 위에 둡니다 (제출을 놓치지 않게)
  if f.rrows then
    local on = (f.readyN or 0) > 0
    top = y
    if on then
      y = y - 8
      f.rhead:Show()
      f.rhead:ClearAllPoints()
      f.rhead:SetPoint("TOPLEFT", f, "TOPLEFT", PADX, y)
      f.rtoggle:Show()
      f.rtoggle:ClearAllPoints()
      f.rtoggle:SetPoint("TOPLEFT", f, "TOPLEFT", PADX + CW - 20, y + 3)
      f.rtoggle.label:SetText(db.collapseReady and "+" or "-")
      y = y - 22
    else
      f.rhead:Hide()
      f.rtoggle:Hide()
    end
    for _, row in ipairs(f.rrows) do
      if on and row.used and not db.collapseReady then
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", f, "TOPLEFT", PADX, y)
        if row.head or min then
          row.sub:Hide()
          row:SetHeight(18)
          y = y - 20
        else
          row.sub:Show()
          row:SetHeight(34)
          y = y - 36
        end
        row:Show()
      else
        row:Hide()
      end
    end
    if on then
      y = y - 4
      Box(top, y)
      y = y - 8
    end
  end
  -- 현재 단계
  top = y
  y = y - 10
  f.icon:ClearAllPoints()
  f.icon:SetPoint("TOPLEFT", f, "TOPLEFT", PADX, y)
  f.cur1:ClearAllPoints()
  f.cur1:SetPoint("TOPLEFT", f, "TOPLEFT", PADX + 28, y)
  local h = TextH(f.cur1) + 3 + TextH(f.cur2)
  local cA = f.curA:GetText()
  local above = f.cur2
  if cA and cA ~= "" then
    f.curA:Show()
    f.curA:ClearAllPoints()
    f.curA:SetPoint("TOPLEFT", f.cur2, "BOTTOMLEFT", 0, -6)
    h = h + 6 + TextH(f.curA)
    above = f.curA
  else
    f.curA:Hide()
  end
  local c3 = f.cur3:GetText()
  if c3 and c3 ~= "" then
    f.cur3:Show()
    f.cur3:ClearAllPoints()
    f.cur3:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -5)
    h = h + 5 + TextH(f.cur3)
  else
    f.cur3:Hide()
  end
  y = y - math.max(24, h) - 10
  f.curBox:Place(PADX - 8, top, CW + 16, top - y)
  y = y - 8
  top = y
  y = y - 8
  -- 다음 단계 목록
  if not min then
    f.head:Show()
    f.head:ClearAllPoints()
    f.head:SetPoint("TOPLEFT", f, "TOPLEFT", PADX, y)
    f.ntoggle:Show()
    f.ntoggle:ClearAllPoints()
    f.ntoggle:SetPoint("TOPLEFT", f, "TOPLEFT", PADX + CW - 20, y + 3)
    f.ntoggle.label:SetText(db.collapseNext and "+" or "-")
    y = y - 22
  end
  local maxRows = min and 3 or ROWS
  if (not min) and db.collapseNext then maxRows = 0 end
  for i = 1, ROWS do
    local row = rows[i]
    if row.step and i <= maxRows then
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", f, "TOPLEFT", PADX, y)
      if min then
        row.sub:Hide()
        row:SetHeight(20)
        y = y - 22
      else
        row.sub:Show()
        row:SetHeight(34)
        y = y - 36
      end
      row:Show()
    else
      row:Hide()
    end
  end
  local anyNext = not min
  for i = 1, ROWS do if rows[i].step and i <= maxRows then anyNext = true end end
  if anyNext then
    y = y - 4
    Box(top, y)
    y = y - 8
  else
    y = top
  end
  -- 접을 수 있는 구역: 보류 퀘스트 / 선행 필요 퀘스트 (클릭 가능)
  local function Section(head, tg, list, key, field)
    local has = false
    for i = 1, #list do if list[i][field] then has = true end end
    if min or not has then
      head:Hide()
      tg:Hide()
      for i = 1, #list do list[i]:Hide() end
      return
    end
    top = y
    y = y - 2
    head:Show()
    head:ClearAllPoints()
    head:SetPoint("TOPLEFT", f, "TOPLEFT", PADX, y - 6)
    tg:Show()
    tg:ClearAllPoints()
    tg:SetPoint("TOPLEFT", f, "TOPLEFT", PADX + CW - 20, y - 3)
    tg.label:SetText(db[key] and "+" or "-")
    y = y - 24
    for i = 1, #list do
      local row = list[i]
      if row[field] and not db[key] then
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", f, "TOPLEFT", PADX, y)
        row:SetHeight(34)
        row:Show()
        y = y - 36
      else
        row:Hide()
      end
    end
    y = y - 4
    Box(top, y)
    y = y - 8
  end
  Section(f.dhead, f.dtoggle, drows, "collapseDef", "qid")
  Section(f.lhead, f.ltoggle, lrows, "collapseLock", "L")
  -- 선행 / 이동 후보 (창 안에서 이어서 쌓아 버튼에 가려지지 않음)
  if not min then
    local et = f.extra:GetText()
    if et and et ~= "" then
      f.extra:Show()
      f.extra:ClearAllPoints()
      top = y
      f.extra:SetPoint("TOPLEFT", f, "TOPLEFT", PADX, y - 8)
      y = y - 16 - TextH(f.extra)
      Box(top, y)
    else
      f.extra:Hide()
    end
    f.tlabel:Show()
    f.tlabel:ClearAllPoints()
    f.tlabel:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PADX, 148)
    if f.slider then
      f.slider:Show()
      f.slider:ClearAllPoints()
      f.slider:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PADX + 86, 144)
    end
  end
  -- 버튼
  f.bNext.label:SetText(db.guideOff and "안내 시작" or "안내 정지")
  f.bNext:ClearAllPoints()
  f.bSkipStep:ClearAllPoints()
  f.bNext:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PADX, min and 12 or 108)
  f.bSkipStep:SetPoint("LEFT", f.bNext, "RIGHT", 6, 0)
  f.bDungeon:ClearAllPoints()
  f.bDungeon:SetPoint("LEFT", f.bSkipStep, "RIGHT", 6, 0)
  if min then f.bDungeon:Hide() else f.bDungeon:Show() end
  if min then
    f.bSkip:Hide() f.bUndo:Hide() f.bRefresh:Hide() f.bClean:Hide() f.bGear:Hide() f.bParty:Hide() f.bRecommend:Hide()
    if f.bSimple then f.bSimple:Hide() end
  else
    if f.bSimple then
      f.bSimple:Show()
      f.bSimple:ClearAllPoints()
      f.bSimple:SetPoint("BOTTOMRIGHT", f, "BOTTOMLEFT", PADX + CW, 12)
    end
    f.bSkip:Hide() f.bUndo:Show() f.bRefresh:Show() f.bClean:Show() f.bGear:Show() f.bParty:Show() f.bRecommend:Show()
    f.bSkip:ClearAllPoints() f.bUndo:ClearAllPoints() f.bGear:ClearAllPoints() f.bParty:ClearAllPoints()
    f.bRecommend:ClearAllPoints()
    f.bRecommend:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PADX, 12)
    f.bParty:SetPoint("LEFT", f.bGear, "RIGHT", 6, 0)
    f.bGear:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PADX, 44)
    f.bSkip:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PADX, 76)
    f.bUndo:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PADX, 76)
    f.bRefresh:ClearAllPoints()
    f.bRefresh:SetPoint("LEFT", f.bUndo, "RIGHT", 6, 0)
    f.bClean:ClearAllPoints()
    f.bClean:SetPoint("LEFT", f.bRefresh, "RIGHT", 6, 0)
  end
  for i = bn + 1, #f.boxes do f.boxes[i]:Hide() end
  f:SetHeight(-y + 14 + (min and 36 or 168))
end

local reportFrame
local function BuildReportText()
  local L = {}
  local function add(t) L[#L + 1] = t end
  local ver = "?"
  pcall(function()
    local g = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    ver = g and g("KQuestGuide", "Version") or "?"
  end)
  local bv, bb = "?", "?"
  if GetBuildInfo then bv, bb = GetBuildInfo() end
  add("=== KQuestGuide 버그 리포트 ===")
  add("버전 " .. tostring(ver) .. " / 클라이언트 " .. tostring(bv) .. " (" .. tostring(bb) .. ") / 시각 " .. (date and date("%Y-%m-%d %H:%M:%S") or "?"))
  add("캐릭터 레벨 " .. tostring(UnitLevel and UnitLevel("player")) .. " / 지도 " .. tostring(curMap) .. " " .. tostring(curMap and MapName(curMap) or ""))
  local px, py
  pcall(function()
    local pt = C_Map.GetPlayerMapPosition(curMap, "player")
    if pt then px, py = pt:GetXY() end
  end)
  if px then add("내 위치 " .. string.format("%.1f, %.1f", px * 100, py * 100)) end
  add("SPF " .. tostring(SPFApi() and true or false) .. " (소유 " .. tostring(SPFOwned() and true or false) .. ") / 안내정지 " .. tostring(db.guideOff and true or false)
    .. " / 투명도 " .. tostring(db.transp) .. " / 최소화 " .. tostring(db.min and true or false))
  add("단계 " .. #steps .. " / 진행 중 " .. #progress .. " / 선행필요 " .. #locked .. " / 평가 " .. tostring(zoneEval.text) .. " (" .. tostring(zoneEval.level) .. ", 평균 " .. tostring(zoneEval.avg and string.format("%.1f", zoneEval.avg)) .. ")")
  if forced then add("강제 안내: " .. tostring(forced.key) .. " " .. tostring(forced.label)) end
  add("")
  add("[현재 단계 목록]")
  for i = 1, math.min(10, #steps) do
    local g = steps[i]
    local nm = {}
    for _, id in ipairs(g.quests or {}) do nm[#nm + 1] = tostring(id) .. ":" .. tostring(QName(id)) end
    add(i .. ". " .. tostring(g.kind) .. " 키=" .. tostring(g.key) .. " 지도=" .. tostring(g.map) .. " 위치="
      .. (g.loc and (tostring(g.loc[4]) .. "," .. tostring(g.loc[5]) .. " " .. tostring(g.loc[6])) or "?") .. " 퀘스트=" .. table.concat(nm, "/"))
  end
  add("")
  add("[오류 " .. #bugs .. "건]")
  for i, b in ipairs(bugs) do
    add(i .. ") [" .. b.tag .. "] x" .. b.count .. " " .. b.msg)
    if b.trace and b.trace ~= "" then add(b.trace) end
  end
  if KQG.PartyDebugLines then
    add("")
    add("[파티 통신]")
    local okp, lines = pcall(KQG.PartyDebugLines)
    if okp then for _, t in ipairs(lines) do add(t) end else add("오류: " .. tostring(lines)) end
  end
  add("")
  add("[최근 기록]")
  for _, t in ipairs(ringLog) do add(t) end
  return table.concat(L, "\n")
end

local function ShowReport()
  if not reportFrame then
    local S = KQG.Skin
    local f = CreateFrame("Frame", "KQGReportFrame", UIParent)
    f:SetWidth(560)
    f:SetHeight(400)
    f:SetFrameStrata("DIALOG")
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(s) s = s or this s:StartMoving() end)
    f:SetScript("OnDragStop", function(s) s = s or this s:StopMovingOrSizing() end)
    -- (0.87.0) 공통 머리 띠 + 글 카드 하나
    f.head = S.MiniHead(f, "버그 리포트", 15)
    f.panel = S.Panel(f)
    f.panel:Place(14, -48, 532, 298)
    local hint = S.Text(f, false, S.TYPE.caption, S.T.text2)
    hint:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -58)
    hint:SetText("'전체 선택' 후 Ctrl+C 로 복사해서 붙여넣어 주세요.")
    local x = S.IconButton(f, "×", function() f:Hide() end)
    x:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -8)
    local sf = CreateFrame("ScrollFrame", "KQGReportScroll", f, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -80)
    sf:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -44, 62)
    local eb = CreateFrame("EditBox", nil, sf)
    eb:SetMultiLine(true)
    eb:SetAutoFocus(false)
    eb:SetWidth(480)
    eb:SetFontObject(ChatFontNormal or GameFontHighlightSmall)
    SetF(eb, 12)
    eb:SetTextColor(S.T.text[1], S.T.text[2], S.T.text[3])
    eb:SetScript("OnEscapePressed", function(s) s = s or this s:ClearFocus() end)
    eb:SetScript("OnTextChanged", function(s, user)
      s = s or this
      if user and f.text and s:GetText() ~= f.text then s:SetText(f.text) end
    end)
    sf:SetScrollChild(eb)
    f.eb = eb
    local function Btn(text, kind, w, fn)
      local b = S.NewButton(f, text, kind, w, 28)
      b:SetScript("OnClick", fn)
      return b
    end
    f.sel = Btn("전체 선택", "primary", 110, function()
      f.eb:SetFocus()
      f.eb:HighlightText()
    end)
    f.sel:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 12)
    f.clr = Btn("리포트 지우기", "secondary", 120, function()
      for i = #bugs, 1, -1 do bugs[i] = nil end
      UpdateBugButton()
      f:Hide()
      Print("버그 리포트를 지웠습니다.")
    end)
    f.clr:SetPoint("LEFT", f.sel, "RIGHT", 6, 0)
    f.close = Btn("닫기", "secondary", 80, function() f:Hide() end)
    f.close:SetPoint("LEFT", f.clr, "RIGHT", 6, 0)
    f:Hide()
    reportFrame = f
  end
  local txt = BuildReportText()
  reportFrame.text = txt
  reportFrame.eb:SetText(txt)
  reportFrame:Show()
  reportFrame.eb:SetFocus()
  reportFrame.eb:HighlightText()
end

ReportBug = function(tag, msg, trace)
  msg = tostring(msg)
  local key = tag .. ":" .. (msg:gsub("%d+", "#"))
  for _, b in ipairs(bugs) do
    if b.key == key then b.count = b.count + 1 UpdateBugButton() return end
  end
  if #bugs >= 15 then table.remove(bugs, 1) end
  bugs[#bugs + 1] = { key = key, tag = tag, msg = msg, trace = trace or "", count = 1 }
  RingPush("오류 [" .. tag .. "] " .. msg)
  UpdateBugButton()
end
KQG = KQG or {}
KQG.ReportBug = ReportBug
KQG.ShowReport = ShowReport

UpdateBugButton = function()
  if not frame or not frame.bBug then return end
  if KQG.HudActive and KQG.HudActive(frame) then   -- (0.41.0) 간단 보기는 머리의 "오류 n"으로 보여 줌
    frame.bBug:Hide()
    dirty = true
    return
  end
  if #bugs > 0 then
    local n = 0
    for _, b in ipairs(bugs) do n = n + b.count end
    frame.bBug.label:SetText("버그 리포트 (" .. n .. ")")
    frame.bBug:Show()
  else
    frame.bBug:Hide()
  end
end

-- (0.41.0) 간단 보기(Hud.lua)에 넘기는 값과 동작. 바뀌는 표는 함수로 읽습니다(새로 만들어지는 표가 있음).
do
  local function GuideToggle()
    db.guideOff = not db.guideOff
    db.guideOn = not db.guideOff
    if not db.guideOff then spfKey, lastWpKey = nil, nil spfNext = 0 end
    dirty = true
    UpdateArrow()
    Refresh()
  end
  Guide.Hud = {
    FONT_R = FONT_R, FONT_B = FONT_B,
    db = function() return db end,
    steps = function() return steps end,
    eval = function() return zoneEval end,
    levelZone = function() return levelZone end,
    curMap = function() return curMap end,
    anchorMap = function() return anchorMap end,
    deferred = function() return planDeferred end,
    locked = function() return (planMode ~= "external") and locked or {} end,
    progress = function() return progress end,
    suggestions = function() return suggestions end,
    elite = function(id) return logElite[id] and true or false end,
    level = function(id) return Q[id] and Q[id][F.LVL] end,
    qname = QName,
    mapname = MapName,
    title = StepTitle,
    where = StepWhere,
    chain = ChainBadge,
    nextLine = NextLine,
    eta = function(g) if g == steps[1] then return SPFEta(g) end end,
    bugCount = function()
      local n = 0
      for _, b in ipairs(bugs) do n = n + b.count end
      return n
    end,
    pin = function(key) pinned = key dirty = true end,
    commitUndo = function()   -- (0.96.0) [되돌리기] (Commit.lua)
      return KQG.CommitUndo and KQG.CommitUndo(function(key) pinned = key dirty = true end, steps) or false
    end,
    toggleGuide = GuideToggle,
    skipStep = PlanSkip,
    refreshQuests = RefreshQuests,
    undo = UndoSkip,
    forceDeferred = ForceDeferred,
    goPrereq = GoPrereq,
    report = ShowReport,
    applyBg = ApplyBg,
    setDirty = function() dirty = true end,
    refresh = function() pcall(Refresh) end,
  }
end

local function BuildFrame()
  local f = CreateFrame("Frame", "KQGFrame", UIParent)
  f:SetWidth(340)
  f:SetHeight(300)
  f:SetFrameStrata("MEDIUM")
  f:SetMovable(true)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(s) s = s or this; s:StartMoving() end)
  f:SetScript("OnDragStop", function(s)
    s = s or this
    s:StopMovingOrSizing()
    local l, t = s:GetLeft(), s:GetTop()
    local ut = UIParent:GetTop()
    if l and t and ut then
      s:ClearAllPoints()
      s:SetPoint("TOPLEFT", UIParent, "TOPLEFT", l, t - ut)
      db.pos = { "TOPLEFT", "TOPLEFT", l, t - ut }
    end
  end)
  if db.pos and db.pos[1] == "TOPLEFT" then
    f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", db.pos[3], db.pos[4])
  else
    f:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -40, -140)
  end

  -- (0.83.0) 바탕·테두리·머리 띠·제목(공통 S.MiniHead)과 구역 카드(S.Panel). 카드 자리는 LayoutFrame이 잡음
  f.head0 = KQG.Skin.MiniHead(f, "상수의 레벨업 가이드!", 14.5)
  f.bg, f.title = f.head0.bg, f.head0.title
  f.curBox = KQG.Skin.Panel(f, true)
  f.boxes = { f.curBox }
  for i = 2, 7 do f.boxes[i] = KQG.Skin.Panel(f) end

  f:HookScript("OnHide", function()
    for _, nm in ipairs({ "KQGGearFrame", "KQGReportFrame" }) do
      local sf = _G[nm]
      if sf and sf.Hide and not sf.acDocked then sf:Hide() end -- (0.76.0) 메인 창 안에 붙은 창은 그대로
    end
  end)
  f.close = IconButton(f, "×", function() f:Hide() end)
  f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -9)
  f.toggle = IconButton(f, "-", function()
    db.min = not db.min
    dirty = true
    Refresh()
  end)
  f.toggle:SetPoint("RIGHT", f.close, "LEFT", -2, 0)
  f.bBug = FlatButton(f, "버그 리포트", 84, false, ShowReport)
  f.bBug:SetHeight(20)
  f.bBug:SetPoint("RIGHT", f.toggle, "LEFT", -6, 0)
  f.bBug:SetKind("danger")
  f.bBug:SetWidth(96)
  f.bBug:Hide()

  f.zone = Muted(f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"))
  f.zone:SetWidth(CW)
  f.zone:SetJustifyH("LEFT")
  f.count = Muted(f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"))
  f.count:SetWidth(CW)
  f.count:SetJustifyH("LEFT")
  f.banner = Dark(f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"))
  f.banner:SetWidth(CW)
  f.banner:SetJustifyH("LEFT")
  f.banner:SetJustifyV("TOP")

  -- 현재 단계 카드
  f.icon = f:CreateTexture(nil, "ARTWORK")
  f.icon:SetWidth(22)
  f.icon:SetHeight(22)
  f.cur1 = Dark(f:CreateFontString(nil, "OVERLAY", "GameFontNormal"), 13, true)
  f.cur1:SetWidth(CW - 28)
  f.cur1:SetJustifyH("LEFT")
  f.cur2 = Muted(f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"), 12)
  f.cur2:SetPoint("TOPLEFT", f.cur1, "BOTTOMLEFT", 0, -3)
  f.cur2:SetWidth(CW - 28)
  f.cur2:SetJustifyH("LEFT")
  f.curA = Dark(f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"), 13, true)
  f.curA:SetPoint("TOPLEFT", f.cur2, "BOTTOMLEFT", 0, -6)
  f.curA:SetWidth(CW - 28)
  f.curA:SetJustifyH("LEFT")
  f.cur3 = Dark(f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"))
  f.cur3:SetPoint("TOPLEFT", f.cur2, "BOTTOMLEFT", 0, -5)
  f.cur3:SetWidth(CW - 28)
  f.cur3:SetJustifyH("LEFT")

  -- 다음 단계 목록
  f.head = Muted(f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"))
  f.head:SetText("진행 예정 순서 (누르면 먼저 하기)")
  f.ntoggle = nil
  local function MakeRow(onclick)
    local row = CreateFrame("Button", nil, f)
    row:SetWidth(CW)
    row:SetHeight(34)
    row.hl = row:CreateTexture(nil, "BACKGROUND")
    row.hl:SetAllPoints()
    local hc = KQG.Skin.T.bg4
    KQG.Skin.Solid(row.hl, hc, 0)
    row:SetScript("OnEnter", function() KQG.Skin.Solid(row.hl, hc, 1) end)
    row:SetScript("OnLeave", function() KQG.Skin.Solid(row.hl, hc, 0) end)
    row.text = Dark(row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"), 12)
    row.text:SetPoint("TOPLEFT", row, "TOPLEFT", 4, -2)
    row.text:SetWidth(CW - 8)
    row.text:SetJustifyH("LEFT")
    pcall(row.text.SetWordWrap, row.text, false)
    row.sub = Muted(row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"))
    row.sub:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -2)
    row.sub:SetWidth(CW - 8)
    row.sub:SetJustifyH("LEFT")
    pcall(row.sub.SetWordWrap, row.sub, false)
    row:SetScript("OnClick", function(s2) onclick(s2 or this) end)
    row:Hide()
    return row
  end
  for i = 1, ROWS do
    rows[i] = MakeRow(function(r)
      if r.step then
        pinned = r.step.key
        dirty = true
      end
    end)
  end
  f.dhead = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.lhead = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  for _, fs in ipairs({ f.head, f.dhead, f.lhead }) do
    SetF(fs, 13, true)
    KQG.Skin.Ink(fs, C_TEXT)
  end
  f.ntoggle = IconButton(f, "-", function()
    db.collapseNext = not db.collapseNext
    dirty = true
    Refresh()
  end)
  f.dtoggle = IconButton(f, "-", function()
    db.collapseDef = not db.collapseDef
    dirty = true
    Refresh()
  end)
  f.ltoggle = IconButton(f, "-", function()
    db.collapseLock = not db.collapseLock
    dirty = true
    Refresh()
  end)
  for i = 1, DROWS do
    drows[i] = MakeRow(function(r)
      if r.qid then ForceDeferred(r.qid) end
    end)
  end
  for i = 1, LROWS do
    lrows[i] = MakeRow(function(r)
      if r.L then GoPrereq(r.L) end
    end)
  end
  -- (0.35.3) 완료 가능 퀘스트 (창 맨 위, 제출 지역별). 누르면 제출 NPC로 경로안내
  f.rhead = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  SetF(f.rhead, 13, true)
  KQG.Skin.Ink(f.rhead, KQG.Skin.T.accentText)
  f.rtoggle = IconButton(f, "-", function()
    db.collapseReady = not db.collapseReady
    dirty = true
    Refresh()
  end)
  f.rrows = {}
  for i = 1, 8 do
    f.rrows[i] = MakeRow(function(r)
      if r.qid and KQG.RouteQuest then KQG.RouteQuest(r.qid) end
    end)
  end

  f.extra = Muted(f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"))
  f.extra:SetWidth(CW)
  f.extra:SetJustifyH("LEFT")
  f.extra:SetJustifyV("TOP")
  for _, fs in ipairs({ f.zone, f.banner, f.cur3, f.extra }) do pcall(fs.SetSpacing, fs, 3) end   -- (0.84.0) 여러 줄 글 줄 간격

  f.bNext = FlatButton(f, "안내 정지", 96, true, function()
    db.guideOff = not db.guideOff
    db.guideOn = not db.guideOff   -- (0.34.5) 다음 접속 때도 이 상태로 시작
    if not db.guideOff then spfKey, lastWpKey = nil, nil spfNext = 0 end
    dirty = true
    UpdateArrow()
    Refresh()
  end)
  f.bSkipStep = FlatButton(f, "단계 건너뛰기", 104, false, PlanSkip)
  f.bDungeon = FlatButton(f, "던전 퀘스트", 100, false, function() if KQG and KQG.DungeonCommand then KQG.DungeonCommand("") end end)
  f.bSkip = FlatButton(f, "건너뛰기", 70, false, SkipCurrent)
  f.bUndo = FlatButton(f, "되돌리기", 70, false, UndoSkip)
  f.bRefresh = FlatButton(f, "퀘스트 갱신", 96, false, RefreshQuests)
  f.bClean = FlatButton(f, "퀘스트 정리", 96, false, function() if KQG and KQG.CleanupOpen then KQG.CleanupOpen() end end)
  f.bGear = FlatButton(f, "추천 장비 습득 퀘스트", 200, false, function() if KQG and KQG.ToggleGear then KQG.ToggleGear() end end)
  f.bParty = FlatButton(f, "파티", 106, false, function() if KQG and KQG.ToggleParty then KQG.ToggleParty() end end)
  -- (0.30.0) 추천 퀘스트 관리 창 (Recommend.lua)
  f.bRecommend = FlatButton(f, "추천 퀘스트 관리", CW - 58, false, function() if KQG and KQG.RecommendToggle then KQG.RecommendToggle() end end)
  -- (0.41.0) 간단 보기로 돌아가기
  f.bSimple = FlatButton(f, "간단히", 52, false, function()
    db.view = nil
    dirty = true
    Refresh()
  end)
  f.tlabel = Muted(f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"))
  f.tlabel:SetText("투명도 " .. (db.transp or 0) .. "%")
  pcall(function()
    local sl = CreateFrame("Slider", nil, f)
    sl:SetOrientation("HORIZONTAL")
    sl:SetWidth(220)
    sl:SetHeight(16)
    sl:SetMinMaxValues(0, 100)
    sl:SetValueStep(5)
    local tr = sl:CreateTexture(nil, "BACKGROUND")
    tr:SetPoint("LEFT", sl, "LEFT", 0, 0)
    tr:SetPoint("RIGHT", sl, "RIGHT", 0, 0)
    tr:SetHeight(4)
    KQG.Skin.Solid(tr, KQG.Skin.T.bg4, 1)
    local th = sl:CreateTexture(nil, "OVERLAY")
    th:SetWidth(8)
    th:SetHeight(16)
    KQG.Skin.Solid(th, KQG.Skin.T.accent, 1)
    sl:SetThumbTexture(th)
    sl:SetValue(db.transp or 0)
    sl:SetScript("OnValueChanged", function(s2, v)
      v = v or arg1
      if not v then return end
      db.transp = math.floor(v / 5 + 0.5) * 5
      f.tlabel:SetText("투명도 " .. db.transp .. "%")
      ApplyBg()
    end)
    f.slider = sl
  end)

  f:SetScript("OnShow", function() dirty = true end)
  frame = f
  ApplyBg()
end

-- 미니맵 버튼 ---------------------------------------------------------------------

local mmBtn
local atan2 = math.atan2 or math.atan

local function UpdateMinimapPos()
  if not mmBtn then return end
  local angle = math.rad(db.mmAngle or 160)
  mmBtn:ClearAllPoints()
  local radius = (Minimap:GetWidth() / 2) + 5
  mmBtn:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function BuildMinimapButton()
  local b = CreateFrame("Button", "KQGMinimapButton", Minimap)
  b:SetWidth(31)
  b:SetHeight(31)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  pcall(b.RegisterForClicks, b, "LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")

  local icon = b:CreateTexture(nil, "BACKGROUND")
  icon:SetWidth(20)
  icon:SetHeight(20)
  icon:SetTexture("Interface\\GossipFrame\\AvailableQuestIcon")
  icon:SetPoint("CENTER", b, "CENTER", 0, 1)

  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetWidth(53)
  border:SetHeight(53)
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  b:SetScript("OnClick", function(_, btn)
    btn = btn or arg1
    if btn == "RightButton" then
      db.arrow = not db.arrow
      Print("화살표 " .. (db.arrow and "켜짐" or "꺼짐"))
      return
    end
    if frame:IsShown() then frame:Hide() else frame:Show() end
  end)
  b:SetScript("OnDragStart", function(f) f = f or this; f.dragging = true; GameTooltip:Hide() end)
  b:SetScript("OnDragStop", function(f) f = f or this; f.dragging = false end)
  b:SetScript("OnUpdate", function(f)
    f = f or this
    if not f.dragging then return end
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    db.mmAngle = math.deg(atan2(cy / scale - my, cx / scale - mx))
    UpdateMinimapPos()
  end)
  b:SetScript("OnEnter", function(f)
    f = f or this
    GameTooltip:SetOwner(f, "ANCHOR_LEFT")
    GameTooltip:ClearLines()
    GameTooltip:AddLine("상수의 레벨업 가이드!", 1, 1, 1)
    GameTooltip:AddLine("왼쪽 클릭: 창 열기/닫기", 0.8, 0.8, 0.8)
    GameTooltip:AddLine("오른쪽 클릭: 화살표 켜기/끄기", 0.8, 0.8, 0.8)
    GameTooltip:AddLine("드래그: 아이콘 위치 이동", 0.8, 0.8, 0.8)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)

  mmBtn = b
  UpdateMinimapPos()
  if db.mmHide then b:Hide() else b:Show() end
end

-- 이벤트 / 구동 ---------------------------------------------------------------------

local ev = CreateFrame("Frame")
local tick = 0
local lastStepKey = nil
ev:SetScript("OnUpdate", function(_, el)
  el = el or arg1 or 0
  if not db then return end
  tick = tick + el
  if tick < 0.3 then return end
  tick = 0
  local now = GetTime and GetTime() or 0
  if dirty and now - lastCompute >= 1 then
    if not Guard("계산", Compute) then dirty = false end
    Guard("표시", Refresh)
    local g1 = steps[1]
    local k1 = g1 and g1.key or false
    if k1 ~= lastStepKey then
      lastStepKey = k1
      if g1 then RingPush("1단계: " .. tostring(g1.kind) .. " " .. tostring(g1.key)) end
    end
  end
  Guard("화살표", UpdateArrow)
end)

local function MarkDirty() dirty = true end
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS",
  "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_LEVEL_UP", "PLAYER_LOGIN" }) do
  pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, e)
  e = e or event
  if e == "PLAYER_ENTERING_WORLD" or e == "ZONE_CHANGED_NEW_AREA" then
    zoneChangeAt = GetTime and GetTime() or 0
    spfNext = 0
  end
  if e == "PLAYER_LOGIN" then
    KQGDB = KQGDB or {}
    db = KQGDB
    db.skipped = db.skipped or {}
    -- 파티 모드는 접속할 때마다 꺼짐으로 시작합니다.
    -- (0.34.5) 안내는 마지막으로 [안내 시작]/[안내 정지] 버튼을 누른 상태를 기억합니다(db.guideOn, 없으면 정지).
    -- 파티 모드·경로안내가 잠깐 켠 안내는 기억하지 않습니다.
    db.guideOff = not db.guideOn
    db.partyMode = false
    db.partyQuest = false
    if db.arrow == nil then db.arrow = true end
    InitPlayer()
    if KQG.InjectFound then pcall(KQG.InjectFound) end
    BuildIndex()
    BuildFrame()
    BuildArrow()
    BuildMinimapButton()
    UpdateBugButton()
    -- (0.46.1) 접속할 때마다 뜨던 "로드됨" 안내는 뺌(업데이트·문제가 있을 때만 알림, 2026-11-29 사용자 결정)
    frame:Show()
  end
  Guide.src = e   -- (0.95.1) 진행 기록 g 줄 src
  dirty = true
end)

-- NPC 대화창에 계획된 퀘스트가 없으면 "수락 불가"로 보고 건너뜁니다 (되돌리기: /kqg back 또는 reset)
-- (0.38.1) 게임이 보여 준 퀘스트 제목 목록, 퀘스트 번호 표, 목록을 읽었는지(known)를 돌려줍니다.
--   비밀값 제목·번호는 비교하지 않고 버립니다. 어느 API로도 읽지 못했으면 known = false(건너뛰지 않음).
local function OfferedTitles()
  local t, ids, known = {}, {}, false
  if C_GossipInfo and C_GossipInfo.GetAvailableQuests then
    local ok, list = pcall(C_GossipInfo.GetAvailableQuests)
    if ok and type(list) == "table" then
      known = true
      for _, q in ipairs(list) do
        if type(q) == "table" then
          local tt, qid = q.title, q.questID
          if type(tt) == "string" and not Guide.Secret(tt) then t[#t + 1] = tt end
          if type(qid) == "number" and not Guide.Secret(qid) then ids[qid] = true end
        end
      end
    end
  end
  if GetNumAvailableQuests and GetAvailableTitle then
    local ok, n = pcall(GetNumAvailableQuests)
    if ok and type(n) == "number" and not Guide.Secret(n) then
      known = true
      for i = 1, n do
        local ok2, tt = pcall(GetAvailableTitle, i)
        if ok2 and type(tt) == "string" and not Guide.Secret(tt) then t[#t + 1] = tt end
      end
    end
  end
  return t, ids, known
end

-- (0.38.1) 게임 대화창이 이 퀘스트를 보여 주는지. 예전에는 "이름 (Lv5)"(QName)를 제목에서 찾아서
-- 항상 못 찾았고, 실제로 주는 퀘스트도 건너뛰었습니다. 번호 → 자료 이름 → 게임 제목 순서로 맞춥니다.
function Guide.Offered(id, titles, ids)
  if ids[id] then return true end
  local names = {}
  local r = Q[id]
  if r and type(r[F.NAME]) == "string" and r[F.NAME] ~= "" then names[#names + 1] = r[F.NAME] end
  if C_QuestLog and C_QuestLog.GetTitleForQuestID then
    local ok, gt = pcall(C_QuestLog.GetTitleForQuestID, id)
    if ok and type(gt) == "string" and gt ~= "" and not Guide.Secret(gt) then names[#names + 1] = gt end
  end
  for _, nm in ipairs(names) do
    for _, tt in ipairs(titles) do
      if tt == nm or string.find(tt, nm, 1, true) then return true end
    end
  end
  return false
end

local npcFrame = CreateFrame("Frame")
for _, e in ipairs({ "GOSSIP_SHOW", "QUEST_GREETING" }) do pcall(npcFrame.RegisterEvent, npcFrame, e) end
npcFrame:SetScript("OnEvent", function()
  if not db then return end
  local okn, npcName = pcall(UnitName, "npc")
  -- (0.38.1) 비밀값 NPC 이름은 비교(==)만 해도 오류가 나므로 건너뜀 (BugGrabber 기록)
  if not okn or type(npcName) ~= "string" or Guide.Secret(npcName) or npcName == "" then return end
  local titles, ids, known = OfferedTitles()
  if not known then return end
  KQG.autoSkip = KQG.autoSkip or {}   -- (0.57.1)
  local level = UnitLevel("player") or 1
  local marked, ids2 = {}, {}
  for i = 1, math.min(#steps, 8) do
    local g = steps[i]
    if g and g.kind == "accept" and g.loc and g.loc[6] == npcName then
      for _, id in ipairs(g.quests) do
        -- 회색 퀘스트는 게임 설정(낮은 레벨 퀘스트 표시)에 따라 대화창에 안 나올 수 있어 건너뛰지 않음
        local gray = Q[id] and IsGrayLevel(Q[id][F.LVL], level)
        -- (0.63.0) 선행이 아직 안 끝난 퀘스트도 건너뛰지 않음: 같은 NPC에게 선행을 먼저 제출하면 그때 나옵니다
        --          (예전에는 제출 직전에 대화창을 열면 다음 퀘스트가 이번 접속 동안 빠졌음, 점검 보고서 B-5 92749)
        local waitPre = Q[id] and #PrereqUnmet(Q[id]) > 0
        if not gray and not waitPre and not inLog[id] and not db.skipped[id] and not KQG.autoSkip[id] and not Guide.Offered(id, titles, ids) then
          -- (0.57.1) 저장하지 않고 이번 접속 동안만 (KQGDB는 계정 공통이라 다른 캐릭터에서도 영구히 빠졌음)
          KQG.autoSkip[id] = true
          marked[#marked + 1] = QName(id)
          ids2[#ids2 + 1] = id
        end
      end
    end
  end
  if #marked > 0 then
    lastSkip = ids2   -- (0.38.1) /kqg back 으로 이번 것만 되돌림 (예전에는 비워서 되돌릴 수 없었음)
    if KQG.Trace and KQG.Trace.Skip then pcall(KQG.Trace.Skip, ids2, "notoffered") end   -- (0.58.0) 진행 기록: NPC는 있는데 퀘스트가 없음
    Print(npcName .. "에게 [" .. table.concat(marked, ", ") .. "] 수락 항목이 없어 이번 접속 동안 건너뜁니다. (되돌리기: /kqg back)")
    pinned = nil
    dirty = true
  end
end)

KQG = KQG or {}
KQG.Q = Q
-- (0.57.1) 대화창에 안 보여 자동으로 건너뛴 퀘스트 (저장 안 함, 이번 접속 동안만). 직접 건너뛴 것은 db.skipped
KQG.autoSkip = KQG.autoSkip or {}
-- (0.31.1) 안내 제외 (BlockData.lua가 KQG_DATA[번호].bl 에 붙인 표시)
--   "x" = 받을 수 없는 퀘스트(게임에 없음·중복·다른 확장팩 전용 등): 안내하지 않음
--   "e" = 축제 퀘스트: Questie가 "지금 열린 축제 퀘스트"로 본 것만 안내 (Questie가 없으면 안내하지 않음)
--   이미 퀘스트 목록에 있으면 그대로 안내합니다.
KQG.EventActive = function(id)
  local QL = rawget(_G, "QuestieLoader")
  if type(QL) ~= "table" or type(QL.ImportModule) ~= "function" then return false end
  local ok, ev = pcall(QL.ImportModule, QL, "QuestieEvent")
  local act = ok and type(ev) == "table" and ev.activeQuests
  return type(act) == "table" and act[id] == true
end
KQG.Hidden = function(id)
  local r = Q[id]
  local b = r and r.bl
  if not b or inLog[id] then return false end
  if b == "e" then return not KQG.EventActive(id) end
  return true
end
KQG.F = { NAME = F.NAME, LVL = F.LVL, MIN = F.MIN, RACES = F.RACES, CLASSES = F.CLASSES, PREG = F.PREG, PRES = F.PRES,
  EXCL = F.EXCL, NEXT = F.NEXT, ZONE = F.ZONE, START = F.START, END = F.END, TEXT = F.TEXT, FLAGS = F.FLAGS,
  PARENT = F.PARENT, MAXLVL = F.MAXLVL, BCFOR = F.BCFOR, BCS = F.BCS }
KQG.DB = function() return db end
KQG.IsDone = function(id) return IsDone(id) end
KQG.InLog = function(id) return inLog[id] and true or false end
KQG.LogSet = function() return inLog end
KQG.LogIndex = function(id) return logIndex[id] end
KQG.LogComplete = function(id) return logComplete[id] and true or false end
KQG.UiMapOf = UiMapOf
KQG.MapName = MapName
KQG.Measure = Measure
KQG.Bit = Bit
KQG.Faction = function() return playerFaction end
KQG.RaceBit = function() return playerRaceBit end
KQG.ClassBit = function() return playerClassBit end
KQG.Print = Print
KQG.ReadLog = function() ReadLog() end
KQG.MarkDirty = function() Guide.src = Guide.src or "mark" dirty = true end   -- (0.55.0) ObjState.lua 목표 이벤트
-- (0.95.1) 같은 계열 퀘스트 (Guide.SiblingHeld). 처음 본 퀘스트는 진행 기록 h 줄(q, by=들고 있는 퀘스트)
-- (0.97.0) 레벨링 엔진(LevelEngine.lua)이 읽는 공개 함수: 받을 수 있는지·지역별 퀘스트·대륙 지도인지 (상태는 이 파일이 판단)
KQG.Avail = function(id, level) return Avail(id, level) end
-- (0.99.2) 레벨링 엔진 연계: 선행 조건만 못 채웠고, 못 채운 선행이 모두 set(이번에 할 퀘스트)에 있으면 true
KQG.ChainOpen = function(id, level, set)
  if not Basic(id, level) then return false end
  local r = Q[id]
  local wait = false
  if r[F.PREG] then   -- 모두 끝내야 하는 선행
    for _, p in ipairs(r[F.PREG]) do
      if not DoneC(p) then
        if not set[p] then return false end
        wait = true
      end
    end
  end
  if r[F.PRES] then   -- 하나만 끝내면 되는 선행
    local done, inSet = false, false
    for _, p in ipairs(r[F.PRES]) do
      if DoneC(p) then done = true elseif set[p] then inSet = true end
    end
    if not done then
      if not inSet then return false end
      wait = true
    end
  end
  return wait   -- 선행이 없거나 다 끝났으면 false(이미 받을 수 있는 퀘스트는 Avail 쪽에서 셈)
end

KQG.ByMap = function(m) return byMap[m] end
KQG.IsContinent = function(m) return Guide.IsContinent(m) end
KQG.SiblingHeld = function(id)
  local held = Guide.SiblingHeld(id)
  if held and not Guide.sibTold[id] then
    Guide.sibTold[id] = true
    if KQG.Trace and KQG.Trace.Add then pcall(KQG.Trace.Add, { k = "h", q = id, by = held }, true) end
  end
  return held
end
KQG.Family = function(id) return Guide.Family(id) end
KQG.FamilyReset = function() Guide.famKey, Guide.famOf = nil, nil end
-- (0.95.1) 진행 기록 g 줄: 이번 계산을 부른 이벤트(src)와 맨 앞 단계를 정한 단계(rule)
KQG.GuideWhy = function() return Guide.lastSrc, Guide.rule end
KQG.RebuildIndex = function() doneCache = {} BuildIndex() dirty = true end
-- 회색·연계 판정 (Cleanup.lua에서 씀)
KQG.GrayRange = function() return GrayRange() end
KQG.IsGrayLevel = IsGrayLevel
KQG.ChainHas = ChainHas
KQG.ChainLeadsToFit = ChainLeadsToFit
KQG.QName = function(id) return QName(id) end
KQG.SetForced = function(g)
  forced = g
  if g and db.guideOff then db.guideOff = false spfKey, lastWpKey = nil, nil spfNext = 0 pcall(Refresh) end
  if Guide.forcedWp then Guide.ClearForcedWp() end
  -- (0.65.0) SPF를 쓰면 게임 지도 핀을 꽂지 않음(평소 단계와 같음). SPF는 추적 핀을 따라 자기 여정을 만들어서,
  --   그 여정은 길잡이 것이 아니라 [안내 취소] 뒤에도 남고 길잡이가 덮어쓰지도 못했습니다.
  if g and not db.guideOff and not (SPFApi() and db.spf ~= false) then
    SetWaypoint(g)
    if db.waypoint ~= false and g.map and g.loc and type(g.loc[4]) == "number" and type(g.loc[5]) == "number" then
      Guide.forcedWp = { g.map, g.loc[4] / 100, g.loc[5] / 100 }
    end
  end
  pcall(UpdateArrow)
end
KQG.GetForced = function() return forced end
-- (0.65.0) 특별 안내 취소 (ForcedBar.lua [안내 취소]): 특별 안내만 지우고 평소 동선 안내로 돌아감.
--   경로 안내(Route.lua)였으면 그쪽 정리(시작 때 켠 평소 안내를 원래대로)도 같이. 단계 계산(Compute)은 건드리지 않음
KQG.CancelForced = function()
  if not forced then return false end
  if KQG.RouteCancel then pcall(KQG.RouteCancel) end
  forced = nil
  spfKey, lastWpKey = nil, nil
  spfNext = 0
  dirty = true
  pcall(UpdateArrow)
  return true
end
-- 퀘스트를 건너뛰기 목록에 넣기 (NPC가 퀘스트를 주지 않을 때). 되돌리기: /kqg back
KQG.SkipQuests = function(ids)
  local names = {}
  lastSkip = {}
  for _, id in ipairs(ids or {}) do
    if not db.skipped[id] then
      db.skipped[id] = true
      lastSkip[#lastSkip + 1] = id
      names[#names + 1] = QName(id)
    end
  end
  if #names > 0 then
    Print("[" .. table.concat(names, ", ") .. "] 건너뜀. (되돌리기: /kqg back)")
    if KQG.Trace and KQG.Trace.Skip then pcall(KQG.Trace.Skip, lastSkip, "nodialog") end   -- (0.58.0) 진행 기록: 대화창이 열리지 않음
    pinned = nil
    dirty = true
  end
end
KQG.Compute = function() dirty = true Compute() end
KQG.Steps = function() return steps end
KQG.StepsRaw = function() return steps end
KQG.ActionText = ActionText
KQG.ChainBadge = ChainBadge
KQG.NextChain = NextChain   -- (0.35.3) 완료 가능 목록의 [연계] 표시
KQG.SetAnchor = function(map, why)
  if map then anchorMap = map; Guide.anchorWhy = (type(why) == "string") and why or "set" end
  db.planTarget = nil
  prevSteps = {}
  spfKey, lastWpKey = nil, nil
  spfNext = 0
  dirty = true
end
KQG.GetAnchor = function() return anchorMap, Guide.anchorWhy end   -- (0.63.0) 바뀐 이유도 돌려줌
KQG.GuideSet = function(off)
  db.guideOff = off and true or false
  if not db.guideOff then spfKey, lastWpKey = nil, nil spfNext = 0 end
  dirty = true
  pcall(UpdateArrow)
  pcall(Refresh)
end
KQG.GuideIsOff = function() return db.guideOff and true or false end
KQG.StepQuestOrder = function()
  local out, seen = {}, {}
  for _, g in ipairs(steps or {}) do
    if g.kind == "doing" or g.kind == "turnin" or g.kind == "accept" then
      for _, qid in ipairs(g.quests or {}) do
        if not seen[qid] then seen[qid] = true out[#out + 1] = qid end
      end
    end
  end
  return out
end
KQG.PlanCommand = PlanCommand
-- (0.33.0) 파티: 친구에게만 있고 나는 선행이 없어 받을 수 없는 퀘스트의 선행 사슬 (없으면 nil)
KQG.PrereqChain = function(id)
  local r = Q[id]
  if not r or inLog[id] or DoneC(id) or #PrereqUnmet(r) == 0 then return nil end
  local ch = Backchain(id, UnitLevel("player") or 1, 0)
  if ch and #ch > 1 then return ch end
  return nil
end

-- 비행경로 정보 수집: 비행 조련사 지도를 열 때 발견한 비행경로를 기록합니다. (안내에는 아직 쓰지 않음)
local taxiFrame = CreateFrame("Frame")
pcall(taxiFrame.RegisterEvent, taxiFrame, "TAXIMAP_OPENED")
taxiFrame:SetScript("OnEvent", function()
  pcall(function()
    if not db or not NumTaxiNodes then return end
    db.taxi = db.taxi or {}
    for i = 1, NumTaxiNodes() do
      local nm = TaxiNodeName(i)
      local ty = TaxiNodeGetType(i)
      if nm and ty then db.taxi[nm] = ty end
    end
  end)
end)

SLASH_KQG1 = "/kqg"
SlashCmdList["KQG"] = function(msg)
  if not db then return end
  msg = msg or ""
  if msg == "skip" then SkipCurrent()
  elseif msg == "back" then UndoSkip()
  elseif msg == "refresh" then RefreshQuests()
  elseif msg == "arrow" then
    db.arrow = not db.arrow
    Print("화살표 " .. (db.arrow and "켜짐" or "꺼짐"))
  elseif msg == "why" then
    local n = 0
    for qid in pairs(inLog) do
      if logComplete[qid] then
        n = n + 1
        local r = Q[qid]
        local cm, cx, cy = ClientTurnPoint(qid, curMap)
        Print("완료 " .. qid .. " " .. QName(qid) .. " / 데이터 " .. (r and "있음" or "없음") .. " / 제출NPC " .. tostring(r and r[F.END] and r[F.END][6])
          .. " / 게임위치 " .. (cm and string.format("%d (%.0f,%.0f)", cm, cx, cy) or "없음"))
      end
    end
    Print("완료(제출 가능) 퀘스트 " .. n .. "개 / 현재 지도 " .. tostring(curMap))
  elseif msg == "자동기준" or msg == "auto anchor" then
    db.autoAnchor = (db.autoAnchor == false)
    Print("추천 지역에 도착하면 기준 지역 자동 전환 " .. (db.autoAnchor ~= false and "켜짐" or "꺼짐")
      .. " (꺼져 있으면 갱신 버튼으로 바꿉니다)")
  elseif msg == "동선" or msg == "동선 새" or msg == "동선 예전" or msg == "route" or msg == "route new" or msg == "route classic" then
    -- (0.39.0) 한 동선 계획(Planner.lua) / 예전 방식
    if msg == "동선 예전" or msg == "route classic" then db.routeMode = "classic"
    elseif msg == "동선 새" or msg == "route new" then db.routeMode = nil end
    if KQG.Planner then KQG.Planner.last = nil KQG.Planner.pick = {} end
    dirty = true
    Print("동선 계획: " .. (db.routeMode == "classic" and "예전 방식 (수락 NPC를 먼저 돌고 목표)" or "한 동선 (수락·목표·제출을 한 경로로)")
      .. "  바꾸기: /kqg 동선 새 · /kqg 동선 예전")
  elseif msg == "보기" or msg == "보기 간단" or msg == "보기 자세히" or msg == "view" or msg == "view simple" or msg == "view full" then
    -- (0.41.0) 간단 보기 / 자세히 보기(예전 화면)
    if msg == "보기 간단" or msg == "view simple" then db.view = nil
    elseif msg == "보기 자세히" or msg == "view full" then db.view = "full"
    else db.view = (db.view ~= "full") and "full" or nil end
    dirty = true
    pcall(Refresh)
    Print("안내 창: " .. (db.view == "full" and "자세히 보기 (예전 화면)" or "간단 보기") .. "  바꾸기: /kqg 보기 간단 · /kqg 보기 자세히")
  elseif msg == "미리받기" or msg == "prepick" then
    db.prepick = (db.prepick == false)
    dirty = true
    Print("다음 지역 퀘스트의 선행·안내 퀘스트를 떠나기 전에 받도록 안내 " .. (db.prepick ~= false and "켜짐" or "꺼짐"))
  elseif msg == "min" then
    db.min = not db.min
    dirty = true
    Print("창 최소화 " .. (db.min and "켜짐" or "꺼짐"))
  elseif msg == "spf" then
    db.spf = (db.spf == false)
    spfKey = nil
    if db.spf == false then SPFCancel() end
    Print("Shortest Path Forever 연동 " .. (db.spf == false and "꺼짐" or (SPFApi() and "켜짐" or "켜짐 (SPF 미설치)")))
  elseif msg == "waypoint" then
    db.waypoint = (db.waypoint == false)
    lastWpKey = nil
    Print("지도 핀(목표 위치 표시) " .. (db.waypoint and "켜짐" or "꺼짐"))
  elseif msg == "gray" or msg == "회색" then
    db.hideGray = not Hide_Gray()
    dirty = true
    local gr, src = GrayRange()
    Print("회색(너무 낮은 레벨) 퀘스트 숨김 " .. (Hide_Gray() and "켜짐" or "꺼짐")
      .. string.format(" (회색 기준: 내 레벨보다 %d레벨 넘게 낮음, 출처: %s)", gr, tostring(src)))
  elseif msg == "gray chain" or msg == "회색 연계" then
    db.grayChain = (db.grayChain == false)
    chainCache = {}
    dirty = true
    Print("회색 퀘스트라도 연계가 이어지면 안내 " .. (db.grayChain ~= false and "켜짐" or "꺼짐"))
  elseif msg == "정리" or msg == "clean" then
    if KQG.CleanupOpen then KQG.CleanupOpen() end
  elseif msg == "정리 버튼 위치" or msg == "clean button reset" then
    if KQG.CleanupResetLogButton then KQG.CleanupResetLogButton() end
  elseif msg == "정리 버튼" or msg == "clean button" then
    if KQG.CleanupToggleLogButton then KQG.CleanupToggleLogButton() end
  elseif msg == "minimap" then
    db.mmHide = not db.mmHide
    if mmBtn then if db.mmHide then mmBtn:Hide() else mmBtn:Show() end end
    Print("미니맵 아이콘 " .. (db.mmHide and "숨김" or "표시"))
  elseif string.sub(msg, 1, 4) == "plan" then
    PlanCommand(string.sub(msg, 6))
  elseif string.sub(msg, 1, 4) == "gear" then
    if KQG.GearCommand then KQG.GearCommand(string.sub(msg, 6)) end
  elseif msg == "범위" or msg == "area" or string.sub(msg, 1, 7) == "범위 " or string.sub(msg, 1, 5) == "area " then
    if KQG.AreaCommand then KQG.AreaCommand(msg:match("^%S+%s+(.*)$") or "") end
  elseif msg == "reset" then
    db.skipped = {}
    KQG.autoSkip = {}   -- (0.57.1)
    if KQG.Trace and KQG.Trace.ForgetSkip then pcall(KQG.Trace.ForgetSkip, "all") end   -- (0.63.2)
    pinned = nil
    dirty = true
    Print("건너뛴 퀘스트를 모두 되돌렸습니다.")
  elseif msg == "report" then
    ShowReport()
  elseif msg == "arrive" then
    db.arriveNotice = (db.arriveNotice == false)
    Print("수락 지점 도착 안내 " .. (db.arriveNotice == false and "꺼짐" or "켜짐"))
  elseif msg:match("^%S+") == "아이콘" or msg:match("^%S+") == "icon" then
    if KQG.StarterCommand then KQG.StarterCommand(msg:match("^%S+%s+(.*)$") or "") end
  elseif msg == "아이템" or msg == "items" then
    if KQG.ItemCleanOpen then KQG.ItemCleanOpen() end
  elseif string.sub(msg, 1, 4) == "item" then
    if KQG.ItemCommand then KQG.ItemCommand(string.sub(msg, 6)) end
  elseif string.sub(msg, 1, 3) == "npc" then
    if KQG.NpcCommand then KQG.NpcCommand(string.sub(msg, 5)) end
  elseif msg == "party" or string.sub(msg, 1, 6) == "party " then
    if KQG.PartyCommand then KQG.PartyCommand(string.sub(msg, 7)) end
  elseif msg == "던전" or msg == "dungeon" or string.sub(msg, 1, 7) == "dungeon" then
    if KQG.DungeonCommand then KQG.DungeonCommand(msg:match("^%S+%s+(.*)$") or "") end
  elseif msg == "추천" or msg == "recommend" or msg:sub(1, 7) == "추천 " or msg:sub(1, 10) == "recommend " then
    -- (0.93.0) /kqg 추천 [진단|알림] → Recommend.lua KQG.RecommendCommand
    if KQG.RecommendCommand then KQG.RecommendCommand((msg:gsub("^%S+%s*", "")))
    elseif KQG.RecommendToggle then KQG.RecommendToggle() end
  elseif msg == "레벨링" or msg == "level" or msg:sub(1, 10) == "레벨링 " or msg:sub(1, 6) == "level " then
    -- (0.97.0) /kqg 레벨링 [진단|끔|켬|머물기|위험 …] → LevelEngine.lua. (0.98.0) 빈 /kqg 레벨링 = 모험 › 레벨링 페이지
    if KQG.LevelCommand then KQG.LevelCommand((msg:gsub("^%S+%s*", ""))) end
  elseif msg == "기록" or msg == "journal" then
    if KQG.JournalCommand then KQG.JournalCommand() end
  elseif msg == "수집" or msg == "found" then
    if KQG.FoundCommand then KQG.FoundCommand() end
  elseif msg == "책" or msg == "book" or string.sub(msg, 1, 4) == "책 " or string.sub(msg, 1, 5) == "book " then
    if KQG.BookCommand then KQG.BookCommand(msg:match("^%S+%s+(.*)$") or "") end
  elseif msg == "debug" then
    db.debug = not db.debug
    local n = 0
    for _ in pairs(Q) do n = n + 1 end
    Print("디버그 " .. (db.debug and "켜짐" or "꺼짐") .. " / 퀘스트 데이터 " .. n .. "개 / 현재 지도 " .. tostring(curMap)
      .. " / 단계 " .. #steps .. " / 진행 중 " .. #progress .. " / 이동추천 " .. tostring(levelZone) .. " / 평가 " .. tostring(zoneEval.text) .. " 점수 " .. string.format("%.1f", zoneEval.score or 0) .. " / 잠긴 안내 " .. #locked)
    for i = 1, math.min(6, #steps) do
      local g = steps[i]
      Print(i .. ". " .. g.kind .. " 점수 " .. string.format("%.0f", g.score or 0) .. " 지도 " .. tostring(g.map) .. " " .. QName(g.quests[1]) .. " (" .. (g.loc[6] or "?") .. ")")
    end
    for i = 1, math.min(3, #zoneRank) do
      Print("지역순위 " .. i .. ": " .. MapName(zoneRank[i].map) .. " " .. string.format("%.1f", zoneRank[i].score))
    end
    -- (0.29.0) 미리 받기 후보
    local pn = 0
    for qid, pp in pairs(Guide.prepick) do
      pn = pn + 1
      if pn <= 5 then
        Print("미리 받기: " .. QName(qid) .. " -> " .. MapName(pp.map) .. " " .. QName(pp.target) .. (pp.why == "bc" and " (안내 퀘스트)" or " (선행)"))
      end
    end
    Print("미리 받기 후보 " .. pn .. "개" .. (db.prepick == false and " (꺼짐: /kqg 미리받기)" or ""))
    -- (0.39.0) 동선 계획과 계산 시간
    local ps = KQG.Planner and KQG.Planner.stats
    local HOW = { new = "새로 계산", kept = "지난 순서 유지", better = "더 짧은 길로 바꿈", stray = "경로를 벗어나 다시 계산" }
    Print("동선: " .. (db.routeMode == "classic" and "예전 방식" or "한 동선")
      .. (ps and (" / 지점 " .. ps.nodes .. "개 / 거리 약 " .. string.format("%.0f", ps.cost) .. "야드 / " .. (HOW[ps.how] or tostring(ps.how))) or "")
      .. (Guide.computeMs and string.format(" / 계산 %.1fms", Guide.computeMs) or ""))
    if KQG.ActiveDebug then pcall(KQG.ActiveDebug) end
    if KQG.FlowDebug then pcall(KQG.FlowDebug) end
  elseif KQG.WhyCommand and KQG.WhyCommand(msg) then
    -- (0.67.0) /kqg 왜 [n] · 이유 [n] (Why.lua)
  elseif KQG.ClassCommand and KQG.ClassCommand(msg) then
    -- (0.63.0) /kqg 직업 [번호·보류 번호·되돌리기] (ClassQuest.lua)
  elseif KQG.CommitCommand and KQG.CommitCommand(msg, function(key) pinned = key dirty = true end, steps) then
    -- (0.96.0) /kqg 되돌리기 · 약속 (Commit.lua)
  elseif KQG.ActiveCommand and KQG.ActiveCommand(msg) then
    -- (0.56.0) /kqg 고정 · 고정 해제 (Active.lua)
  elseif KQG.FlowCommand and KQG.FlowCommand(msg) then
    -- (0.50.0) /kqg 자동수락 · 따로 · 잠금 (Flow.lua)
  elseif KQG.TraceCommand and KQG.TraceCommand(msg) then
    -- (0.57.0) /kqg 동선기록 [끄기·켜기·지우기] (Trace.lua)
  else
    if frame:IsShown() then frame:Hide() else frame:Show() end
  end
end
