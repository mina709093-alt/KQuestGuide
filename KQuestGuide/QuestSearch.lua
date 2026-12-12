-- (0.72.0) 퀘스트 찾기 창: /kqg 찾기 [단어] · /kqg search [단어]
--   · 자료(Data.lua + DataForever.lua)의 퀘스트를 이름 · 시작/완료 NPC 이름 · 지역 이름 · 번호 · 레벨로 찾습니다.
--   · 고른 퀘스트의 상태(받을 수 있음 / 진행 중 / 완료 / 못 받음)와 못 받는 이유(KQG.WhyNot), 선행 사슬, 다음 퀘스트를 보여 줍니다.
--   · [길 안내]는 기존 특별 안내(KQG.SetForced, 목록에 있으면 KQG.RouteQuest)를 그대로 씁니다. 안내 계산은 바꾸지 않습니다.
--   · KQuestGuide.lua는 고치지 않습니다(바깥 local 한도). 명령은 TraceCommand를 감싸서 받습니다(TraceShare.lua와 같은 방식).
--   · 접속 때는 아무것도 만들지 않습니다. 창을 처음 열 때 검색 목록을 한 번 만듭니다.
--   · 창은 HIGH 층에 둡니다(시각 QA 2026-12-11: 낮은 층의 창 위로 유닛 프레임·행동 단추가 그려짐).
--   · (0.73.0) C안 목록+상세 창으로 넓힘: 탭 [안내 순서][진행 중][이 지역][찾기], KQG.Skin 토큰 사용. ≡ 메뉴 "퀘스트 목록·찾기"로도 엶
local K = KQG
if type(K) ~= "table" then return end

local QS = {}
K.QuestSearch = QS

QS.MAX = 200          -- 결과 최대 개수
QS.DELAY = 0.2        -- 글자를 친 뒤 검색까지 기다리는 시간(초)

-- 종족 비트(UnitRace 번호 - 1) → 진영. 시작 NPC의 진영 값이 빈 퀘스트가 있어 종족 비트를 먼저 봅니다.
QS.RACE_A = { [0] = true, [2] = true, [3] = true, [6] = true, [10] = true, [21] = true }
QS.RACE_H = { [1] = true, [4] = true, [5] = true, [7] = true, [8] = true, [9] = true }

-- 못 받는 이유 문구
QS.REASON = {
  done = "이미 끝낸 퀘스트입니다",
  inlog = "퀘스트 목록에 있습니다(진행 중)",
  skipped = "건너뛰기 목록에 있습니다",
  level = "레벨이 모자랍니다",
  maxlvl = "레벨이 너무 높습니다",
  blocked = "받을 수 없는 퀘스트로 표시돼 있습니다",
  race = "내 종족은 받을 수 없습니다",
  class = "내 직업은 받을 수 없습니다",
  faction = "다른 진영 퀘스트입니다",
  excl = "함께 받을 수 없는 퀘스트를 이미 했습니다",
  prereq = "선행 퀘스트가 남았습니다",
  nostart = "시작 위치 자료가 없습니다",
}
QS.STATE = {
  ok = { "받을 수 있음", { 0.55, 0.85, 0.55 } },
  inlog = { "진행 중", { 0.49, 0.72, 1 } },
  done = { "완료", { 0.55, 0.51, 0.45 } },
  no = { "못 받음", { 0.93, 0.36, 0.30 } },
}
QS.FILTERS = { "all", "ok", "inlog", "no", "done" }
QS.FILTER_NAME = { all = "상태: 전체", ok = "받을 수 있음", inlog = "진행 중", no = "못 받음", done = "완료" }

local function F() return K.F or {} end
local function Q() return K.Q or {} end
local function DB() return K.DB and K.DB() end
local function Say(s) if K.Print then K.Print(s) else print(s) end end
local function Done(id) return K.IsDone and K.IsDone(id) or false end
local function InLog(id) return K.InLog and K.InLog(id) or false end
local function QN(id) return (K.QName and K.QName(id)) or ("퀘스트 " .. tostring(id)) end

local function BitOn(mask, bit)
  if K.Bit then return K.Bit(mask, bit) end
  if not mask or mask == 0 then return true end
  return math.floor(mask / (2 ^ bit)) % 2 == 1
end

local function MyLevel()
  local lv = UnitLevel and UnitLevel("player")
  if type(lv) ~= "number" then return 1 end
  if issecretvalue then
    local ok, s = pcall(issecretvalue, lv)
    if not ok or s then return 1 end
  end
  return lv
end

-- 퀘스트 진영: "A", "H" 또는 nil(양쪽). 종족 비트 → 시작 NPC 진영 값 순서
function QS.Side(r)
  if type(r) ~= "table" then return nil end
  local f = F()
  local mask = r[f.RACES]
  if type(mask) == "number" and mask > 0 then
    local a, h = false, false
    for b = 0, 23 do
      if BitOn(mask, b) then
        if QS.RACE_A[b] then a = true end
        if QS.RACE_H[b] then h = true end
      end
    end
    if a and not h then return "A" end
    if h and not a then return "H" end
    if a and h then return nil end
  end
  local s = r[f.START]
  local fr = type(s) == "table" and s[7]
  if fr == "A" or fr == "H" then return fr end
  return nil
end

-- 빠진 선행 퀘스트 (KQuestGuide.lua PrereqUnmet와 같은 규칙)
function QS.Unmet(r)
  local f, un = F(), {}
  if type(r) ~= "table" then return un end
  for _, p in ipairs(r[f.PREG] or {}) do
    if not Done(p) then un[#un + 1] = p end
  end
  local pres = r[f.PRES]
  if type(pres) == "table" and #pres > 0 then
    local any = false
    for _, p in ipairs(pres) do if Done(p) then any = true break end end
    if not any then for _, p in ipairs(pres) do un[#un + 1] = p end end
  end
  return un
end

-- 못 받는 이유 목록. Basic()의 검사 순서를 따르고, 선행은 마지막에 붙입니다.
--   돌려주는 값: { { code = "...", detail = ... }, ... } (비어 있으면 지금 받을 수 있음)
function K.WhyNot(id, level)
  local r = Q()[id]
  local out = {}
  local function add(code, detail) out[#out + 1] = { code = code, detail = detail } end
  if not r then add("nostart") return out end
  local f = F()
  level = level or MyLevel()
  local d = DB()
  if Done(id) then add("done") return out end
  if InLog(id) then add("inlog") return out end
  if (d and d.skipped and d.skipped[id]) or (K.autoSkip and K.autoSkip[id]) then add("skipped") end
  if (r[f.MIN] or 0) > level then add("level", r[f.MIN]) end
  if r[f.MAXLVL] and level > r[f.MAXLVL] then add("maxlvl", r[f.MAXLVL]) end
  if (r[f.FLAGS] and math.floor(r[f.FLAGS]) % 2 == 1) or (r.bl and K.Hidden and K.Hidden(id)) then add("blocked", r.bl) end
  local rb = K.RaceBit and K.RaceBit() or 0
  local cb = K.ClassBit and K.ClassBit() or 0
  local side = QS.Side(r)
  local my = K.Faction and K.Faction() or "A"
  if side and side ~= my then
    add("faction", side)
  elseif not BitOn(r[f.RACES], rb) then
    add("race")
  end
  if not BitOn(r[f.CLASSES], cb) then add("class") end
  for _, p in ipairs(r[f.EXCL] or {}) do
    if Done(p) or InLog(p) then add("excl", p) break end
  end
  local nx = r[f.NEXT]
  if nx and (Done(nx) or InLog(nx)) then add("excl", nx) end
  local s = r[f.START]
  if type(s) ~= "table" or not s[3] then add("nostart") end
  local un = QS.Unmet(r)
  if #un > 0 then add("prereq", un) end
  return out
end

-- 이유 한 줄 문구
function QS.ReasonText(e)
  local t = QS.REASON[e.code] or e.code
  if e.code == "level" then return e.detail .. "레벨부터 받을 수 있습니다" end
  if e.code == "maxlvl" then return e.detail .. "레벨까지만 받을 수 있습니다" end
  if e.code == "faction" then return (e.detail == "H" and "호드" or "얼라이언스") .. " 퀘스트입니다" end
  if e.code == "excl" then return "「" .. QN(e.detail) .. "」을(를) 이미 해서 받을 수 없습니다" end
  if e.code == "prereq" and type(e.detail) == "table" then
    local n = {}
    for i, p in ipairs(e.detail) do if i <= 3 then n[#n + 1] = "「" .. QN(p) .. "」" end end
    return "먼저 할 퀘스트: " .. table.concat(n, ", ") .. (#e.detail > 3 and (" 외 " .. (#e.detail - 3) .. "개") or "")
  end
  return t
end

-- 상태: "ok" | "inlog" | "done" | "no", 이유 목록
function QS.State(id)
  if Done(id) then return "done", {} end
  if InLog(id) then return "inlog", {} end
  local why = K.WhyNot(id)
  if #why == 0 then return "ok", why end
  return "no", why
end

-- 검색 목록 ---------------------------------------------------------------

local index      -- { { id, name, npc, npc2, zone, lvl, side }, ... }
local zoneCache = {}

local function ZoneName(area)
  if not area then return "" end
  local z = zoneCache[area]
  if z then return z end
  local m = K.UiMapOf and K.UiMapOf(area)
  z = (m and K.MapName and K.MapName(m)) or ""
  zoneCache[area] = z
  return z
end

function QS.Build()
  local f = F()
  index = {}
  for id, r in pairs(Q()) do
    if type(id) == "number" and type(r) == "table" and type(r[f.NAME]) == "string" then
      local s, e = r[f.START], r[f.END]
      index[#index + 1] = {
        id = id,
        name = r[f.NAME],
        lname = string.lower(r[f.NAME]),
        npc = type(s) == "table" and type(s[6]) == "string" and s[6] or "",
        npc2 = type(e) == "table" and type(e[6]) == "string" and e[6] or "",
        zone = ZoneName(r[f.ZONE]),
        lvl = r[f.LVL] or 0,
        side = QS.Side(r),
      }
    end
  end
  table.sort(index, function(a, b) if a.lvl ~= b.lvl then return a.lvl < b.lvl end return a.id < b.id end)
  return #index
end

function QS.Drop() index = nil zoneCache = {} end

-- 검색어 풀이: 단어는 모두 들어 있어야 함(이름·NPC·지역). "20-30"은 레벨 범위, 100 이상 숫자는 퀘스트 번호, 그 밖의 숫자는 레벨
local function Parse(q)
  local words, lo, hi, id = {}, nil, nil, nil
  for w in string.gmatch(q or "", "%S+") do
    local a, b = w:match("^(%d+)%-(%d+)$")
    if a then
      lo, hi = tonumber(a), tonumber(b)
    elseif w:match("^%d+$") then
      local n = tonumber(w)
      if n >= 100 then id = n else lo, hi = n, n end
    else
      words[#words + 1] = string.lower(w)
    end
  end
  return words, lo, hi, id
end

-- opts = { state = "all"|"ok"|"inlog"|"no"|"done", anySide = true면 다른 진영도 }
--   돌려주는 값: 결과 목록(최대 QS.MAX개), 잘렸는지
function QS.Search(q, opts)
  opts = opts or {}
  if not index then QS.Build() end
  local words, lo, hi, id = Parse(q)
  local my = K.Faction and K.Faction() or "A"
  local want = opts.state or "all"
  local out, cut = {}, false
  if #words == 0 and not lo and not id and want == "all" then return out, false end
  for _, e in ipairs(index) do
    local hit = true
    if id and e.id ~= id then hit = false end
    if hit and lo and (e.lvl < lo or e.lvl > hi) then hit = false end
    if hit and not opts.anySide and e.side and e.side ~= my then hit = false end
    if hit then
      for _, w in ipairs(words) do
        if not (string.find(e.lname, w, 1, true) or string.find(e.npc, w, 1, true)
          or string.find(e.npc2, w, 1, true) or string.find(e.zone, w, 1, true)) then
          hit = false
          break
        end
      end
    end
    if hit then
      local st = QS.State(e.id)
      if want == "all" or want == st then
        if #out >= QS.MAX then cut = true break end
        out[#out + 1] = { id = e.id, name = e.name, lvl = e.lvl, zone = e.zone, npc = e.npc, state = st }
      end
    end
  end
  return out, cut
end

-- 상세 줄 (창 오른쪽과 채팅 출력에 같이 씀)
function QS.Detail(id)
  local r = Q()[id]
  if not r then return { "자료에 없는 퀘스트입니다: " .. tostring(id) } end
  local f, lines = F(), {}
  local st, why = QS.State(id)
  lines[#lines + 1] = QS.STATE[st][1]
  for _, e in ipairs(why) do lines[#lines + 1] = "· " .. QS.ReasonText(e) end
  local lv = r[f.LVL] or 0
  lines[#lines + 1] = "레벨 " .. lv .. " (받기 " .. (r[f.MIN] or 1) .. ")" .. (ZoneName(r[f.ZONE]) ~= "" and (" · " .. ZoneName(r[f.ZONE])) or "")
  local s, e = r[f.START], r[f.END]
  if type(s) == "table" and s[6] then
    local m = K.UiMapOf and K.UiMapOf(s[3])
    lines[#lines + 1] = "받는 곳: " .. tostring(s[6]) .. ((m and K.MapName) and (" · " .. K.MapName(m)) or "")
  end
  if type(e) == "table" and e[6] then lines[#lines + 1] = "제출: " .. tostring(e[6]) end
  local ch = K.PrereqChain and K.PrereqChain(id)
  if type(ch) == "table" and #ch > 1 then
    local n = {}
    for _, p in ipairs(ch) do n[#n + 1] = QN(p) end
    lines[#lines + 1] = "선행 사슬: " .. table.concat(n, " → ")
  end
  local nx = r[f.NEXT]
  if nx then lines[#lines + 1] = "다음 퀘스트: " .. QN(nx) end
  return lines
end

-- (0.80.0) 상세를 값 줄로 (통합 창 카드 페이지용): { state, reasons = { 글 }, kv = { { 라벨, 값 } }, skipped }
function QS.DetailInfo(id)
  local r = Q()[id]
  if not r then return nil end
  local f = F()
  local st, why = QS.State(id)
  local o = { state = st, reasons = {}, kv = {} }
  for _, e in ipairs(why) do o.reasons[#o.reasons + 1] = QS.ReasonText(e) end
  local zn = ZoneName(r[f.ZONE])
  o.kv[#o.kv + 1] = { "레벨", (r[f.LVL] or 0) .. " (받기 " .. (r[f.MIN] or 1) .. ")" }
  if zn ~= "" then o.kv[#o.kv + 1] = { "지역", zn } end
  local s, e = r[f.START], r[f.END]
  if type(s) == "table" and s[6] then
    local m = K.UiMapOf and K.UiMapOf(s[3])
    o.kv[#o.kv + 1] = { "받는 곳", tostring(s[6]) .. ((m and K.MapName) and (" · " .. K.MapName(m)) or "") }
  end
  if type(e) == "table" and e[6] then o.kv[#o.kv + 1] = { "제출", tostring(e[6]) } end
  local ch = K.PrereqChain and K.PrereqChain(id)
  if type(ch) == "table" and #ch > 1 then
    local n = {}
    for _, p in ipairs(ch) do n[#n + 1] = QN(p) end
    o.chain = table.concat(n, " → ")
  end
  local nx = r[f.NEXT]
  if nx then o.kv[#o.kv + 1] = { "다음 퀘스트", QN(nx) } end
  local d = DB()
  o.skipped = ((d and d.skipped and d.skipped[id]) or (K.autoSkip and K.autoSkip[id])) and true or false
  return o
end

-- 길 안내: 진행 중이면 경로 안내, 선행이 남았으면 사슬의 첫 퀘스트, 아니면 시작 NPC
function QS.Guide(id)
  local r = Q()[id]
  if not r then return false end
  if InLog(id) then
    if K.RouteQuest then return K.RouteQuest(id) end
    return false
  end
  local target = id
  local ch = K.PrereqChain and K.PrereqChain(id)
  if type(ch) == "table" and #ch > 1 then target = ch[1] end
  local tr = Q()[target]
  local s = tr and tr[F().START]
  local m = type(s) == "table" and K.UiMapOf and K.UiMapOf(s[3])
  if not m or type(s[4]) ~= "number" or s[4] < 0 or type(s[5]) ~= "number" or s[5] < 0 or not K.SetForced then
    Say("시작 위치 정보가 없습니다: " .. QN(target))
    return false
  end
  local loc = { s[1], s[2], s[3], s[4], s[5], tostring(s[6] or "?"), s[7] }
  K.SetForced({ kind = "accept", key = "qs" .. target, loc = loc, map = m, quests = { target },
    label = "[퀘스트 찾기] " .. QN(target) .. (target ~= id and (" (「" .. QN(id) .. "」 선행)") or "") })
  return true
end

-- 건너뛰기 해제
function QS.Unskip(id)
  local d = DB()
  local was = (d and d.skipped and d.skipped[id]) or (K.autoSkip and K.autoSkip[id])
  if d and d.skipped then d.skipped[id] = nil end
  if K.autoSkip then K.autoSkip[id] = nil end
  if was and K.MarkDirty then K.MarkDirty() end
  return was and true or false
end

-- 창 ----------------------------------------------------------------------
-- (0.73.0) C안 목록+상세 창: 위쪽 탭 [안내 순서][진행 중][이 지역][찾기], 왼쪽 목록, 오른쪽 상세 카드.
--   토큰은 KQG.Skin.T(색)·TYPE(글자)를 읽습니다. 퀘스트 화면 정체성 색은 청록(선택 막대·탭 밑줄)에만 씁니다.

local win
local view = { list = {}, off = 0, sel = nil, state = "all", anySide = false, q = "", tab = "find" }
local pending = 0

QS.TABS = { { "guide", "안내 순서" }, { "log", "진행 중" }, { "zone", "이 지역" }, { "find", "찾기" } }
QS.W, QS.H, QS.ROW_H, QS.DETAIL_W = 720, 470, 26, 270
QS.ROWS = 12

local function TK() local S = K.Skin return S and S.T end
-- 상태 → 배지 글과 색 (색만으로 구분하지 않도록 글을 같이 씀)
local function StateLook(st)
  local T = TK() or {}
  if st == "ok" then return "가능", T.success end
  if st == "inlog" then return "진행", T.quest end
  if st == "done" then return "완료", T.muted end
  return "불가", T.danger
end

local function Item(id)
  local r = Q()[id]
  local f = F()
  return { id = id, name = (r and r[f.NAME]) or QN(id), lvl = (r and r[f.LVL]) or 0,
    zone = r and ZoneName(r[f.ZONE]) or "", npc = "", state = (QS.State(id)) }
end

local function ByLevel(a, b) if a.lvl ~= b.lvl then return a.lvl < b.lvl end return a.id < b.id end

-- 탭별 목록
function QS.TabList(tab)
  local out = {}
  if tab == "guide" then
    local ids = K.StepQuestOrder and K.StepQuestOrder() or {}
    for _, id in ipairs(ids) do if #out < QS.MAX then out[#out + 1] = Item(id) end end
    return out
  end
  if tab == "log" then
    for id in pairs((K.LogSet and K.LogSet()) or {}) do
      if type(id) == "number" then out[#out + 1] = Item(id) end
    end
    table.sort(out, ByLevel)
    return out
  end
  if tab == "zone" then
    local m = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    if type(m) ~= "number" or (issecretvalue and issecretvalue(m)) then return out end
    local f = F()
    for id, r in pairs(Q()) do
      if type(id) == "number" and type(r) == "table" and K.UiMapOf and K.UiMapOf(r[f.ZONE]) == m then
        local st = QS.State(id)
        if st == "ok" or st == "inlog" then
          out[#out + 1] = Item(id)
          if #out >= QS.MAX then break end
        end
      end
    end
    table.sort(out, ByLevel)
    return out
  end
  return nil
end

local function Btn(parent, text, kind, w, h)
  local S = K.Skin
  if S and S.NewButton then return S.NewButton(parent, text, kind, w, h) end
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w or 90, h or 22)
  b:SetText(text)
  b.SetLabel = function(self, s) self:SetText(s) end
  b.GetLabel = function(self) return self:GetText() end
  return b
end

function QS.Render()
  if not win then return end
  local S, T = K.Skin, TK()
  local list = view.list
  local maxOff = math.max(0, #list - QS.ROWS)
  if view.off > maxOff then view.off = maxOff end
  for i, row in ipairs(win.rows) do
    local it = list[view.off + i]
    if it then
      local txt, col = StateLook(it.state)
      row.id = it.id
      S.SetPill(row.pill, txt, col)
      row.name:SetText(it.name)
      S.Ink(row.name, it.state == "done" and T.text2 or T.text)
      row.lvl:SetText(it.lvl > 0 and tostring(it.lvl) or "-")
      row.zone:SetText(it.zone ~= "" and it.zone or it.npc)
      S.SelectRow(row, it.id == view.sel, "quest")
      row:Show()
    else
      row.id = nil
      row:Hide()
    end
  end
  for _, tb in ipairs(win.tabs) do
    local on = tb.key == view.tab
    S.Ink(tb.cText, on and T.text or T.text2)
    S.Solid(tb.line, T.quest, on and 1 or 0)
  end
  local find = view.tab == "find"
  win.box:SetShown(find)
  win.filter:SetShown(find)
  win.side:SetShown(find)
  local n = #list
  local empty = { guide = "지금 안내 중인 퀘스트가 없습니다", log = "퀘스트 목록이 비어 있습니다", zone = "이 지역에서 받을 수 있거나 진행 중인 퀘스트가 없습니다" }
  win.count:SetText(n == 0 and (find and (view.q == "" and "이름 · NPC · 지역 · 레벨(20-30) · 번호로 찾습니다" or "찾은 퀘스트가 없습니다") or empty[view.tab] or "")
    or (n .. "개" .. (view.cut and (" (앞의 " .. QS.MAX .. "개만)") or "") .. (n > QS.ROWS and "  · 휠로 넘기기" or "")))
  win.filter:SetLabel(QS.FILTER_NAME[view.state])
  win.side:SetLabel(view.anySide and "진영: 전체" or "진영: 내 진영")
  local sel = view.sel
  if sel and Q()[sel] then
    win.dname:SetText(QN(sel))
    local lines = QS.Detail(sel)
    local st = QS.State(sel)
    win.dstate:SetText(table.remove(lines, 1))
    S.Ink(win.dstate, (select(2, StateLook(st))))
    win.dtext:SetText(table.concat(lines, "\n"))
    win.go:Show()
    local d = DB()
    if (d and d.skipped and d.skipped[sel]) or (K.autoSkip and K.autoSkip[sel]) then win.unskip:Show() else win.unskip:Hide() end
  else
    win.dname:SetText("")
    win.dstate:SetText("")
    win.dtext:SetText("왼쪽 목록에서 퀘스트를 고르면\n상태와 못 받는 이유, 선행 사슬을 보여 줍니다.")
    win.go:Hide()
    win.unskip:Hide()
  end
end

function QS.Run(q)
  if q ~= nil then view.q = q end
  local tl = view.tab ~= "find" and QS.TabList(view.tab)
  if tl then
    view.list, view.cut = tl, false
  else
    view.list, view.cut = QS.Search(view.q, { state = view.state, anySide = view.anySide })
  end
  view.off = 0
  if view.sel then
    local keep = false
    for _, it in ipairs(view.list) do if it.id == view.sel then keep = true break end end
    if not keep then view.sel = nil end
  end
  if not view.sel and #view.list == 1 then view.sel = view.list[1].id end
  QS.Render()
end

function QS.SetTab(key)
  view.tab = key
  view.sel = nil
  QS.Run()
end

local function Build()
  local S = K.Skin
  local T = S.T
  win = CreateFrame("Frame", "KQGQuestSearchFrame", UIParent)
  win:SetSize(QS.W, QS.H)
  win:SetPoint("CENTER", 0, 40)
  S.Window(win, { title = "퀘스트" })
  if UISpecialFrames then tinsert(UISpecialFrames, "KQGQuestSearchFrame") end

  -- 탭 (밑줄형)
  win.tabs = {}
  local prev
  for _, def in ipairs(QS.TABS) do
    local tb = CreateFrame("Button", nil, win)
    tb:SetSize(84, 28)
    if prev then tb:SetPoint("LEFT", prev, "RIGHT", 4, 0) else tb:SetPoint("TOPLEFT", win, "TOPLEFT", 12, -42) end
    tb.key = def[1]
    tb.cText = S.Text(tb, true, S.TYPE.bodyS, T.text2)
    tb.cText:SetPoint("CENTER", tb, "CENTER", 0, 1)
    tb.cText:SetJustifyH("CENTER")
    tb.cText:SetText(def[2])
    tb.line = tb:CreateTexture(nil, "ARTWORK")
    tb.line:SetPoint("BOTTOMLEFT", tb, "BOTTOMLEFT", 6, 0)
    tb.line:SetPoint("BOTTOMRIGHT", tb, "BOTTOMRIGHT", -6, 0)
    tb.line:SetHeight(2)
    tb:SetScript("OnClick", function(self) QS.SetTab(self.key) end)
    win.tabs[#win.tabs + 1] = tb
    prev = tb
  end

  -- 찾기 줄 (찾기 탭에서만)
  -- (0.75.0) 시각 QA M2: InputBoxTemplate 누런 테두리 → B안 입력칸(S.Input)
  local box = S.Input(win, 250, 24, "KQGQuestSearchBox")
  box:SetPoint("TOPLEFT", win, "TOPLEFT", 14, -77)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus() QS.Run(self:GetText()) end)
  box:SetScript("OnTextChanged", function(self, user)
    if not user then return end
    pending = pending + 1
    local my = pending
    C_Timer.After(QS.DELAY, function() if my == pending and win:IsShown() then QS.Run(self:GetText()) end end)
  end)
  win.box = box

  local filter = Btn(win, "", "secondary", 96, 24)
  filter:SetPoint("LEFT", box, "RIGHT", 8, 0)
  filter:SetScript("OnClick", function()
    local i = 1
    for k, v in ipairs(QS.FILTERS) do if v == view.state then i = k end end
    view.state = QS.FILTERS[i % #QS.FILTERS + 1]
    QS.Run()
  end)
  win.filter = filter

  local side = Btn(win, "", "secondary", 96, 24)
  side:SetPoint("LEFT", filter, "RIGHT", 6, 0)
  side:SetScript("OnClick", function() view.anySide = not view.anySide QS.Run() end)
  win.side = side

  -- 목록 (왼쪽)
  local LW = QS.W - QS.DETAIL_W - 36
  local listF = CreateFrame("Frame", nil, win)
  listF:SetPoint("TOPLEFT", win, "TOPLEFT", 12, -110)
  listF:SetSize(LW, QS.ROWS * QS.ROW_H)
  listF:EnableMouseWheel(true)
  listF:SetScript("OnMouseWheel", function(_, d)
    view.off = math.max(0, view.off - d * 3)
    QS.Render()
  end)
  win.list = listF
  win.rows = {}
  for i = 1, QS.ROWS do
    local row = CreateFrame("Button", nil, listF)
    row:SetSize(LW, QS.ROW_H)
    row:SetPoint("TOPLEFT", 0, -(i - 1) * QS.ROW_H)
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(row)
    S.Solid(hl, T.bg3, 1)
    row.pill = S.Pill(row)
    row.pill:SetPoint("LEFT", row, "LEFT", 8, 0)
    row.name = S.Text(row, false, S.TYPE.body, T.text)
    row.name:SetPoint("LEFT", row, "LEFT", 50, 0)
    row.name:SetWidth(LW - 50 - 150)
    pcall(row.name.SetWordWrap, row.name, false)
    row.lvl = S.Text(row, true, S.TYPE.bodyS, T.gold)
    row.lvl:SetPoint("LEFT", row, "LEFT", LW - 146, 0)
    row.lvl:SetWidth(26)
    row.lvl:SetJustifyH("RIGHT")
    row.zone = S.Text(row, false, S.TYPE.caption, T.text2)
    row.zone:SetPoint("LEFT", row, "LEFT", LW - 112, 0)
    row.zone:SetWidth(106)
    pcall(row.zone.SetWordWrap, row.zone, false)
    row:SetScript("OnClick", function(self) if self.id then view.sel = self.id QS.Render() end end)
    win.rows[i] = row
  end

  win.count = S.Text(win, false, S.TYPE.caption, T.muted)
  win.count:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", 16, 14)

  -- 상세 카드 (오른쪽)
  local card = S.Card(win)
  card:SetPoint("TOPLEFT", win, "TOPRIGHT", -(QS.DETAIL_W + 12), -78)
  card:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -12, 12)
  win.card = card
  win.dname = S.Text(card, true, S.TYPE.titleM, T.text)
  win.dname:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -12)
  win.dname:SetWidth(QS.DETAIL_W - 24)
  win.dstate = S.Text(card, true, S.TYPE.bodyS, T.text2)
  win.dstate:SetPoint("TOPLEFT", win.dname, "BOTTOMLEFT", 0, -6)
  win.dtext = S.Text(card, false, S.TYPE.bodyS, T.text2)
  win.dtext:SetPoint("TOPLEFT", win.dstate, "BOTTOMLEFT", 0, -10)
  win.dtext:SetWidth(QS.DETAIL_W - 24)
  win.dtext:SetJustifyV("TOP")
  if win.dtext.SetSpacing then win.dtext:SetSpacing(3) end

  win.go = Btn(card, "길 안내", "primary", 110, 30)
  win.go:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 12, 12)
  win.go:SetScript("OnClick", function() if view.sel then QS.Guide(view.sel) end end)
  win.unskip = Btn(card, "건너뛰기 해제", "secondary", 110, 30)
  win.unskip:SetPoint("LEFT", win.go, "RIGHT", 8, 0)
  win.unskip:SetScript("OnClick", function()
    if view.sel and QS.Unskip(view.sel) then Say("「" .. QN(view.sel) .. "」 건너뛰기를 풀었습니다.") end
    QS.Render()
  end)

  win:SetScript("OnHide", function() pending = pending + 1 end)
  win:Hide()
end

-- q가 있으면 찾기 탭, tab을 주면 그 탭
function QS.Open(q, tab)
  if not win then Build() end
  if q and q ~= "" then
    win.box:SetText(q)
    view.tab = "find"
  elseif tab then
    view.tab = tab
  end
  win:Show()
  if view.tab == "find" then QS.Run(q and q ~= "" and q or win.box:GetText() or "") else QS.Run() end
end

function QS.Toggle(q)
  if win and win:IsShown() and (not q or q == "") then win:Hide() return end
  QS.Open(q)
end

QS.Frame = function() return win end
QS.View = function() return view end

-- /kqg 찾기 [단어] · /kqg search [단어] · /kqg 찾기 왜 <번호> (못 받는 이유를 채팅에)
function QS.Command(msg)
  if type(msg) ~= "string" then return false end
  local sub = (msg == "찾기" or msg == "search") and "" or msg:match("^찾기%s+(.*)$") or msg:match("^search%s+(.*)$")
  if not sub then return false end
  local wid = tonumber(sub:match("^왜%s+(%d+)$") or sub:match("^why%s+(%d+)$") or "")
  if wid then
    Say("「" .. QN(wid) .. "」")
    for _, l in ipairs(QS.Detail(wid)) do Say("  " .. l) end
    return true
  end
  QS.Toggle(sub)
  return true
end

local baseCommand = K.TraceCommand
K.TraceCommand = function(msg)
  if QS.Command(msg) then return true end
  if baseCommand then return baseCommand(msg) end
  return false
end
K.SearchCommand = QS.Command
