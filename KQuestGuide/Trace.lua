---------------------------------------------------------------------------
-- (0.57.0) 진행 기록 KQG.Trace: 길잡이 고도화 자료
--   퀘스트를 하면서 "길잡이가 무엇을 안내했는지"와 "내가 실제로 무엇을 했는지"를 시간순으로 남깁니다.
--   나중에 문서 도구(docs/tools/kqg_progress_export.lua)로 뽑아 동선이 어디서 꼬였는지 봅니다.
--   읽기만 합니다: 안내 계산(Compute)·단계·화살표·SPF는 바꾸지 않고, KQG.Steps()의 결과를 보기만 합니다.
--
-- 남기는 것 (db.trace.chars["이름-서버"].ev, 시간순, 칸 이름은 짧게)
--   s 접속          lv(레벨), v(애드온 버전)
--   p 위치          m(지도), x, y (0~100, 5초마다 · 0.5 넘게 움직였거나 지도가 바뀌었을 때만)
--   g 안내 바뀜      kind(수락·수행·제출·이동), q(퀘스트 목록), tm·tx·ty(목적지), nm(목적지 이름),
--                   nx(다음 단계 2개 요약), aq(진행 고정 퀘스트), how(동선 계산 결과), 그때 내 위치 m·x·y
--   a 받음          q, lv(내 레벨), pl(안내 목록의 몇 번째 수락 단계였는지, 없으면 계획 밖), g1(그때 첫 단계 퀘스트)
--   o 목표 오름      q, i(목표 번호), h(가진 수), n(필요 수), nm(목표 이름)
--   c 목표 다 함     q
--   t 제출          q
--   d 포기          q (목록에서 빠졌는데 1초 안에 제출이 없었음)
--   l 레벨 오름      lv
--   (0.58.0) f 실패      q (C_QuestLog.IsFailed가 있을 때, 받은 뒤 한 번)
--   (0.58.0) m 기준 지역  am(새 기준 지도), from(예전 기준 지도). 접속 뒤 처음 정해질 때도 남김
--                        (0.63.0) why: "first" 처음 · "continent" 대륙에서 지역으로 · "auto" 추천 지역 도착 · "refresh" 갱신 ·
--                        "set" 다른 기능(파티 등)이 정함
--   (0.58.0) k 건너뜀     q, why("manual" 직접 · "nodialog" 대화창이 열리지 않음 · "notoffered" NPC는 있는데 퀘스트 없음)
--   (0.58.0) a의 ps=1    받는 순간 다시 계산되어 수락 단계가 빠졌을 때, 직전(2초 안) 계획에서 찾은 pl
--   (0.95.1) g 줄에 더 붙는 칸 (안내가 왜 바뀌었는지, research/quest_guide_state):
--                   old(바로 전 첫 단계 요약), src(이번 계산을 부른 마지막 게임 이벤트, 없으면 다른 기능),
--                   rule(맨 앞을 정한 단계: plan 경로 계획 · score 예전 점수 · party 파티원 순서 · filter 수락 정리·목록 가득 ·
--                        pin 직접 고름 · act 진행 고정 · anear 근처 제출을 고정보다 앞 · commit 목적지 약속(0.96.0)),
--                   ck·cf(경로 계획 kept·better 때 지난 순서·새 경로 비용, 야드), k1·g1(지난·가장 가까운 첫 지점까지 야드),
--                   pt(파티 퀘스트 중이면 1)
--   (0.96.0) g 줄 hold: 경로 계산이 첫 목적지를 바꾸려 했지만 참음("better"·"stray", Planner HOLD·GAIN·BAN)
--   (0.96.0) x 목적지 약속 변경(Commit.lua)  why(done·invalid·user·party·far·away·stray·better·near·anear·act·undo),
--            from·to(약속 "종류:퀘스트,…"), gain(far 절약 야드)
--   (0.95.1) h 같은 계열 보유  q(수락 안내에서 뺀 퀘스트), by(들고 있는 같은 이름·같은 NPC 퀘스트). 접속마다 퀘스트당 한 번
--   위치가 있는 기록에는 모두 그때 내 위치 m·x·y가 붙습니다(읽을 수 없으면 없음).
-- 크기: 캐릭터마다 최대 MAX_EV개. 넘으면 오래된 것부터 CUT개를 지우고 dropped에 셉니다.
-- 끄기·켜기·지우기: /kqg 동선기록 끄기 · 켜기 · 지우기 (기본 켜짐, db.trace.on == false면 꺼짐)
---------------------------------------------------------------------------
local K = KQG
if type(K) ~= "table" then return end

local TR = {}
K.Trace = TR
TR.MAX_EV = 20000
TR.CUT = 2500
TR.TICK = 2            -- 안내·위치 확인 간격(초)
TR.POS_GAP = 5         -- 위치 기록 최소 간격(초)
TR.POS_MOVE = 0.5      -- 위치 기록 최소 이동(지도 %)
TR.DROP_WAIT = 1       -- 목록에서 빠진 뒤 제출을 기다리는 시간(초)

local lastPosAt, lastPos = nil, nil
local lastSig = nil
local objCache = {}    -- [퀘스트] = { [목표 번호] = 가진 수, done = 다 함 기록 여부 }
local objReady = false -- 접속 뒤 첫 훑기는 기록하지 않고 지금 상태만 채움
local turnedAt = {}    -- [퀘스트] = 제출한 시각(GetTime)
local failSeen = {}    -- (0.58.0) [퀘스트] = 실패를 이미 봄
local snapAcc = nil    -- (0.58.0) 직전 계획의 [퀘스트] = 몇 번째 수락 단계
local lastAnchor = nil -- (0.58.0) 지난번 기준 지도

local function Now() return (GetTime and GetTime()) or 0 end
local function Clock() return (time and time()) or 0 end
local function Secret(v)
  if type(issecretvalue) ~= "function" then return false end
  local ok, s = pcall(issecretvalue, v)
  return ok and s and true or false
end
local function Num(v) return type(v) == "number" and not Secret(v) and v or nil end
local function R1(v) return math.floor(v * 10 + 0.5) / 10 end

local function DB()
  local d = K.DB and K.DB()
  if type(d) ~= "table" then return nil end
  if type(d.trace) ~= "table" then d.trace = {} end
  if type(d.trace.chars) ~= "table" then d.trace.chars = {} end
  return d.trace
end

function TR.On()
  local t = DB()
  return t ~= nil and t.on ~= false
end

local function CharKey()
  local n = UnitName and UnitName("player")
  if type(n) ~= "string" or Secret(n) then n = "?" end
  local r = GetRealmName and GetRealmName()
  if type(r) ~= "string" or Secret(r) then r = "" end
  return n .. "-" .. r
end

local function Store()
  local t = DB()
  if not t then return nil end
  local key = CharKey()
  local c = t.chars[key]
  if type(c) ~= "table" then c = { ev = {}, dropped = 0 } t.chars[key] = c end
  if type(c.ev) ~= "table" then c.ev = {} end
  return c
end

-- 지금 내 위치 (지도, x, y: 0~100). 못 읽으면 nil
function TR.Pos()
  if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then return nil end
  local ok, m = pcall(C_Map.GetBestMapForUnit, "player")
  m = ok and Num(m) or nil
  if not m then return nil end
  local ok2, p = pcall(C_Map.GetPlayerMapPosition, m, "player")
  if not (ok2 and p) then return nil end
  local x, y
  if p.GetXY then
    local ok3, a, b = pcall(p.GetXY, p)
    if ok3 then x, y = a, b end
  else
    x, y = p.x, p.y
  end
  x, y = Num(x), Num(y)
  if not x or not y or (x == 0 and y == 0) then return nil end
  return m, R1(x * 100), R1(y * 100)
end

-- 기록 한 줄 넣기. withPos면 지금 위치를 붙입니다.
function TR.Add(e, withPos)
  if not TR.On() then return nil end
  local c = Store()
  if not c then return nil end
  e.t = Clock()
  if withPos then
    local m, x, y = TR.Pos()
    if m then e.m, e.x, e.y = m, x, y end
  end
  local ev = c.ev
  ev[#ev + 1] = e
  if #ev > TR.MAX_EV then
    local keep = {}
    for i = TR.CUT + 1, #ev do keep[#keep + 1] = ev[i] end
    c.ev = keep
    c.dropped = (c.dropped or 0) + TR.CUT
  end
  return e
end

-- 안내 단계 한 개 요약
local function StepOf(g)
  if type(g) ~= "table" then return nil end
  local qs = {}
  for _, q in ipairs(g.quests or {}) do if type(q) == "number" then qs[#qs + 1] = q end end
  local loc = type(g.loc) == "table" and g.loc or {}
  return {
    kind = g.kind,
    q = qs,
    tm = g.map,
    tx = type(loc[4]) == "number" and R1(loc[4]) or nil,
    ty = type(loc[5]) == "number" and R1(loc[5]) or nil,
    nm = type(loc[6]) == "string" and loc[6] or nil,
  }
end
local function Short(s)
  if not s then return "" end
  return tostring(s.kind or "?") .. ":" .. table.concat(s.q, ",") .. "@" .. tostring(s.tm or "?")
    .. " " .. tostring(s.tx or "?") .. "," .. tostring(s.ty or "?")
end

local function Steps()
  if not K.Steps then return nil end
  local ok, st = pcall(K.Steps)
  if ok and type(st) == "table" then return st end
  return nil
end

-- 받은 퀘스트가 안내 목록의 몇 번째 수락 단계였는지 (없으면 nil = 계획 밖)
function TR.PlanIndex(q)
  local st = Steps()
  if not st then return nil end
  for i, g in ipairs(st) do
    if g.kind == "accept" then
      for _, x in ipairs(g.quests or {}) do if x == q then return i end end
    end
  end
  return nil
end

local function FirstQuest()
  local st = Steps()
  local g = st and st[1]
  return g and g.quests and g.quests[1] or nil
end

-- 첫 단계가 바뀌었으면 기록 (목적지까지 같은지 봄)
function TR.CheckGuide()
  if not TR.On() then return end
  if K.GuideIsOff and K.GuideIsOff() then
    if lastSig ~= "off" then lastSig = "off" TR.Add({ k = "g", kind = "off" }, true) end
    return
  end
  local st = Steps()
  if not st then return end
  local s1 = StepOf(st[1])
  local sig = s1 and Short(s1) or "none"
  if sig == lastSig then return end
  local old = lastSig
  lastSig = sig
  local e = { k = "g" }
  if type(old) == "string" then e.old = old end   -- (0.95.1)
  if K.GuideWhy then
    local okW, src, rule = pcall(K.GuideWhy)
    if okW then
      if type(src) == "string" then e.src = src end
      if type(rule) == "string" then e.rule = rule end
    end
  end
  if K.PartyActive then
    local okP, pa = pcall(K.PartyActive)
    if okP and pa then e.pt = 1 end
  end
  if s1 then
    e.kind, e.q, e.tm, e.tx, e.ty, e.nm = s1.kind, s1.q, s1.tm, s1.tx, s1.ty, s1.nm
  else
    e.kind = "none"
  end
  local nx = {}
  for i = 2, 3 do
    local s = StepOf(st[i])
    if s then nx[#nx + 1] = Short(s) end
  end
  if #nx > 0 then e.nx = nx end
  if K.ActiveGet then
    local ok, aq = pcall(K.ActiveGet)
    if ok and type(aq) == "number" then e.aq = aq end
  end
  local ps = K.Planner and K.Planner.stats
  if type(ps) == "table" and ps.how then
    e.how = ps.how
    e.ck, e.cf, e.k1, e.g1 = Num(ps.ck), Num(ps.cf), Num(ps.k1), Num(ps.g1)   -- (0.95.1)
    if type(ps.hold) == "string" then e.hold = ps.hold end   -- (0.96.0) 바꿀 뻔했지만 참음: "better"·"stray"
  end
  TR.Add(e, true)
end

-- 위치: 5초마다, 움직였거나 지도가 바뀌었을 때만
function TR.CheckPos()
  if not TR.On() then return end
  local now = Now()
  if lastPosAt and now - lastPosAt < TR.POS_GAP then return end
  local m, x, y = TR.Pos()
  if not m then return end
  if lastPos and lastPos.m == m and math.abs(lastPos.x - x) < TR.POS_MOVE and math.abs(lastPos.y - y) < TR.POS_MOVE then return end
  lastPosAt = now
  lastPos = { m = m, x = x, y = y }
  TR.Add({ k = "p", m = m, x = x, y = y }, false)
end

-- (0.58.0) 직전 계획의 수락 단계 위치 (받는 순간 다시 계산되어 빠져도 계획 안이었는지 알 수 있게)
function TR.Snap()
  local st = Steps()
  if not st then return end
  local s = {}
  for i, g in ipairs(st) do
    if g.kind == "accept" then
      for _, x in ipairs(g.quests or {}) do if type(x) == "number" and not s[x] then s[x] = i end end
    end
  end
  snapAcc = s
end

-- (0.58.0) 기준 지역이 바뀌면 기록
function TR.CheckAnchor()
  if not TR.On() or not K.GetAnchor then return end
  local ok, a, why = pcall(K.GetAnchor)
  a = ok and Num(a) or nil
  if not a or a == lastAnchor then return end
  -- (0.63.0) 바뀐 이유 why (KQuestGuide.lua Guide.anchorWhy). 이유를 모르면 남기지 않음
  if type(why) ~= "string" then why = nil end
  TR.Add({ k = "m", am = a, from = lastAnchor, why = why }, true)
  lastAnchor = a
end

-- (0.58.0) 건너뛰기 기록 (KQuestGuide.lua의 직접 건너뛰기·NpcMark·대화창 자동 건너뛰기가 부름)
-- (0.63.2) 저장되는 건너뛰기(직접 manual·대화창 안 열림 nodialog)는 동선기록을 꺼도 이유를 남깁니다:
--   KQGDB.skipInfo[번호] = { t = 시각, why = 이유, by = "이름-서버", lv = 레벨 } (없으면 만듦, /kqg back·reset 때 지움)
--   대화창에 없어 자동으로 건너뛴 것(notoffered)은 이번 접속 동안만이라 k 줄로만 남깁니다.
-- (0.63.2) 수행 불가 반복(점검 보고서 E9): 대화창에 없어 자동으로 건너뛴 것(notoffered)을 캐릭터별로 셉니다.
--   KQGDB.notOffered["이름-서버"][번호] = { n = 횟수, lv = 그때 레벨 } (없으면 만듦). 같은 레벨에서 2번 이상이면
--   다음 접속 때부터 처음부터 건너뜀(KQG.autoSkip, 저장 안 함)으로 둡니다. 레벨이 바뀌면 기록을 지우고 다시 봅니다.
local NOTOFF_MAX = 2
-- (0.95.1) 레벨이 이만큼 오르기 전에는 기록을 지우지 않습니다. 예전에는 레벨이 1만 바뀌어도 지워서,
--   같은 NPC에게 같은 퀘스트를 레벨마다 다시 받으러 갔습니다(진행 기록 2026-12-10 lv31, 12-13 lv35).
--   같은 계열 퀘스트를 제출·포기하면(그 때문에 안 줬을 수 있음) 그 계열 기록은 바로 지웁니다(TR.OnTurnIn·OnRemoved).
TR.NOTOFF_LV = 5
local function NotOffStore()
  local d = K.DB and K.DB()
  if type(d) ~= "table" then return nil end
  if type(d.notOffered) ~= "table" then d.notOffered = {} end
  local key = CharKey()
  if type(d.notOffered[key]) ~= "table" then d.notOffered[key] = {} end
  return d.notOffered[key]
end

local function CountNotOffered(ids)
  local c = NotOffStore()
  if not c then return end
  local lv = UnitLevel and Num(UnitLevel("player"))
  for _, q in ipairs(ids) do
    q = Num(q)
    if q then
      local rec = c[q]
      local rl = type(rec) == "table" and Num(rec.lv) or nil
      if rl and lv and lv >= rl and lv - rl < TR.NOTOFF_LV then rec.n = (Num(rec.n) or 0) + 1 rec.lv = lv
      else c[q] = { n = 1, lv = lv } end
    end
  end
end

-- 접속 때: 같은 레벨에서 반복된 것은 처음부터 건너뜀, 레벨이 바뀐 기록은 지움 (채팅 알림 없음)
function TR.ApplyNotOffered()
  local c = NotOffStore()
  if not c then return end
  local lv = UnitLevel and Num(UnitLevel("player"))
  K.autoSkip = K.autoSkip or {}
  local any = false
  for q, rec in pairs(c) do
    local rl = type(rec) == "table" and Num(rec.lv) or nil
    if not rl or not lv or lv < rl or lv - rl >= TR.NOTOFF_LV or (K.IsDone and K.IsDone(q)) then
      c[q] = nil
    elseif (Num(rec.n) or 0) >= NOTOFF_MAX then
      K.autoSkip[q] = true
      any = true
    end
  end
  if any and K.MarkDirty then K.MarkDirty() end
end

-- /kqg back·reset: 이유·반복 기록도 지움 (ids가 "all"이면 모두)
function TR.ForgetSkip(ids)
  local d = K.DB and K.DB()
  if type(d) ~= "table" then return end
  if ids == "all" then
    if type(d.skipInfo) == "table" then d.skipInfo = {} end
    if type(d.notOffered) == "table" then d.notOffered[CharKey()] = {} end
    return
  end
  if type(ids) ~= "table" then return end
  local c = type(d.notOffered) == "table" and d.notOffered[CharKey()]
  for _, q in ipairs(ids) do
    if type(d.skipInfo) == "table" then d.skipInfo[q] = nil end
    if type(c) == "table" then c[q] = nil end
  end
end

local function SkipInfo(ids, why)
  if why == "notoffered" then CountNotOffered(ids) return end
  if why ~= "manual" and why ~= "nodialog" then return end
  local d = K.DB and K.DB()
  if type(d) ~= "table" then return end
  if type(d.skipInfo) ~= "table" then d.skipInfo = {} end
  local okT, t = pcall(function() return time and time() end)
  local lv = UnitLevel and Num(UnitLevel("player"))
  for _, q in ipairs(ids) do
    q = Num(q)
    if q then d.skipInfo[q] = { t = okT and Num(t) or nil, why = why, by = CharKey(), lv = lv } end
  end
end

function TR.Skip(ids, why)
  if type(ids) ~= "table" then return end
  pcall(SkipInfo, ids, why)
  for _, q in ipairs(ids) do
    q = Num(q)
    if q then TR.Add({ k = "k", q = q, why = type(why) == "string" and why or nil }, true) end
  end
end

function TR.Tick()
  pcall(TR.CheckGuide)
  pcall(TR.CheckPos)
  pcall(TR.CheckAnchor)
  pcall(TR.Snap)
end

-- 목표 진행: 퀘스트 목록이 바뀔 때 훑어서 오른 것만 기록
function TR.ScanObjectives()
  if not (C_QuestLog and C_QuestLog.GetQuestObjectives) then return end
  local set = K.LogSet and K.LogSet()
  if type(set) ~= "table" then return end
  local record = objReady and TR.On()
  for q in pairs(set) do
    if type(q) == "number" then
      -- (0.58.0) 실패: 받은 뒤 한 번만 (접속 뒤 첫 훑기는 상태만 채움)
      if type(C_QuestLog.IsFailed) == "function" then
        local okF, f = pcall(C_QuestLog.IsFailed, q)
        if okF and not Secret(f) and (f == true or f == 1) then
          if not failSeen[q] then
            failSeen[q] = true
            if record then TR.Add({ k = "f", q = q }, true) end
          end
        end
      end
      local ok, objs = pcall(C_QuestLog.GetQuestObjectives, q)
      if ok and type(objs) == "table" and #objs > 0 then
        local c = objCache[q]
        local fresh = c == nil
        if fresh then c = {} objCache[q] = c end
        local all = true
        for i, o in ipairs(objs) do
          local h, n = Num(o.numFulfilled), Num(o.numRequired)
          if h and n then
            if record and not fresh and c[i] and h > c[i] then
              local nm = o.text
              if type(nm) ~= "string" or Secret(nm) then
                nm = nil
              else   -- "가재: 1/5" → "가재" (수량은 h·n에 따로 있음)
                nm = nm:gsub("%s*:%s*%d+%s*/%s*%d+%s*$", ""):gsub("^%s*%d+%s*/%s*%d+%s*", "")
              end
              TR.Add({ k = "o", q = q, i = i, h = h, n = n, nm = nm }, true)
            end
            c[i] = h
            if h < n then all = false end
          elseif not o.finished then
            all = false
          end
        end
        if all and not c.done then
          c.done = true
          if record and not fresh then TR.Add({ k = "c", q = q }, true) end
        elseif not all then
          c.done = nil
        end
      end
    end
  end
  for q in pairs(objCache) do if not set[q] then objCache[q] = nil end end
  for q in pairs(failSeen) do if not set[q] then failSeen[q] = nil end end
  objReady = true
end

function TR.OnAccept(q)
  q = Num(q)
  if not q or q == 0 then return end
  local lv = UnitLevel and Num(UnitLevel("player"))
  local pl, ps = TR.PlanIndex(q), nil
  if not pl and snapAcc and snapAcc[q] then pl, ps = snapAcc[q], 1 end   -- (0.58.0) 직전 계획에서 찾음
  TR.Add({ k = "a", q = q, lv = lv, pl = pl, ps = ps, g1 = FirstQuest() }, true)
  objCache[q] = nil
  failSeen[q] = nil
end

-- (0.95.1) 같은 계열 퀘스트를 제출·포기하면 그 계열의 "NPC가 안 줌" 기록과 이번 접속 건너뜀을 지움
function TR.ForgetFamily(q)
  local fam = K.Family and K.Family(q)
  if type(fam) ~= "table" then return end
  local d = K.DB and K.DB()
  local c = type(d) == "table" and type(d.notOffered) == "table" and d.notOffered[CharKey()] or nil
  for _, x in ipairs(fam) do
    if x ~= q then
      if type(c) == "table" then c[x] = nil end
      if type(K.autoSkip) == "table" then K.autoSkip[x] = nil end
    end
  end
end

function TR.OnTurnIn(q)
  q = Num(q)
  if not q or q == 0 then return end
  pcall(TR.ForgetFamily, q)
  turnedAt[q] = Now()
  TR.Add({ k = "t", q = q }, true)
  objCache[q] = nil
end

function TR.OnRemoved(q)
  q = Num(q)
  if not q or q == 0 then return end
  pcall(TR.ForgetFamily, q)
  local function Judge()
    local at = turnedAt[q]
    if at and Now() - at <= TR.DROP_WAIT + 1 then return end
    TR.Add({ k = "d", q = q }, true)
  end
  if C_Timer and C_Timer.After then
    C_Timer.After(TR.DROP_WAIT, function() pcall(Judge) end)
  else
    pcall(Judge)
  end
end

-- 명령: /kqg 동선기록 [끄기|켜기|지우기]  (처리했으면 true)
function K.TraceCommand(msg)
  if type(msg) ~= "string" then return false end
  local sub = msg:match("^동선기록%s*(.*)$") or msg:match("^trace%s*(.*)$")
  if not sub then return false end
  local t = DB()
  if not t then return true end
  local say = K.Print or print
  if sub == "끄기" or sub == "off" then
    t.on = false
    say("진행 기록을 껐습니다. 켜기: /kqg 동선기록 켜기")
  elseif sub == "켜기" or sub == "on" then
    t.on = nil
    lastSig = nil
    say("진행 기록을 켰습니다.")
  elseif sub == "지우기" or sub == "clear" then
    local key = CharKey()
    t.chars[key] = nil
    lastSig, lastPos, lastPosAt = nil, nil, nil
    say("이 캐릭터(" .. key .. ")의 진행 기록을 지웠습니다.")
  else
    local c = t.chars[CharKey()]
    local n = c and c.ev and #c.ev or 0
    local first = c and c.ev and c.ev[1]
    say("진행 기록 " .. (t.on == false and "꺼짐" or "켜짐") .. " / 이 캐릭터 " .. n .. "줄"
      .. (c and (c.dropped or 0) > 0 and (" (오래된 " .. c.dropped .. "줄 지움)") or "")
      .. (first and first.t and date and (" / " .. date("%m-%d %H:%M", first.t) .. "부터") or ""))
    say("  /kqg 동선기록 끄기 · 켜기 · 지우기")
  end
  return true
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "QUEST_LOG_UPDATE", "PLAYER_LEVEL_UP" }) do
  pcall(ev.RegisterEvent, ev, e)
end
local scanAt
ev:SetScript("OnEvent", function(_, e, a1, a2)
  if e == "QUEST_ACCEPTED" then
    local q = a2 or a1      -- 클라이언트마다 (index, questID) 또는 (questID)
    if a2 == nil then q = a1 end
    pcall(TR.OnAccept, q)
  elseif e == "QUEST_TURNED_IN" then
    pcall(TR.OnTurnIn, a1)
  elseif e == "QUEST_REMOVED" then
    pcall(TR.OnRemoved, a1)
  elseif e == "QUEST_LOG_UPDATE" then
    if not scanAt and C_Timer and C_Timer.After then
      scanAt = true
      C_Timer.After(0.5, function() scanAt = nil pcall(TR.ScanObjectives) end)
    end
  elseif e == "PLAYER_LEVEL_UP" then
    pcall(TR.Add, { k = "l", lv = Num(a1) }, true)
  elseif e == "PLAYER_LOGIN" then
    pcall(function()
      local fn = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
      local v = fn and fn("KQuestGuide", "Version")
      TR.Add({ k = "s", lv = UnitLevel and Num(UnitLevel("player")), v = type(v) == "string" and v or nil }, true)
    end)
    pcall(TR.ApplyNotOffered)   -- (0.63.2) 수행 불가 반복
    if C_Timer and C_Timer.After then
      C_Timer.After(3, function() pcall(TR.ScanObjectives) end)
    end
    if C_Timer and C_Timer.NewTicker then
      TR.ticker = C_Timer.NewTicker(TR.TICK, TR.Tick)
    end
  end
end)
