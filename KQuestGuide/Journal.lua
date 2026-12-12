-- 레벨 구간 기록 (리포트): 레벨마다 걸린 시간, 완료한 퀘스트 수, 시간당 경험치, 경험치를 많이 얻은 지역
-- 자동으로 뜨는 창은 없습니다. /kqg 기록 으로 열 때만 보입니다.
-- 모든 값은 게임에서 직접 잰 값입니다. (접속해 있던 시간 기준, 캐릭터별 저장)
local KQG = KQG
if not KQG then return end

local function db() return KQG.DB and KQG.DB() end
local MAX_KEEP = 60

local J            -- 이 캐릭터의 기록 { levels = { [레벨] = 구간 }, cur = 레벨 }
local lastXP, lastMax, lastTick
-- (0.66.0) 최근 속도: 이번 접속의 분 단위 경험치 (저장하지 않음). 최근 30분, 접속 5분 이상이면 씀
local RECENT_SECS, RECENT_MIN = 1800, 300
local recent = {}   -- [분 번호] = 그 분에 얻은 경험치
local sessionStart

local function charKey()
  return (UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "")
end

local function zoneName()
  local m = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  if m and KQG.MapName then return KQG.MapName(m) end
  return GetZoneText and GetZoneText() or "?"
end

local function seg(level)
  J.levels[level] = J.levels[level] or { secs = 0, xp = 0, questXP = 0, quests = 0, zones = {}, started = time() }
  return J.levels[level]
end

-- 접속 시간 누적 (1초 단위로, 자리 비움도 포함되는 접속 시간 기준)
local function tick()
  if not J then return end
  local now = GetTime()
  if lastTick then
    local d = now - lastTick
    if d > 0 and d < 60 then seg(J.cur).secs = seg(J.cur).secs + d end
  end
  lastTick = now
end

local function onXP()
  if not J then return end
  local xp, mx = UnitXP("player"), UnitXPMax("player")
  if lastXP and lastMax then
    local gain = xp - lastXP
    if gain < 0 then gain = (lastMax - lastXP) + xp end -- 레벨업으로 넘어감
    if gain > 0 then
      local s = seg(J.cur)
      s.xp = s.xp + gain
      local z = zoneName()
      s.zones[z] = (s.zones[z] or 0) + gain
      local mk = math.floor(GetTime() / 60)
      recent[mk] = (recent[mk] or 0) + gain
      for k in pairs(recent) do
        if k < mk - RECENT_SECS / 60 then recent[k] = nil end
      end
    end
  end
  lastXP, lastMax = xp, mx
end

local function prune()
  local keys = {}
  for lv in pairs(J.levels) do keys[#keys + 1] = lv end
  table.sort(keys)
  while #keys > MAX_KEEP do J.levels[table.remove(keys, 1)] = nil end
end

---------------------------------------------------------------------------
-- 창
---------------------------------------------------------------------------
local FONT = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Regular.ttf"
local FONT_B = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Bold.ttf"
local win, text

local function fmtTime(s)
  s = math.floor(s or 0)
  if s >= 3600 then return ("%d시간 %d분"):format(math.floor(s / 3600), math.floor(s % 3600 / 60)) end
  return ("%d분"):format(math.floor(s / 60))
end

-- (0.66.0) 지금 경험치 속도와 다음 레벨까지 남은 시간
--   최근 30분(접속 5분 이상) 속도를 먼저 쓰고, 모자라면 이 레벨 구간 전체(2분 이상) 속도를 씁니다.
--   돌려주는 것: { level, xp, max, left, rate(시간당), eta(초, 속도가 없으면 nil), how("recent"|"level"|nil) }
--   기록이 없거나 경험치 칸이 없으면(만렙 등) nil
local function XPRate()
  if not J then return nil end
  local xp, mx = UnitXP("player"), UnitXPMax("player")
  local isSecret = rawget(_G, "issecretvalue")
  if type(isSecret) == "function" then
    local ok1, s1 = pcall(isSecret, xp)
    local ok2, s2 = pcall(isSecret, mx)
    if not ok1 or s1 or not ok2 or s2 then return nil end
  end
  if type(xp) ~= "number" or type(mx) ~= "number" or mx <= 0 then return nil end
  local now = GetTime()
  local o = { level = J.cur, xp = xp, max = mx, left = math.max(0, mx - xp) }
  local span = sessionStart and math.min(RECENT_SECS, now - sessionStart) or 0
  if span >= RECENT_MIN then
    -- 분 칸을 통째로 더하므로 나누는 시간도 그 칸들의 시작(접속 전이면 접속 시각)부터 잽니다
    local from, sum = math.floor((now - span) / 60), 0
    for k, v in pairs(recent) do if k >= from then sum = sum + v end end
    local secs = now - math.max(from * 60, sessionStart)
    if sum > 0 and secs > 0 then o.rate, o.how = sum / secs * 3600, "recent" end
  end
  if not o.rate then
    local s = J.levels[J.cur]
    if s and s.secs > 120 and s.xp > 0 then o.rate, o.how = s.xp / s.secs * 3600, "level" end
  end
  if o.rate and o.rate > 0 then o.eta = o.left / o.rate * 3600 end
  return o
end

local function topZone(z)
  local best, bv = nil, 0
  for k, v in pairs(z or {}) do if v > bv then best, bv = k, v end end
  return best or "-"
end

local function Build()
  win = CreateFrame("Frame", "KQGJournalFrame", UIParent, "BackdropTemplate")
  win:SetSize(500, 400)
  win:SetPoint("CENTER", -220, 0)
  win:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  win:SetBackdropColor(0.078, 0.078, 0.090, 0.96)
  win:SetBackdropBorderColor(0, 0, 0, 1)
  win:SetMovable(true); win:EnableMouse(true); win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving); win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:SetFrameStrata("DIALOG"); win:SetClampedToScreen(true)
  tinsert(UISpecialFrames, "KQGJournalFrame")
  local title = win:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  if not pcall(title.SetFont, title, FONT_B, 15, "") then title:SetFontObject(GameFontHighlightLarge) end
  title:SetPoint("TOPLEFT", 14, -12)
  title:SetText("레벨 구간 기록")
  local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)
  if KQG.Skin then
    KQG.Skin.Title(title, 15)
    KQG.Skin.TopLine(win, nil, 2, 1)
    close:SetSize(20, 20)
    close:ClearAllPoints()
    close:SetPoint("TOPRIGHT", -8, -9)
    KQG.Skin.FlatButton(close, "X")
  end
  local sf = CreateFrame("ScrollFrame", nil, win, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 12, -40); sf:SetPoint("BOTTOMRIGHT", -30, 12)
  local child = CreateFrame("Frame", nil, sf)
  child:SetSize(450, 10)
  sf:SetScrollChild(child)
  text = child:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  if not pcall(text.SetFont, text, FONT, 12, "") then text:SetFontObject(GameFontHighlight) end
  text:SetPoint("TOPLEFT"); text:SetWidth(450); text:SetJustifyH("LEFT"); text:SetSpacing(3)
  win.child = child
  win.text = text
  -- (0.78.0) 메인 창 안에서 페이지 전체로 펴지면 글 폭도 따라 넓힘(따로 뜬 창은 약 450 그대로)
  sf:HookScript("OnSizeChanged", function(self, w)
    w = tonumber(w) or (self.GetWidth and self:GetWidth()) or 0
    if w < 100 then return end
    child:SetWidth(w - 4)
    text:SetWidth(w - 4)
    child:SetHeight(text:GetStringHeight() + 10)
  end)
  win:Hide() -- (0.75.0) 새 프레임은 보이는 상태라, 처음 /kqg 기록 이 만들자마자 닫던 것 고침
end

local function Render()
  tick()
  local out = {}
  local function add(t) out[#out + 1] = t end
  local lv = J.cur
  local s = seg(lv)
  local xp, mx = UnitXP("player"), UnitXPMax("player")
  local rate = s.secs > 120 and (s.xp / s.secs * 3600) or nil
  add(("|cffffd200지금 %d레벨|r  경험치 %d / %d (%.0f%%)"):format(lv, xp, mx, mx > 0 and xp / mx * 100 or 0))
  add(("  이 레벨에서: 접속 %s · 퀘스트 %d개 · 경험치 %d%s"):format(fmtTime(s.secs), s.quests, s.xp,
    rate and (" · 시간당 %d"):format(rate) or ""))
  local r = XPRate()
  if r and r.eta then
    add(("  |cff4db8e0지금 속도면 다음 레벨까지 약 %s|r |cff8c8273(%s 시간당 %d)|r"):format(fmtTime(r.eta),
      r.how == "recent" and "최근 30분" or "이 레벨", math.floor(r.rate)))
  else
    add("  |cff8c8273속도는 2분 이상 기록되면 계산됩니다.|r")
  end
  add("")
  add("|cffffd200지난 레벨|r  |cff8c8273(레벨 · 걸린 접속 시간 · 퀘스트 · 시간당 경험치 · 경험치를 가장 많이 얻은 지역)|r")
  local keys = {}
  for k, v in pairs(J.levels) do if k ~= lv and v.secs > 0 then keys[#keys + 1] = k end end
  table.sort(keys, function(a, b) return a > b end)
  if #keys == 0 then add("  아직 기록이 없습니다. 레벨이 오르면 여기에 쌓입니다.") end
  local totalS, totalQ = 0, 0
  for _, k in ipairs(keys) do
    local v = J.levels[k]
    local r = v.secs > 60 and math.floor(v.xp / v.secs * 3600) or 0
    add(("  %2d → %d레벨  %s · 퀘스트 %d개 · 시간당 %d · %s"):format(k, k + 1, fmtTime(v.secs), v.quests, r, topZone(v.zones)))
    totalS, totalQ = totalS + v.secs, totalQ + v.quests
  end
  if #keys > 0 then
    add("")
    add(("|cff8c8273기록된 %d개 레벨 합계: 접속 %s · 퀘스트 %d개|r"):format(#keys, fmtTime(totalS), totalQ))
  end
  text:SetText(table.concat(out, "\n"))
  win.child:SetHeight(text:GetStringHeight() + 10)
end

---------------------------------------------------------------------------
-- 이벤트
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_XP_UPDATE")
ev:RegisterEvent("PLAYER_LEVEL_UP")
ev:RegisterEvent("QUEST_TURNED_IN")
ev:SetScript("OnEvent", function(_, e, a1, a2)
  if e == "PLAYER_LOGIN" then
    local d = db()
    if not d then return end
    d.journal = d.journal or {}
    local key = charKey()
    d.journal[key] = d.journal[key] or { levels = {} }
    J = d.journal[key]
    J.cur = UnitLevel("player") or 1
    lastXP, lastMax, lastTick = UnitXP("player"), UnitXPMax("player"), GetTime()
    sessionStart = GetTime()
    seg(J.cur)
    return
  end
  if not J then return end
  tick()
  if e == "PLAYER_XP_UPDATE" then
    onXP()
  elseif e == "PLAYER_LEVEL_UP" then
    onXP()
    J.cur = tonumber(a1) or (J.cur + 1)
    seg(J.cur)
    prune()
    lastXP, lastMax = UnitXP("player"), UnitXPMax("player")
  elseif e == "QUEST_TURNED_IN" then
    local s = seg(J.cur)
    s.quests = s.quests + 1
    if type(a2) == "number" then s.questXP = s.questXP + a2 end
  end
end)

local tk = CreateFrame("Frame")
local acc = 0
tk:SetScript("OnUpdate", function(_, el)
  acc = acc + el
  if acc >= 5 then acc = 0; tick(); if win and win:IsShown() then Render() end end
end)

KQG.XPRate = XPRate

-- (0.66.2) 레벨 구간 기록을 읽기만 합니다(코어 Quest 서비스 Levels()가 복사해 감). 기록이 없으면 nil
--   돌려주는 것: 레벨별 구간 표(원본), 지금 레벨, 지역 이름을 고르는 함수(topZone)
KQG.JournalLevels = function()
  if not J then return nil end
  tick()
  return J.levels, J.cur, topZone
end

-- (0.66.0) 창(간단 보기·전체 보기)과 /비서 상태에 붙이는 한 줄. 속도를 모르면 nil
KQG.XPNote = function()
  local r = XPRate()
  if not r or not r.eta then return nil end
  return ("경험치 시간당 %d · 다음 레벨까지 약 %s"):format(math.floor(r.rate), fmtTime(r.eta))
end

KQG.JournalCommand = function()
  if not J then return end
  if not win then Build() end
  if win:IsShown() then win:Hide() else Render(); win:Show() end
end
