-- KQuestGuide 파티 세션 저장·복구 (0.89.0, 파티 모드 재설계 P1)
-- 파티 모드를 /reload·재접속·잠깐 파티가 깨진 뒤에도 이어 가도록, 세션 정보를 KQGDB.partySession[캐릭터]에 저장합니다.
--   저장: 파티 모드 켬 중 3초마다(바뀐 것만), 세션 ID·만든 시각·마지막 시각(서버 시각)·지역·파티원 이름·
--         공유를 마쳤는지·파티 퀘스트·기준·다음 퀘스트·순서 잠금. 퀘스트 목록·진행도는 저장하지 않음(게임에서 다시 읽음).
--   복구: 접속 1초 뒤, 30분(TTL) 안이고 지금 파티에 저장한 파티원이 1명 이상 있으면 파티 모드를 다시 켜고
--         공유 단계를 다시 돌리지 않습니다. 복구 뒤 60초는 파티원 정보가 없다는 이유로 상태를 풀지 않습니다(PM.Recovering).
--   지움: [파티 모드 끄기], 30분 지남, 저장 형식이 맞지 않음. 끄기 스위치 db.partySessionOff = true (/kqg party 세션 끄기)
local KQG = KQG
if not KQG or not KQG.PartyPM then return end

local PM = KQG.PartyPM
local PS = { V = 1, TTL = 1800, RECOVER = 60, RETRY = 30 }
KQG.PartySession = PS

local function Now()
  local f = rawget(_G, "GetServerTime")
  local ok, v = pcall(f or time)
  if ok and type(v) == "number" then return v end
  return time()
end

local function Short(name)
  name = tostring(name or "")
  name = string.gsub(name, "%-.*$", "")
  name = string.gsub(name, "%s.*$", "")
  return name
end

-- 계정 공통 저장소(KQGDB)라 캐릭터별 칸. 1.60.1은 서버 이름이 빈 값이라 GUID를 씀
function PS.Key()
  local ok, g = pcall(UnitGUID, "player")
  if ok and type(g) == "string" and g ~= "" and not (issecretvalue and issecretvalue(g)) then return g end
  return Short(UnitName("player"))
end

function PS.Store(create)
  local db = KQG.DB()
  if db.partySessionOff then return nil end
  if create then db.partySession = db.partySession or {} end
  local all = db.partySession
  return all and all[PS.Key()] or nil, all
end

local function MemberNames()
  local out = {}
  local n = (GetNumGroupMembers and GetNumGroupMembers()) or 0
  local raid = IsInRaid and IsInRaid()
  for i = 1, n do
    local u = raid and ("raid" .. i) or ("party" .. i)
    if UnitExists(u) and not UnitIsUnit(u, "player") then
      local nm = Short(UnitName(u))
      if nm ~= "" then out[nm] = true end
    end
  end
  return out
end

local function Map()
  local m
  pcall(function() m = C_Map.GetBestMapForUnit("player") end)
  return m
end

local function NewSid()
  local g = PS.Key()
  return string.sub(string.gsub(g, "[^%w]", ""), -6) .. string.format("%x", Now() % 16777216)
end

-- 사용자가 [파티 모드 시작]을 눌렀을 때만: 새 세션
function PS.Start()
  local _, all = PS.Store(true)
  if not all then return end
  if KQG.PartyCoop then KQG.PartyCoop.Clear() end
  all[PS.Key()] = { v = PS.V, sid = NewSid(), created = Now(), seen = Now(), state = "ACTIVE", zone = Map() }
  PS.sig = nil
  PS.Tick()
end

-- 3초마다: 지금 상태를 저장 (파티 모드 켬 + 파티 중일 때만)
function PS.Tick()
  local d = KQG.DB()
  if not (d.partyMode and IsInGroup and IsInGroup()) then return end
  local s, all = PS.Store(true)
  if not all then return end
  if not s then PS.Start() return end   -- 예전 버전에서 켠 채로 올라온 경우
  local c = PM.Core()
  s.state = "ACTIVE"
  s.seen = Now()
  s.shared = c.shared or c.sync == "ready"
  s.together = d.partyQuest and true or false
  s.owner = c.owner
  local names = MemberNames()
  if next(names) then s.members = names end
  s.nextQ = PM.nextQ and PM.nextQ.qid or nil
  s.nextFrom = PM.nextQ and PM.nextQ.from or nil
  s.lock = PM.lockOrder and PM.lockOrder.list or nil
  if KQG.PartyCoop then KQG.PartyCoop.Save(s) end   -- (0.90.0) 공유 기록
end

-- 파티가 깨짐: 바로 지우지 않고 보관 (같은 사람과 30분 안에 다시 파티면 이어 감)
function PS.Pause()
  PS.Tick()
  local s = PS.Store()
  if s then s.state = "PAUSED" s.seen = Now() end
end

-- 직접 끔
function PS.Clear()
  local _, all = PS.Store()
  if all then all[PS.Key()] = nil end
  if KQG.PartyCoop then KQG.PartyCoop.Clear() end
  PM.recoverUntil, PM.resumeAt, PS.tries, PS.last = nil, nil, nil, nil
end
-- (0.91.0) 화면용: 보관 중인(이어 가지 못한) 세션이 있으면 { ago = 초, why = "other"|"solo" }
function PS.Held()
  local s = PS.Store()
  if not s or KQG.DB().partyMode then return nil end
  local ok, why = PS.Check(s)
  if ok or not (why == "other" or why == "solo") then return nil end
  return { ago = math.max(0, Now() - s.seen), why = why }
end

function PS.OnLogin()
  local s = PS.Store()
  if not s then return end
  PS.tries = 0
  PM.resumeAt = GetTime() + 1
end

-- 저장한 세션을 쓸 수 있는지. 쓸 수 없으면 nil, 이유
function PS.Check(s)
  if type(s) ~= "table" or s.v ~= PS.V or type(s.sid) ~= "string" or type(s.seen) ~= "number" then return nil, "bad" end
  if s.state == "ENDED" then return nil, "ended" end
  if Now() - s.seen > PS.TTL then return nil, "old" end
  if not (IsInGroup and IsInGroup()) then return nil, "solo" end
  local cur = MemberNames()
  for nm in pairs(s.members or {}) do
    if cur[nm] then return true end
  end
  return nil, "other"
end

function PS.Resume()
  local d = KQG.DB()
  local s, all = PS.Store()
  if not s or d.partyMode then return end
  local ok, why = PS.Check(s)
  if not ok then
    if why == "solo" and (PS.tries or 0) < PS.RETRY then
      PS.tries = (PS.tries or 0) + 1   -- 파티 정보가 아직 안 왔을 수 있음: 1초마다 30번까지
      PM.resumeAt = GetTime() + 1
      return
    end
    if why == "bad" or why == "old" or why == "ended" then
      all[PS.Key()] = nil
      if why == "old" and KQG.Print then KQG.Print("이전 파티 세션은 30분이 지나 끝났습니다. 필요하면 파티 모드를 다시 시작하세요.") end
    end
    return   -- solo·other: 보관만 (다음에 같은 사람과 파티가 되면 GROUP_ROSTER_UPDATE에서 다시 시도)
  end
  d.partyMode = true
  d.partyQuest = s.together and true or false
  PM.SetCore({ sync = s.shared and "ready" or nil, shared = s.shared and true or false, owner = s.together and s.owner or nil })
  if s.nextQ then PM.nextQ = { qid = s.nextQ, from = s.nextFrom, t = GetTime() } end
  if s.lock then
    local rank = {}
    for r, q in ipairs(s.lock) do rank[q] = r end
    PM.lockOrder = { list = s.lock, rank = rank, t = GetTime() }
  end
  if KQG.PartyCoop then KQG.PartyCoop.Load(s) end   -- (0.90.0) 받을 수 없다고 확인된 사람에게 다시 공유하지 않음
  if s.zone and KQG.SetAnchor then KQG.SetAnchor(s.zone, "party") end
  if s.together and KQG.GuideSet then KQG.GuideSet(false) end
  PM.recoverUntil = GetTime() + PS.RECOVER
  PM.stat.pmAt = GetTime()
  PM.needReq, PM.last = true, {}
  PM.dirtyAt = GetTime() + 0.5
  PS.last = { at = GetTime(), ago = math.max(0, Now() - s.seen), together = s.together and true or false }   -- (0.91.0) 화면의 복구 띠
  s.state, s.seen = "ACTIVE", Now()
  PS.resumed = (PS.resumed or 0) + 1
  if KQG.Print then
    KQG.Print("이전 파티 세션을 이어갑니다" .. (s.together and " (파티 퀘스트 진행 중)" or "") .. ". 퀘스트 공유는 다시 하지 않습니다.")
  end
  if KQG.Compute then pcall(KQG.Compute) end
end

-- /kqg party 세션 [끄기|켜기]
function PS.Command(arg)
  local d = KQG.DB()
  if arg == "끄기" or arg == "off" then
    d.partySessionOff = true
    if d.partySession then d.partySession[PS.Key()] = nil end
    KQG.Print("파티 세션 저장을 껐습니다. /reload·재접속 뒤에는 예전처럼 파티 모드가 꺼집니다.")
  elseif arg == "켜기" or arg == "on" then
    d.partySessionOff = nil
    KQG.Print("파티 세션 저장을 켰습니다.")
  else
    local s = PS.Store()
    if not s then KQG.Print("저장한 파티 세션 없음" .. (d.partySessionOff and " (저장 꺼짐)" or "")) return end
    local ok, why = PS.Check(s)
    KQG.Print("파티 세션 " .. tostring(s.sid) .. " / " .. tostring(s.state) .. " / " .. math.floor((Now() - (s.seen or 0)) / 60) .. "분 전 / "
      .. (ok and "이어갈 수 있음" or ("이어갈 수 없음: " .. tostring(why))) .. (PM.Recovering() and " / 복구 중" or ""))
  end
end
