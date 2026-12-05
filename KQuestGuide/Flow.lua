-- (0.50.0) 진행 제어: 안내 퀘스트만 수락·제출, 따로 받은 퀘스트, 진행 대상 잠금
--
-- 1) 안내 퀘스트만 자동 수락·제출 (기본 켬, /kqg 자동수락)
--    NPC와 대화하면 지금 계획(앞 FL.STEPS 단계와 지정 목적지)에 있는 퀘스트만 퀘스트 번호로 골라 받고 냅니다.
--    계획에 없는 퀘스트는 창만 열어 두고 고르지 않습니다. Shift를 누르고 있거나 전투 중이면 쉽니다.
--    보상을 2개 이상 고르는 퀘스트, 돈이 드는 퀘스트, PvP 퀘스트는 직접 합니다.
-- 2) 다른 애드온의 자동 수락·제출(DaylightUI 편의 기능, Questie)이 켜져 있으면 우리는 쉬고 한 번 알려 줍니다.
--    WoW 이벤트는 취소할 수 없고 그 애드온들이 먼저 처리하므로, 그쪽 자동 수락을 미리 막을 방법은 없습니다.
--    (다른 애드온의 설정 표를 바꾸거나 전역 함수를 덮어쓰는 것은 상수팩 규칙상 하지 않습니다.)
-- 3) 따로 받은 퀘스트(db.planExtra[번호] = 이유): 다른 애드온이 대화 중에 자동으로 받은 계획 밖 퀘스트,
--    잠금 중에 받은 계획 밖 퀘스트. 동선(목표·제출)에 넣지 않고 "보류" 목록에 [따로]로 보입니다.
--    누르면(KQuestGuide.lua ForceDeferred) 다시 동선에 들어갑니다. 목록에서 빠지면 기록도 지웁니다.
-- 4) 진행 대상 잠금(db.planLock = { 번호, ... }): 잠근 퀘스트와 그 다음 퀘스트만 "계획"으로 봅니다.
--    (0.57.1) 새 잠금은 만들지 않고 진행 고정(Active.lua)을 씁니다. 예전에 걸린 잠금을 읽고 푸는 코드는 그대로 둡니다.
local K = KQG
if type(K) ~= "table" then return end

local Q, F = K.Q, K.F

local FL = {}
K.Flow = FL                -- 시험·진단용
FL.STEPS = 12              -- 계획으로 보는 앞 단계 수
FL.TALK = 5                -- 대화창이 열린 뒤 이 시간(초) 안에 받은 퀘스트를 "대화에서 받음"으로 봄
FL.RETRY = 3               -- 같은 퀘스트를 다시 고르기까지 기다리는 시간(초)
FL.follow = {}             -- [다음 퀘스트] = 앞 퀘스트를 제출한 시각 (안내 퀘스트의 필수 후속)
FL.tried = {}              -- [종류..번호] = 고른 시각 (같은 퀘스트를 계속 고르지 않게)
FL.log = {}                -- 최근 진행 제어 기록 (진단용, 최대 5개)
FL.told = false            -- 다른 애드온 자동 수락 안내를 이번 접속에 했는지
FL.AFTER = 3                -- (0.52.2) 길잡이가 받거나 낸 뒤 이 시간(초) 안에 저절로 뜬 계획 밖 수락 창은 거절
FL.acted = -99             -- 길잡이가 마지막으로 수락·완료·보상을 누른 시각

local function db() return K.DB and K.DB() end
local function Print(m) if K.Print then K.Print(m) end end
local function isFn(f) return type(f) == "function" end
local function Now() return (GetTime and GetTime()) or 0 end
local function Secret(v)
  local f = rawget(_G, "issecretvalue")
  if not isFn(f) then return false end
  local ok, s = pcall(f, v)
  return ok and s == true
end
local function Shift() return isFn(IsShiftKeyDown) and IsShiftKeyDown() and true or false end
local function Combat() return isFn(InCombatLockdown) and InCombatLockdown() and true or false end
local function QName(id) return (K.QName and K.QName(id)) or ("퀘스트 " .. tostring(id)) end
local function Note(s)
  table.insert(FL.log, 1, s)
  while #FL.log > 5 do table.remove(FL.log) end
end

-- 다른 애드온 자동 수락·제출 -----------------------------------------------------
-- DaylightUI: 공개 API의 읽기 전용 GetSetting("QoL", …), Questie: 설정 표 읽기만. 돌려줌: 애드온 이름 또는 nil
function FL.OtherAuto()
  local dui = rawget(_G, "DaylightUI")
  local api = type(dui) == "table" and dui.API
  if type(api) == "table" and isFn(api.GetSetting) then
    local on = true
    if isFn(api.IsModuleEnabled) then
      local ok, r = pcall(api.IsModuleEnabled, "QoL")
      on = ok and r == true
    end
    if on then
      local ok1, a = pcall(api.GetSetting, "QoL", "questAccept")
      local ok2, t = pcall(api.GetSetting, "QoL", "questTurnIn")
      if (ok1 and a == true) or (ok2 and t == true) then return "DaylightUI" end
    end
  end
  local ok, name = pcall(function()
    local qs = rawget(_G, "Questie")
    local p = type(qs) == "table" and type(qs.db) == "table" and qs.db.profile
    if type(p) ~= "table" then return nil end
    if (type(p.autoAccept) == "table" and p.autoAccept.enabled == true) or p.autocomplete == true then return "Questie" end
    return nil
  end)
  if ok then return name end
  return nil
end

-- 우리 자동 수락·제출이 돌지 (기본 켬, 다른 애드온 자동이 켜져 있으면 쉼)
function FL.AutoOn()
  local d = db()
  if not d or d.flowAuto == false then return false end
  if FL.OtherAuto() then return false end
  return true
end

-- 계획 -------------------------------------------------------------------------
local function NextOf(id)
  local r = Q[id]
  local n = r and F and r[F.NEXT]
  return type(n) == "number" and n or nil
end

-- (0.53.2) 잠금 정리. 잠금은 계정 공용(KQGDB)이라 다른 캐릭터에서 걸었거나, 제출 이벤트를 놓쳤거나(다른 애드온이 제출,
-- 접속 끊김), 퀘스트를 포기하면 풀리지 않고 남아서 다른 퀘스트를 전혀 자동으로 받지 않았습니다(2026-11-30 저장 파일: 1183 잠금).
--   * 이미 끝낸 퀘스트(목록에 없고 IsDone)는 다음 퀘스트로 바꾸고, 다음도 끝냈거나 없으면 뺍니다.
--   * 다 빠지면 잠금을 풀고 알립니다.
local function Me()
  if not isFn(UnitName) then return nil end
  local ok, n = pcall(UnitName, "player")
  if not ok or type(n) ~= "string" or Secret(n) or n == "" then return nil end
  if isFn(GetRealmName) then
    local ok2, r = pcall(GetRealmName)
    if ok2 and type(r) == "string" and not Secret(r) and r ~= "" then n = n .. "-" .. r end
  end
  return n
end
FL.Me = Me

-- (0.54.0) 잠금이 끝나면 잠금 때문에 따로 뺀 퀘스트("lock")를 다시 동선에 넣음.
-- 잠금은 잠깐 한 퀘스트에 집중하는 기능이라, 풀린 뒤에도 그동안 받은 퀘스트가 계속 빠져 있으면 안내에서 사라짐
-- (2026-11-30 저장 파일: 남은 잠금 때문에 12개가 보류에 [따로]로 남음)
function FL.ReleaseLockExtras()
  local d = db()
  if not d or type(d.planExtra) ~= "table" then return 0 end
  local n = 0
  for id, why in pairs(d.planExtra) do
    if why == "lock" then d.planExtra[id] = nil n = n + 1 end
  end
  if n > 0 then
    Note("잠금 풀림: 따로 뺀 퀘스트 " .. n .. "개를 동선에 넣음")
    Print("잠금 중에 받아 따로 뺐던 퀘스트 " .. n .. "개를 다시 동선에 넣었습니다.")
  end
  return n
end

function FL.CleanLock()
  local d = db()
  if not d or type(d.planLock) ~= "table" then return end
  local log = (K.LogSet and K.LogSet()) or {}
  local IsDone = K.IsDone
  if not isFn(IsDone) then return end
  local out, changed = {}, false
  for _, id in ipairs(d.planLock) do
    local cur = id
    local guard = 0
    while cur and not log[cur] and IsDone(cur) and guard < 20 do
      cur = NextOf(cur)
      guard = guard + 1
      changed = true
    end
    if cur then out[#out + 1] = cur end
  end
  if changed then
    if #out == 0 then
      d.planLock, d.planLockBy = nil, nil
      FL.ReleaseLockExtras()
      Note("잠금 풀림: 잠근 퀘스트를 이미 끝냄")
      Print("잠근 퀘스트를 이미 끝내서 진행 대상 잠금을 풀었습니다. 이제 안내 퀘스트를 다시 자동으로 받습니다.")
    else
      d.planLock = out
    end
  end
end

-- 돌려줌: acc[번호] = true(받을 퀘스트), turn[번호] = true(낼 퀘스트)
function FL.Planned()
  local acc, turn = {}, {}
  local d = db()
  local log = (K.LogSet and K.LogSet()) or {}
  pcall(FL.CleanLock)
  local lock = d and type(d.planLock) == "table" and #d.planLock > 0 and d.planLock or nil
  if lock then
    -- 잠금: 잠근 퀘스트와 그 다음 퀘스트만
    for _, id in ipairs(lock) do
      if log[id] then turn[id] = true else acc[id] = true end
      local n = NextOf(id)
      if n then acc[n] = true end
    end
  else
    local steps = (K.Steps and K.Steps()) or {}
    for i = 1, math.min(#steps, FL.STEPS) do
      local g = steps[i]
      if type(g) == "table" and type(g.quests) == "table" then
        for _, q in ipairs(g.quests) do
          if g.kind == "accept" then acc[q] = true elseif g.kind == "turnin" then turn[q] = true end
        end
      end
    end
    local f = K.GetForced and K.GetForced()
    if type(f) == "table" and type(f.quests) == "table" then
      for _, q in ipairs(f.quests) do
        if log[q] then turn[q] = true else acc[q] = true end
      end
    end
  end
  -- 안내 퀘스트를 낸 뒤 바로 이어지는 필수 후속
  local now = Now()
  for q, t in pairs(FL.follow) do
    if now - t < 120 then acc[q] = true else FL.follow[q] = nil end
  end
  return acc, turn
end

-- 따로 받은 퀘스트 ---------------------------------------------------------------
function FL.IsExtra(id)
  local d = db()
  return d and type(d.planExtra) == "table" and d.planExtra[id] ~= nil or false
end
K.IsExtra = FL.IsExtra

local WHY = { auto = "다른 애드온이 자동으로 받음", lock = "잠금 중에 받음" }
function FL.ExtraWhy(id)
  local d = db()
  local w = d and type(d.planExtra) == "table" and d.planExtra[id]
  return w and (WHY[w] or tostring(w)) or nil
end

local function MarkExtra(id, why)
  local d = db()
  if not d then return end
  d.planExtra = d.planExtra or {}
  if d.planExtra[id] then return end
  d.planExtra[id] = why
  if d.planForce then d.planForce[id] = nil end
  Note("따로 받음: " .. QName(id) .. " (" .. (WHY[why] or why) .. ")")
  Print("|cffc2b59e[따로 받은 퀘스트]|r " .. QName(id) .. " — " .. (WHY[why] or why)
    .. ". 동선에 넣지 않았습니다. 보류 목록에서 누르면 동선에 넣습니다 (/kqg 따로)")
end

function FL.Unmark(id)
  local d = db()
  if d and type(d.planExtra) == "table" then d.planExtra[id] = nil end
end

-- 대화창이 열릴 때 계획을 찍어 둠: 받은 뒤 다시 계산돼도 대화 시작 때 기준으로 판단
local snap = { acc = {}, turn = {}, at = -99, other = nil, shift = false }
local function Snapshot()
  local acc, turn = FL.Planned()
  snap.acc, snap.turn, snap.at = acc, turn, Now()
  snap.other, snap.shift = FL.OtherAuto(), Shift()
  return snap
end
FL.snap = snap

local function TellOther(name)
  local d = db()
  if FL.told or not d or d.flowAuto == false then return end
  FL.told = true
  Print(name .. " 자동 수락·제출이 켜져 있어 퀘스트 길잡이의 \"안내 퀘스트만 수락\"이 쉬고 있습니다. "
    .. name .. " 쪽 설정에서 끄면 길잡이가 안내 중인 퀘스트만 골라 받고 냅니다. "
    .. "그동안 대화 중에 자동으로 받은 계획 밖 퀘스트는 따로 받은 퀘스트로 동선에서 뺍니다. (Shift를 누르고 말을 걸면 자동 수락이 멈춥니다)")
end

function FL.OnAccepted(id)
  local d = db()
  if not d or type(id) ~= "number" or Secret(id) or id <= 0 then return end
  if snap.acc[id] then return end
  if K.PartyActive and K.PartyActive() then return end -- 파티 퀘스트 중 공유받은 퀘스트는 그대로
  local talk = (Now() - snap.at) <= FL.TALK
  if type(d.planLock) == "table" and #d.planLock > 0 then
    MarkExtra(id, "lock")
  elseif talk and snap.other and not snap.shift then
    MarkExtra(id, "auto")
  end
end

function FL.OnTurnedIn(id)
  if type(id) ~= "number" then return end
  FL.Unmark(id)
  if snap.turn[id] or FL.follow[id] then
    local n = NextOf(id)
    if n then FL.follow[n] = Now() end
  end
  local d = db()
  if d and type(d.planLock) == "table" then
    for i = #d.planLock, 1, -1 do
      if d.planLock[i] == id then
        table.remove(d.planLock, i)
        local n = NextOf(id)
        if n then d.planLock[#d.planLock + 1] = n end
      end
    end
    if #d.planLock == 0 then
      d.planLock, d.planLockBy = nil, nil
      FL.ReleaseLockExtras()
      Print("잠근 퀘스트를 모두 끝내서 진행 대상 잠금을 풀었습니다.")
    end
  end
end

-- 목록에서 빠진 퀘스트의 기록 지우기
function FL.Prune()
  local d = db()
  local log = K.LogSet and K.LogSet()
  if not d or type(d.planExtra) ~= "table" or type(log) ~= "table" or next(log) == nil then return end
  for id in pairs(d.planExtra) do
    if not log[id] then d.planExtra[id] = nil end
  end
end

-- 안내 퀘스트만 수락·제출 -------------------------------------------------------
local function CanAct(kind, id)
  local t = FL.tried[kind .. id]
  return not (t and Now() - t < FL.RETRY)
end
local function Mark(kind, id) FL.tried[kind .. id] = Now() end

local function Names(set)
  local out = {}
  for id in pairs(set) do
    local r = Q[id]
    if r and type(r[F.NAME]) == "string" and r[F.NAME] ~= "" then out[r[F.NAME]] = id end
    if C_QuestLog and isFn(C_QuestLog.GetTitleForQuestID) then
      local ok, t = pcall(C_QuestLog.GetTitleForQuestID, id)
      if ok and type(t) == "string" and t ~= "" and not Secret(t) then out[t] = id end
    end
  end
  return out
end

local function Busy() return Shift() or Combat() end

-- (0.53.2) 잠금 때문에 받지 않은 퀘스트가 있으면 접속마다 한 번 알림 (잠금이 화면에 안 보여 모르고 지나쳤음)
FL.lockTold = false
local function Locked()
  local d = db()
  return d and type(d.planLock) == "table" and #d.planLock > 0 and d.planLock or nil
end
local function LockNames(lock)
  local names = {}
  for _, q in ipairs(lock) do names[#names + 1] = QName(q) end
  return table.concat(names, ", ")
end
function FL.LockHint()
  local lock = Locked()
  if not lock or FL.lockTold then return end
  FL.lockTold = true
  Print("|cffc2b59e[진행 대상 잠금]|r " .. LockNames(lock) .. " 퀘스트만 자동으로 받는 중이라 다른 퀘스트는 받지 않았습니다. 풀려면 /kqg 잠금")
end

-- (0.54.0) 완료한 퀘스트는 계획 앞 12단계에 없어도 NPC에서 냅니다(db.flowTurnAll == false면 예전처럼 계획만).
-- 예: 도둑맞은 톱을 받으러 간 핼리건 터너에게 완료한 "네 이웃을 사랑하라"를 낼 수 있는데 그냥 지나침(2026-11-30 게임)
local function TurnOK(id)
  if snap.turn[id] then return true end
  local d = db()
  if not d or d.flowTurnAll == false then return false end
  local log = (K.LogSet and K.LogSet()) or {}
  return log[id] and true or false
end
FL.TurnOK = TurnOK

-- (0.54.0) 퀘스트 목록 칸: 돌려줌 지금 수, 최대 수, 남은 칸
FL.LOG_MAX = 25   -- 게임이 최대 수를 알려 주지 않을 때 (DaylightUI_Quests와 같은 값)
local function Num(f, idx)
  if not isFn(f) then return nil end
  local r = { pcall(f) }
  local v = r[1] and r[idx + 1]
  if type(v) == "number" and not Secret(v) then return v end
  return nil
end
function FL.LogRoom()
  local CQ = C_QuestLog
  local n = Num(CQ and CQ.GetNumQuestLogEntries, 2) or Num(rawget(_G, "GetNumQuestLogEntries"), 2)
  if not n then
    n = 0
    for _ in pairs((K.LogSet and K.LogSet()) or {}) do n = n + 1 end
  end
  local max = Num(CQ and CQ.GetMaxNumQuestsCanAccept, 1) or Num(rawget(_G, "GetMaxNumQuestsCanAccept"), 1)
  if not max then
    local mq = rawget(_G, "MAX_QUESTS")
    max = (type(mq) == "number" and mq > 0) and mq or FL.LOG_MAX
  end
  return n, max, max - n
end

-- (0.54.0) 목록이 가득 찼을 때 안내: 받지 않고, 근처에서 낼 완료 퀘스트와 정리 추천(낮은 레벨) 퀘스트를 알려 줌. 60초에 한 번
FL.fullAt = -999
function FL.FullAdvice(force)
  local n, max, free = FL.LogRoom()
  if free > 0 then return false end
  if not force and Now() - FL.fullAt < 60 then return true end
  FL.fullAt = Now()
  Note("목록 가득: " .. n .. "/" .. max)
  Print("|cffc2b59e[퀘스트 목록 가득]|r " .. n .. "/" .. max .. "개라 더 받지 않습니다. 받을 퀘스트는 뒤로 미루고 제출·목표를 먼저 안내합니다.")
  local here
  if C_Map and isFn(C_Map.GetBestMapForUnit) then
    local ok, m = pcall(C_Map.GetBestMapForUnit, "player")
    if ok and not Secret(m) then here = m end
  end
  local okR, ready = pcall(function() return K.ReadyList and K.ReadyList() or {} end)
  local near = {}
  for _, gr in ipairs(okR and ready or {}) do
    if here and gr.map == here then
      for _, it in ipairs(gr.items or {}) do near[#near + 1] = QName(it.qid) end
    end
  end
  if #near > 0 then
    Print("  이 지역에서 낼 수 있는 완료 퀘스트 " .. #near .. "개: " .. table.concat(near, ", ", 1, math.min(3, #near))
      .. (#near > 3 and " 등" or "") .. " — 먼저 내면 칸이 생깁니다.")
  end
  local okC, rec = pcall(function() return K.CleanupRecommend and K.CleanupRecommend() or {} end)
  rec = okC and rec or {}
  if #rec > 0 then
    local names = {}
    for i = 1, math.min(3, #rec) do names[#names + 1] = rec[i].title .. " (Lv" .. tostring(rec[i].lv) .. ")" end
    Print("  포기해도 되는 낮은 레벨 퀘스트 " .. #rec .. "개: " .. table.concat(names, ", ") .. (#rec > 3 and " 등" or "")
      .. " — /kqg 정리 에서 확인하고 포기하세요.")
  elseif #near == 0 then
    Print("  정리를 추천할 낮은 레벨 퀘스트가 없습니다. 끝내기 어려운 퀘스트를 직접 포기하거나 목표를 먼저 끝내 제출하세요.")
  end
  return true
end

-- (0.54.0) 목록이 가득 찼으면 받을 단계(수락)를 첫 이동 단계 앞까지의 뒤로 미룸. 제출·목표 단계를 먼저 안내.
-- 이동([다음 지역] 등) 단계 뒤로는 옮기지 않음(이 지역 수락을 남기고 떠나지 않게). KQuestGuide.lua Compute 끝에서 부름
function FL.FullOrder(steps)
  if type(steps) ~= "table" or #steps < 2 then return steps end
  local d = db()
  if not d or d.flowFullOrder == false then return steps end
  local _, _, free = FL.LogRoom()
  if free > 0 then return steps end
  local t = #steps + 1
  for i, g in ipairs(steps) do
    if g.kind == "travel" then t = i break end
  end
  local front, back = {}, {}
  for i = 1, t - 1 do
    local g = steps[i]
    if g.kind == "accept" then g.full = true back[#back + 1] = g else front[#front + 1] = g end
  end
  if #back == 0 or #front == 0 then return steps end
  local out = {}
  for _, g in ipairs(front) do out[#out + 1] = g end
  for _, g in ipairs(back) do out[#out + 1] = g end
  for i = t, #steps do out[#out + 1] = steps[i] end
  return out
end
K.FullOrder = FL.FullOrder

function FL.OnGossip()
  local s = Snapshot()
  if s.other then TellOther(s.other) return end
  if not FL.AutoOn() or Busy() then return end
  local C = C_GossipInfo
  if type(C) ~= "table" then return end
  if isFn(C.GetActiveQuests) and isFn(C.SelectActiveQuest) then
    local ok, list = pcall(C.GetActiveQuests)
    if ok and type(list) == "table" then
      -- 안내 중인 퀘스트를 먼저, 그다음 계획 밖 완료 퀘스트 (0.54.0)
      for pass = 1, 2 do
        for _, q in ipairs(list) do
          local id = type(q) == "table" and q.questID
          local done = type(q) == "table" and q.isComplete
          if type(id) == "number" and not Secret(id) and not Secret(done) and done == true
            and (pass == 1 and s.turn[id] or pass == 2 and TurnOK(id)) and CanAct("t", id) then
            Mark("t", id)
            Note("제출 고름: " .. QName(id))
            pcall(C.SelectActiveQuest, id)
            return
          end
        end
      end
    end
  end
  if isFn(C.GetAvailableQuests) and isFn(C.SelectAvailableQuest) then
    local ok, list = pcall(C.GetAvailableQuests)
    if ok and type(list) == "table" then
      for _, q in ipairs(list) do
        local id = type(q) == "table" and q.questID
        if type(id) == "number" and not Secret(id) and s.acc[id] and CanAct("a", id) then
          if FL.FullAdvice() then return end   -- (0.54.0) 목록이 가득 차면 고르지 않음
          Mark("a", id)
          Note("수락 고름: " .. QName(id))
          pcall(C.SelectAvailableQuest, id)
          return
        end
      end
      if #list > 0 then FL.LockHint() end
    end
  end
end

-- 예전 방식 대화창(QUEST_GREETING): 번호가 없어 제목으로 맞춤
function FL.OnGreeting()
  local s = Snapshot()
  if s.other then TellOther(s.other) return end
  if not FL.AutoOn() or Busy() then return end
  if isFn(GetNumActiveQuests) and isFn(GetActiveTitle) and isFn(SelectActiveQuest) then
    local tset = {}
    for id in pairs(s.turn) do tset[id] = true end
    local d = db()
    if d and d.flowTurnAll ~= false then   -- (0.54.0) 완료한 퀘스트는 계획 밖이어도 냄
      for id in pairs((K.LogSet and K.LogSet()) or {}) do tset[id] = true end
    end
    local names = Names(tset)
    local ok, n = pcall(GetNumActiveQuests)
    if ok and type(n) == "number" and not Secret(n) then
      for i = 1, n do
        local ok2, title, done = pcall(GetActiveTitle, i)
        if ok2 and type(title) == "string" and not Secret(title) and not Secret(done) and done then
          local id = names[title]
          if id and CanAct("t", id) then
            Mark("t", id)
            Note("제출 고름: " .. QName(id))
            pcall(SelectActiveQuest, i)
            return
          end
        end
      end
    end
  end
  if isFn(GetNumAvailableQuests) and isFn(GetAvailableTitle) and isFn(SelectAvailableQuest) then
    local names = Names(s.acc)
    local ok, n = pcall(GetNumAvailableQuests)
    if ok and type(n) == "number" and not Secret(n) then
      for i = 1, n do
        local ok2, title = pcall(GetAvailableTitle, i)
        local id = ok2 and type(title) == "string" and not Secret(title) and names[title]
        if id and CanAct("a", id) then
          if FL.FullAdvice() then return end
          Mark("a", id)
          Note("수락 고름: " .. QName(id))
          pcall(SelectAvailableQuest, i)
          return
        end
      end
      if n > 0 then FL.LockHint() end
    end
  end
end

local function DialogID()
  if not isFn(GetQuestID) then return nil end
  local ok, id = pcall(GetQuestID)
  if ok and type(id) == "number" and not Secret(id) and id > 0 then return id end
  return nil
end
local function CostsMoney()
  if not isFn(GetQuestMoneyToGet) then return false end
  local ok, m = pcall(GetQuestMoneyToGet)
  return ok and type(m) == "number" and not Secret(m) and m > 0
end

-- (0.57.1) 방금 낸 안내 퀘스트의 후속인지. 게임은 연계 퀘스트를 내면 새 대화창 없이 다음 수락 창을 바로 띄우는데,
-- 대화를 열 때 찍은 계획(snap.acc)에는 그 후속이 없어 "계획 밖 창"으로 닫히던 문제.
-- QUEST_TURNED_IN이 먼저 오면 FL.follow, 수락 창이 먼저 오면 방금(FL.AFTER 안) 길잡이가 보상을 누른 안내 퀘스트의 F.NEXT로 봄
FL.done = nil              -- { id, at }: 길잡이가 마지막으로 보상을 누른 안내 퀘스트
function FL.IsFollow(id)
  local t = FL.follow[id]
  if t and Now() - t < 120 then return true end
  local dn = FL.done
  if dn and Now() - dn.at <= FL.AFTER and snap.turn[dn.id] and NextOf(dn.id) == id then return true end
  return false
end

function FL.OnDetail()
  -- 대화창 없이 바로 수락 창이 뜨는 NPC·아이템도 있어 여기서도 찍음(이미 찍었으면 그대로)
  if Now() - snap.at > FL.TALK then Snapshot() end
  if snap.other or not FL.AutoOn() or Busy() then return end
  local id = DialogID()
  if not id then return end
  if not snap.acc[id] and FL.IsFollow(id) then snap.acc[id] = true end   -- (0.57.1)
  if not snap.acc[id] then
    FL.LockHint()
    -- (0.52.2) 안내 퀘스트를 받거나 낸 직후 NPC에 남은 퀘스트 하나의 수락 창이 저절로 뜨면(예: 가즈로의 남쪽바다 해적단) 닫음.
    -- 직접 고른 창은 그대로 둠(시간이 지났거나 Shift). 다시 받으려면 Shift를 누르고 말을 걸면 됨
    -- (0.53.0) 파티원이 공유한 수락 창은 닫지 않음 (Party.lua가 자동 수락)
    if Now() - FL.acted <= FL.AFTER and isFn(DeclineQuest) and not (K.PartySharedDetail and K.PartySharedDetail()) then
      FL.acted = -99
      Note("계획 밖 창 닫음: " .. QName(id))
      Print("계획 밖 퀘스트 창을 닫았습니다: " .. QName(id) .. " (받으려면 Shift를 누른 채 말을 거세요)")
      pcall(DeclineQuest)
    end
    return
  end
  if isFn(QuestFlagsPVP) then
    local ok, pvp = pcall(QuestFlagsPVP)
    if ok and pvp and not Secret(pvp) then return end
  end
  if FL.FullAdvice() then return end   -- (0.54.0) 목록이 가득 차면 창만 열어 둠
  FL.acted = Now()
  Note("수락: " .. QName(id))
  if isFn(QuestGetAutoAccept) and isFn(AcknowledgeAutoAcceptQuest) then
    local ok, auto = pcall(QuestGetAutoAccept)
    if ok and auto and not Secret(auto) then pcall(AcknowledgeAutoAcceptQuest) return end
  end
  if isFn(AcceptQuest) then pcall(AcceptQuest) end
end

function FL.OnProgress()
  if snap.other or not FL.AutoOn() or Busy() or CostsMoney() then return end
  local id = DialogID()
  if not id or not TurnOK(id) then return end
  if isFn(IsQuestCompletable) and isFn(CompleteQuest) then
    local ok, can = pcall(IsQuestCompletable)
    if ok and can and not Secret(can) then
      FL.acted = Now()
      Note("완료: " .. QName(id))
      pcall(CompleteQuest)
    end
  end
end

-- 보상 고르기: 0~1개일 때만. 0개는 정보가 늦게 올 수 있어 잠깐 뒤에 한 번 더 확인
function FL.OnComplete(again)
  if snap.other or not FL.AutoOn() or Busy() or CostsMoney() then return end
  local id = DialogID()
  if not id or not TurnOK(id) then return end
  if not (isFn(GetNumQuestChoices) and isFn(GetQuestReward)) then return end
  local ok, n = pcall(GetNumQuestChoices)
  if not ok or type(n) ~= "number" or Secret(n) or n > 1 then return end
  if n == 0 and not again and C_Timer and isFn(C_Timer.After) then
    C_Timer.After(0.3, function() if DialogID() == id then pcall(FL.OnComplete, true) end end)
    return
  end
  FL.acted = Now()
  FL.done = { id = id, at = FL.acted }   -- (0.57.1) FL.IsFollow
  Note("보상 받음: " .. QName(id))
  pcall(GetQuestReward, n)
end

-- 명령·진단 ---------------------------------------------------------------------
function FL.State()
  local d = db() or {}
  local other = FL.OtherAuto()
  local s
  if d.flowAuto == false then s = "꺼짐"
  elseif other then s = "쉼(" .. other .. " 자동 수락이 켜져 있음)"
  else s = "켜짐" end
  local n = 0
  for _ in pairs(type(d.planExtra) == "table" and d.planExtra or {}) do n = n + 1 end
  return s, n
end

function FL.Command(msg)
  local d = db()
  if not d then return false end
  local w = msg:match("^(%S+)") or ""
  local rest = msg:match("^%S+%s+(.+)$") or ""
  if w == "자동수락" or msg == "auto accept" then
    if rest == "켜기" or rest == "on" then d.flowAuto = true
    elseif rest == "끄기" or rest == "off" then d.flowAuto = false
    else d.flowAuto = (d.flowAuto == false) end
    local s = FL.State()
    Print("안내 퀘스트만 자동 수락·제출: " .. s .. " (Shift를 누르고 말을 걸면 쉼)")
    return true
  elseif w == "자동제출" or msg == "auto turnin" then
    -- (0.54.0) 완료한 퀘스트를 계획 밖이어도 낼지
    if rest == "켜기" or rest == "on" then d.flowTurnAll = true
    elseif rest == "끄기" or rest == "off" then d.flowTurnAll = false
    else d.flowTurnAll = (d.flowTurnAll == false) end
    Print("완료한 퀘스트는 계획에 없어도 제출: " .. (d.flowTurnAll == false and "꺼짐 (안내 중인 퀘스트만 제출)" or "켜짐"))
    return true
  elseif w == "목록" or msg == "log room" then
    -- (0.54.0) 퀘스트 목록 칸 확인과 가득 찼을 때 안내
    local n, max, free = FL.LogRoom()
    Print("퀘스트 목록: " .. n .. "/" .. max .. "개 (남은 칸 " .. math.max(0, free) .. ")")
    if free <= 0 then FL.FullAdvice(true) end
    return true
  elseif w == "따로" or w == "extra" then
    d.planExtra = type(d.planExtra) == "table" and d.planExtra or {}
    if rest == "넣기" or rest == "모두" or rest == "all" then
      local n = 0
      for id in pairs(d.planExtra) do n = n + 1 d.planExtra[id] = nil end
      if K.Compute then K.Compute() end
      Print("따로 받은 퀘스트 " .. n .. "개를 모두 동선에 넣었습니다.")
      return true
    end
    local ids = {}
    for id in pairs(d.planExtra) do ids[#ids + 1] = id end
    table.sort(ids)
    if #ids == 0 then Print("따로 받은 퀘스트가 없습니다.") return true end
    Print("따로 받은 퀘스트 " .. #ids .. "개 (동선에 안 넣음, 보류 목록에서 누르면 넣음 · 모두 넣기: /kqg 따로 넣기)")
    for _, id in ipairs(ids) do Print("  " .. QName(id) .. " — " .. (FL.ExtraWhy(id) or "")) end
    return true
  elseif w == "잠금" or w == "lock" then
    if type(d.planLock) == "table" and #d.planLock > 0 then
      d.planLock, d.planLockBy = nil, nil
      FL.ReleaseLockExtras()
      Print("진행 대상 잠금을 풀었습니다.")
      return true
    end
    -- (0.57.1) 새 잠금은 만들지 않음. 같은 목적의 진행 고정(0.56.0, 창 [고정] 버튼)을 씀.
    -- 잠금은 화면에 안 보이고, 잠금 중 직접 받은 퀘스트까지 동선에서 빼서 안내가 멈춘 것처럼 보였음.
    -- 예전에 걸어 둔 잠금은 위에서처럼 /kqg 잠금 으로 풀리고, 남은 잠금 정리(CleanLock·LoginLock)도 그대로
    local hold = d.activeHold == false and "꺼짐" or "켜짐"
    local q = K.ActiveGet and K.ActiveGet()
    Print("진행 대상 잠금은 이제 진행 고정으로 대신합니다. 진행 고정: " .. hold
      .. (q and (" (지금 「" .. QName(q) .. "」)") or "")
      .. ". 켜기·끄기: 창의 [고정] 버튼 또는 /kqg 고정 · 지금 것만 풀기: /kqg 고정 해제")
    return true
  end
  return false
end
K.FlowCommand = FL.Command

function FL.Debug()
  local d = db() or {}
  local s, n = FL.State()
  local lock = type(d.planLock) == "table" and #d.planLock > 0 and #d.planLock or 0
  Print("진행 제어: 안내 퀘스트만 수락 " .. s .. " / 따로 받은 " .. n .. "개 / 잠금 " .. (lock > 0 and (lock .. "개") or "없음"))
  for i = 1, math.min(3, #FL.log) do Print("  최근: " .. FL.log[i]) end
end
K.FlowDebug = FL.Debug

-- (0.53.2) 접속 때 잠금 확인: 다른 캐릭터가 건 잠금은 풀고, 남아 있으면 알림
function FL.LoginLock()
  local d = db()
  if not Locked() then
    -- (0.54.0) 잠금은 없는데 잠금 때문에 뺀 퀘스트가 남아 있으면(0.53.2 이전에 풀린 잠금) 동선에 다시 넣음
    if FL.ReleaseLockExtras() > 0 and K.Compute then K.Compute() end
    return
  end
  local me = Me()
  if d.planLockBy and me and d.planLockBy ~= me then
    d.planLock, d.planLockBy = nil, nil
    FL.ReleaseLockExtras()
    Print("다른 캐릭터에서 건 진행 대상 잠금이 남아 있어 풀었습니다.")
    return
  end
  FL.CleanLock()
  local lock = Locked()
  if lock then
    FL.lockTold = true
    Print("|cffc2b59e[진행 대상 잠금]|r " .. LockNames(lock) .. " 퀘스트만 자동으로 받습니다. 풀려면 /kqg 잠금")
  end
end

-- 이벤트 -------------------------------------------------------------------------
local ev = CreateFrame("Frame")
for _, e in ipairs({ "GOSSIP_SHOW", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE",
    "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_LOGIN" }) do
  pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, e, a1, a2)
  local ok, err = pcall(function()
    if e == "GOSSIP_SHOW" then FL.OnGossip()
    elseif e == "QUEST_GREETING" then FL.OnGreeting()
    elseif e == "QUEST_DETAIL" then FL.OnDetail()
    elseif e == "QUEST_PROGRESS" then FL.OnProgress()
    elseif e == "QUEST_COMPLETE" then FL.OnComplete()
    elseif e == "QUEST_ACCEPTED" then
      -- 클라이언트마다 (index, questID) 또는 (questID)
      local id = a1
      if type(a2) == "number" then id = a2 end
      FL.OnAccepted(id)
      -- (0.54.0) 이번 수락으로 목록이 가득 찼으면 미리 알림 (목록 수는 조금 뒤에 바뀜)
      if C_Timer and isFn(C_Timer.After) then C_Timer.After(1, function() pcall(FL.FullAdvice) end) end
    elseif e == "QUEST_TURNED_IN" then FL.OnTurnedIn(a1)
    elseif e == "QUEST_REMOVED" then FL.Unmark(a1)
    elseif e == "PLAYER_LOGIN" then
      if C_Timer and isFn(C_Timer.After) then
        C_Timer.After(5, function() pcall(FL.Prune) pcall(FL.LoginLock) end)
      end
    end
  end)
  if not ok and K.ReportBug then K.ReportBug("진행제어", tostring(err), e) end
end)
