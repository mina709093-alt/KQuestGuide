-- (0.96.0) 목적지 약속(S5) + 바뀐 이유(S6): KQG.Commit
--   수락·제출하러 가는 목적지를 한 번 정하면, 아래 해제 조건이 생길 때까지 맨 앞에 둡니다.
--   경로 계산(Planner)은 그 뒤 순서만 정합니다. 진행 중인 퀘스트의 목표는 Active.lua(진행 고정)가 맡습니다.
--   해제 조건 (이때만 자동으로 목적지를 바꿈):
--     done     약속한 퀘스트를 받았거나(수락) 냈음(제출)
--     invalid  받을 수 없게 됨(같은 계열 진행 중·NPC가 안 줌·건너뜀·잠김 등으로 단계에서 빠짐)
--     user     목록에서 단계를 누름·[먼저 하기]·/kqg skip·길 안내(forced)
--     party    파티 협동 순서가 첫 목적지를 바꿈
--     far      지금 첫 후보가 약속한 곳보다 FAR야드 넘게 가깝고, 그 상태가 FAR_T초 넘게 이어짐
--     away     약속한 곳이 이 지도 단계에 없는 채로 AWAY초가 지남(다른 지역으로 감)
--   바로 옆(NEAR야드 안) 단계, 근처 제출(Active)은 약속한 곳보다 앞에 둡니다. 약속은 그대로 남아 다음에 다시 맨 앞.
-- 저장: db.commit = { [캐릭터] = { sig, kind, key, title, map, who, seen = time() } } — /reload 뒤에도 TTL초 동안 유지
-- 바뀐 이유: C.note = { at, why, from, to, gain, undo } — 안내 창 "지금 할 일" 카드에 한 줄(Hud.lua)과 진행 기록 x 줄
-- 되돌리기: /kqg 되돌리기 · 안내 창 [되돌리기] (자동 변경 뒤 UNDO_T초 동안) → 지난 목적지를 직접 고른 것으로

local K = KQG
if type(K) ~= "table" then return end

local C = {}
K.Commit = C
C.TTL = 1800          -- 저장한 약속을 /reload·재접속 뒤 이어 쓰는 시간(초)
C.FAR = 400           -- far 해제: 첫 후보가 이만큼(야드) 넘게 가까울 때
C.FAR_T = 30          -- far 해제: 그 상태가 이 초 넘게 이어질 때
C.AWAY = 600          -- away 해제: 약속한 곳이 단계 목록에 없는 채로 이 초
C.NEAR = 60           -- 이 거리(야드) 안 단계는 약속보다 앞 (Planner NearFirst와 같은 뜻)
C.NOTE_T = 30         -- 바뀐 이유 줄을 보여 주는 시간(초)
C.UNDO_T = 10         -- [되돌리기]를 보여 주는 시간(초)
C.cur = nil           -- 지금 약속 { sig, kind, key, title, map, who }
C.note = nil          -- 지난 변경 { at, why, from = 약속, to = 약속, gain, undo = true/false }
C.farAt, C.awayAt = nil, nil
C.firstSig = nil      -- 지난 적용 뒤 맨 앞 단계 sig (약속 밖 변경도 이유를 적기 위해)
C.applied = false     -- 이번에 약속한 단계를 앞으로 옮겼는지

local function DB() return K.DB and K.DB() or nil end
local function Now() return (GetTime and GetTime()) or 0 end
local function Wall() return (time and time()) or 0 end
local function Me()
  if not UnitName then return nil end
  local ok, n = pcall(UnitName, "player")
  if not ok or type(n) ~= "string" then return nil end
  if type(issecretvalue) == "function" and issecretvalue(n) then return nil end
  return n
end
local function InLog(q) return K.InLog and K.InLog(q) or false end
local function Name(q) return K.QName and K.QName(q) or ("퀘스트 " .. tostring(q)) end

-- 단계 고유 표시: 종류 + 퀘스트 번호(정렬). 같은 NPC라도 맡은 퀘스트가 줄면 같은 약속으로 봄(아래 Find)
local function Sig(g)
  if type(g) ~= "table" then return nil end
  local ids = {}
  for _, q in ipairs(g.quests or {}) do ids[#ids + 1] = q end
  table.sort(ids)
  return tostring(g.kind) .. ":" .. table.concat(ids, ",")
end
C.Sig = Sig

local function Has(list, q)
  for _, x in ipairs(list or {}) do if x == q then return true end end
  return false
end

local function Title(g)
  local q = g and g.quests and g.quests[1]
  if not q then return tostring(g and g.key) end
  local t = Name(q)
  if #g.quests > 1 then t = t .. " 외 " .. (#g.quests - 1) .. "개" end
  return t
end

local function Make(g, who)
  local qs = {}
  for _, q in ipairs(g.quests or {}) do qs[#qs + 1] = q end
  return { sig = Sig(g), kind = g.kind, key = g.key, title = Title(g), map = g.map, who = who, quests = qs }
end

-- 약속 대상이 될 수 있는 단계: 수락·제출 (진행 중 목표는 Active가 맡음)
local function Committable(g)
  return type(g) == "table" and (g.kind == "accept" or g.kind == "turnin") and type(g.quests) == "table" and #g.quests > 0
end

-- 약속한 단계 찾기: sig가 같거나, 같은 key(같은 NPC)에서 약속 퀘스트가 남아 있으면 같은 것으로
local function Find(steps, c)
  for i, g in ipairs(steps) do
    if Sig(g) == c.sig then return i end
  end
  for i, g in ipairs(steps) do
    if g.kind == c.kind and g.key == c.key then
      for _, q in ipairs(c.quests or {}) do if Has(g.quests, q) then return i end end
    end
  end
  return nil
end

-- 약속한 단계가 목록에서 빠진 이유
local function GoneWhy(c)
  local qs = c.quests or {}
  if c.kind == "accept" then
    local all = #qs > 0
    for _, q in ipairs(qs) do
      local done = InLog(q) or (K.IsDone and K.IsDone(q))
      if not done then all = false break end
    end
    if all then return "done" end
  elseif c.kind == "turnin" then
    local any = false
    for _, q in ipairs(qs) do if InLog(q) then any = true break end end
    if not any then return "done" end
  end
  return "invalid"
end

local function Save()
  local d = DB()
  local me = Me()
  if not d or not me then return end
  d.commit = type(d.commit) == "table" and d.commit or {}
  if C.cur then
    local c = C.cur
    d.commit[me] = { sig = c.sig, kind = c.kind, key = c.key, title = c.title, map = c.map, who = c.who,
      quests = c.quests, seen = Wall() }
  else
    d.commit[me] = nil
  end
end

local function Load()
  if C.loaded then return end
  C.loaded = true
  local d = DB()
  local me = Me()
  local s = d and type(d.commit) == "table" and me and d.commit[me]
  if type(s) == "table" and type(s.sig) == "string" and type(s.seen) == "number" and Wall() - s.seen <= C.TTL then
    C.cur = { sig = s.sig, kind = s.kind, key = s.key, title = s.title, map = s.map, who = s.who,
      quests = type(s.quests) == "table" and s.quests or {} }
  elseif d and type(d.commit) == "table" and me then
    d.commit[me] = nil
  end
end

local function Trace(e)
  if K.Trace and K.Trace.Add then pcall(K.Trace.Add, e, true) end
end

-- 바뀐 이유 기록 (from·to는 약속 표, why는 위 해제 조건 또는 경로 규칙 이름)
local UNDO_OK = { far = true, party = true, stray = true, better = true, anear = true, act = true, near = true }
local function Note(why, from, to, gain)
  C.note = { at = Now(), why = why, from = from, to = to, gain = gain, undo = (from ~= nil and UNDO_OK[why]) or false }
  Trace({ k = "x", why = why, from = from and from.sig or nil, to = to and to.sig or nil, gain = gain })
  if C_Timer and C_Timer.After and K.MarkDirty then
    pcall(C_Timer.After, C.UNDO_T + 1, K.MarkDirty)
    pcall(C_Timer.After, C.NOTE_T + 1, K.MarkDirty)
  end
end

function C.Release(why)
  if C.cur then
    Trace({ k = "x", why = why, from = C.cur.sig })
  end
  C.cur, C.farAt, C.awayAt = nil, nil, nil
  Save()
end

-- 규칙 이름(Guide.rule·Planner how) → 바뀐 이유
local function RuleWhy(rule, how)
  if rule == "party" then return "party" end
  if rule == "anear" then return "anear" end
  if rule == "act" then return "act" end
  if rule == "pin" then return "user" end
  if type(how) == "string" then
    if how:find("stray", 1, true) then return "stray" end
    if how:find("better", 1, true) then return "better" end
    if how:find("near", 1, true) then return "near" end
  end
  return nil
end

-- steps에 약속을 적용합니다. o = { pinned, forced, rule, how, nearFirst, activePick }
-- 돌려줌: 새 steps
function K.CommitApply(steps, o)
  o = o or {}
  C.applied = false
  if type(steps) ~= "table" then return steps end
  local d = DB()
  if d and d.commitOff then
    C.cur = nil
    return steps
  end
  Load()
  local now = Now()
  local Dist = type(o.dist) == "function" and function(g)
    local ok, v = pcall(o.dist, g)
    return ok and type(v) == "number" and v or nil
  end or function(g) return type(g.dist) == "number" and g.dist or nil end
  local prevFirst = C.firstSig
  local s1 = steps[1]
  local function Done(out)
    local f = out[1]
    local fs = f and Sig(f) or nil
    -- 약속과 상관없이 맨 앞이 바뀌었는데 이유를 아직 안 적었으면 경로 규칙으로 적음
    if fs ~= prevFirst and prevFirst and not C.noted then
      local w = RuleWhy(o.rule, o.how)
      if w then Note(w, { sig = prevFirst, title = C.firstTitle, key = C.firstKey, kind = C.firstKind }, f and Make(f, "auto") or nil) end
    end
    C.noted = false
    C.firstSig, C.firstTitle, C.firstKey, C.firstKind = fs, f and Title(f) or nil, f and f.key or nil, f and f.kind or nil
    Save()
    return out
  end
  if o.forced then return Done(steps) end
  -- 사용자가 고른 단계: 그것이 새 약속 (수행 단계면 Active가 맡으므로 약속은 풂)
  if o.pinned and s1 and s1.key == o.pinned then
    if Committable(s1) then
      if not (C.cur and C.cur.sig == Sig(s1)) then
        local from = C.cur
        C.cur = Make(s1, "user")
        Note("user", from, C.cur)
        C.noted = true
      else
        C.cur.who = "user"
      end
    elseif C.cur then
      C.Release("user")
    end
    return Done(steps)
  end
  if o.activePick and C.cur then C.Release("user") end
  -- 지금 약속 확인
  if C.cur then
    local c = C.cur
    local i = Find(steps, c)
    if not i then
      -- 이 지도 단계에 없음: 받았거나 낸 것(done), 받을 수 없게 됨(invalid), 다른 지역(away 기다림)
      local why = GoneWhy(c)
      if why == "invalid" and c.map and o.map and c.map ~= o.map then
        C.awayAt = C.awayAt or now
        if now - C.awayAt >= C.AWAY then
          C.Release("away")
        end
        return Done(steps)
      end
      local from = c
      C.Release(why)
      if why == "invalid" then
        Note("invalid", from, nil)
        C.noted = true
      end
    else
      C.awayAt = nil
      local g = steps[i]
      if o.filter and c.kind == "accept" and c.who ~= "user" and i > 1 then
        -- 수락 정리·퀘스트 목록 가득(Flow FullOrder)이 수락을 뒤로 보냄: 지금은 받을 수 없음
        local from = c
        C.Release("invalid")
        Note("invalid", from, nil)
        C.noted = true
      elseif o.rule == "party" and c.who ~= "user" and i > 1 then
        local from = c
        C.Release("party")
        Note("party", from, Committable(steps[1]) and Make(steps[1], "auto") or nil)
        C.noted = true
      else
        local f1 = steps[1]
        local d1, dc = Dist(f1), Dist(g)
        local gain = (i > 1 and d1 and dc) and (dc - d1) or nil
        if c.who ~= "user" and gain and gain >= C.FAR then
          C.farAt = C.farAt or now
          if now - C.farAt >= C.FAR_T then
            local from = c
            C.Release("far")
            Note("far", from, Committable(f1) and Make(f1, "auto") or nil, math.floor(gain + 0.5))
            C.noted = true
          end
        else
          C.farAt = nil
        end
        if C.cur and i > 1 then
          -- 바로 옆 단계·근처 제출은 약속보다 앞 (약속은 다음에 다시 맨 앞)
          local front = 0
          for j = 1, i - 1 do
            local h = steps[j]
            local dh = Dist(h)
            local near = (dh and dh <= C.NEAR) or (o.nearFirst and j == 1 and h.kind == "turnin")
            if near then front = j else break end
          end
          if front < i - 1 then
            table.remove(steps, i)
            table.insert(steps, front + 1, g)
            C.applied = true
          end
          C.cur.key = g.key
        end
      end
    end
  end
  -- 약속이 없으면 맨 앞 수락·제출 단계를 약속으로
  if not C.cur and Committable(steps[1]) then
    C.cur = Make(steps[1], "auto")
    C.farAt, C.awayAt = nil, nil
  end
  return Done(steps)
end

-- 안내 창 한 줄: 최근 NOTE_T초 안의 변경만. 돌려줌: 글, 되돌리기 가능
local TEXT = {
  user = function() return "직접 고른 목표" end,
  invalid = function(n) return "「" .. tostring(n.from and n.from.title) .. "」 받을 수 없게 되어 다음 목적지로" end,
  party = function() return "파티 협동 순서에 맞춰 바꿈" end,
  far = function(n) return "더 가까운 곳부터 (약 " .. tostring(n.gain or "?") .. "야드 절약)" end,
  stray = function(n) return "지금 위치에서 더 가까운 곳으로 바꿈" .. (n.from and n.from.title and (" (전: " .. n.from.title .. ")") or "") end,
  better = function(n) return "전체 동선이 더 짧아 순서를 바꿈" .. (n.from and n.from.title and (" (전: " .. n.from.title .. ")") or "") end,
  anear = function() return "바로 옆 제출부터" end,
  near = function() return "바로 옆 NPC부터" end,
  act = function() return "진행 중인 퀘스트부터" end,
}
function K.CommitNote()
  local n = C.note
  if not n or Now() - n.at > C.NOTE_T then return nil, false end
  local f = TEXT[n.why]
  if not f then return nil, false end
  local ok, t = pcall(f, n)
  if not ok then return nil, false end
  return t, n.undo and (Now() - n.at <= C.UNDO_T) or false
end

-- 되돌리기: 지난 목적지를 직접 고른 것으로 (pin 함수는 KQuestGuide.lua가 넘김: 목록 누르기와 같은 동작)
function K.CommitUndo(pin, steps)
  local n = C.note
  if not (n and n.undo and n.from) then return false end
  local key
  for _, g in ipairs(steps or {}) do
    if Sig(g) == n.from.sig or (n.from.key and g.key == n.from.key) then key = g.key break end
  end
  if not key then return false end
  C.note = nil
  Trace({ k = "x", why = "undo", to = n.from.sig })
  if type(pin) == "function" then pin(key) end
  return true
end

function K.CommitCommand(msg, pin, steps)
  if msg == "되돌리기" or msg == "undo" then
    local ok = K.CommitUndo(pin, steps)
    if K.Print then
      K.Print(ok and "|cfff2b851[길잡이]|r 지난 목적지로 되돌렸습니다." or "|cfff2b851[길잡이]|r 되돌릴 자동 변경이 없습니다.")
    end
    return true
  end
  if msg == "약속" or msg == "commit" then
    local c = C.cur
    if K.Print then
      K.Print("|cfff2b851[길잡이]|r 목적지 약속: " .. (c and (tostring(c.title) .. " (" .. tostring(c.kind) .. ", " .. tostring(c.who) .. ")") or "없음"))
    end
    return true
  end
  return false
end
