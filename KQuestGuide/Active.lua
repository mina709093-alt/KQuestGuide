-- (0.56.0) 진행 고정: KQG.Active
--   지금 안내 중인 퀘스트(Active)를 따로 기억하고, 경로 계산 결과와 상관없이 그 퀘스트의 단계(남은 목표 → 제출)를
--   맨 앞에 둡니다. 퀘스트 선정과 경로 계산을 나눈 것입니다. 경로 계산은 그 뒤 단계(다음 후보)만 정합니다.
--   Active가 바뀌는 때(이것만):
--     * 제출함·포기함(퀘스트 목록에 없음), 실패함(C_QuestLog.IsFailed, 있을 때만)
--     * 사용자가 고름: 목록에서 단계 누르기(pinned), 보류 [먼저 하기](ForceDeferred)
--     * 호위처럼 바로 해야 하는 퀘스트를 방금 받음(KQG.EscortLike)
--     * 사용자가 끄거나 풂: 창 [고정] 버튼·/kqg 고정, /kqg 고정 해제
--   위치·하위 지역·다른 퀘스트 NPC 접근·목표 일부 획득·파티원 위치·경로 재계산으로는 바뀌지 않습니다.
-- KQuestGuide.lua의 Compute 맨 끝(파티 합치기·수락 정리·목록 가득 정리·pinned 뒤)에서 KQG.ActiveApply를 부릅니다.
-- 저장: db.active = { q = 퀘스트, by = 캐릭터, why = 정한 이유(0.58.0) }, db.activeHold(false면 끔, 없으면 켬)
-- (0.58.0) 동선 기록 분석(2026-12-05)에서 찾은 왕복을 줄임:
--   * 경로 계획이 고른 고정 퀘스트(why "plan", 예전 저장분처럼 이유가 없으면 같게 봄)는 목표를 다 하면 풉니다.
--     제출은 경로 계획 자리에 둡니다(예전에는 먼 제출이 맨 앞으로 와서 "목표 → 마을 → 다시 목표" 왕복이 생겼음).
--     직접 고른 퀘스트(pick)와 호위(escort)는 예전처럼 제출까지 고정합니다.
--   * 지금 자리에서 NEAR야드 안의 제출 단계는 고정 단계보다 앞에 둡니다(바로 옆 NPC를 두고 멀리 가지 않게). 수락은 그대로.
--     직접 고른 단계가 맨 앞이거나 호위 중이면 하지 않습니다.
--     (0.58.1) 고정 단계의 목표가 그 제출보다 가까우면(목표 자리에서 하는 중) 옮기지 않습니다.

local K = KQG
if type(K) ~= "table" then return end

local A = {}
K.Active = A
A.NEW = 15            -- 받은 지 이 초 안이면 "방금 받음"
A.accAt = {}          -- [퀘스트] = 받은 시각
A.failSaid = {}       -- 실패 안내를 한 퀘스트
A.lastLoc = nil       -- 지난번 맨 앞 목표 단계의 위치 표시 (같은 목표를 계속 안내)
A.applied = nil       -- 지난 적용 결과: true 맨 앞에 둠, false 이 지도에 단계 없음, nil 고정 없음
A.why = nil           -- 정한 이유 "plan" | "pick" | "escort"
A.NEAR = 150          -- (0.58.0) 이 거리(야드) 안의 제출은 고정 단계보다 앞 (Planner P.LINK와 같은 값)
-- (0.96.0) S3: 150야드 경계에서 들락날락하며 앞뒤가 바뀌던 문제 → 들어갈 때 130, 나갈 때 170 (히스테리시스)
A.NEAR_IN, A.NEAR_OUT = 130, 170
A.nearKeys = {}       -- 지난번 근처 제출로 앞에 둔 단계 key

local function DB() return K.DB and K.DB() or nil end
local function Now() return (GetTime and GetTime()) or 0 end
local function Secret(v)
  if type(issecretvalue) ~= "function" then return false end
  local ok, s = pcall(issecretvalue, v)
  return ok and s and true or false
end
local function Me()
  local n = UnitName and UnitName("player")
  local r = GetRealmName and GetRealmName()
  if type(n) ~= "string" or Secret(n) then return nil end
  if type(r) == "string" and not Secret(r) and r ~= "" then return n .. "-" .. r end
  return n
end
local function Say(t) if K.Print then K.Print(t) end end
local function InLog(q) return K.InLog and K.InLog(q) or false end
local function Complete(q) return K.LogComplete and K.LogComplete(q) or false end
local function Name(q) return K.QName and K.QName(q) or ("퀘스트 " .. tostring(q)) end

function K.ActiveGet()
  local d = DB()
  local a = d and d.active
  if type(a) == "table" and type(a.q) == "number" then return a.q end
  return nil
end

function K.ActiveSet(q, why)
  local d = DB()
  if not d or type(q) ~= "number" then return end
  local old = K.ActiveGet()
  d.active = { q = q, by = Me(), why = why }
  A.why = why
  if old ~= q then A.lastLoc = nil end
end

-- (0.58.0) 정한 이유: 이번 접속 값 → 저장된 값 (예전 저장분은 nil)
local function Why()
  if A.why then return A.why end
  local d = DB()
  local a = d and d.active
  return type(a) == "table" and type(a.why) == "string" and a.why or nil
end

-- (0.58.0) 단계까지의 거리(야드). 다른 지도이거나 모르면 nil
local function StepDist(g)
  local l = type(g) == "table" and g.loc
  if type(l) ~= "table" or type(l[4]) ~= "number" or type(l[5]) ~= "number" or not K.Measure then return nil end
  local m = g.map or (l[3] and K.UiMapOf and K.UiMapOf(l[3]))
  if not m then return nil end
  local ok, dist = pcall(K.Measure, m, l[4], l[5])
  return ok and type(dist) == "number" and dist or nil
end

function K.ActiveRelease()
  local d = DB()
  if d then d.active = nil end
  A.lastLoc, A.applied, A.why = nil, nil, nil
end

local function Failed(q)
  if not (C_QuestLog and type(C_QuestLog.IsFailed) == "function") then return false end
  local ok, f = pcall(C_QuestLog.IsFailed, q)
  return ok and not Secret(f) and (f == true or f == 1)
end

-- 호위처럼 위치 자료 없이 게임 이벤트로 끝나는 퀘스트 (퀘스트별 예외 없음)
--   목록에 있고 미완료, KQG_OBJ 목표 자료가 없음, 게임 목표가 확인되었고 모두 이벤트형(event·log)이거나 없음
function K.EscortLike(q)
  if type(q) ~= "number" or not InLog(q) or Complete(q) then return false end
  local all = rawget(_G, "KQG_OBJ")
  if type(all) == "table" and all[q] then return false end
  local s = K.ObjState and K.ObjState(q)
  if not s or s.unsure then return false end
  for _, o in ipairs(s.list) do
    if o.type ~= "e" then return false end
  end
  return true
end

-- 목표 자료로 위치를 못 정하는 진행 중 퀘스트의 대신할 위치 (BuildPlan 4)가 부름)
--   돌려줌: { { x, y, name, area } } 또는 nil.
--   * KQG_OBJ에 남은(끝나지 않은) 목표 줄이 있으면 nil (그 자료로 안내하거나, 다른 지도의 목표)
--   * 게임 퀘스트 지도 표시(C_QuestLog.GetQuestsOnMap) → 호위 같으면 제출 위치 → 시작 NPC (같은 지도만)
function K.NoDataSpots(q, m)
  if type(q) ~= "number" or not m or not InLog(q) or Complete(q) then return nil end
  local all = rawget(_G, "KQG_OBJ")
  local rows = type(all) == "table" and all[q] or nil
  if rows then
    local dn = K.ObjDoneRows and K.ObjDoneRows(q, rows) or {}
    for i in ipairs(rows) do
      if not dn[i] then return nil end
    end
  end
  local r = K.Q and K.Q[q]
  if not r then return nil end
  local F = K.F or {}
  local st, en = r[F.START], r[F.END]
  local function OnMap(loc)
    return type(loc) == "table" and loc[3] and K.UiMapOf and K.UiMapOf(loc[3]) == m
      and type(loc[4]) == "number" and type(loc[5]) == "number" and loc[4] >= 0 and loc[5] >= 0
  end
  local area
  if r[F.ZONE] and K.UiMapOf and K.UiMapOf(r[F.ZONE]) == m then area = r[F.ZONE]
  elseif OnMap(en) then area = en[3]
  elseif OnMap(st) then area = st[3] end
  local escort = K.EscortLike(q)
  -- 1) 게임이 보여 주는 퀘스트 위치
  if area and C_QuestLog and type(C_QuestLog.GetQuestsOnMap) == "function" then
    local ok, list = pcall(C_QuestLog.GetQuestsOnMap, m)
    if ok and type(list) == "table" then
      for _, p in ipairs(list) do
        if type(p) == "table" and p.questID == q and type(p.x) == "number" and type(p.y) == "number"
          and not Secret(p.x) and not Secret(p.y) and p.x > 0 and p.y > 0 then
          return { { x = p.x * 100, y = p.y * 100, name = escort and "호위: 게임 지도 표시" or "목표: 게임 지도 표시", area = area } }
        end
      end
    end
  end
  if not escort then return nil end
  -- 2) 호위: 목적지(제출 위치) → 시작 NPC
  local npc = OnMap(st) and st[6]
  local nm = "호위 중: " .. ((type(npc) == "string" and npc ~= "") and (npc .. "을(를) ") or "NPC를 ") .. "따라가세요"
  if OnMap(en) then return { { x = en[4], y = en[5], name = nm, area = en[3] } } end
  if OnMap(st) then return { { x = st[4], y = st[5], name = nm, area = st[3] } } end
  return nil
end

local function HasQ(g, q)
  for _, x in ipairs(g.quests or {}) do if x == q then return true end end
  return false
end
-- 이 단계로 Active를 정할 수 있으면 그 퀘스트 (수행 단계의 진행 중 퀘스트, 고른 단계면 제출도)
local function QuestOf(g, turnOK)
  if type(g) ~= "table" or type(g.quests) ~= "table" then return nil end
  if g.kind == "doing" then
    for _, q in ipairs(g.quests) do if InLog(q) and not Complete(q) then return q end end
  elseif turnOK and g.kind == "turnin" then
    for _, q in ipairs(g.quests) do if InLog(q) then return q end end
  end
  return nil
end
local function LocSig(g)
  local l = g and g.loc
  if type(l) ~= "table" then return nil end
  return tostring(l[4]) .. "," .. tostring(l[5]) .. "," .. tostring(l[6])
end

-- 계획(steps)에 Active를 적용합니다. 돌려줌: 새 steps, pinned를 풀어야 하는지
function K.ActiveApply(steps, pinned)
  A.nearFirst = false   -- (0.95.1) 이번에 근처 제출을 고정 단계보다 앞에 뒀는지 (진행 기록 g 줄 rule "anear")
  local d = DB()
  if not d or type(steps) ~= "table" then return steps end
  if d.activeHold == false then
    A.applied = nil
    return steps
  end
  if type(d.active) == "table" and d.active.by and Me() and d.active.by ~= Me() then d.active = nil end   -- 다른 캐릭터
  local q = K.ActiveGet()
  if q and not InLog(q) then
    K.ActiveRelease()      -- 제출·포기
    q = nil
  elseif q and Failed(q) then
    if not A.failSaid[q] then
      A.failSaid[q] = true
      Say("|cfff2b851[진행 고정]|r 「" .. Name(q) .. "」 실패했습니다. 퀘스트를 포기하고 다시 받으세요. 다른 퀘스트로 안내합니다.")
    end
    K.ActiveRelease()
    q = nil
  end
  -- 실패한 퀘스트(호위 실패 등)의 수행 단계는 뒤로: 포기하고 다시 받아야 하므로 그리로 안내하지 않음
  if C_QuestLog and type(C_QuestLog.IsFailed) == "function" then
    local ok2, bad = {}, {}
    for _, g in ipairs(steps) do
      local allBad = g.kind == "doing" and type(g.quests) == "table" and #g.quests > 0
      if allBad then
        for _, x in ipairs(g.quests) do if not Failed(x) then allBad = false break end end
      end
      if allBad then bad[#bad + 1] = g else ok2[#ok2 + 1] = g end
    end
    if #bad > 0 then
      for _, g in ipairs(bad) do ok2[#ok2 + 1] = g end
      steps = ok2
    end
  end
  local unpin = false
  -- 호위처럼 바로 해야 하는 퀘스트를 방금 받았으면 그 퀘스트 (사용자가 지금 받은 것이 가장 새 선택)
  local now = Now()
  for aq, t in pairs(A.accAt) do
    if now - t > A.NEW or not InLog(aq) then
      A.accAt[aq] = nil
    elseif K.EscortLike(aq) then
      A.accAt[aq] = nil
      if aq ~= q then
        K.ActiveSet(aq, "escort")
        q = aq
        unpin = pinned ~= nil
        Say("|cfff2b851[진행 고정]|r 「" .. Name(aq) .. "」 호위가 시작됐습니다. 끝날 때까지 이 퀘스트를 안내합니다.")
      end
    end
  end
  -- 사용자가 고른 단계(맨 앞에 와 있음)
  local g1 = steps[1]
  local pinG
  if not unpin and pinned and g1 and g1.key == pinned then
    local pq = QuestOf(g1, true)
    if not pq then
      A.applied = nil
      return steps, false   -- 수락 단계 등: 고른 대로 둠
    end
    if pq ~= q then
      K.ActiveSet(pq, "pick")
      q = pq
    end
    A.lastLoc = (g1.kind == "doing") and LocSig(g1) or nil   -- 고른 목표를 그대로 맨 앞에
    pinG = g1
  end
  -- (0.58.0) 경로 계획이 고른 고정 퀘스트를 다 끝냈으면 풂: 제출은 경로 계획 자리에서 (먼 제출을 맨 앞으로 옮기지 않음)
  if q and not pinG and Complete(q) then
    local why = Why()
    if why ~= "pick" and why ~= "escort" then
      K.ActiveRelease()
      q = nil
    end
  end
  -- 아직 없으면 경로 계획의 첫 단계가 수행 단계일 때 그 퀘스트
  if not q then
    local nq = QuestOf(steps[1], false)
    if nq and not Failed(nq) then
      K.ActiveSet(nq, "plan")
      q = nq
    end
  end
  if not q then
    A.applied = nil
    return steps, unpin
  end
  local mine, rest = {}, {}
  for _, g in ipairs(steps) do
    if (g.kind == "doing" or g.kind == "turnin") and HasQ(g, q) then mine[#mine + 1] = g else rest[#rest + 1] = g end
  end
  if #mine == 0 then
    -- (0.96.0) 경로 계획이 고른 고정(plan)이 다른 지역 퀘스트면 이 지역에서는 아무것도 붙잡지 못해
    --   목표 사이를 계속 오갔음(2026-12-13 기록: 다른 지역 퀘스트 79363에 3시간 넘게 고정된 채 버섯구름 봉우리에서 4번 전환).
    --   지금 경로 계획의 첫 단계가 이 지도의 수행 단계면 그 퀘스트로 고정을 옮깁니다. 직접 고른 것·호위는 그대로.
    local w = Why()
    local nq = (not pinG and w ~= "pick" and w ~= "escort") and QuestOf(steps[1], false) or nil
    if nq and nq ~= q and not Failed(nq) then
      K.ActiveSet(nq, "plan")
      q = nq
      A.moved = true
      rest = {}
      for _, g in ipairs(steps) do
        if (g.kind == "doing" or g.kind == "turnin") and HasQ(g, q) then mine[#mine + 1] = g else rest[#rest + 1] = g end
      end
    end
  end
  if #mine == 0 then
    A.applied = false        -- 이 지도에 단계가 없음: 고정은 기억만
    return steps, unpin
  end
  -- 지난번 안내하던 목표가 아직 남아 있으면 그 목표부터 (같은 퀘스트 안에서도 목표가 흔들리지 않게)
  if A.lastLoc then
    for i, g in ipairs(mine) do
      if g.kind == "doing" and LocSig(g) == A.lastLoc then
        if i > 1 then
          table.remove(mine, i)
          table.insert(mine, 1, g)
        end
        break
      end
    end
  end
  if pinG and mine[1] ~= pinG then          -- 사용자가 고른 단계가 가장 앞
    for i, g in ipairs(mine) do
      if g == pinG then table.remove(mine, i) table.insert(mine, 1, g) break end
    end
  end
  A.lastLoc = (mine[1].kind == "doing") and LocSig(mine[1]) or nil
  A.applied = true
  -- (0.58.0) 바로 옆(NEAR야드 안) 제출은 고정 단계보다 앞 (수락은 0.56.0처럼 NPC 옆을 지나가도 흔들리지 않게 그대로)
  -- (0.58.1) 고정 단계 목표가 그 제출보다 가까우면(그 자리에서 목표를 하는 중) 옮기지 않음
  local near = {}
  if not pinG and Why() ~= "escort" then
    local keep = {}
    local md = StepDist(mine[1])
    for _, g in ipairs(rest) do
      -- 지금 낼 수 있는 제출만 (Planner의 "받은 뒤·끝낸 뒤 제출" 예정 단계는 순서 조건이 있어 옮기지 않음)
      local ready = g.kind == "turnin" and type(g.quests) == "table" and #g.quests > 0
      if ready then
        for _, x in ipairs(g.quests) do if not Complete(x) then ready = false break end end
      end
      local d = ready and StepDist(g) or nil
      local lim = (g.key and A.nearKeys[g.key]) and A.NEAR_OUT or A.NEAR_IN   -- (0.96.0) 히스테리시스
      if d and d <= lim and (not md or d < md) then near[#near + 1] = g else keep[#keep + 1] = g end
    end
    rest = keep
  end
  A.nearKeys = {}
  for _, g in ipairs(near) do if g.key then A.nearKeys[g.key] = true end end
  A.nearFirst = #near > 0
  local out = {}
  for _, g in ipairs(near) do out[#out + 1] = g end
  for _, g in ipairs(mine) do out[#out + 1] = g end
  for _, g in ipairs(rest) do out[#out + 1] = g end
  return out, unpin
end

-- 지금 맨 앞 단계가 고정한 퀘스트인지 (창 표시)
function K.ActiveShown(g)
  local q = K.ActiveGet()
  return A.applied == true and q ~= nil and type(g) == "table" and HasQ(g, q)
end

function K.ActiveCommand(msg)
  local d = DB()
  if not d then return false end
  if msg == "고정" or msg == "hold" then
    if d.activeHold == false then d.activeHold = nil else d.activeHold = false end
    if d.activeHold == false then K.ActiveRelease() end
    if K.MarkDirty then K.MarkDirty() end
    Say("진행 고정 " .. (d.activeHold == false and "꺼짐 (가까운 순서로 그때그때 안내)" or "켜짐 (지금 퀘스트를 끝낼 때까지 안내)")
      .. "  지금 것만 풀기: /kqg 고정 해제")
    return true
  elseif msg == "고정 해제" or msg == "hold release" then
    local q = K.ActiveGet()
    K.ActiveRelease()
    if K.MarkDirty then K.MarkDirty() end
    Say(q and ("「" .. Name(q) .. "」 고정을 풀었습니다. 경로 계획이 다음 퀘스트를 새로 정합니다.") or "고정한 퀘스트가 없습니다.")
    return true
  end
  return false
end

function K.ActiveDebug()
  local d = DB()
  local q = K.ActiveGet()
  local WHY = { plan = "경로 계획", pick = "직접 고름", escort = "호위 시작" }
  local st = (A.applied == true and "맨 앞") or (A.applied == false and "이 지도에 단계 없음(기억만)") or "-"
  Say("진행 고정: " .. ((d and d.activeHold == false) and "꺼짐" or "켜짐")
    .. (q and (" / 「" .. Name(q) .. "」 (" .. (WHY[A.why] or "저장됨") .. ", " .. st .. ")") or " / 없음")
    .. (q and K.EscortLike(q) and " / 호위" or ""))
end

-- 받은 퀘스트 기록 (QUEST_ACCEPTED: 예전 형식 (목록 번호, 퀘스트 번호), 새 형식 (퀘스트 번호))
if type(CreateFrame) == "function" then
  local ev = CreateFrame("Frame")
  pcall(ev.RegisterEvent, ev, "QUEST_ACCEPTED")
  ev:SetScript("OnEvent", function(_, _, a, b)
    local q = b
    if type(q) ~= "number" or Secret(q) then q = a end
    if type(q) == "number" and not Secret(q) and q > 0 then
      A.accAt[q] = Now()
      if K.MarkDirty then pcall(K.MarkDirty) end
    end
  end)
end
