-- (0.93.0) 추천 퀘스트 엔진 KQG.RecEngine: 지금 캐릭터 상태로 추천 등급·이유를 계산합니다 (research/recommended_quest/, 승인 D-1~D-7)
--   * 자료는 RecommendData.lua(사람이 고른 표), 기본 판정(받을 수 있는지·진행 상태)은 Recommend.lua(KQG.RecAPI)를 그대로 씁니다.
--   * 더하는 것: 가방 칸 비교(장착 가방 C_Container), 보상 칸 수(게임 툴팁 → 자료값), 장비 판정(KQG.GearJudge = 전리품 도우미 기준),
--     레벨·연계 밖 선행·평판·전문기술 조건, 위치(같은 지도·같은 대륙), 길잡이 계획에 이미 있는지(KQG.Flow.Planned).
--   * 등급(grade): "top" 최우선 · "rec" 추천 · "cond" 조건부 · "later" 향후 · "skip" 제외 · "wait" 검증 대기 · "done" 완료·보유
--     규칙 기반입니다(가중합 점수 없음). 이유 문장은 확인한 값으로만 만들고, 모르면 만들지 않습니다.
--   * 안내 순서(Compute)·자동 수락(Flow)은 바꾸지 않습니다. 길 안내는 사용자가 누를 때만(RecAPI.GuideTo).
--   * 알림: 지역 이동·레벨업 때 "최우선" 항목만, 항목마다 캐릭터당 한 번, 10분에 한 줄. db.recommend.notify == false면 끔.
--   저장: KQGDB.recommend.byChar[이름-서버] = { told = { [key] = true }, ignore = { [key] = true } }, notify
local K = KQG
if type(K) ~= "table" then return end
local R = K.RecAPI
if type(R) ~= "table" then return end

local RE = {}
K.RecEngine = RE

RE.BIG = 4            -- 가방이 이만큼 이상 커지면 가치 "높음"
RE.SMALL_MIN = 2      -- 12칸 미만 가방(small)은 이만큼 이상 커질 때만 보임
RE.LATER_MAX = 10     -- 수락 레벨까지 이만큼 이하로 모자라면 "향후", 넘으면 "제외"
RE.NOTIFY_GAP = 600   -- 알림 사이 최소 간격(초)
RE.ORDER = { top = 1, rec = 2, cond = 3, later = 4, skip = 5, wait = 6, done = 7 }
RE.NAME = { top = "최우선", rec = "추천", cond = "조건부", later = "향후", skip = "제외", wait = "검증 대기", done = "완료" }
-- 가방이 아닌 항목의 기본 가치 (자료의 val이 먼저)
RE.CAT_VAL = { bed = "high", conv = "high", content = "mid", enchant = "mid", gear = "mid" }
RE.HARD_TEXT = { group = "파티가 필요한 단계가 있습니다.", dungeon = "던전 안에서 진행하는 단계가 있습니다.",
  raid = "공격대 콘텐츠입니다. 공격대가 열렸는지는 게임 공지를 확인하세요.", event = "기간 한정 행사 동안에만 받을 수 있습니다." }
RE.BT_TEXT = { quiver = "화살통", ammo = "탄약 주머니", soul = "영혼의 가방" }

local function Print(m) if K.Print then K.Print(m) end end

local function Secret(v)
  if type(issecretvalue) ~= "function" then return false end
  local ok, s = pcall(issecretvalue, v)
  return ok and s and true or false
end
local function Num(v)
  if Secret(v) or type(v) ~= "number" then return nil end
  return v
end
local unpack = rawget(_G, "unpack") or rawget(table, "unpack")
local function Call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local r = { pcall(fn, ...) }
  if not r[1] then return nil end
  return select(2, unpack(r))
end

---------------------------------------------------------------------------
-- 캐릭터 상태
---------------------------------------------------------------------------
local function Level() return Num(Call(UnitLevel, "player")) or 1 end

-- 장착 가방 아이템의 종류: "bag"(일반) "quiver" "ammo" "soul" "other"(재료·전문 가방). 모르면 "bag"
local function BagKind(bagId)
  local inv = C_Container and C_Container.ContainerIDToInventoryID and Num(Call(C_Container.ContainerIDToInventoryID, bagId))
  local item = inv and Num(Call(GetInventoryItemID, "player", inv))
  if not item then return "bag" end
  local f = (C_Item and C_Item.GetItemInfoInstant) or rawget(_G, "GetItemInfoInstant")
  local r = { Call(f, item) }
  local cls, sub = Num(r[6]), Num(r[7])
  if cls == 11 then return sub == 3 and "ammo" or "quiver" end
  if cls == 1 then
    if sub == 0 or sub == nil then return "bag" end
    if sub == 1 then return "soul" end
    return "other"
  end
  return "bag"
end

-- 장착 가방 1~4번: { n = 자리 수, list = { { bag, slots, kind } }, min = 일반 가방 중 가장 작은 칸(빈 자리면 0), empty = 빈 자리 수,
--   best = { [kind] = 그 종류 가장 큰 칸 } }. 칸 수를 못 읽으면 nil
function RE.Bags()
  local f = (C_Container and C_Container.GetContainerNumSlots) or rawget(_G, "GetContainerNumSlots")
  if type(f) ~= "function" then return nil end
  local out = { list = {}, min = nil, empty = 0, best = {} }
  local last = Num(rawget(_G, "NUM_BAG_SLOTS")) or 4
  for b = 1, last do
    local n = Num(Call(f, b))
    if n == nil then return nil end
    local kind = n > 0 and BagKind(b) or "bag"
    out.list[#out.list + 1] = { bag = b, slots = n, kind = kind }
    if n == 0 then out.empty = out.empty + 1 end
    if kind == "bag" then
      if not out.min or n < out.min then out.min = n end
    end
    if n > 0 and (out.best[kind] or 0) < n then out.best[kind] = n end
  end
  out.min = out.min or 0
  return out
end

-- 보상 가방 칸 수: 게임 툴팁(CONTAINER_SLOTS "%d칸 %s") → 자료값. 두 번째 값 = 출처("game" "data"), 세 번째 = 자료값과 다르면 true
local slotCache = {}
local function SlotPattern()
  local fmt = rawget(_G, "CONTAINER_SLOTS")
  if type(fmt) ~= "string" or not fmt:find("%d", 1, true) then return nil end
  local p = fmt:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
  p = p:gsub("%%%%d", "(%%d+)"):gsub("%%%%s", ".+")
  return "^" .. p
end
function RE.Slots(r)
  local item = r and r.item
  local data = r and (r.slots or (R.Items()[item] and R.Items()[item][2]))
  if type(item) ~= "number" then return data, "data" end
  local c = slotCache[item]
  if c == nil and C_TooltipInfo and type(C_TooltipInfo.GetItemByID) == "function" then
    local pat = SlotPattern()
    local tip = pat and Call(C_TooltipInfo.GetItemByID, item)
    if type(tip) == "table" and type(tip.lines) == "table" and not Secret(tip.lines) then
      c = false
      for _, ln in ipairs(tip.lines) do
        local t = type(ln) == "table" and ln.leftText
        if type(t) == "string" and not Secret(t) then
          local n = tonumber(t:match(pat) or "")
          if n then c = n break end
        end
      end
      slotCache[item] = c
    end
  end
  if c then return c, "game", data ~= nil and data ~= c end
  return data, "data"
end
function RE.ClearCache() slotCache = {} end

-- 전문기술 숙련: [skillLine] = 숙련. 못 읽으면 nil
function RE.Profs()
  if type(GetProfessions) ~= "function" or type(GetProfessionInfo) ~= "function" then return nil end
  local list = { Call(GetProfessions) }
  local out = {}
  for i = 1, 6 do
    local idx = Num(list[i])
    if idx then
      local r = { Call(GetProfessionInfo, idx) }
      local rank, line = Num(r[3]), Num(r[7])
      if rank and line then out[line] = rank end
    end
  end
  return out
end

-- 평판 값: 숫자, 또는 nil(물을 수 없음)
function RE.Rep(id)
  local f = C_Reputation and C_Reputation.GetFactionDataByID
  if type(f) ~= "function" then return nil end
  local d = Call(f, id)
  if type(d) ~= "table" then return nil end
  return Num(d.currentStanding)
end

local function MyMap() return C_Map and Num(Call(C_Map.GetBestMapForUnit, "player")) end
local contCache = {}
local function ContinentOf(m)
  if type(m) ~= "number" then return nil end
  if contCache[m] ~= nil then return contCache[m] or nil end
  local cur = m
  for _ = 1, 6 do
    local info = C_Map and Call(C_Map.GetMapInfo, cur)
    if type(info) ~= "table" then break end
    if Num(info.mapType) == 2 then contCache[m] = cur return cur end
    local pm = Num(info.parentMapID)
    if not pm or pm == 0 or pm == cur then break end
    cur = pm
  end
  return nil
end

RE.ContinentOf = ContinentOf

local function Planned()
  local FL = K.Flow
  if type(FL) ~= "table" or type(FL.Planned) ~= "function" then return {} end
  local acc, turn = Call(FL.Planned)
  local out = {}
  for id in pairs(type(acc) == "table" and acc or {}) do out[id] = true end
  for id in pairs(type(turn) == "table" and turn or {}) do out[id] = true end
  return out
end

-- 한 번의 계산에 쓰는 캐릭터 상태
function RE.Snapshot()
  local m = MyMap()
  return { level = Level(), bags = RE.Bags(), profs = RE.Profs(), map = m, cont = ContinentOf(m), plan = Planned(),
    gear = type(K.GearJudge) == "function" }
end

---------------------------------------------------------------------------
-- 저장 (캐릭터별 알림·관심 없음)
---------------------------------------------------------------------------
local function Me()
  local n = Call(UnitName, "player")
  if type(n) ~= "string" or Secret(n) then return "?" end
  local realm = Call(GetRealmName)
  if type(realm) ~= "string" or Secret(realm) then realm = "" end
  return n .. "-" .. realm
end
function RE.CharDB()
  local d = R.DB and R.DB()
  if type(d) ~= "table" then return nil end
  if type(d.byChar) ~= "table" then d.byChar = {} end
  local me = Me()
  local c = d.byChar[me]
  if type(c) ~= "table" then c = {} d.byChar[me] = c end
  if type(c.told) ~= "table" then c.told = {} end
  if type(c.ignore) ~= "table" then c.ignore = {} end
  return c
end
function RE.Ignored(key)
  local c = RE.CharDB()
  return c and c.ignore[key] and true or false
end
function RE.SetIgnore(key, on)
  local c = RE.CharDB()
  if not c or type(key) ~= "string" then return false end
  c.ignore[key] = on and true or nil
  return true
end

---------------------------------------------------------------------------
-- 판정
---------------------------------------------------------------------------
local function QuestInfo(id)
  local qi = R.Quests()[id]
  local minL = qi and qi[3]
  local Q, F = K.Q, K.F
  if Q and F and Q[id] and Q[id][F.MIN] then minL = Q[id][F.MIN] end
  return minL
end

local function Title(id)
  if R.QTitle then return (R.QTitle(id)) end
  return "퀘스트 #" .. tostring(id)
end

-- 가방 보상 가치: 가장 큰 이득을 주는 내 보상 { r, slots, gain, src, base, kind, mismatch }
local function BagValue(e, snap)
  local best
  for _, r in ipairs(R.MyRewards(e)) do
    local slots, src, mismatch = RE.Slots(r)
    if slots and slots > 0 then
      local kind = r.bt or "bag"
      local base
      if snap.bags then
        if kind == "bag" then base = snap.bags.min else base = snap.bags.best[kind] or 0 end
      end
      local gain = base and (slots - base) or nil
      local cand = { r = r, slots = slots, gain = gain, src = src, base = base, kind = kind, mismatch = mismatch }
      if not best or (gain or -99) > (best.gain or -99) or (gain == best.gain and slots > best.slots) then best = cand end
    end
  end
  return best
end

-- 장비 보상 가치: { r, j = GearJudge 결과 } / "loading" / nil
local function GearValue(e, snap)
  if not snap.gear then return nil end
  local best, loading
  for _, r in ipairs(R.MyRewards(e)) do
    if not r.slots and not (R.Items()[r.item] and R.Items()[r.item][2]) then
      local j, why = Call(K.GearJudge, r.item)
      if type(j) == "table" then
        if not best or (j.diff or 0) > (best.j.diff or 0) then best = { r = r, j = j } end
      elseif why == "loading" then loading = true end
    end
  end
  if best then return best end
  if loading then return "loading" end
  return nil
end

local VAL_RANK = { high = 1, mid = 2, pending = 3, none = 4 }

local STATUS_TEXT = {
  done = "완료", owned = "보유", complete = "제출 가능", accepted = "진행 중", level = "레벨 부족", prereq = "선행 퀘스트 필요",
  rep = "평판 필요", skill = "전문기술 필요", unknown = "확인 불가", ok = "수행 가능",
}
RE.STATUS_TEXT = STATUS_TEXT

-- (0.95.0) 책 수집 진행 한 줄 (KQG.BookAPI, BookAlert.lua). 없으면 nil
function RE.BookReason()
  local A = K.BookAPI
  local p = type(A) == "table" and Call(A.Progress)
  if type(p) ~= "table" or not p.next then return nil end
  local done = string.format(" (반납 %d / %d권)", p.turned, p.total)
  if p.need > 0 then return string.format("다음 보상까지 %d권", p.need) .. done end
  if p.ready then return string.format("%d권을 채워 보상을 받을 수 있습니다(추정)", p.next.books) .. done end
  return string.format("%d권을 채웠습니다. 보상은 %d레벨부터 받습니다", p.next.books, p.next.req) .. done
end

-- 항목 하나 평가. 돌려줌:
--   { e, grade, status, reasons = { 글 }, value("high" "mid" "none" "pending"), near(1 계획 2 같은 지도 3 같은 대륙 4 먼 곳 5 모름),
--     need(수락 레벨까지 모자란 레벨), cur(지금 단계 퀘스트), bag = BagValue, gear = GearValue, cond = { 글 }, startMap }
function RE.Evaluate(e, snap)
  snap = snap or RE.Snapshot()
  local st, dn, total, curIdx = R.EntryState(e)
  local _, curId = R.StepState(e.steps[curIdx or 1])
  local ev = { e = e, reasons = {}, cond = {}, near = 5, need = 0, cur = curId, doneN = dn, total = total, state = st }
  local function why(t) ev.reasons[#ev.reasons + 1] = t end

  -- 1) 진행 상태
  if st == "done" or st == "owned" then
    ev.grade, ev.status = "done", st
    why(st == "owned" and "보상을 이미 가지고 있습니다." or "이미 끝낸 퀘스트입니다.")
    return ev
  end
  local qs = curId and R.QState(curId)
  if qs == "complete" then ev.status = "complete"
  elseif qs == "accepted" then ev.status = "accepted"
  elseif st == "unknown" then ev.status = "unknown"
  else ev.status = "ok" end

  -- 2) 레벨·선행·평판·전문기술
  local minL = curId and QuestInfo(curId)
  if ev.status == "ok" and type(minL) == "number" and minL > snap.level then
    ev.need = minL - snap.level
    ev.status = "level"
  end
  local preMissing = {}
  for _, p in ipairs(e.pre or {}) do
    local c = R.Completed(p)
    if c == false then preMissing[#preMissing + 1] = p end
  end
  if #preMissing > 0 and (ev.status == "ok" or ev.status == "level") then ev.status = "prereq" end
  ev.pre = preMissing
  local repOK
  if type(e.rep) == "table" then
    local v = RE.Rep(e.rep[1])
    if v == nil then ev.cond[#ev.cond + 1] = "평판 조건을 확인할 수 없습니다(필요 평판이 있음)."
    elseif v < (e.rep[2] or 0) then
      repOK = false
      if ev.status == "ok" then ev.status = "rep" end
    else repOK = true end
  end
  if type(e.skill) == "table" then
    local have = snap.profs and snap.profs[e.skill[1]]
    if snap.profs == nil then ev.cond[#ev.cond + 1] = "전문기술 숙련을 확인할 수 없습니다."
    elseif not have or have < (e.skill[2] or 0) then
      if ev.status == "ok" then ev.status = "skill" end
    end
  end

  -- (0.95.0) 책 수집(도서관의 친구): 다음 보상까지 남은 권수를 첫 이유로
  if e.books then
    local t = RE.BookReason()
    if t then why(t) end
  end

  -- 3) 가치
  local value = "none"
  local bag = BagValue(e, snap)
  ev.bag = bag
  if bag then
    local label = RE.BT_TEXT[bag.kind] or "가방"
    if bag.gain == nil then
      value = e.small and "none" or "mid"
      why(string.format("%d칸 %s을 받습니다(지금 가방 칸을 읽지 못해 비교하지 않음).", bag.slots, label))
    elseif bag.base == 0 and bag.kind == "bag" then
      value = "high"
      why(string.format("가방 자리가 비어 있어 %d칸 %s을 바로 낄 수 있습니다.", bag.slots, label))
    elseif bag.base == 0 then
      value = "high"
      why(string.format("%d칸 %s을 받습니다(지금 같은 종류 가방이 없음).", bag.slots, label))
    elseif bag.gain >= RE.BIG then
      value = "high"
      why(string.format("지금 가장 작은 %s(%d칸)보다 %d칸 큰 %d칸 %s을 받습니다.", label, bag.base, bag.gain, bag.slots, label))
    elseif bag.gain >= (e.small and RE.SMALL_MIN or 1) then
      value = "mid"
      why(string.format("지금 가장 작은 %s(%d칸)보다 %d칸 큰 %d칸 %s을 받습니다.", label, bag.base, bag.gain, bag.slots, label))
    else
      why(string.format("지금 %s(가장 작은 것 %d칸)이 이 보상(%d칸)보다 작지 않습니다.", label, bag.base, bag.slots))
    end
    if bag.src == "data" and e.v ~= "V" then ev.slotNote = "칸 수는 자료 기준이며 게임에서 확인 전입니다." end
    if bag.mismatch then ev.slotNote = string.format("게임이 알려 준 칸 수(%d칸)가 자료와 다릅니다. 게임 값을 씁니다.", bag.slots) end
  end
  local gear = GearValue(e, snap)
  ev.gear = gear
  if type(gear) == "table" then
    local j = gear.j
    local g = j.grade
    if j.good then
      local hi = (g == "1순위" or g == "매우 높음" or g == "높음")
      if hi then value = "high" elseif value ~= "high" then value = "mid" end
      why(string.format("%s 칸 장비가 지금 장비보다 좋습니다(%s%s).", tostring(j.slot or "장비"),
        j.la and "전리품 도우미 " or "추천 장비 기준 ", tostring(g or "개선")))
    elseif not bag then
      why("보상 장비가 지금 장비보다 좋지 않습니다(" .. tostring(j.slot or "장비") .. ").")
    end
  elseif gear == "loading" and not bag then
    value = (value == "none") and "pending" or value
    why("보상 장비를 판정하는 중입니다.")
  end
  -- 가방·장비가 아닌 오래 쓰는 보상(침낭·탈것·열쇠·영구 강화 등)은 사람이 정한 가치(val, 없으면 분류 기본값)를 바닥으로
  local fixed = e.val or RE.CAT_VAL[e.cat]
  if fixed and (VAL_RANK[fixed] or 4) < (VAL_RANK[value] or 4) then
    value = fixed
    if e.why then why(e.why) end
  end
  if e.classes then why("내 직업이 쓰는 보상입니다.") end
  ev.value = value

  -- 4) 위치·계획
  local s = curId and R.Spot and R.Spot(curId, "start")
  local sm = type(s) == "table" and R.AreaMap and R.AreaMap(s[3]) or nil
  ev.startMap = sm
  if curId and snap.plan[curId] then
    ev.near = 1
    why("길잡이 경로에 이미 들어 있습니다.")
  elseif sm and snap.map and sm == snap.map then
    ev.near = 2
    why("지금 있는 지역에서 시작합니다.")
  elseif sm and snap.cont and ContinentOf(sm) == snap.cont then
    ev.near = 3
  elseif sm then
    ev.near = 4
  end

  -- 5) 조건
  if e.hard and RE.HARD_TEXT[e.hard] then ev.cond[#ev.cond + 1] = RE.HARD_TEXT[e.hard] end
  for _, r in ipairs(R.MyRewards(e)) do
    if r.conflict then ev.cond[#ev.cond + 1] = "보상 자료가 출처마다 달라 게임에서 확인이 필요합니다." break end
  end
  if repOK == false then ev.cond[#ev.cond + 1] = "필요한 평판에 아직 이르지 못했습니다." end
  if ev.status == "skill" then ev.cond[#ev.cond + 1] = "필요한 전문기술 숙련에 아직 이르지 못했습니다." end

  -- 6) 등급
  if e.v == "U" then
    ev.grade = "wait"
  elseif RE.Ignored(e.key) then
    ev.grade, ev.ignored = "skip", true
  elseif value == "none" then
    ev.grade = "skip"
  elseif ev.status == "level" and ev.need > RE.LATER_MAX then
    ev.grade = "skip"
    why(string.format("%d레벨부터 받을 수 있습니다.", minL))
  elseif ev.status == "level" or ev.status == "prereq" then
    ev.grade = "later"
    if ev.status == "level" then why(string.format("%d레벨 뒤(%d레벨)부터 받을 수 있습니다.", ev.need, minL)) end
    for _, p in ipairs(preMissing) do why("먼저 끝낼 퀘스트: " .. Title(p)) end
  elseif #ev.cond > 0 or ev.status == "rep" or ev.status == "skill" or value == "pending" then
    ev.grade = "cond"
  elseif value == "high" then
    ev.grade = "top"
  else
    ev.grade = "rec"
  end
  if ev.status == "unknown" and ev.grade ~= "wait" and ev.grade ~= "skip" then
    ev.cond[#ev.cond + 1] = "완료 여부를 게임에서 확인하지 못했습니다."
    if ev.grade == "top" or ev.grade == "rec" then ev.grade = "cond" end
  end
  return ev
end

-- 정렬: 등급 → 가치(높음 먼저) → 진행 중 먼저 → 위치 → 레벨 여유 → 자료 순서
local function Less(a, b)
  if a.grade ~= b.grade then return RE.ORDER[a.grade] < RE.ORDER[b.grade] end
  local va, vb = VAL_RANK[a.value or "none"] or 4, VAL_RANK[b.value or "none"] or 4
  if va ~= vb then return va < vb end
  local pa = (a.status == "accepted" or a.status == "complete") and 0 or 1
  local pb = (b.status == "accepted" or b.status == "complete") and 0 or 1
  if pa ~= pb then return pa < pb end
  if a.near ~= b.near then return a.near < b.near end
  if (a.need or 0) ~= (b.need or 0) then return (a.need or 0) < (b.need or 0) end
  return (a.idx or 0) < (b.idx or 0)
end

-- 받을 수 있는 모든 항목 평가 (정렬됨). cat = 분류 key 또는 "all"/nil
function RE.All(cat, snap)
  snap = snap or RE.Snapshot()
  local out = {}
  local list = R.BuildList(cat or "all", true)
  local order = {}
  for i, e in ipairs(R.Data and R.Data() or {}) do order[e] = i end
  for _, e in ipairs(list) do
    local ok, ev = pcall(RE.Evaluate, e, snap)
    if ok and type(ev) == "table" then
      ev.idx = order[e] or 0
      out[#out + 1] = ev
    end
  end
  table.sort(out, Less)
  return out
end

-- 등급별 개수
function RE.Counts(all)
  local c = { top = 0, rec = 0, cond = 0, later = 0, skip = 0, wait = 0, done = 0 }
  for _, ev in ipairs(all or {}) do c[ev.grade] = (c[ev.grade] or 0) + 1 end
  c.now = c.top + c.rec + c.cond + c.later
  return c
end

-- 한 줄 요약 이유 (목록 둘째 줄)
function RE.FirstReason(ev)
  if ev.grade == "wait" then return "게임 확인 전이라 안내하지 않습니다." end
  if ev.ignored then return "관심 없음으로 숨긴 항목입니다." end
  return ev.reasons[1] or ev.cond[1] or ""
end

---------------------------------------------------------------------------
-- 알림 (지역 이동·레벨업)
---------------------------------------------------------------------------
RE.lastNotify = nil
function RE.NotifyEnabled()
  local d = R.DB and R.DB()
  return not (type(d) == "table" and d.notify == false)
end

-- reason: "zone" | "level". 돌려줌: 알린 항목 수
function RE.Notify(reason)
  if not RE.NotifyEnabled() then return 0 end
  if Call(InCombatLockdown) then return 0 end
  local inInst = Call(IsInInstance)
  if inInst then return 0 end
  local now = Num(Call(GetTime)) or 0
  if RE.lastNotify and now - RE.lastNotify < RE.NOTIFY_GAP then return 0 end
  local c = RE.CharDB()
  if not c then return 0 end
  local pick = {}
  for _, ev in ipairs(RE.All()) do
    if ev.grade == "top" and ev.status == "ok" and not c.told[ev.e.key] and ev.near ~= 1
      and (reason == "level" or ev.near == 2) then
      pick[#pick + 1] = ev
    end
  end
  if #pick == 0 then return 0 end
  for _, ev in ipairs(pick) do c.told[ev.e.key] = true end
  RE.lastNotify = now
  local first = pick[1]
  local name = (R.EntryTitle and R.EntryTitle(first.e)) or first.e.key
  local msg = "|cff3fa58e추천 퀘스트|r " .. name .. " - " .. RE.FirstReason(first)
  if #pick > 1 then msg = msg .. string.format(" 외 %d개", #pick - 1) end
  Print(msg .. " (/kqg 추천)")
  return #pick
end

local ev = CreateFrame("Frame")
local dueAt, dueWhy
for _, name in ipairs({ "ZONE_CHANGED_NEW_AREA", "PLAYER_LEVEL_UP" }) do pcall(ev.RegisterEvent, ev, name) end
ev:SetScript("OnEvent", function(_, event)
  dueAt = (Num(Call(GetTime)) or 0) + 3
  dueWhy = event == "PLAYER_LEVEL_UP" and "level" or (dueWhy == "level" and "level" or "zone")
end)
ev:SetScript("OnUpdate", function()
  if dueAt and (Num(Call(GetTime)) or 0) >= dueAt then
    local w = dueWhy
    dueAt, dueWhy = nil, nil
    pcall(RE.Notify, w)
  end
end)
RE.frame = ev

-- /kqg 추천 진단 · 알림 켜기/끄기 (KQG.RecommendCommand가 부름). 처리했으면 true
function RE.Command(rest)
  rest = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if rest == "알림" or rest == "notify" then
    local d = R.DB and R.DB()
    if type(d) ~= "table" then return true end
    d.notify = (d.notify == false) and true or false
    Print("추천 퀘스트 알림: " .. (d.notify and "켬" or "끔"))
    return true
  end
  if rest == "진단" or rest == "debug" then
    local snap = RE.Snapshot()
    local b = snap.bags
    Print(string.format("추천 진단: 레벨 %d · 가장 작은 가방 %s칸 · 빈 가방 자리 %s · 지도 %s · 장비 판정 %s",
      snap.level, b and tostring(b.min) or "?", b and tostring(b.empty) or "?", tostring(snap.map or "?"), snap.gear and "있음" or "없음"))
    local all = RE.All(nil, snap)
    local c = RE.Counts(all)
    Print(string.format("등급: 최우선 %d · 추천 %d · 조건부 %d · 향후 %d · 제외 %d · 검증 대기 %d · 완료 %d",
      c.top, c.rec, c.cond, c.later, c.skip, c.wait, c.done))
    for _, x in ipairs(all) do
      if x.bag and x.bag.mismatch then
        Print(string.format("  칸 수 다름: %s 자료 %s칸 → 게임 %d칸", x.e.key, tostring(x.bag.r.slots), x.bag.slots))
      end
    end
    return true
  end
  return false
end
