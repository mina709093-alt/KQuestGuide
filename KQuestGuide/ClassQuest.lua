-- (0.63.0) 직업 퀘스트 카드
--   * 내 직업 전용 퀘스트(자료 5칸 직업 마스크에 내 직업이 있고 아홉 직업 모두는 아닌 것)를 안내 계획과 따로 모아 보여 줍니다.
--     안내 순서(Compute)는 바꾸지 않습니다. 간단 보기 창(Hud.lua)의 한 줄 띠와 "직업 n" 알약, /kqg 직업 목록만 더합니다.
--   * 상태: 제출 가능 · 받을 수 있음 · 확인 필요(이번 접속에서 대화창에 없어 자동으로 건너뜀) · 진행 중 ·
--     곧(레벨이 3 이하로 모자람) · 선행 필요(같은 직업 연계의 뒷단계는 앞 단계가 보이므로 숨김) · 보류(직접 미뤄 둠).
--     끝낸 것, 다른 직업·종족·진영, 차단(bl), 반복, 최대 레벨 초과, 직접 건너뛴 것(db.skipped, 목록에만 표시)은 띠에 안 나옵니다.
--     회색 레벨이어도 보여 줍니다(직업 퀘스트는 보상·주문 때문에 늦게라도 하는 경우가 많음).
--   * (0.63.1) 서로 배타인 직업 퀘스트(예: 10레벨 전사 1638·1679·1684, 셋 중 하나만 받음)는 정렬해서 맨 앞 하나만
--     보여 주고 나머지는 "다른 곳 n곳"으로 줄입니다. 하나를 보류·건너뛰면 묶음 전체가 보류·건너뜀으로 보입니다.
--     종족 제한은 자료(KQG·Questie 모두 얼라이언스 전체)에 없으므로 추측해서 넣지 않습니다.
--   * (0.63.1) 여섯 직업 이상이 받는 마스크는 직업 퀘스트가 아님(예: 96058 드루이드만 뺀 캠핑 입문).
--     선행을 종족·진영·배타 등으로 영영 못 받으면 뒷단계도 숨김(예: 30레벨 전사 1705·1708·1710은 종족별 갈래).
--     회색 레벨인데 선행까지 필요한 것은 숨김(시작 지역 연계 등). 바로 받을 수 있는 회색은 그대로 보임.
--   * 알림: 새로 "받을 수 있음"이 된 퀘스트를 캐릭터마다 한 번만 채팅 한 줄로 알립니다(여러 개면 묶음).
--   * 저장: KQGDB.classQ[이름-서버] = { told = { [번호] = true }, hold = { [번호] = true } } (없으면 만듦)
--   * 명령: /kqg 직업 (목록) · 직업 <번호> (길 안내) · 직업 보류 <번호> · 직업 되돌리기 (보류 모두 풀기)
--   KQuestGuide.lua의 바깥 local을 늘리지 않으려고 따로 둡니다. 공개 함수는 KQG 표에만 붙입니다.

local K = KQG
if type(K) ~= "table" then return end

local CQ = {}
K.Class = CQ

-- 아홉 직업의 비트 번호 (classID - 1): 전사·성기사·사냥꾼·도적·사제·주술사·마법사·흑마법사·드루이드
local CLASS_BITS = { 0, 1, 2, 3, 4, 6, 7, 8, 10 }
local SOON = 3              -- 레벨이 이만큼 이하로 모자라면 "곧"으로 보여 줌
local MAX_CLASSES = 5       -- (0.63.1) 이보다 많은 직업이 받으면 직업 퀘스트가 아님
local CACHE_SEC = 1         -- 목록을 다시 계산하는 최소 간격(초)
CQ.INK = { 0.88, 0.75, 0.44 }   -- 직업 퀘스트 색 (추천 창 "직업 전용" 꼬리표와 같은 금색)

-- 상태 순서와 이름
local RANK = { ready = 1, go = 2, check = 3, doing = 4, soon = 5, pre = 6, hold = 7, skip = 8 }
CQ.LABEL = { ready = "제출 가능", go = "받을 수 있음", check = "확인 필요", doing = "진행 중", soon = "곧",
  pre = "선행 필요", hold = "보류", skip = "건너뜀" }

local function Say(msg)
  if K.Print then K.Print(msg) elseif print then print(msg) end
end

local function CharKey()
  local okn, n = pcall(UnitName, "player")
  if not okn or type(n) ~= "string" or n == "" then return nil end
  local okr, r = pcall(function() return GetRealmName and GetRealmName() end)
  return n .. "-" .. ((okr and type(r) == "string") and r or "")
end

-- 캐릭터별 저장 칸 (없으면 만듦)
local function Store()
  local db = K.DB and K.DB()
  if type(db) ~= "table" then return nil end
  local key = CharKey()
  if not key then return nil end
  if type(db.classQ) ~= "table" then db.classQ = {} end
  local c = db.classQ[key]
  if type(c) ~= "table" then c = {} db.classQ[key] = c end
  if type(c.told) ~= "table" then c.told = {} end
  if type(c.hold) ~= "table" then c.hold = {} end
  return c
end
CQ.Store = Store

local function Level()
  local ok, lv = pcall(UnitLevel, "player")
  return (ok and type(lv) == "number") and lv or 1
end

local function Done(id) return K.IsDone and K.IsDone(id) end
local function InLog(id) return K.InLog and K.InLog(id) end

-- 내 직업 전용인지 (아홉 직업 모두 되는 마스크는 직업 퀘스트가 아님)
local function MineOnly(mask, myBit)
  if type(mask) ~= "number" or mask == 0 or not K.Bit then return false end
  if not K.Bit(mask, myBit) then return false end
  local n = 0
  for _, b in ipairs(CLASS_BITS) do
    if K.Bit(mask, b) then n = n + 1 end
  end
  return n <= MAX_CLASSES
end

-- 아직 끝내지 않은 선행 목록 (KQuestGuide.lua PrereqUnmet과 같은 규칙: 묶음은 모두, 하나는 아무거나)
local function Unmet(r, F)
  local un = {}
  if type(r[F.PREG]) == "table" then
    for _, p in ipairs(r[F.PREG]) do if not Done(p) then un[#un + 1] = p end end
  end
  if type(r[F.PRES]) == "table" and #r[F.PRES] > 0 then
    local any = false
    for _, p in ipairs(r[F.PRES]) do if Done(p) then any = true break end end
    if not any then for _, p in ipairs(r[F.PRES]) do un[#un + 1] = p end end
  end
  return un
end

-- 종족·진영·차단·반복·최대 레벨·배타·다음 단계로 받을 수 없는지 (직업과 레벨·선행은 따로 봄)
local function Blocked(id, r, F, level)
  if K.Bit and not K.Bit(r[F.RACES], K.RaceBit and K.RaceBit()) then return true end
  if r[F.FLAGS] and math.floor(r[F.FLAGS]) % 2 == 1 then return true end
  if r.bl and K.Hidden and K.Hidden(id) then return true end
  if r[F.MAXLVL] and level > r[F.MAXLVL] then return true end
  if type(r[F.EXCL]) == "table" then
    for _, p in ipairs(r[F.EXCL]) do if Done(p) or InLog(p) then return true end end
  end
  if r[F.NEXT] and (Done(r[F.NEXT]) or InLog(r[F.NEXT])) then return true end
  local s = r[F.START]
  local fr = type(s) == "table" and s[7]
  local my = K.Faction and K.Faction()
  if type(fr) == "string" and fr ~= "" and my and not string.find(fr, my, 1, true) then return true end
  return false
end

-- (0.63.1) 선행을 영영 받을 수 없는지: 묶음(모두 필요)은 하나라도, 하나(아무거나)는 전부 Blocked면 못 받음.
-- 자료에 없는 선행 번호는 판단하지 않음(모르면 숨기지 않음)
local function PrereqDead(r, F, level)
  local Q = K.Q
  if type(r[F.PREG]) == "table" then
    for _, p in ipairs(r[F.PREG]) do
      if not Done(p) and type(Q[p]) == "table" and Blocked(p, Q[p], F, level) then return true end
    end
  end
  if type(r[F.PRES]) == "table" and #r[F.PRES] > 0 then
    local dead = true
    for _, p in ipairs(r[F.PRES]) do
      if Done(p) or type(Q[p]) ~= "table" or not Blocked(p, Q[p], F, level) then dead = false break end
    end
    if dead then return true end
  end
  return false
end

local cache, cacheAt, cacheLv = nil, -1000, nil
local lastPair = {}   -- 마지막 List 때의 배타 짝 (보류 풀기에 씀)

-- 직업 퀘스트 목록. 항목 = { id, state, min, lvl, first(선행 필요일 때 먼저 할 퀘스트) }
function CQ.List(force)
  local Q, F = K.Q, K.F
  if type(Q) ~= "table" or type(F) ~= "table" or not K.ClassBit then return {} end
  local now = (GetTime and GetTime()) or 0
  local level = Level()
  if not force and cache and cacheLv == level and (now - cacheAt) < CACHE_SEC then return cache end
  local myBit = K.ClassBit()
  local db = K.DB and K.DB() or {}
  local skipped = type(db.skipped) == "table" and db.skipped or {}
  local auto = K.autoSkip or {}
  local st = Store()
  local hold = st and st.hold or {}
  local here = K.GetAnchor and K.GetAnchor() or nil
  local mine = {}
  for id, r in pairs(Q) do
    if type(r) == "table" and MineOnly(r[F.CLASSES], myBit) then mine[id] = r end
  end
  -- 배타 짝 (자료가 한쪽에만 적혀 있어도 양쪽으로 묶음)
  local pair = {}
  for id, r in pairs(mine) do
    if type(r[F.EXCL]) == "table" then
      for _, p in ipairs(r[F.EXCL]) do
        if mine[p] and p ~= id then
          pair[id] = pair[id] or {}
          pair[p] = pair[p] or {}
          pair[id][p] = true
          pair[p][id] = true
        end
      end
    end
  end
  lastPair = pair
  local function GroupHas(id, t)
    if t[id] then return true end
    for p in pairs(pair[id] or {}) do if t[p] then return true end end
    return false
  end
  -- 짝 중 하나를 이미 받았거나 끝냈으면 묶음 나머지는 받을 수 없음 (Blocked는 자기 쪽 배타 칸만 봄)
  local function GroupTaken(id)
    for p in pairs(pair[id] or {}) do if Done(p) or InLog(p) then return true end end
    return false
  end
  local out = {}
  for id, r in pairs(mine) do
    local state, first
    if InLog(id) then
      state = (K.LogComplete and K.LogComplete(id)) and "ready" or "doing"
    elseif Done(id) or Blocked(id, r, F, level) or GroupTaken(id) then
      state = nil
    else
      local un = Unmet(r, F)
      local chainHidden = false
      for _, p in ipairs(un) do
        -- 앞 단계가 받을 수 있는 내 직업 퀘스트면 그것이 대신 보임
        if mine[p] and not Blocked(p, mine[p], F, level) then chainHidden = true break end
      end
      -- (0.63.1) 앞 단계를 다른 종족용 등으로 영영 못 받으면 이 퀘스트도 못 받음
      if not chainHidden and #un > 0 and PrereqDead(r, F, level) then chainHidden = true end
      if chainHidden then
        state = nil
      elseif GroupHas(id, skipped) then
        state = "skip"
      elseif GroupHas(id, hold) then
        state = "hold"
      elseif #un > 0 then
        -- 레벨이 많이 모자라면 선행 필요도 숨김 (12레벨에 30레벨 연계가 보이지 않게)
        -- (0.63.1) 회색 레벨인데 선행까지 필요하면 숨김 (24레벨에 13레벨 시작 지역 연계가 보이지 않게)
        local gray = K.IsGrayLevel and r[F.LVL] and K.IsGrayLevel(r[F.LVL], level)
        if (r[F.MIN] or 0) - level <= SOON and not gray then state, first = "pre", un[1] end
      elseif (r[F.MIN] or 0) > level then
        if (r[F.MIN] or 0) - level <= SOON then state = "soon" end
      elseif auto[id] then
        state = "check"
      else
        state = "go"
      end
    end
    if state then
      local s = r[F.START]
      local smap = type(s) == "table" and K.UiMapOf and K.UiMapOf(s[3]) or nil
      out[#out + 1] = { id = id, state = state, min = r[F.MIN] or 0, lvl = r[F.LVL] or 0, first = first,
        far = (here and smap == here) and 0 or 1 }
    end
  end
  table.sort(out, function(a, b)
    if RANK[a.state] ~= RANK[b.state] then return RANK[a.state] < RANK[b.state] end
    if a.far ~= b.far then return a.far < b.far end   -- 같은 상태면 지금 기준 지역에서 시작하는 것 먼저
    if a.min ~= b.min then return a.min < b.min end
    return a.id < b.id
  end)
  -- 배타 묶음은 정렬된 맨 앞 하나만 남기고 나머지는 alts로 (진행 중인 것이 있으면 짝은 이미 GroupTaken으로 빠짐)
  -- 대표(lead)는 남긴 항목만 됨: A-B, B-C만 배타면 C는 A에 붙지 않음. 제출 가능·진행 중은 접지도, 대표가 되지도 않음
  local keep, lead = {}, {}
  for _, it in ipairs(out) do
    it.alts = {}
    local busy = it.state == "ready" or it.state == "doing"
    local head
    if not busy then
      for p in pairs(pair[it.id] or {}) do
        if lead[p] then head = lead[p] break end
      end
    end
    if head then
      head.alts[#head.alts + 1] = it.id
    else
      if not busy then lead[it.id] = it end
      keep[#keep + 1] = it
    end
  end
  out = keep
  cache, cacheAt, cacheLv = out, now, level
  return out
end

-- 띠에 보일 한 개 (제출 가능 → 받을 수 있음 → 확인 필요 → 진행 중). 없으면 nil
function CQ.Top()
  for _, it in ipairs(CQ.List()) do
    if it.state == "ready" or it.state == "go" or it.state == "check" or it.state == "doing" then return it end
  end
  return nil
end

-- 시작 지점 (지도·좌표가 있는 NPC·오브젝트만)
local function StartSpot(id)
  local r = K.Q and K.Q[id]
  local s = r and r[K.F.START]
  if type(s) ~= "table" or s[1] == "i" then return nil end
  local map = K.UiMapOf and K.UiMapOf(s[3])
  if not map or type(s[4]) ~= "number" or s[4] < 0 or type(s[5]) ~= "number" then return nil end
  return s, map
end

-- 짧은 설명 (어디서 · 무엇)
function CQ.Where(it)
  if it.state == "ready" then return "제출 가능" end
  if it.state == "doing" then return "진행 중" end
  if it.state == "soon" then return it.min .. "레벨부터" end
  local more = (type(it.alts) == "table" and #it.alts > 0) and (" (다른 곳 " .. #it.alts .. "곳)") or ""
  if it.state == "pre" then return "먼저 " .. ((K.QName and K.QName(it.first)) or tostring(it.first)) .. more end
  local s, map = StartSpot(it.id)
  if not s then return "시작 위치 모름" .. more end
  return tostring(s[6] or "?") .. " · " .. ((K.MapName and K.MapName(map)) or tostring(map)) .. more
end

-- 길 안내: 목록에 있으면 경로 안내, 아니면 시작 NPC로 수락 안내 (Recommend.lua GuideTo와 같은 방식)
function CQ.Guide(id)
  if type(id) ~= "number" then return false end
  local name = (K.QName and K.QName(id)) or tostring(id)
  if InLog(id) then
    if K.RouteQuest then return K.RouteQuest(id) end
    return false
  end
  local s, map = StartSpot(id)
  if not s or not K.SetForced then
    Say("시작 위치 정보가 없습니다: " .. name)
    return false
  end
  local loc = { s[1], s[2], s[3], s[4], s[5], tostring(s[6] or "?"), s[7] }
  K.SetForced({ kind = "accept", key = "cls" .. id, loc = loc, map = map, quests = { id }, label = "[직업 퀘스트] " .. name })
  Say("안내 시작: " .. tostring(s[6] or "?") .. " (" .. ((K.MapName and K.MapName(map)) or tostring(map)) .. ") - " .. name)
  return true
end

-- 새로 받을 수 있게 된 퀘스트를 캐릭터마다 한 번만 알림
function CQ.CheckNew()
  local st = Store()
  if not st then return end
  local new = {}
  for _, it in ipairs(CQ.List(true)) do
    local told = st.told[it.id]
    for _, a in ipairs(it.alts or {}) do if st.told[a] then told = true end end
    if it.state == "go" and not told then
      st.told[it.id] = true
      -- 같은 배타 묶음은 한 번만 (지역이 바뀌어 맨 앞이 달라져도 다시 알리지 않음)
      for _, a in ipairs(it.alts or {}) do st.told[a] = true end
      new[#new + 1] = (K.QName and K.QName(it.id)) or tostring(it.id)
    end
  end
  if #new == 0 then return end
  local shown = {}
  for i = 1, math.min(3, #new) do shown[i] = new[i] end
  Say("|cffe0c070[직업 퀘스트]|r 받을 수 있습니다: " .. table.concat(shown, ", ")
    .. (#new > 3 and (" 외 " .. (#new - 3) .. "개") or "") .. " (목록: /kqg 직업)")
  if K.MarkDirty then K.MarkDirty() end
end

-- /kqg 직업 ... (처리했으면 true)
function CQ.Command(msg)
  if type(msg) ~= "string" then return false end
  local sub = msg:match("^직업%s*(.*)$") or msg:match("^class%s*(.*)$")
  if not sub then return false end
  local st = Store()
  local hid = tonumber(sub:match("^보류%s+(%d+)$") or sub:match("^hold%s+(%d+)$") or "")
  if hid then
    if not st then return true end
    CQ.List(true)
    local group = { hid }
    for p in pairs(lastPair[hid] or {}) do group[#group + 1] = p end
    local held = false
    for _, g in ipairs(group) do if st.hold[g] then held = true end end
    if held then
      -- 배타 묶음은 하나를 보류하면 전체가 보류로 보이므로, 풀 때도 묶음 전체를 풂
      for _, g in ipairs(group) do st.hold[g] = nil end
      Say("보류를 풀었습니다: " .. ((K.QName and K.QName(hid)) or hid))
    else
      st.hold[hid] = true
      Say("직업 퀘스트를 보류했습니다: " .. ((K.QName and K.QName(hid)) or hid) .. " (다시 /kqg 직업 보류 " .. hid .. " 또는 /kqg 직업 되돌리기)")
    end
    cache = nil
    if K.MarkDirty then K.MarkDirty() end
    return true
  end
  if sub == "되돌리기" or sub == "reset" then
    local n = 0
    if st then for id in pairs(st.hold) do st.hold[id] = nil n = n + 1 end end
    Say("보류한 직업 퀘스트 " .. n .. "개를 다시 보여 줍니다.")
    cache = nil
    if K.MarkDirty then K.MarkDirty() end
    return true
  end
  local gid = tonumber(sub:match("^(%d+)$") or "")
  if gid then
    CQ.Guide(gid)
    return true
  end
  local list = CQ.List(true)
  if #list == 0 then
    Say("지금 보여 줄 직업 퀘스트가 없습니다.")
    return true
  end
  Say("|cffe0c070직업 퀘스트|r " .. #list .. "개 (길 안내: /kqg 직업 번호, 보류: /kqg 직업 보류 번호)")
  for i = 1, math.min(12, #list) do
    local it = list[i]
    Say(string.format("  [%s] %s (%d) - %s", CQ.LABEL[it.state] or it.state,
      (K.QName and K.QName(it.id)) or tostring(it.id), it.id, CQ.Where(it)))
  end
  if #list > 12 then Say("  외 " .. (#list - 12) .. "개") end
  return true
end
K.ClassCommand = CQ.Command

-- 알림 확인 시점: 접속 5초 뒤, 레벨 오름·퀘스트 제출 2초 뒤 (퀘스트 목록이 먼저 갱신되도록)
local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_LEVEL_UP", "QUEST_TURNED_IN", "QUEST_ACCEPTED", "QUEST_REMOVED" }) do
  pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, e)
  cache = nil
  if e == "QUEST_ACCEPTED" or e == "QUEST_REMOVED" then return end   -- 받음·포기는 목록만 새로 (알림 없음)
  local delay = (e == "PLAYER_LOGIN") and 5 or 2
  if C_Timer and C_Timer.After then
    C_Timer.After(delay, function() pcall(CQ.CheckNew) end)
  end
end)
