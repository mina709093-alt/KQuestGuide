-- (0.95.0) 책 수집 길 안내 (모험 › 추천 [책 수집] 화면이 씀, 연구: research/book_collection/)
--   * 책 위치·반납 NPC로 가는 길은 기존 특별 안내(KQG.SetForced)를 그대로 씁니다. 새 지도 핀이나 경로 계산은 없습니다.
--   * 안내는 사용자가 누를 때만 시작합니다. 책을 주우면 그 책 안내만 끝내고(채팅 한 줄), 다음 책으로 저절로 넘어가지 않습니다.
--   * 수집 상태는 KQG.BookAPI(BookAlert.lua)만 읽습니다. 저장하는 자료는 없습니다.
--   KQG.BookGuide: GoBook(책) · NextBook([뺄 책 key]) · GoNext([뺄 책 key]) · TurnIn() · Rank(책) · Npc(칸) · Current()
local K = KQG
if type(K) ~= "table" then return end

local BG = {}
K.BookGuide = BG

BG.FIT = 3   -- 내 레벨보다 이만큼 높은 레벨대까지는 "내 레벨에 맞는 책"으로 봄

local function Print(t) if K.Print then K.Print(t) end end
local function Api() return type(K.BookAPI) == "table" and K.BookAPI or nil end

local function Secret(v)
  if type(issecretvalue) ~= "function" then return false end
  local ok, r = pcall(issecretvalue, v)
  return ok and r and true or false
end
local function Num(v)
  if Secret(v) or type(v) ~= "number" then return nil end
  return v
end

local function MyMap()
  if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
  local ok, m = pcall(C_Map.GetBestMapForUnit, "player")
  return ok and Num(m) or nil
end
local function MyLevel()
  if type(UnitLevel) ~= "function" then return 1 end
  local ok, l = pcall(UnitLevel, "player")
  return ok and Num(l) or 1
end
local function Continent(m)
  local f = K.RecEngine and K.RecEngine.ContinentOf
  if not (f and m) then return nil end
  local ok, c = pcall(f, m)
  return ok and c or nil
end

-- 지금 자리: 여러 책을 잴 때 한 번만 읽어 같이 씀
function BG.Here()
  local m = MyMap()
  return { map = m, cont = Continent(m), level = MyLevel() }
end

-- 지점 하나: near 1 같은 지도 · 2 같은 대륙 · 3 다른 곳, dist = 야드(같은 지도일 때만)
local function SpotRank(s, here)
  if not (s.map and s.x) then return 4 end
  if here.map and s.map == here.map then
    local d
    if K.Measure then
      local ok, v = pcall(K.Measure, s.map, s.x, s.y)
      d = ok and Num(v) or nil
    end
    return 1, d
  end
  if here.cont and Continent(s.map) == here.cont then return 2 end
  return 3
end

-- 책 하나의 자리: { spot = 안내할 지점, near, dist, tier, fit = 내 레벨에 맞는지 }. 지점이 여러 개면 가까운 것
function BG.Rank(b, here)
  here = here or BG.Here()
  local r = { near = 5, tier = b.tier or 99 }
  for _, s in ipairs(b.spots or {}) do
    local n, d = SpotRank(s, here)
    if n < r.near or (n == r.near and d and (not r.dist or d < r.dist)) then r.spot, r.near, r.dist = s, n, d end
  end
  r.fit = r.tier <= here.level + BG.FIT
  return r
end

-- 두 자리 견주기: 같은 지도 가까운 순 → 같은 대륙 → 낮은 레벨대 → 자료 순서
function BG.Closer(ra, rb, ia, ib)
  if ra.near ~= rb.near then return ra.near < rb.near end
  local da, db = ra.dist or math.huge, rb.dist or math.huge
  if da ~= db then return da < db end
  if ra.tier ~= rb.tier then return ra.tier < rb.tier end
  return (ia or 0) < (ib or 0)
end

-- 책 위치로 안내
function BG.GoBook(b)
  local A = Api()
  if not (A and type(b) == "table" and K.SetForced) then return false end
  local name = A.Title(b)
  local s = BG.Rank(b).spot
  if not (s and s.map and s.x) then
    Print("「" .. name .. "」은 좌표 자료가 없어 안내할 수 없습니다.")
    return false
  end
  K.SetForced({ kind = "doing", key = "book:" .. b.key, map = s.map, loc = { "o", 0, nil, s.x, s.y, name }, quests = {},
    label = "[책 수집] " .. name, bookHad = A.State(b) == "owned" or nil })
  Print("책 위치 안내: 「" .. name .. "」 " .. A.Where(s))
  return true
end

-- 지금 안내 중인 책의 key (책 안내가 아니면 nil)
function BG.Current()
  local g = K.GetForced and K.GetForced()
  local k = type(g) == "table" and type(g.key) == "string" and g.key:match("^book:(.+)$")
  if not k or k == "turnin" then return nil end
  return k
end

-- 다음에 주울 책: 미수집이고 좌표가 있는 책 중 가장 가까운 것. skip = 빼고 고를 책 key(다른 책이 없으면 그 책)
function BG.NextBook(skip)
  local A = Api()
  if not A then return nil end
  local here = BG.Here()
  local best, br, only
  for _, b in ipairs(A.Books()) do
    if A.State(b) == "none" then
      local r = BG.Rank(b, here)
      if r.spot and r.near <= 3 then
        if b.key == skip then only = b
        elseif not best or BG.Closer(r, br, b.idx, best.idx) then best, br = b, r end
      end
    end
  end
  return best or only
end

function BG.GoNext(skip)
  local b = BG.NextBook(skip)
  if not b then
    if Api() then Print("남은 미수집 책이 없습니다.") end
    return nil
  end
  BG.GoBook(b)
  return b
end

-- 반납 NPC 칸: which = "lib"(사서) / "lv60"(60레벨 책)
function BG.Npc(which)
  local side = K.Faction and K.Faction() or "A"
  local t = type(K.BookTurnIn) == "table" and K.BookTurnIn[side]
  return t and t[which] or nil
end

-- 보상 단계 퀘스트(도서관의 친구)를 받는 곳 { "n", 번호, 지역, x, y, 이름 }. 단계가 아니거나 내 진영 자료가 없으면 nil
--   Questie 자료는 두 진영 사서를 함께 적어 두어, 추천 퀘스트 길 안내가 상대 진영 도시를 고를 수 있어서 따로 둡니다
function BG.TierSpot(id)
  for _, t in ipairs(type(K.BookTiers) == "table" and K.BookTiers or {}) do
    if t.quest == id then
      local n = (t.side == nil or t.side == (K.Faction and K.Faction())) and BG.Npc(t.at) or nil
      return n and { "n", n.npc, n.area, n.x, n.y, n.name } or nil
    end
  end
  return nil
end

-- 가지고 있는 책: 가방(NPC 칸별 퀘스트 번호 목록), 은행에만 있는 권수
local function Carried(A)
  local bag, bank = { lib = {}, lv60 = {} }, 0
  for _, b in ipairs(A.Books()) do
    if b.quest then
      local st, where = A.State(b)
      if st == "owned" then
        if where == "가방" then
          local t = b.lv60 and bag.lv60 or bag.lib
          t[#t + 1] = b.quest
        else
          bank = bank + 1
        end
      end
    end
  end
  return bag, bank
end

-- 반납하러 가기: 가방의 책을 받는 NPC로 안내. 60레벨 책만 있으면 그 담당, 나머지는 사서
--   quests에는 그 NPC에게 낼 책만 넣어, 다 내면 길잡이가 저절로 안내를 끝냅니다(기존 turnin 규칙)
function BG.TurnIn()
  local A = Api()
  if not (A and K.SetForced) then return false end
  local bag, bank = Carried(A)
  local p = A.Progress()
  local which = "lib"
  if #bag.lib == 0 and #bag.lv60 > 0 then which = "lv60"
  elseif #bag.lib == 0 and p.ready and p.next.at then which = p.next.at end
  local npc = BG.Npc(which)
  if not npc then
    Print("반납 NPC 자료가 없습니다.")
    return false
  end
  local quests = bag[which]
  K.SetForced({ kind = "turnin", key = "book:turnin", map = npc.map, loc = { "n", npc.npc, nil, npc.x, npc.y, npc.name },
    quests = quests, label = "[책 반납] " .. npc.name })
  Print(string.format("책 반납 안내: %s · %s %.1f, %.1f%s", npc.name, npc.zone, npc.x, npc.y,
    #quests > 0 and string.format(" (낼 책 %d권)", #quests) or ""))
  if #quests == 0 and not p.ready then
    Print("지금 낼 책이 없습니다." .. (bank > 0 and string.format(" 은행에 있는 %d권을 먼저 찾아오세요.", bank) or ""))
  elseif bank > 0 then
    Print(string.format("은행에도 낼 책이 %d권 있습니다.", bank))
  end
  if which == "lib" and #bag.lv60 > 0 then
    local n60 = BG.Npc("lv60")
    Print(string.format("60레벨 책 %d권은 %s에게 냅니다(게임 확인 필요). 사서에게 낸 뒤 다시 누르세요.", #bag.lv60, n60 and n60.name or "다른 NPC"))
  end
  if npc.check then Print(npc.check) end
  return true
end

-- 안내하던 책을 주웠으면 그 안내만 끝냄
function BG.CheckPicked()
  local A = Api()
  local key = BG.Current()
  if not (A and key) then return false end
  local g = K.GetForced()
  if g.bookHad then return false end   -- 처음부터 가지고 있던 책의 자리를 일부러 보는 중
  for _, b in ipairs(A.Books()) do
    if b.key == key then
      if A.State(b) ~= "owned" then return false end
      if K.CancelForced then K.CancelForced() end
      Print("「" .. A.Title(b) .. "」 수집! 안내를 끝냅니다. 다음 책은 /kqg 추천 › [책 수집]에서 고릅니다.")
      return true
    end
  end
  return false
end

local ev = CreateFrame("Frame")
pcall(ev.RegisterEvent, ev, "BAG_UPDATE_DELAYED")
ev:SetScript("OnEvent", function()
  local ok, err = pcall(BG.CheckPicked)
  if not ok and K.ReportBug then K.ReportBug("책 안내", err, "") end
end)
BG.frame = ev
