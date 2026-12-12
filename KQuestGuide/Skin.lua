-- (0.41.0) 공통 모양: 색과 창 꾸미기 도우미 KQG.Skin
--   간단 보기(Hud.lua)와 부속 창(장비·파티·추천·던전·정리·기록·책·버그 리포트)이 같은 모양을 쓰도록 모았습니다.
--   색은 DaylightUI의 디자인 말투(Style.lua / Look.lua의 값)를 따릅니다. DaylightUI 파일은 가져다 쓰지 않습니다.
--   다른 파일 안의 숫자 색(예: 0.078, 0.078, 0.090)도 이 표와 같은 값입니다. 색을 바꿀 때는 둘 다 고칩니다.
--   TOC에서 KQuestGuide.lua보다 먼저 읽습니다.

KQG = KQG or {}
local S = {}
KQG.Skin = S

S.INK = {
  title = { 1, 1, 1 },
  text = { 0.949, 0.933, 0.902 },
  label = { 0.76, 0.71, 0.62 },
  off = { 0.55, 0.51, 0.45 },
  good = { 0.55, 0.85, 0.55 },
  warn = { 0.95, 0.72, 0.32 },
  bad = { 0.93, 0.36, 0.30 },
  blue = { 0.49, 0.72, 1 },
}
S.BG = { 0.078, 0.078, 0.090 }
S.BORDER = { 0.024, 0.024, 0.027 }
S.GRAD = { { 0.118, 0.565, 1 }, { 0.635, 0.369, 0.780 }, { 1, 0.604, 0.122 } }
S.ACCENT = { 0.72, 0.70, 0.66 }
S.FONT_R = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Regular.ttf"
S.FONT_B = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Bold.ttf"

-- DaylightUI가 있으면 그 강조색 (없거나 오류면 기본 강조색)
function S.Accent()
  local D = rawget(_G, "DaylightUI")
  local st = type(D) == "table" and D.Style
  if type(st) == "table" and type(st.Accent) == "function" then
    local ok, r, g, b = pcall(st.Accent)
    if ok and type(r) == "number" and type(g) == "number" and type(b) == "number" then return { r, g, b } end
  end
  return S.ACCENT
end

function S.Solid(tex, c, a)
  if tex.SetColorTexture then
    tex:SetColorTexture(c[1], c[2], c[3], a or 1)
  else
    tex:SetTexture("Interface\\Buttons\\WHITE8X8")
    tex:SetVertexColor(c[1], c[2], c[3], a or 1)
  end
end

-- 가로 그라데이션 (새 방식 SetGradient(색 객체) → 예전 방식 SetGradientAlpha → 안 되면 단색)
function S.Grad(tex, a, b, alpha)
  S.Solid(tex, { 1, 1, 1 }, alpha)
  local ok = false
  if CreateColor then
    ok = pcall(tex.SetGradient, tex, "HORIZONTAL", CreateColor(a[1], a[2], a[3], alpha), CreateColor(b[1], b[2], b[3], alpha))
  end
  if not ok then ok = pcall(tex.SetGradientAlpha, tex, "HORIZONTAL", a[1], a[2], a[3], alpha, b[1], b[2], b[3], alpha) end
  if not ok then S.Solid(tex, a, alpha) end
end

-- 창 맨 위 파랑 → 보라 → 주황 선. tex를 주면 그 텍스처를 왼쪽 절반으로 씁니다(예전 강조선 자리).
function S.TopLine(f, tex, h, inset)
  h, inset = h or 2, inset or 0
  local a = tex or f:CreateTexture(nil, "ARTWORK")
  local b = a.kqgPair or f:CreateTexture(nil, "ARTWORK")
  a.kqgPair = b
  a:ClearAllPoints()
  a:SetPoint("TOPLEFT", f, "TOPLEFT", inset, -inset)
  a:SetPoint("TOPRIGHT", f, "TOP", 0, -inset)
  a:SetHeight(h)
  b:ClearAllPoints()
  b:SetPoint("TOPLEFT", f, "TOP", 0, -inset)
  b:SetPoint("TOPRIGHT", f, "TOPRIGHT", -inset, -inset)
  b:SetHeight(h)
  S.TopLineAlpha(a, 1)
  return a
end

function S.TopLineAlpha(a, alpha)
  if not a then return end
  S.Grad(a, S.GRAD[1], S.GRAD[2], alpha)
  if a.kqgPair then S.Grad(a.kqgPair, S.GRAD[2], S.GRAD[3], alpha) end
end

-- 창 제목: 흰색 굵은 글꼴
function S.Title(fs, size)
  if not fs then return end
  pcall(fs.SetFont, fs, S.FONT_B, size or 15, "")
  fs:SetTextColor(1, 1, 1)
end

-- 게임 기본 버튼(UIPanelButtonTemplate, UIPanelCloseButton)을 납작한 버튼으로
function S.FlatButton(b, glyph)
  if not b or b.kqgFlat then return end
  b.kqgFlat = true
  pcall(function()
    for _, k in ipairs({ "Left", "Middle", "Right", "LeftSeparator", "RightSeparator" }) do
      local t = b[k]
      if t and t.SetAlpha then t:SetAlpha(0) end
    end
    local regs = { b:GetRegions() }
    for _, r in ipairs(regs) do
      if r.GetObjectType and r:GetObjectType() == "Texture" then r:SetAlpha(0) end
    end
    for _, fn in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetDisabledTexture" }) do
      local t = b[fn] and b[fn](b)
      if t and t.SetAlpha then t:SetAlpha(0) end
    end
  end)
  local bg = b:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(b)
  b.kqgBg = bg
  local base, hover = glyph and 0 or 0.06, glyph and 0.08 or 0.12
  S.Solid(bg, { 1, 1, 1 }, base)
  pcall(b.HookScript, b, "OnEnter", function() S.Solid(bg, { 1, 1, 1 }, hover) end)
  pcall(b.HookScript, b, "OnLeave", function() S.Solid(bg, { 1, 1, 1 }, base) end)
  local fs = b.GetFontString and b:GetFontString()
  if glyph then
    local g = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    g:SetPoint("CENTER", b, "CENTER", 0, 0)
    pcall(g.SetFont, g, S.FONT_B, 14, "")
    g:SetText(glyph)
    g:SetTextColor(S.INK.off[1], S.INK.off[2], S.INK.off[3])
    b.kqgGlyph = g
    pcall(b.HookScript, b, "OnEnter", function() g:SetTextColor(1, 1, 1) end)
    pcall(b.HookScript, b, "OnLeave", function() g:SetTextColor(S.INK.off[1], S.INK.off[2], S.INK.off[3]) end)
  elseif fs then
    pcall(fs.SetFont, fs, S.FONT_R, 12, "")
    fs:SetTextColor(S.INK.text[1], S.INK.text[2], S.INK.text[3])
  end
end

-- (2026-12-11) B안 디자인 토큰과 공통 부품 (시작)
--   이 블록은 KQuestGuide Skin.lua와 AzerothCompanion Skin.lua에 글자 하나 다르지 않게 똑같이 둡니다.
--   B안 = 모던 대시보드(2026-12-11 사용자 확정). 기준 문서: AddOns/AGENTS.md 0절, research/main_ui/04_DESIGN_MOCKUPS.md.
--   새 화면은 숫자 색을 쓰지 않고 S.T를 읽습니다. 강조색은 청록(accent) 하나만 씁니다.
--   예전 값(INK·BG·GRAD …)과 예전 함수는 그대로 둡니다. 옛 화면은 바뀌지 않습니다.
--   C안 때 쓰던 이름(hub·quest·gold …)은 남겨 둡니다. hub·quest는 B안에서 accent와 같은 색입니다.
local function HX(h)
  return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255 }
end
S.HX = HX
S.T = {
  -- 바탕: 창 · 패널(메뉴·머리·레일) · 카드 · 올린 칸(입력·작은 단추) · 눌림
  bg0 = HX("121416"), bg1 = HX("17191C"), bg2 = HX("1A1D20"), bg3 = HX("1D2024"), bg4 = HX("24282C"),
  line = HX("24282C"), lineStrong = HX("3A3F46"),
  text = HX("E6E8EA"), text2 = HX("A7ADB4"), muted = HX("8A9197"), disabled = HX("5A6066"),
  -- 강조(청록 하나): 선·체크·진행 막대 / 주 단추 / 메뉴 선택 / 탭 선택·강조 카드 / 강조 글자
  accent = HX("3FA58E"), accentDeep = HX("2F6F62"), accentSel = HX("24443D"), accentTint = HX("1E3A34"),
  accentText = HX("8FD3C1"), accentInk = HX("FFFFFF"),
  gold = HX("D9B45A"), goldInk = HX("1A1305"), goldTint = HX("3A3020"), -- 돈·보상 글자에만
  hub = HX("3FA58E"), hubDeep = HX("2F6F62"), hubTint = HX("24443D"),
  quest = HX("3FA58E"), questDeep = HX("2F6F62"), questTint = HX("1E3A34"),
  success = HX("4CC38A"), warning = HX("F0A23B"), danger = HX("F0605A"), dangerDeep = HX("B8433D"), info = HX("5AAEE8"),
  -- 아이템 등급 테두리(게임 관례)
  poor = HX("5A5A5A"), common = HX("D0D0D0"), uncommon = HX("3B9B4A"), rare = HX("2B67D1"), epic = HX("8A4FD8"),
}
S.TYPE = { display = 28, titleL = 20, titleM = 15, section = 13.5, body = 13, bodyS = 12, caption = 11 }
S.SPACE = { xs = 2, s = 6, m = 10, l = 14, xl = 18, xxl = 24 }
S.SIZE = { nav = 168, navIcon = 56, rail = 206, row = 38, tab = 28, button = 30, buttonL = 34, status = 24 }

-- 글꼴: MaruBuri → 안 되면 STANDARD_TEXT_FONT
function S.Font(fs, bold, size, flags)
  if not (fs and fs.SetFont) then return false end
  local ok, res = pcall(fs.SetFont, fs, bold and S.FONT_B or S.FONT_R, size or S.TYPE.body, flags or "")
  if ok and res ~= false then return true end
  local std = rawget(_G, "STANDARD_TEXT_FONT")
  if std then pcall(fs.SetFont, fs, std, size or S.TYPE.body, flags or "") end
  return false
end

function S.Ink(fs, c, a)
  if fs and fs.SetTextColor and type(c) == "table" then fs:SetTextColor(c[1], c[2], c[3], a or 1) end
end

-- 글자 하나 만들기 (부모, 굵게, 크기, 색)
function S.Text(parent, bold, size, c, layer)
  local fs = parent:CreateFontString(nil, layer or "OVERLAY", "GameFontHighlightSmall")
  S.Font(fs, bold, size)
  S.Ink(fs, c or S.T.text)
  fs:SetJustifyH("LEFT")
  return fs
end

-- 1px 테두리 (네 변 텍스처). 돌려주는 표의 :Color(c, a)로 색을 바꿉니다.
function S.Edge(f, c, a, w)
  w = w or 1
  local e = {}
  for i, def in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" },
    { "TOPLEFT", "BOTTOMLEFT", "w" }, { "TOPRIGHT", "BOTTOMRIGHT", "w" } }) do
    local t = f:CreateTexture(nil, "BORDER")
    t:SetPoint(def[1], f, def[1], 0, 0)
    t:SetPoint(def[2], f, def[2], 0, 0)
    if def[3] == "h" then t:SetHeight(w) else t:SetWidth(w) end
    e[i] = t
  end
  function e.Color(_, cc, aa) for i = 1, 4 do S.Solid(e[i], cc, aa or 1) end end
  e:Color(c or S.T.line, a)
  return e
end

-- 창 껍데기(B안): bg0 바탕, 1px 테두리, 머리 띠 bg1(높이 38), 제목(16 굵게), 닫기 ×, HIGH 층 맨 앞, 끌어 옮기기
--   o = { title = "글", onClose = 함수, onMoved = function(p, rp, x, y) 저장 end, strata = "HIGH" }
--   cTop은 C안 때 금색 선이던 자리입니다. B안에서는 머리 띠 바탕입니다.
function S.Window(f, o)
  o = o or {}
  local T = S.T
  f:SetFrameStrata(o.strata or "HIGH")
  pcall(f.SetToplevel, f, true)
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) self:StartMoving() end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    if o.onMoved then
      local p, _, rp, x, y = self:GetPoint()
      o.onMoved(p, rp, x, y)
    end
  end)
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(f)
  S.Solid(bg, T.bg0, 0.97)
  f.cEdge = S.Edge(f, T.lineStrong, 1)
  local top = f:CreateTexture(nil, "BORDER")
  top:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
  top:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
  top:SetHeight(37)
  S.Solid(top, T.bg1, 1)
  local title = S.Text(f, true, 16, T.text)
  title:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -11)
  title:SetText(o.title or "")
  local sep = f:CreateTexture(nil, "ARTWORK")
  sep:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -38)
  sep:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -38)
  sep:SetHeight(1)
  S.Solid(sep, T.line, 1)
  local close = S.NewButton(f, "×", "ghost", 26, 26)
  close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -6)
  close:SetScript("OnClick", function() if o.onClose then o.onClose() else f:Hide() end end)
  f.cBg, f.cTop, f.cTitle, f.cSep, f.cClose = bg, top, title, sep, close
  return f
end

-- 카드: bg2 + 1px line 테두리
function S.Card(parent, w, h)
  local c = CreateFrame("Frame", nil, parent)
  if w and h then c:SetSize(w, h) end
  c.cBg = c:CreateTexture(nil, "BACKGROUND")
  c.cBg:SetAllPoints(c)
  S.Solid(c.cBg, S.T.bg2, 1)
  c.cEdge = S.Edge(c, S.T.lineStrong, 0.55)
  return c
end

-- 단추 (템플릿 없이). kind = "primary"(청록 채움, 한 화면 1개) | "secondary"(올린 칸 + 테두리) | "ghost"(글자만) | "danger"
--   "selected"는 탭·필터의 고른 칸(청록 틴트 + 청록 테두리)
local BTN = {
  primary = { fill = "accentDeep", a = 1, hover = 0.85, ink = "accentInk", edge = "accent" },
  secondary = { fill = "bg3", a = 1, hover = 0.7, ink = "text", edge = "lineStrong" },
  ghost = { fill = "bg3", a = 0, hover = 1, ink = "text2", edge = nil },
  danger = { fill = "dangerDeep", a = 1, hover = 0.85, ink = "text", edge = nil },
  selected = { fill = "accentTint", a = 1, hover = 0.85, ink = "accentText", edge = "accentDeep" },
}
S.BTN = BTN
function S.NewButton(parent, text, kind, w, h)
  local k = BTN[kind or "secondary"] or BTN.secondary
  local T = S.T
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w or 80, h or 24)
  b.cBg = b:CreateTexture(nil, "BACKGROUND")
  b.cBg:SetAllPoints(b)
  b.cText = S.Text(b, kind == "primary", (h or 24) >= 28 and S.TYPE.body or S.TYPE.bodyS, T[k.ink])
  b.cText:SetPoint("CENTER", b, "CENTER", 0, 0)
  b.cText:SetJustifyH("CENTER")
  b.cText:SetText(text or "")
  function b.SetKind(self, kd)
    local kk = BTN[kd] or BTN.secondary
    self.cKind, self.cK = kd, kk
    S.Solid(self.cBg, T[kk.fill], kk.a)
    S.Ink(self.cText, T[kk.ink])
    if kk.edge then
      if self.cEdge then self.cEdge:Color(T[kk.edge], 1) else self.cEdge = S.Edge(self, T[kk.edge], 1) end
    elseif self.cEdge then
      self.cEdge:Color(T.line, 0)
    end
  end
  b:SetKind(kind or "secondary")
  b:SetScript("OnEnter", function(self) if self:IsEnabled() ~= false then S.Solid(self.cBg, T[self.cK.fill], self.cK.hover) end end)
  b:SetScript("OnLeave", function(self) S.Solid(self.cBg, T[self.cK.fill], self.cK.a) end)
  function b.SetLabel(self, s) self.cText:SetText(s or "") end
  function b.GetLabel(self) return self.cText:GetText() end
  return b
end

-- 배지(필): 틴트 배경 + 의미색 글자. S.SetPill(p, "글", 색)
function S.Pill(parent)
  local p = CreateFrame("Frame", nil, parent)
  p:SetHeight(18)
  p.cBg = p:CreateTexture(nil, "BACKGROUND")
  p.cBg:SetAllPoints(p)
  p.cText = S.Text(p, false, S.TYPE.caption)
  p.cText:SetPoint("CENTER", p, "CENTER", 0, 0)
  return p
end
function S.SetPill(p, text, c)
  c = c or S.T.text2
  p.cText:SetText(text or "")
  S.Ink(p.cText, c)
  S.Solid(p.cBg, c, 0.16)
  local w = p.cText.GetStringWidth and p.cText:GetStringWidth() or 0
  p:SetWidth(math.max(28, (tonumber(w) or 0) + 12))
end

-- 선택 행: 틴트 + 왼쪽 3px 막대 (row.cSelBg, row.cSelBar를 만들어 둠). id는 C안 호환용(B안에서는 모두 청록)
function S.SelectRow(row, on, id)
  local T = S.T
  if not row.cSelBg then
    row.cSelBg = row:CreateTexture(nil, "BACKGROUND")
    row.cSelBg:SetAllPoints(row)
    row.cSelBar = row:CreateTexture(nil, "ARTWORK")
    row.cSelBar:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.cSelBar:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    row.cSelBar:SetWidth(3)
  end
  local c, tint = T[id or "accent"] or T.accent, T[(id or "accent") .. "Tint"] or T.accentTint
  S.Solid(row.cSelBg, tint, on and 1 or 0)
  S.Solid(row.cSelBar, c, on and 1 or 0)
end
-- 입력칸 (템플릿 없이, B안): bg2 + 1px lineStrong 테두리, 누르고 있으면 청록 테두리. name은 있을 때만(전역 이름)
function S.Input(parent, w, h, name)
  local T = S.T
  local e = CreateFrame("EditBox", name, parent)
  e:SetSize(w or 200, h or 26)
  e:SetAutoFocus(false)
  pcall(e.SetTextInsets, e, 8, 8, 0, 0)
  if e.SetFontObject then pcall(e.SetFontObject, e, "GameFontHighlightSmall") end
  S.Font(e, false, S.TYPE.bodyS)
  if e.SetTextColor then e:SetTextColor(T.text[1], T.text[2], T.text[3], 1) end
  e.cBg = e:CreateTexture(nil, "BACKGROUND")
  e.cBg:SetAllPoints(e)
  S.Solid(e.cBg, T.bg2, 1)
  e.cEdge = S.Edge(e, T.lineStrong, 1)
  e:SetScript("OnEditFocusGained", function(self) self.cEdge:Color(T.accent, 1) end)
  e:SetScript("OnEditFocusLost", function(self) self.cEdge:Color(T.lineStrong, 1) end)
  e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  return e
end
-- 작은 창 부품(길잡이·파티·알림처럼 메인 창 밖에 뜨는 창). 메인 창 페이지는 코어 MainKit, 작은 창은 아래 부품만 씁니다.
--   투명도를 쓰는 창은 부품의 :Alpha(a)로 바탕만 옅게 합니다(글은 그대로).
-- 글자 하나짜리 작은 단추(≡ − + ×): 올리면 올린 칸 바탕 + 밝은 글자
function S.IconButton(parent, text, fn, size)
  local T = S.T
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(size or 22, size or 22)
  b.cBg = b:CreateTexture(nil, "BACKGROUND")
  b.cBg:SetAllPoints(b)
  S.Solid(b.cBg, T.bg3, 0)
  b.cText = S.Text(b, true, text == "≡" and 15 or 26, T.text2) -- × − +는 글꼴에서 작게 그려져 크게
  b.cText:SetPoint("CENTER", b, "CENTER", 0, 0)
  b.cText:SetJustifyH("CENTER")
  b.cText:SetText(text or "")
  b:SetScript("OnEnter", function(self) S.Solid(self.cBg, T.bg4, 1) S.Ink(self.cText, T.text) end)
  b:SetScript("OnLeave", function(self) S.Solid(self.cBg, T.bg3, 0) S.Ink(self.cText, T.text2) end)
  b:SetScript("OnClick", function(self) if fn then fn(self) end end)
  return b
end

-- 카드 바탕만(프레임 없이 텍스처로). 글을 창 f에 직접 그리는 작은 창에서 글 뒤에 깝니다. bar = true면 왼쪽 청록 막대
--   p:Place(x, y, w, h) 자리 잡고 보이기(왼쪽 위 기준, y는 아래로 음수) / p:Hide() / p:Alpha(a)
function S.Panel(f, bar)
  local T = S.T
  local p = { a = 1, e = {} }
  p.bg = f:CreateTexture(nil, "BACKGROUND", nil, 2)
  for i, def in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" },
    { "TOPLEFT", "BOTTOMLEFT", "w" }, { "TOPRIGHT", "BOTTOMRIGHT", "w" } }) do
    local t = f:CreateTexture(nil, "BORDER", nil, 1)
    t:SetPoint(def[1], p.bg, def[1], 0, 0)
    t:SetPoint(def[2], p.bg, def[2], 0, 0)
    if def[3] == "h" then t:SetHeight(1) else t:SetWidth(1) end
    p.e[i] = t
  end
  if bar then
    p.bar = f:CreateTexture(nil, "BORDER", nil, 2)
    p.bar:SetPoint("TOPLEFT", p.bg, "TOPLEFT", 0, 0)
    p.bar:SetPoint("BOTTOMLEFT", p.bg, "BOTTOMLEFT", 0, 0)
    p.bar:SetWidth(3)
  end
  function p.SetShown(self, on)
    self.shown = on and true or false
    self.bg:SetShown(self.shown)
    for i = 1, 4 do self.e[i]:SetShown(self.shown) end
    if self.bar then self.bar:SetShown(self.shown) end
  end
  function p.Hide(self) self:SetShown(false) end
  function p.Place(self, x, y, w, h)
    self.bg:ClearAllPoints()
    self.bg:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
    self.bg:SetSize(w, h)
    self:SetShown(true)
  end
  function p.Alpha(self, a)
    S.Solid(self.bg, T.bg2, a)
    for i = 1, 4 do S.Solid(self.e[i], T.lineStrong, 0.55 * a) end
    if self.bar then S.Solid(self.bar, T.accent, 1) end
  end
  p:Alpha(1)
  p:Hide()
  return p
end

-- 작은 창의 바탕·테두리·머리 띠(높이 38)·제목. 단추는 쓰는 쪽에서 S.IconButton으로 오른쪽에 붙입니다.
--   h:SetLogo(그림, 누를 때, 툴팁 제목, 툴팁 설명) 제목 왼쪽 작은 로고 단추(그림이 nil이면 숨기고 제목을 왼쪽으로)
function S.MiniHead(f, title, size)
  local T = S.T
  local h = {}
  h.bg = f:CreateTexture(nil, "BACKGROUND", nil, 0)
  h.bg:SetAllPoints(f)
  h.edge = S.Edge(f, T.lineStrong, 1)
  h.band = f:CreateTexture(nil, "BACKGROUND", nil, 1)
  h.band:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
  h.band:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
  h.band:SetHeight(37)
  h.sep = f:CreateTexture(nil, "ARTWORK")
  h.sep:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -38)
  h.sep:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -38)
  h.sep:SetHeight(1)
  h.title = S.Text(f, true, size or 16, T.text)
  h.title:SetText(title or "")
  local function PlaceTitle(x)
    h.title:ClearAllPoints()
    h.title:SetPoint("LEFT", f, "TOPLEFT", x, -19)
  end
  PlaceTitle(14)
  function h.SetLogo(self, tex, fn, tip, tipText)
    local b = self.logo
    if not tex then
      if b then b:Hide() end
      PlaceTitle(14)
      return
    end
    if not b then
      b = CreateFrame("Button", nil, f)
      b:SetSize(22, 22)
      b:SetPoint("LEFT", f, "TOPLEFT", 10, -19)
      b.tex = b:CreateTexture(nil, "ARTWORK")
      b.tex:SetAllPoints(b)
      b.ring = S.Edge(b, T.accent, 0)
      b:SetScript("OnEnter", function(me)
        me.ring:Color(T.accent, 1)
        local GT = rawget(_G, "GameTooltip")
        if GT and me.tip then
          GT:SetOwner(me, "ANCHOR_BOTTOMLEFT")
          GT:AddLine(me.tip)
          if me.tipText then GT:AddLine(me.tipText, 0.8, 0.8, 0.8, true) end
          GT:Show()
        end
      end)
      b:SetScript("OnLeave", function(me)
        me.ring:Color(T.accent, 0)
        local GT = rawget(_G, "GameTooltip")
        if GT then GT:Hide() end
      end)
      b:SetScript("OnClick", function(me) if me.fn then me.fn(me) end end)
      self.logo = b
    end
    b.tex:SetTexture(tex)
    b.fn, b.tip, b.tipText = fn, tip, tipText
    b:Show()
    PlaceTitle(38)
  end
  function h.Alpha(_, a)
    S.Solid(h.bg, T.bg0, 0.97 * a)
    S.Solid(h.band, T.bg1, a)
    S.Solid(h.sep, T.line, a)
    h.edge:Color(T.lineStrong, a)
  end
  h:Alpha(1)
  return h
end
-- 알림 카드: 머리 띠(제목) + 글 카드(본문 text, 흐린 설명 sub) + 아래 단추 줄. 짧게 떴다 사라지는 알림·확인 창은 모두 이것만 씁니다.
--   n = S.Notice("전역이름", "제목", 너비) / n:AddButton("글", kind, fn) 누르면 닫고 fn 실행 / n:SetBody(본문, 설명) 높이를 글에 맞춤
--   자리·ESC 닫기(UISpecialFrames)·저절로 닫기는 쓰는 쪽에서 정합니다.
function S.Notice(name, title, w)
  local T = S.T
  local n = CreateFrame("Frame", name, UIParent)
  w = w or 380
  n:SetSize(w, 132)
  n:SetFrameStrata("DIALOG")
  n:SetClampedToScreen(true)
  n.head = S.MiniHead(n, title, 15)
  n.title = n.head.title
  n.panel = S.Panel(n, true)
  n.text = S.Text(n, false, S.TYPE.body, T.text)
  n.sub = S.Text(n, false, S.TYPE.caption, T.text2)
  for _, fs in ipairs({ n.text, n.sub }) do
    fs:SetWidth(w - 52)
    pcall(fs.SetSpacing, fs, 3)
  end
  n.text:SetPoint("TOPLEFT", n, "TOPLEFT", 28, -58)
  n.btns = {}
  function n.AddButton(self, label, kind, fn)
    local b = S.NewButton(self, label, kind, 80, 28)
    b:SetScript("OnClick", function() self:Hide() if fn then fn() end end)
    self.btns[#self.btns + 1] = b
    local c = #self.btns
    local bw = math.floor((w - 28 - (c - 1) * 6) / c)
    for i, x in ipairs(self.btns) do
      x:SetWidth(bw)
      x:ClearAllPoints()
      x:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", 14 + (i - 1) * (bw + 6), 12)
    end
    return b
  end
  function n.SetBody(self, body, sub)
    sub = sub or ""
    self.text:SetText(body or "")
    self.sub:SetText(sub)
    local y = 58 + math.ceil(self.text:GetStringHeight() or 13)
    if sub ~= "" then
      self.sub:ClearAllPoints()
      self.sub:SetPoint("TOPLEFT", self, "TOPLEFT", 28, -(y + 6))
      y = y + 6 + math.ceil(self.sub:GetStringHeight() or 11)
    end
    y = y + 10
    self.panel:Place(14, -48, w - 28, y - 48)
    self:SetHeight(y + 8 + 28 + 12)
  end
  n:Hide()
  return n
end
-- 얇은 안내 띠(높이 24, 늘 한 줄): 왼쪽 청록 막대 + 짧은 글 + 흐린 덧글(거리) + 작은 ×. 화면 위쪽에 떠 있는 띠는 모두 이것만 씁니다.
--   띠에는 꼭 필요한 것만 짧게 쓰고, 긴 이름·자세한 상태는 마우스를 올리면 나오는 툴팁(tip)에 둡니다(2026-12-12 사용자: 간략한 정보만).
--   S.Strip(f, { close = "× 툴팁 글", onClose = 함수, maxW = 420 })  f(Frame·Button)를 띠로 꾸밈. 자리·끌기·층은 쓰는 쪽에서
--   f:SetLine(글, 덧글, { 툴팁 줄, ... })  너비를 글에 맞춤(넘치면 끝이 …). 글이 그대로면 덧글이 바뀌어도 너비가 줄지 않아 흔들리지 않음
function S.Strip(f, o)
  o = o or {}
  local T = S.T
  local maxW = o.maxW or 420
  f.bg = f:CreateTexture(nil, "BACKGROUND")
  f.bg:SetAllPoints(f)
  S.Solid(f.bg, T.bg0, 0.88)
  f.bar = f:CreateTexture(nil, "ARTWORK")
  f.bar:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
  f.bar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
  f.bar:SetWidth(2)
  S.Solid(f.bar, T.accent, 1)
  f.text = S.Text(f, false, S.TYPE.bodyS, T.text)
  f.text:SetPoint("LEFT", f, "LEFT", 10, 0)
  f.dist = S.Text(f, false, S.TYPE.caption, T.text2)
  for _, fs in ipairs({ f.text, f.dist }) do pcall(fs.SetWordWrap, fs, false) end
  local function Tip(owner, lines)
    local GT = rawget(_G, "GameTooltip")
    if not (GT and lines and lines[1]) then return end
    GT:SetOwner(owner, "ANCHOR_BOTTOM")
    GT:AddLine(lines[1], 1, 1, 1, true)
    for i = 2, #lines do GT:AddLine(lines[i], T.text2[1], T.text2[2], T.text2[3], true) end
    GT:Show()
  end
  local function Untip()
    local GT = rawget(_G, "GameTooltip")
    if GT then GT:Hide() end
  end
  f:SetScript("OnEnter", function(self) Tip(self, self.tip) end)
  f:SetScript("OnLeave", Untip)
  local right = 10
  if o.close then
    f.btn = S.IconButton(f, "×", function() Untip() if o.onClose then o.onClose() end end, 20)
    f.btn:SetPoint("RIGHT", f, "RIGHT", -2, 0)
    f.btn:HookScript("OnEnter", function(self) Tip(self, { o.close }) end)
    f.btn:HookScript("OnLeave", Untip)
    right = 2 + 20 + 4
  end
  f.dist:SetPoint("RIGHT", f, "RIGHT", -right, 0)
  function f.SetLine(self, text, sub, tip)
    text, sub = text or "", sub or ""
    self.tip = tip
    self.text:SetWidth(0)
    self.text:SetText(text)
    self.dist:SetText(sub)
    local tw = math.ceil(self.text:GetStringWidth() or 0) + 2
    local sw = sub ~= "" and (math.ceil(self.dist:GetStringWidth() or 0) + 12) or 0
    local rest = 10 + sw + right
    local w = math.min(maxW, tw + rest)
    if self.lineText == text and self.lineW and self.lineW > w then w = self.lineW end
    self.lineText, self.lineW = text, w
    self.text:SetWidth(math.max(10, math.min(tw, w - rest)))
    self:SetSize(w, 24)
  end
  f:SetSize(120, 24)
  return f
end
-- (2026-12-11) B안 디자인 토큰과 공통 부품 (끝)
