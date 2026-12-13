-- (0.75.0) 아제로스 비서 통합 메인 창(/비서) 안에 길잡이 보조 창 넣기 (메인 창 2단계, research/main_ui/02 매핑)
--   퀘스트 길잡이 본창(KQGFrame)은 독립 창 그대로입니다(사용자 확정). 아래 보조 창만 메인 창 페이지 안에 붙여 씁니다.
--     모험 › 퀘스트(찾기 창) · 파티(0.76.0) · 던전 · 추천 · 정리,  아이템 › 정리·보호(퀘스트 아이템 정리),  성장 › 기록(레벨 구간 기록)
--   · 코어가 없거나 0.4.1보다 오래되었거나, 설정 › 화면의 예전 창 스위치가 켜져 있으면 지금처럼 따로 뜨는 창입니다.
--   · 창을 여는 기존 함수(명령·≡ 메뉴·단추가 부르는 것)를 그대로 두고 코어 AC.EmbedWindow가 바깥에서 감쌉니다.
--     창이 열리면 메인 창의 그 페이지를 열고 창을 페이지에 붙입니다(제목 줄만큼 올리고, 페이지 밖은 잘라 그리고, 크면 배율로 맞춤).
--   · 붙은 창을 그 창의 방식으로 닫으면(같은 명령을 다시 침, 작업 뒤 스스로 닫힘, ESC) 메인 창도 닫힙니다.
--     다른 페이지로 가거나 메인 창을 닫으면 창을 숨기고 떼어 둡니다(다음에 따로 열 때 원래 자리).
--   · 정리 창 두 개(퀘스트 포기·아이템 지우기)는 전투 중에 열지 않습니다(secure 페이지, 코어가 전투 뒤에 엶).
--   · (0.76.0) 추천 장비 창 → 아이템 › 업그레이드 [퀘스트 보상] 작은 탭(장비 탭 합치기 A2, 코어 0.4.2 이상).
--   · (0.76.0) 파티 진행 창 → 모험 › 파티. 길잡이에서 열면 지금처럼 길잡이 옆(두 자리, 승인 A5 ①). 책 내보내기는 복사 창이라 그대로.
local K = KQG
if type(K) ~= "table" then return end

local E = {}
K.MainPages = E

local function Embedded()
  local a = rawget(_G, "AzerothCompanion")
  return type(a) == "table" and type(a.EmbedEnabled) == "function" and a.EmbedEnabled() == true
end
E.Embedded = Embedded

local function SChrome(f) -- S.Window 창의 제목 줄·바탕·테두리
  return { f.cBg, f.cTop, f.cTitle, f.cSep, f.cClose, f.cEdge }
end

-- (0.78.0) 정리 창들(퀘스트 포기·아이템 지우기)의 바탕·위 선. 숨기면 메인 창 바탕(B안 bg0)이 보임
local function FlatChrome(f)
  return { f.bg, f.line, f.line and f.line.kqgPair }
end
-- (0.78.0) 정리 창들의 왼쪽에 붙은 글·목록 줄을 페이지 폭만큼 펴기 (코어 0.4.4 AC.StretchRegions)
local function FlatStretch(f)
  local t = {}
  for _, k in ipairs({ "desc", "count", "sum", "space", "empty", "keptBtn", "warn" }) do
    if f[k] then t[#t + 1] = f[k] end -- 창마다 있는 글이 달라 빈 칸 없이 모음
  end
  for _, r in ipairs(f.rows or {}) do t[#t + 1] = r end
  return t
end
-- (0.78.0) 백드롭 창(레벨 기록)의 바탕·테두리 (코어 0.4.4 AC.BackdropChrome)
local function BackdropChrome(f)
  local a = rawget(_G, "AzerothCompanion")
  return { a and type(a.BackdropChrome) == "function" and a.BackdropChrome(f) or nil }
end

-- 창 정의: frame = 전역 창 이름, top = 올릴 제목 줄 높이, open = 창을 여는 함수, wrap = 감쌀 { 표, 칸 }
E.DEFS = {
  { key = "quests", cat = "adventure", id = "quests", title = "퀘스트", order = 10, frame = "KQGQuestSearchFrame", top = 38,
    chrome = SChrome, wrap = function() return K.QuestSearch, "Open" end,
    open = function() if K.QuestSearch and K.QuestSearch.Open then K.QuestSearch.Open() end end },
  -- (0.78.0) 600×540 창을 배율 0.9로 줄여 왼쪽에 두지 않고 페이지 전체에 폄(Dungeon.lua KQG.DungeonSetWide)
  { key = "dungeon", cat = "adventure", id = "dungeon", title = "던전", order = 20, frame = "KQGDungeonFrame", top = 38,
    fit = false, onDock = function(_, on) if K.DungeonSetWide then K.DungeonSetWide(on) end end,
    wrap = function() return K, "DungeonCommand" end,
    open = function() if K.DungeonCommand then K.DungeonCommand("") end end },
  -- (0.76.0) 파티 진행 = 모험 › 파티 (승인 A5 ①: 두 자리). 길잡이의 [파티] 단추·≡ 메뉴로 열면 지금처럼 길잡이 옆에 붙고,
  --   메인 창 탭으로 열면 메인 창 안에. 그래서 여는 함수를 감싸지 않고(wrap 없음) 따로 열린 창을 옮겨 오지도 않습니다(redirect = false)
  --   (0.77.0) 작은 창을 가운데에 띄우지 않고 페이지 전체에 펴서 넓은 배치(왼쪽 조작·오른쪽 파티원 표)로 바꿈(Party.lua PM.SetWide)
  { key = "party", cat = "adventure", id = "party", title = "파티", order = 25, frame = "KQGPartyFrame", top = 0,
    fit = false, redirect = false,
    onDock = function(_, on) if K.PartySetWide then K.PartySetWide(on) end end,
    chrome = function(f) return { f.bg, f.title, f.close, f.edges, f.gline } end,
    open = function()
      local f = rawget(_G, "KQGPartyFrame")
      if not (f and f:IsShown()) and K.ToggleParty then K.ToggleParty() end
    end },
  { key = "recommend", cat = "adventure", id = "recommend", title = "추천", order = 30, frame = "KQGRecommendFrame", top = 36,
    wrap = function() return K, "RecommendToggle" end,
    open = function() if K.RecommendToggle then K.RecommendToggle() end end },
  -- (0.78.0) 정리 창 두 개와 레벨 기록은 작은 창을 가운데·배율로 띄우지 않고 페이지 전체에 폄(fit = false + stretch)
  { key = "cleanup", cat = "adventure", id = "cleanup", title = "정리", order = 40, frame = "KQGCleanupFrame", top = 32,
    fit = false, chrome = FlatChrome, stretch = FlatStretch, secure = true, wrap = function() return K, "CleanupOpen" end,
    open = function() if K.CleanupOpen then K.CleanupOpen() end end },
  { key = "itemclean", cat = "item", id = "clean", title = "정리·보호", order = 30, frame = "KQGItemCleanFrame", top = 32,
    fit = false, chrome = FlatChrome, stretch = FlatStretch, secure = true, wrap = function() return K, "ItemCleanOpen" end,
    open = function() if K.ItemCleanOpen then K.ItemCleanOpen() end end },
  -- (0.76.0) 추천 장비 = 아이템 › 업그레이드 페이지의 작은 탭 [퀘스트 보상] (코어 0.4.2, 승인 A2)
  --   (0.78.0) 가운데 340폭 대신 넓은 배치: 왼쪽 추천 카드, 오른쪽 다른 추천 14줄 (Gear.lua K.GearSetWide)
  { key = "gear", cat = "item", id = "upgrade", part = "quest", title = "퀘스트 보상", order = 30, pageTitle = "업그레이드", pageOrder = 20,
    frame = "KQGGearFrame", top = 40, fit = false, needParts = true,
    onDock = function(_, on) if K.GearSetWide then K.GearSetWide(on) end end,
    chrome = function(f) return { f.bg, f.title, f.close, f.edges, f.gline } end,
    wrap = function() return K, "ToggleGear" end,
    open = function() if K.ToggleGear then K.ToggleGear() end end },
  { key = "journal", cat = "growth", id = "journal", title = "기록", order = 60, frame = "KQGJournalFrame", top = 36,
    fit = false, chrome = BackdropChrome,
    wrap = function() return K, "JournalCommand" end,
    open = function() if K.JournalCommand then K.JournalCommand() end end },
}

-- (0.80.0) 코어 공통 페이지 틀(0.5.0+, Get("Kit"))이 있으면 KitPages.lua가 카드 페이지로 새로 그리는 화면.
--   이 화면은 옛 창을 띄우지(EmbedWindow) 않습니다. 틀이 없는 코어면 지금처럼 옛 창을 띄웁니다.
E.NATIVE = { quests = true, recommend = true, dungeon = true, cleanup = true, itemclean = true, gear = true, party = true } -- (0.82.0) gear, (0.91.0) party
local function HasKit(a)
  if type(a.Get) ~= "function" then return false end
  local ok, k = pcall(a.Get, "Kit")
  return ok and type(k) == "table"
end
E.HasKit = HasKit

-- 코어(0.4.1+)의 AC.EmbedWindow로 등록합니다. 창을 여는 함수 감싸기·붙이기·떼기는 코어가 합니다.
local function Register()
  local a = rawget(_G, "AzerothCompanion")
  if type(a) ~= "table" or type(a.EmbedWindow) ~= "function" then return false end
  if E.registered then return true end
  E.registered = true
  for _, def in ipairs(E.DEFS) do
    -- 작은 탭(part)은 코어 0.4.2부터. 그 전 코어면 그 창은 따로 뜨는 창 그대로
    if E.NATIVE[def.key] and HasKit(a) then
      -- 카드 페이지(KitPages.lua)가 맡음
    elseif not def.needParts or type(a.RegisterPagePart) == "function" then
      local wrap = {}
      if def.wrap then
        local t, key = def.wrap()
        wrap[1] = { t, key }
      end
      a.EmbedWindow({
        cat = def.cat, id = def.id, title = def.title, order = def.order, module = "KQuestGuide", secure = def.secure,
        frame = def.frame, top = def.top, chrome = def.chrome, open = def.open, wrap = wrap,
        part = def.part, pageTitle = def.pageTitle, pageOrder = def.pageOrder, center = def.center, redirect = def.redirect,
        fit = def.fit, onDock = def.onDock, stretch = def.stretch,
      })
    end
  end
  return true
end
E.Register = Register

-- 코어가 먼저 읽혔으면 지금, 아니면 접속 때
if not Register() then
  local w = CreateFrame("Frame")
  w:RegisterEvent("PLAYER_LOGIN")
  w:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_LOGIN")
    Register()
  end)
end
