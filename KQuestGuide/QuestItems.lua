-- 쓰지 않는 퀘스트 아이템 표시
-- 가방/은행 슬롯의 퀘스트 아이템 중 "확실히 더 이상 필요 없는 것"에만 빨간 표시를 얹습니다.
-- (0.35.0) 아이템 번호로 판단합니다. 자료: QuestItemData.lua(QuestieDB 포에버 데이터에서 뽑은 "아이템 → 퀘스트")
-- 판정 기준 (보수적, 모르면 표시하지 않음):
--   * 대상: 분류가 '퀘스트'(12)인 아이템, 또는 '기타'(15) 중 QuestItemData.lua에 있는 것(잡동사니 하위 분류만 들어 있음)
--   * 쓰는 퀘스트(목표·필요 아이템·시작할 때 받는 아이템)나 이 아이템으로 시작하는 퀘스트가
--       - 퀘스트 목록에 있거나, 목록에 있는 퀘스트의 목표 글에 아이템 이름이 있으면: 표시 안 함 (쓰는 중)
--       - 아직 안 했고 받을 수 있으면: 표시 안 함 (나중에 씀). 회색(저레벨) 퀘스트도 그대로 둡니다(툴팁에만 알림)
--       - 모두 끝냈거나 받을 수 없으면(종족·직업·진영, 받을 수 없음 표시, 최대 레벨 초과, 같이 할 수 없는 퀘스트를 끝냄): 빨강
--   * 쓰는 퀘스트 없이 보상으로만 받는 기념품: 그 보상 퀘스트 중 하나를 끝냈으면 빨강
--   * 연결된 퀘스트 자료가 없는 아이템(자료에 0): 빨강 (회색 품질은 제외)
--   * 자료에 없는 아이템은 예전처럼 목표 자료(Objectives)의 아이템 이름으로만 판단합니다.
-- (0.49.0) 실제 기능 보호와 "검증 필요":
--   * 클래식 계열은 탈것·애완동물·침낭 같은 사용 아이템도 분류가 15(기타)-0(잡동사니)입니다.
--     그래서 "보상으로만 받는 잡동사니 = 기념품"이라는 가정이 틀렸습니다(아늑한 침낭 211527이 빨강이던 원인).
--   * 빨강 후보가 되면 먼저 실제 기능을 봅니다(Protect): 착용 가능·제작 재료·비밀값이면 언제나 보호,
--     사용 효과는 퀘스트 분류(12)가 아니거나 근거가 약할 때(보상 기념품·자료 없음) 보호합니다.
--     퀘스트 분류(12)의 사용 효과 아이템은 퀘스트 도구라서, 쓰는 퀘스트를 끝냈으면 빨강으로 두고 툴팁에 알립니다.
--   * 기능이 없어도 보상 기념품·자료 없음은 빨강이 아니라 "검증 필요"(보라)로 보여 줍니다.
--   * 빨강 = "이 아이템을 쓰는 퀘스트를 모두 끝냈거나 받을 수 없다"는 근거가 있는 정리 후보입니다(지워도 된다는 보장은 아님).
local KQG = KQG
if not KQG then return end

local Q, F = KQG.Q, KQG.F
local OBJ = KQG_OBJ or {}
local QD = KQG.QItemData or {}
local ITEMS = QD.items or {}
local QX = QD.quests or {}

local function db() return KQG.DB() end
local function Print(m) if KQG.Print then KQG.Print(m) end end

-- 이 클라이언트에 전역 아이템 함수가 없을 수 있어 C_Item 쪽도 함께 확인한다
local function InfoInstant(x)
  local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not f then return nil end
  return f(x)
end
local function ItemName(x)
  local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if not f then return nil end
  return (f(x))
end
local function ItemQuality(x)
  local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if not f then return nil end
  local _, _, q = f(x)
  return q
end
local function SlotItemID(bag, slot)
  if C_Container and C_Container.GetContainerItemID then return C_Container.GetContainerItemID(bag, slot) end
  if GetContainerItemID then return GetContainerItemID(bag, slot) end
  return nil
end

-- (0.49.0) 실제 기능 보호 ------------------------------------------------------
-- 비밀값이면 비교만 해도 오류가 날 수 있어 따로 봅니다
local function IsSecret(v)
  local f = rawget(_G, "issecretvalue")
  if type(f) ~= "function" then return false end
  local ok, s = pcall(f, v)
  return ok and s == true
end
-- 사용 효과: GetItemSpell이 주문 이름이나 번호를 주면 있음. 함수가 없거나 오류면 nil(모름)
local function HasUseSpell(id)
  local f = (C_Item and C_Item.GetItemSpell) or rawget(_G, "GetItemSpell")
  if type(f) ~= "function" then return nil end
  local ok, sname, sid = pcall(f, id)
  if not ok then return nil end
  if IsSecret(sname) or IsSecret(sid) then return "secret" end
  if (type(sname) == "string" and sname ~= "") or (type(sid) == "number" and sid > 0) then return true end
  return false
end
-- 착용 가능: 장착 칸(INVTYPE_…)이 있거나 IsEquippableItem이 참
local function IsEquippable(id)
  local _, _, _, loc = InfoInstant(id)
  if type(loc) == "string" and loc ~= "" and loc ~= "INVTYPE_NON_EQUIP" and loc ~= "INVTYPE_NON_EQUIP_IGNORE" then return true end
  local f = (C_Item and C_Item.IsEquippableItem) or rawget(_G, "IsEquippableItem")
  if type(f) ~= "function" then return false end
  local ok, r = pcall(f, id)
  return ok and r == true
end
-- 제작 재료: GetItemInfo 17번째 값(isCraftingReagent). 이 클라이언트가 주는지는 게임 확인 필요
local function IsReagent(id)
  local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if not f then return false end
  local ok, r = pcall(function() return select(17, f(id)) end)
  return ok and r == true
end
-- 돌려줌: "equip" | "reagent" | "secret" | "use" | nil
local function Protect(id)
  if IsEquippable(id) then return "equip" end
  if IsReagent(id) then return "reagent" end
  local u = HasUseSpell(id)
  if u == "secret" then return "secret" end
  if u then return "use" end
  return nil
end

-- 이름 -> 쓰이는 퀘스트 목록 (수집 목표만)
local nameIndex
local function BuildIndex()
  nameIndex = {}
  for qid, list in pairs(OBJ) do
    for _, o in ipairs(list) do
      if o[1] == "i" and o[2] then
        local t = nameIndex[o[2]]
        if not t then t = {} nameIndex[o[2]] = t end
        t[#t + 1] = qid
      end
    end
  end
end

local function QName(qid)
  local r = Q[qid]
  return r and r[F.NAME] or ("퀘스트 " .. tostring(qid))
end

local function PlayerLevel()
  local lv = UnitLevel and UnitLevel("player")
  if type(lv) ~= "number" then return 1 end
  return lv
end

-- 퀘스트 하나의 상태: "log"(목록에 있음) | "done"(끝냄) | "never"(받을 수 없음) | "gray"(회색) | "later"(나중에 할 수 있음)
local function QuestState(qid, log, level)
  if log[qid] then return "log" end
  local r = Q[qid]
  local flags = r and r[F.FLAGS]
  if flags and math.floor(flags) % 2 == 1 then return "later" end -- 반복 퀘스트는 또 할 수 있음
  if KQG.IsDone(qid) then return "done" end
  if r then
    if KQG.Bit then
      if not KQG.Bit(r[F.RACES], KQG.RaceBit()) then return "never" end
      if not KQG.Bit(r[F.CLASSES], KQG.ClassBit()) then return "never" end
    end
    local s = r[F.START]
    local fr = s and s[7]
    local me = KQG.Faction and KQG.Faction()
    if fr and fr ~= "" and me and not string.find(fr, me, 1, true) then return "never" end
    if r.bl == "x" then return "never" end -- BlockData.lua: 받을 수 없음 (축제 "e"는 다시 열리므로 그대로 둠)
    if r[F.MAXLVL] and level > r[F.MAXLVL] then return "never" end
    if type(r[F.EXCL]) == "table" then
      for _, e in ipairs(r[F.EXCL]) do if e ~= qid and KQG.IsDone(e) then return "never" end end
    end
    if KQG.IsGrayLevel and KQG.IsGrayLevel(r[F.LVL], level) then
      if not (KQG.ChainLeadsToFit and KQG.ChainLeadsToFit(qid, level)) then return "gray" end
    end
    return "later"
  end
  local x = QX[qid]
  if x == "x" then return "never" end
  if type(x) == "table" then
    if KQG.Bit then
      if not KQG.Bit(x[2], KQG.RaceBit()) then return "never" end
      if not KQG.Bit(x[3], KQG.ClassBit()) then return "never" end
    end
    if KQG.IsGrayLevel and KQG.IsGrayLevel(x[1], level) then return "gray" end
  end
  return "later" -- 모르는 퀘스트는 나중에 쓰는 것으로 봄
end
-- (0.38.0) StarterIcons.lua(시작 아이템 아이콘)도 같은 판정을 씁니다
KQG.QuestState = QuestState

-- 퀘스트 목록에 있는 퀘스트의 목표 글 (아이템 이름이 들어 있으면 쓰는 중으로 봄)
local logTexts, logTextsAt
local function LogTexts(log)
  local now = GetTime and GetTime() or 0
  if logTexts and logTextsAt and now - logTextsAt < 1 then return logTexts end
  logTexts, logTextsAt = {}, now
  local f = C_QuestLog and C_QuestLog.GetQuestObjectives
  if type(f) ~= "function" then return logTexts end
  for qid in pairs(log) do
    local ok, objs = pcall(f, qid)
    if ok and type(objs) == "table" then
      for _, o in ipairs(objs) do
        local t = type(o) == "table" and o.text
        if type(t) == "string" then logTexts[#logTexts + 1] = { qid, t } end
      end
    end
  end
  return logTexts
end
local function LogMentions(name, log)
  if not name or name == "" then return nil end
  for _, e in ipairs(LogTexts(log)) do
    if string.find(e[2], name, 1, true) then return e[1] end
  end
  return nil
end

-- 판정 결과
--   verdict: "unused"(빨강) | "inuse"(쓰는 중) | "later"(나중에 씀) | "gray"(회색 퀘스트에만 쓰임) | nil(판단 안 함)
--   names: 관련 퀘스트 이름 목록
--   why(빨강일 때): "done"(쓰는 퀘스트를 끝냄) | "never"(받을 수 없음) | "reward"(보상 기념품) | "nodata"(연결된 퀘스트 자료 없음)
local function Judge(id, name)
  local entry = id and ITEMS[id]
  local log = KQG.LogSet and KQG.LogSet() or {}
  local level = PlayerLevel()
  local inLogQ = LogMentions(name, log)
  if inLogQ then return "inuse", { QName(inLogQ) } end

  -- 쓰는 퀘스트: 자료의 번호 + 목표 자료(Objectives)의 이름
  local uses, seen = {}, {}
  local function add(q) if q and not seen[q] then seen[q] = true uses[#uses + 1] = q end end
  if type(entry) == "table" and entry[1] then for _, q in ipairs(entry[1]) do add(q) end end
  if name then
    if not nameIndex then BuildIndex() end
    for _, q in ipairs(nameIndex[name] or {}) do add(q) end
  end
  local start = type(entry) == "table" and entry[3] or nil

  if #uses == 0 and not start then
    if entry == 0 then
      local qual = ItemQuality(id)
      if qual == nil or qual < 1 then return nil end
      return "unused", {}, "nodata"
    end
    if type(entry) == "table" and entry[2] then
      local names, anyDone = {}, false
      for _, q in ipairs(entry[2]) do
        if log[q] then return "inuse", { QName(q) } end
        if KQG.IsDone(q) then anyDone = true names[#names + 1] = QName(q) end
      end
      if anyDone then return "unused", names, "reward" end
    end
    return nil
  end

  local laterN, grayN, doneN, neverN = {}, {}, {}, {}
  local function check(q)
    local st = QuestState(q, log, level)
    if st == "log" then return true end
    if st == "later" then laterN[#laterN + 1] = QName(q)
    elseif st == "gray" then grayN[#grayN + 1] = QName(q)
    elseif st == "done" then doneN[#doneN + 1] = QName(q)
    else neverN[#neverN + 1] = QName(q) end
  end
  for _, q in ipairs(uses) do
    if check(q) then return "inuse", { QName(q) } end
  end
  if start and not seen[start] then
    if check(start) then return "inuse", { QName(start) } end
  end
  if #laterN > 0 then return "later", laterN end
  if #grayN > 0 then return "gray", grayN end
  if #doneN > 0 then return "unused", doneN, "done" end
  return "unused", neverN, "never"
end

-- 판단할 아이템인지: 퀘스트 분류(12), 또는 자료에 있는 기타 분류(15)
local function IsTarget(id)
  local _, _, _, _, _, classID = InfoInstant(id)
  if classID == 12 then return true, 12 end
  if classID == 15 and ITEMS[id] ~= nil then return true, 15 end
  return false
end

-- (0.49.0) 빨강 후보를 실제 기능과 근거의 세기로 다시 나눔
--   돌려줌: verdict, names, why, prot(보호한 이유 또는 퀘스트 도구 "tool")
--   verdict "useful" = 실제 기능이 있어 정리 대상에서 뺌, "review" = 근거가 약해 검증 필요
local WEAK = { reward = true, nodata = true }
local function Refine(id, cls, v, names, why)
  if v ~= "unused" then return v, names, why end
  local p = Protect(id)
  if p == "equip" or p == "reagent" or p == "secret" then return "useful", names, why, p end
  if p == "use" then
    if cls ~= 12 or WEAK[why] then return "useful", names, why, p end
    return v, names, why, "tool" -- 퀘스트 분류의 사용 아이템: 퀘스트 도구로 보고 빨강 유지
  end
  if WEAK[why] then return "review", names, why end
  return v, names, why
end

-- 한 번 훑는 동안 같은 아이템은 다시 계산하지 않음
local scanCache
local function Verdict(id)
  if not id then return nil end
  local target, cls = IsTarget(id)
  if not target then return nil end
  local name = ItemName(id)
  if not name then return nil end
  if scanCache and scanCache[id] then return unpack(scanCache[id], 1, 4) end
  local v, names, why, prot = Refine(id, cls, Judge(id, name))
  if scanCache then scanCache[id] = { v, names, why, prot } end
  return v, names, why, prot
end
local function ItemVerdict(id) return (Verdict(id)) end
KQG.ItemVerdict = ItemVerdict
KQG.ItemJudge = Verdict

-- ===== 슬롯 표시 =====
local overlays = {}
-- 색: 빨강 = 정리 후보, 보라 = 검증 필요 (0.49.0)
local COLOR = { unused = { 0.85, 0.05, 0.05, 0.50 }, review = { 0.55, 0.25, 0.85, 0.45 } }
local function Overlay(btn, kind)
  local o = rawget(btn, "KQGRed")
  if not o then
    o = btn:CreateTexture(nil, "OVERLAY", nil, 7)
    o:SetAllPoints(btn)
    o:Hide()
    btn.KQGRed = o
    overlays[#overlays + 1] = o
  end
  local c = COLOR[kind] or COLOR.unused
  if rawget(o, "kqgKind") ~= kind then
    if o.SetColorTexture then o:SetColorTexture(c[1], c[2], c[3], c[4]) else o:SetTexture(c[1], c[2], c[3], c[4]) end
    o.kqgKind = kind
  end
  return o
end

local stat = { frames = 0, combined = 0, bank = 0, dui = 0, buttons = 0, marked = 0, review = 0 }

-- (0.35.0) DaylightUI_Bags 가방·은행 창: 공개 API(DaylightUI.API 1.3 이상)의 "bagslot" 칸에 그립니다.
--   API.Frames("bagslot")는 칸과 "가방:칸" 이름을 돌려주고(다른 캐릭터 가방 미리보기는 빠짐),
--   API.Attach(칸)는 그 칸 위에 얹는 KQuestGuide 전용 틀을 돌려줍니다. DaylightUI 칸은 직접 건드리지 않습니다.
local function DUIApi()
  local dui = rawget(_G, "DaylightUI")
  local api = type(dui) == "table" and dui.API
  if type(api) ~= "table" or api.major ~= 1 then return nil end
  if type(api.Frames) ~= "function" or type(api.Attach) ~= "function" then return nil end
  return api
end
local function DUISlot(unit)
  if type(unit) ~= "string" then return nil end
  local b, s = string.match(unit, "^(%-?%d+):(%d+)$")
  if not b then return nil end
  return tonumber(b), tonumber(s)
end
local function AnyDUIShown()
  local api = DUIApi()
  if not api then return false end
  for frame in api.Frames("bagslot") do
    if type(frame) == "table" and frame.IsVisible and frame:IsVisible() then return true end
  end
  return false
end

local function Apply(btn, bag, slot)
  if not (btn and bag and slot) then return end
  stat.buttons = stat.buttons + 1
  local on = db().itemMark ~= false
  local v
  if on then v = ItemVerdict(SlotItemID(bag, slot)) end
  if v == "unused" then
    Overlay(btn, "unused"):Show()
    stat.marked = stat.marked + 1
  elseif v == "review" then
    Overlay(btn, "review"):Show()
    stat.review = stat.review + 1
  elseif rawget(btn, "KQGRed") then
    rawget(btn, "KQGRed"):Hide()
  end
end

local function ScanFrames()
  stat = { frames = 0, combined = 0, bank = 0, dui = 0, buttons = 0, marked = 0, review = 0 }
  scanCache = {}
  -- DaylightUI_Bags 칸 (보이는 칸만)
  local api = DUIApi()
  if api then
    for frame, unit in api.Frames("bagslot") do
      if type(frame) == "table" and frame.IsVisible and frame:IsVisible() then
        local bag, slot = DUISlot(unit)
        local holder = bag and api.Attach(frame)
        if holder then
          stat.dui = stat.dui + 1
          Apply(holder, bag, slot)
        end
      end
    end
  end
  -- 가방 창 (이전 방식: ContainerFrameNItemM, 새 방식: EnumerateValidItems)
  local list = {}
  for i = 1, 13 do list[#list + 1] = _G["ContainerFrame" .. i] end
  list[#list + 1] = _G["ContainerFrameCombinedBags"]
  for i, f in ipairs(list) do
    if f and f.IsShown and f:IsShown() then
      local done = false
      if f.EnumerateValidItems then
        local ok = pcall(function()
          for _, b in f:EnumerateValidItems() do
            local bag = b.GetBagID and b:GetBagID() or (b:GetParent() and b:GetParent():GetID())
            Apply(b, bag, b:GetID())
          end
        end)
        done = ok
        if f == _G["ContainerFrameCombinedBags"] then stat.combined = stat.combined + 1 else stat.frames = stat.frames + 1 end
      end
      if not done and i <= 13 then
        stat.frames = stat.frames + 1
        local bag = f:GetID()
        local size = f.size
        if not size and C_Container and C_Container.GetContainerNumSlots then size = C_Container.GetContainerNumSlots(bag) end
        for j = 1, (size or 0) do
          local b = _G["ContainerFrame" .. i .. "Item" .. j]
          if b then Apply(b, bag, b:GetID()) end
        end
      end
    end
  end
  -- 은행 (창고) 기본 슬롯
  local bf = _G["BankFrame"]
  if bf and bf.IsShown and bf:IsShown() then
    local bankBag = BANK_CONTAINER or -1
    for j = 1, 28 do
      local b = _G["BankFrameItem" .. j]
      if b then stat.bank = stat.bank + 1 Apply(b, bankBag, b:GetID()) end
    end
  end
  scanCache = nil
end

local function AnyShown()
  for i = 1, 13 do
    local f = _G["ContainerFrame" .. i]
    if f and f.IsShown and f:IsShown() then return true end
  end
  local c = _G["ContainerFrameCombinedBags"]
  if c and c.IsShown and c:IsShown() then return true end
  local bf = _G["BankFrame"]
  if bf and bf.IsShown and bf:IsShown() then return true end
  return AnyDUIShown()
end

local ticker = CreateFrame("Frame")
local acc = 0
local lastErr
ticker:SetScript("OnUpdate", function(_, el)
  el = el or arg1 or 0
  acc = acc + el
  if acc < 0.4 then return end
  acc = 0
  if not db() then return end
  if InCombatLockdown and InCombatLockdown() then return end
  if db().itemMark == false then
    for _, o in ipairs(overlays) do o:Hide() end
    return
  end
  if not AnyShown() then return end
  local ok, err = pcall(ScanFrames)
  if not ok then scanCache = nil end
  if not ok and err ~= lastErr then
    lastErr = err
    if KQG.ReportBug then KQG.ReportBug("퀘스트아이템", err, "") end
  end
end)

-- ===== 툴팁 =====
local function Join(list, n)
  local out = {}
  for i = 1, math.min(n, #list) do out[#out + 1] = list[i] end
  local s = table.concat(out, ", ")
  if #list > n then s = s .. " 외 " .. (#list - n) .. "개" end
  return s
end

local WHY = {
  done = "끝낸 퀘스트: ",
  never = "받을 수 없는 퀘스트: ",
  reward = "보상으로 받은 퀘스트(끝냄): ",
}

-- 툴팁 줄 (시험에서도 씀): { { 글, 회색이면 true }, ... }
local PROT = {
  equip = "착용할 수 있는 아이템",
  reagent = "제작 재료",
  use = "사용 효과가 있는 아이템",
  secret = "게임이 정보를 가려서 확인할 수 없는 아이템",
}
local function WhyLine(why, names)
  if why == "nodata" then return { "|cffaaaaaa연결된 퀘스트 자료가 없습니다 (Questie)|r" } end
  if names and #names > 0 then return { "|cffaaaaaa" .. (WHY[why] or "") .. Join(names, 3) .. "|r" } end
  return nil
end
local function TipLines(id)
  local v, names, why, prot = Verdict(id)
  if v == "unused" then
    local out = { { "|cffff5050[퀘스트 길잡이] 정리 후보: 지금 쓰이는 퀘스트가 없습니다|r" } }
    out[#out + 1] = WhyLine(why, names)
    if prot == "tool" then out[#out + 1] = { "|cffaaaaaa사용 효과가 있지만 퀘스트 전용 도구로 보입니다. 지우기 전에 확인하세요|r" } end
    return out
  elseif v == "review" then
    local out = { { "|cffb080ff[퀘스트 길잡이] 검증 필요: 퀘스트 용도는 끝난 것 같지만 근거가 약합니다|r" } }
    out[#out + 1] = WhyLine(why, names)
    return out
  elseif v == "useful" then
    return { { "|cffaaaaaa[퀘스트 길잡이] " .. (PROT[prot] or "기능이 있는 아이템") .. "이라 정리 대상에서 뺐습니다|r" } }
  elseif v == "later" then
    return { { "|cffaaaaaa[퀘스트 길잡이] 아직 안 한 퀘스트에 쓰임: " .. Join(names, 3) .. "|r" } }
  elseif v == "gray" then
    return { { "|cffaaaaaa[퀘스트 길잡이] 회색(저레벨) 퀘스트에만 쓰임: " .. Join(names, 3) .. "|r" } }
  end
  return nil
end
KQG.ItemTipLines = TipLines

local function TipFor(tt, link)
  if not link or not db() or db().itemMark == false then return end
  local id = tonumber(string.match(link, "item:(%d+)"))
  local lines = id and TipLines(id)
  if not lines then return end
  for _, l in ipairs(lines) do tt:AddLine(l[1], 1, 1, 1, true) end
  tt:Show()
end

local hooked = false
if GameTooltip and GameTooltip.HookScript then
  pcall(function()
    GameTooltip:HookScript("OnTooltipSetItem", function(tt)
      if tt.KQGTip then return end
      local _, link = tt:GetItem()
      if link then
        tt.KQGTip = true
        pcall(TipFor, tt, link)
      end
    end)
    GameTooltip:HookScript("OnTooltipCleared", function(tt) tt.KQGTip = nil end)
    hooked = true
  end)
end
if not hooked and TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
  pcall(TooltipDataProcessor.AddTooltipPostCall, Enum.TooltipDataType.Item, function(tt, data)
    if tt ~= GameTooltip then return end
    local link = data and data.hyperlink
    if not link and tt.GetItem then local _, l = tt:GetItem() link = l end
    pcall(TipFor, tt, link)
  end)
end

-- ===== 명령 =====
local VNAME = { unused = "빨강", inuse = "쓰는 중", later = "나중에 씀", gray = "회색 퀘스트",
  review = "보라(검증 필요)", useful = "기능 있음(보호)" }
KQG.ItemCommand = function(arg)
  arg = arg or ""
  if KQG.ItemCleanCommand and KQG.ItemCleanCommand(arg) then return end
  local d = db()
  if arg == "debug" then
    ScanFrames()
    local nData = 0
    for _ in pairs(ITEMS) do nData = nData + 1 end
    Print("퀘스트 아이템 표시 " .. (d.itemMark == false and "꺼짐" or "켜짐")
      .. " / 가방창 " .. stat.frames .. " 통합가방 " .. stat.combined .. " 은행칸 " .. stat.bank
      .. " DaylightUI칸 " .. stat.dui .. (DUIApi() and "" or "(DaylightUI 없음)")
      .. " / 슬롯 " .. stat.buttons .. " 빨간표시 " .. stat.marked .. " 보라표시 " .. stat.review
      .. " / 이름색인 " .. (function() local n = 0 for _ in pairs(nameIndex or (BuildIndex() or nameIndex)) do n = n + 1 end return n end)()
      .. " / 아이템 자료 " .. nData)
    local shown = 0
    for bag = 0, 11 do
      local size = C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerNumSlots(bag) or (GetContainerNumSlots and GetContainerNumSlots(bag)) or 0
      for slot = 1, size do
        local id = SlotItemID(bag, slot)
        if id and IsTarget(id) then
          local v, names, why, prot = Verdict(id)
          shown = shown + 1
          if shown <= 15 then
            Print("  [" .. bag .. ":" .. slot .. "] " .. tostring(ItemName(id)) .. " (" .. id .. ") → "
              .. tostring(v and VNAME[v] or "판단 안 함")
              .. (why and (" · " .. why) or "")
              .. (prot and (" · " .. prot) or "")
              .. (names and #names > 0 and (" (" .. Join(names, 2) .. ")") or ""))
          end
        end
      end
    end
    if shown == 0 then Print("  가방(열린 칸 기준)에서 퀘스트 분류 아이템을 못 찾았습니다.") end
  else
    d.itemMark = (d.itemMark == false)
    Print("쓰지 않는 퀘스트 아이템 표시 " .. (d.itemMark == false and "꺼짐" or "켜짐"))
    if d.itemMark == false then for _, o in ipairs(overlays) do o:Hide() end end
  end
end
