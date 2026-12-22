-- (0.41.0) 간단 보기: 안내 창(KQGFrame) 위에 새로 그리는 깔끔한 화면
--   * (0.83.0) B안 디자인(AGENTS.md 0절): 머리 띠 + 카드(지역·지금 할 일·다음·펼친 목록) + 단추. 공통 작은 창 부품
--     (Skin.lua S.MiniHead·S.Panel·S.IconButton·S.NewButton)만 쓰고, 색은 S.T만 읽습니다. 강조색은 청록 하나입니다.
--   * 제목 왼쪽 로고 단추는 통합 메인 창을 열고 닫습니다(코어 AzerothCompanion이 있을 때만 보임).
--   * 예전 화면은 "자세히 보기"로 그대로 남습니다 (db.view = "full", /kqg 보기 자세히).
--   * KQuestGuide.lua의 Refresh가 Guide.Hud(값과 동작을 묶은 표)를 넘겨 K.HudRender를 부릅니다.
--     그 파일의 바깥 local을 늘리지 않기 위해 이 파일에 따로 둡니다.

local K = KQG
if type(K) ~= "table" then return end

local W, PAD = 340, 14       -- (0.84.0) 300이던 너비를 자세히 보기와 같게(글이 잘렸음)
local IW = W - PAD * 2       -- 안쪽 너비 312
local FULL_W = 340           -- 자세히 보기 창 너비
local LIST_N, NEXT_N, OBJ_N = 6, 3, 4

-- 색과 도우미는 Skin.lua (KQG.Skin)
local S = K.Skin
if type(S) ~= "table" then return end
local T, Solid = S.T, S.Solid
local INK = { title = T.text, text = T.text, label = T.text2, off = T.muted, good = T.success, warn = T.warning, bad = T.danger, blue = T.info }

local KIND = {
  accept = { "수락", INK.warn },
  doing = { "목표", INK.blue },
  turnin = { "제출", INK.good },
  travel = { "이동", INK.label },
}

local function Hex(c)
  return string.format("ff%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end
local function Col(c, t) return "|c" .. Hex(c) .. t .. "|r" end

local fontR, fontB = "Fonts\\2002.TTF", "Fonts\\2002B.TTF"
local function Font(fs, size, bold, c)
  pcall(fs.SetFont, fs, bold and fontB or fontR, size)
  if c then fs:SetTextColor(c[1], c[2], c[3]) end
  return fs
end

local function TextH(fs)
  local ok, h = pcall(fs.GetStringHeight, fs)
  if ok and type(h) == "number" and h > 0 then return h end
  return 12
end
local function TextW(fs, def)
  local ok, w = pcall(fs.GetStringWidth, fs)
  if ok and type(w) == "number" and w > 0 then return w end
  return def
end

local function NewFS(parent, size, bold, c, w, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  Font(fs, size, bold, c)
  if w then fs:SetWidth(w) end
  fs:SetJustifyH(justify or "LEFT")
  return fs
end

local function NoWrap(fs) pcall(fs.SetWordWrap, fs, false) return fs end
-- (0.84.0) 긴 글은 자르지 않고 두 줄까지 내려 씀
local function Wrap2(fs)
  pcall(fs.SetWordWrap, fs, true)
  pcall(fs.SetMaxLines, fs, 2)
  pcall(fs.SetSpacing, fs, 2)
  return fs
end
-- 너비 제한을 풀고 잰 한 줄 너비
local function FreeW(fs, def)
  fs:SetWidth(0)
  return math.ceil(TextW(fs, def)) + 2
end

local function At(o, h, x, y)
  o:ClearAllPoints()
  o:SetPoint("TOPLEFT", h, "TOPLEFT", x, y)
  o:Show()
end

-- 옅은 면이 깔린 버튼 (줄, 알약, 아래 버튼)
local function WashBtn(parent, w, hgt, size, bold)
  local b = CreateFrame("Button", nil, parent)
  b:SetWidth(w)
  b:SetHeight(hgt)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints(b)
  b.base, b.baseA, b.hoverA = T.bg4, 0, 1
  Solid(b.bg, b.base, 0)
  b.fs = NewFS(b, size or 12, bold, INK.text)
  b:SetScript("OnEnter", function()
    Solid(b.bg, b.base, b.hoverA)
    if b.tip then pcall(b.tip, b) end
  end)
  b:SetScript("OnLeave", function()
    Solid(b.bg, b.base, b.baseA)
    if b.tip and GameTooltip then pcall(GameTooltip.Hide, GameTooltip) end
  end)
  b:SetScript("OnClick", function() if b.fn then b.fn(b) end end)
  return b
end
local function SetWash(b, c, a, ha)
  b.base, b.baseA, b.hoverA = c, a, ha
  Solid(b.bg, c, a)
end

-- 아래 단추(공통 S.NewButton)에 이 파일의 fn·tip 방식을 붙임
local function ActBtn(parent, text, kind, w, hgt)
  local b = S.NewButton(parent, text, kind, w, hgt)
  b.fs = b.cText
  b:SetScript("OnClick", function() if b.fn then b.fn(b) end end)
  b:HookScript("OnEnter", function() if b.tip then pcall(b.tip, b) end end)
  b:HookScript("OnLeave", function() if b.tip and GameTooltip then pcall(GameTooltip.Hide, GameTooltip) end end)
  return b
end

-- 제목 왼쪽 로고: 코어가 있으면 메인 창 열기·닫기(예전 창 스위치가 켜져 있으면 예전 비서 창), 없으면 숨김
--   그림은 코어 폴더의 것을 씁니다. 자세히 보기(KQuestGuide.lua LayoutFrame)도 이 함수를 부릅니다.
local LOGO = "Interface\\AddOns\\AzerothCompanion\\media\\Logo.tga"
local function OpenMainWindow()
  local a = rawget(_G, "AzerothCompanion")
  if type(a) == "table" and type(a.OpenHub) == "function" then pcall(a.OpenHub) end
end
function K.HeadLogo(head)
  local a = rawget(_G, "AzerothCompanion")
  if type(a) == "table" and type(a.OpenHub) == "function" and type(a.OpenMain) == "function" then
    head:SetLogo(LOGO, OpenMainWindow, "아제로스 비서", "누르면 메인 창을 열고, 다시 누르면 닫습니다.")
  else
    head:SetLogo(nil)
  end
end

-- 화면 조각 만들기 (한 번만) ------------------------------------------------------

local Render

local function Build(f, ctx)
  fontR, fontB = ctx.FONT_R or fontR, ctx.FONT_B or fontB
  local h = CreateFrame("Frame", nil, f)
  h:SetAllPoints(f)
  pcall(h.SetFrameLevel, h, (f:GetFrameLevel() or 0) + 1)
  h.ctx = ctx
  h.saved = {}

  -- 머리: 로고(메인 창), 제목, 오류 표시, ≡ 메뉴, 최소화, 닫기
  h.head = S.MiniHead(h, "퀘스트 길잡이")
  h.title = h.head.title
  h.close = S.IconButton(h, "×", function() f:Hide() end)
  h.close:SetPoint("TOPRIGHT", h, "TOPRIGHT", -8, -8)
  h.min = S.IconButton(h, "-", function()
    local db = ctx.db()
    db.min = not db.min
    ctx.setDirty()
    ctx.refresh()
  end)
  h.min.fs = h.min.cText
  h.min:SetPoint("RIGHT", h.close, "LEFT", -2, 0)
  h.menuBtn = S.IconButton(h, "≡", function(b) K.HudMenu(f, b) end)
  h.menuBtn:SetPoint("RIGHT", h.min, "LEFT", -2, 0)
  h.bug = ActBtn(h, "", "danger", 56, 20)
  h.bug:SetPoint("RIGHT", h.menuBtn, "LEFT", -6, 0)
  h.bug.fn = function() ctx.report() end
  -- 글 뒤에 까는 카드: 지역, 지금 할 일(왼쪽 청록 막대), 다음, 펼친 목록
  h.panels = { info = S.Panel(h), card = S.Panel(h, true), next = S.Panel(h), list = S.Panel(h) }

  -- 지역 줄과 이동 안내
  h.zone = NoWrap(NewFS(h, 12, true, INK.text, IW - 20))
  h.eval = NoWrap(NewFS(h, 11, false, INK.label, nil, "RIGHT"))
  h.party = NewFS(h, 11, false, INK.label, IW - 20)
  h.xp = Wrap2(NewFS(h, 11, false, INK.label, IW - 20))   -- (0.66.0) 시간당 경험치·다음 레벨까지 (Journal.lua)
  h.bnBar = h:CreateTexture(nil, "ARTWORK")
  h.bnBar:SetWidth(2)
  Solid(h.bnBar, INK.warn, 1)
  h.bn1 = NewFS(h, 12, true, INK.warn, IW - 30)
  h.bn2 = NewFS(h, 11, false, INK.label, IW - 30)
  -- (0.97.0) 레벨링 엔진 [여기 머물기] (LevelEngine.lua K.LevelStay): 이번 레벨 동안 그 추천 지역을 다시 권하지 않음
  h.bstay = WashBtn(h, 70, 18, 11, true)
  h.bstay.fs:SetPoint("CENTER", h.bstay, "CENTER", 0, 0)
  h.bstay.fs:SetJustifyH("CENTER")
  h.bstay.fs:SetText("여기 머물기")
  S.Ink(h.bstay.fs, T.accentText)
  h.bstay.fn = function()
    if K.LevelStay then K.LevelStay() end
    local c = h.ctx
    if c then c.setDirty() c.refresh() end
  end
  h.bstay.tip = function(b)
    if not GameTooltip then return end
    GameTooltip:SetOwner(b, "ANCHOR_LEFT")
    GameTooltip:AddLine("여기 머물기")
    GameTooltip:AddLine("이번 레벨 동안 이 지역 이동을 다시 권하지 않습니다. 안내 순서는 원래 바뀌지 않습니다(추천만).", 1, 1, 1, true)
    GameTooltip:AddLine("자세히: /kqg 레벨링 진단", 0.7, 0.7, 0.7, true)
    GameTooltip:Show()
  end

  -- (0.63.0) 직업 퀘스트 띠 (ClassQuest.lua). 누르면 길 안내
  h.cls = WashBtn(h, IW, 20, 11)
  h.cls.fs:SetPoint("LEFT", h.cls, "LEFT", 6, 0)
  h.cls.fs:SetWidth(IW - 12)
  Wrap2(h.cls.fs)
  h.cls.fn = function(b) if b.qid and K.Class then K.Class.Guide(b.qid) ctx.setDirty() end end
  h.cls.tip = function(b)
    if not (b.qid and GameTooltip and K.Class) then return end
    GameTooltip:SetOwner(b, "ANCHOR_LEFT")
    GameTooltip:AddLine("직업 퀘스트")
    GameTooltip:AddLine("안내 순서와 따로 보여 줍니다. 누르면 이 퀘스트로 길 안내를 합니다.", 1, 1, 1, true)
    GameTooltip:AddLine("미루기: /kqg 직업 보류 " .. b.qid .. "  ·  목록: /kqg 직업", 0.7, 0.7, 0.7, true)
    GameTooltip:Show()
  end

  -- 지금 할 일 카드
  h.cap = NewFS(h, 11, true, INK.label, IW - 20)
  h.ctitle = NewFS(h, 15, true, INK.title, IW - 20)
  h.cwhere = NewFS(h, 11, false, INK.label, IW - 20)
  h.orow = {}
  for i = 1, OBJ_N do
    local o = {}
    o.text = Wrap2(NewFS(h, 11, false, INK.text, IW - 20 - 54))
    o.cnt = NoWrap(NewFS(h, 11, true, INK.text, 54, "RIGHT"))
    o.track = h:CreateTexture(nil, "ARTWORK")
    o.track:SetHeight(3)
    o.track:SetWidth(IW - 20)
    Solid(o.track, T.bg4, 1)
    o.fill = h:CreateTexture(nil, "OVERLAY")
    o.fill:SetHeight(3)
    h.orow[i] = o
  end
  h.cinfo = NewFS(h, 11, false, INK.label, IW - 20)
  -- (0.96.0) 목적지가 바뀐 이유 한 줄 + [되돌리기] (Commit.lua K.CommitNote·K.CommitUndo)
  h.creason = Wrap2(NewFS(h, 11, false, INK.off, IW - 20))
  h.cundo = WashBtn(h, 64, 18, 11, true)
  h.cundo.fs:SetPoint("CENTER", h.cundo, "CENTER", 0, 0)
  h.cundo.fs:SetJustifyH("CENTER")
  h.cundo.fs:SetText("되돌리기")
  S.Ink(h.cundo.fs, T.accentText)
  h.cundo.fn = function()
    local c = h.ctx
    if c and c.commitUndo then c.commitUndo() end
    if c then c.setDirty() c.refresh() end
  end
  -- (0.56.0) 진행 고정 켜기·끄기 (Active.lua). 켜져 있으면 지금 퀘스트를 끝낼 때까지 안내
  h.hold = WashBtn(h, 58, 18, 11, true)
  h.hold.fs:SetPoint("CENTER", h.hold, "CENTER", 0, 0)
  h.hold.fs:SetJustifyH("CENTER")
  h.hold.fn = function()
    if K.ActiveCommand then K.ActiveCommand("고정") end
    ctx.setDirty()
    ctx.refresh()
  end
  h.hold.tip = function(b)
    if not GameTooltip then return end
    GameTooltip:SetOwner(b, "ANCHOR_BOTTOMLEFT")
    GameTooltip:SetText("진행 고정")
    GameTooltip:AddLine("켜면 지금 퀘스트를 끝내거나 포기할 때까지 위치가 바뀌어도 다른 퀘스트로 안내를 바꾸지 않습니다.", 1, 1, 1, true)
    GameTooltip:AddLine("다른 퀘스트를 하려면 목록에서 단계를 누르세요. 지금 것만 풀기: /kqg 고정 해제", 0.7, 0.7, 0.7, true)
    GameTooltip:Show()
  end

  -- 다음
  h.ncap = NewFS(h, 11, true, INK.label, IW - 20)
  h.ncap:SetText("다음")
  h.nrow = {}
  for i = 1, NEXT_N do
    local r = WashBtn(h, IW - 8, 22, 12)
    r.fs:SetPoint("LEFT", r, "LEFT", 6, 0)
    Wrap2(r.fs)
    r.right = NoWrap(NewFS(r, 11, false, INK.off, nil, "RIGHT"))
    r.right:SetPoint("RIGHT", r, "RIGHT", -6, 0)
    r.fn = function(b) if b.step then ctx.pin(b.step.key) end end
    r.tip = function(b)
      if not (b.step and GameTooltip) then return end
      GameTooltip:SetOwner(b, "ANCHOR_LEFT")
      GameTooltip:AddLine(ctx.title(b.step))
      GameTooltip:AddLine(ctx.where(b.step), 0.8, 0.8, 0.8, true)
      if K.WhyLines then   -- (0.67.0) 안내 이유 두 줄 (Why.lua)
        local ok, w = pcall(K.WhyLines, b.step, 2)
        if ok and type(w) == "table" then
          for _, s in ipairs(w) do GameTooltip:AddLine(s, 0.7, 0.85, 1, true) end
        end
      end
      GameTooltip:AddLine("누르면 이 단계를 먼저 합니다", INK.off[1], INK.off[2], INK.off[3])
      GameTooltip:Show()
    end
    h.nrow[i] = r
  end

  -- 알약 (완료 가능 · 보류 · 선행) 과 펼친 목록
  h.pill = {}
  for i, key in ipairs({ "ready", "def", "lock", "class" }) do   -- (0.63.0) class = 직업 퀘스트
    local p = WashBtn(h, 80, 22, 11, true)
    p.edge = S.Edge(p, T.lineStrong, 1)
    p.fs:SetPoint("CENTER", p, "CENTER", 0, 0)
    p.fs:SetJustifyH("CENTER")
    p.key = key
    p.fn = function(b)
      h.open = (h.open ~= b.key) and b.key or nil
      ctx.refresh()
    end
    h.pill[i] = p
  end
  h.lrow = {}
  for i = 1, LIST_N do
    local r = WashBtn(h, IW - 8, 20, 11)
    r.fs:SetPoint("LEFT", r, "LEFT", 6, 0)
    r.fs:SetWidth(IW - 20)
    Wrap2(r.fs)
    r.fn = function(b) if b.act then b.act() ctx.setDirty() end end
    h.lrow[i] = r
  end

  -- 아래 버튼 세 개
  local bw = math.floor((IW - 12) / 3)
  h.bGuide = ActBtn(h, "", "primary", bw, 26)
  h.bSkip = ActBtn(h, "건너뛰기", "secondary", bw, 26)
  h.bRef = ActBtn(h, "퀘스트 갱신", "secondary", bw, 26)
  h.bGuide.fn = function() ctx.toggleGuide() end
  h.bSkip.fn = function() ctx.skipStep() end
  h.bSkip.tip = function(b)
    if not GameTooltip then return end
    GameTooltip:SetOwner(b, "ANCHOR_TOP")
    GameTooltip:AddLine("지금 단계 건너뛰기")
    GameTooltip:AddLine("퀘스트는 그대로 두고 안내만 다음으로 넘깁니다.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end
  h.bRef.fn = function() ctx.refreshQuests() end
  h.bRef.tip = function(b)
    if not GameTooltip then return end
    GameTooltip:SetOwner(b, "ANCHOR_TOP")
    GameTooltip:AddLine("퀘스트 갱신")
    GameTooltip:AddLine("지금 있는 지역을 기준으로 안내를 처음부터 다시 계산합니다.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end

  f.kqgHud = h
  K.HudApplyBg(f)
  return h
end

-- ≡ 메뉴 -------------------------------------------------------------------------

local function MenuItems(f, ctx)
  local db = ctx.db()
  local items = {
    { "퀘스트 목록 · 찾기", function() if K.QuestSearch then K.QuestSearch.Open(nil, "guide") end end },   -- (0.73.0)
    { "던전 퀘스트", function() if K.DungeonCommand then K.DungeonCommand("") end end },
    { "추천 장비 습득 퀘스트", function() if K.ToggleGear then K.ToggleGear() end end },
    { "파티", function() if K.ToggleParty then K.ToggleParty() end end },
    { "추천 퀘스트 관리", function() if K.RecommendToggle then K.RecommendToggle() end end },
    { "퀘스트 정리", function() if K.CleanupOpen then K.CleanupOpen() end end },
    { "건너뛰기 되돌리기", function() ctx.undo() ctx.setDirty() end },
    false,
    { "자세히 보기 (예전 화면)", function()
      db.view = "full"
      ctx.setDirty()
      ctx.refresh()
    end },
    { "투명도 " .. (db.transp or 0) .. "%  (누르면 바꿈)", function()
      local t = ((db.transp or 0) + 20)
      if t > 60 then t = 0 end
      db.transp = t
      if f.slider then pcall(f.slider.SetValue, f.slider, t) end
      ctx.applyBg()
      K.HudApplyBg(f)
    end, true },
  }
  local n = ctx.bugCount()
  if n > 0 then items[#items + 1] = { "버그 리포트 (" .. n .. ")", function() ctx.report() end, false, INK.bad } end
  return items
end

function K.HudMenu(f, anchor)
  local h = f and f.kqgHud
  if not h then return end
  local ctx = h.ctx
  local m = h.menu
  if m and m:IsShown() then m:Hide() return end
  if not m then
    m = CreateFrame("Frame", nil, h)
    pcall(m.SetFrameStrata, m, "DIALOG")
    m:SetWidth(196)
    m.bg = m:CreateTexture(nil, "BACKGROUND")
    m.bg:SetAllPoints(m)
    Solid(m.bg, T.lineStrong, 1)
    m.in_ = m:CreateTexture(nil, "BORDER")
    m.in_:SetPoint("TOPLEFT", m, "TOPLEFT", 1, -1)
    m.in_:SetPoint("BOTTOMRIGHT", m, "BOTTOMRIGHT", -1, 1)
    Solid(m.in_, T.bg1, 1)
    m.btn, m.sep = {}, {}
    h.menu = m
  end
  local items = MenuItems(f, ctx)
  local y, bi, si = -4, 0, 0
  for _, b in ipairs(m.btn) do b:Hide() end
  for _, s in ipairs(m.sep) do s:Hide() end
  for _, it in ipairs(items) do
    if it then
      bi = bi + 1
      local b = m.btn[bi]
      if not b then
        b = WashBtn(m, 188, 24, 12)
        b.fs:SetPoint("LEFT", b, "LEFT", 8, 0)
        b.fs:SetWidth(174)
        NoWrap(b.fs)
        m.btn[bi] = b
      end
      b.fs:SetText(it[1])
      local c = it[4] or INK.text
      b.fs:SetTextColor(c[1], c[2], c[3])
      local act, keep = it[2], it[3]
      b.fn = function()
        if not keep then m:Hide() end
        pcall(act)
        if keep and m:IsShown() then m:Hide() K.HudMenu(f, anchor) end
      end
      At(b, m, 4, y)
      y = y - 24
    else
      si = si + 1
      local s = m.sep[si]
      if not s then
        s = m:CreateTexture(nil, "ARTWORK")
        s:SetHeight(1)
        s:SetWidth(180)
        Solid(s, T.line, 1)
        m.sep[si] = s
      end
      At(s, m, 8, y - 4)
      y = y - 9
    end
  end
  m:SetHeight(-y + 4)
  m:ClearAllPoints()
  m:SetPoint("TOPRIGHT", anchor or h, "BOTTOMRIGHT", 0, -4)
  m:Show()
end

-- 바탕 진하기 (투명도 설정을 따름) ---------------------------------------------------

function K.HudApplyBg(f)
  local h = f and f.kqgHud
  if not h then return end
  local db = h.ctx.db()
  local a = 1 - (db.transp or 0) / 100
  h.head:Alpha(a)
  for _, pn in pairs(h.panels) do pn:Alpha(a) end
end

-- 예전 화면 조각 숨기기 / 되살리기 --------------------------------------------------

local function TakeOld(h, ...)
  for i = 1, select("#", ...) do
    local o = select(i, ...)
    if o and o ~= h and o.IsShown and o:IsShown() then
      h.saved[o] = true
      o:Hide()
    end
  end
end

function K.HudActive(f)
  local h = f and f.kqgHud
  return (h and h.active) and true or false
end

-- 간단 보기를 끝내고 예전 화면 조각을 되살립니다. 실제로 끝냈으면 true
function K.HudLeave(f)
  local h = f and f.kqgHud
  if not (h and h.active) then return false end
  h.active = false
  if h.menu then h.menu:Hide() end
  h:Hide()
  for o in pairs(h.saved) do pcall(o.Show, o) end
  h.saved = {}
  f:SetWidth(FULL_W)
  return true
end

-- 글 만들기 -----------------------------------------------------------------------

local SEP = Col(INK.off, "  ·  ")

local function TitleText(ctx, g)
  local k = KIND[g.kind] or KIND.travel
  local name
  if g.title then
    name = g.title
  else
    local qs = g.quests or {}
    name = qs[1] and ctx.qname(qs[1]) or "?"
    if #qs > 1 then name = name .. Col(INK.off, " 외 " .. (#qs - 1) .. "개") end
  end
  local t = Col(k[2], k[1]) .. "  " .. name
  if g.chain then t = t .. "  " .. Col(INK.blue, "연계") end
  if g.prepick then t = t .. "  " .. Col(INK.good, "미리 받기") end
  if g.planned then t = t .. "  " .. Col(INK.off, "수락 후") end
  if g.need and g.need ~= "" then t = t .. "  " .. Col(INK.blue, "필요: " .. g.need) end
  return t
end

local function EtaText(sec)
  if sec >= 90 then return string.format("약 %d분", math.floor(sec / 60 + 0.5)) end
  return string.format("약 %d초", math.floor(sec + 0.5))
end

local function WhereText(ctx, g)
  if g.where then return Col(INK.label, g.where) end
  local loc = g.loc or {}
  local nm = loc[6]
  if not nm or nm == "" then nm = "목표 지역" end
  local parts = { Col(INK.label, nm) }
  if loc[4] and loc[5] then parts[#parts + 1] = Col(INK.off, string.format("%.0f, %.0f", loc[4], loc[5])) end
  local cm = ctx.curMap()
  if g.map and g.map ~= cm then
    parts[#parts + 1] = Col(INK.warn, ctx.mapname(g.map) .. " 이동 필요")
  elseif g.dist then
    parts[#parts + 1] = Col(INK.off, math.floor(g.dist) .. "야드")
  end
  local eta = ctx.eta(g)
  if type(eta) == "number" then parts[#parts + 1] = Col(INK.off, EtaText(eta)) end
  return table.concat(parts, SEP)
end

local function RightText(ctx, g)
  if g.map and g.map ~= ctx.curMap() then return ctx.mapname(g.map) end
  if g.dist then return math.floor(g.dist) .. "야드" end
  return ""
end

-- 받은 퀘스트의 목표 (게임 퀘스트 목록에서 읽음)
-- (0.55.0) KQG.ObjLines(ObjState.lua)가 있으면 목표마다 끝냄(✓)·지금 안내(▶)·남은 목표(·)을 붙이고,
--   읽기에 실패해 마지막 확인 상태를 쓰는 중이면 첫 줄에 "확인 필요"를 붙입니다.
local function ObjLinesOf(qid, g, out)
  if not (qid and K.ObjLines) then return false end
  local ok, lines, unsure = pcall(K.ObjLines, qid)
  if not ok or type(lines) ~= "table" or #lines == 0 then return false end
  local all = rawget(_G, "KQG_OBJ")
  local rows = type(all) == "table" and all[qid] or nil
  local loc, first = g.loc or {}, #out
  local cur
  for j, d in ipairs(lines) do
    local o = rows and d.row and rows[d.row]
    if not d.done and o and loc[6] ~= nil and (o[2] == loc[6] or (o[4] == loc[4] and o[5] == loc[5])) then cur = j break end
  end
  for j, d in ipairs(lines) do
    if #out >= OBJ_N then break end
    local mark
    if d.done then mark = "|cff8cd98c✓|r "
    elseif j == cur then mark = "|cfff2b851▶|r "
    else mark = "· " end
    local r
    if d.done then r = 1
    elseif d.have and d.need and d.need > 0 then r = math.min(1, d.have / d.need)
    else r = 0 end
    local name = tostring(d.name or "")
    if unsure and #out == first then name = name .. Col(INK.warn, " (확인 필요)") end
    out[#out + 1] = { name = mark .. name, have = d.have, need = d.need, r = r }
  end
  return true
end

local function Objectives(g)
  local out = {}
  if g.kind ~= "doing" then return out end
  for qi = 1, math.min(2, #(g.quests or {})) do
    local ok, objs = false, nil
    if not ObjLinesOf(g.quests[qi], g, out) and C_QuestLog and C_QuestLog.GetQuestObjectives then
      ok, objs = pcall(C_QuestLog.GetQuestObjectives, g.quests[qi])
    end
    if ok and type(objs) == "table" then
      for _, ob in ipairs(objs) do
        local txt = ob.text
        if type(txt) == "string" and txt ~= "" and #out < OBJ_N then
          local have, need = ob.numFulfilled, ob.numRequired
          if type(have) ~= "number" or type(need) ~= "number" then
            local a, b = txt:match("(%d+)%s*/%s*(%d+)")
            have, need = tonumber(a), tonumber(b)
          end
          local name = txt:gsub(":?%s*%d+%s*/%s*%d+%s*$", ""):gsub("^%s*%d+%s*/%s*%d+%s*", "")
          if name == "" then name = txt end
          local r
          if ob.finished then r = 1
          elseif have and need and need > 0 then r = math.min(1, have / need)
          else r = 0 end
          out[#out + 1] = { name = name, have = have, need = need, r = r }
        end
      end
    end
  end
  return out
end

local function EvalDot(ctx, ev)
  local lv = ev.level
  if lv == "nodata" or lv == "none" then return INK.off end
  local av = ev.avg
  local plv = UnitLevel and UnitLevel("player") or 0
  if av and plv > 0 and av > plv + 4 then return INK.bad end
  if av and plv > 0 and av < plv - 6 then return INK.warn end
  if lv == "low" then return INK.warn end
  return INK.good
end

-- 그리기 --------------------------------------------------------------------------

Render = function(f, ctx)
  local h = f.kqgHud or Build(f, ctx)
  h.ctx = ctx
  local db = ctx.db()
  local min = db.min and true or false
  if not h.active then
    h.active = true
    h.saved = {}
    f:SetWidth(W)
  end
  TakeOld(h, f:GetChildren())
  TakeOld(h, f:GetRegions())
  h:Show()

  local steps = ctx.steps()
  local cm = ctx.curMap()
  local ix = PAD + 10

  -- 머리
  K.HeadLogo(h.head)
  h.min.fs:SetText(min and "+" or "-")
  local nb = ctx.bugCount()
  if nb > 0 then
    h.bug.fs:SetText("오류 " .. nb)
    h.bug:Show()
  else
    h.bug:Hide()
  end
  local y = -38 - 10

  -- 지역 카드: 지역·평가, 파티, 경험치, 이동 안내
  if not min then
    local top = y
    y = y - 9
    local zt = cm and ctx.mapname(cm) or "알 수 없음"
    local am = ctx.anchorMap()
    local long = am and cm and am ~= cm
    if long then zt = zt .. Col(INK.off, "  기준 " .. ctx.mapname(am)) end
    h.zone:SetText(zt)
    local ev = ctx.eval()
    h.eval:SetText(Col(EvalDot(ctx, ev), "●") .. " " .. tostring(ev.text or ""))
    -- 한 줄에 둘 다 안 들어가면 평가는 아래 줄로(글이 잘리지 않게)
    local zw, ew = FreeW(h.zone, 120), FreeW(h.eval, 122)
    long = zw + ew + 8 > IW - 20
    h.zone:SetWidth(long and (IW - 20) or zw)
    At(h.zone, h, ix, y)
    if long then y = y - 17 end
    h.eval:SetWidth(long and (IW - 20) or ew)
    h.eval:SetJustifyH(long and "LEFT" or "RIGHT")
    At(h.eval, h, long and ix or (ix + IW - 20 - ew), y)
    y = y - 17
    local pn = K.PartyNote and K.PartyNote()
    if type(pn) == "string" and pn ~= "" then
      h.party:SetText(pn)
      At(h.party, h, ix, y)
      y = y - TextH(h.party) - 4
    else
      h.party:Hide()
    end
    local okX, xn = pcall(function() return K.XPNote and K.XPNote() end)
    if okX and type(xn) == "string" then
      h.xp:SetText(xn)
      At(h.xp, h, ix, y)
      y = y - TextH(h.xp) - 4
    else
      h.xp:Hide()
    end
    local lz, lv = ctx.levelZone(), ev.level
    local t1, t2
    -- (0.97.0) 레벨링 엔진 추천이 있으면 그 두 줄을 먼저 (없거나 꺼지면 예전 문구)
    local lc, ls = nil, false
    if K.LevelNote then
      local a, b, c, d = K.LevelNote()
      if a then t1, t2, ls, lc = a, b or "", c and true or false, d end
    end
    if t1 then
      -- 위에서 채움
    elseif lz then
      t1, t2 = "→ " .. ctx.mapname(lz) .. "(으)로 이동 추천", "이 지역의 적정 레벨 퀘스트가 부족합니다"
    elseif lv == "low" then
      t1, t2 = "이 지역 퀘스트가 적습니다", "더 나은 이동 지역은 아직 찾지 못했습니다"
    elseif lv == "nodata" then
      t1, t2 = Col(INK.off, "이 지역 퀘스트 자료가 없습니다"), "퀘스트가 없다는 뜻은 아닙니다"
    end
    if t1 then
      y = y - 3
      local ink = (lc == "go") and T.accentText or INK.warn
      S.Ink(h.bn1, ink)
      Solid(h.bnBar, (lc == "go") and T.accent or INK.warn, 1)
      h.bn1:SetWidth(ls and (IW - 30 - 74) or (IW - 30))
      h.bn1:SetText(t1)
      h.bn2:SetText(t2)
      At(h.bn1, h, ix + 10, y)
      if ls then
        h.bstay:ClearAllPoints()
        h.bstay:SetPoint("TOPRIGHT", h, "TOPLEFT", ix + IW - 20, y + 2)
        h.bstay:Show()
      else
        h.bstay:Hide()
      end
      local bh = TextH(h.bn1) + 2
      At(h.bn2, h, ix + 10, y - bh)
      bh = bh + TextH(h.bn2)
      h.bnBar:ClearAllPoints()
      h.bnBar:SetPoint("TOPLEFT", h, "TOPLEFT", ix, y)
      h.bnBar:SetHeight(bh)
      h.bnBar:Show()
      y = y - bh - 4
    else
      h.bn1:Hide() h.bn2:Hide() h.bnBar:Hide() h.bstay:Hide()
    end
    y = y - 5
    h.panels.info:Place(PAD, top, IW, top - y)
    y = y - 8
  else
    h.panels.info:Hide()
    h.zone:Hide() h.eval:Hide() h.party:Hide() h.xp:Hide() h.bn1:Hide() h.bn2:Hide() h.bnBar:Hide() h.bstay:Hide()
  end

  -- (0.63.0) 직업 퀘스트 띠: 지금 할 일 카드 바로 위 한 줄 (ClassQuest.lua, 오류가 나도 창은 그대로)
  local clsTop = nil
  if not min and K.Class then
    local okC, it = pcall(K.Class.Top)
    if okC and it then clsTop = it end
  end
  if clsTop then
    local CI = K.Class.INK
    local okW, wt = pcall(K.Class.Where, clsTop)
    h.cls.qid = clsTop.id
    h.cls.fs:SetText(Col(CI, "직업") .. "  " .. ctx.qname(clsTop.id) .. Col(INK.off, "  " .. (K.Class.LABEL[clsTop.state] or "")
      .. ((okW and wt and clsTop.state ~= "ready" and clsTop.state ~= "doing") and (" · " .. wt) or "")))
    SetWash(h.cls, CI, 0.10, 0.20)
    local ch = math.max(22, math.ceil(TextH(h.cls.fs)) + 8)
    h.cls:SetHeight(ch)
    At(h.cls, h, PAD, y)
    y = y - ch - 8
  else
    h.cls.qid = nil
    h.cls:Hide()
  end

  -- 지금 할 일 카드
  local top = y
  y = y - 9
  h.cap:SetText("지금 할 일" .. (db.guideOff and Col(INK.warn, "  ·  안내 꺼짐") or ""))
  At(h.cap, h, ix, y)
  local capY = y
  y = y - TextH(h.cap) - 8
  local g = steps[1]
  if g and not min and K.ActiveCommand then
    local on = not (db.activeHold == false)
    local shown = on and K.ActiveShown and K.ActiveShown(g)
    h.hold.fs:SetText(shown and "고정 중" or (on and "고정 켬" or "고정 끔"))
    local c = shown and T.accentText or INK.off
    h.hold.fs:SetTextColor(c[1], c[2], c[3])
    h.hold:ClearAllPoints()
    h.hold:SetPoint("TOPRIGHT", h, "TOPLEFT", ix + IW - 20, capY + 2)
    h.hold:Show()
  else
    h.hold:Hide()
  end
  local objs = {}
  if g then
    h.ctitle:SetText(TitleText(ctx, g))
    h.cwhere:SetText(WhereText(ctx, g))
    objs = Objectives(g)
  else
    local t1, t2
    if #ctx.progress() > 0 then t1, t2 = "진행 중인 퀘스트를 하세요", "목표를 달성하면 제출 단계가 나옵니다"
    elseif #ctx.suggestions() > 0 then t1, t2 = "이 지역에서 할 퀘스트가 없습니다", "레벨에 맞는 다른 지역을 추천합니다"
    else t1, t2 = "할 수 있는 퀘스트가 없습니다", "레벨과 지역을 확인하세요" end
    h.ctitle:SetText(t1)
    h.cwhere:SetText(t2)
  end
  At(h.ctitle, h, ix, y)
  y = y - TextH(h.ctitle) - 5
  At(h.cwhere, h, ix, y)
  y = y - TextH(h.cwhere) - 6
  -- (0.96.0) 바뀐 이유 (최근 30초) · [되돌리기] (자동 변경 뒤 10초)
  local rt, ru = nil, false
  if g and not min and K.CommitNote then
    local okR, a, b = pcall(K.CommitNote)
    if okR then rt, ru = a, b end
  end
  if rt then
    h.creason:SetWidth(ru and (IW - 20 - 70) or (IW - 20))
    h.creason:SetText(rt)
    At(h.creason, h, ix, y)
    if ru then
      h.cundo:ClearAllPoints()
      h.cundo:SetPoint("TOPRIGHT", h, "TOPLEFT", ix + IW - 20, y + 2)
      h.cundo:Show()
    else
      h.cundo:Hide()
    end
    y = y - math.max(TextH(h.creason), ru and 16 or 0) - 6
  else
    h.creason:Hide()
    h.cundo:Hide()
  end
  for i = 1, OBJ_N do
    local o, d = h.orow[i], objs[i]
    if d then
      local c = d.r >= 1 and INK.good or T.accent
      o.text:SetText(d.name)
      o.text:SetTextColor(d.r >= 1 and INK.off[1] or INK.text[1], d.r >= 1 and INK.off[2] or INK.text[2], d.r >= 1 and INK.off[3] or INK.text[3])
      o.cnt:SetText((d.have and d.need) and (d.have .. " / " .. d.need) or (d.r >= 1 and "완료" or ""))
      S.Ink(o.cnt, d.r >= 1 and INK.good or INK.text)
      At(o.text, h, ix, y)
      At(o.cnt, h, ix + IW - 20 - 54, y)
      y = y - TextH(o.text) - 3
      At(o.track, h, ix, y)
      local fw = math.floor((IW - 20) * d.r + 0.5)
      if fw >= 1 then
        o.fill:SetWidth(fw)
        Solid(o.fill, c, 1)
        At(o.fill, h, ix, y)
      else
        o.fill:Hide()
      end
      y = y - 3 - 6
    else
      o.text:Hide() o.cnt:Hide() o.track:Hide() o.fill:Hide()
    end
  end
  local info = {}
  if g and not min then
    local cb = ctx.chain(g)
    if cb then info[#info + 1] = cb end
    local nl = (g.kind ~= "travel") and ctx.nextLine(g) or nil
    if nl then info[#info + 1] = nl end
  end
  if g then
    for _, id in ipairs(g.quests or {}) do
      if ctx.elite(id) then info[#info + 1] = Col(INK.bad, "정예 퀘스트 · 파티 진행 권장") break end
    end
  end
  if #info > 0 then
    h.cinfo:SetText(table.concat(info, "\n"))
    At(h.cinfo, h, ix, y)
    y = y - TextH(h.cinfo) - 6
  else
    h.cinfo:Hide()
  end
  y = y - 4
  h.panels.card:Place(PAD, top, IW, top - y)
  y = y - 8

  -- 다음
  local nn, ntop = 0, y
  for i = 1, NEXT_N do
    local r, st = h.nrow[i], (not min) and steps[i + 1] or nil
    if st then
      if nn == 0 then
        y = y - 9
        At(h.ncap, h, ix, y)
        y = y - TextH(h.ncap) - 4
      end
      nn = nn + 1
      r.step = st
      r.fs:SetText(TitleText(ctx, st))
      r.right:SetText(RightText(ctx, st))
      local rw = math.min(120, FreeW(r.right, 64))
      r.right:SetWidth(rw)
      r.fs:SetWidth(IW - 8 - 12 - rw - 8)
      local rh = math.max(22, math.ceil(TextH(r.fs)) + 8)
      r:SetHeight(rh)
      At(r, h, PAD + 4, y)
      y = y - rh
    else
      r.step = nil
      r:Hide()
    end
  end
  if nn == 0 then
    h.ncap:Hide()
    h.panels.next:Hide()
  else
    y = y - 5
    h.panels.next:Place(PAD, ntop, IW, ntop - y)
    y = y - 8
  end

  -- 알약과 펼친 목록
  local lists = { ready = {}, def = {}, lock = {}, class = {} }
  if not min then
    local okR, groups = false, nil
    if K.ReadyList then okR, groups = pcall(K.ReadyList) end
    if okR and type(groups) == "table" then
      for _, gr in ipairs(groups) do
        for _, it in ipairs(gr.items or {}) do
          local qid = it.qid
          local npc = (it.npc and it.npc ~= "") and it.npc or "제출 NPC 위치 모름"
          lists.ready[#lists.ready + 1] = { ctx.qname(qid) .. Col(INK.off, "  " .. npc),
            function() if K.RouteQuest then K.RouteQuest(qid) end end }
        end
      end
    end
    for _, qid in ipairs(ctx.deferred()) do
      -- (0.50.0) 따로 받은 퀘스트(Flow.lua)는 "따로 받음" 꼬리표. 누르면 동선에 넣음
      local extra = K.IsExtra and K.IsExtra(qid)
      lists.def[#lists.def + 1] = { ctx.qname(qid) .. Col(INK.off, "  Lv" .. tostring(ctx.level(qid) or "?"))
        .. (extra and Col(INK.warn, "  따로 받음") or "")
        .. (ctx.elite(qid) and Col(INK.bad, "  정예") or ""), function() ctx.forceDeferred(qid) end }
    end
    for _, L in ipairs(ctx.locked()) do
      lists.lock[#lists.lock + 1] = { ctx.qname(L.quest) .. Col(INK.off, "  먼저 " .. ctx.qname(L.first)),
        function() ctx.goPrereq(L) end }
    end
    -- (0.63.0) 직업 퀘스트 (건너뛴 것은 /kqg 직업 목록에만)
    if K.Class then
      local okL, cl = pcall(K.Class.List)
      if okL and type(cl) == "table" then
        for _, it in ipairs(cl) do
          if it.state ~= "skip" then
            local qid = it.id
            local okW, wt = pcall(K.Class.Where, it)
            lists.class[#lists.class + 1] = { ctx.qname(qid) .. Col(INK.off, "  " .. (K.Class.LABEL[it.state] or "")
              .. ((okW and wt and it.state ~= "ready" and it.state ~= "doing") and (" · " .. wt) or "")),
              function() K.Class.Guide(qid) end }
          end
        end
      end
    end
  end
  local PILL = { ready = { "완료 가능", INK.good }, def = { "보류", INK.warn }, lock = { "선행", INK.blue },
    class = { "직업", (K.Class and K.Class.INK) or INK.warn } }
  local px, anyPill = PAD, false
  if h.open and #lists[h.open] == 0 then h.open = nil end
  for _, p in ipairs(h.pill) do
    local n = #lists[p.key]
    if n > 0 then
      local def = PILL[p.key]
      local on = (h.open == p.key)
      p.fs:SetText(Col(def[2], def[1]) .. "  " .. n .. (on and "  ▲" or ""))
      local pw = TextW(p.fs, 70) + 20
      p:SetWidth(pw)
      SetWash(p, on and T.accentTint or T.bg3, 1, 0.75)
      p.edge:Color(on and T.accentDeep or T.lineStrong, 1)
      -- (0.63.0) 알약이 넷이 되어 창 너비를 넘으면 다음 줄로
      if anyPill and px + pw > PAD + IW then px = PAD y = y - 22 - 4 end
      At(p, h, px, y)
      px = px + pw + 6
      anyPill = true
    else
      p:Hide()
    end
  end
  if anyPill then y = y - 22 - 8 end
  local list = h.open and lists[h.open] or {}
  local ltop = y
  if #list > 0 then y = y - 4 end
  for i = 1, LIST_N do
    local r, it = h.lrow[i], list[i]
    if it then
      r.fs:SetText(it[1])
      r.act = it[2]
      local rh = math.max(20, math.ceil(TextH(r.fs)) + 7)
      r:SetHeight(rh)
      At(r, h, PAD + 4, y)
      y = y - rh
    else
      r.act = nil
      r:Hide()
    end
  end
  if #list > 0 then
    y = y - 4
    h.panels.list:Place(PAD, ltop, IW, ltop - y)
    y = y - 8
  else
    h.panels.list:Hide()
  end

  -- 아래 버튼
  h.bGuide.fs:SetText(db.guideOff and "안내 시작" or "안내 정지")
  local bw = math.floor((IW - 12) / 3)
  At(h.bGuide, h, PAD, y)
  At(h.bSkip, h, PAD + bw + 6, y)
  At(h.bRef, h, PAD + (bw + 6) * 2, y)
  y = y - 26 - 12

  f:SetHeight(-y)
end

function K.HudRender(f, ctx)
  if not (f and ctx) then return end
  Render(f, ctx)
end
