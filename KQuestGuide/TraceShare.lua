---------------------------------------------------------------------------
-- (0.62.0) 진행 요약 보내기 KQG.TraceShare: 친구들의 퀘스트 수행 기록을 받는 사람(상수)에게 모읍니다.
--   진행 기록(Trace.lua)의 위치 줄은 보내지 않고, 퀘스트 하나가 끝날 때(제출 t·포기 d·실패 f)와 건너뜀(k)마다 요약 한 줄만 만듭니다.
--   요약 줄: s(번호) r(종류 t/d/f/k) q(퀘스트) t(시각) a(받은 시각) lv(받을 때 레벨) pl(안내 몇 번째 수락) ps
--            m·x·y(끝난 곳) why(건너뜀 이유). 캐릭터 이름 말고 다른 개인 정보는 없습니다.
--   읽기만 합니다: 안내 계산·단계·화살표·SPF·자동 수락은 바꾸지 않습니다. Trace.Add 뒤에 요약만 덧붙입니다.
--
-- 보내는 방법 (LootAssist 수집자와 같은 기록형, 접두어 "KQGTrace")
--   1) 보내는 쪽: 접속 30초 뒤·파티원이 늘 때·새 요약이 생길 때(60초에 한 번) 파티/길드로 "A|1|마지막 번호"
--   2) 받는 사람: A를 받으면 같은 채널로 "K|1|보낸 사람|받은 번호"
--   3) 보내는 쪽: K가 나에게 온 것이면 그다음 번호부터 1.5초에 한 줄 "R|1|..." (전투 중 쉼)
--      먼저 받는 사람에게만(WHISPER) 보내고, 실패하면 K가 온 채널로 보냅니다(받는 사람만 저장).
-- 저장 (KQGDB.trace, 없으면 만듦)
--   chars["이름-서버"].sum = { 요약 줄... } (최대 SUM_MAX, 넘으면 오래된 것부터 지움), chars[...].seq = 마지막 번호
--   share = false 면 보내지 않음 (없으면 보냄)
--   collector = true 면 이 계정이 받는 사람, got["보낸 사람"] = { seq = 받은 번호, rows = { ... } } (사람마다 최대 GOT_MAX)
-- 명령: /kqg 동선기록 공유 · 공유 끄기 · 공유 켜기 · 받는사람 (기존 /kqg 동선기록 명령은 그대로)
---------------------------------------------------------------------------
local K = KQG
if type(K) ~= "table" or type(K.Trace) ~= "table" then return end
local TR = K.Trace

local TS = {}
K.TraceShare = TS
TS.PREFIX = "KQGTrace"
TS.SUM_MAX = 2000
TS.GOT_MAX = 5000
TS.SEND_GAP = 1.5
TS.ANNOUNCE_GAP = 60
TS.THROTTLE_WAIT = 3
TS.ERROR_WAIT = 30
TS.KINDS = { t = true, d = true, f = true, k = true }

local function Secret(v)
  if type(issecretvalue) ~= "function" then return false end
  local ok, s = pcall(issecretvalue, v)
  return ok and s and true or false
end
local function Num(v) return type(v) == "number" and not Secret(v) and v or nil end
local function Str(v) return type(v) == "string" and not Secret(v) and v or nil end
local function Now() return (GetTime and GetTime()) or 0 end
local function Say(msg) local p = K.Print or print p(msg) end

local function Root()
  local d = K.DB and K.DB()
  if type(d) ~= "table" then return nil end
  if type(d.trace) ~= "table" then d.trace = {} end
  if type(d.trace.chars) ~= "table" then d.trace.chars = {} end
  return d.trace
end

local function MyName()
  local n = Str(UnitName and UnitName("player"))
  return n
end

local function CharKey()
  local n = MyName() or "?"
  local r = Str(GetRealmName and GetRealmName()) or ""
  return n .. "-" .. r
end

local function Char()
  local t = Root()
  if not t then return nil end
  local key = CharKey()
  local c = t.chars[key]
  if type(c) ~= "table" then c = { ev = {}, dropped = 0 } t.chars[key] = c end
  if type(c.sum) ~= "table" then c.sum = {} end
  if type(c.seq) ~= "number" then c.seq = 0 end
  return c
end

function TS.On()
  local t = Root()
  return t ~= nil and t.share ~= false and t.on ~= false
end

function TS.IsCollector()
  local t = Root()
  return t ~= nil and t.collector == true
end

---------------------------------------------------------------------------
-- 요약 만들기
---------------------------------------------------------------------------

-- 진행 기록에서 이 퀘스트를 받은 마지막 줄 (없으면 nil = 기록 전에 받음)
local function FindAccept(ev, q, upto)
  for i = upto, 1, -1 do
    local e = ev[i]
    if type(e) == "table" and e.k == "a" and e.q == q then return e end
  end
  return nil
end

-- 진행 기록 한 줄(e)이 끝 사건이면 요약 한 줄을 만들어 넣음. 넣었으면 그 줄
function TS.Summarize(e)
  if type(e) ~= "table" or not TS.KINDS[e.k] or not Num(e.q) then return nil end
  if not TS.On() then return nil end
  local c = Char()
  if not c then return nil end
  local row = { r = e.k, q = e.q, t = Num(e.t), m = Num(e.m), x = Num(e.x), y = Num(e.y) }
  if e.k == "k" then
    row.why = Str(e.why)
  else
    local ev = type(c.ev) == "table" and c.ev or {}
    local a = FindAccept(ev, e.q, #ev - 1)
    if a then row.a, row.lv, row.pl, row.ps = Num(a.t), Num(a.lv), Num(a.pl), Num(a.ps) end
  end
  c.seq = c.seq + 1
  row.s = c.seq
  local sum = c.sum
  sum[#sum + 1] = row
  while #sum > TS.SUM_MAX do table.remove(sum, 1) end
  TS.Kick()
  return row
end

-- Trace.Add 뒤에 덧붙임 (Trace.lua 함수들은 TR.Add를 표에서 찾아 부르므로 여기서 감쌉니다)
local baseAdd = TR.Add
TR.Add = function(e, withPos)
  local r = baseAdd(e, withPos)
  if r then pcall(TS.Summarize, r) end
  return r
end

---------------------------------------------------------------------------
-- 보내기 대기열
---------------------------------------------------------------------------
local queue = {}
local pauseUntil = 0
TS.stat = { sent = 0, got = 0, fail = 0 }

local function RawSend(msg, ch, target)
  local fn = (C_ChatInfo and C_ChatInfo.SendAddonMessage) or SendAddonMessage
  if type(fn) ~= "function" then return false, nil end
  local ok, res = pcall(fn, TS.PREFIX, msg, ch, target)
  return ok, res
end

local function Good(ok, res) return ok and (res == nil or res == true or res == 0) end

local function GroupChannel()
  if IsInGroup and LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
  if IsInRaid and IsInRaid() then return "RAID" end
  if IsInGroup and IsInGroup() then return "PARTY" end
  return nil
end

local function Channels()
  local t = {}
  local g = GroupChannel()
  if g then t[#t + 1] = g end
  if IsInGuild and IsInGuild() then t[#t + 1] = "GUILD" end
  return t
end
TS.Channels = Channels

local function Enqueue(msg, ch, target)
  if not ch or #queue > 300 then return end
  queue[#queue + 1] = { msg = msg, ch = ch, target = target }
end

-- 보내는 쪽 상태: 받는 사람 이름, 그 사람이 받은 번호, 답이 온 채널, 귓속말 실패 여부
TS.peer = nil -- { name, got, ch, at, noWhisper }

local function RowMsg(row)
  local function v(x) return x ~= nil and tostring(x) or "" end
  local why = row.why and tostring(row.why):gsub("[|]", "") or ""
  return table.concat({ "R", "1", v(row.s), v(row.r), v(row.q), v(row.a), v(row.t), v(row.lv), v(row.pl), v(row.ps),
    v(row.m), v(row.x), v(row.y), why }, "|")
end

-- 다음에 보낼 요약 줄
local function NextRow()
  local p = TS.peer
  local c = Char()
  if not (p and c) then return nil end
  for _, row in ipairs(c.sum) do
    if type(row) == "table" and Num(row.s) and row.s > (p.got or 0) then return row end
  end
  return nil
end

local acc = 0
local pump = CreateFrame("Frame")
pump:SetScript("OnUpdate", function(_, el)
  acc = acc + el
  if acc < TS.SEND_GAP then return end
  acc = 0
  pcall(TS.Pump)
end)

function TS.Pump()
  if Now() < pauseUntil then return end
  if InCombatLockdown and InCombatLockdown() then return end
  local item = table.remove(queue, 1)
  if item then
    local ok, res = RawSend(item.msg, item.ch, item.target)
    if Good(ok, res) then
      TS.stat.sent = TS.stat.sent + 1
    elseif ok and res == 3 then
      table.insert(queue, 1, item)
      pauseUntil = Now() + TS.THROTTLE_WAIT
    else
      TS.stat.fail = TS.stat.fail + 1
      pauseUntil = Now() + TS.ERROR_WAIT
    end
    return
  end
  -- 대기열이 비었으면 받는 사람에게 다음 요약 한 줄
  local p = TS.peer
  if not (p and TS.On()) then return end
  if Now() - (p.at or 0) > 1800 then TS.peer = nil return end
  local row = NextRow()
  if not row then return end
  local msg = RowMsg(row)
  if not p.noWhisper then
    local ok, res = RawSend(msg, "WHISPER", p.name)
    if Good(ok, res) then
      TS.stat.sent = TS.stat.sent + 1
      p.got = row.s
      return
    elseif ok and res == 3 then
      pauseUntil = Now() + TS.THROTTLE_WAIT
      return
    end
    p.noWhisper = true -- 귓속말이 안 되면 답이 온 채널로
  end
  local ok, res = RawSend(msg, p.ch, nil)
  if Good(ok, res) then
    TS.stat.sent = TS.stat.sent + 1
    p.got = row.s
  elseif ok and res == 3 then
    pauseUntil = Now() + TS.THROTTLE_WAIT
  else
    TS.stat.fail = TS.stat.fail + 1
    pauseUntil = Now() + TS.ERROR_WAIT
  end
end

---------------------------------------------------------------------------
-- 알리기
---------------------------------------------------------------------------
local lastAnnounce = nil

-- "A|1|마지막 번호"를 파티/길드로 (force가 아니면 ANNOUNCE_GAP에 한 번)
function TS.Announce(force)
  if not TS.On() or TS.IsCollector() then return false end
  local c = Char()
  if not c or c.seq <= 0 then return false end
  if not force and lastAnnounce and Now() - lastAnnounce < TS.ANNOUNCE_GAP then return false end
  local chs = Channels()
  if #chs == 0 then return false end
  lastAnnounce = Now()
  for _, ch in ipairs(chs) do Enqueue("A|1|" .. c.seq, ch) end
  return true
end

-- 새 요약이 생겼을 때: 받는 사람을 알면 바로 보내고(펌프가 처리), 모르면 알림
function TS.Kick()
  if TS.peer then return end
  TS.Announce(false)
end

---------------------------------------------------------------------------
-- 받기
---------------------------------------------------------------------------
local gotNote, noteAt = {}, nil

local function Split(msg)
  local f = {}
  for part in (msg .. "|"):gmatch("([^|]*)|") do f[#f + 1] = part end
  return f
end

-- 받는 사람: 한 줄 저장 (번호가 이미 받은 것보다 클 때만)
function TS.Store(who, f)
  local t = Root()
  if not t then return false end
  if type(t.got) ~= "table" then t.got = {} end
  local g = t.got[who]
  if type(g) ~= "table" then g = { seq = 0, rows = {} } t.got[who] = g end
  if type(g.rows) ~= "table" then g.rows = {} end
  local s = tonumber(f[3])
  if not s or s <= (g.seq or 0) then return false end
  local r = f[4]
  if r ~= "t" and r ~= "d" and r ~= "f" and r ~= "k" then return false end
  local q = tonumber(f[5])
  if not q then return false end
  g.rows[#g.rows + 1] = { s = s, r = r, q = q, a = tonumber(f[6]), t = tonumber(f[7]), lv = tonumber(f[8]),
    pl = tonumber(f[9]), ps = tonumber(f[10]), m = tonumber(f[11]), x = tonumber(f[12]), y = tonumber(f[13]),
    why = (f[14] ~= nil and f[14] ~= "") and f[14] or nil }
  while #g.rows > TS.GOT_MAX do table.remove(g.rows, 1) end
  g.seq = s
  g.at = time and time() or nil
  TS.stat.got = TS.stat.got + 1
  gotNote[who] = (gotNote[who] or 0) + 1
  noteAt = Now() + 10
  return true
end

function TS.OnMessage(prefix, msg, ch, sender)
  if prefix ~= TS.PREFIX or type(msg) ~= "string" or Secret(msg) then return end
  local who = Str(sender)
  if not who then return end
  if Ambiguate then who = Str(Ambiguate(who, "none")) end
  if not who then return end
  local me = MyName()
  if who == me then return end
  local f = Split(msg)
  local kind, ver = f[1], f[2]
  if ver ~= "1" then return end
  if kind == "A" then
    -- 받는 사람만 답함: 그 사람에게서 받은 번호
    if not TS.IsCollector() then return end
    local t = Root()
    local g = t and type(t.got) == "table" and t.got[who]
    local got = type(g) == "table" and Num(g.seq) or 0
    local reply = (ch == "WHISPER") and nil or ch
    Enqueue("K|1|" .. who .. "|" .. got, reply or "WHISPER", reply == nil and who or nil)
  elseif kind == "K" then
    if f[3] ~= me or not TS.On() or TS.IsCollector() then return end
    local got = tonumber(f[4]) or 0
    local p = TS.peer
    if not p or p.name ~= who then
      p = { name = who }
      TS.peer = p
    end
    p.got = got
    p.ch = (ch ~= "WHISPER") and ch or (p.ch or "WHISPER")
    p.at = Now()
  elseif kind == "R" then
    if not TS.IsCollector() then return end
    TS.Store(who, f)
  end
end

-- 받는 사람: 10초 묶어 받은 줄 수 알림
local nacc = 0
local noteFrame = CreateFrame("Frame")
noteFrame:SetScript("OnUpdate", function(_, el)
  nacc = nacc + el
  if nacc < 1 then return end
  nacc = 0
  if noteAt and Now() >= noteAt then
    noteAt = nil
    local parts, total = {}, 0
    for who, n in pairs(gotNote) do parts[#parts + 1] = who .. " " .. n .. "줄" total = total + n end
    for k in pairs(gotNote) do gotNote[k] = nil end
    if total > 0 then Say(string.format("친구의 퀘스트 진행 요약 %d줄을 받았습니다. (%s)", total, table.concat(parts, ", "))) end
  end
end)

---------------------------------------------------------------------------
-- 명령: /kqg 동선기록 공유 · 공유 끄기 · 공유 켜기 · 받는사람  (기존 /kqg 동선기록 명령 앞에서 이것만 가로챔)
---------------------------------------------------------------------------
function TS.Status()
  local t = Root() or {}
  local c = Char() or { sum = {}, seq = 0 }
  local lines = {}
  lines[#lines + 1] = "진행 요약 보내기 " .. ((t.share == false) and "꺼짐" or (t.on == false and "꺼짐(진행 기록이 꺼짐)" or "켜짐"))
    .. " / 이 캐릭터 요약 " .. #c.sum .. "줄(마지막 번호 " .. c.seq .. ")"
  if TS.peer then
    lines[#lines + 1] = "  받는 사람 " .. TS.peer.name .. " · 받은 번호 " .. (TS.peer.got or 0)
      .. (TS.peer.noWhisper and " · 귓속말 안 됨(파티/길드로 보냄)" or "")
  end
  if t.collector == true then
    local n, people = 0, 0
    for _, g in pairs(type(t.got) == "table" and t.got or {}) do
      people = people + 1
      n = n + (type(g) == "table" and type(g.rows) == "table" and #g.rows or 0)
    end
    lines[#lines + 1] = "  이 계정은 받는 사람 · 받은 요약 " .. n .. "줄 (" .. people .. "명)"
  end
  lines[#lines + 1] = string.format("  보낸 메시지 %d · 받은 줄 %d · 실패 %d · 대기 %d", TS.stat.sent, TS.stat.got, TS.stat.fail, #queue)
  return lines
end

local baseCommand = K.TraceCommand
K.TraceCommand = function(msg)
  if type(msg) == "string" then
    local sub = msg:match("^동선기록%s*(.*)$") or msg:match("^trace%s*(.*)$")
    local t = sub and Root()
    if t then
      if sub == "공유" or sub == "share" then
        for _, l in ipairs(TS.Status()) do Say(l) end
        Say("  /kqg 동선기록 공유 끄기 · 공유 켜기 · 받는사람")
        return true
      elseif sub == "공유 끄기" or sub == "share off" then
        t.share = false
        TS.peer = nil
        Say("진행 요약 보내기를 껐습니다. 켜기: /kqg 동선기록 공유 켜기")
        return true
      elseif sub == "공유 켜기" or sub == "share on" then
        t.share = nil
        Say("진행 요약 보내기를 켰습니다.")
        return true
      elseif sub == "받는사람" or sub == "collector" then
        t.collector = not (t.collector == true) or nil
        Say(t.collector and "이 계정을 진행 요약 받는 사람으로 정했습니다. 파티·길드원의 요약이 이 계정에 모입니다."
          or "이 계정은 더 이상 진행 요약을 받지 않습니다.")
        return true
      end
    end
  end
  return baseCommand and baseCommand(msg) or false
end

---------------------------------------------------------------------------
-- 이벤트
---------------------------------------------------------------------------
local lastGroupSize = 0
local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "CHAT_MSG_ADDON", "GROUP_ROSTER_UPDATE" }) do pcall(ev.RegisterEvent, ev, e) end
ev:SetScript("OnEvent", function(_, e, ...)
  if e == "CHAT_MSG_ADDON" then
    pcall(TS.OnMessage, ...)
  elseif e == "PLAYER_LOGIN" then
    local reg = (C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) or RegisterAddonMessagePrefix
    if reg then pcall(reg, TS.PREFIX) end
    lastGroupSize = GetNumGroupMembers and GetNumGroupMembers() or 0
    if C_Timer and C_Timer.After then C_Timer.After(30, function() pcall(TS.Announce, true) end) end
  elseif e == "GROUP_ROSTER_UPDATE" then
    local n = GetNumGroupMembers and GetNumGroupMembers() or 0
    if n > lastGroupSize and C_Timer and C_Timer.After then
      C_Timer.After(6, function() pcall(TS.Announce, true) end)
    end
    lastGroupSize = n
  end
end)
