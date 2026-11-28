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
