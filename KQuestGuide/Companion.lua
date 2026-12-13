---------------------------------------------------------------------------
-- (0.59.0) 아제로스 비서 코어(AzerothCompanion)에 "연결"만 합니다.
--   · 코어가 없으면 아무것도 하지 않습니다. 길잡이는 지금처럼 혼자 동작합니다.
--   · 코어가 있으면: 모듈 "KQuestGuide"(주축, 끌 수 없음 toggle = false), /비서 상태 줄(지금 안내 단계),
--     읽기 전용 서비스 "Quest"(지금 단계·다음 단계 복사본, 퀘스트 이름)
--   · (0.64.0) Quest 서비스에 ClassQuests·Recommended·Dungeons(직업 퀘스트·추천 퀘스트·지금 레벨 던전 복사본)를 추가만 함.
--     길잡이 창들의 판정을 읽기만 하고, 부를 때만 계산(10초 기억). 서비스 version은 1 그대로
--   · (0.66.0) /비서 상태 줄에 시간당 경험치·다음 레벨까지 남은 시간(Journal.lua KQG.XPNote) 한 줄을 붙임
--   · (0.66.1) Quest 서비스에 XP()(시간당 경험치·다음 레벨까지 복사본)를 추가만 함. 상황 비서 한 줄 띠가 읽음
--   · (0.66.2) Quest 서비스에 Levels()(레벨 구간 기록 복사본)를 추가만 함. 성장 비서 [레벨] 탭이 읽음
--   · 안내 흐름(Compute·단계·화살표·SPF·자동 수락)은 바꾸지 않습니다. KQG.Steps()의 결과를 읽기만 합니다.
--   · 끄기는 아직 지원하지 않습니다(길잡이 전체를 쉬게 하는 일은 따로 단계로). 그래서 코어 설정 창에 [항상]으로 보입니다.
--   · (0.71.0) 주축이라 계속 [항상](2026-12-11 사용자 결정). 대신 비서 창 카드에 [안내 정지]/[안내 시작] 단추(코어 0.2.1 action)를
--     붙입니다. 길잡이 창의 같은 단추와 똑같이 db.guideOn(다음 접속 때 기억)을 맞추고 KQG.GuideSet을 부릅니다(새 동작 없음).
--   · 코어는 PLAYER_LOGIN 때 찾습니다. 코어가 OptionalDeps로 KQuestGuide를 두고 있어서 반대 방향 OptionalDeps는 넣지 않습니다.
--   · 새 전역·새 저장 칸은 만들지 않습니다. 모든 코어 호출은 pcall.
---------------------------------------------------------------------------
local K = KQG
if type(K) ~= "table" then return end

local MODULE_ID = "KQuestGuide"
local KIND_KO = { accept = "수락", turnin = "제출", doing = "수행", travel = "이동" }
local MAX_STEPS = 12

local function core()
  local ac = rawget(_G, "AzerothCompanion")
  if type(ac) ~= "table" or type(ac.version) ~= "number" or ac.version < 1 then return nil end
  if type(ac.RegisterModule) ~= "function" then return nil end
  return ac
end

local function plain(v)
  local f = rawget(_G, "issecretvalue")
  if type(f) == "function" then
    local ok, s = pcall(f, v)
    if not ok or s then return nil end
  end
  if type(v) ~= "string" then return nil end
  return v
end

-- 비밀값이 아닌 숫자만
local function num(v)
  local f = rawget(_G, "issecretvalue")
  if type(f) == "function" then
    local ok, s = pcall(f, v)
    if not ok or s then return nil end
  end
  return type(v) == "number" and v or nil
end

local function qname(id)
  if type(id) ~= "number" or not K.QName then return nil end
  local ok, n = pcall(K.QName, id)
  return ok and plain(n) or nil
end

-- 단계 하나를 바깥에 줄 복사본으로 (원본 표는 넘기지 않음)
local function copyStep(g)
  if type(g) ~= "table" then return nil end
  local o = { kind = plain(g.kind), map = num(g.map) }
  if type(g.quests) == "table" then
    o.quests = {}
    for i, id in ipairs(g.quests) do
      if num(id) then o.quests[#o.quests + 1] = id end
      if i >= 20 then break end
    end
    o.name = qname(o.quests[1])
  end
  if type(g.loc) == "table" then
    o.x, o.y = num(g.loc[4]), num(g.loc[5])
    o.npc = plain(g.loc[6])
  end
  if type(g.title) == "string" and not o.name then o.name = plain(g.title) end
  return o
end

local function rawSteps()
  if not K.Steps then return {} end
  local ok, s = pcall(K.Steps)
  return (ok and type(s) == "table") and s or {}
end

-- 읽기 전용 서비스 "Quest"
local Service = { version = 1 }
-- 바깥에서 부르는 함수라 오류가 밖으로 나가지 않게 감쌈
local function safeCopy(g)
  local ok, o = pcall(copyStep, g)
  return ok and o or nil
end

function Service.Current()
  return safeCopy(rawSteps()[1])
end
function Service.Steps(n)
  n = math.min(tonumber(n) or 3, MAX_STEPS)
  local out, s = {}, rawSteps()
  for i = 1, math.min(n, #s) do out[#out + 1] = safeCopy(s[i]) end
  return out
end
function Service.Name(id) return qname(id) end

-- (0.64.0) 숨은 퀘스트·직업 퀘스트·지금 레벨 던전 (상황 비서 [숨은 퀘스트] 화면이 읽음)
--   길잡이 창들과 같은 판정을 읽기만 하고 복사본을 돌려줍니다. 비밀값은 버림. 계산이 무거워 10초 동안 기억합니다.
local MAX_LIST, KEEP_SEC = 20, 10
local memo = {}
local function now() return (GetTime and GetTime()) or 0 end
local function remember(key, fn)
  local m = memo[key]
  local t = now()
  if m and (t - m.at) < KEEP_SEC then return m.list end
  local ok, list = pcall(fn)
  if not ok or type(list) ~= "table" then list = {} end
  memo[key] = { at = t, list = list }
  return list
end
local function copy(v)
  if type(v) ~= "table" then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = copy(x) end
  return o
end
local function head(list, n)
  n = math.min(tonumber(n) or 5, MAX_LIST)
  local out = {}
  for i = 1, math.min(n, #list) do out[i] = copy(list[i]) end
  return out, #list
end

-- 직업 퀘스트: { id, name, state, where, min }. 건너뜀(skip)·보류(hold)는 사용자가 고른 것이라 뺌
local CLASS_STATE = { ready = true, go = true, check = true, doing = true, pre = true, soon = true }
local function classList()
  local CQ = K.Class
  if type(CQ) ~= "table" or not CQ.List then return {} end
  local out = {}
  for _, it in ipairs(CQ.List() or {}) do
    if type(it) == "table" and CLASS_STATE[it.state] and num(it.id) then
      local where
      if CQ.Where then
        local ok, w = pcall(CQ.Where, it)
        where = ok and plain(w) or nil
      end
      out[#out + 1] = { id = it.id, name = qname(it.id), state = it.state, where = where, min = num(it.min) }
    end
  end
  return out
end
-- 추천(숨은) 퀘스트: KQG.RecommendEntries 복사본 그대로(제목 비밀값은 버림). (0.93.0) 등급 순서, 제외·검증 대기는 빠짐
local function recommendList()
  if not K.RecommendEntries then return {} end
  local out = {}
  for _, e in ipairs(K.RecommendEntries() or {}) do
    if type(e) == "table" then
      local tags = {}
      for _, g in ipairs(e.tags or {}) do tags[#tags + 1] = plain(g) end
      out[#out + 1] = { key = plain(e.key), cat = plain(e.cat), catName = plain(e.catName), title = plain(e.title),
        why = plain(e.why), tags = tags, state = plain(e.state), doneN = num(e.doneN), total = num(e.total),
        quest = num(e.quest), minL = num(e.minL), recL = num(e.recL), reward = plain(e.reward),
        grade = plain(e.grade), gradeName = plain(e.gradeName), reason = plain(e.reason) } -- (0.93.0) 등급·첫 이유
    end
  end
  return out
end
-- 지금 레벨 던전: KQG.DungeonFitList 복사본
local function dungeonList()
  if not K.DungeonFitList then return {} end
  local out = {}
  for _, d in ipairs(K.DungeonFitList() or {}) do
    if type(d) == "table" then
      local lv
      if type(d.lv) == "table" then lv = { num(d.lv[1]), num(d.lv[2]), num(d.lv[3]) } end
      out[#out + 1] = { key = plain(d.key), name = plain(d.name), fit = plain(d.fit), fitText = plain(d.fitText),
        rec = num(d.rec), lv = lv, done = num(d.done), total = num(d.total), ready = d.ready == true, readyText = plain(d.readyText) }
    end
  end
  return out
end

-- 목록 앞 n개(기본 5, 최대 20)와 전체 개수
function Service.ClassQuests(n) return head(remember("class", classList), n) end
function Service.Recommended(n) return head(remember("rec", recommendList), n) end
function Service.Dungeons(n) return head(remember("dungeon", dungeonList), n) end

-- (0.66.1) 시간당 경험치·다음 레벨까지(Journal.lua KQG.XPRate의 복사본). 모르면 nil
--   → { level, xp, max, left, rate(시간당), eta(초 또는 nil), how("recent"|"level"|nil), note(창에 쓰는 한 줄 또는 nil) }
function Service.XP()
  if type(K.XPRate) ~= "function" then return nil end
  local ok, r = pcall(K.XPRate)
  if not ok or type(r) ~= "table" then return nil end
  local o = {}
  for _, k in ipairs({ "level", "xp", "max", "left", "rate", "eta" }) do o[k] = num(r[k]) end
  o.how = plain(r.how)
  if type(K.XPNote) == "function" then
    local okN, n = pcall(K.XPNote)
    if okN then o.note = plain(n) end
  end
  return o
end

-- (0.66.2) 레벨 구간 기록(Journal.lua, /kqg 기록)의 복사본. 기록이 없으면 nil
--   n: 최근 몇 레벨(기본 10, 최대 60, 지금 레벨 포함)
--   → { cur, rows = { { level, secs, xp, quests, zone }, ... } (레벨 오름차순) }
function Service.Levels(n)
  if type(K.JournalLevels) ~= "function" then return nil end
  local ok, levels, cur, topZone = pcall(K.JournalLevels)
  if not ok or type(levels) ~= "table" then return nil end
  n = math.min(60, math.max(1, math.floor(num(n) or 10)))
  local keys = {}
  for lv, s in pairs(levels) do
    if num(lv) and type(s) == "table" then keys[#keys + 1] = lv end
  end
  table.sort(keys)
  local rows = {}
  for i = math.max(1, #keys - n + 1), #keys do
    local s = levels[keys[i]]
    local zone
    if type(topZone) == "function" then
      local okZ, z = pcall(topZone, s.zones)
      if okZ and z ~= "-" then zone = plain(z) end
    end
    rows[#rows + 1] = { level = keys[i], secs = num(s.secs) or 0, xp = num(s.xp) or 0,
      quests = num(s.quests) or 0, zone = zone }
  end
  return { cur = num(cur), rows = rows }
end

-- /비서 상태 줄: "퀘스트 길잡이 0.59.0: 수락 · 이름 외 1개 (NPC, 지역)"
local function version()
  local f = (C_AddOns and C_AddOns.GetAddOnMetadata) or rawget(_G, "GetAddOnMetadata")
  local ok, v = pcall(f, "KQuestGuide", "Version")
  return (ok and plain(v)) or "?"
end

-- (0.66.0) "  경험치 시간당 … · 다음 레벨까지 약 …" (Journal.lua). 속도를 모르면 줄 없음
local function xpLine(out)
  if type(K.XPNote) ~= "function" then return end
  local ok, xn = pcall(K.XPNote)
  if ok and type(xn) == "string" then out[#out + 1] = "  " .. xn end
end

local function statusLines()
  local s = rawSteps()
  local head = "퀘스트 길잡이 " .. version()
  local g = copyStep(s[1])
  if not g then
    local out = { head .. ": 지금 안내할 단계가 없습니다" }
    xpLine(out)
    return out
  end
  local what = KIND_KO[g.kind] or "이동"
  local name = g.name or ""
  if g.quests and #g.quests > 1 then name = name .. " 외 " .. (#g.quests - 1) .. "개" end
  local where = {}
  if g.npc and g.npc ~= "" then where[#where + 1] = g.npc end
  if g.map and K.MapName then
    local ok, m = pcall(K.MapName, g.map)
    if ok and plain(m) then where[#where + 1] = m end
  end
  local line = head .. ": " .. what .. (name ~= "" and (" · " .. name) or "")
  if #where > 0 then line = line .. " (" .. table.concat(where, ", ") .. ")" end
  local out = { line, "  남은 단계 " .. #s .. "개" }
  xpLine(out)
  return out
end

-- (0.70.0) 비서 창(코어 0.2.0): [열기] = 길잡이 창(미니맵 단추 왼쪽 클릭과 같음)
local function openMain()
  local f = rawget(_G, "KQGFrame")
  if type(f) == "table" and f.SetShown then f:SetShown(not f:IsShown()) end
end

-- (0.71.0) 비서 창 카드 단추: 길잡이 창 [안내 정지]/[안내 시작]과 같은 일
local function guideLabel()
  if type(K.GuideIsOff) ~= "function" then return nil end
  return K.GuideIsOff() and "안내 시작" or "안내 정지"
end

local function guideToggle()
  if type(K.GuideIsOff) ~= "function" or type(K.GuideSet) ~= "function" then return end
  local off = not K.GuideIsOff()
  local db = rawget(_G, "KQGDB")
  if type(db) == "table" then db.guideOn = not off end -- (0.34.5) 다음 접속 때도 이 상태로 시작
  K.GuideSet(off)
end

-- (0.70.0) 옛 미니맵 단추: 코어가 "숨김"이면 KQGMinimapButton을 숨기고, 아니면 길잡이 설정(db.mmHide)대로 둡니다.
--   db 값은 바꾸지 않습니다. 옛 코어(OldMinimapHidden 없음)면 아무것도 안 합니다.
local function applyMinimap(ac)
  local b = rawget(_G, "KQGMinimapButton")
  if type(b) ~= "table" or not b.SetShown then return end
  local ok, hide = pcall(ac.OldMinimapHidden)
  if ok and hide == true then b:Hide() return end
  local db = K.DB and K.DB()
  b:SetShown(not (type(db) == "table" and db.mmHide))
end

local function watchMinimap(ac)
  if type(ac.OldMinimapHidden) ~= "function" then return end
  pcall(applyMinimap, ac)
  if type(ac.Subscribe) == "function" then pcall(ac.Subscribe, "OLD_MINIMAP_CHANGED", function() applyMinimap(ac) end) end
  if C_Timer and C_Timer.After then C_Timer.After(1, function() pcall(applyMinimap, ac) end) end
end

local function connect()
  local ac = core()
  if not ac then return end
  pcall(ac.RegisterModule, MODULE_ID, {
    title = "퀘스트 길잡이",
    kind = "pillar",
    addon = "KQuestGuide",
    toggle = false, -- 끄기 미지원: 설정 창에 [항상] (코어 0.1.4. 그보다 옛 코어는 이 칸을 모르고 켬·끔을 보여 주지만 끔이 아무것도 안 함)
    open = openMain, -- (0.70.0) 코어 0.2.0 비서 창 [열기]. 옛 코어는 이 칸을 무시
    slash = "/kqg",
    openSettings = function() if K.OpenStarterSettings then K.OpenStarterSettings() end end, -- (0.94.0) 카드 [설정] = 설정 › 시작 아이템
    action = { label = guideLabel, run = guideToggle }, -- (0.71.0) 코어 0.2.1. 옛 코어는 이 칸을 무시
  })
  if type(ac.AddStatus) == "function" then pcall(ac.AddStatus, MODULE_ID, statusLines, 50) end
  if type(ac.Provide) == "function" then pcall(ac.Provide, "Quest", Service) end
  watchMinimap(ac)
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(self)
  self:UnregisterEvent("PLAYER_LOGIN")
  local ok, err = pcall(connect)
  if not ok and K.Print then K.Print("비서 연결 중 오류: " .. tostring(err)) end
end)

-- 시험용
K.CompanionStatus = statusLines
K.CompanionService = Service
