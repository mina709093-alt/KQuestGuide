-- (0.65.0) 특별 안내 띠: 던전·추천·직업·장비 퀘스트, 경로 안내, 던전 입구처럼 창에서 누른 "특별 안내"(KQG.SetForced)가
--   걸려 있는 동안 화면 위쪽에 띠를 띄우고 [안내 취소]로 바로 평소 동선 안내로 돌아가게 합니다.
--   * 예전에는 제출·입구·경로 안내가 저절로 풀리지 않아, SPF 여정을 지워도 화살표가 그 목적지에 묶여 있었습니다.
--   * 띠는 이름 없는 일반 창이라 전투 중에도 보이고 숨길 수 있습니다. 끌어서 옮길 수 있고 위치는 이번 접속 동안만 기억합니다.
--   * 안내 흐름(Compute·단계)은 바꾸지 않습니다. 취소는 KQG.CancelForced(특별 안내만 지움)만 부릅니다.
local K = KQG
if type(K) ~= "table" then return end
local S = K.Skin
if type(S) ~= "table" then return end

local FB = {}
K.ForcedBar = FB
FB.TICK = 0.3

local W, H = 360, 28
local bar

local function Print(m) if K.Print then K.Print(m) end end

local function Label(g)
  if type(g) ~= "table" then return nil end
  local t = type(g.label) == "string" and g.label or nil
  if not t and type(g.quests) == "table" and g.quests[1] and K.QName then
    local ok, n = pcall(K.QName, g.quests[1])
    if ok and type(n) == "string" then t = n end
  end
  return t or "지정한 목적지"
end

local function Build()
  local f = CreateFrame("Frame", nil, UIParent)
  f:SetSize(W, H)
  f:SetPoint("TOP", UIParent, "TOP", 0, -60)
  f:SetFrameStrata("MEDIUM")
  f.bg = f:CreateTexture(nil, "BACKGROUND")
  f.bg:SetAllPoints(f)
  S.Solid(f.bg, S.BG, 0.92)
  S.TopLine(f)
  f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pcall(f.text.SetFont, f.text, S.FONT_R, 12, "")
  f.text:SetPoint("LEFT", f, "LEFT", 10, -1)
  f.text:SetPoint("RIGHT", f, "RIGHT", -92, -1)
  f.text:SetJustifyH("LEFT")
  if f.text.SetWordWrap then f.text:SetWordWrap(false) end
  if f.text.SetMaxLines then f.text:SetMaxLines(1) end
  f.cancel = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  f.cancel:SetSize(80, 20)
  f.cancel:SetPoint("RIGHT", f, "RIGHT", -5, -1)
  f.cancel:SetText("안내 취소")
  S.FlatButton(f.cancel)
  f.cancel:SetScript("OnClick", function() FB.Cancel() end)
  -- 끌어서 옮기기 (저장하지 않음)
  if f.EnableMouse then f:EnableMouse(true) end
  if f.SetMovable then f:SetMovable(true) end
  if f.RegisterForDrag then f:RegisterForDrag("LeftButton") end
  f:SetScript("OnDragStart", function(self) if self.StartMoving then self:StartMoving() end end)
  f:SetScript("OnDragStop", function(self) if self.StopMovingOrSizing then self:StopMovingOrSizing() end end)
  f:Hide()
  return f
end

-- 지금 특별 안내에 맞춰 띠를 보이거나 숨김
function FB.Update()
  local g = K.GetForced and K.GetForced()
  if not g then
    if bar then bar:Hide() end
    return
  end
  bar = bar or Build()
  bar.text:SetText("|cffa8a8a8특별 안내:|r " .. Label(g))
  bar:Show()
end

function FB.Cancel()
  local g = K.GetForced and K.GetForced()
  local ok = K.CancelForced and K.CancelForced()
  if ok then Print("안내를 취소했습니다: " .. tostring(Label(g)) .. " → 평소 동선 안내로 돌아갑니다.") end
  FB.Update()
  return ok
end

function FB.Frame() return bar end

-- 0.3초마다 확인 (특별 안내는 여러 파일이 KQG.SetForced로 바꾸므로 알림 대신 가볍게 살핌)
local drv = CreateFrame("Frame")
local acc = 0
drv:SetScript("OnUpdate", function(_, el)
  acc = acc + (el or 0)
  if acc < FB.TICK then return end
  acc = 0
  pcall(FB.Update)
end)
