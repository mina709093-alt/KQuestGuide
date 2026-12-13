-- KQuestGuide 파티 협동 (0.90.0, 파티 모드 재설계 P2·P3)
--   공유 기록(원장): 퀘스트×파티원마다 요청 보냄(req)·수락 문구(acc)·실제 목록에 들어옴(have)·바쁨·멂·받을 수 없음(cant).
--     "수락 문구"만으로 받았다고 보지 않고 그 사람 목록(S·L)에 들어와야 have. 세션과 같이 저장(최대 200칸)해
--     /reload 뒤에도 받을 수 없다고 확인된 사람에게 다시 공유하지 않습니다.
--   목표 수량: 새 메시지 O|1|조각|수|번호:a/b.c/d;… (내 목록 중 이 지역 퀘스트 20개까지, 바뀌었을 때·하트비트·전체 답).
--     값이 비밀값이거나 없으면 번호:? (추측하지 않음). 0.89.0 이하는 모르는 종류라 무시합니다.
--   협동 목표(PC.Target): 파티 퀘스트 중, 이 지역 퀘스트를 파티원별 상태로 보고
--     need = 아직 할 일이 있는 사람(진행 중·받을 수 있음), wait = 완료 조건을 채우고 기다리는 사람,
--     ① 기다리는 사람이 많은 것 ② 할 사람이 많은 것 ③ 가장 늦은 사람의 진행률이 낮은 것 ④ 번호 순.
--     2명 이상이 함께할 수 있는 퀘스트만. 선행 필요·받을 수 없음·제출함·모름인 사람은 빼고, 끝낸 사람에게 다시 시키지 않습니다.
local KQG = KQG
if not KQG or not KQG.PartyPM then return end

local PM = KQG.PartyPM
local PC = { ledger = {}, MAX_LEDGER = 200, MAX_O = 20, pend = {} }
KQG.PartyCoop = PC

PC.RANK = { req = 1, busy = 2, far = 2, sent = 2, acc = 3, cant = 4, have = 5 }
PC.TEXT = { req = "공유 요청함", busy = "다른 용무 중", far = "너무 멂", sent = "공유됨", acc = "수락함(확인 중)", cant = "받을 수 없음", have = "받음 확인" }

local function Secret(v)
  if not issecretvalue then return false end
  local ok, s = pcall(issecretvalue, v)
  return (not ok) or s and true or false
end

-- 공유 기록 한 칸. only = true면 이미 기록이 있는 칸만 바꿈(목록에 들어온 모든 퀘스트를 기록하지 않게)
function PC.Mark(qid, name, kind, only)
  if not (qid and name and PC.RANK[kind]) then return end
  local row = PC.ledger[qid]
  if only and not (row and row[name]) then return end
  if not row then
    local n = 0
    for _ in pairs(PC.ledger) do n = n + 1 end
    if n >= PC.MAX_LEDGER then return end
    row = {}
    PC.ledger[qid] = row
  end
  row[name] = { s = kind, t = time() }
end

function PC.Get(qid, name)
  local row = PC.ledger[qid]
  return row and row[name] and row[name].s or nil
end

-- 세션 저장·복구 (PartySession.lua가 부름)
function PC.Save(s) s.ledger = PC.ledger end
function PC.Load(s)
  PC.ledger = type(s.ledger) == "table" and s.ledger or {}
  for qid, row in pairs(PC.ledger) do
    for nm, e in pairs(row) do
      if type(e) == "table" and e.s == "cant" then
        PM.cant[nm] = PM.cant[nm] or {}
        PM.cant[nm][qid] = true
      end
    end
  end
end
function PC.Clear() PC.ledger = {} end

-- 내 목표 수량: { {a, b}, ... } / 알 수 없으면 nil
function PC.MyObj(qid)
  if not (C_QuestLog and C_QuestLog.GetQuestObjectives) then return nil end
  local ok, objs = pcall(C_QuestLog.GetQuestObjectives, qid)
  if not ok or type(objs) ~= "table" or #objs == 0 then return nil end
  local out = {}
  for i = 1, math.min(#objs, 5) do
    local o = objs[i]
    local a, b = o.numFulfilled, o.numRequired
    if Secret(a) or Secret(b) or Secret(o.finished) then return nil end
    if type(b) ~= "number" or b <= 0 then a, b = (o.finished and 1 or 0), 1 end
    if type(a) ~= "number" then a = o.finished and b or 0 end
    out[#out + 1] = { math.max(0, math.min(a, b)), b }
  end
  return out
end

local function Enc(qid, obj)
  if not obj then return qid .. ":?" end
  local p = {}
  for _, o in ipairs(obj) do p[#p + 1] = o[1] .. "/" .. o[2] end
  return qid .. ":" .. table.concat(p, ".")
end

-- 보낼 목록: 내 목록 중 이 지역(공유 판단과 같은 기준) 퀘스트, 번호 순 MAX_O개까지
function PC.MyList()
  local map = PM.CurMap()
  if not map then return {} end
  local Here = PM.Here(map, true)
  local ids = {}
  for qid in pairs(KQG.LogSet and KQG.LogSet() or {}) do
    if Here(qid) then ids[#ids + 1] = qid end
  end
  table.sort(ids)
  local out = {}
  for i = 1, math.min(#ids, PC.MAX_O) do out[i] = Enc(ids[i], PC.MyObj(ids[i])) end
  return out
end

-- Broadcast가 부름. force = 하트비트·전체 답
function PC.SendO(force)
  local d = KQG.DB()
  if not (d.partyMode and IsInGroup and IsInGroup()) then return end
  local any = false
  for _, st in pairs(PM.Roster()) do if st.v2 and st.t and GetTime() - st.t < 120 then any = true end end
  if not any then return end
  local items = PC.MyList()
  local body = table.concat(items, ";")
  -- 같은 내용은 다시 안 보냄. 하트비트·전체 답 때는 파티 퀘스트 중이고 목록이 있을 때만 다시(빠진 메시지 복구)
  if body == PM.last.O and (not force or body == "" or not KQG.PartyActive()) then return end
  PM.last.O = body
  -- 250바이트 안으로 나눔
  local parts, cur = {}, ""
  for _, it in ipairs(items) do
    if cur ~= "" and #cur + 1 + #it > 220 then parts[#parts + 1] = cur cur = it
    else cur = (cur == "" and it) or (cur .. ";" .. it) end
  end
  if cur ~= "" or #parts == 0 then parts[#parts + 1] = cur end
  PM.Drop("O")
  for i, p in ipairs(parts) do PM.Push("O|1|" .. i .. "|" .. #parts .. "|" .. p, "O") end
end

function PC.OnO(sender, msg)
  local i, n, body = string.match(msg, "^O|1|(%d+)|(%d+)|(.*)$")
  local st = PM.Roster()[sender]
  if not (i and st) then return end
  i, n = tonumber(i), tonumber(n)
  local pe = PC.pend[sender]
  if i == 1 or not pe or pe.n ~= n then pe = { n = n, parts = {}, at = GetTime() } PC.pend[sender] = pe end
  pe.parts[i] = body
  for k = 1, n do if pe.parts[k] == nil then return end end
  PC.pend[sender] = nil
  local obj = {}
  for k = 1, n do
    for qid, rest in string.gmatch(pe.parts[k], "(%d+):([%d/%.%?]+)") do
      qid = tonumber(qid)
      if rest == "?" then obj[qid] = false
      else
        local t = {}
        for a, b in string.gmatch(rest, "(%d+)/(%d+)") do t[#t + 1] = { tonumber(a), tonumber(b) } end
        obj[qid] = t
      end
    end
  end
  st.obj, st.tO = obj, GetTime()
  PC.cache = nil
  PM.foKey = nil
end

-- 목표 수량 (나 = name nil): 목록 { {a,b}, ... }, false = 모름, nil = 정보 없음
function PC.Obj(name, qid)
  if not name then return PC.MyObj(qid) or false end
  local st = PM.Roster()[name]
  if not (st and st.obj) then return nil end
  return st.obj[qid]
end

-- 진행률 0~1과 표시 글 "3/10". 상태로 정함: ready=1, can=0, have=목표 수량(모르면 nil)
function PC.Progress(name, qid, state)
  if state == "ready" then return 1, "완료" end
  if state == "can" then return 0, "미수락" end
  if state ~= "have" then return nil end
  local obj = PC.Obj(name, qid)
  if not obj then return nil, "?" end
  local a, b = 0, 0
  for _, o in ipairs(obj) do a, b = a + o[1], b + o[2] end
  if b <= 0 then return nil, "?" end
  return a / b, a .. "/" .. b
end

-- 파티원별 계산 (애드온 사용자, 같은 지도, 정보가 최신)
local function People()
  local out = {}
  local map = PM.CurMap()
  for _, m in ipairs(PM.Members()) do
    if m.me then out[#out + 1] = { name = nil, short = PM.Short(m.name), me = true }
    else
      local nm = PM.Short(m.name)
      local st = PM.Roster()[nm]
      if st and st.v2 and st.t and GetTime() - st.t < 120 and st.map == map then out[#out + 1] = { name = nm, short = nm } end
    end
  end
  return out
end

function PC.Eval(qid, ppl)
  ppl = ppl or People()
  local need, wait, lag = {}, {}, nil
  for _, p in ipairs(ppl) do
    local s = PM.QState(p.name, qid)
    if s == "ready" then wait[#wait + 1] = p.short
    elseif s == "have" or s == "can" then
      local pr, txt = PC.Progress(p.name, qid, s)
      local e = { name = p.short, me = p.me, s = s, p = pr, txt = txt }
      need[#need + 1] = e
      -- 가장 늦은 사람: 진행률이 낮은 사람(모르면 뒤), 같으면 받을 수 있음(아직 안 받음) 먼저, 그다음 이름
      if not lag then lag = e
      else
        local a, b = e.p, lag.p
        local better
        if a and not b then better = true
        elseif a and b and math.abs(a - b) > 1e-9 then better = a < b
        elseif (a == nil) == (b == nil) then
          if e.s ~= lag.s then better = (e.s == "can")
          else better = e.name < lag.name end
        end
        if better then lag = e end
      end
    end
  end
  return { qid = qid, need = need, wait = wait, lag = lag, n = #need + #wait }
end

-- 협동 후보: 같이 있는 파티원(나 포함)이 가진 이 지역 퀘스트
function PC.Candidates(ppl)
  local map = PM.CurMap()
  if not map then return {} end
  local Here = PM.Here(map, true)
  local seen, out = {}, {}
  local function add(q) if not seen[q] and Here(q) then seen[q] = true out[#out + 1] = q end end
  for q in pairs(KQG.LogSet and KQG.LogSet() or {}) do add(q) end
  for _, p in ipairs(ppl) do
    local st = p.name and PM.Roster()[p.name]
    if st and st.ids then for q in pairs(st.ids) do add(q) end end
  end
  table.sort(out)
  return out
end

-- 지금 같이 할 퀘스트. 3초 동안 같은 결과를 씀
-- 두 후보 비교(D-5 ②): 기다리는 사람 많은 것 → 아직 할 사람 많은 것 → 늦은 사람 진행률 낮은 것 → 퀘스트 번호
function PC.Better(e, best)
  if not best then return true end
  local k1 = { #e.wait, #e.need, -(e.lag and e.lag.p or 1) }
  local k2 = { #best.wait, #best.need, -(best.lag and best.lag.p or 1) }
  for i = 1, 3 do
    if k1[i] ~= k2[i] then return k1[i] > k2[i] end
  end
  return e.qid < best.qid
end
function PC.Target()
  local now = GetTime()
  if PC.cache and now - PC.cache.at < 3 then return PC.cache.res end
  local ppl = People()
  local best
  if #ppl >= 2 then
    for _, q in ipairs(PC.Candidates(ppl)) do
      local e = PC.Eval(q, ppl)
      if #e.need >= 1 and e.n >= 2 and PC.Better(e, best) then best = e end
    end
  end
  PC.cache = { at = now, res = best }
  return best
end
-- (0.91.0) 화면 표: 후보 전부(이 지역·누군가 받은 퀘스트)를 같은 순서로. 아무도 할 일이 없는(모두 완료) 것은 뒤로
function PC.Rows(ppl)
  ppl = ppl or People()
  local out = {}
  for _, q in ipairs(PC.Candidates(ppl)) do out[#out + 1] = PC.Eval(q, ppl) end
  table.sort(out, function(a, b)
    local la, lb = #a.need > 0, #b.need > 0
    if la ~= lb then return la end
    return PC.Better(a, b) and not (a.qid == b.qid)
  end)
  return out, ppl
end
PC.People = function() return People() end

-- 파티 창 상태 줄 뒤: " · 늦은 사람 친구2 3/10"
function PC.LagText()
  local t = PC.Target()
  if not (t and t.lag) then return nil end
  return " · 늦은 사람 " .. t.lag.name .. (t.lag.txt and (" " .. t.lag.txt) or "")
end

-- 단계의 "필요:" 뒤에 붙일 글 (협동 목표 퀘스트가 든 단계만)
function PC.NeedNote(g)
  if not KQG.PartyActive() then return nil end
  local t = PC.Target()
  if not t or type(g.quests) ~= "table" then return nil end
  local has = false
  for _, q in ipairs(g.quests) do if q == t.qid then has = true end end
  if not has then return nil end
  local txt = "함께"
  if t.lag and not t.lag.me then txt = txt .. " · 늦은 사람 " .. t.lag.name .. (t.lag.txt and (" " .. t.lag.txt) or "") end
  return txt
end

-- /kqg party q 번호 줄 뒤
function PC.QLine(name, qid)
  local s = PM.QState(name, qid)
  local _, txt = PC.Progress(name, qid, s)
  local out = ""
  if s == "have" and txt then out = out .. " " .. txt end
  local lg = name and PC.Get(qid, name)
  if lg then out = out .. " [" .. (PC.TEXT[lg] or lg) .. "]" end
  return out
end
