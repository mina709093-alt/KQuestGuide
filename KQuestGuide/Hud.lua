-- (0.41.0) 간단 보기: 안내 창(KQGFrame) 위에 새로 그리는 깔끔한 화면
--   * DaylightUI의 디자인 말투(어두운 바탕, 얇은 그라데이션 선, 색으로 구분한 글씨, 얇은 진행 막대)를 따릅니다.
--     DaylightUI 파일은 가져다 쓰지 않습니다. 설치되어 있으면 강조색만 DaylightUI.Style.Accent()로 읽습니다.
--   * 예전 화면은 "자세히 보기"로 그대로 남습니다 (db.view = "full", /kqg 보기 자세히).
--   * KQuestGuide.lua의 Refresh가 Guide.Hud(값과 동작을 묶은 표)를 넘겨 K.HudRender를 부릅니다.
--     그 파일의 바깥 local을 늘리지 않기 위해 이 파일에 따로 둡니다.

local K = KQG
if type(K) ~= "table" then return end

local W, PAD = 300, 14
local IW = W - PAD * 2       -- 안쪽 너비 272
local FULL_W = 340           -- 자세히 보기 창 너비
local LIST_N, NEXT_N, OBJ_N = 6, 3, 4

-- 색과 도우미는 Skin.lua (KQG.Skin)
local S = K.Skin
if type(S) ~= "table" then return end
local INK, BG, BORDER, GRAD = S.INK, S.BG, S.BORDER, S.GRAD
local Accent, Solid, Grad = S.Accent, S.Solid, S.Grad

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

local function At(o, h, x, y)
  o:ClearAllPoints()
  o:SetPoint("TOPLEFT", h, "TOPLEFT", x, y)
  o:Show()
end

-- 글씨만 있는 작은 버튼 (≡, -, X)
local function GlyphBtn(parent, text, fn)
  local b = CreateFrame("Button", nil, parent)
  b:SetWidth(20)
  b:SetHeight(20)
  b.fs = NewFS(b, 14, true, INK.off, nil, "CENTER")
  b.fs:SetPoint("CENTER", b, "CENTER", 0, 0)
  b.fs:SetText(text)
  b.col = INK.off
  b:SetScript("OnEnter", function() b.fs:SetTextColor(INK.title[1], INK.title[2], INK.title[3]) end)
  b:SetScript("OnLeave", function() b.fs:SetTextColor(b.col[1], b.col[2], b.col[3]) end)
  b:SetScript("OnClick", function() fn(b) end)
  return b
end

-- 옅은 면이 깔린 버튼 (줄, 알약, 아래 버튼)
local function WashBtn(parent, w, hgt, size, bold)
  local b = CreateFrame("Button", nil, parent)
  b:SetWidth(w)
  b:SetHeight(hgt)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints(b)
  b.base, b.baseA, b.hoverA = { 1, 1, 1 }, 0, 0.06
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

-- 진행 수 색: 빨강 → 주황 → 초록
local function Mix(a, b, t)
  return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
end
local function RatioColor(r)
  if r >= 1 then return INK.good end
  if r < 0.5 then return Mix(INK.bad, INK.warn, r * 2) end
  return Mix(INK.warn, INK.good, (r - 0.5) * 2)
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

  h.bg = h:CreateTexture(nil, "BACKGROUND")
  h.bg:SetPoint("TOPLEFT", h, "TOPLEFT", 1, -1)
  h.bg:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT", -1, 1)
  h.edges = {}
  for _, def in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" },
    { "TOPLEFT", "BOTTOMLEFT", "w" }, { "TOPRIGHT", "BOTTOMRIGHT", "w" } }) do
    local t = h:CreateTexture(nil, "BORDER")
    t:SetPoint(def[1], h, def[1], 0, 0)
    t:SetPoint(def[2], h, def[2], 0, 0)
    if def[3] == "h" then t:SetHeight(1) else t:SetWidth(1) end
    h.edges[#h.edges + 1] = t
  end

  -- 머리: 제목, 오류 표시, ≡ 메뉴, 최소화, 닫기
  h.title = NewFS(h, 16, true, INK.title)
  h.title:SetText("퀘스트 길잡이")
  h.close = GlyphBtn(h, "X", function() f:Hide() end)
  h.close:SetPoint("TOPRIGHT", h, "TOPRIGHT", -8, -9)
  h.min = GlyphBtn(h, "-", function()
    local db = ctx.db()
    db.min = not db.min
    ctx.setDirty()
    ctx.refresh()
  end)
  h.min:SetPoint("RIGHT", h.close, "LEFT", -2, 0)
  h.menuBtn = GlyphBtn(h, "≡", function(b) K.HudMenu(f, b) end)
  h.menuBtn:SetPoint("RIGHT", h.min, "LEFT", -2, 0)
  h.bug = WashBtn(h, 56, 18, 11, true)
  h.bug.fs:SetPoint("CENTER", h.bug, "CENTER", 0, 0)
  h.bug.fs:SetJustifyH("CENTER")
  h.bug.fs:SetTextColor(1, 1, 1)
  SetWash(h.bug, INK.bad, 0.55, 0.8)
  h.bug:SetPoint("RIGHT", h.menuBtn, "LEFT", -6, 0)
  h.bug.fn = function() ctx.report() end
  h.g1 = h:CreateTexture(nil, "ARTWORK")
  h.g2 = h:CreateTexture(nil, "ARTWORK")
  for _, t in ipairs({ h.g1, h.g2 }) do t:SetHeight(2) t:SetWidth(IW / 2) end

  -- 지역 줄과 이동 안내
  h.zone = NoWrap(NewFS(h, 12, false, INK.label, 150))
  h.eval = NoWrap(NewFS(h, 11, false, INK.off, IW - 150, "RIGHT"))
  h.party = NewFS(h, 11, false, INK.off, IW)
  h.xp = NoWrap(NewFS(h, 11, false, INK.off, IW))   -- (0.66.0) 시간당 경험치·다음 레벨까지 (Journal.lua)
  h.bnBar = h:CreateTexture(nil, "ARTWORK")
  h.bnBar:SetWidth(2)
  h.bn1 = NewFS(h, 12, true, INK.warn, IW - 10)
  h.bn2 = NewFS(h, 11, false, INK.off, IW - 10)

  -- (0.63.0) 직업 퀘스트 띠 (ClassQuest.lua). 누르면 길 안내
  h.cls = WashBtn(h, IW, 20, 11)
  h.cls.fs:SetPoint("LEFT", h.cls, "LEFT", 6, 0)
  h.cls.fs:SetWidth(IW - 12)
  NoWrap(h.cls.fs)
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
  h.card = h:CreateTexture(nil, "BORDER")
  h.cap = NewFS(h, 10, false, INK.off, IW - 20)
  h.ctitle = NewFS(h, 15, true, INK.title, IW - 20)
  h.cwhere = NewFS(h, 11, false, INK.off, IW - 20)
  h.orow = {}
  for i = 1, OBJ_N do
    local o = {}
    o.text = NoWrap(NewFS(h, 11, false, INK.text, IW - 20 - 54))
    o.cnt = NoWrap(NewFS(h, 11, true, INK.text, 54, "RIGHT"))
    o.track = h:CreateTexture(nil, "ARTWORK")
    o.track:SetHeight(3)
    o.track:SetWidth(IW - 20)
    o.fill = h:CreateTexture(nil, "OVERLAY")
    o.fill:SetHeight(3)
    h.orow[i] = o
  end
  h.cinfo = NewFS(h, 11, false, INK.off, IW - 20)
  -- (0.56.0) 진행 고정 켜기·끄기 (Active.lua). 켜져 있으면 지금 퀘스트를 끝낼 때까지 안내
  h.hold = WashBtn(h, 58, 16, 10, true)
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
  h.ncap = NewFS(h, 10, false, INK.off, IW)
  h.ncap:SetText("다음")
  h.nrow = {}
  for i = 1, NEXT_N do
    local r = WashBtn(h, IW, 20, 12)
    r.fs:SetPoint("LEFT", r, "LEFT", 4, 0)
    r.fs:SetWidth(IW - 92)
    NoWrap(r.fs)
    r.right = NoWrap(NewFS(r, 11, false, INK.off, 84, "RIGHT"))
    r.right:SetPoint("RIGHT", r, "RIGHT", -4, 0)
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
    local p = WashBtn(h, 80, 20, 11, true)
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
    local r = WashBtn(h, IW, 18, 11)
    r.fs:SetPoint("LEFT", r, "LEFT", 8, 0)
    r.fs:SetWidth(IW - 12)
    NoWrap(r.fs)
    r.fn = function(b) if b.act then b.act() ctx.setDirty() end end
    h.lrow[i] = r
  end

  -- 아래 버튼 세 개
  local bw = math.floor((IW - 12) / 3)
  h.bGuide = WashBtn(h, bw, 24, 12, true)
  h.bSkip = WashBtn(h, bw, 24, 12)
  h.bRef = WashBtn(h, bw, 24, 12)
  for _, b in ipairs({ h.bGuide, h.bSkip, h.bRef }) do
    b.fs:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.fs:SetJustifyH("CENTER")
    SetWash(b, { 1, 1, 1 }, 0.05, 0.10)
  end
  h.bGuide.fn = function() ctx.toggleGuide() end
  h.bSkip.fs:SetText("건너뛰기")
  h.bSkip.fn = function() ctx.skipStep() end
  h.bSkip.tip = function(b)
    if not GameTooltip then return end
    GameTooltip:SetOwner(b, "ANCHOR_TOP")
    GameTooltip:AddLine("지금 단계 건너뛰기")
    GameTooltip:AddLine("퀘스트는 그대로 두고 안내만 다음으로 넘깁니다.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end
  h.bRef.fs:SetText("퀘스트 갱신")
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
    m:SetWidth(180)
    m.bg = m:CreateTexture(nil, "BACKGROUND")
    m.bg:SetAllPoints(m)
    Solid(m.bg, BORDER, 1)
    m.in_ = m:CreateTexture(nil, "BORDER")
    m.in_:SetPoint("TOPLEFT", m, "TOPLEFT", 1, -1)
    m.in_:SetPoint("BOTTOMRIGHT", m, "BOTTOMRIGHT", -1, 1)
    Solid(m.in_, { 0.11, 0.11, 0.125 }, 0.98)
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
        b = WashBtn(m, 172, 20, 12)
        b.fs:SetPoint("LEFT", b, "LEFT", 8, 0)
        b.fs:SetWidth(160)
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
      y = y - 20
    else
      si = si + 1
      local s = m.sep[si]
      if not s then
        s = m:CreateTexture(nil, "ARTWORK")
        s:SetHeight(1)
        s:SetWidth(164)
        Solid(s, INK.off, 0.35)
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
  Solid(h.bg, BG, 0.95 * a)
  for _, e in ipairs(h.edges) do Solid(e, BORDER, a) end
  Grad(h.g1, GRAD[1], GRAD[2], a)
  Grad(h.g2, GRAD[2], GRAD[3], a)
  Solid(h.card, { 1, 1, 1 }, 0.035 * a + 0.01)
  Solid(h.bnBar, INK.warn, a)
  local ac = Accent()
  SetWash(h.bGuide, ac, 0.28, 0.42)
  for _, o in ipairs(h.orow) do Solid(o.track, { 1, 1, 1 }, 0.08) end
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
  local y = -12

  -- 머리
  At(h.title, h, PAD, y)
  h.min.fs:SetText(min and "+" or "-")
  local nb = ctx.bugCount()
  if nb > 0 then
    h.bug.fs:SetText("오류 " .. nb)
    h.bug:Show()
  else
    h.bug:Hide()
  end
  y = y - 26
  h.g1:ClearAllPoints()
  h.g1:SetPoint("TOPLEFT", h, "TOPLEFT", PAD, y)
  h.g2:ClearAllPoints()
  h.g2:SetPoint("TOPLEFT", h, "TOPLEFT", PAD + IW / 2, y)
  y = y - 2 - 10

  -- 지역 줄 / 이동 안내
  if not min then
    local zt = cm and ctx.mapname(cm) or "알 수 없음"
    local am = ctx.anchorMap()
    if am and cm and am ~= cm then zt = zt .. Col(INK.off, "  기준 " .. ctx.mapname(am)) end
    h.zone:SetText(zt)
    At(h.zone, h, PAD, y)
    local ev = ctx.eval()
    h.eval:SetText(Col(EvalDot(ctx, ev), "●") .. " " .. tostring(ev.text or ""))
    At(h.eval, h, PAD + 150, y)
    y = y - 18
    local pn = K.PartyNote and K.PartyNote()
    if type(pn) == "string" and pn ~= "" then
      h.party:SetText(pn)
      At(h.party, h, PAD, y)
      y = y - TextH(h.party) - 4
    else
      h.party:Hide()
    end
    local okX, xn = pcall(function() return K.XPNote and K.XPNote() end)
    if okX and type(xn) == "string" then
      h.xp:SetText(xn)
      At(h.xp, h, PAD, y)
      y = y - 16
    else
      h.xp:Hide()
    end
    local lz, lv = ctx.levelZone(), ev.level
    local t1, t2
    if lz then
      t1, t2 = "→ " .. ctx.mapname(lz) .. "(으)로 이동 추천", "이 지역의 적정 레벨 퀘스트가 부족합니다"
    elseif lv == "low" then
      t1, t2 = "이 지역 퀘스트가 적습니다", "더 나은 이동 지역은 아직 찾지 못했습니다"
    elseif lv == "nodata" then
      t1, t2 = Col(INK.off, "이 지역 퀘스트 자료가 없습니다"), "퀘스트가 없다는 뜻은 아닙니다"
    end
    if t1 then
      y = y - 2
      h.bn1:SetText(t1)
      h.bn2:SetText(t2)
      At(h.bn1, h, PAD + 10, y)
      local bh = TextH(h.bn1) + 2
      At(h.bn2, h, PAD + 10, y - bh)
      bh = bh + TextH(h.bn2)
      h.bnBar:ClearAllPoints()
      h.bnBar:SetPoint("TOPLEFT", h, "TOPLEFT", PAD, y)
      h.bnBar:SetHeight(bh)
      h.bnBar:Show()
      y = y - bh - 10
    else
      h.bn1:Hide() h.bn2:Hide() h.bnBar:Hide()
    end
  else
    h.zone:Hide() h.eval:Hide() h.party:Hide() h.xp:Hide() h.bn1:Hide() h.bn2:Hide() h.bnBar:Hide()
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
    At(h.cls, h, PAD, y)
    y = y - 20 - 6
  else
    h.cls.qid = nil
    h.cls:Hide()
  end

  -- 지금 할 일 카드
  local top = y
  local ix = PAD + 10
  y = y - 8
  h.cap:SetText("지금 할 일" .. (db.guideOff and Col(INK.warn, "  ·  안내 꺼짐") or ""))
  At(h.cap, h, ix, y)
  local capY = y
  y = y - TextH(h.cap) - 4
  local g = steps[1]
  if g and not min and K.ActiveCommand then
    local on = not (db.activeHold == false)
    local shown = on and K.ActiveShown and K.ActiveShown(g)
    h.hold.fs:SetText(shown and "고정 중" or (on and "고정 켬" or "고정 끔"))
    local c = shown and INK.warn or INK.off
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
  y = y - TextH(h.ctitle) - 3
  At(h.cwhere, h, ix, y)
  y = y - TextH(h.cwhere) - 6
  for i = 1, OBJ_N do
    local o, d = h.orow[i], objs[i]
    if d then
      local c = RatioColor(d.r)
      o.text:SetText(d.name)
      o.text:SetTextColor(d.r >= 1 and INK.off[1] or INK.text[1], d.r >= 1 and INK.off[2] or INK.text[2], d.r >= 1 and INK.off[3] or INK.text[3])
      o.cnt:SetText((d.have and d.need) and (d.have .. " / " .. d.need) or (d.r >= 1 and "완료" or ""))
      o.cnt:SetTextColor(c[1], c[2], c[3])
      At(o.text, h, ix, y)
      At(o.cnt, h, ix + IW - 20 - 54, y)
      y = y - 14
      At(o.track, h, ix, y)
      local fw = math.floor((IW - 20) * d.r + 0.5)
      if fw >= 1 then
        o.fill:SetWidth(fw)
        Solid(o.fill, c, 0.9)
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
  h.card:ClearAllPoints()
  h.card:SetPoint("TOPLEFT", h, "TOPLEFT", PAD, top)
  h.card:SetPoint("TOPRIGHT", h, "TOPRIGHT", -PAD, top)
  h.card:SetHeight(top - y)
  h.card:Show()
  y = y - 12

  -- 다음
  local nn = 0
  for i = 1, NEXT_N do
    local r, st = h.nrow[i], (not min) and steps[i + 1] or nil
    if st then
      if nn == 0 then
        At(h.ncap, h, PAD, y)
        y = y - TextH(h.ncap) - 3
      end
      nn = nn + 1
      r.step = st
      r.fs:SetText(TitleText(ctx, st))
      r.right:SetText(RightText(ctx, st))
      At(r, h, PAD, y)
      y = y - 20
    else
      r.step = nil
      r:Hide()
    end
  end
  if nn == 0 then h.ncap:Hide() else y = y - 8 end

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
      SetWash(p, on and def[2] or { 1, 1, 1 }, on and 0.18 or 0.05, on and 0.26 or 0.10)
      -- (0.63.0) 알약이 넷이 되어 창 너비를 넘으면 다음 줄로
      if anyPill and px + pw > PAD + IW then px = PAD y = y - 20 - 4 end
      At(p, h, px, y)
      px = px + pw + 6
      anyPill = true
    else
      p:Hide()
    end
  end
  if anyPill then y = y - 20 - 6 end
  local list = h.open and lists[h.open] or {}
  for i = 1, LIST_N do
    local r, it = h.lrow[i], list[i]
    if it then
      r.fs:SetText(it[1])
      r.act = it[2]
      At(r, h, PAD, y)
      y = y - 18
    else
      r.act = nil
      r:Hide()
    end
  end
  if #list > 0 then
    y = y - 6
  end

  -- 아래 버튼
  h.bGuide.fs:SetText(db.guideOff and "안내 시작" or "안내 정지")
  local bw = math.floor((IW - 12) / 3)
  At(h.bGuide, h, PAD, y)
  At(h.bSkip, h, PAD + bw + 6, y)
  At(h.bRef, h, PAD + (bw + 6) * 2, y)
  y = y - 24 - 12

  f:SetHeight(-y)
end

function K.HudRender(f, ctx)
  if not (f and ctx) then return end
  Render(f, ctx)
end
