-- (0.72.0) 퀘스트 찾기 창: /kqg 찾기 [단어] · /kqg search [단어]
--   · 자료(Data.lua + DataForever.lua)의 퀘스트를 이름 · 시작/완료 NPC 이름 · 지역 이름 · 번호 · 레벨로 찾습니다.
--   · 고른 퀘스트의 상태(받을 수 있음 / 진행 중 / 완료 / 못 받음)와 못 받는 이유(KQG.WhyNot), 선행 사슬, 다음 퀘스트를 보여 줍니다.
--   · [길 안내]는 기존 특별 안내(KQG.SetForced, 목록에 있으면 KQG.RouteQuest)를 그대로 씁니다. 안내 계산은 바꾸지 않습니다.
--   · KQuestGuide.lua는 고치지 않습니다(바깥 local 한도). 명령은 TraceCommand를 감싸서 받습니다(TraceShare.lua와 같은 방식).
--   · 접속 때는 아무것도 만들지 않습니다. 창을 처음 열 때 검색 목록을 한 번 만듭니다.
--   · 창은 HIGH 층에 둡니다(시각 QA 2026-12-11: 낮은 층의 창 위로 유닛 프레임·행동 단추가 그려짐).
local K = KQG
if type(K) ~= "table" then return end

local QS = {}
K.QuestSearch = QS

QS.MAX = 200          -- 결과 최대 개수
QS.ROWS = 14          -- 한 화면 줄 수
QS.DELAY = 0.2        -- 글자를 친 뒤 검색까지 기다리는 시간(초)
QS.GOLD = { 0.851, 0.706, 0.353 }   -- 4차 디자인 C안 강조색 #D9B45A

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

local win
local view = { list = {}, off = 0, sel = nil, state = "all", anySide = false, q = "" }
local pending = 0

local function Ink(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function Font(fs, bold, size)
  local S = K.Skin
  local path = S and (bold and S.FONT_B or S.FONT_R)
  if not (path and pcall(fs.SetFont, fs, path, size, "")) then fs:SetFontObject(GameFontHighlightSmall) end
end

local function Button(parent, text, w)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w or 90, 22)
  b:SetText(text)
  if K.Skin then K.Skin.FlatButton(b) end
  return b
end

function QS.Render()
  if not win then return end
  local list = view.list
  local maxOff = math.max(0, #list - QS.ROWS)
  if view.off > maxOff then view.off = maxOff end
  for i, row in ipairs(win.rows) do
    local it = list[view.off + i]
    if it then
      local st = QS.STATE[it.state]
      row.id = it.id
      row.dot:SetText("●")
      Ink(row.dot, st[2])
      row.name:SetText(it.name)
      row.lvl:SetText(it.lvl > 0 and tostring(it.lvl) or "-")
      row.zone:SetText(it.zone ~= "" and it.zone or it.npc)
      if K.Skin then K.Skin.Solid(row.bg, QS.GOLD, (it.id == view.sel) and 0.18 or 0) end
      row:Show()
    else
      row.id = nil
      row:Hide()
    end
  end
  local n = #list
  win.count:SetText(n == 0 and (view.q == "" and "이름 · NPC · 지역 · 레벨(20-30) · 번호로 찾습니다" or "찾은 퀘스트가 없습니다")
    or (n .. "개" .. (view.cut and (" (앞의 " .. QS.MAX .. "개만)") or "") .. (n > QS.ROWS and "  · 휠로 넘기기" or "")))
  win.filter:SetText(QS.FILTER_NAME[view.state])
  win.side:SetText(view.anySide and "진영: 전체" or "진영: 내 진영")
  local sel = view.sel
  if sel and Q()[sel] then
    win.dname:SetText(QN(sel))
    local lines = QS.Detail(sel)
    local st = QS.State(sel)
    win.dstate:SetText(table.remove(lines, 1))
    Ink(win.dstate, QS.STATE[st][2])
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
  view.q = q or ""
  view.list, view.cut = QS.Search(view.q, { state = view.state, anySide = view.anySide })
  view.off = 0
  if view.sel then
    local keep = false
    for _, it in ipairs(view.list) do if it.id == view.sel then keep = true break end end
    if not keep then view.sel = nil end
  end
  if not view.sel and #view.list == 1 then view.sel = view.list[1].id end
  QS.Render()
end

local function Build()
  local S = K.Skin
  win = CreateFrame("Frame", "KQGQuestSearchFrame", UIParent, "BackdropTemplate")
  win:SetSize(640, 430)
  win:SetPoint("CENTER", 0, 40)
  if win.SetBackdrop then
    win:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    win:SetBackdropColor(0.078, 0.078, 0.090, 0.97)
    win:SetBackdropBorderColor(QS.GOLD[1], QS.GOLD[2], QS.GOLD[3], 0.35)
  end
  win:SetMovable(true); win:EnableMouse(true); win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving); win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:SetFrameStrata("HIGH"); win:SetToplevel(true); win:SetClampedToScreen(true)
  if UISpecialFrames then tinsert(UISpecialFrames, "KQGQuestSearchFrame") end

  local line = win:CreateTexture(nil, "ARTWORK")
  line:SetPoint("TOPLEFT", 1, -1); line:SetPoint("TOPRIGHT", -1, -1); line:SetHeight(2)
  if S then S.Solid(line, QS.GOLD, 1) end

  local title = win:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  title:SetPoint("TOPLEFT", 14, -12)
  if S then S.Title(title, 15) end
  title:SetText("퀘스트 찾기")

  local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
  close:SetSize(20, 20)
  close:SetPoint("TOPRIGHT", -8, -9)
  if S then S.FlatButton(close, "X") end

  local box = CreateFrame("EditBox", "KQGQuestSearchBox", win, "InputBoxTemplate")
  box:SetSize(300, 22)
  box:SetPoint("TOPLEFT", 20, -40)
  box:SetAutoFocus(false)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus() QS.Run(self:GetText()) end)
  box:SetScript("OnTextChanged", function(self, user)
    if not user then return end
    pending = pending + 1
    local my = pending
    C_Timer.After(QS.DELAY, function() if my == pending and win:IsShown() then QS.Run(self:GetText()) end end)
  end)
  win.box = box

  local filter = Button(win, "", 110)
  filter:SetPoint("LEFT", box, "RIGHT", 10, 0)
  filter:SetScript("OnClick", function()
    local i = 1
    for k, v in ipairs(QS.FILTERS) do if v == view.state then i = k end end
    view.state = QS.FILTERS[i % #QS.FILTERS + 1]
    QS.Run(view.q)
  end)
  win.filter = filter

  local side = Button(win, "", 110)
  side:SetPoint("LEFT", filter, "RIGHT", 6, 0)
  side:SetScript("OnClick", function() view.anySide = not view.anySide QS.Run(view.q) end)
  win.side = side

  -- 목록 (왼쪽)
  local listF = CreateFrame("Frame", nil, win)
  listF:SetPoint("TOPLEFT", 12, -72)
  listF:SetSize(360, QS.ROWS * 22)
  listF:EnableMouseWheel(true)
  listF:SetScript("OnMouseWheel", function(_, d)
    view.off = math.max(0, view.off - d * 3)
    QS.Render()
  end)
  win.rows = {}
  for i = 1, QS.ROWS do
    local row = CreateFrame("Button", nil, listF)
    row:SetSize(360, 22)
    row:SetPoint("TOPLEFT", 0, -(i - 1) * 22)
    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints(row)
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(row)
    if S then S.Solid(hl, { 1, 1, 1 }, 0.06) end
    row.dot = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.dot:SetPoint("LEFT", 6, 0)
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", 22, 0); row.name:SetWidth(200); row.name:SetJustifyH("LEFT"); row.name:SetWordWrap(false)
    Font(row.name, false, 12)
    if S then Ink(row.name, S.INK.text) end
    row.lvl = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.lvl:SetPoint("LEFT", 226, 0); row.lvl:SetWidth(26); row.lvl:SetJustifyH("RIGHT")
    Font(row.lvl, false, 12)
    Ink(row.lvl, QS.GOLD)
    row.zone = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.zone:SetPoint("LEFT", 260, 0); row.zone:SetWidth(96); row.zone:SetJustifyH("LEFT"); row.zone:SetWordWrap(false)
    Font(row.zone, false, 11)
    if S then Ink(row.zone, S.INK.label) end
    row:SetScript("OnClick", function(self) if self.id then view.sel = self.id QS.Render() end end)
    win.rows[i] = row
  end

  local count = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  count:SetPoint("BOTTOMLEFT", 16, 14)
  Font(count, false, 11)
  if S then Ink(count, S.INK.label) end
  win.count = count

  -- 상세 (오른쪽 카드)
  local card = CreateFrame("Frame", nil, win)
  card:SetPoint("TOPLEFT", 384, -72)
  card:SetPoint("BOTTOMRIGHT", -12, 12)
  local cbg = card:CreateTexture(nil, "BACKGROUND")
  cbg:SetAllPoints(card)
  if S then S.Solid(cbg, { 1, 1, 1 }, 0.04) end
  local dname = card:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  dname:SetPoint("TOPLEFT", 10, -10); dname:SetWidth(222); dname:SetJustifyH("LEFT")
  Font(dname, true, 13)
  local dstate = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  dstate:SetPoint("TOPLEFT", dname, "BOTTOMLEFT", 0, -6)
  Font(dstate, true, 12)
  local dtext = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  dtext:SetPoint("TOPLEFT", dstate, "BOTTOMLEFT", 0, -8); dtext:SetWidth(222)
  dtext:SetJustifyH("LEFT"); dtext:SetJustifyV("TOP")
  if dtext.SetSpacing then dtext:SetSpacing(3) end
  Font(dtext, false, 12)
  if S then Ink(dtext, S.INK.text) end
  win.dname, win.dstate, win.dtext = dname, dstate, dtext

  local go = Button(card, "길 안내", 100)
  go:SetPoint("BOTTOMLEFT", 10, 10)
  go:SetScript("OnClick", function() if view.sel then QS.Guide(view.sel) end end)
  win.go = go
  local unskip = Button(card, "건너뛰기 해제", 110)
  unskip:SetPoint("LEFT", go, "RIGHT", 6, 0)
  unskip:SetScript("OnClick", function()
    if view.sel and QS.Unskip(view.sel) then Say("「" .. QN(view.sel) .. "」 건너뛰기를 풀었습니다.") end
    QS.Render()
  end)
  win.unskip = unskip

  win:SetScript("OnHide", function() pending = pending + 1 end)
  win:Hide()
end

function QS.Open(q)
  if not win then Build() end
  if q and q ~= "" then win.box:SetText(q) end
  win:Show()
  QS.Run(q and q ~= "" and q or win.box:GetText() or "")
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
