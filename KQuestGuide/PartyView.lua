-- KQuestGuide 파티 화면 자료 (0.91.0, 파티 모드 재설계 P4)
-- 메인 창 모험 › 파티 페이지(KitPages.lua)가 그릴 내용을 한 표로 만듭니다. 그리기와 계산을 나눠서 시험할 수 있게 합니다.
--   PV.Model() = {
--     phase   "solo" 파티 아님 / "idle" 세션 전 / "wait" 파티원 참여 기다림 / "share" 공유 중 / "ready" 공유 끝(함께 진행 전) / "together" 함께 진행
--     head    { title, sub }                 머리 글 (파티원 수·지역)
--     strip   { kind, title, detail, btn = { 글, 동작 } } 복구 띠 (없으면 nil)
--     join    { name }                       참여 확인(D-4)을 기다리는 중
--     primary { text, act, enabled }         주 단추 하나(D-3): 시작 / 끝내기
--     members { { name, me, status, tone, sub, p, level, detail } }   파티원 카드 (tone: accent/warn/muted/text, detail = 툴팁 한 줄 PM.RowText)
--     cols    { 짧은 이름 }                  퀘스트 표 열(같은 지역 사람, 최대 5)
--     quests  { { qid, title, rank, target, note, tone, cells = { { text, tone } } } }  함께하는 퀘스트(최대 PV.MAX_ROWS)
--     coop    { qid, title, lag, lagText, waitN, needN } 오른쪽 "지금 함께" 칸 (없으면 nil)
--     session { { 이름, 값 } }               세션 칸
--     ledger  { text, sub, lines = { { 글, tone } } }   공유 기록 칸 (lines: 공유 대기 이유·공유 결과 수·최근 공유)
--   }
--   PV.Act(동작, 값): "start" "end" "join" "skip" "new" "discard" "guide"
local KQG = KQG
if not KQG or not KQG.PartyPM then return end

local PM = KQG.PartyPM
local PV = { MAX_ROWS = 12, MAX_COLS = 5 }
KQG.PartyView = PV

local function PS() return KQG.PartySession end
local function PC() return KQG.PartyCoop end

local function Min(sec)
  sec = math.max(0, tonumber(sec) or 0)
  if sec < 60 then return "방금" end
  return math.floor(sec / 60 + 0.5) .. "분 전"
end
local function Left(sec)
  sec = math.max(0, tonumber(sec) or 0)
  if sec < 60 then return math.ceil(sec) .. "초" end
  return math.ceil(sec / 60) .. "분"
end
local function Cut(t, n)
  t = tostring(t or "")
  if #t <= n then return t end
  local s = string.sub(t, 1, n)
  -- UTF-8 글자 중간에서 자르지 않음
  while #s > 0 do
    local c = string.byte(s, #s)
    if c < 0x80 then break end
    if c >= 0xC0 then s = string.sub(s, 1, #s - 1) break end
    s = string.sub(s, 1, #s - 1)
  end
  return s .. "…"
end
PV.Cut = Cut

function PV.Phase()
  local d = KQG.DB()
  local inParty = PM.Conditions()
  if not inParty then return "solo" end
  if not d.partyMode then return "idle" end
  if d.partyQuest then return "together" end
  if not PM.AllPM() then return "wait" end
  local sync = PM.Sync()
  if sync == "sharing" or not PM.AllReady() then return "share" end
  return "ready"
end

-- 복구 띠: 이어 가는 중 > 다시 접속 중인 파티원 > 보관 중인 세션
function PV.Strip(phase)
  local now = GetTime()
  local ps = PS()
  if PM.Recovering() and ps and ps.last then
    return { kind = "resume", title = "이전 파티 세션을 이어갑니다",
      detail = Min(ps.last.ago) .. " 저장 · 공유 다시 안 함 · 맞추는 중", btn = { "새로 시작", "new" } }
  end
  if phase ~= "solo" and phase ~= "idle" then
    for _, m in ipairs(PM.Members()) do
      local st = not m.me and PM.Roster()[PM.Short(m.name)]
      if st and PM.Away(st) then
        local since = st.pmOffAt or st.t or now
        return { kind = "away", title = PM.Short(m.name) .. " 님이 다시 접속하는 중이에요",
          detail = Left(PM.GRACE - (now - since)) .. " 안에 돌아오면 그대로 이어가요" }
      end
    end
  end
  if phase == "idle" and ps and ps.Held then
    local h = ps.Held()
    if h then
      return { kind = "held", title = h.why == "solo" and "파티가 아니라 이어가지 않았어요" or "다른 파티라 이어가지 않았어요",
        detail = "이전 세션은 " .. Left(ps.TTL - h.ago) .. " 동안 보관", btn = { "지금 버리기", "discard" } }
    end
  end
  return nil
end

-- 파티원 카드
function PV.Members(coop)
  local out = {}
  local owner = PM.Owner and PM.Owner()
  local leader = PM.Leader()
  local lag = coop and coop.lag
  for _, m in ipairs(PM.Members()) do
    local nm = PM.Short(m.name)
    local st = m.me and PM.MyStatus() or PM.Roster()[nm]
    local fresh = st and (m.me or GetTime() - (st.t or 0) < PM.Stale)
    local e = { name = nm, me = m.me and true or false, p = 0 }
    local tags = {}
    if leader == nm then tags[#tags + 1] = "파티장" end
    if KQG.PartyActive() and owner == nm then tags[#tags + 1] = "기준" end
    if not st then
      e.status, e.tone, e.sub = "애드온 없음", "muted", "이 애드온을 쓰지 않아요"
    elseif not m.me and PM.Away(st) then
      e.status, e.tone, e.sub = "다시 접속 중", "muted", "돌아오면 그대로 이어가요"
    elseif not fresh then
      e.status, e.tone, e.sub = "응답 없음", "muted", "소식이 끊겼어요"
    else
      if lag and lag.name == nm then e.status, e.tone = "늦음", "warn"
      elseif not st.pm then e.status, e.tone = "참여 전", "muted"
      elseif st.syncing then e.status, e.tone = "공유 중", "warn"
      elseif #tags > 0 then e.status, e.tone = tags[#tags], "accent"
      else e.status, e.tone = (m.me and "나" or "참여"), "text" end
      local zd, zt = tonumber(st.zdone) or 0, tonumber(st.ztotal) or 0
      local mn = KQG.MapName and st.map and st.map > 0 and KQG.MapName(st.map) or nil
      e.sub = (mn and (mn .. " · ") or "") .. (zt > 0 and ("지역 퀘스트 " .. zd .. "/" .. zt) or "지역 진행 모름")
      e.p = zt > 0 and math.min(1, zd / zt) or 0
    end
    if st and not m.me and not PM.NewVer(st) then e.sub = "예전 버전 · " .. e.sub end
    e.level = st and st.level or (UnitLevel and UnitLevel(m.unit)) or nil
    local okD, txt = pcall(PM.RowText, m)
    e.detail = okD and txt ~= "" and txt or nil
    e.tags = tags
    out[#out + 1] = e
  end
  return out
end

-- 퀘스트 표
function PV.Quests(target)
  local pc = PC()
  if not pc then return {}, {} end
  local rows, ppl = pc.Rows()
  local cols = {}
  for i, p in ipairs(ppl) do if i <= PV.MAX_COLS then cols[i] = p.short end end
  local out = {}
  for i, e in ipairs(rows) do
    if i > PV.MAX_ROWS then break end
    local cells = {}
    for c, p in ipairs(ppl) do
      if c > PV.MAX_COLS then break end
      local s = PM.QState(p.name, e.qid)
      local text, tone
      if s == "ready" or s == "done" then text, tone = "완료", "accent"
      elseif s == "have" then
        local _, txt = pc.Progress(p.name, e.qid, s)
        text, tone = txt or "?", (e.lag and e.lag.name == p.short) and "warn" or "text"
      elseif s == "can" then text, tone = "미수락", "muted"
      elseif s == "cant" or s == "prereq" then text, tone = "못 받음", "muted"
      else text, tone = "—", "muted" end
      cells[c] = { text, tone }
    end
    local isT = target and target.qid == e.qid
    local note, tone
    if isT and e.lag then note, tone = "함께 · 늦은 사람 " .. e.lag.name .. " " .. (e.lag.txt or "?"), "warn"
    elseif #e.need == 0 then note, tone = "모두 완료", "accent"
    elseif #e.wait > 0 then note, tone = #e.wait .. "명 기다림", "muted"
    else note, tone = #e.need .. "명 진행 중", "muted" end
    out[#out + 1] = { qid = e.qid, title = PM.Title(e.qid), rank = i, target = isT and true or false, note = note, tone = tone, cells = cells }
  end
  return out, cols
end

function PV.Coop()
  local pc = PC()
  if not (pc and KQG.PartyActive()) then return nil end
  local nq = PM.NextQ and PM.NextQ()
  if nq then
    local e = pc.Eval(nq)
    return { qid = nq, title = PM.Title(nq), lag = e.lag, lagText = e.lag and (e.lag.name .. " " .. (e.lag.txt or "?")) or nil,
      waitN = #e.wait, needN = #e.need, fixed = true }
  end
  local t = pc.Target()
  if not t then return nil end
  return { qid = t.qid, title = PM.Title(t.qid), lag = t.lag, lagText = t.lag and (t.lag.name .. " " .. (t.lag.txt or "?")) or nil,
    waitN = #t.wait, needN = #t.need }
end

function PV.Session(phase)
  local out = {}
  local ps = PS()
  local s = ps and ps.Store and ps.Store()
  local PHASE = { idle = "시작 전", wait = "파티원 참여 기다림", share = "퀘스트 공유 중", ready = "공유 끝 · 함께 진행 준비", together = "함께 진행 중", solo = "파티 아님" }
  out[#out + 1] = { "상태", PHASE[phase] or "-" }
  if s and s.created and KQG.DB().partyMode then
    local f = rawget(_G, "GetServerTime")
    local ok, now = pcall(f or time)
    if ok and type(now) == "number" then
      out[#out + 1] = { "시작", Min(now - s.created) }
    end
  end
  local KO = KQG.DB().partySessionOff and "끔" or "30분 안"
  out[#out + 1] = { "자동 이어가기", KO }
  local nq = PM.NextQ and PM.NextQ()
  if nq then out[#out + 1] = { "다음 퀘스트 지정", Cut(PM.Title(nq), 24) } end   -- (0.92.0) 순서는 자동. /kqg party next로 지정했을 때만
  if PM.lockOrder then out[#out + 1] = { "순서", "잠금" } end
  return out
end

-- (0.92.0) 예전 파티 창 상태 글: 공유 대기 이유, 공유 결과 수, 최근 공유
function PV.ShareLines()
  local out = {}
  if not KQG.DB().partyMode then return out end
  local same, why = PM.AllSameMap()
  if not same then out[#out + 1] = { "공유 대기: " .. tostring(why), "warn" } end
  local r = PM.ShareLine()
  if r then out[#out + 1] = { r, "text" } end
  local last = PM.ShareInfo()
  if last and last ~= "-" then out[#out + 1] = { "최근 공유: " .. last, "muted" } end
  return out
end

function PV.Ledger()
  local pc = PC()
  local n = { req = 0, acc = 0, have = 0, cant = 0 }
  for _, byName in pairs(pc and pc.ledger or {}) do
    for _, e in pairs(byName) do
      local k = type(e) == "table" and e.s or e
      if k == "req" or k == "sent" or k == "busy" or k == "far" then n.req = n.req + 1
      elseif n[k] then n[k] = n[k] + 1 end
    end
  end
  local total = n.req + n.acc + n.have + n.cant
  if total == 0 then return { lines = PV.ShareLines(), text = "아직 공유한 퀘스트가 없어요", sub = "파티원이 받은 퀘스트만 없는 사람에게 공유해요" } end
  return { lines = PV.ShareLines(), text = string.format("요청 %d · 수락 %d · 받음 %d · 못 받음 %d", n.req, n.acc, n.have, n.cant),
    sub = "리로드해도 같은 퀘스트는 다시 공유하지 않아요" }
end

function PV.Model()
  local d = KQG.DB()
  local phase = PV.Phase()
  local inParty, have, need, ms = PM.Conditions()
  local coop = PV.Coop()
  local m = { phase = phase }
  local map = PM.CurMap()
  local mn = KQG.MapName and map and KQG.MapName(map) or nil
  m.head = { title = "파티 세션", sub = inParty and ((#ms) .. "명 · 애드온 " .. have .. "/" .. need .. (mn and (" · " .. mn) or "")) or "파티에 들어가면 시작할 수 있어요" }
  m.strip = PV.Strip(phase)
  m.join = PM.joinAsk and { name = PM.joinAsk.name } or nil
  if d.partyMode then
    m.primary = { text = "파티 세션 끝내기", act = "end", enabled = true }
  else
    m.primary = { text = "파티 세션 시작", act = "start", enabled = inParty and have == need }
  end
  m.coop = coop
  m.members = PV.Members(coop)
  if d.partyMode then
    m.quests, m.cols = PV.Quests(coop)
  else
    m.quests, m.cols = {}, {}
  end
  m.session = PV.Session(phase)
  m.ledger = PV.Ledger()
  local sync, left = PM.Sync()
  local HINT = {
    solo = "파티에 들어가면 파티 세션을 시작할 수 있어요.",
    idle = inParty and have < need and "파티원 모두 이 애드온을 써야 시작할 수 있어요 (" .. have .. "/" .. need .. ")." or "시작하면 파티원이 받은 퀘스트만 서로 공유하고, 가장 늦은 사람에 맞춰 함께 진행해요.",
    wait = "파티원 모두가 참여하면 퀘스트 공유가 시작돼요.",
    share = "퀘스트를 공유하는 중이에요" .. (sync == "sharing" and (left or 0) > 0 and (" (" .. left .. "개 남음)") or "") .. ". 끝나면 자동으로 함께 진행해요.",
    ready = "공유가 끝났어요. 모두 같은 지역에 모이면 함께 진행해요.",
    together = coop and "기다리는 사람이 많은 퀘스트부터 함께 해요." or "같은 지역에서 함께 할 퀘스트가 아직 없어요.",
  }
  m.hint = HINT[phase]
  return m
end

-- 화면 단추
function PV.Act(act, val)
  local d = KQG.DB()
  if act == "start" then return PM.StartMode()
  elseif act == "end" then return PM.EndMode()
  elseif act == "join" then return PM.Join(true)
  elseif act == "skip" then return PM.Join(false)
  elseif act == "new" then
    -- 이어 간 세션 대신 새로: 공유부터 다시
    if d.partyQuest then PM.SetPQ(false, true) end
    PM.SetCore({ sync = nil, shared = false, owner = nil })
    if PS() then PS().Clear() PS().Start() end
    PM.recoverUntil = nil
    if KQG.Print then KQG.Print("파티 세션을 새로 시작합니다. 퀘스트 공유부터 다시 합니다.") end
    PM.Refresh()
    return true
  elseif act == "discard" then
    if PS() then PS().Clear() end
    if KQG.Print then KQG.Print("보관 중이던 이전 파티 세션을 버렸습니다.") end
    return true
  elseif act == "guide" then
    local qid = tonumber(val)
    if not qid then return false end
    if KQG.InLog and KQG.InLog(qid) and KQG.RouteQuest then return KQG.RouteQuest(qid) end
    local R = KQG.RecAPI
    if R and R.GuideTo then return R.GuideTo(qid) end
    return false
  end
  return false
end
