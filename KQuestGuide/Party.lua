-- KQuestGuide 파티 기능: 파티 명단과 같은 애드온 사용 여부, 지역 진행도 공유, 퀘스트 자동 공유, 파티 퀘스트(공동 계획)
-- (0.33.0) 공동 계획(PartyMerge), 단계별 필요한 파티원(PartyNeed), 새로 받은 퀘스트 계속 공유, 친구 퀘스트의 선행 안내(PrereqTick),
-- 다른 지도의 파티원은 빼고 계산, 나눠 보내는 메시지 C(완료 퀘스트)·L(긴 퀘스트 목록)·A(받을 수 있는 퀘스트)
local KQG = KQG
if not KQG then return end

local PREFIX = "KQGP"
local FONT_R = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Regular.ttf"
local FONT_B = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Bold.ttf"
local C_TEXT = { 0.949, 0.933, 0.902 }
local ROWS = 5
local STALE = 120

local dbg = { sent = 0, sendFail = 0, lastResult = "-", recv = 0, recvMine = 0, lastRecv = "-", reg = "-", other = 0, errs = {} }
local lastShare = "-"
local lastActiveKey
local SetPartyQuest, Banner
local lockedOwner, partyAnchor, shareLocked
local syncState, syncCount, syncKey, syncChanged = nil, 0, "", 0   -- nil / "sharing" / "ready"
local roster = {}          -- 짧은 이름 -> 받은 정보
local frame
local lastSent, lastReq = 0, 0
local zoneCache = {}       -- 지도 -> { total, level }
-- (0.33.0) 공동 계획
local SYNC_VER = "1"       -- 새 메시지(C: 완료한 퀘스트, L: 퀘스트 목록, A: 받을 수 있는 퀘스트) 형식 번호. 번호가 다르면 무시합니다
local MAX_MSG = 250        -- 애드온 메시지는 255바이트까지라 여유를 둡니다
local shareKnown = nil     -- 공유가 끝난 뒤의 내 퀘스트 목록 (그 뒤에 새로 받은 퀘스트만 공유)
local shareHinted = {}     -- 자동 공유를 못 해서 "공유하기" 안내를 한 퀘스트
local prereqTold = {}      -- 선행을 안내한 친구 퀘스트
local pendList = {}        -- 조각으로 오는 C/L 메시지 임시 보관

-- (0.53.0) 통신 정리: 송신 큐, 바뀌었을 때만 보내기, 요청에는 답만 하기, 해시로 빠진 메시지 복구, 공유 결과 확인, 측정.
-- 메인 청크 local 수를 늘리지 않으려고 새 상태는 이 표 하나에 모읍니다.
local PM = {
  q = {}, GAP = 0.25, pauseUntil = 0, pumpAcc = 0,  -- 송신 큐: 0.25초에 1개, 실패하면 2초 쉼, 같은 메시지 3번 실패하면 버림
  -- (0.88.0) 게임 제한(접두어당 10개 묶음, 1초에 1개 회복, warcraft.wiki.gg)에 맞춘 토큰. 다 쓰면 1초에 1개
  tok = 10, TOK_MAX = 10, TOK_RATE = 1,
  -- (0.88.0) 파티 모드를 켰던 파티원의 파티 모드가 꺼져 보여도(/reload·재접속 뒤) 이 시간 동안은 돌아오기를 기다림.
  -- 직접 끈 경우(E|3|…|END)는 바로 꺼진 것으로 봄
  GRACE = 300,
  last = {},              -- 종류 -> 마지막으로 보낸 내용 (같으면 다시 안 보냄)
  beat = 0, BEAT = 60,    -- 하트비트 (예전 30초)
  replyAt = nil, lastReply = -99, lastFull = -99, REPLY_GAP = 5, FULL_GAP = 20,
  askAt = {},             -- 파티원 -> 마지막으로 Y(그 사람에게 다시 보내 달라) 요청한 시각
  dirtyAt = nil,          -- 퀘스트 목록 등이 바뀐 뒤 묶어서 한 번 계산할 시각
  cant = {},              -- [이름][퀘스트] = true : 공유 결과로 그 사람이 받을 수 없다고 확인된 퀘스트
  tries = {}, retryAt = {},
  push = nil,             -- 결과를 기다리는 공유 { qid, at, wait, need = {이름=true}, got = {} }
}
KQG.PartyPM = PM          -- 시험·진단용
local function PS() return KQG.PartySession end   -- (0.89.0) 세션 저장·복구 (PartySession.lua)
local function PC() return KQG.PartyCoop end      -- (0.90.0) 공유 기록·목표 수량·협동 목표 (PartyCoop.lua)

function PM.ResetStat()
  PM.stat = { t0 = GetTime(), sent = {}, bytes = 0, replaced = 0, retry = 0, drop = 0, recv = {}, recvBytes = 0,
    dup = 0, mismatch = 0, asks = 0, sync = {}, pmAt = PM.stat and PM.stat.pmAt or nil,
    shareN = 0, shareOk = 0, shareBusy = 0, shareCant = 0, shareStart = nil, shareEnd = nil, unread = 0, lastUnread = nil }
end
PM.ResetStat()

local function Secret(v)
  if not issecretvalue then return false end
  local ok, s = pcall(issecretvalue, v)
  return (not ok) or s and true or false
end

local function Print(t)
  if KQG.Print then KQG.Print(t) end
end

-- 캐릭터 이름만 남깁니다. 이 서버는 보낸 사람 이름 뒤에 칭호("학살자" 등)가 붙어 오기도 해서
-- 공백 뒤는 잘라 내고, 서버 이름(-서버)도 뗍니다. (캐릭터 이름에는 공백이 들어갈 수 없습니다.)
local function Short(name)
  if not name then return "" end
  name = tostring(name)
  name = string.gsub(name, "%-.*$", "")
  name = string.gsub(name, "\194\160", " ")
  name = string.gsub(name, "%s.*$", "")
  return name
end

local function SetF(fs, size, bold)
  pcall(fs.SetFont, fs, bold and FONT_B or FONT_R, size or 12)
  return fs
end
local function Solid(tex, r, g, b, a)
  if tex.SetColorTexture then tex:SetColorTexture(r, g, b, a or 1)
  else tex:SetTexture("Interface\\Buttons\\WHITE8X8") tex:SetVertexColor(r, g, b, a or 1) end
end

local function InParty()
  return (IsInGroup and IsInGroup()) and true or false
end

-- (0.71.2) 인스턴스(던전 찾기) 파티는 INSTANCE_CHAT으로 보냅니다(SangsuData·TraceShare와 같은 규칙).
local function Channel()
  if IsInGroup and LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
  if IsInRaid and IsInRaid() then return "RAID" end
  return "PARTY"
end

-- 결과: "ok" / "fail"(게임이 거절, 이 클라이언트는 0이 성공인 숫자를 돌려줌) / "err"(함수 없음·오류)
local function RawSend(msg, chan, target)
  local fn = (C_ChatInfo and C_ChatInfo.SendAddonMessage) or SendAddonMessage
  if not fn then dbg.lastResult = "함수 없음" return "err" end
  local ok, res = pcall(fn, PREFIX, msg, chan, target)
  dbg.sent = dbg.sent + 1
  if not ok then
    dbg.sendFail = dbg.sendFail + 1
    dbg.lastResult = "오류: " .. tostring(res)
    return "err"
  end
  dbg.lastResult = chan .. " 결과=" .. tostring(res)
  if res ~= nil and res ~= 0 and res ~= true then dbg.sendFail = dbg.sendFail + 1 return "fail" end
  return "ok"
end

-- (0.53.0) 바로 보내지 않고 큐에 넣습니다. 같은 묶음(grp)이 큐에 남아 있으면 지우고 새 내용만 보냅니다.
function PM.Drop(grp)
  local q = PM.q
  for i = #q, 1, -1 do
    if q[i].grp == grp then table.remove(q, i) PM.stat.replaced = PM.stat.replaced + 1 end
  end
end
function PM.Push(msg, grp)
  PM.q[#PM.q + 1] = { msg = msg, grp = grp, tries = 0 }
end

-- 큐의 맨 앞 하나를 보냅니다. 거절되면 남겨 두고 2초 쉬며, 같은 메시지가 3번 거절되면 버립니다(무한 재전송 방지).
function PM.SendOne()
  local item = PM.q[1]
  if not item then return false end
  local r = RawSend(item.msg, Channel())
  local s = PM.stat
  PM.lastFail = (r ~= "ok")
  if r == "ok" then
    table.remove(PM.q, 1)
    local k = string.sub(item.msg, 1, 1)
    s.sent[k] = (s.sent[k] or 0) + 1
    s.bytes = s.bytes + #item.msg
  elseif r == "fail" then
    item.tries = item.tries + 1
    s.retry = s.retry + 1
    PM.pauseUntil = GetTime() + 2
    if item.tries >= 3 then table.remove(PM.q, 1) s.drop = s.drop + 1 end
  else
    table.remove(PM.q, 1)
    s.drop = s.drop + 1
    PM.pauseUntil = GetTime() + 2
  end
  return true
end

function PM.Pump(el)
  el = el or 0
  PM.tok = math.min(PM.TOK_MAX, PM.tok + el * PM.TOK_RATE)
  PM.pumpAcc = PM.pumpAcc + el
  if PM.pumpAcc < PM.GAP then return end
  PM.pumpAcc = 0
  if #PM.q == 0 then return end
  if not InParty() then PM.q = {} return end
  if GetTime() < PM.pauseUntil then return end
  if PM.tok < 1 then return end   -- (0.88.0) 묶음을 다 썼으면 회복될 때까지 기다림(예전에는 보내고 결과 3을 받음)
  PM.tok = PM.tok - 1
  if PM.SendOne() and PM.lastFail then PM.tok = 0 end   -- 게임이 거절했으면 묶음이 빈 것으로 봄
end

-- 시험용: 큐를 간격 없이 모두 보냅니다
function PM.Flush()
  local n = 0
  while #PM.q > 0 and n < 500 do PM.SendOne() n = n + 1 end
end

-- 파티(레이드) 채널로만 보냅니다. (귓속말 보조 전송은 "접속해 있지 않습니다" 알림이 계속 떠서 뺐습니다.)
local function Send(msg, grp)
  if not InParty() then return end
  if grp then PM.Drop(grp) end
  PM.Push(msg, grp)
end

-- 내 지역 진행도 (현재 지도의 사용 가능한 퀘스트 중 완료한 수)
local function ZoneProgress(map)
  if not map then return 0, 0 end
  local Q, F = KQG.Q, KQG.F
  local lvl = UnitLevel("player") or 1
  local c = zoneCache[map]
  if not c or c.level ~= lvl then
    local ids = {}
    for id, r in pairs(Q) do
      if type(r) == "table" and (r[F.LVL] or 0) > 0 and r[F.ZONE] and KQG.UiMapOf(r[F.ZONE]) == map
        and (r[F.MIN] or r[F.LVL] or 0) <= lvl + 3
        and KQG.Bit(r[F.RACES], KQG.RaceBit()) and KQG.Bit(r[F.CLASSES], KQG.ClassBit()) then
        ids[#ids + 1] = id
      end
    end
    c = { ids = ids, level = lvl }
    zoneCache[map] = c
  end
  local done = 0
  for _, id in ipairs(c.ids) do
    if KQG.IsDone(id) then done = done + 1 end
  end
  return done, #c.ids
end

local function CurMap()
  local m
  pcall(function() m = C_Map.GetBestMapForUnit("player") end)
  return m
end

-- (0.71.2) 퀘스트 수 = 보내는 퀘스트 번호 목록(MyIds)과 같은 집합 KQG.LogSet()의 개수.
-- 예전에는 옛 전역 GetNumQuestLogEntries만 읽어 이 클라이언트에서 늘 0이었고, 그래서 목록이 길어
-- 나눠 보낼 때(L 메시지) 받는 쪽이 목록을 지웠다가 다시 채우며 깜빡였습니다.
local function LogCount()
  local set = KQG.LogSet and KQG.LogSet()
  if type(set) == "table" then
    local n = 0
    for _ in pairs(set) do n = n + 1 end
    return n
  end
  local n = 0
  pcall(function()
    local CQ = C_QuestLog
    local f = (CQ and CQ.GetNumQuestLogEntries) or rawget(_G, "GetNumQuestLogEntries")
    local _, q = f()
    if type(q) == "number" and not Secret(q) then n = q end
  end)
  return n
end

local function MyStatus()
  local map = CurMap()
  local done, total = ZoneProgress(map)
  local ver = "?"
  pcall(function()
    local g = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    ver = g and g("KQuestGuide", "Version") or "?"
  end)
  local d = KQG.DB()
  return { ver = ver, level = UnitLevel("player") or 0, map = map or 0, log = LogCount(), zdone = done, ztotal = total, t = GetTime(), pm = d.partyMode and true or false, pq = d.partyQuest and true or false,
    syncing = (d.partyMode and not shareLocked and syncState ~= "ready") and true or false }
end

local function MyIds()
  local t = {}
  local set = KQG.LogSet and KQG.LogSet() or {}
  for id in pairs(set) do t[#t + 1] = id end
  table.sort(t)
  return table.concat(t, ",")
end

-- 상태 메시지. 퀘스트 목록이 길어 255바이트를 넘으면 목록을 비워 보내고, 목록은 L 메시지로 나눠 보냅니다(0.33.0)
local function Encode(st)
  local function Make(ids)
    return table.concat({ "S", st.ver, st.level, st.map, st.log, st.zdone, st.ztotal, ids, (st.pm and (st.syncing and 2 or 1) or 0), st.pq and 1 or 0 }, "|")
  end
  local msg = Make(MyIds())
  if #msg > MAX_MSG then return Make(""), true end
  return msg, false
end

-- 번호 목록을 30개씩 나눠 보냅니다: "<종류>|<형식 번호>|<조각>|<조각 수>|번호,번호,..." (예전 버전은 모르는 종류라 무시)
local function SendList(kind, ids)
  if not InParty() then return end
  PM.Drop(kind)   -- (0.53.0) 아직 안 나간 같은 종류 조각은 버리고 새 목록만
  local per = 30
  local n = math.max(1, math.ceil(#ids / per))
  for i = 1, n do
    local part = {}
    for j = (i - 1) * per + 1, math.min(#ids, i * per) do part[#part + 1] = ids[j] end
    PM.Push(kind .. "|" .. SYNC_VER .. "|" .. i .. "|" .. n .. "|" .. table.concat(part, ","), kind)
  end
end

-- (0.53.0) 상태 해시: S 본문, C·A·W 목록 글을 이어 붙인 글의 체크섬 (SangsuData와 같은 방식, 비트 연산 없음)
function PM.Hash(s, c, a, w, n)
  local t = (s or "") .. ";" .. (c or "") .. ";" .. (a or "") .. ";" .. (w or "")
  if n and n ~= "" then t = t .. ";" .. n end   -- (0.53.0 5단계) 선행 필요 목록 N은 있을 때만 붙임
  local h = 0
  for i = 1, #t do h = (h * 31 + string.byte(t, i)) % 16777213 end
  return tostring(h)
end

local function SortedLog(onlyComplete)
  local t = {}
  for id in pairs(KQG.LogSet and KQG.LogSet() or {}) do
    if not onlyComplete or (KQG.LogComplete and KQG.LogComplete(id)) then t[#t + 1] = id end
  end
  table.sort(t)
  return t
end

-- 예전 버전(0.52.x 이하) 파티원이 있는지. 예전 버전은 S를 받을 때 C·A를 지우므로 S와 같이 다시 보내야 합니다.
function PM.HasOld()
  for _, st in pairs(roster) do
    if not st.v2 and st.t and GetTime() - st.t < STALE then return true end
  end
  return false
end

-- (0.53.0) 방송. mode: nil = 바뀐 종류만, "beat" = 하트비트(S는 꼭), "full" = 전부(요청에 대한 답).
-- 예전에는 퀘스트 목록 갱신·요청마다 S·C·A를 모두 다시 보냈습니다. true는 "full"로 봅니다(예전 호출 호환).
local function Broadcast(mode)
  if mode == true then mode = "full" end
  if mode == "full" then PM.last.U = nil end
  if not InParty() then return end
  local now = GetTime()
  local msg, cut = Encode(MyStatus())
  local sKey = msg .. "#" .. (cut and MyIds() or "")
  local cIds = SortedLog(true)   -- (0.33.0) 완료한(제출만 남은) 퀘스트: "필요:" 표시용
  -- (0.33.0) 내 계산으로 지금 받을 수 있는 퀘스트(내 수락 단계, 파티원 단계 제외): 친구의 "필요:" 판단용
  local acc, seen = {}, {}
  for _, g in ipairs(KQG.StepsRaw and KQG.StepsRaw() or {}) do
    if g.kind == "accept" and not g.who then
      for _, q in ipairs(g.quests or {}) do if not seen[q] then seen[q] = true acc[#acc + 1] = q end end
    end
  end
  table.sort(acc)
  local wIds = PM.WantList and PM.WantList() or {}
  local nIds = PM.NeedList and PM.NeedList() or {}
  if PM.MyDiff then PM.MyDiff(acc, wIds) end
  local cs, as, ws, ns = table.concat(cIds, ","), table.concat(acc, ","), table.concat(wIds, ","), table.concat(nIds, ",")
  local full, old = (mode == "full"), PM.HasOld()
  local L = PM.last
  local sendS = full or mode == "beat" or sKey ~= L.S
  local sendC = full or cs ~= L.C or (sendS and old)
  local sendA = full or as ~= L.A or (sendS and old)
  local sendW = full or ws ~= L.W
  local sendN = full or ns ~= (L.N or "")
  if sendS then
    Send(msg, "S")
    if cut then SendList("L", SortedLog(false)) end
    L.S = sKey
  end
  if sendC then SendList("C", cIds) L.C = cs end
  if sendA then SendList("A", acc) L.A = as end
  if sendW then SendList("W", wIds) L.W = ws end
  if sendN then SendList("N", nIds) L.N = ns end
  if PC() then pcall(PC().SendO, full or mode == "beat") end   -- (0.90.0) 목표 수량(O), 해시에는 넣지 않음(0.88·0.89와 해시가 같도록)
  if sendS or sendC or sendA or sendW or sendN then
    -- 새 버전끼리 빠진 메시지를 알아채도록 해시를 붙입니다(예전 버전은 모르는 종류라 무시)
    Send("H|2|" .. PM.Hash(msg, cs, as, ws, ns), "H")
    PM.beat = now
    lastSent = now
  end
end

-- C/L/A/W 메시지 받기 (모든 조각이 모이면 반영)
local function RecvList(sender, msg)
  local kind, ver, i, n, ids = string.match(msg, "^(%a)|(%d+)|(%d+)|(%d+)|([%d,]*)$")
  if not kind or ver ~= SYNC_VER then return end   -- 형식이 다른(새) 버전의 메시지는 무시
  i, n = tonumber(i), tonumber(n)
  local key = sender .. kind
  local pe = pendList[key]
  if i == 1 or not pe or pe.n ~= n then pe = { n = n, parts = {}, at = GetTime() } pendList[key] = pe end
  pe.parts[i] = ids
  for k = 1, n do if pe.parts[k] == nil then return end end
  pendList[key] = nil
  local set = {}
  for k = 1, n do for id in string.gmatch(pe.parts[k], "%d+") do set[tonumber(id)] = true end end
  local st = roster[sender]
  if not st then return end
  local raw = table.concat(pe.parts, ",", 1, n)
  if kind == "C" then
    st.done = set st.rawC = raw st.tC = GetTime()
    PM.MarkC(st)
  elseif kind == "L" then PM.SetIds(sender, st, set)
  elseif kind == "A" then st.acc = set st.rawA = raw st.tA = GetTime()
  elseif kind == "W" then st.want = set st.rawW = raw st.tW = GetTime() st.v2 = true
  elseif kind == "N" then st.need = set st.rawN = raw st.v2 = true end
  if PM.CheckSync then PM.CheckSync(sender, st) end
end

-- 모두에게 "내게 상태를 보내 달라" (예전 버전도 알아듣는 R). 5초에 한 번까지
local function Request()
  local now = GetTime()
  if now - lastReq < 5 then return end
  lastReq = now
  Send("R", "R")
end

-- (0.53.0) 한 사람에게만 다시 보내 달라고 합니다(새 버전끼리, 10초에 한 번까지)
function PM.Ask(name)
  local now = GetTime()
  if PM.askAt[name] and now - PM.askAt[name] < 10 then return end
  PM.askAt[name] = now
  PM.stat.asks = PM.stat.asks + 1
  Send("Y|2|" .. name, "Y" .. name)
end

-- 요청에 대한 답은 0.5초 뒤 한 번, 5초에 한 번까지. 예전 R은 20초 안에 이미 전부 보냈으면 바뀐 것만 보냅니다
-- (예전 버전 파티원은 퀘스트 목록이 갱신될 때마다 R을 보내기 때문).
function PM.ReplyLater(mustFull)
  local now = GetTime()
  local at = math.max(now + 0.5, PM.lastReply + PM.REPLY_GAP)
  if not PM.replyAt or at < PM.replyAt then PM.replyAt = at end
  if mustFull then PM.replyFull = true end
end

-- 첫 동기화 시간: 파티 모드를 켠 뒤 그 사람의 S·C·A(새 버전은 W까지)를 모두 받은 때
function PM.CheckSync(name, st)
  local s = PM.stat
  if not s.pmAt or s.sync[name] then return end
  local function after(t) return t and t >= s.pmAt end
  if after(st.tS) and after(st.tC) and after(st.tA) and (not st.v2 or after(st.tW)) then
    s.sync[name] = GetTime() - s.pmAt
  end
end

local function Members()
  local list = {}
  local me = UnitName("player")
  list[#list + 1] = { name = me, unit = "player", me = true }
  if InParty() then
    local raid = IsInRaid and IsInRaid()
    local n = (GetNumGroupMembers and GetNumGroupMembers()) or 0
    for i = 1, n do
      local unit = raid and ("raid" .. i) or ("party" .. i)
      if UnitExists(unit) and not UnitIsUnit(unit, "player") then
        list[#list + 1] = { name = UnitName(unit), unit = unit }
      end
    end
  end
  return list
end

-- (0.53.0 5단계) 파티원별 퀘스트 상태. 각자 보낸 메시지(S·L 목록, C 완료, A·W 받을 수 있음, N 선행 필요)와
-- 공유 결과로만 정하고, 다른 사람의 값으로 덮어쓰지 않습니다. 저장하지 않습니다(메모리만).
--   none 없음 / can 받을 수 있음 / cant 받을 수 없음 / prereq 선행 필요 / have 진행 중 / ready 완료 조건 충족 / done 제출함 / drop 포기
PM.QUIET = 90   -- 이만큼 아무 메시지가 없으면 "응답 없음" (하트비트 60초 + 여유)
PM.STATE_TEXT = { none = "없음", can = "받을 수 있음", cant = "받을 수 없음", prereq = "선행 필요", have = "진행 중",
  ready = "완료 조건 충족", done = "제출함", drop = "포기" }
PM.myHist, PM.myAcc, PM.myWant = {}, {}, {}

local function Mark(st, qid, state)
  st.hist = st.hist or {}
  st.hist[qid] = state
  st.chg = { q = qid, s = state, t = GetTime() }
end

-- 목록을 새로 받으면 이전 목록과 비교: 빠진 퀘스트는 완료 조건을 채운 적이 있으면 제출함, 아니면 포기.
-- 공유 결과로 임시로 넣은 퀘스트(prov)가 빠진 것은 아직 목록에 반영이 안 된 것이라 아무것도 하지 않습니다.
function PM.SetIds(name, st, set)
  local old = st.ids
  if old and set then
    st.everC = st.everC or {}
    st.prov = st.prov or {}
    for qid in pairs(old) do
      if not set[qid] then
        if st.prov[qid] then
          -- 임시 값은 다음 목록까지만
        elseif st.everC[qid] or (st.done and st.done[qid]) then Mark(st, qid, "done")
        else Mark(st, qid, "drop") end
        st.everC[qid] = nil
      end
    end
    for qid in pairs(set) do
      if st.prov[qid] and PC() then PC().Mark(qid, name, "have", true) end   -- (0.90.0) 공유로 임시로 넣었던 퀘스트가 실제 목록에 옴
      if not old[qid] then
        if PC() then PC().Mark(qid, name, "have", true) end   -- (0.90.0) 목록에 실제로 들어옴 = 받음 확인
        if st.hist then st.hist[qid] = nil end
        if not st.prov[qid] then st.chg = { q = qid, s = "have", t = GetTime() } end
      end
    end
    st.prov = {}
  end
  st.ids = set
  PM.MarkC(st)
end

-- 목록에 있는 퀘스트가 완료 목록(C)에 한 번이라도 있었으면 기억 (제출과 포기를 가르는 데 씀)
function PM.MarkC(st)
  if not (st.ids and st.done) then return end
  st.everC = st.everC or {}
  for qid in pairs(st.done) do if st.ids[qid] then st.everC[qid] = true end end
end

-- 내 쪽: 방송 때 내 목록 변화를 기록하고, 받을 수 있는 퀘스트(수락 단계·받고 싶은 목록)를 기억
function PM.MyDiff(acc, want)
  local cur = KQG.LogSet and KQG.LogSet() or {}
  local old = PM.myLog
  if old then
    for qid in pairs(old) do
      if not cur[qid] then PM.myHist[qid] = (KQG.IsDone and KQG.IsDone(qid)) and "done" or "drop" end
    end
  end
  local copy = {}
  for qid in pairs(cur) do copy[qid] = true PM.myHist[qid] = nil end
  PM.myLog = copy
  PM.myAcc, PM.myWant = {}, {}
  for _, q in ipairs(acc or {}) do PM.myAcc[q] = true end
  for _, q in ipairs(want or {}) do PM.myWant[q] = true end
end

-- 친구에게 있는데 나는 선행이 없어 받을 수 없는 퀘스트 (N 메시지, 새 버전끼리: 친구 쪽에서 내 상태를 "선행 필요"로 보게 함)
function PM.NeedList()
  local d = KQG.DB()
  local out, seen = {}, {}
  if not (d and d.partyMode and KQG.PrereqChain) then return out end
  local mine = KQG.LogSet and KQG.LogSet() or {}
  for _, st in pairs(roster) do
    if st.ids and st.t and GetTime() - st.t < STALE then
      for qid in pairs(st.ids) do
        if not seen[qid] and not mine[qid] then
          seen[qid] = true
          if KQG.PrereqChain(qid) then out[#out + 1] = qid end
        end
      end
    end
  end
  table.sort(out)
  return out
end

-- 응답 없음: 마지막 메시지 뒤 PM.QUIET초가 지남
function PM.Quiet(st)
  return not (st and st.t and GetTime() - st.t < PM.QUIET)
end

-- (0.88.0) 0.53.0 이상(새 통신)인지 S의 버전 글로 판단. H·W를 받기 전에도 알 수 있어서
-- 접속 직후 예전 규칙("목록에 없으면 필요")으로 공유하던 것을 막습니다. 모르면 false
function PM.NewVer(st)
  if not st then return false end
  if st.v2 then return true end
  local a, b = string.match(tostring(st.ver or ""), "^(%d+)%.(%d+)")
  a, b = tonumber(a), tonumber(b)
  if not a then return false end
  return a > 0 or b >= 53
end

-- (0.88.0) 파티 모드를 켰던 파티원이 /reload·재접속으로 꺼져 보이거나 소식이 끊겨도 PM.GRACE초 동안은
-- "돌아오는 중"으로 봅니다(파티 퀘스트·공유 완료 상태를 풀지 않음). 직접 끈 경우(END)는 아님
function PM.Away(st)
  if not (st and st.wasPm) or st.ended then return false end
  if st.pm and st.t and GetTime() - st.t < STALE then return false end   -- 켜져 있고 소식도 있음 = 돌아옴
  local since = (not st.pm and st.pmOffAt) or st.t or 0
  return GetTime() - since < PM.GRACE
end

-- 이름의 퀘스트 상태. 그 파티원 정보가 없거나 오래됐으면 nil (모름)
function PM.QState(name, qid)
  if not qid then return nil end
  if not name or Short(name) == Short(UnitName("player")) then
    local set = KQG.LogSet and KQG.LogSet() or {}
    if set[qid] then return (KQG.LogComplete and KQG.LogComplete(qid)) and "ready" or "have" end
    if KQG.IsDone and KQG.IsDone(qid) then return "done" end
    if PM.myHist[qid] then return PM.myHist[qid] end
    if KQG.PrereqChain and KQG.PrereqChain(qid) then return "prereq" end
    if PM.myAcc[qid] or PM.myWant[qid] then return "can" end
    return "none"
  end
  local nm = Short(name)
  local st = roster[nm]
  if not (st and st.ids and st.t and GetTime() - st.t < STALE) then return nil end
  if st.ids[qid] then return (st.done and st.done[qid]) and "ready" or "have" end
  if st.hist and st.hist[qid] then return st.hist[qid] end
  if PM.cant[nm] and PM.cant[nm][qid] then return "cant" end
  if st.need and st.need[qid] then return "prereq" end
  if (st.want and st.want[qid]) or (st.acc and st.acc[qid]) then return "can" end
  return "none"
end
KQG.PartyQState = function(name, qid) return PM.QState(name, qid) end

-- (0.53.0 6단계) 파티장. UnitIsGroupLeader가 없거나 비밀값이면 nil (그때는 예전처럼 진행도 기준)
function PM.Leader()
  local f = rawget(_G, "UnitIsGroupLeader")
  if type(f) ~= "function" or not InParty() then return nil end
  for _, m in ipairs(Members()) do
    local ok, v = pcall(f, m.unit)
    if ok and not Secret(v) and v == true then return Short(m.name) end
  end
  return nil
end

-- 기준 후보인 파티장: 예전 버전 파티원이 없고, 파티장이 나이거나 같은 지도에 있는 새 버전 파티원일 때
function PM.LeaderOwner(myMap)
  if PM.HasOld() then return nil end
  local L = PM.Leader()
  if not L then return nil end
  if L == Short(UnitName("player")) then return L end
  local st = roster[L]
  if st and st.v2 and st.t and GetTime() - st.t < STALE and st.map == myMap then return L end
  return nil
end

-- 다음 퀘스트로 지정받은 번호 (파티 모드이고 파티 중일 때만)
function PM.NextQ()
  local d = KQG.DB()
  if not (PM.nextQ and d and d.partyMode and InParty()) then return nil end
  return PM.nextQ.qid
end

-- 잠근 순서 + 잠근 뒤 새로 생긴 퀘스트(뒤에 붙임)
function PM.LockedIds(ids)
  local lk = PM.lockOrder
  local out = {}
  for _, q in ipairs(lk.list) do out[#out + 1] = q end
  for _, q in ipairs(ids) do if not lk.rank[q] then out[#out + 1] = q end end
  return out
end

local function ClassColor(unit)
  local _, cls = UnitClass(unit)
  local c = RAID_CLASS_COLORS and cls and RAID_CLASS_COLORS[cls]
  if c then return c.r, c.g, c.b end
  return C_TEXT[1], C_TEXT[2], C_TEXT[3]
end

local function Conditions()
  local ms = Members()
  local inParty = InParty() and #ms > 1
  local have, need = 0, #ms
  for _, m in ipairs(ms) do
    if m.me then have = have + 1
    else
      local st = roster[Short(m.name)]
      if st and GetTime() - st.t < STALE then have = have + 1 end
    end
  end
  return inParty, have, need, ms
end

-- 모든 파티원(애드온 사용자)이 나와 같은 지도에 있는지
local function AllSameMap()
  local myMap = CurMap()
  if not myMap then return false, "내 위치를 알 수 없음" end
  local ms = Members()
  for _, m in ipairs(ms) do
    if not m.me then
      local st = roster[Short(m.name)]
      if not st and KQG.DB().partyQuest then
        -- 파티 퀘스트 중에 들어온, 애드온이 없는 사람은 완전히 무시한다
      else
        if not st or GetTime() - st.t >= STALE then return false, "파티원 정보 없음" end
        if st.map ~= myMap then return false, Short(m.name) .. " 님이 다른 지역에 있음" end
      end
    end
  end
  return true
end

-- ===== 3단계: 같은 목표 (공동 수행 순서) =====
-- 같은 지역에서 파티 모드가 켜져 있으면, 지역 진행도가 가장 낮은 사람이 '기준'이 되어
-- 자신의 수행 순서를 보내고, 나머지는 그 순서대로 같은 퀘스트를 진행한다.
local ownerOrder = {}   -- 기준 파티원 이름 -> { rank = {qid=순번}, sig = "", t = 시각, n = 개수 }
local lastOrderSent, lastOrderSig = 0, ""
local pend = {}         -- 조각으로 오는 순서 임시 보관

local function Frac(st)
  if not st or not st.ztotal or st.ztotal <= 0 then return 0 end
  return (st.zdone or 0) / st.ztotal
end

-- 기준 파티원 이름 (같은 지역에 모두 있고 파티 모드일 때만)
local function OwnerName()
  local d = KQG.DB()
  if not (d and d.partyMode) then return nil end
  if not InParty() then return nil end
  if d.partyQuest and lockedOwner then return lockedOwner end
  -- (0.33.0) 다른 지도에 있는 파티원은 빼고 같은 지도의 파티원 중에서 고릅니다 (한 명 때문에 전체가 멈추지 않게)
  local myMap = CurMap()
  if not myMap then return nil end
  -- (0.53.0 6단계) 파티장이 기준 (모두 새 버전이고 파티장이 같은 지도에 있을 때만. 예전 버전이 섞이면 예전처럼 진행도 기준)
  local lo = PM.LeaderOwner(myMap)
  if lo then return lo end
  local best, bf
  for _, m in ipairs(Members()) do
    local st = m.me and MyStatus() or roster[Short(m.name)]
    if st and not m.me and (GetTime() - st.t >= STALE or st.map ~= myMap) then st = nil end
    if st then
      local nm = Short(m.name)
      local f = Frac(st)
      if not best or f < bf - 0.0001 or (math.abs(f - bf) <= 0.0001 and nm < best) then best, bf = nm, f end
    end
  end
  return best
end

KQG.PartyActive = function()
  local d = KQG.DB()
  return (d and d.partyMode and d.partyQuest and InParty()) and true or false
end

-- (0.53.0) 파티 퀘스트 중일 때만 기준의 순서를 씀(예전에는 끈 뒤에도 최대 120초 동안 예전 순서로 정렬).
-- 계획 계산 한 번에 수십 번 불려서, 같은 시각·같은 상태면 앞 결과를 그대로 씀(받은 메시지가 바뀌면 PM.foKey를 지움)
local function FreshOrder()
  local d = KQG.DB()
  local key = tostring(GetTime()) .. "/" .. tostring(d and d.partyMode) .. "/" .. tostring(d and d.partyQuest) .. "/" .. tostring(lockedOwner)
  if PM.foKey == key then return PM.foT, PM.foO end
  local t, o
  if KQG.PartyActive() then
    o = OwnerName()
    if o and o == Short(UnitName("player")) and PM.lockOrder then
      t = PM.lockOrder   -- (0.53.0 6단계) 순서 잠금: 기준인 나도 잠근 순서를 따름
    elseif o and o ~= Short(UnitName("player")) then
      t = ownerOrder[o]
      if not (t and GetTime() - t.t < STALE) then t = nil end
    end
  end
  PM.foKey, PM.foT, PM.foO = key, t, o
  return t, o
end

-- (0.53.0) 한 동선 계획(Planner)의 결과에서 기준의 퀘스트가 들어 있는 단계만 기준 순서로 바꿔 끼우고,
-- 나만 하는 단계는 계획이 정한 자리에 그대로 둡니다(예전에는 파티 퀘스트 중이면 한 동선 계획을 끄고 나만 하는 단계를 모두 뒤로).
-- 같은 퀘스트의 수락 → 수행 → 제출 순서는 다시 맞춥니다. 오류면 받은 목록을 그대로 돌려줍니다.
KQG.PartySlotOrder = function(list)
  local ok, out = pcall(function()
    local t = FreshOrder()
    local nq = PM.NextQ() or PM.CoopQ()   -- (0.90.0) 지정이 없으면 협동 목표
    if (not t and not nq) or type(list) ~= "table" then return list end
    local res, changed = {}, false
    for i, g in ipairs(list) do res[i] = g end
    if t then
      local slots, ranked = {}, {}
      for i, g in ipairs(list) do
        local best
        for _, q in ipairs(g.quests or {}) do
          local r = t.rank[q]
          if r and (not best or r < best) then best = r end
        end
        if best then
          slots[#slots + 1] = i
          ranked[#ranked + 1] = { g = g, r = best, i = i }
        end
      end
      table.sort(ranked, function(a, b) if a.r ~= b.r then return a.r < b.r end return a.i < b.i end)
      for k, slot in ipairs(slots) do res[slot] = ranked[k].g end
      changed = #ranked >= 2
    end
    -- (0.53.0 6단계) 파티장이 지정한 다음 퀘스트가 든 단계를 맨 앞으로 (서로의 순서는 그대로)
    if nq then
      local front, rest = {}, {}
      for _, g in ipairs(res) do
        local has = false
        for _, q in ipairs(g.quests or {}) do if q == nq then has = true end end
        if has then front[#front + 1] = g else rest[#rest + 1] = g end
      end
      if #front > 0 then
        changed = true
        res = front
        for _, g in ipairs(rest) do res[#res + 1] = g end
      end
    end
    if not changed then return list end
    -- 같은 퀘스트가 뒤 단계(제출)보다 앞 단계(수락·수행)가 늦게 오면, 늦은 쪽 바로 뒤로 옮김
    local PH = { accept = 1, doing = 2, turnin = 3 }
    local function Share(a, b)
      for _, x in ipairs(a.quests or {}) do
        for _, y in ipairs(b.quests or {}) do if x == y then return true end end
      end
      return false
    end
    for _ = 1, 200 do
      local moved = false
      for i = 1, #res do
        local a = res[i]
        for j = #res, i + 1, -1 do
          local b = res[j]
          if PH[a.kind] and PH[b.kind] and PH[b.kind] < PH[a.kind] and Share(a, b) then
            table.remove(res, i)
            table.insert(res, j, a)
            moved = true
            break
          end
        end
        if moved then break end
      end
      if not moved then break end
    end
    return res
  end)
  if ok and type(out) == "table" then return out end
  if not ok and KQG.ReportBug then KQG.ReportBug("파티순서", out, "") end
  return list
end

KQG.PartyAnchor = function()
  local d = KQG.DB()
  return nil
end

-- 퀘스트 갱신 버튼: 파티 퀘스트 중이면 지금 위치를 새 기준 지역으로 삼고, 그 자리에서 공유를 한 번 더 진행한다
KQG.PartyReanchor = function()
  local d = KQG.DB()
  if not (d and d.partyQuest) then return end
  -- (0.88.0) 공유를 처음부터 다시 돌리지 않습니다(예전: shareLocked·syncState를 풀어 공유 단계를 다시 시작).
  -- 이 위치에서 새로 받은 퀘스트는 공유가 끝난 뒤 규칙(새로 받은 것만)으로 공유됩니다.
  if KQG.Print then KQG.Print("기준 지역을 현재 위치로 바꿨습니다.") end
end

KQG.PartyHasOrder = function()
  local t = FreshOrder()
  return t ~= nil or PM.CoopQ() ~= nil   -- (0.90.0) 협동 목표가 있으면 그 단계를 앞으로 보내야 함
end

-- (0.90.0) 지금 같이 할 퀘스트(파티 퀘스트 중, PartyCoop.lua). 파티장 지정(nextQ)이 먼저
function PM.CoopQ()
  if PM.NextQ() then return nil end
  if not (PC() and KQG.PartyActive()) then return nil end
  local ok, c = pcall(PC().Target)
  return ok and c and c.qid or nil
end

KQG.PartyRank = function(qid)
  local t = FreshOrder()
  if not t then return nil end
  return t.rank[qid]
end

KQG.PartyNote = function()
  local d = KQG.DB()
  if d.partyMode and syncState == "sharing" then
    return "|cfff2b851[퀘스트 공유 진행 중]|r 공유가 끝나면 같이 진행합니다. (" .. syncCount .. "개 남음)"
  end
  if not KQG.PartyActive() then return nil end
  if syncState == "sharing" then
    return "|cfff2b851[퀘스트 공유 진행 중]|r 공유가 끝나면 같이 진행합니다. (" .. syncCount .. "개 남음)"
  end
  local t, o = FreshOrder()
  if not o then return nil end
  if o == Short(UnitName("player")) then
    return "|cff7db8ff[파티 진행]|r 내가 기준입니다. 파티원이 내 순서를 따라옵니다."
  elseif t then
    return "|cff7db8ff[파티 진행]|r " .. o .. " 님의 순서에 맞춰 같은 퀘스트를 진행합니다."
  end
  return "|cff7db8ff[파티 진행]|r " .. o .. " 님의 순서를 기다리는 중..."
end

-- ===== 기준 파티원의 현재 단계 (핀/점선 안내용) =====
local ownerSteps = {}   -- 기준 파티원 이름 -> { list = {...}, sig, t }
local pendSteps = {}
local lastStepSig, lastStepSent = "", 0

local function CutText(t, maxBytes)
  t = tostring(t or "")
  t = string.gsub(t, "[|~\n]", " ")
  local out, n = {}, 0
  for ch in string.gmatch(t, "[%z\1-\127\194-\244][\128-\191]*") do
    n = n + #ch
    if n > maxBytes then break end
    out[#out + 1] = ch
  end
  return table.concat(out)
end

local function SendSteps(force, gap)
  if not KQG.PartyActive() then return end
  if OwnerName() ~= Short(UnitName("player")) then return end
  local raw = KQG.StepsRaw and KQG.StepsRaw() or {}
  local list = {}
  for i = 1, math.min(#raw, 6) do
    local g = raw[i]
    if g.map and g.loc and g.loc[4] and g.loc[5] then
      local ids = {}
      for k = 1, math.min(#(g.quests or {}), 3) do ids[#ids + 1] = g.quests[k] end
      list[#list + 1] = { kind = g.kind or "doing", map = g.map, x = g.loc[4], y = g.loc[5], ids = table.concat(ids, ","), name = CutText(g.loc[6], 36) }
    end
  end
  local parts = {}
  for _, e in ipairs(list) do parts[#parts + 1] = e.kind .. e.map .. string.format("%.1f%.1f", e.x, e.y) .. e.ids end
  local sig = table.concat(parts, ";")
  local now = GetTime()
  if not force and sig == lastStepSig and now - lastStepSent < (gap or PM.BEAT) then return end   -- (0.53.0) 바뀌었을 때만, 아니면 60초마다
  lastStepSig, lastStepSent = sig, now
  local n = #list
  if n == 0 then Send("G|0|0|none|0|0|0||", "G") return end
  if not InParty() then return end
  PM.Drop("G")
  for i, e in ipairs(list) do
    PM.Push("G|" .. i .. "|" .. n .. "|" .. e.kind .. "|" .. e.map .. "|" .. string.format("%.1f", e.x) .. "|" .. string.format("%.1f", e.y) .. "|" .. e.ids .. "|" .. e.name, "G")
  end
end

local function RecvSteps(sender, msg)
  local i, n, kind, map, x, y, ids, name = string.match(msg, "^G|(%d+)|(%d+)|(%a+)|(%d+)|([%d%.%-]+)|([%d%.%-]+)|([%d,]*)|(.*)$")
  if not i then return end
  i, n = tonumber(i), tonumber(n)
  if n == 0 then
    ownerSteps[sender] = { list = {}, sig = "", t = GetTime() }
    if KQG.Compute then pcall(KQG.Compute) end
    return
  end
  local pe = pendSteps[sender]
  if i == 1 or not pe or pe.n ~= n then pe = { n = n, list = {}, at = GetTime() } pendSteps[sender] = pe end
  pe.list[i] = { kind = kind, map = tonumber(map), x = tonumber(x), y = tonumber(y), ids = ids, name = name }
  for k = 1, n do if not pe.list[k] then return end end
  pendSteps[sender] = nil
  local parts = {}
  for _, e in ipairs(pe.list) do parts[#parts + 1] = e.kind .. e.map .. e.x .. e.y .. e.ids end
  local sig = table.concat(parts, ";")
  local old = ownerSteps[sender]
  ownerSteps[sender] = { list = pe.list, sig = sig, t = GetTime() }
  if not old or old.sig ~= sig then
    if KQG.Compute then pcall(KQG.Compute) end
  end
end

-- 따라가는 쪽: 기준 파티원의 단계를 내 단계 목록으로 바꿔 준다
KQG.PartyFollowSteps = function()
  if not KQG.PartyActive() then return nil end
  local o = OwnerName()
  if not o or o == Short(UnitName("player")) then return nil end
  local t = ownerSteps[o]
  if not t or GetTime() - t.t >= STALE or #t.list == 0 then return nil end
  local ost = roster[o]
  if ost and ost.map and ost.map ~= CurMap() then return nil end   -- (0.33.0) 기준이 다른 지역이면 내 계획대로
  local out = {}
  for i, e in ipairs(t.list) do
    local ids = {}
    for id in string.gmatch(e.ids or "", "%d+") do
      id = tonumber(id)
      if KQG.Q[id] then ids[#ids + 1] = id end
    end
    local g = {
      kind = e.kind, key = "party" .. i, quests = ids, map = e.map,
      loc = { "p", ids[1], nil, e.x, e.y, e.name, nil },
      who = o,
    }
    if e.kind == "travel" or #ids == 0 then
      g.kind = "travel"
      g.state = "MOVING_TO_NEXT_REGION"
      g.title = "|cfff2b851[파티 이동]|r " .. (KQG.MapName and KQG.MapName(e.map) or "목표 지역") .. "(으)로 이동"
      g.where = o .. " 님의 목표 지점으로 이동하세요."
    elseif e.kind == "turnin" then g.state = "MOVING_TO_TURN_IN_NPC"
    elseif e.kind == "accept" then g.state = "MOVING_TO_QUEST_GIVER"
    else g.state = "MOVING_TO_OBJECTIVE" end
    out[#out + 1] = g
  end
  return out
end

-- (0.33.0) 공동 계획: 기준 파티원의 단계 순서를 따르되, 같은 퀘스트를 다루는 내 단계가 있으면 내 단계를 쓰고
-- (내 위치·내 진행 기준), 기준에게 없는 내 단계는 뒤에 그대로 남깁니다. 예전에는 기준 단계로 통째로 바꿨습니다.
KQG.PartyMerge = function(mine, theirs)
  mine = mine or {}
  if not theirs or #theirs == 0 then return mine end
  local function Overlap(a, b)
    for _, x in ipairs(a.quests or {}) do
      for _, y in ipairs(b.quests or {}) do if x == y then return true end end
    end
    return false
  end
  local out, used = {}, {}
  for _, tg in ipairs(theirs) do
    local hit = false
    for i, mg in ipairs(mine) do
      if Overlap(mg, tg) then
        hit = true
        if not used[i] then used[i] = true out[#out + 1] = mg end
      end
    end
    if not hit then out[#out + 1] = tg end
  end
  -- (0.53.0) 기준에게 없는 내 단계: 앞쪽(기준 순서) 단계 중 같은 지도 80야드 안에 있는 단계가 있으면 그 바로 뒤에 끼움
  -- (지나가는 길에 같이 함). 같은 퀘스트의 앞 단계보다 앞으로는 넣지 않고, 위치가 없거나 먼 단계는 예전처럼 맨 뒤.
  local head = #out
  for i, mg in ipairs(mine) do
    if not used[i] then
      local pos
      local Y = KQG.Yards
      if Y and mg.map and mg.loc and type(mg.loc[4]) == "number" and type(mg.loc[5]) == "number" and mg.loc[4] >= 0 then
        local bestD
        for j = 1, head do
          local g = out[j]
          if g.map == mg.map and g.loc and type(g.loc[4]) == "number" and type(g.loc[5]) == "number" and g.loc[4] >= 0 then
            local okY, dist = pcall(Y, mg.map, mg.loc[4], mg.loc[5], g.loc[4], g.loc[5])
            if okY and type(dist) == "number" and dist <= 80 and (not bestD or dist < bestD) then bestD, pos = dist, j + 1 end
          end
        end
        if pos then
          for j = pos, #out do
            if Overlap(out[j], mg) then pos = nil break end   -- 같은 퀘스트의 앞 단계가 뒤에 있음
          end
        end
      end
      if pos then
        table.insert(out, pos, mg)
        head = head + 1
      else
        out[#out + 1] = mg
      end
    end
  end
  return out
end

-- (0.33.0) 이 단계가 필요한 파티원 이름 ("상수, 친구1"). 파티 모드가 아니거나 혼자면 nil
--   제출: 퀘스트를 들고 있고 완료함 / 수행: 들고 있고 아직 완료 안 함
--   수락: 나는 들고 있지 않고 끝내지 않음, 친구는 그 친구의 받을 수 있는 퀘스트 목록(A 메시지)에 있음
--   친구의 완료 여부는 C 메시지로 받습니다. 예전 버전 친구는 C·A가 없어 "수행"으로만 보이고 "수락"에는 안 나옵니다.
KQG.PartyNeed = function(g)
  local d = KQG.DB()
  if not (d and d.partyMode and InParty()) or type(g) ~= "table" or g.kind == "travel" then return nil end
  if type(g.quests) ~= "table" or #g.quests == 0 then return nil end
  local names, total = {}, 0
  for _, m in ipairs(Members()) do
    local set, done
    if m.me then
      set = KQG.LogSet and KQG.LogSet() or {}
    else
      local st = roster[Short(m.name)]
      if st and st.ids and GetTime() - st.t < STALE then set, done = st.ids, st.done or {} end
    end
    if set then
      total = total + 1
      local need = false
      for _, q in ipairs(g.quests) do
        local comp
        if m.me then comp = KQG.LogComplete and KQG.LogComplete(q) else comp = done[q] and true or false end
        if g.kind == "turnin" then
          if set[q] and comp then need = true end
        elseif g.kind == "accept" then
          -- 친구는 그 친구가 보낸 "받을 수 있는 퀘스트"(A)에 있을 때만 (끝낸 퀘스트인지 모르므로 추측하지 않음)
          if m.me then
            if not set[q] and not (KQG.IsDone and KQG.IsDone(q)) then need = true end
          elseif PM.QState(m.name, q) == "can" then   -- (0.53.0) A나 W에 있으면 (받을 수 없음·선행 필요는 제외)
            need = true
          end
        elseif set[q] and not comp then
          need = true
        end
      end
      if need then names[#names + 1] = Short(m.name) end
    end
  end
  if total < 2 or #names == 0 then return nil end
  local co = PC() and PC().NeedNote and PC().NeedNote(g)   -- (0.90.0) "함께 · 늦은 사람 친구2 3/10"
  if co then
    local base = (#names == total) and "전원" or ((#names == 1 and names[1] == Short(UnitName("player"))) and "나만")
      or (total >= 3 and (table.concat(names, ", ") .. " (" .. #names .. "/" .. total .. ")") or table.concat(names, ", "))
    return base .. " · " .. co
  end
  -- (0.53.0) 공통/일부/개인: 모두 필요하면 "전원", 나만 필요하면 "나만", 3명 이상 중 일부면 이름 뒤에 (필요/전체)
  if #names == total then return "전원" end
  if #names == 1 and names[1] == Short(UnitName("player")) then return "나만" end
  if total >= 3 then return table.concat(names, ", ") .. " (" .. #names .. "/" .. total .. ")" end
  return table.concat(names, ", ")
end

local function SendOrder(force, gap)
  if not KQG.PartyActive() then return end
  if OwnerName() ~= Short(UnitName("player")) then return end
  local ids = KQG.StepQuestOrder and KQG.StepQuestOrder() or {}
  if PM.lockOrder then ids = PM.LockedIds(ids) end   -- (0.53.0 6단계) 잠근 순서 + 새로 받은 퀘스트는 뒤
  local sig = table.concat(ids, ",")
  local now = GetTime()
  if not force and sig == lastOrderSig and now - lastOrderSent < (gap or PM.BEAT) then return end
  lastOrderSig, lastOrderSent = sig, now
  if not InParty() then return end
  PM.Drop("P")
  local per = 30
  local total = math.max(1, math.ceil(#ids / per))
  for i = 1, total do
    local part = {}
    for j = (i - 1) * per + 1, math.min(#ids, i * per) do part[#part + 1] = ids[j] end
    PM.Push("P|" .. i .. "|" .. total .. "|" .. #ids .. "|" .. table.concat(part, ","), "P")
  end
end

local function RecvOrder(sender, msg)
  local i, total, n, ids = string.match(msg, "^P|(%d+)|(%d+)|(%d+)|([%d,]*)$")
  if not i then return end
  i, total, n = tonumber(i), tonumber(total), tonumber(n)
  local pe = pend[sender]
  if i == 1 or not pe or pe.total ~= total then pe = { total = total, n = n, parts = {}, at = GetTime() } pend[sender] = pe end
  pe.parts[i] = ids
  for k = 1, total do if pe.parts[k] == nil then return end end
  local list = {}
  for k = 1, total do
    for id in string.gmatch(pe.parts[k], "%d+") do list[#list + 1] = tonumber(id) end
  end
  pend[sender] = nil
  local sig = table.concat(list, ",")
  local old = ownerOrder[sender]
  local rank = {}
  for r, id in ipairs(list) do rank[id] = r end
  ownerOrder[sender] = { rank = rank, sig = sig, t = GetTime(), n = #list }
  PM.foKey = nil
  if not old or old.sig ~= sig then
    if KQG.Compute then pcall(KQG.Compute) end
  end
end

-- 나를 포함한 파티원 모두가 파티 모드를 켰는지
local function AllPM()
  if not KQG.DB().partyMode then return false end
  if not InParty() then return false end
  for _, m in ipairs(Members()) do
    if not m.me then
      local st = roster[Short(m.name)]
      if not st and KQG.DB().partyQuest then
        -- 애드온이 없는 파티원은 파티 퀘스트 진행 중에는 무시한다
      elseif not st or ((GetTime() - st.t >= STALE or not st.pm) and not PM.Away(st)) then return false end
    end
  end
  return true
end

-- 모두 파티 모드를 켜고, 퀘스트 공유까지 끝났는지
local function AllReady()
  if not AllPM() then return false end
  local me = MyStatus()
  if me.syncing then return false end
  for _, m in ipairs(Members()) do
    if not m.me then
      local st = roster[Short(m.name)]
      if st and st.syncing then return false end
    end
  end
  return true
end

KQG.PartyDebugState = function() return syncState, shareLocked, AllReady() end

-- (0.89.0) 세션 저장·복구(PartySession.lua)용: 이 파일의 지역 상태를 읽고 되돌립니다
function PM.Core()
  return { sync = syncState, shared = shareLocked and true or false, owner = lockedOwner }
end
function PM.SetCore(t)
  syncState, shareLocked, lockedOwner = t.sync, t.shared, t.owner
  PM.foKey, lastActiveKey = nil, nil
end
-- 복구 중(PM.recoverUntil까지)에는 파티원 정보가 아직 없다는 이유로 공유 완료·파티 퀘스트를 풀지 않음
function PM.Recovering()
  return PM.recoverUntil ~= nil and GetTime() < PM.recoverUntil
end
-- (0.90.0) 협동 계산(PartyCoop.lua)용
PM.Roster = function() return roster end
PM.Members = function() return Members() end
PM.CurMap = function() return CurMap() end
PM.Short = Short
PM.SendMsg = function(msg, grp) Send(msg, grp) end

local function Refresh()
  if not frame or not frame:IsShown() then return end
  local inParty, have, need, ms = Conditions()
  local allOk = inParty and (have == need or KQG.DB().partyQuest and true or false)
  frame.c1:SetText((inParty and "|cff8cd98c●|r" or "|cffed5c4d●|r") .. "  파티에 속해 있음")
  frame.c2:SetText((allOk and "|cff8cd98c●|r" or "|cffed5c4d●|r") .. "  파티원 모두 이 애드온 사용 (" .. have .. "/" .. need .. ")")
  local on = KQG.DB().partyMode and true or false
  -- (0.88.0) 화면 갱신은 상태를 바꾸지 않습니다. 예전에는 창이 열려 있을 때만, 파티원 정보가 2분 넘게
  -- 없으면(재접속 중 등) 파티 모드를 껐습니다.
  if not on then KQG.DB().partyQuest = false end
  local allPm = AllReady()
  frame.qbtn.label:SetText(KQG.DB().partyQuest and "파티 퀘스트 중지" or "파티 퀘스트 시작")
  frame.btn.label:SetText(on and "파티 세션 끝내기" or "파티 세션 시작")
  frame.btn.enabled = allOk or on
  frame.st = { qon = KQG.DB().partyQuest and true or false, allPm = allPm, on = on, allOk = allOk }
  local same, why = AllSameMap()
  frame.sameOk = same
  frame.last:SetText(PM.StatusLine() .. (on and not AllPM() and "|cfff2b851모든 파티원이 참여하면 퀘스트 공유가 시작되고, 끝나면 자동으로 함께 진행합니다.|r\n" or "") .. (syncState == "sharing" and "|cfff2b851퀘스트 공유 진행 중 (" .. syncCount .. "개 남음)|r\n" or (syncState == "ready" and "|cff8cd98c파티 모드 정상 실행|r\n" or "")) .. "최근 공유: " .. lastShare .. (same and "" or ("\n|cfff2b851공유 대기: " .. tostring(why) .. "|r")))
  if frame.tShare and frame.tShare.refresh then frame.tShare.refresh() end
  pcall(PM.LeadButtons)
  local shown = math.min(#ms, ROWS)
  for i = 1, ROWS do
    local row = frame.rows[i]
    local m = ms[i]
    if m then
      local st = m.me and MyStatus() or roster[Short(m.name)]
      local fresh = st and (m.me or GetTime() - st.t < STALE)
      row.name:SetText(Short(m.name))
      row.name:SetTextColor(ClassColor(m.unit))
      if fresh then
        row.addon:SetText("|cff8cd98c사용|r")
        row.lv:SetText(tostring(st.level))
        local mn = KQG.MapName and st.map and st.map > 0 and KQG.MapName(st.map) or "-"
        row.zone:SetText(mn)
        row.pm:SetText(st.pm and (st.syncing and "|cfff2b851●|r" or "|cff8cd98c●|r") or "|cffed5c4d●|r")
        row.pq:SetText((st.pm and st.pq) and "|cff8cd98c●|r" or "|cffed5c4d●|r")
      else
        row.addon:SetText("|cffed5c4d미사용|r")
        row.lv:SetText(UnitLevel(m.unit) and tostring(UnitLevel(m.unit)) or "-")
        row.zone:SetText("-")
        row.pm:SetText("|cff666666●|r")
        row.pq:SetText("|cff666666●|r")
      end
      local okT, txt = pcall(PM.RowText, m)
      row.sub:SetText(okT and txt or "")
      row:Show()
    else
      row:Hide()
    end
  end
  -- 6명 이상(공격대)은 5줄까지만 보이고 나머지는 수로
  frame.more:SetText(#ms > ROWS and ("외 " .. (#ms - ROWS) .. "명") or "")
  if frame.wide then
    frame.more:ClearAllPoints()
    frame.more:SetPoint("TOPLEFT", frame.rows[1], "TOPLEFT", 4, -(shown * PM.W_ROW_STEP))
  else
    PM.Narrow(shown, #ms > ROWS)
  end
  pcall(PM.Style)
end

-- 퀘스트 자동 공유 ---------------------------------------------------------------

local shareTried = {}      -- 퀘스트 번호 -> 마지막 시도 시각

local function QuestTitle(id)
  local r = KQG.Q[id]
  if r then return r[KQG.F.NAME] end
  return "퀘스트 " .. tostring(id)
end

local function Pushable(qid)
  local ok = true
  pcall(function()
    if C_QuestLog and C_QuestLog.IsPushableQuest then ok = C_QuestLog.IsPushableQuest(qid) and true or false
    elseif GetQuestLogPushable then ok = GetQuestLogPushable() and true or false end
  end)
  return ok
end

local function PushQuest(qid)
  local idx = KQG.LogIndex and KQG.LogIndex(qid)
  -- (0.53.0) 두 방식을 모두 부릅니다. 예전에는 앞의 것이 있으면 뒤의 것을 안 불렀는데, QuestLogPushQuest가
  -- 예전 방식 선택(SelectQuestLogEntry)을 쓰는 클라이언트라면 다른 퀘스트가 공유될 수 있었습니다(게임 확인 안 됨).
  pcall(function()
    if C_QuestLog and C_QuestLog.SetSelectedQuest then C_QuestLog.SetSelectedQuest(qid) end
  end)
  if idx and SelectQuestLogEntry then pcall(SelectQuestLogEntry, idx) end
  if not Pushable(qid) then return false, "공유 불가" end
  local fn = QuestLogPushQuest or (C_QuestLog and C_QuestLog.PushQuest)
  if not fn then return false, "공유 함수 없음" end
  local ok, err = pcall(fn)
  if not ok then return false, tostring(err) end
  return true
end

-- 보호된 거리 함수(CheckInteractDistance)는 쓰지 않는다 (포에버에서 "기능 차단" 창이 뜰 수 있음)
local function InRange(unit)
  if UnitInRange then
    local ok, r, checked = pcall(UnitInRange, unit)
    if not ok then return true end
    -- 거리 값이 비밀값(secret)이면 참/거짓 검사만 해도 오류가 나므로, 검사 전에 먼저 걸러 낸다
    if issecretvalue then
      local okS, sec = pcall(function() return issecretvalue(r) or issecretvalue(checked) end)
      if not okS or sec then return true end
    end
    if checked then return r and true or false end
  end
  return true
end

-- (0.34.2) 이 지역에서 할 퀘스트인지. 지금 안내 단계에 있거나, 퀘스트 지역·목표 위치·제출 NPC가 이 지도에 있거나,
-- 게임이 이 지도에 표시하는 퀘스트일 때만 그렇다고 봅니다. 알 수 없으면 공유하지 않습니다
-- (0.34.1까지는 알 수 없는 퀘스트도 공유해서, 파티 모드를 켜면 목록 전체를 공유했습니다).
local function HereCheck(map, strict)
  local plan, onMap = {}, {}
  for _, g in ipairs(KQG.Steps and KQG.Steps() or {}) do
    if g.map == map and not g.who then
      for _, q in ipairs(g.quests or {}) do plan[q] = true end
    end
  end
  if map and C_QuestLog and C_QuestLog.GetQuestsOnMap then
    local ok, list = pcall(C_QuestLog.GetQuestsOnMap, map)
    if ok and type(list) == "table" then
      for _, p in ipairs(list) do
        local q = type(p) == "table" and p.questID
        if type(q) == "number" and not (issecretvalue and issecretvalue(q)) then onMap[q] = true end
      end
    end
  end
  local obj = rawget(_G, "KQG_OBJ")
  return function(qid)
    if not map then return false end
    if plan[qid] or onMap[qid] then return true end
    local r = KQG.Q[qid]
    if r then
      local z = r[KQG.F.ZONE]
      if z and KQG.UiMapOf(z) == map then return true end
      local e = r[KQG.F.END]
      if not strict and e and e[3] and KQG.UiMapOf(e[3]) == map then return true end   -- (0.90.0) 공유 판단(strict)에서는 제출 NPC만 여기인 퀘스트는 뺌
    end
    local rows = type(obj) == "table" and obj[qid]
    if type(rows) == "table" then
      for _, o in ipairs(rows) do
        if o[3] and KQG.UiMapOf(o[3]) == map then return true end
      end
    end
    return false
  end
end

PM.Here = function(map, strict) return HereCheck(map, strict) end   -- (0.90.0) PartyCoop.lua용

-- (0.53.0) 이 파티원에게 퀘스트가 필요한지. 새 버전은 그 사람이 보낸 "받을 수 있는 퀘스트"(W)만 믿고,
-- 예전 버전은 예전처럼 목록에 없으면 필요하다고 봅니다. 공유 결과로 받을 수 없다고 확인된 것은 뺍니다.
function PM.Lacks(name, st, qid)
  if PM.cant[name] and PM.cant[name][qid] then return false end
  -- (0.88.0) 새 버전이면 W가 올 때까지 기다림(예전에는 W 전에는 "목록에 없으면 필요"로 보고 공유)
  if PM.NewVer(st) then return (st.want and st.want[qid]) and true or false end
  return not (st.ids and st.ids[qid])
end

-- (0.53.0) 내가 받을 수 있는데 없는 이 지역 퀘스트 (같은 지도의 다른 파티원 목록에 있는 것). W 메시지로 보냅니다.
-- 끝낸 것, 선행이 남은 것, 종족·직업이 안 맞는 것, 레벨이 모자란 것은 뺍니다.
function PM.WantList()
  local d = KQG.DB()
  if not (d and d.partyMode and InParty()) then return {} end
  local map = CurMap()
  if not map then return {} end
  local set = KQG.LogSet and KQG.LogSet() or {}
  local level = UnitLevel("player") or 1
  local Here = HereCheck(map, true)
  local out, seen = {}, {}
  for _, m in ipairs(Members()) do
    local st = not m.me and roster[Short(m.name)]
    if st and st.ids and st.t and GetTime() - st.t < STALE and st.map == map then
      for qid in pairs(st.ids) do
        if not seen[qid] and not set[qid] then
          seen[qid] = true
          local ok = Here(qid) and not (KQG.IsDone and KQG.IsDone(qid)) and not (KQG.PrereqChain and KQG.PrereqChain(qid))
          local r = ok and KQG.Q[qid]
          if r then
            local F = KQG.F
            if not KQG.Bit(r[F.RACES], KQG.RaceBit()) or not KQG.Bit(r[F.CLASSES], KQG.ClassBit()) then ok = false end
            if (r[F.MIN] or 0) > level then ok = false end
          end
          if ok then out[#out + 1] = qid end
        end
      end
    end
  end
  table.sort(out)
  return out
end

-- (0.53.0) 이 퀘스트를 공유할 사람: 가진 사람(나와 같은 지도의 새 버전 파티원) 중 이름순 첫 사람.
-- 여럿이 같은 퀘스트를 동시에 공유하면 받는 사람에게 "다른 용무 중" 오류가 나서 한 명만 합니다.
function PM.Sharer(qid, map)
  local best = Short(UnitName("player"))
  for _, m in ipairs(Members()) do
    if not m.me then
      local nm = Short(m.name)
      local st = roster[nm]
      if st and st.v2 and st.ids and st.ids[qid] and st.t and GetTime() - st.t < STALE and st.map == map and nm < best then best = nm end
    end
  end
  return best
end

local function ShareTick()
  local db = KQG.DB()
  if not db.partyMode or db.partyShare == false then shareKnown = nil return end
  -- 파티 모드를 켠 직후 공유 단계(sharing)에서는 이 지역 퀘스트를 모두, 공유가 끝난 뒤(ready)에는
  -- 그 뒤에 새로 받은 퀘스트만 공유합니다(0.33.0. 예전에는 공유 단계에서만 공유).
  if syncState ~= "sharing" and syncState ~= "ready" then shareKnown = nil return end
  if InCombatLockdown and InCombatLockdown() then return end
  local now = GetTime()
  -- (0.53.0) 공유 결과를 기다리는 중이면 쉼. 답이 없으면(최대 8초) 15초 뒤 다시(같은 퀘스트 3번까지)
  local p = PM.push
  if p then
    if now - p.at < p.wait then return end
    -- 예전 버전 파티원은 받을 수 있는지 알려 주지 않으므로 답이 없으면 다시 하지 않음(예전처럼 180초 뒤).
    -- 2026-11-29 게임: 예전 버전 친구에게 같은 퀘스트를 3번 공유함
    local allNew = true
    for nm in pairs(p.need) do
      local st = roster[nm]
      if not (st and st.v2) then allNew = false end
    end
    if allNew and (PM.tries[p.qid] or 0) < 3 and not PM.retryAt[p.qid] then PM.retryAt[p.qid] = now + 15 end
    PM.push = nil
  end
  local set = KQG.LogSet()
  if syncState == "ready" then
    if not shareKnown then
      shareKnown = {}
      for qid in pairs(set) do shareKnown[qid] = true end
      return
    end
  else
    shareKnown = nil
  end
  local ms = Members()
  local map = CurMap()
  local others = {}
  for _, m in ipairs(ms) do
    if not m.me then
      local nm = Short(m.name)
      local st = roster[nm]
      if not st then return end   -- 애드온이 없는 사람이 파티에 있으면 퀘스트 공유창이 그 사람에게도 가므로 공유하지 않는다
      -- (0.33.0) 다른 지도에 있는 파티원은 빼고 같은 지도의 가까운 파티원에게만
      if st.ids and st.t and now - st.t < STALE and st.map == map and InRange(m.unit) then
        others[#others + 1] = { name = nm, st = st }
      end
    end
  end
  if #others == 0 then return end
  local Here = HereCheck(map, true)
  local me = Short(UnitName("player"))
  -- (0.53.0) 후보를 모아 필요한 사람이 많은 것 → 지금 안내 단계 앞쪽 → 번호 순으로 (예전에는 목록 순서대로 하나)
  local order = {}
  for i, g in ipairs(KQG.Steps and KQG.Steps() or {}) do
    for _, q in ipairs(g.quests or {}) do if not order[q] then order[q] = i end end
  end
  local cands = {}
  for qid in pairs(set) do
    local inZone = Here(qid)
    local want = (syncState == "sharing") or not shareKnown[qid]
    local tried = shareTried[qid] and now - shareTried[qid] < 180
    local retry = PM.retryAt[qid] and now >= PM.retryAt[qid]
    if inZone and want and (not tried or retry) then
      local need = {}
      local cnt = 0
      for _, o in ipairs(others) do
        if PM.Lacks(o.name, o.st, qid) then need[o.name] = true cnt = cnt + 1 end
      end
      if syncState == "ready" then shareKnown[qid] = true end
      if cnt > 0 and PM.Sharer(qid, map) == me then
        cands[#cands + 1] = { qid = qid, need = need, cnt = cnt, ord = order[qid] or 9999 }
      end
    end
  end
  if #cands == 0 then return end
  table.sort(cands, function(a, b)
    if a.cnt ~= b.cnt then return a.cnt > b.cnt end
    if a.ord ~= b.ord then return a.ord < b.ord end
    return a.qid < b.qid
  end)
  local c = cands[1]
  local qid = c.qid
  shareTried[qid] = now
  PM.retryAt[qid] = nil
  PM.tries[qid] = (PM.tries[qid] or 0) + 1
  local ok, why = PushQuest(qid)
  if ok then
    local s = PM.stat
    s.shareN = s.shareN + 1
    s.shareStart = s.shareStart or now
    s.shareEnd = nil
    PM.push = { qid = qid, at = now, wait = 8, need = c.need, got = {} }
    if PC() then for nm in pairs(c.need) do PC().Mark(qid, nm, "req") end end   -- (0.90.0) 공유 기록: 요청 보냄
    lastShare = QuestTitle(qid) .. " 공유함"
    Print("파티원에게 퀘스트 공유: " .. QuestTitle(qid))
  else
    lastShare = QuestTitle(qid) .. " (" .. tostring(why) .. ")"
    -- 자동으로 못 하면 직접 공유하도록 한 번 안내합니다
    if syncState == "ready" and not shareHinted[qid] then
      shareHinted[qid] = true
      Print("「" .. QuestTitle(qid) .. "」를 자동으로 공유하지 못했습니다(" .. tostring(why) .. "). 퀘스트 목록에서 이 퀘스트를 고르고 [공유] 버튼을 눌러 주세요.")
    end
  end
end

-- (0.33.0) 친구에게만 있고 나는 선행 퀘스트가 없어 공유받을 수 없는 퀘스트: 선행부터 안내합니다.
-- 이미 다른 지역 선행 안내(db.planTarget)가 있으면 알림만 하고 목표는 바꾸지 않습니다.
local function PrereqTick()
  local d = KQG.DB()
  if not (d.partyMode and InParty() and KQG.PrereqChain) then return end
  local map = CurMap()
  if not map then return end
  local set = KQG.LogSet and KQG.LogSet() or {}
  for _, m in ipairs(Members()) do
    if not m.me then
      local nm = Short(m.name)
      local st = roster[nm]
      if st and st.ids and GetTime() - st.t < STALE and st.map == map then
        local list = {}
        for qid in pairs(st.ids) do list[#list + 1] = qid end
        table.sort(list)
        for _, qid in ipairs(list) do
          if not set[qid] and not prereqTold[qid] then
            local ch = KQG.PrereqChain(qid)
            if ch then
              prereqTold[qid] = true
              Print(nm .. " 님의 「" .. QuestTitle(qid) .. "」는 선행 퀘스트 「" .. QuestTitle(ch[1]) .. "」를 먼저 해야 공유받을 수 있습니다. 선행 퀘스트부터 안내합니다.")
              if not d.planTarget then
                local r = KQG.Q[qid]
                local s = r and r[KQG.F.START]
                local sm = type(s) == "table" and s[3] and KQG.UiMapOf(s[3])
                d.planTarget = { qid = qid, map = sm or map }
                if KQG.Compute then pcall(KQG.Compute) end
              end
            end
          end
        end
      end
    end
  end
end

local function Announce(msg)
  Print(msg)
  pcall(function() if UIErrorsFrame and UIErrorsFrame.AddMessage then UIErrorsFrame:AddMessage(msg, 1, 0.82, 0.2, 1, 4) end end)
end

-- 공유가 필요한 퀘스트가 남았는지 확인해 "공유 진행 중" / "정상 실행" 상태를 알린다.
local function SyncTick0()
  local d = KQG.DB()
  if not (d.partyMode and InParty()) then
    syncState = nil
    shareLocked = false
    return
  end
  if PM.Recovering() then return end   -- (0.89.0) 복구 중: 파티원 정보가 다시 올 때까지 상태를 그대로 둠
  if d.partyQuest then
    for _, m in ipairs(Members()) do
      if not m.me and not roster[Short(m.name)] then shareLocked = true syncState = nil return end
    end
    if shareLocked then return end
  end
  if shareLocked then
    -- 공유가 끝난 상태: 누가 파티 모드를 끄면 처음부터 다시 한다
    if not AllPM() and not d.partyQuest then shareLocked = false syncState = nil end
    return
  end
  if not AllPM() then syncState = nil return end
  local set = KQG.LogSet and KQG.LogSet() or {}
  local map = CurMap()
  if not map then return end
  local pend, n = {}, 0
  local InZone = HereCheck(map, true)
  -- (0.53.0) 내가 받을 수 있는 것(W와 같은 계산): 새 버전 파티원의 퀘스트는 이것만 기다림
  local myWant = {}
  for _, q in ipairs(PM.WantList()) do myWant[q] = true end
  PM.pendBy = {}
  for _, m in ipairs(Members()) do
    if not m.me then
      local nm = Short(m.name)
      local st = roster[nm]
      -- (0.33.0) 다른 지도에 있는 파티원은 기다리지 않습니다
      if st and st.ids and GetTime() - st.t < STALE and st.map == map then
        local c = 0
        if PM.NewVer(st) then
          -- (0.53.0) 새 버전: 그 사람이 받을 수 있다고 한 것 중 내가 가진 것 + 내가 받을 수 있는 그 사람 퀘스트만.
          -- 예전에는 레벨·직업·이미 끝냄 때문에 못 받는 퀘스트도 기다려서 60초 시간 초과로 끝나곤 했습니다
          for qid in pairs(set) do
            if PM.Lacks(nm, st, qid) and InZone(qid) and Pushable(qid) then pend[qid] = true c = c + 1 end
          end
          for qid in pairs(st.ids) do
            if myWant[qid] then pend[qid] = true c = c + 1 end
          end
        else
          for qid in pairs(set) do
            if not st.ids[qid] and not (PM.cant[nm] and PM.cant[nm][qid]) and InZone(qid) and Pushable(qid) then pend[qid] = true c = c + 1 end
          end
          for qid in pairs(st.ids) do
            -- 내가 이미 끝낸 퀘스트나 선행이 없어 받을 수 없는 퀘스트는 공유를 기다리지 않음 (선행은 PrereqTick이 안내)
            if not set[qid] and InZone(qid) and not (KQG.IsDone and KQG.IsDone(qid))
              and not (KQG.PrereqChain and KQG.PrereqChain(qid)) then pend[qid] = true c = c + 1 end
          end
        end
        PM.pendBy[nm] = c
      end
    end
  end
  local list = {}
  for qid in pairs(pend) do list[#list + 1] = qid end
  table.sort(list)
  n = #list
  local key = table.concat(list, ",")
  local now = GetTime()
  if key ~= syncKey then syncKey, syncChanged = key, now end
  syncCount = n
  local settled = (n == 0) or (now - syncChanged > 60)
  local prev = syncState
  syncState = settled and "ready" or "sharing"
  if syncState == "sharing" and prev ~= "sharing" then
    Print("파티 모드 실행 - 퀘스트 공유중...")
    Banner("파티 모드 실행", "퀘스트 공유중", 8)
  end
  if syncState ~= prev then pcall(Refresh) end
  if syncState == "ready" and prev ~= "ready" then
    if PM.stat.shareStart and not PM.stat.shareEnd then PM.stat.shareEnd = now end
    Print("퀘스트 공유 종료 - " .. (d.partyQuest and "파티 퀘스트 진행 중" or "파티 퀘스트를 시작하세요"))
    shareLocked = true
    Banner("퀘스트 공유 종료", d.partyQuest and "파티 퀘스트 진행 중" or "파티 퀘스트를 시작하세요", 10)
    if KQG.Compute then pcall(KQG.Compute) end
  end
end

local lastSyncSig
local function SyncTick()
  SyncTick0()
  local sig = tostring(syncState) .. "/" .. tostring(shareLocked)
  if sig ~= lastSyncSig then
    lastSyncSig = sig
    Broadcast()
    pcall(Refresh)
  end
end

local bannerF
Banner = function(l1, l2, secs)
  if not bannerF then
    local S = KQG.Skin
    local b = CreateFrame("Frame", "KQGPartyBanner", UIParent)
    b:SetFrameStrata("FULLSCREEN_DIALOG")
    b:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
    b:SetHeight(84)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    S.Solid(b.bg, S.T.bg0, 0.92)
    b.edge = S.Edge(b, S.T.lineStrong, 1)
    b.bar = b:CreateTexture(nil, "ARTWORK")
    b.bar:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
    b.bar:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 0)
    b.bar:SetWidth(4)
    S.Solid(b.bar, S.T.accent, 1)
    b.t1 = S.Text(b, true, 26, S.T.text)
    b.t1:SetPoint("TOP", b, "TOP", 0, -14)
    b.t2 = S.Text(b, false, S.TYPE.titleM, S.T.accentText)
    b.t2:SetPoint("TOP", b.t1, "BOTTOM", 0, -8)
    b:SetScript("OnUpdate", function(self, el)
      el = el or arg1 or 0
      self.left = (self.left or 0) - el
      if self.left <= 0 then self:Hide() self:SetAlpha(1)
      elseif self.left < 1 then self:SetAlpha(self.left) end
    end)
    bannerF = b
  end
  bannerF.t1:SetText(l1 or "")
  bannerF.t2:SetText(l2 or "")
  -- (0.87.0) 너비는 글에 맞춤
  bannerF:SetWidth(math.max(300, math.ceil(math.max(bannerF.t1:GetStringWidth() or 0, bannerF.t2:GetStringWidth() or 0)) + 64))
  bannerF.left = secs or 8
  bannerF:SetAlpha(1)
  bannerF:Show()
end

KQG.Banner = Banner

SetPartyQuest = function(on, remote, ownerArg)
  local db = KQG.DB()
  on = on and true or false
  if (db.partyQuest and true or false) == on then return end
  db.partyQuest = on
  PM.foKey = nil
  if on then
    if KQG.SetAnchor then KQG.SetAnchor(CurMap()) end
    shareLocked = true   -- 공유는 파티 퀘스트 시작 전에 이미 끝났다
    lockedOwner = (ownerArg and ownerArg ~= "") and ownerArg or OwnerName()
    db.partyPrevGuideOff = KQG.GuideIsOff and KQG.GuideIsOff() or false
    if KQG.GuideSet then KQG.GuideSet(false) end
    if lockedOwner and lockedOwner == PM.Leader() then   -- (0.53.0 6단계) 파티장이 기준
      Print("파티 퀘스트를 시작했습니다. 파티장 " .. lockedOwner .. " 님의 퀘스트 순서에 맞춰 모두 같은 목표를 안내합니다.")
      Banner("파티 퀘스트 시작", "파티장을 따라 함께 진행합니다", 6)
    else
      Print("파티 퀘스트를 시작했습니다. 진행도가 가장 낮은 파티원의 퀘스트 순서에 맞춰 모두 같은 목표를 안내합니다.")
      Banner("파티 퀘스트 시작", "진행도가 가장 낮은 파티원을 따라 함께 진행합니다", 6)
    end
  else
    partyAnchor, lockedOwner, shareLocked = nil, nil, nil
    PM.lockOrder = nil
    if KQG.GuideSet then KQG.GuideSet(db.partyPrevGuideOff and true or false) end
    Print("파티 퀘스트를 중지했습니다. 각자 진행 순서로 돌아갑니다.")
  end
  lastActiveKey = nil
  if KQG.Compute then pcall(KQG.Compute) end
  pcall(SendOrder, true)
  pcall(SendSteps, true)
  if not remote then Send("Q|" .. (on and 1 or 0) .. "|" .. (on and tostring(lockedOwner or "") or ""), "Q") end
  Broadcast()
  Refresh()
end

-- (0.91.0) 파티 세션 시작·끝 (예전 [파티 모드 시작]/[파티 모드 끄기] 단추의 내용). 창 단추·메인 창 페이지·참여 확인이 함께 씀
function PM.StartMode(quiet)
  local db = KQG.DB()
  if db.partyMode then return true end
  local inParty, have, need = Conditions()
  if not (inParty and have == need) then
    if not quiet then Print("조건이 충족되지 않았습니다. 파티원 모두 이 애드온을 쓰는지 확인해 주세요.") end
    return false
  end
  db.partyMode = true
  PM.qManualOff, PM.joinAsk = nil, nil
  if KQG.SetAnchor then KQG.SetAnchor(CurMap()) end
  if KQG.Compute then pcall(KQG.Compute) end
  Print("파티 세션을 시작했습니다. 파티원 모두가 참여하면 퀘스트 공유가 시작되고, 공유가 끝나면 자동으로 함께 진행합니다.")
  if PS() then pcall(PS().Start) end   -- (0.89.0) 새 세션
  PM.stat.pmAt, PM.stat.sync = GetTime(), {}   -- (0.53.0) 첫 동기화 시간 측정
  Broadcast()
  lastReq = 0
  Request()
  Refresh()
  return true
end
function PM.EndMode()
  local db = KQG.DB()
  if not db.partyMode then return end
  if db.partyQuest then SetPartyQuest(false, true) end
  db.partyMode = false
  syncState = nil
  shareLocked = false
  PM.qManualOff = nil
  Print("파티 세션을 끝냈습니다.")
  Send("E|3|-|0|END", "E")   -- (0.88.0) 직접 껐음을 알림(리로드와 구분)
  if PS() then pcall(PS().Clear) end   -- (0.89.0) 저장한 세션도 지움
  Broadcast()
  Refresh()
end
-- (0.91.0 D-3) 공유가 끝나고 모두 같은 지역이면 파티 퀘스트(함께 진행)를 자동으로 켬. 파티장(새 버전)이 있으면 파티장만 켜고 Q로 알림
--   직접 멈춘 경우(PM.qManualOff, /kqg party 함께 끄기)·db.partyAutoQuest == false면 켜지 않음
function PM.AutoQuest()
  local db = KQG.DB()
  if not db.partyMode or db.partyQuest or PM.qManualOff or db.partyAutoQuest == false then return false end
  if PM.Recovering() or syncState ~= "ready" then return false end
  if not (AllReady() and AllSameMap()) then return false end
  local ld = PM.Leader()
  local me = Short(UnitName("player"))
  if ld and ld ~= me then
    local lst = roster[ld]
    if lst and lst.v2 and lst.pm and GetTime() - (lst.t or 0) < STALE then return false end   -- 파티장이 켬
  end
  SetPartyQuest(true, false)
  return true
end
-- (0.91.0 D-4) 파티원이 파티 세션을 시작했는데 나는 아직이면 한 번만 묻기: [참여] [이번엔 안 함]
--   "이번엔 안 함"은 그 사람이 세션을 끝냈다가(E) 다시 시작하거나 파티가 바뀔 때까지 다시 묻지 않음. 파티를 떠나면 기록을 지움
PM.joinSkip = {}
function PM.JoinCheck()
  local db = KQG.DB()
  if not InParty() then
    if PM.joinAsk and PM.joinF then PM.joinF:Hide() end
    PM.joinSkip, PM.joinAsk = {}, nil
    return nil
  end
  if db.partyMode or db.partyJoinAsk == false or PM.resumeAt or PM.Recovering() then
    if PM.joinAsk and PM.joinF then PM.joinF:Hide() end
    PM.joinAsk = nil
    return nil
  end
  local who
  for _, m in ipairs(Members()) do
    local nm = Short(m.name)
    local st = not m.me and roster[nm]
    if st and st.pm and st.v2 and not st.ended and GetTime() - (st.t or 0) < STALE and not PM.joinSkip[nm] then who = nm break end
  end
  if not who then
    if PM.joinAsk and PM.joinF then PM.joinF:Hide() end
    PM.joinAsk = nil
    return nil
  end
  if PM.joinAsk and PM.joinAsk.name == who then return who end
  PM.joinAsk = { name = who, at = GetTime() }
  PM.ShowJoin(who)
  return who
end
function PM.Join(yes)
  local a = PM.joinAsk
  PM.joinAsk = nil
  if not a then return end
  if yes then PM.StartMode() else
    PM.joinSkip[a.name] = true
    Print("이번에는 참여하지 않습니다. 파티 창의 [파티 세션 시작]으로 언제든 참여할 수 있습니다.")
  end
  if PM.joinF then PM.joinF:Hide() end
  if KQG.PartyPageDirty then pcall(KQG.PartyPageDirty) end
end
function PM.ShowJoin(who)
  if KQG.PartyPageDirty then pcall(KQG.PartyPageDirty) end
  local S = KQG.Skin
  if not (S and S.Notice) then return end
  if not PM.joinF then   -- 공통 알림 카드(Skin S.Notice). 블리자드 StaticPopup은 건드리지 않음
    local n = S.Notice("KQGPartyJoinAsk", "파티 세션", 380)
    n:SetPoint("TOP", UIParent, "TOP", 0, -160)
    n:AddButton("참여", "primary", function() PM.Join(true) end)
    n:AddButton("이번엔 안 함", "secondary", function() PM.Join(false) end)
    if UISpecialFrames then tinsert(UISpecialFrames, "KQGPartyJoinAsk") end
    PM.joinF = n
  end
  PM.joinF:Show()
  PM.joinF:SetBody(who .. " 님이 파티 세션을 시작했어요. 참여할까요?", "참여하면 서로 받은 퀘스트를 공유하고 진행도를 함께 봐요. 이 파티에서는 다시 묻지 않아요.")
end
PM.AllReady = function() return AllReady() end
PM.MyStatus = function() return MyStatus() end
PM.Frac = function(st) return Frac(st) end
PM.Stale = STALE
PM.SetPQ = function(on, remote) SetPartyQuest(on, remote) end
PM.ShareInfo = function() return lastShare end
PM.Refresh = function() pcall(Refresh) end
PM.AllPM = function() return AllPM() end
PM.AllSameMap = function() return AllSameMap() end
PM.Conditions = function() return Conditions() end
PM.Sync = function() return syncState, syncCount end
PM.Owner = function() return OwnerName() end
PM.Title = function(qid) return QuestTitle(qid) end

local function Build()
  local f = CreateFrame("Frame", "KQGPartyFrame", UIParent)
  f:SetWidth(340)
  f:SetHeight(434)
  f:SetFrameStrata("MEDIUM")
  f:EnableMouse(true)
  pcall(f.SetClampedToScreen, f, true)   -- 파티원이 많아 길어져도 화면 아래로 나가지 않게
  f:Hide()
  -- (0.84.0) B안 작은 창(AGENTS.md 0절): 공통 머리 띠 + 카드 셋(시작 조건 · 파티원 · 상태). 자리는 PM.Narrow
  local S = KQG.Skin
  local T = S.T
  f.head = S.MiniHead(f, "파티 진행")
  f.panels = { cond = S.Panel(f), list = S.Panel(f), stat = S.Panel(f) }
  -- (0.76.0) 메인 창 안에서 숨길 바탕·테두리·제목·머리 띠·× (MainPages.lua)
  f.bg, f.title, f.edges, f.gline = f.head.bg, f.head.title, f.head.edge, { f.head.band, f.head.sep }
  f.close = S.IconButton(f, "×", function() f:Hide() end)
  f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -8)

  local function Txt(size, bold, c, text)
    local fs = S.Text(f, bold, size, c)
    if text then fs:SetText(text) end
    return fs
  end
  local function Btn(text, kind, h)
    local b = S.NewButton(f, text, kind, 100, h)
    b.label, b.bg = b.cText, b.cBg
    return b
  end
  f.hd = Txt(S.TYPE.section, true, T.text, "시작 조건")
  f.c1 = Txt(12, false, T.text)
  f.c2 = Txt(12, false, T.text)

  local qbtn = Btn("", "secondary", 30)
  qbtn:SetScript("OnClick", function()
    local db = KQG.DB()
    if not db.partyMode then
      Print("먼저 아래의 '파티 모드 시작'을 눌러 주세요.")
      return
    end
    if not AllPM() then
      Print("파티원 모두가 파티 모드를 켜야 파티 퀘스트를 시작할 수 있습니다.")
      return
    end
    if not db.partyQuest and not AllReady() then
      Print("퀘스트 공유가 모두 끝나면 파티 퀘스트를 시작할 수 있습니다.")
      return
    end
    if db.partyQuest then
      PM.qManualOff = true   -- (0.91.0) 직접 멈추면 자동으로 다시 켜지 않음
      SetPartyQuest(false, false)
    else
      PM.qManualOff = nil
      if not AllSameMap() then
        Print("파티원이 모두 같은 지역에 있어야 시작할 수 있습니다.")
        return
      end
      SetPartyQuest(true, false)
    end
  end)
  f.qbtn = qbtn

  local btn = Btn("", "secondary", 30)
  btn:SetScript("OnClick", function()   -- (0.91.0 D-3) [파티 세션 시작] / [파티 세션 끝내기] 단추 하나
    if KQG.DB().partyMode then PM.EndMode() else PM.StartMode() end
  end)
  f.btn = btn

  local function Toggle(label, field)
    local b = Btn("", "secondary", 26)
    b.refresh = function()
      if field == "partyShare" and f.sameOk == false then
        b.label:SetText("자동 공유: 다른 지역")   -- (0.53.0) 예전 글은 버튼보다 길어 넘쳤음
      else
        b.on = KQG.DB()[field] ~= false
        b.label:SetText(label .. " " .. (b.on and "켜짐" or "꺼짐"))
      end
      pcall(PM.Style)
    end
    b:SetScript("OnClick", function()
      if field == "partyShare" and frame and frame.sameOk == false then
        Print("파티원이 모두 같은 지역에 있어야 공유 버튼을 쓸 수 있습니다.")
        return
      end
      local d = KQG.DB()
      d[field] = not (d[field] ~= false)
      b.refresh()
    end)
    b.refresh()
    return b
  end
  f.tShare = Toggle("퀘스트 자동 공유", "partyShare")
  f.tAccept = Toggle("자동 수락", "partyAccept")
  -- (0.53.0 7단계) 파티장 버튼: 다음 퀘스트 지정(지금 단계의 퀘스트), 순서 잠금
  local function Lead(fn)
    local b = Btn("", "secondary", 26)
    b:SetScript("OnClick", function()
      local ok, err = pcall(fn)
      if not ok and KQG.ReportBug then KQG.ReportBug("파티장버튼", err, "") end
      pcall(PM.LeadButtons)
      Refresh()
    end)
    return b
  end
  f.bNext = Lead(PM.ClickNext)
  f.bLock = Lead(PM.ClickLock)

  f.hd2 = Txt(S.TYPE.section, true, T.text, "파티원")
  f.heads = {}
  for i, h in ipairs({ "이름", "애드온", "Lv", "지역", "파티 모드", "퀘스트" }) do f.heads[i] = Txt(10, false, T.muted, h) end
  f.rows = {}
  for i = 1, ROWS do
    local row = CreateFrame("Frame", nil, f)
    row:SetSize(300, 22)
    row.bg = row:CreateTexture(nil, "BACKGROUND")
    S.Solid(row.bg, T.bg3, 1)
    for idx, k in ipairs(PM.COLS) do
      local fs = S.Text(row, false, 11, T.text)
      fs:SetJustifyH(idx >= 5 and "CENTER" or "LEFT")
      pcall(fs.SetWordWrap, fs, false)
      row[k] = fs
    end
    for _, k in ipairs({ "pm", "pq" }) do pcall(row[k].SetFont, row[k], STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 15, "") end
    row.sub = S.Text(row, false, 10, T.muted)
    row.sub:SetPoint("TOPLEFT", row, "BOTTOMLEFT", 4, 1)
    pcall(row.sub.SetMaxLines, row.sub, 2)
    row:Hide()
    f.rows[i] = row
  end
  f.more = Txt(11, false, T.muted)
  f.note = Txt(11, false, T.muted, "파티 모드 중에는 이 지역 퀘스트를 없는 파티원에게 자동으로 공유하고, 같이 하다 새로 받은 퀘스트도 공유해요. 안내 단계 옆 '필요:'는 그 단계가 필요한 파티원이에요. 친구 퀘스트의 선행이 없으면 선행부터 안내해요.")
  pcall(f.note.SetSpacing, f.note, 2)
  f.last = Txt(11, false, T.text)
  pcall(f.last.SetSpacing, f.last, 2)
  f:SetScript("OnShow", function()
    Broadcast()
    Request()
    Refresh()
  end)
  local acc = 0
  f:SetScript("OnUpdate", function(_, el)
    acc = acc + (el or arg1 or 0)
    if acc < 1 then return end
    acc = 0
    Refresh()
  end)
  frame = f
  -- 기본 애드온 창을 닫으면 파티 창도 같이 닫습니다.
  local main = _G["KQGFrame"]
  if main and main.HookScript then
    main:HookScript("OnHide", function()
      if frame and not frame.acDocked then frame:Hide() end -- (0.76.0) 메인 창 모험 › 파티에 붙은 창은 그대로
      local gf = _G["KQGGearFrame"]
      if gf and not gf.acDocked then gf:Hide() end -- (0.76.0) 메인 창 안에 붙은 창은 그대로
    end)
  end
end

-- ===== (0.77.0) 통합 메인 창 모험 › 파티: 넓은 배치 (B안) =====
-- 큰 메인 창 가운데에 340폭 창이 작게 떠 있던 것을(사용자 2026-12-11 "덜렁 있는 느낌") 고칩니다.
-- 같은 창·같은 위젯·같은 Refresh를 쓰고, 붙어 있는 동안만 자리와 색을 바꿉니다(기능은 그대로).
--   왼쪽 카드(폭 300): 시작 조건 · 파티 퀘스트/파티 모드 단추 · 자동 공유/자동 수락 · 파티장 단추 · 상태 글 · 설명
--   오른쪽 카드(나머지 폭): 파티원 표(열 폭은 카드 폭에 맞춰 늘어남)
-- (0.84.0) 떼면(길잡이 옆) PM.Narrow가 작은 창 자리로 다시 놓습니다. 색은 두 배치가 같습니다(PM.Style).
PM.W_LEFT = 300
PM.W_ROW_STEP = 42
PM.COLS = { "name", "addon", "lv", "zone", "pm", "pq" }

function PM.At(r, x, y, w, h)
  r:ClearAllPoints()
  r:SetPoint("TOPLEFT", frame, "TOPLEFT", x, y)
  if w then r:SetWidth(w) end
  if h then r:SetHeight(h) end
end

-- 작은 창(340폭) 자리: 카드 셋을 위에서부터. shown = 보이는 파티원 줄 수, more = "외 n명" 줄이 있음
--   파티원 줄 아래 글이 길면 두 줄까지 내려 쓰고, 창 높이는 내용에 맞춥니다.
PM.N_X = { 0, 76, 114, 138, 222, 268 }
PM.N_W = { 74, 36, 22, 82, 44, 28 }
function PM.Narrow(shown, more)
  local f, At = frame, PM.At
  local X, L, W = 14, 24, 292
  local half = (W - 6) / 2
  local function H(fs) return math.ceil(tonumber(fs:GetStringHeight()) or 12) end
  At(f.hd, L, -58)
  At(f.c1, L, -81)
  At(f.c2, L, -100)
  f.qbtn:Hide()   -- (0.91.0 D-3) 파티 퀘스트는 공유가 끝나면 자동. 단추는 [파티 세션] 하나
  At(f.btn, L, -124, W, 30)
  At(f.tShare, L, -160, half, 26)
  At(f.tAccept, L + half + 6, -160, half, 26)
  At(f.bNext, L, -192, half, 26)
  At(f.bLock, L + half + 6, -192, half, 26)
  f.panels.cond:Place(X, -48, 312, 180)
  local top = -236
  At(f.hd2, L, top - 10)
  for i, h in ipairs(f.heads) do At(h, 24 + PM.N_X[i], top - 32) end
  local y = top - 48
  for i, row in ipairs(f.rows) do
    for c, k in ipairs(PM.COLS) do
      row[k]:ClearAllPoints()
      row[k]:SetPoint("LEFT", row, "LEFT", PM.N_X[c] + 4, 0)
      row[k]:SetWidth(PM.N_W[c])
    end
    row.sub:SetWidth(292)
    pcall(row.sub.SetWordWrap, row.sub, true)
    At(row, 20, y, 300, 22)
    local sh = H(row.sub) + 4
    row.bg:ClearAllPoints()
    row.bg:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.bg:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, -sh)
    if i <= shown then y = y - 22 - sh - 4 end
  end
  At(f.more, L, y - 2)
  if more then y = y - 18 end
  f.listBottom = -y + 4   -- 파티원 카드 아래 끝
  f.panels.list:Place(X, top, 312, f.listBottom + top)
  local st = -(f.listBottom + 8)
  At(f.last, L, st - 10, W)
  local ny = st - 10 - H(f.last) - 8
  At(f.note, L, ny, W)
  local bottom = ny - H(f.note) - 10
  f.panels.stat:Place(X, st, 312, st - bottom)
  f:SetHeight(-bottom + 12)
end

-- 오른쪽 표 열 자리: 카드 안쪽 폭에 비율로
function PM.WideColumns()
  local f = frame
  if not (f and f.wide) then return end
  local fw = tonumber(f:GetWidth()) or 0
  local inner = math.max(340, fw - PM.W_LEFT - 12 - 28)
  local ratio = { 0.27, 0.14, 0.08, 0.27, 0.12, 0.12 }
  local xs, x = {}, 0
  for i, r in ipairs(ratio) do xs[i] = x; x = x + inner * r end
  for i, h in ipairs(f.heads or {}) do
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", f, "TOPLEFT", PM.W_LEFT + 12 + 14 + xs[i] + 4, -42)
  end
  for _, row in ipairs(f.rows or {}) do
    row:SetWidth(inner)
    for i, k in ipairs(PM.COLS) do
      row[k]:ClearAllPoints()
      row[k]:SetPoint("LEFT", row, "LEFT", xs[i] + 4, 0)
      row[k]:SetWidth(inner * ratio[i] - 6)
    end
    row.sub:SetWidth(inner - 8)
  end
end

function PM.WideCard(f, key)
  if f[key] then return f[key] end
  local S = KQG.Skin
  local c = { fill = f:CreateTexture(nil, "BACKGROUND", nil, 1) }
  S.Solid(c.fill, S.T.bg2, 1)
  c.edge = {}
  for i = 1, 4 do
    c.edge[i] = f:CreateTexture(nil, "BACKGROUND", nil, 2)
    S.Solid(c.edge[i], S.T.lineStrong, 0.55)
  end
  f[key] = c
  return c
end

function PM.PlaceCard(c, l, t, r, b, f)
  c.fill:ClearAllPoints()
  c.fill:SetPoint("TOPLEFT", f, "TOPLEFT", l, t)
  if r then c.fill:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", r, b) else
    c.fill:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", l, b)
    c.fill:SetWidth(PM.W_LEFT)
  end
  local e = c.edge
  for i = 1, 4 do e[i]:ClearAllPoints() end
  e[1]:SetPoint("TOPLEFT", c.fill, "TOPLEFT") e[1]:SetPoint("TOPRIGHT", c.fill, "TOPRIGHT") e[1]:SetHeight(1)
  e[2]:SetPoint("BOTTOMLEFT", c.fill, "BOTTOMLEFT") e[2]:SetPoint("BOTTOMRIGHT", c.fill, "BOTTOMRIGHT") e[2]:SetHeight(1)
  e[3]:SetPoint("TOPLEFT", c.fill, "TOPLEFT") e[3]:SetPoint("BOTTOMLEFT", c.fill, "BOTTOMLEFT") e[3]:SetWidth(1)
  e[4]:SetPoint("TOPRIGHT", c.fill, "TOPRIGHT") e[4]:SetPoint("BOTTOMRIGHT", c.fill, "BOTTOMRIGHT") e[4]:SetWidth(1)
end

function PM.ShowCard(c, on)
  if not c then return end
  c.fill:SetShown(on)
  for i = 1, 4 do c.edge[i]:SetShown(on) end
end

-- 단추 색(B안, 두 배치 공통): 누를 주 단추 = 청록(한 화면 1개), 켜진 것 = 청록 틴트, 보통 = 올린 칸, 못 누름 = 흐리게
PM.OFF = { fill = "bg2", a = 1, hover = 1, ink = "disabled", edge = "line" }
function PM.Paint(b, kind)
  if not b or b.kind == kind then return end
  b.kind = kind
  b:SetKind(kind == "off" and "secondary" or kind)
  if kind == "off" then
    local S = KQG.Skin
    b.cK = PM.OFF
    S.Solid(b.cBg, S.T.bg2, 1)
    S.Ink(b.cText, S.T.disabled)
    b.cEdge:Color(S.T.line, 1)
  end
end
function PM.Style()
  local f = frame
  if not f then return end
  local st, Paint = f.st or {}, PM.Paint
  Paint(f.qbtn, st.qon and "selected" or (st.allPm and "primary" or "off"))
  Paint(f.btn, st.on and "selected" or (st.allOk and "primary" or "secondary"))
  for _, b in ipairs({ f.tShare, f.tAccept }) do
    Paint(b, (b == f.tShare and f.sameOk == false) and "off" or (b.on and "selected" or "secondary"))
  end
  for _, b in ipairs({ f.bNext, f.bLock }) do
    Paint(b, not b.can and "off" or (b.on and "selected" or "secondary"))
  end
end

-- 붙을 때 on = true, 뗄 때 false (MainPages.lua의 onDock)
function PM.SetWide(on)
  local f = frame
  if not f or (on and true or false) == (f.wide and true or false) then return end
  if on then
    f.wide = true
    for _, p in pairs(f.panels) do p:Hide() end
    local L, W = 14, PM.W_LEFT - 28
    local left, right = PM.WideCard(f, "wCardL"), PM.WideCard(f, "wCardR")
    PM.PlaceCard(left, 0, 0, nil, 0, f)
    PM.PlaceCard(right, PM.W_LEFT + 12, 0, 0, 0, f)
    PM.ShowCard(left, true) PM.ShowCard(right, true)
    local At = PM.At
    At(f.hd, L, -14)
    At(f.c1, L, -40)
    At(f.c2, L, -60)
    f.qbtn:Hide()   -- (0.91.0 D-3)
    At(f.btn, L, -86, W, 30)
    local half = (W - 6) / 2
    At(f.tShare, L, -126, half, 26)
    At(f.tAccept, L + half + 6, -126, half, 26)
    At(f.bNext, L, -158, half, 26)
    At(f.bLock, L + half + 6, -158, half, 26)
    At(f.last, L, -198, W)
    f.note:ClearAllPoints()
    f.note:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", L, 14)
    f.note:SetWidth(W)
    local RX = PM.W_LEFT + 12 + 14
    At(f.hd2, RX, -14)
    for i, row in ipairs(f.rows or {}) do
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", f, "TOPLEFT", RX, -62 - (i - 1) * PM.W_ROW_STEP)
      row:SetHeight(24)
      row.bg:ClearAllPoints()
      row.bg:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
      row.bg:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, -14)
      pcall(row.sub.SetWordWrap, row.sub, false)
    end
    if not f.kqgWideHooked and f.HookScript then
      f.kqgWideHooked = true
      f:HookScript("OnSizeChanged", function() if f.wide then pcall(PM.WideColumns) end end)
    end
    PM.WideColumns()
  else
    f.wide = nil
    f:SetWidth(340)
    PM.ShowCard(f.wCardL, false) PM.ShowCard(f.wCardR, false)
    PM.Narrow(0)   -- 줄 수와 높이는 다음 Refresh에서
  end
  if f:IsShown() then pcall(Refresh) end
  if f.tShare and f.tShare.refresh then f.tShare.refresh() end
  if f.tAccept and f.tAccept.refresh then f.tAccept.refresh() end
  pcall(PM.LeadButtons)
end
PM.Frame = function() return frame end -- 시험용
KQG.PartySetWide = function(on) PM.SetWide(on) end -- MainPages.lua(메인 창 모험 › 파티)

local function Dock()
  local main = _G["KQGFrame"]
  if not (frame and main) or frame.acDocked then return end
  local base, side = main, "right"
  local gf = _G["KQGGearFrame"]
  if gf and gf.IsShown and gf:IsShown() and not gf.acDocked then
    base = gf
    local gl, ml = gf:GetLeft(), main:GetLeft()
    if gl and ml and gl < ml then side = "left" end
  end
  if side == "right" then
    local r = base:GetRight()
    local sw = UIParent:GetWidth()
    if r and sw and r + frame:GetWidth() > sw then
      frame:ClearAllPoints()
      frame:SetPoint("TOPLEFT", base, "BOTTOMLEFT", 0, -2)
      return
    end
  end
  frame:ClearAllPoints()
  if side == "right" then
    frame:SetPoint("TOPLEFT", base, "TOPRIGHT", 0, 0)
  else
    frame:SetPoint("TOPRIGHT", base, "TOPLEFT", 0, 0)
  end
end

KQG.ToggleParty = function()
  if not frame then Build() end
  if frame:IsShown() then frame:Hide() else
    Dock()
    frame:Show()
  end
end


-- ===== (0.53.0) 공유 결과(시스템 메시지)와 공유받은 수락 창 =====
-- 공유 결과 문구(ERR_QUEST_PUSH_*)는 게임 전역 문자열입니다. 있는 것만 씁니다(2026-11-29 게임 확인: BUSY·SUCCESS·ACCEPTED 있음).
local PUSH_KINDS = {
  { "ACCEPTED_S", "acc" }, { "BUSY_S", "busy" }, { "SUCCESS_S", "sent" }, { "TOO_FAR_S", "far" },
  { "ONQUEST_S", "cant" }, { "ALREADY_DONE_S", "cant" }, { "DECLINED_S", "cant" }, { "INVALID_S", "cant" },
  { "LOG_FULL_S", "cant" }, { "NOT_IN_PARTY_S", "cant" }, { "NOT_ALLOWED_S", "cant" }, { "DIFFERENTSERVERDAILY_S", "cant" },
}
function PM.Patterns()
  if PM.pats then return PM.pats end
  local out = {}
  for _, e in ipairs(PUSH_KINDS) do
    local fmt = rawget(_G, "ERR_QUEST_PUSH_" .. e[1])
    if type(fmt) == "string" and string.find(fmt, "%s", 1, true) then
      local p = string.gsub(fmt, "%%s", "\001")
      p = string.gsub(p, "([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
      p = string.gsub(p, "\001", "(.+)")
      out[#out + 1] = { pat = "^" .. p .. "$", kind = e[2] }
    end
  end
  PM.pats = out
  return out
end

-- 공유 결과 한 줄 처리. 결과를 기다리는 공유(PM.push)가 있을 때만 씁니다.
function PM.OnSystem(text)
  local p = PM.push
  if type(text) ~= "string" or Secret(text) or not p then return end
  for _, e in ipairs(PM.Patterns()) do
    local who = string.match(text, e.pat)
    if who then
      who = Short(who)
      local s, now = PM.stat, GetTime()
      local title = QuestTitle(p.qid)
      if e.kind == "acc" then
        s.shareOk = s.shareOk + 1
        p.got[who] = "acc"
        local st = roster[who]
        if st and st.ids then st.ids[p.qid] = true if not st.prov then st.prov = {} end st.prov[p.qid] = true end   -- 다음 상태 메시지 전까지 받은 것으로 봄
        if st and st.want then st.want[p.qid] = nil end
        lastShare = title .. " → " .. who .. " 수락"
      elseif e.kind == "busy" then
        s.shareBusy = s.shareBusy + 1
        p.got[who] = "busy"
        if (PM.tries[p.qid] or 0) < 3 then PM.retryAt[p.qid] = now + 4 end
        lastShare = title .. " → " .. who .. " 다른 용무 중 (잠시 뒤 다시)"
      elseif e.kind == "far" then
        p.got[who] = "far"
        PM.retryAt[p.qid] = now + 10
      elseif e.kind == "cant" then
        s.shareCant = s.shareCant + 1
        p.got[who] = "cant"
        PM.cant[who] = PM.cant[who] or {}
        PM.cant[who][p.qid] = true
        lastShare = title .. " → " .. who .. " 받을 수 없음"
      end
      if PC() then PC().Mark(p.qid, who, e.kind) end   -- (0.90.0) 공유 기록: acc·busy·far·cant (acc는 아직 '받음'이 아님)
      -- 기다리던 사람이 모두 답했으면 바로 다음 공유로
      local all = true
      for nm in pairs(p.need) do if not p.got[nm] then all = false end end
      if all then PM.push = nil end
      return e.kind
    end
  end
  -- 읽지 못한 결과 문구(기다리던 사람 이름이 들어 있음)는 측정에 남김: 문구가 다른 이벤트로 오는지 확인용
  for nm in pairs(p.need) do
    if string.find(text, nm, 1, true) then
      PM.stat.unread = PM.stat.unread + 1
      PM.stat.lastUnread = string.sub(text, 1, 80)
      break
    end
  end
end

-- 지금 열린 수락 창이 파티원이 공유한 것이면 그 사람 이름 (NPC나 모르는 사람, 비밀값이면 nil)
KQG.PartySharedDetail = function()
  if not InParty() then return nil end
  local okP, isP = pcall(UnitIsPlayer, "npc")
  if not okP or Secret(isP) or not isP then return nil end
  local okN, nm = pcall(UnitName, "npc")
  if not okN or Secret(nm) or type(nm) ~= "string" or nm == "" then return nil end
  nm = Short(nm)
  for _, m in ipairs(Members()) do
    if not m.me and Short(m.name) == nm then return nm end
  end
  return nil
end

-- 공유받은 수락 창 자동 수락 (예전 QUEST_ACCEPT_CONFIRM은 호위 퀘스트용이라 공유받은 퀘스트에는 안 걸렸음)
function PM.OnDetail()
  local d = KQG.DB()
  if not (d.partyMode and d.partyAccept ~= false) then return end
  if IsShiftKeyDown and IsShiftKeyDown() then return end
  local who = KQG.PartySharedDetail()
  if not (who and roster[who]) then return end
  -- 다른 애드온(DaylightUI·Questie)의 자동 수락이 켜져 있으면 그쪽에 맡김
  local FL = KQG.Flow
  if FL and FL.OtherAuto then
    local okO, other = pcall(FL.OtherAuto)
    if okO and other then return end
  end
  local title
  pcall(function() title = GetTitleText and GetTitleText() end)
  if Secret(title) or type(title) ~= "string" then title = "퀘스트" end
  if type(AcceptQuest) ~= "function" then return end
  local ok = pcall(AcceptQuest)
  lastShare = "받음: " .. title .. (ok and " (자동 수락)" or " (수락 실패)")
  if ok then Print(who .. " 님이 공유한 퀘스트를 자동 수락했습니다: " .. title) end
end

-- 측정 결과 (/kqg party stat)
-- (0.53.0 5단계) /kqg party q <번호>: 그 퀘스트의 파티원별 상태
function PM.QLines(qid)
  local L = { "「" .. QuestTitle(qid) .. "」(" .. qid .. ") 파티원별 상태" }
  for _, m in ipairs(Members()) do
    local nm = Short(m.name)
    local s = PM.QState(m.me and nil or m.name, qid)
    local st = not m.me and roster[nm]
    local tail = ""
    if not m.me and st and PM.Quiet(st) then tail = " (응답 없음)" end
    if not m.me and st and not st.v2 then tail = tail .. " (예전 버전: 받을 수 있음·선행 필요는 모름)" end
    local extra = PC() and PC().QLine and PC().QLine(m.me and nil or nm, qid) or ""   -- (0.90.0) 목표 수량·공유 기록
    L[#L + 1] = "  " .. nm .. ": " .. (s and PM.STATE_TEXT[s] or "모름") .. extra .. tail
  end
  return L
end

function PM.StatLines()
  local s, L = PM.stat, {}
  local function Kinds(t)
    local ks = {}
    for k, v in pairs(t) do ks[#ks + 1] = k .. " " .. v end
    table.sort(ks)
    return table.concat(ks, ", ")
  end
  local n, rn = 0, 0
  for _, v in pairs(s.sent) do n = n + v end
  for _, v in pairs(s.recv) do rn = rn + v end
  L[#L + 1] = string.format("측정 %d초: 보낸 메시지 %d개 (%s), %d바이트", GetTime() - s.t0, n, Kinds(s.sent), s.bytes)
  L[#L + 1] = "  겹쳐서 안 보낸 것 " .. s.replaced .. " / 거절돼 다시 보냄 " .. s.retry .. " / 버림 " .. s.drop .. " / 큐 대기 " .. #PM.q
  L[#L + 1] = string.format("  받은 메시지 %d개 (%s), %d바이트 / 같은 내용 다시 받음 %d / 해시 불일치 %d / 다시 요청 %d",
    rn, Kinds(s.recv), s.recvBytes, s.dup, s.mismatch, s.asks)
  local sy = {}
  for nm, t in pairs(s.sync) do sy[#sy + 1] = nm .. " " .. string.format("%.1f", t) .. "초" end
  table.sort(sy)
  L[#L + 1] = "  첫 동기화(파티 모드 켬 → 상태 다 받음): " .. (#sy > 0 and table.concat(sy, ", ") or "-")
  local took = s.shareStart and ((s.shareEnd or GetTime()) - s.shareStart) or nil
  L[#L + 1] = "  공유: 시도 " .. s.shareN .. " / 수락 " .. s.shareOk .. " / 다른 용무 중 " .. s.shareBusy .. " / 받을 수 없음 " .. s.shareCant
    .. (s.unread > 0 and (" / 못 읽은 결과 " .. s.unread .. " (" .. tostring(s.lastUnread) .. ")") or "")
    .. (took and (" / 걸린 시간 " .. string.format("%.0f", took) .. "초" .. (s.shareEnd and "" or " (진행 중)")) or "")
  return L
end

-- (0.53.0 7단계) 파티 창 글. 지금 단계(U), 파티원 줄 아래 한 줄, 상태 글 첫 줄, 파티장 버튼
PM.KIND_TEXT = { accept = "수락", doing = "수행", turnin = "제출" }
PM.pendBy = {}

-- 내 지금 단계: 이동이 아닌 첫 단계의 종류와 첫 퀘스트
function PM.CurStep()
  for _, g in ipairs(KQG.Steps and KQG.Steps() or {}) do
    if PM.KIND_TEXT[g.kind] and type(g.quests) == "table" and g.quests[1] then return g.kind, g.quests[1] end
  end
  return nil
end

-- 3초마다: 지금 단계가 바뀌었으면 U|1|종류|번호 (새 버전끼리, 예전 버전은 모르는 종류라 무시)
function PM.CurBeat()
  local d = KQG.DB()
  if not (d.partyMode and InParty()) then return end
  local any = false   -- 받을 새 버전 파티원이 있을 때만
  for _, st in pairs(roster) do if st.v2 and st.t and GetTime() - st.t < STALE then any = true end end
  if not any then return end
  local k, q = PM.CurStep()
  local key = k and (k .. "|" .. q) or "-|0"
  if key == PM.last.U then return end
  PM.last.U = key
  Send("U|1|" .. key, "U")
end

function PM.OnU(sender, msg)
  local k, q = string.match(msg, "^U|1|([%a%-]+)|(%d+)$")
  local st = roster[sender]
  if not (k and st) then return end
  q = tonumber(q)
  st.cur = (PM.KIND_TEXT[k] and q > 0) and { kind = k, qid = q, t = GetTime() } or nil
end

local function Ago(t) return math.floor(math.max(0, GetTime() - (t or 0)) + 0.5) end

-- 파티원 줄 아래 한 줄: "파티장 · 기준 · 동기화 3초 전 · 공유 대기 2 · 지금: 제목 수행"
function PM.RowText(m)
  local nm = Short(m.name)
  local p = {}
  if PM.Leader() == nm then p[#p + 1] = "|cfff2b851파티장|r" end
  if KQG.PartyActive() and OwnerName() == nm then p[#p + 1] = "|cff8cd98c기준|r" end
  local cur
  if m.me then
    local k, q = PM.CurStep()
    if q then cur = { kind = k, qid = q } end
  else
    local st = roster[nm]
    if not st then
      p[#p + 1] = "애드온 정보 없음"
      return table.concat(p, " · ")
    end
    if PM.Quiet(st) then p[#p + 1] = "|cffed5c4d응답 없음 (" .. Ago(st.t) .. "초)|r"
    else p[#p + 1] = "동기화 " .. Ago(st.t) .. "초 전" end
    if not st.v2 then p[#p + 1] = "예전 버전" end
    local w = PM.pendBy[nm]
    if syncState == "sharing" and w and w > 0 then p[#p + 1] = "|cfff2b851공유 대기 " .. w .. "|r" end
    cur = st.cur
  end
  if cur then p[#p + 1] = "지금: " .. CutText(QuestTitle(cur.qid), 42) .. " " .. PM.KIND_TEXT[cur.kind] end
  return table.concat(p, " · ")
end

-- 상태 글 첫 줄: 파티장·기준·다음 퀘스트·순서 잠금, 공유 결과 수
function PM.StatusLine()
  local L = {}
  local d = KQG.DB()
  if not (d.partyMode and InParty()) then return "" end
  local p = {}
  local ld = PM.Leader()
  if ld then p[#p + 1] = "파티장 " .. ld end
  if KQG.PartyActive() and lockedOwner then p[#p + 1] = "기준 " .. lockedOwner end
  local nq = PM.NextQ()
  if nq then p[#p + 1] = "다음: " .. CutText(QuestTitle(nq), 40) end
  local cq = PM.CoopQ()
  if cq and PC() then p[#p + 1] = "함께: " .. CutText(QuestTitle(cq), 40) .. (PC().LagText() or "") end
  if PM.lockOrder then p[#p + 1] = "순서 잠금" end
  if #p > 0 then L[#L + 1] = table.concat(p, " · ") end
  local s = PM.stat
  if s.shareN > 0 then
    L[#L + 1] = "공유 수락 " .. s.shareOk .. "/" .. s.shareN .. (s.shareBusy > 0 and (" (바쁨 재시도 " .. s.shareBusy .. ")") or "")
      .. (s.shareCant > 0 and (" · 못 받음 " .. s.shareCant) or "")
  end
  if #L == 0 then return "" end
  return table.concat(L, "\n") .. "\n"
end

-- 파티장 버튼 두 개 (다음 퀘스트 지정, 순서 잠금): 쓸 수 없으면 흐리게
function PM.LeadButtons()
  local f = frame
  if not (f and f.bNext) then return end
  local d = KQG.DB()
  local canN = d.partyMode and InParty() and PM.CanLead()
  local canL = KQG.PartyActive() and OwnerName() == Short(UnitName("player"))
  local function Set(b, can, on, text)
    b.can = can and true or false
    b.label:SetText(text)
    b.on = on and true or false
  end
  Set(f.bNext, canN, PM.nextQ ~= nil, PM.nextQ and "다음 퀘스트 지정 풀기" or "지금 퀘스트를 다음으로")
  Set(f.bLock, canL, PM.lockOrder ~= nil, PM.lockOrder and "순서 잠금 풀기" or "순서 잠금")
  pcall(PM.Style)
end

function PM.ClickNext()
  if not frame.bNext.can then Print("다음 퀘스트 지정은 파티 모드에서 파티장만 할 수 있습니다.") return end
  if PM.nextQ then PM.SetNext(0) return end
  local _, q = PM.CurStep()
  if q then PM.SetNext(q) else Print("지정할 퀘스트 단계가 없습니다.") end
end

function PM.ClickLock()
  if not frame.bLock.can then Print("순서 잠금은 파티 퀘스트 중 기준 파티원만 할 수 있습니다.") return end
  PM.Lock(not PM.lockOrder)
end

-- (0.53.0 6단계) 파티장 제어: 기준 이어받기, 다음 퀘스트 지정(T), 순서 잠금. 계획만 공유하고 각자의 진행 상태는 따로입니다.
-- 파티장 판단은 UnitIsGroupLeader가 있을 때만. 없으면 파티장 대신 기준 파티원이 같은 일을 합니다.
function PM.CanLead()
  local me = Short(UnitName("player"))
  local L = PM.Leader()
  if L then return L == me end
  return OwnerName() == me
end
function PM.IsLeadSender(sender)
  local L = PM.Leader()
  if L then return sender == L end
  return sender == OwnerName()
end

-- 파티 퀘스트 기준을 name으로 바꿈 (나이거나, 정보가 최신인 새 버전 파티원만). 바꾸면 true
function PM.TakeOwner(name, why)
  local me = Short(UnitName("player"))
  if not name or name == lockedOwner then return false end
  if name ~= me then
    local st = roster[name]
    if not (st and st.v2 and st.t and GetTime() - st.t < STALE) then return false end
  end
  lockedOwner = name
  PM.lockOrder = nil   -- 순서 잠금은 기준이 바뀌면 풂
  PM.foKey, lastActiveKey = nil, nil
  Print(why .. " 파티 퀘스트 기준을 " .. name .. " 님으로 이어 갑니다.")
  if KQG.Compute then pcall(KQG.Compute) end
  if name == me then
    pcall(SendOrder, true)
    pcall(SendSteps, true)
    Send("Q|1|" .. name, "Q")
  end
  return true
end

-- 파티장이 바뀌었는지 (PARTY_LEADER_CHANGED, 그리고 3초마다)
function PM.LeaderTick()
  local L = PM.Leader()
  local prev = PM.leader
  PM.leader = L
  if not (L and prev and L ~= prev) then return end
  if PM.nextQ and PM.nextQ.from ~= L then PM.nextQ = nil PM.foKey = nil end   -- 앞 파티장이 지정한 다음 퀘스트는 풂
  local d = KQG.DB()
  -- 앞 파티장이 기준이던 파티 퀘스트만 새 파티장에게 넘김 (진행도로 정한 기준은 그대로)
  if d.partyQuest and lockedOwner == prev then PM.TakeOwner(L, "파티장이 바뀌어") end
end

-- 파티장이 다음 퀘스트 지정. qid가 0이나 nil이면 지정을 풂
function PM.SetNext(qid)
  if not InParty() or not KQG.DB().partyMode then Print("파티 모드에서만 쓸 수 있습니다.") return false end
  if not PM.CanLead() then Print("다음 퀘스트 지정은 파티장만 할 수 있습니다.") return false end
  if not qid or qid == 0 then
    PM.nextQ = nil
    Send("T|1|0", "T")
    Print("다음 퀘스트 지정을 풀었습니다.")
  else
    PM.nextQ = { qid = qid, from = Short(UnitName("player")), t = GetTime() }
    Send("T|1|" .. qid, "T")
    Print("다음 퀘스트로 「" .. QuestTitle(qid) .. "」를 지정했습니다. 파티원 모두 이 퀘스트 단계를 먼저 안내합니다.")
  end
  PM.foKey = nil
  if KQG.Compute then pcall(KQG.Compute) end
  pcall(SendOrder, true)
  return true
end

function PM.OnT(sender, msg)
  local qid = tonumber(string.match(msg, "^T|1|(%d+)$") or "")
  if not qid or not KQG.DB().partyMode or not PM.IsLeadSender(sender) then return end
  if qid == 0 then
    if not PM.nextQ then return end
    PM.nextQ = nil
    Print(sender .. " 님이 다음 퀘스트 지정을 풀었습니다.")
  else
    if PM.nextQ and PM.nextQ.qid == qid and PM.nextQ.from == sender then PM.nextQ.t = GetTime() return end
    PM.nextQ = { qid = qid, from = sender, t = GetTime() }
    Print(sender .. " 님이 다음 퀘스트로 「" .. QuestTitle(qid) .. "」를 지정했습니다. 이 퀘스트 단계를 먼저 안내합니다.")
  end
  PM.foKey = nil
  if KQG.Compute then pcall(KQG.Compute) end
end

-- 하트비트 때: 내가 지정한 다음 퀘스트를 다시 알림(새로 들어온 파티원용), 내가 제출했으면 풂
function PM.NextBeat()
  local nq = PM.nextQ
  if not (nq and nq.from == Short(UnitName("player")) and PM.CanLead()) then return end
  if PM.QState(nil, nq.qid) == "done" then PM.SetNext(0) else Send("T|1|" .. nq.qid, "T") end
end

-- Q 받기: 파티 퀘스트 중에 새 파티장이 자기를 기준으로 알리면 기준만 바꿈(파티 퀘스트는 끊지 않음)
function PM.OnQ(sender, msg)
  local d = KQG.DB()
  if not d.partyMode then return end
  local on = string.sub(msg, 3, 3) == "1"
  local owner = Short(string.match(msg, "^Q|%d|(.*)$") or "")
  if on and d.partyQuest and owner ~= "" and owner ~= lockedOwner and sender == owner and PM.Leader() == owner then
    PM.TakeOwner(owner, "파티장이 바뀌어")
    return
  end
  if not on and d.partyQuest then PM.qManualOff = true end   -- (0.91.0) 파티원이 멈췄으면 자동으로 다시 켜지 않음
  SetPartyQuest(on, true, owner)
end

-- 순서 잠금 (파티 퀘스트 중 기준만): 지금 순서를 고정하고, 새로 받은 퀘스트는 뒤에 붙임
function PM.Lock(on)
  if on then
    if not KQG.PartyActive() or OwnerName() ~= Short(UnitName("player")) then
      Print("순서 잠금은 파티 퀘스트 중 기준 파티원만 할 수 있습니다.")
      return false
    end
    local ids = KQG.StepQuestOrder and KQG.StepQuestOrder() or {}
    local rank = {}
    for r, q in ipairs(ids) do rank[q] = r end
    PM.lockOrder = { list = ids, rank = rank, t = GetTime() }
    Print("파티 진행 순서를 잠갔습니다(" .. #ids .. "개). 새로 받은 퀘스트는 뒤에 붙습니다. 풀려면 /kqg party unlock")
  else
    if not PM.lockOrder then Print("잠근 순서가 없습니다.") return false end
    PM.lockOrder = nil
    Print("파티 진행 순서 잠금을 풀었습니다.")
  end
  PM.foKey = nil
  if KQG.Compute then pcall(KQG.Compute) end
  pcall(SendOrder, true)
  return true
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("GROUP_ROSTER_UPDATE")
ev:RegisterEvent("CHAT_MSG_ADDON")
ev:RegisterEvent("ZONE_CHANGED_NEW_AREA")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("QUEST_LOG_UPDATE")
ev:RegisterEvent("QUEST_ACCEPT_CONFIRM")
pcall(ev.RegisterEvent, ev, "CHAT_MSG_SYSTEM")
-- 공유 결과가 화면 가운데 글(UI_INFO_MESSAGE·UI_ERROR_MESSAGE)로 오는 클라이언트도 있어 같이 봅니다(이 클라이언트 미확인)
pcall(ev.RegisterEvent, ev, "UI_INFO_MESSAGE")
pcall(ev.RegisterEvent, ev, "UI_ERROR_MESSAGE")
pcall(ev.RegisterEvent, ev, "QUEST_DETAIL")
pcall(ev.RegisterEvent, ev, "PARTY_LEADER_CHANGED")   -- (0.53.0 6단계) 없으면 3초마다 비교
-- (0.53.0) 예전 pendingAt(목록 갱신·요청마다 전체 방송 + 요청)은 PM.dirtyAt(바뀐 것만)과 PM.replyAt(요청에 답만)으로 나눴습니다
ev:SetScript("OnEvent", function(_, event, a1, a2, a3, a4)
  if event == "PLAYER_LOGIN" then
    if PS() then pcall(PS().OnLogin) end   -- (0.89.0) 저장한 세션이 있으면 1초 뒤 복구 시도
    local fn = (C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) or RegisterAddonMessagePrefix
    if fn then
      local ok, res = pcall(fn, PREFIX)
      dbg.reg = ok and ("결과=" .. tostring(res)) or ("오류: " .. tostring(res))
    else
      dbg.reg = "함수 없음"
    end
  elseif event == "CHAT_MSG_ADDON" then
    dbg.recv = dbg.recv + 1
    dbg.lastRecv = tostring(a1) .. " / " .. tostring(a3) .. " / " .. tostring(a4) .. " / " .. tostring(a2):sub(1, 40)
    if a1 ~= PREFIX then dbg.other = dbg.other + 1 return end
    dbg.recvMine = dbg.recvMine + 1
    local sender = Short(a4)
    if sender == Short(UnitName("player")) then return end
    if type(a2) ~= "string" then return end
    local kind = string.sub(a2, 1, 1)
    local s = PM.stat
    s.recv[kind] = (s.recv[kind] or 0) + 1
    s.recvBytes = s.recvBytes + #a2
    if kind == "S" then
      local ver, lv, map, log, zd, zt, ids, pmf, pqf = string.match(a2, "^S|([^|]*)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([%d,]*)|(%d)|(%d)$")
      if not ver then
        ver, lv, map, log, zd, zt, ids = string.match(a2, "^S|([^|]*)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([%d,]*)$")
      end
      if not ver then
        ver, lv, map, log, zd, zt = string.match(a2, "^S|([^|]*)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)")
      end
      if ver then
        local set
        if ids then
          set = {}
          for id in string.gmatch(ids, "%d+") do set[tonumber(id)] = true end
        end
        -- (0.53.0) 항목을 새로 만들지 않고 값만 바꿉니다. 예전에는 S마다 새로 만들어서 C·A로 받은 완료·받을 수 있음이 사라졌습니다
        local st = roster[sender]
        if not st then st = {} roster[sender] = st end
        if st.rawS == a2 then s.dup = s.dup + 1 end
        st.rawS, st.tS = a2, GetTime()
        st.ver, st.level, st.map, st.log = ver, tonumber(lv), tonumber(map), tonumber(log)
        st.zdone, st.ztotal, st.t = tonumber(zd), tonumber(zt), GetTime()
        local wasOn = st.pm
        st.pm, st.syncing, st.pq = (pmf == "1" or pmf == "2"), (pmf == "2"), (pqf == "1")
        -- (0.88.0) 파티 모드 켬·꺼짐 변화 기록 (PM.Away)
        if st.pm then
          local back = st.wasPm and (wasOn == false or st.pmOffAt) and not st.ended
          st.wasPm, st.pmOffAt, st.ended = true, nil, nil
          if back then PM.Returned(sender, st) end
        elseif wasOn and not st.pmOffAt then
          st.pmOffAt = GetTime()
        end
        PM.foKey = nil
        -- 목록이 길어 S에서 뺀 경우(목록 수는 있는데 번호가 비어 있음)는 L로 받은 목록을 지우지 않음
        if not (ids == "" and (st.log or 0) > 0 and st.ids) then PM.SetIds(sender, st, set) end
        PM.CheckSync(sender, st)
        Refresh()
      end
    elseif kind == "H" then
      -- 새 버전의 해시: 받아 둔 내용으로 같은 해시가 안 나오면 그 사람에게만 다시 보내 달라고 함
      local h = string.match(a2, "^H|2|(%d+)$")
      if h then
        local st = roster[sender]
        if not st then PM.Ask(sender)
        else
          st.v2, st.t = true, GetTime()
          if PM.Hash(st.rawS, st.rawC, st.rawA, st.rawW, st.rawN) ~= h then
            s.mismatch = s.mismatch + 1
            PM.Ask(sender)
          end
        end
      end
    elseif kind == "O" then
      if PC() then pcall(PC().OnO, sender, a2) end   -- (0.90.0) 그 파티원의 목표 수량
    elseif kind == "E" then
      PM.OnE(sender, a2)   -- (0.88.0) 세션 알림. 지금은 END(직접 끔)만
    elseif kind == "Y" then
      local who = string.match(a2, "^Y|2|(.*)$")
      if who and Short(who) == Short(UnitName("player")) then PM.ReplyLater(true) end
    elseif kind == "P" then
      RecvOrder(sender, a2)
    elseif kind == "G" then
      RecvSteps(sender, a2)
    elseif kind == "Q" then
      PM.OnQ(sender, a2)
    elseif kind == "T" then
      PM.OnT(sender, a2)   -- (0.53.0 6단계) 파티장의 다음 퀘스트 지정
    elseif kind == "U" then
      PM.OnU(sender, a2)   -- (0.53.0 7단계) 그 파티원의 지금 단계
    elseif kind == "R" then
      PM.ReplyLater(false)   -- (0.53.0) 답만 합니다. 예전에는 답하면서 R을 또 보내서 서로 계속 주고받았습니다
    elseif kind == "C" or kind == "L" or kind == "A" or kind == "W" or kind == "N" then
      RecvList(sender, a2)   -- (0.33.0) 완료한 퀘스트, 긴 퀘스트 목록, 받을 수 있는 퀘스트, (0.53.0) 받고 싶은 퀘스트
    end
  elseif event == "GROUP_ROSTER_UPDATE" then
    local fresh = false
    for name in pairs(roster) do
      local still = false
      for _, m in ipairs(Members()) do if Short(m.name) == name then still = true end end
      if not still then roster[name] = nil PM.cant[name] = nil end
    end
    if InParty() then
      for _, m in ipairs(Members()) do
        if not m.me and not roster[Short(m.name)] then fresh = true end
      end
      PM.dirtyAt = PM.dirtyAt or (GetTime() + 1.5)
      if fresh then PM.needReq, PM.last = true, {} lastReq = 0 end   -- 모르는 사람이 들어왔을 때만 요청 (내 상태도 처음부터 다시)
      if PS() and not KQG.DB().partyMode then pcall(PS().OnLogin) end   -- (0.89.0) 잠깐 깨졌던 파티에 다시 들어옴: 세션 복구 시도
    else
      if PS() and KQG.DB().partyMode then pcall(PS().Pause) end   -- (0.89.0) 파티가 깨져도 세션은 30분 보관
      KQG.DB().partyMode = false
      KQG.DB().partyQuest = false
      PM.q, PM.push, PM.last = {}, nil, {}
      PM.nextQ, PM.lockOrder, PM.leader = nil, nil, nil
    end
    Refresh()
  elseif event == "ZONE_CHANGED_NEW_AREA" or event == "PLAYER_ENTERING_WORLD" then
    if InParty() then
      PM.dirtyAt = PM.dirtyAt or (GetTime() + 2)
      if event == "PLAYER_ENTERING_WORLD" then PM.needReq = true end   -- /reload 뒤에는 명단이 비어 있음
    end
  elseif event == "QUEST_ACCEPT_CONFIRM" then
    local d = KQG.DB()
    local from = roster[Short(a1)]
    if d.partyMode and d.partyAccept ~= false and from and GetTime() - from.t < STALE then
      local ok = pcall(ConfirmAcceptQuest)
      lastShare = "받음: " .. tostring(a2) .. (ok and " (자동 수락)" or " (수락 실패)")
      Print("파티원이 시작한 호위 퀘스트를 자동 수락했습니다: " .. tostring(a2))
    end
  elseif event == "PARTY_LEADER_CHANGED" then
    local ok, err = pcall(PM.LeaderTick)
    if not ok and KQG.ReportBug then KQG.ReportBug("파티장", err, "") end
  elseif event == "QUEST_LOG_UPDATE" then
    if InParty() and not PM.dirtyAt then PM.dirtyAt = GetTime() + 1 end
  elseif event == "CHAT_MSG_SYSTEM" then
    local ok, err = pcall(PM.OnSystem, a1)
    if not ok and KQG.ReportBug then KQG.ReportBug("파티공유결과", err, "") end
  elseif event == "UI_INFO_MESSAGE" or event == "UI_ERROR_MESSAGE" then
    if PM.push then
      local text = (type(a2) == "string" and a2) or a1
      local ok, err = pcall(PM.OnSystem, text)
      if not ok and KQG.ReportBug then KQG.ReportBug("파티공유결과", err, "") end
    end
  elseif event == "QUEST_DETAIL" then
    local ok, err = pcall(PM.OnDetail)
    if not ok and KQG.ReportBug then KQG.ReportBug("파티수락", err, "") end
  end
end)

-- (0.88.0) E|3|세션|세대|동작: 지금은 END(그 사람이 파티 모드를 직접 끔)만 읽습니다. 예전 버전은 모르는 종류라 무시
function PM.OnE(sender, msg)
  local act = string.match(msg, "^E|3|[^|]*|[^|]*|(%u+)")
  local st = roster[sender]
  if act == "END" and st then
    st.ended, st.pmOffAt, st.wasPm = true, nil, nil
    PM.joinSkip[sender] = nil   -- (0.91.0) 다시 시작하면 다시 물음
  end
end

-- (0.88.0) 꺼져 보이던 파티원이 다시 파티 모드를 켬: 파티 퀘스트 중이면 바로 알려 다시 같이 진행(하트비트 60초를 기다리지 않음)
function PM.Returned(name, st)
  local d = KQG.DB()
  if d.partyQuest and lockedOwner and not st.pq then
    Send("Q|1|" .. lockedOwner, "Q")
  end
  PM.foKey = nil
end

-- (0.53.0) 바뀐 것을 묶어서 한 번 보냅니다. 명단에 없는 파티원이 있으면 요청도 (모르는 사람이 들어왔거나 /reload 뒤)
function PM.Dirty()
  Broadcast()
  pcall(SendOrder, false)
  pcall(SendSteps, false)
  local missing = false
  for _, m in ipairs(Members()) do
    if not m.me then
      local st = roster[Short(m.name)]
      if not st or GetTime() - st.t >= STALE then missing = true end
    end
  end
  if PM.needReq or (missing and GetTime() - lastReq > 30) then Request() end
  PM.needReq = nil
end

function PM.Reply()
  local now = GetTime()
  PM.lastReply = now
  local full = PM.replyFull or (now - PM.lastFull >= PM.FULL_GAP)
  PM.replyFull = nil
  if full then PM.lastFull = now Broadcast("full") else Broadcast() end
  pcall(SendOrder, false, 15)
  pcall(SendSteps, false, 15)
end

local acc2 = 0
local shareAcc = 0
local orderAcc = 0
ev:SetScript("OnUpdate", function(_, el)
  el = el or arg1 or 0
  PM.Pump(el)
  acc2 = acc2 + el
  if acc2 < 0.5 then return end
  acc2 = 0
  local now = GetTime()
  if InParty() and now - PM.beat > PM.BEAT then
    Broadcast("beat")
    -- 파티 퀘스트 기준이면 켜짐 상태도 다시 알림 (Q 하나가 빠져 파티원끼리 어긋나는 것 방지, 예전 버전은 같으면 무시)
    if KQG.DB().partyQuest and lockedOwner and lockedOwner == Short(UnitName("player")) then
      Send("Q|1|" .. lockedOwner, "Q")
    end
    pcall(PM.NextBeat)
  end
  shareAcc = (shareAcc or 0) + 0.5
  if shareAcc >= 1 then   -- (0.53.0) 6초 → 1초마다 확인. 결과를 기다리는 동안(최대 8초)은 다음 공유를 안 함
    shareAcc = 0
    local okS, errS = pcall(ShareTick)
    if not okS and KQG.ReportBug then KQG.ReportBug("파티공유", errS, "") end
  end
  if frame and frame:IsShown() then pcall(Dock) end
  orderAcc = (orderAcc or 0) + 0.5
  if orderAcc >= 3 then
    orderAcc = 0
    local okA, key = pcall(function() return tostring(KQG.PartyActive()) .. "/" .. tostring(OwnerName()) end)
    if okA and key ~= lastActiveKey then
      lastActiveKey = key
      if KQG.Compute then pcall(KQG.Compute) end
      pcall(SendOrder, true)
    end
    pcall(PM.CurBeat)
    pcall(PM.LeaderTick)
    if PS() then pcall(PS().Tick) end   -- (0.89.0) 세션 저장(3초마다, 바뀐 것만)
    if KQG.DB().partyQuest and not PM.Recovering() then
      local stay = (lockedOwner == nil)
      for _, m in ipairs(Members()) do if Short(m.name) == lockedOwner then stay = true end end
      -- (0.53.0 6단계) 기준이 파티를 떠나면 새 파티장(새 버전)이 이어받음. 없으면 예전처럼 파티 퀘스트를 끔
      if not stay then stay = PM.TakeOwner(PM.Leader(), "기준 파티원이 파티를 떠나") end
      if not AllPM() or not stay then SetPartyQuest(false, true) end
      -- (0.53.0) 기준(새 버전)이 파티 퀘스트를 껐다고 30초 넘게 알리는데 나만 켜져 있으면 끔 (Q가 빠진 경우)
      local ost = KQG.DB().partyQuest and lockedOwner and roster[lockedOwner]
      if ost and ost.v2 and now - ost.t < STALE and not ost.pq and ost.pm then   -- (0.88.0) 파티 모드까지 꺼졌으면(리로드 등) 돌아오기를 기다림
        PM.qOff = PM.qOff or now
        if now - PM.qOff > 30 then PM.qOff, PM.qManualOff = nil, true SetPartyQuest(false, true) end
      else
        PM.qOff = nil
      end
    end
    local okY, errY = pcall(SyncTick)
    if not okY and KQG.ReportBug then KQG.ReportBug("파티동기", errY, "") end
    local okQ, errQ = pcall(PM.AutoQuest)   -- (0.91.0 D-3)
    if not okQ and KQG.ReportBug then KQG.ReportBug("파티자동", errQ, "") end
    pcall(PM.JoinCheck)   -- (0.91.0 D-4)
    if KQG.PartyPageDirty then pcall(KQG.PartyPageDirty) end   -- (0.91.0) 메인 창 모험 › 파티 페이지(보일 때만 다시 그림)
    local okR, errR = pcall(PrereqTick)
    if not okR and KQG.ReportBug then KQG.ReportBug("파티선행", errR, "") end
    pcall(SendSteps, false)
    local okO, errO = pcall(SendOrder, false)
    if not okO and KQG.ReportBug then KQG.ReportBug("파티순서", errO, "") end
    -- 20초 안에 다 모이지 않은 조각은 버림
    for _, t in ipairs({ pendList, pend, pendSteps }) do
      for k, pe in pairs(t) do if pe.at and now - pe.at > 20 then t[k] = nil end end
    end
  end
  if PM.resumeAt and now >= PM.resumeAt then
    PM.resumeAt = nil
    local ok, err = pcall(PS().Resume)
    if not ok and KQG.ReportBug then KQG.ReportBug("파티복구", err, "") end
  end
  if PM.dirtyAt and now >= PM.dirtyAt then
    PM.dirtyAt = nil
    local ok, err = pcall(PM.Dirty)
    if not ok and KQG.ReportBug then KQG.ReportBug("파티방송", err, "") end
  end
  if PM.replyAt and now >= PM.replyAt then
    PM.replyAt = nil
    local ok, err = pcall(PM.Reply)
    if not ok and KQG.ReportBug then KQG.ReportBug("파티답", err, "") end
  end
end)


KQG.PartyDebugLines = function()
  local L = {}
  local inP = InParty()
  L[#L + 1] = "파티 " .. tostring(inP) .. " / 인원 " .. tostring(GetNumGroupMembers and GetNumGroupMembers()) .. " / 채널 " .. Channel()
  L[#L + 1] = "접두어 등록 " .. dbg.reg .. " / 보낸 수 " .. dbg.sent .. " (실패 " .. dbg.sendFail .. ") / 마지막 전송 " .. dbg.lastResult
  L[#L + 1] = "받은 애드온 메시지 " .. dbg.recv .. " (이 애드온 것 " .. dbg.recvMine .. ", 다른 것 " .. dbg.other .. ")"
  L[#L + 1] = "마지막 수신: " .. dbg.lastRecv
  local n = 0
  for name, st in pairs(roster) do
    n = n + 1
    L[#L + 1] = "명단 " .. name .. " 버전 " .. tostring(st.ver) .. (st.v2 and " (새 통신)" or "") .. (PM.Quiet(st) and " (응답 없음)" or "") .. " 지도 " .. tostring(st.map) .. " (" .. string.format("%.0f", GetTime() - (st.t or 0)) .. "초 전)"
  end
  if n == 0 then L[#L + 1] = "명단: 비어 있음" end
  for _, m in ipairs(Members()) do L[#L + 1] = "파티원: " .. tostring(m.name) .. " [" .. tostring(m.unit) .. "]" end
  L[#L + 1] = "파티장 " .. tostring(PM.Leader() or "모름") .. " / 기준 " .. tostring(OwnerName() or "-") .. " / 다음 퀘스트 " .. tostring(PM.NextQ() or "-") .. " / 순서 잠금 " .. (PM.lockOrder and "켬" or "끔")
  L[#L + 1] = PM.StatLines()[1]
  return L
end
-- /kqg party, (0.53.0) /kqg party stat (측정), /kqg party stat reset
KQG.PartyCommand = function(arg)
  arg = arg or ""
  local qn = tonumber(string.match(arg, "^q%s+(%d+)$") or "")
  if qn then
    for _, t in ipairs(PM.QLines(qn)) do Print(t) end
    return
  end
  local nx = string.match(arg, "^next%s*(.*)$")
  if nx then
    if nx == "off" or nx == "끄기" then PM.SetNext(0)
    elseif tonumber(nx) then PM.SetNext(tonumber(nx))
    else Print("사용법: /kqg party next 퀘스트번호 (풀기: /kqg party next off)") end
    return
  elseif arg == "lock" or arg == "unlock" then
    PM.Lock(arg == "lock")
    return
  end
  local ss = string.match(arg, "^세션%s*(.*)$") or string.match(arg, "^session%s*(.*)$")
  if ss and PS() then PS().Command(ss) return end   -- (0.89.0) /kqg party 세션 [끄기|켜기]
  if arg == "stat" then
    for _, t in ipairs(PM.StatLines()) do Print(t) end
    return
  elseif arg == "stat reset" then
    PM.ResetStat()
    Print("파티 통신 측정을 처음부터 다시 셉니다.")
    return
  end
  for _, t in ipairs(KQG.PartyDebugLines()) do Print(t) end
  Broadcast("full")
  lastReq = 0
  Request()
end
