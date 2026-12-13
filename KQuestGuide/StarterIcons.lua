-- 퀘스트 시작 아이템 아이콘 (0.38.0, 0.94.0 고도화)
-- 퀘스트를 시작하는 아이템을 떨어뜨리는 몬스터의 이름표 위에 그 아이템의 아이콘을 붙입니다.
-- 자료: StarterData.lua(QuestieDB 포에버 데이터에서 뽑은 "몬스터 번호 → 시작 아이템", 검증 등급, 넓은 드롭, 인스턴스 전용, 제외 목록)
-- 판단:
--   * 몬스터는 이름이 아니라 NPC 번호(UnitGUID의 여섯째 칸)로 찾습니다. GUID가 비밀값이면 표시하지 않고, 전투가 끝나거나 지역이
--     바뀔 때 다시 봅니다. 인스턴스 안은 GUID가 비밀값이라 이름표를 아예 보지 않습니다(던전 창 [보스별]이 안내).
--   * 아이템마다 "원하는 아이템"인지 미리 계산해 둡니다(이벤트 때만 다시 계산, 매 프레임 검사 없음).
--     원함 = 시작 퀘스트를 아직 안 했고, 목록에 없고, 받을 수 있고(종족·직업·진영·선행 등), 요구 레벨이 내 레벨 + 2 이하이고,
--            그 아이템을 가방·은행에 가지고 있지 않음(C_Item.GetItemCount(번호, true))
--   * 회색(저레벨) 퀘스트 · 넓은 지역 드롭 · 미검증 자료는 기본으로 숨기고 설정으로 켭니다 (0.94.0).
--   * 공격할 수 없는 유닛(우호 NPC)에는 붙이지 않습니다.
-- 모양(0.94.0 안 A): 대표 아이콘 하나 + 어두운 테두리 + 오른쪽 위 작은 "!" + 더 있으면 "+N".
--   아이콘은 마우스를 받지 않고 정보는 몬스터 툴팁에 있습니다.
-- 이름표 프레임은 고치지 않고, 우리 프레임의 부모만 이름표로 둡니다. 이름표가 사라지면 프레임을 거둬 다시 씁니다.
-- 이름표가 꺼져 있어도 몬스터에 마우스를 올리면 툴팁에 줄이 붙습니다.
-- 명령: /kqg 아이콘 (도움말: /kqg 아이콘 도움). 설정 화면: 메인 창 설정 › 시작 아이템 (KitPages.lua)
local KQG = KQG
if not KQG then return end

local SD = KQG.StarterData or {}
local NPC = SD.npc or {}
local ITEM = SD.item or {}
local QX = SD.quests or {}
local GRADE, WIDE_SET, INST, EX = SD.grade or {}, SD.wide or {}, SD.inst or {}, SD.ex or {}
local Q, F = KQG.Q or {}, KQG.F or {}
local S = KQG.Skin
local T = S.T

local WIDE = 30          -- 떨어뜨리는 몬스터가 이만큼 이상이면 넓은 지역 드롭
local MAX_ICONS = 2      -- "나란히"일 때 한 이름표에 그리는 최대 개수
local LEVEL_AHEAD = 2    -- 요구 레벨이 이만큼까지 높으면 미리 보여 줌
local GRAY_ALPHA = 0.45  -- 회색 퀘스트 아이콘의 투명도
-- (0.94.0) ver 2: 크기 20 → 18, 나란히 → 하나(대표), 넓은 드롭 켜짐 → 꺼짐. gray·unverified·mouse는 새 칸
local DEFAULTS = { size = 18, pos = "top", x = 0, y = 0, mode = "one", wide = false, gray = false, unverified = false,
  mouse = false, tip = true }
local VER = 2
local POS_NAME = { top = "위", left = "왼쪽", right = "오른쪽" }
local MODE_NAME = { row = "나란히", one = "하나" }
-- 검증 등급: StarterData의 한 글자 → 이름(StarterAPI) · 화면 글
local GRADE_FULL = { V = "VERIFIED", P = "PARTIALLY_VERIFIED", U = "UNVERIFIED", C = "CONFLICT" }
local GRADE_KO = { V = "확인", P = "일부 확인", U = "미검증", C = "자료 어긋남" }

local function Print(m) if KQG.Print then KQG.Print(m) end end

-- 설정: KQGDB.starter. 없는 값만 기본값으로 채웁니다(off는 켜짐이 기본이라 채우지 않음).
local function Settings()
  local d = KQG.DB and KQG.DB()
  if type(d) ~= "table" then return nil end
  local s = d.starter
  if type(s) ~= "table" then s = { ver = VER } d.starter = s end
  if (tonumber(s.ver) or 1) < VER then
    -- 예전 기본값 그대로인 칸만 새 기본값으로 한 번 바꿉니다(사용자가 다른 값으로 바꾼 칸은 그대로).
    if s.wide == true then s.wide = false end
    if s.size == 20 then s.size = 18 end
    if s.mode == "row" then s.mode = "one" end
    s.ver = VER
  end
  for k, v in pairs(DEFAULTS) do if s[k] == nil then s[k] = v end end
  return s
end

-- 비밀값이면 nil, true
local function Plain(v)
  local f = issecretvalue
  if type(f) == "function" then
    local ok, secret = pcall(f, v)
    if not ok or secret then return nil, true end
  end
  return v, false
end

-- GUID → NPC 번호 (Creature/Vehicle만, 비밀값이면 nil). NpcMark.lua도 같이 씁니다 (0.94.0)
KQG.NpcIdFromGUID = function(guid)
  guid = Plain(guid)
  if type(guid) ~= "string" then return nil end
  local kind, id = guid:match("^(%a+)%-[^-]*%-[^-]*%-[^-]*%-[^-]*%-(%d+)")
  if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
  return nil
end

local stat = { secret = 0, runs = 0, ms = 0, skipped = 0, drawn = 0 } -- /kqg 아이콘 진단

-- 유닛의 GUID (없거나 비밀값이면 nil, 둘째 값 = 비밀값인지)
local function GuidOf(unit)
  if type(unit) ~= "string" or type(UnitGUID) ~= "function" then return nil, false end
  local ok, guid = pcall(UnitGUID, unit)
  if not ok then return nil, false end
  local v, secret = Plain(guid)
  if secret then return nil, true end
  return type(v) == "string" and v or nil, false
end

local function Dead(unit)
  if type(UnitIsDead) ~= "function" then return false end
  local ok, d = pcall(UnitIsDead, unit)
  return ok and Plain(d) == true
end

-- 공격할 수 없는 유닛인지 (모르면 false)
local function Friendly(unit)
  if type(UnitCanAttack) ~= "function" then return false end
  local ok, can = pcall(UnitCanAttack, "player", unit)
  return ok and Plain(can) == false
end

local function InInstance()
  if type(IsInInstance) ~= "function" then return false end
  local ok, inside, kind = pcall(IsInInstance)
  return ok and inside == true and kind ~= "none"
end

local function ItemIcon(id)
  local f = C_Item and C_Item.GetItemIconByID
  if type(f) == "function" then
    local ok, icon = pcall(f, id)
    if ok and icon then return icon end
  end
  f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if type(f) == "function" then
    local ok, _, _, _, _, icon = pcall(f, id)
    if ok and icon then return icon end
  end
  return "Interface\\Icons\\INV_Misc_QuestionMark"
end

local function ItemName(id)
  local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if type(f) == "function" then
    local ok, name = pcall(f, id)
    if ok and type(name) == "string" then return name end
  end
  return "아이템 " .. id
end

local function ItemCount(id)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  if type(f) ~= "function" then return 0 end
  local ok, n = pcall(f, id, true)
  if ok and type(n) == "number" then return n end
  return 0
end

local function QTitle(qid)
  if Q[qid] and KQG.QName then return KQG.QName(qid) end
  local f = C_QuestLog and C_QuestLog.GetTitleForQuestID
  if type(f) == "function" then
    local ok, t = pcall(f, qid)
    if ok and type(t) == "string" and t ~= "" then return t end
  end
  return "퀘스트 " .. qid
end

-- ===== 원하는 아이템 계산 =====
local turned = {}   -- 이번 접속에서 제출한 퀘스트 (완료 목록이 늦게 갱신될 때 대비)

local function ReadLogSet()
  local set = {}
  local n = 0
  if C_QuestLog and C_QuestLog.GetNumQuestLogEntries then
    n = C_QuestLog.GetNumQuestLogEntries() or 0
  elseif GetNumQuestLogEntries then
    n = GetNumQuestLogEntries() or 0
  end
  for i = 1, n do
    local qid, header
    if C_QuestLog and C_QuestLog.GetInfo then
      local info = C_QuestLog.GetInfo(i)
      if info then qid, header = info.questID, info.isHeader end
    elseif GetQuestLogTitle then
      local _, _, _, hdr, _, _, _, id = GetQuestLogTitle(i)
      qid, header = id, hdr
    end
    if qid and not header and qid > 0 then set[qid] = true end
  end
  return set
end

local function Done(qid)
  if turned[qid] then return true end
  if KQG.IsDone and KQG.IsDone(qid) then return true end
  local f = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted
  if type(f) == "function" then
    local ok, d = pcall(f, qid)
    if ok and d == true then return true end
  end
  return false
end

-- 선행 퀘스트를 다 했는지 (F.PREG 모두, F.PRES 중 하나)
local function PrereqOK(r)
  local preg = F.PREG and r[F.PREG]
  if type(preg) == "table" then
    for _, p in ipairs(preg) do if not Done(p) then return false end end
  end
  local pres = F.PRES and r[F.PRES]
  if type(pres) == "table" and #pres > 0 then
    for _, p in ipairs(pres) do if Done(p) then return true end end
    return false
  end
  return true
end

local function PlayerLevel()
  local lv = UnitLevel and UnitLevel("player")
  if type(lv) ~= "number" then return 1 end
  return lv
end

-- 퀘스트 상태: "log" | "done" | "never" | "pre"(선행 남음) | "gray" | "later"
local function State(qid, log, level)
  if log[qid] then return "log" end
  if Done(qid) then return "done" end
  local r = Q[qid]
  if r then
    local st = KQG.QuestState and KQG.QuestState(qid, log, level) or "later"
    if st == "never" or st == "done" or st == "log" then return st end
    if not PrereqOK(r) then return "pre" end
    return st
  end
  local x = QX[qid]
  if type(x) == "table" then
    if KQG.Bit then
      if not KQG.Bit(x[2], KQG.RaceBit()) then return "never" end
      if not KQG.Bit(x[3], KQG.ClassBit()) then return "never" end
    end
    if KQG.IsGrayLevel and KQG.IsGrayLevel(x[1], level) then return "gray" end
    return "later"
  end
  return "never" -- 자료에 없는 퀘스트는 판단하지 않음 (표시 안 함)
end

-- 요구 레벨 (모르면 nil)
local function MinLevel(qid)
  local r = Q[qid]
  if r then return tonumber(r[F.MIN]) end
  local x = QX[qid]
  return type(x) == "table" and tonumber(x[4]) or nil
end

-- 아이템 정보 { 퀘스트, 몬스터 수 } (제외 목록의 것도)
local function InfoOf(it) return ITEM[it] or EX[it] end
local function GradeOf(it)
  local x = EX[it]
  if x and not ITEM[it] then return x[3] == "conflict" and "C" or "U" end
  return GRADE[it] or "U" -- 등급이 없으면 미검증으로 봄
end
local function IsWide(it)
  local e = InfoOf(it)
  return WIDE_SET[it] == true or (e and (e[2] or 0) >= WIDE) or false
end

-- 제외한 것 중 "출몰 위치 없음"(이벤트 몬스터)만 미검증 표시를 켰을 때 보여 줍니다. 자료가 어긋난 것·시즌용은 늘 숨김
local EXNPC = {}
for it, x in pairs(EX) do
  if x[3] == "nospawn" then
    for _, npc in ipairs(x[4] or {}) do
      EXNPC[npc] = EXNPC[npc] or {}
      table.insert(EXNPC[npc], it)
    end
  end
end
for _, l in pairs(EXNPC) do table.sort(l) end

local want = {}     -- [아이템] = "later" | "gray"
local reason = {}   -- [아이템] = 표시하지 않는 이유 (/kqg 아이콘 목록)
local lastLog, lastLevel
local plates = {}   -- [이름표 유닛] = { guid =, npc =, list = 시작 아이템 전부, holder = }
local waiting = {}  -- [이름표 유닛] = true: GUID가 비밀값이었거나 인스턴스 안이라 아직 못 본 이름표
local Attach, RefreshAll

-- 이 아이템을 지금 표시하지 않는 이유 또는 nil, 퀘스트 상태
local function WhyNot(it, e, s, log, level)
  local st = State(e[1], log, level)
  if st ~= "later" and st ~= "gray" then return st, st end
  if level < (MinLevel(e[1]) or 0) - LEVEL_AHEAD then return "low", st end
  if EX[it] and not ITEM[it] then
    if e[3] ~= "nospawn" or s.unverified ~= true then return "unverified", st end
  elseif IsWide(it) then
    if s.wide ~= true then return "wide", st end
  elseif GradeOf(it) == "U" and s.unverified ~= true then
    return "unverified", st
  end
  if ItemCount(it) > 0 then return "have", st end
  if st == "gray" and s.gray ~= true then return "gray", st end
  return nil, st
end

local function SameSet(a, b)
  if not a or not b then return false end
  for k in pairs(a) do if not b[k] then return false end end
  for k in pairs(b) do if not a[k] then return false end end
  return true
end

-- 다시 계산하고, 달라진 아이템을 떨어뜨리는 몬스터의 이름표만 다시 그림
local function Recompute(log)
  local t0 = type(debugprofilestop) == "function" and debugprofilestop() or nil
  local s = Settings() or DEFAULTS
  log = log or ReadLogSet()
  local level = PlayerLevel()
  local new, why = {}, {}
  local function judge(t)
    for it, e in pairs(t) do
      if not new[it] and not why[it] then
        local no, st = WhyNot(it, e, s, log, level)
        if no then why[it] = no else new[it] = st end
      end
    end
  end
  judge(ITEM)
  judge(EX)
  local old, levelUp = want, lastLevel ~= level
  want, reason, lastLog, lastLevel = new, why, log, level
  local changed, any = {}, false
  for it, st in pairs(new) do if old[it] ~= st then changed[it] = true any = true end end
  for it in pairs(old) do if not new[it] then changed[it] = true any = true end end
  stat.runs = stat.runs + 1
  if t0 then stat.ms = stat.ms + (debugprofilestop() - t0) end
  if not (any or levelUp) then return end
  for unit, p in pairs(plates) do
    local list = p.list or {}
    local hit = levelUp and #list > 1 -- 레벨이 바뀌면 대표 아이콘 순서가 달라질 수 있음
    for _, it in ipairs(list) do if changed[it] then hit = true end end
    if hit then Attach(unit) end
  end
end

-- 0.5초 묶음. logOnly = QUEST_LOG_UPDATE만 왔을 때: 목록의 퀘스트가 그대로면 계산하지 않음
local pending, pendingFull = false, false
local function Schedule(logOnly)
  if not logOnly then pendingFull = true end
  if pending then return end
  pending = true
  local function run()
    local full = pendingFull
    pending, pendingFull = false, false
    local ok, err = pcall(function()
      local log = ReadLogSet()
      if not full and SameSet(log, lastLog) then stat.skipped = stat.skipped + 1 return end
      Recompute(log)
    end)
    if not ok and KQG.ReportBug then KQG.ReportBug("시작아이템", err, "") end
  end
  if C_Timer and C_Timer.After then C_Timer.After(0.5, run) else run() end
end

-- 이 몬스터가 떨어뜨리는 시작 아이템 전부 (없으면 nil)
local function ListOf(npcId)
  if not npcId then return nil end
  local a, b = NPC[npcId], EXNPC[npcId]
  if not (a and b) then return a or b end
  local out = {}
  for _, it in ipairs(a) do out[#out + 1] = it end
  for _, it in ipairs(b) do out[#out + 1] = it end
  return out
end

-- 추천 엔진(KQG.RecEngine, 있을 때만)의 등급을 읽음. 무거울 수 있어 다시 계산할 때마다 한 번만, 필요할 때 만듦
local REC_RANK = { top = 4, rec = 3, cond = 2, later = 1 }
local recMap, recRun
local function RecRank(qid)
  if recRun ~= stat.runs then
    recMap, recRun = {}, stat.runs
    local e = KQG.RecEngine
    local ok, all = false, nil
    if type(e) == "table" and type(e.All) == "function" then ok, all = pcall(e.All) end
    for _, ev in ipairs(ok and type(all) == "table" and all or {}) do
      local rank, entry = REC_RANK[ev.grade] or 0, ev.e
      for _, q in ipairs(type(entry) == "table" and type(entry.steps) == "table" and entry.steps or {}) do
        for _, id in ipairs(type(q) == "table" and q or { q }) do -- 한 단계가 진영별 번호 묶음일 수 있음
          if type(id) == "number" and rank > (recMap[id] or 0) then recMap[id] = rank end
        end
      end
    end
  end
  return recMap[qid] or 0
end

-- 이 몬스터가 떨어뜨리는 원하는 아이템 (대표로 보일 순서, 없으면 nil)
--   추천 등급 높은 것 → 요구 레벨이 내 레벨에 가까운 것 → 떨어뜨리는 몬스터가 적은 것 → 아이템 번호
local function ItemsFor(npcId)
  local out
  for _, it in ipairs(ListOf(npcId) or {}) do
    if want[it] then
      out = out or {}
      out[#out + 1] = it
    end
  end
  if out and #out > 1 then
    local level, key = PlayerLevel(), {}
    for _, it in ipairs(out) do
      local e = InfoOf(it)
      key[it] = { -RecRank(e[1]), math.abs((MinLevel(e[1]) or level) - level), e[2] or 0, it }
    end
    table.sort(out, function(a, b)
      local x, y = key[a], key[b]
      for i = 1, 4 do if x[i] ~= y[i] then return x[i] < y[i] end end
      return false
    end)
  end
  return out
end

-- ===== 툴팁 줄 (몬스터 툴팁·아이콘 툴팁이 같이 씀, 최대 4줄) =====
local function IconTag(it) return "|T" .. tostring(ItemIcon(it)) .. ":14|t " end
local function AddTip(tt, items)
  local it = items[1]
  local e = InfoOf(it) or {}
  tt:AddLine(IconTag(it) .. ItemName(it), T.text[1], T.text[2], T.text[3])
  local mn = MinLevel(e[1])
  local gray = want[it] == "gray"
  local c = gray and T.muted or T.gold
  tt:AddLine("퀘스트 시작: 「" .. QTitle(e[1]) .. "」" .. ((mn and mn > PlayerLevel()) and (" · " .. mn .. "레벨부터") or "")
    .. (gray and " · 회색" or ""), c[1], c[2], c[3], true)
  local n = e[2] or 0
  tt:AddLine((n > 1 and ("이 몬스터 외 " .. (n - 1) .. "종이 떨어뜨림") or "이 몬스터만 떨어뜨림")
    .. " · 자료 검증: " .. GRADE_KO[GradeOf(it)] .. " (Questie)", T.muted[1], T.muted[2], T.muted[3], true)
  local two = items[2]
  if two then
    tt:AddLine("(+" .. (#items - 1) .. ") " .. IconTag(two) .. ItemName(two) .. " → 「" .. QTitle(InfoOf(two)[1]) .. "」"
      .. (#items > 2 and (" 외 " .. (#items - 2)) or ""), T.text2[1], T.text2[2], T.text2[3], true)
  end
end

-- ===== 이름표 아이콘 =====
local pool = {}

-- 아이콘 툴팁: 설정 "아이콘에 마우스"를 켰을 때만 (기본 꺼짐, 0.94.0)
local function IconTip(self)
  local it = self.item
  if not (it and GameTooltip and GameTooltip.SetOwner) then return end
  -- (0.66.4) 주인은 아이콘이 아니라 UIParent(마우스 옆에 띄움). 아이콘은 이름표에 붙어 크기를 잴 수 없는 영역이라,
  -- 주인이 아이콘이면 툴팁이 닫힐 때 다른 애드온(DaylightUI_Tooltip)이 부르는 IsMouseOver가 막혀 오류가 났습니다.
  GameTooltip:SetOwner(UIParent, "ANCHOR_CURSOR")
  AddTip(GameTooltip, { it })
  GameTooltip:Show()
  local tip = GameTooltip
  tip.kqgIconTip = self   -- 다른 애드온이 툴팁을 다시 쓰면 OnTooltipCleared에서 지워짐
end
-- (0.58.2, 0.66.4) 이 아이콘이 띄운 툴팁만 닫습니다. 표시(kqgIconTip)가 이 아이콘이고 주인이 그대로 UIParent일 때만.
local function IconLeave(self)
  local tip = GameTooltip
  if not (tip and tip.Hide) or tip.kqgIconTip ~= self then return end
  tip.kqgIconTip = nil
  local ok, mine = pcall(function() return tip.GetOwner ~= nil and tip:GetOwner() == UIParent end)
  if not ok or not mine then return end
  tip:Hide()
end

-- 마우스는 툴팁에만 쓰고, 클릭은 이름표로 지나가게 합니다(함수가 없으면 마우스를 받지 않음).
local function SetMouse(b, on)
  on = on and b.SetMouseClickEnabled ~= nil and b.SetMouseMotionEnabled ~= nil
  b:EnableMouse(on and true or false)
  if on then
    b:SetMouseClickEnabled(false)
    b:SetMouseMotionEnabled(true)
  end
end

local function NewIcon(h)
  local b = CreateFrame("Frame", nil, h)
  b.edge = b:CreateTexture(nil, "BACKGROUND") -- 1픽셀 어두운 테두리
  b.edge:SetPoint("TOPLEFT", b, "TOPLEFT", -1, 1)
  b.edge:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 1, -1)
  S.Solid(b.edge, T.bg0, 1)
  b.tex = b:CreateTexture(nil, "ARTWORK")
  b.tex:SetAllPoints(b)
  if b.tex.SetTexCoord then b.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
  b:SetScript("OnEnter", IconTip)
  b:SetScript("OnLeave", IconLeave)
  SetMouse(b, false)
  return b
end

local function Acquire()
  local h = table.remove(pool)
  if h then return h end
  h = CreateFrame("Frame", nil, UIParent)
  h.icons = {}
  -- 배지는 아이콘(자식 프레임)보다 위에 그려지도록 따로 둔 프레임에
  h.over = CreateFrame("Frame", nil, h)
  h.over:SetAllPoints(h)
  h.over:EnableMouse(false)
  h.markBg = h.over:CreateTexture(nil, "ARTWORK")
  S.Solid(h.markBg, T.bg0, 0.9)
  h.mark = h.over:CreateFontString(nil, "OVERLAY") -- 퀘스트 표시라 금색 (사용자 승인 안 A, 2026-12-13)
  S.Font(h.mark, true, 9, "OUTLINE")
  h.mark:SetPoint("CENTER", h.markBg, "CENTER", 0, 0)
  h.mark:SetText("!")
  S.Ink(h.mark, T.gold)
  h.count = h.over:CreateFontString(nil, "OVERLAY")
  S.Font(h.count, true, 10, "OUTLINE")
  S.Ink(h.count, T.text)
  return h
end

local function Detach(unit)
  local p = plates[unit]
  local h = p and p.holder
  if not h then return end
  p.holder = nil
  h:Hide()
  h:ClearAllPoints()
  h:SetParent(UIParent)
  h.unit = nil
  for _, b in ipairs(h.icons) do b.item = nil b:Hide() end
  pool[#pool + 1] = h
end

local function PlateOf(unit)
  local get = C_NamePlate and C_NamePlate.GetNamePlateForUnit
  if type(get) ~= "function" then return nil end
  local ok, plate = pcall(get, unit)
  if ok and type(plate) == "table" then return plate end
  return nil
end

-- 붙일 수 있는 영역인지 (막힌 영역이 아니고, 숨겨져 있지 않음)
local function Usable(f)
  if type(f) ~= "table" or type(f.IsShown) ~= "function" then return false end
  if type(f.IsForbidden) == "function" then
    local ok, no = pcall(f.IsForbidden, f)
    if not ok or no then return false end
  end
  local ok, on = pcall(f.IsShown, f)
  return ok and Plain(on) ~= false
end

-- 아이콘을 붙일 기준 (0.94.0): DaylightUI 이름표 → 게임 이름표의 이름 글자 → 체력 막대 → 이름표 틀. 옆에 붙일 때는 체력 막대 먼저
local function AnchorOf(unit, plate, side)
  if KQG.DaylightPlateAnchor then
    local ok, r = pcall(KQG.DaylightPlateAnchor, unit, side)
    if ok and r then return r end
  end
  local uf = plate.UnitFrame
  if Usable(uf) and uf.GetParent and uf:GetParent() == plate then -- 다른 애드온이 떼어 숨긴 이름표는 쓰지 않음
    local a, b = uf.name, uf.healthBar
    if side then a, b = b, a end
    if Usable(a) then return a end
    if Usable(b) then return b end
  end
  return plate
end

local function Place(h, unit, plate, s)
  local x, y = s.x or 0, s.y or 0
  local side = s.pos == "left" or s.pos == "right"
  local function put(to)
    h:ClearAllPoints()
    if s.pos == "left" then
      h:SetPoint("RIGHT", to, "LEFT", x - 3, y)
    elseif s.pos == "right" then
      h:SetPoint("LEFT", to, "RIGHT", x + 3, y)
    else
      h:SetPoint("BOTTOM", to, "TOP", x, y + (to == plate and 0 or 2))
    end
  end
  local to = AnchorOf(unit, plate, side)
  if not pcall(put, to) and to ~= plate then put(plate) end
end

local function Layout(h, items, s, unit, plate)
  local n = #items
  local shown = (s.mode == "row") and math.min(n, MAX_ICONS) or 1
  local size = s.size or DEFAULTS.size
  if shown > 1 then size = math.floor(size * 0.8 + 0.5) end -- 여러 개면 작게
  local gap = 3
  local lv = (plate.GetFrameLevel and tonumber((Plain(plate:GetFrameLevel()))) or 0) + 20
  h:SetFrameLevel(lv)
  for i = 1, shown do
    local b = h.icons[i]
    if not b then b = NewIcon(h) h.icons[i] = b end
    b.item = items[i]
    b:SetFrameLevel(lv + 1)
    b:SetSize(size, size)
    b:ClearAllPoints()
    b:SetPoint("LEFT", h, "LEFT", (i - 1) * (size + gap), 0)
    b.tex:SetTexture(ItemIcon(items[i]))
    b.tex:SetAlpha(want[items[i]] == "gray" and GRAY_ALPHA or 1)
    SetMouse(b, s.mouse == true)
    b:Show()
  end
  for i = shown + 1, #h.icons do h.icons[i].item = nil h.icons[i]:Hide() end
  h.over:SetFrameLevel(lv + 5)
  local last = h.icons[shown]
  local m = math.max(8, math.floor(size * 0.45 + 0.5))
  h.markBg:SetSize(m, m)
  h.markBg:ClearAllPoints()
  h.markBg:SetPoint("TOPRIGHT", last, "TOPRIGHT", 3, 3)
  S.Font(h.mark, true, m + 1, "OUTLINE")
  if n > shown then
    h.count:ClearAllPoints()
    h.count:SetPoint("BOTTOMRIGHT", last, "BOTTOMRIGHT", 4, -3)
    h.count:SetText("+" .. (n - shown))
    h.count:Show()
  else
    h.count:SetText("")
    h.count:Hide()
  end
  h:SetSize(shown * size + (shown - 1) * gap, size)
  Place(h, unit, plate, s)
end

-- 이름표를 자료에 맞춰 등록 (GUID가 바뀌었을 때도). 자료에 없는 몬스터·비밀값이면 false
local function Register(unit)
  local guid, secret = GuidOf(unit)
  if secret then
    stat.secret = stat.secret + 1
    waiting[unit] = true
  end
  local npc = guid and KQG.NpcIdFromGUID(guid)
  local list = ListOf(npc)
  if not list then
    Detach(unit)
    plates[unit] = nil
    return false
  end
  local p = plates[unit] or {}
  plates[unit] = p
  p.guid, p.npc, p.list = guid, npc, list
  return true
end

Attach = function(unit)
  local p = plates[unit]
  if not p then return end
  -- 같은 이름표 유닛에 다른 몬스터가 들어왔으면(제거 이벤트를 놓쳤을 때) 새로 등록
  if GuidOf(unit) ~= p.guid then
    if not Register(unit) then return end
    p = plates[unit]
  end
  local s = Settings()
  local items = s and not s.off and ItemsFor(p.npc)
  local plate = items and not Dead(unit) and not Friendly(unit) and PlateOf(unit)
  if not plate then Detach(unit) return end
  local h = p.holder or Acquire()
  p.holder = h
  h.unit = unit
  h:SetParent(plate)
  Layout(h, items, s, unit, plate)
  h:Show()
  stat.drawn = stat.drawn + 1
end

local function Units(t)
  local out = {}
  for unit in pairs(t) do out[#out + 1] = unit end
  return out
end

RefreshAll = function()
  for _, unit in ipairs(Units(plates)) do Attach(unit) end
end

local function PlateAdded(unit)
  Detach(unit)
  plates[unit], waiting[unit] = nil, nil
  if InInstance() then waiting[unit] = true return end -- 나가면 다시 봄
  if Register(unit) then Attach(unit) end
end

local function PlateRemoved(unit)
  Detach(unit)
  plates[unit], waiting[unit] = nil, nil
end

-- 못 봤던 이름표 다시 보기 (전투 끝·지역 이동). 인스턴스 안이면 붙인 것을 모두 거둠
local function Retry()
  if InInstance() then
    for _, unit in ipairs(Units(plates)) do Detach(unit) plates[unit] = nil waiting[unit] = true end
    return
  end
  for _, unit in ipairs(Units(waiting)) do PlateAdded(unit) end
end

-- DaylightUI 이름표가 이 유닛에 붙거나 떨어진 뒤 부름 (DaylightBridge.lua): 붙일 기준만 다시 잡음
KQG.StarterPlateMoved = function(unit)
  local p = type(unit) == "string" and plates[unit]
  if p and p.holder then Attach(unit) end
end

-- ===== 몬스터 툴팁 (이름표가 꺼져 있어도 보임) =====
local function UnitTip(tt)
  local s = Settings()
  if not s or s.off or s.tip == false or tt.kqgStarter then return end
  if not tt.GetUnit then return end
  local ok, _, unit = pcall(tt.GetUnit, tt)
  unit = ok and Plain(unit) or nil
  if not unit then return end
  local items = ItemsFor(KQG.NpcIdFromGUID((GuidOf(unit))))
  if not items or Friendly(unit) then return end
  tt.kqgStarter = true
  AddTip(tt, items)
  tt:Show()
end

local hooked = false
if GameTooltip and GameTooltip.HookScript then
  pcall(function()
    GameTooltip:HookScript("OnTooltipSetUnit", function(tt) pcall(UnitTip, tt) end)
    GameTooltip:HookScript("OnTooltipCleared", function(tt) tt.kqgStarter = nil; tt.kqgIconTip = nil end)
    hooked = true
  end)
end
if not hooked and TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType
    and Enum.TooltipDataType.Unit then
  pcall(TooltipDataProcessor.AddTooltipPostCall, Enum.TooltipDataType.Unit, function(tt)
    if tt ~= GameTooltip then return end
    pcall(UnitTip, tt)
  end)
end

-- ===== 이벤트 =====
local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_TURNED_IN",
    "QUEST_REMOVED", "BAG_UPDATE_DELAYED", "PLAYER_LEVEL_UP", "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED",
    "UNIT_HEALTH", "UNIT_FACTION", "PLAYER_REGEN_ENABLED", "ZONE_CHANGED_NEW_AREA" }) do
  pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, event, a1)
  local ok, err = pcall(function()
    if event == "NAME_PLATE_UNIT_ADDED" then
      PlateAdded(a1)
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
      PlateRemoved(a1)
    elseif event == "UNIT_HEALTH" then
      local p = plates[a1]
      if p and p.holder and Dead(a1) then Detach(a1) end
    elseif event == "UNIT_FACTION" then
      if plates[a1] then Attach(a1) end
    elseif event == "PLAYER_REGEN_ENABLED" then
      if next(waiting) then Retry() end
    elseif event == "ZONE_CHANGED_NEW_AREA" then
      Retry()
    elseif event == "QUEST_LOG_UPDATE" then
      Schedule(true)
    else
      if event == "QUEST_TURNED_IN" and type(a1) == "number" then turned[a1] = true end
      if event == "PLAYER_ENTERING_WORLD" then
        Retry()
        -- 접속 직후에는 완료 목록이 늦을 수 있어 잠시 뒤 한 번 더 (목록이 그대로면 QUEST_LOG_UPDATE는 건너뛰므로)
        if C_Timer and C_Timer.After then C_Timer.After(5, function() Schedule() end) end
      end
      Schedule()
    end
  end)
  if not ok and KQG.ReportBug then KQG.ReportBug("시작아이템", err, event) end
end)

-- ===== 다른 기능에서 읽는 함수 (0.94.0) =====
local droppers
local function DroppersOf(itemId)
  if not droppers then
    droppers = {}
    for npc, list in pairs(NPC) do
      for _, it in ipairs(list) do
        droppers[it] = droppers[it] or {}
        table.insert(droppers[it], npc)
      end
    end
    for _, l in pairs(droppers) do table.sort(l) end
  end
  local out = {}
  for i, npc in ipairs(droppers[itemId] or {}) do out[i] = npc end
  return out, #out
end

KQG.StarterAPI = {
  -- 이 몬스터가 떨어뜨리는 것 중 지금 원하는 시작 아이템 (대표 순서, 없으면 빈 표)
  ItemsForNpc = function(npcId) return ItemsFor(npcId) or {} end,
  -- 이 아이템을 떨어뜨리는 몬스터 번호 목록, 수 (제외한 아이템은 빈 표)
  DroppersOf = DroppersOf,
  -- "show" | "have" | "log" | "done" | "never" | "pre" | "gray" | "low" | "wide" | "unverified", 자료에 없으면 nil
  Status = function(itemId)
    if not InfoOf(itemId) then return nil end
    return want[itemId] and "show" or reason[itemId]
  end,
  -- "VERIFIED" | "PARTIALLY_VERIFIED" | "UNVERIFIED" | "CONFLICT", 자료에 없으면 nil
  Grade = function(itemId) return InfoOf(itemId) and GRADE_FULL[GradeOf(itemId)] or nil end,
}

-- ===== 설정 바꾸기 (명령·설정 화면이 같이 씀) =====
local JUDGE_KEYS = { wide = true, gray = true, unverified = true } -- 판정이 달라지는 칸
local function Set(key, v)
  local s = Settings()
  if not s then return end
  if key == "on" then s.off = not v or nil else s[key] = v end
  if JUDGE_KEYS[key] then Recompute() elseif key ~= "tip" then RefreshAll() end
end
KQG.StarterSettings = {
  Get = function(key)
    local s = Settings() or DEFAULTS
    if key == "on" then return not s.off end
    return s[key]
  end,
  Set = Set,
}

-- ===== 명령 =====
local STATE_NAME = { log = "목록에 있음", done = "끝냄", never = "받을 수 없음", pre = "선행 퀘스트 남음",
  gray = "회색 퀘스트 숨김", later = "받을 수 있음", have = "가지고 있음", wide = "넓은 지역 드롭 꺼짐",
  low = "레벨 부족", unverified = "미검증 자료" }

local function OnOff(v) return v and "켜짐" or "꺼짐" end

local function Status(s)
  Print("시작 아이템 아이콘 " .. OnOff(not s.off) .. " / 크기 " .. s.size .. " / 위치 " .. (POS_NAME[s.pos] or s.pos)
    .. ((s.x ~= 0 or s.y ~= 0) and (" (" .. s.x .. ", " .. s.y .. ")") or "")
    .. " / 표시 " .. (MODE_NAME[s.mode] or s.mode) .. " / 넓은 지역 드롭 " .. OnOff(s.wide == true)
    .. " / 회색 " .. OnOff(s.gray == true) .. " / 미검증 " .. OnOff(s.unverified == true)
    .. " / 몬스터 툴팁 " .. OnOff(s.tip ~= false) .. " / 아이콘 마우스 " .. OnOff(s.mouse == true))
end

local function Help()
  Print("/kqg 아이콘 — 퀘스트 시작 아이템을 떨어뜨리는 몬스터 이름표 위에 아이템 아이콘을 표시합니다.")
  Print("  /kqg 아이콘 켜기 / 끄기")
  Print("  /kqg 아이콘 크기 숫자 — 12~40 (기본 18)")
  Print("  /kqg 아이콘 위치 위|왼쪽|오른쪽 [가로 세로] — 예: /kqg 아이콘 위치 위 0 8")
  Print("  /kqg 아이콘 표시 하나|나란히 — 한 몬스터가 여러 아이템을 떨어뜨릴 때 (기본 하나 + 남은 개수, 나란히는 2개까지)")
  Print("  /kqg 아이콘 넓은드롭 켜기|끄기 — 몬스터 " .. WIDE .. "종 이상이 떨어뜨리는 아이템 (기본 끔)")
  Print("  /kqg 아이콘 회색 켜기|끄기 — 저레벨 퀘스트 (기본 끔)")
  Print("  /kqg 아이콘 미검증 켜기|끄기 — 자료가 확인되지 않은 아이템 (기본 끔)")
  Print("  /kqg 아이콘 툴팁 켜기|끄기 — 몬스터에 마우스를 올렸을 때 툴팁 줄")
  Print("  /kqg 아이콘 마우스 켜기|끄기 — 아이콘 자체에 마우스를 올려 툴팁 보기 (기본 끔)")
  Print("  /kqg 아이콘 목록 — 지금 찾는 아이템 / 목록 전체 — 표시하지 않는 이유까지")
  Print("  /kqg 아이콘 진단 — 지금 보이는 이름표, 대상의 자료, 비밀값·계산 횟수")
end

local function SortedItems(t)
  local out = {}
  for it in pairs(t) do out[#out + 1] = it end
  table.sort(out)
  return out
end
local function Count(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

-- "아이템(번호) 등급 · 상태, ..." (진단용)
local function Describe(list)
  local out = {}
  for _, it in ipairs(list or {}) do
    out[#out + 1] = ItemName(it) .. "(" .. it .. ") " .. GRADE_KO[GradeOf(it)] .. " · "
      .. (want[it] and "표시" or STATE_NAME[reason[it]] or "계산 전")
  end
  return #out > 0 and table.concat(out, ", ") or "시작 아이템 자료 없음"
end

local function Diagnose()
  local shown, n = 0, 0
  for _, unit in ipairs(SortedItems(plates)) do
    local p = plates[unit]
    n = n + 1
    if p.holder then shown = shown + 1 end
    if n <= 15 then Print("  " .. unit .. " NPC " .. tostring(p.npc) .. ": " .. Describe(p.list) .. (p.holder and " / 표시 중" or "")) end
  end
  -- 대상
  local guid, secret = GuidOf("target")
  if secret then Print("  대상: GUID가 비밀값이라 알 수 없음")
  elseif guid then
    local npc = KQG.NpcIdFromGUID(guid)
    Print("  대상: NPC " .. tostring(npc or "아님") .. ": " .. Describe(ListOf(npc)) .. (Friendly("target") and " / 공격할 수 없는 대상" or ""))
  end
  -- 지금 화면의 이름표 GUID가 읽히는지 (인스턴스 안 확인용)
  local plain, hidden = 0, 0
  for i = 1, 40 do
    local g, sec = GuidOf("nameplate" .. i)
    if sec then hidden = hidden + 1 elseif g then plain = plain + 1 end
  end
  Print("시작 아이템 몬스터 이름표 " .. n .. "개, 아이콘 표시 " .. shown .. "개, 대기 프레임 " .. #pool .. "개")
  Print("화면의 이름표 GUID: 읽힘 " .. plain .. " · 비밀값 " .. hidden .. " / 이번 접속 비밀값 " .. stat.secret .. "회, 다시 볼 이름표 " .. Count(waiting)
    .. "개 / 인스턴스 " .. (InInstance() and "안(이름표 표시 쉼)" or "밖"))
  Print("비밀값 검사 " .. (type(issecretvalue) == "function" and "있음" or "없음")
    .. " / 이름표 API " .. ((C_NamePlate and C_NamePlate.GetNamePlateForUnit) and "있음" or "없음"))
  Print("다시 계산 " .. stat.runs .. "회, 평균 "
    .. ((type(debugprofilestop) == "function" and stat.runs > 0) and string.format("%.2fms", stat.ms / stat.runs) or "잴 수 없음")
    .. " / 퀘스트 목록이 그대로라 건너뜀 " .. stat.skipped .. "회 / 아이콘 그리기 " .. stat.drawn .. "회")
  Print("자료: QuestieDB " .. tostring(SD.src or "?") .. ", 아이템 " .. Count(ITEM) .. "개 (넓은 드롭 " .. Count(WIDE_SET)
    .. ", 인스턴스 전용 " .. Count(INST) .. "), 제외 " .. Count(EX) .. "개")
end

-- 켜기/끄기 칸 (말이 없으면 반대로)
local TOGGLE = { ["넓은드롭"] = "wide", wide = "wide", ["회색"] = "gray", gray = "gray", ["미검증"] = "unverified",
  unverified = "unverified", ["툴팁"] = "tip", tip = "tip", ["마우스"] = "mouse", mouse = "mouse" }

KQG.StarterCommand = function(arg)
  local s = Settings()
  if not s then return end
  arg = arg or ""
  local cmd, rest = arg:match("^(%S+)%s*(.-)%s*$")
  cmd = cmd or ""
  local function on(word)
    if word == "켜기" or word == "on" then return true end
    if word == "끄기" or word == "off" then return false end
    return nil
  end
  if cmd == "" then
    Status(s)
    Print("도움말: /kqg 아이콘 도움")
  elseif cmd == "도움" or cmd == "help" then
    Help()
  elseif on(cmd) ~= nil then
    Set("on", on(cmd))
    Status(s)
  elseif cmd == "크기" or cmd == "size" then
    local n = tonumber(rest)
    if not n then Print("크기는 숫자로 적어 주세요. 예: /kqg 아이콘 크기 24") return end
    Set("size", math.max(12, math.min(40, math.floor(n + 0.5))))
    Status(s)
  elseif cmd == "위치" or cmd == "pos" then
    local w, x, y = rest:match("^(%S+)%s*(%-?[%d%.]*)%s*(%-?[%d%.]*)$")
    local map = { ["위"] = "top", top = "top", ["왼쪽"] = "left", left = "left", ["오른쪽"] = "right", right = "right" }
    if not (w and map[w]) then Print("위치는 위, 왼쪽, 오른쪽 중 하나입니다. 예: /kqg 아이콘 위치 위 0 8") return end
    s.x = tonumber(x) or 0
    s.y = tonumber(y) or 0
    Set("pos", map[w])
    Status(s)
  elseif cmd == "표시" or cmd == "mode" then
    local map = { ["나란히"] = "row", row = "row", ["하나"] = "one", one = "one" }
    if not map[rest] then Print("표시는 나란히 또는 하나입니다.") return end
    Set("mode", map[rest])
    Status(s)
  elseif TOGGLE[cmd] then
    local key = TOGGLE[cmd]
    local v = on(rest)
    if v == nil then v = not s[key] end
    Set(key, v)
    Status(s)
  elseif cmd == "목록" or cmd == "list" then
    Recompute()
    local all = (rest == "전체" or rest == "all")
    local list = SortedItems(want)
    Print("찾는 시작 아이템 " .. #list .. "개 (자료 " .. Count(ITEM) .. "개)")
    for i, it in ipairs(list) do
      if i > 30 then Print("  …") break end
      local e = InfoOf(it)
      Print("  " .. ItemName(it) .. " (" .. it .. ") → " .. QTitle(e[1]) .. " / 몬스터 " .. e[2] .. "종 / " .. GRADE_KO[GradeOf(it)]
        .. (want[it] == "gray" and " / 회색" or "") .. (INST[it] and " / 던전·공격대 안(이름표 대신 던전 창 [보스별])" or ""))
    end
    if all then
      local shown = 0
      for _, it in ipairs(SortedItems(reason)) do
        if reason[it] ~= "never" then
          shown = shown + 1
          if shown <= 40 then Print("  [안 보임] " .. ItemName(it) .. " → " .. QTitle(InfoOf(it)[1]) .. ": " .. (STATE_NAME[reason[it]] or reason[it])) end
        end
      end
    end
  elseif cmd == "진단" or cmd == "debug" then
    Diagnose()
  else
    Help()
  end
end

-- 시험용
KQG.StarterWant = function() return want end
KQG.StarterRecompute = function() Recompute() end
KQG.StarterStat = function() return stat, plates, waiting end
