-- (0.52.0) 퀘스트 아이템 정리 창 (/kqg item 정리, /kqg 아이템)
-- 가방(열려 있으면 은행도)의 퀘스트 아이템을 QuestItems.lua 판정(KQG.ItemJudge)으로 나눠 보여 주고,
-- 고른 것만 한 번에 하나씩 지웁니다. 판정은 QuestItems.lua와 같아서 칸 색(빨강·보라)과 어긋나지 않습니다.
--
-- 분류 cat:
--   need 지금 필요(쓰는 중) | later 앞으로 필요(아직 안 한 퀘스트) | gray 회색 퀘스트에만 쓰임(앞으로 필요할 수 있음)
--   done 완료 잔여(쓰는 퀘스트를 모두 끝냄) | never 받을 수 없는 퀘스트에만 쓰임 | abandon 포기 잔여(쓰는 퀘스트를 포기함)
--   review 검증 필요(보상 기념품·연결 자료 없음) | useful 기능이 있어 보호(착용·재료·사용 효과)
-- 지울 수 있는 것: done·never(처음부터 선택), abandon·review(직접 골라야 함). 나머지는 목록에만 셉니다.
-- 안전장치:
--   * 자동으로 지우지 않습니다. 확인 단추를 한 번 더 눌러야 하고, 누를 때마다 하나씩 지웁니다(게임이 한 클릭에 하나만 허용).
--   * 지우기 직전에 다시 확인: 전투 중 아님, 커서가 비어 있음, 그 칸에 같은 아이템, 판정이 여전히 지울 수 있는 분류,
--     지금 안내 중인 퀘스트(진행 제어 계획·잠금)에 쓰이지 않음, 퀘스트 목록을 읽을 수 있음, 집은 것이 그 아이템.
--   * 지운 기록 db.itemLog(최대 100개): 이름, 번호, 수량, 시각, 분류, 관련 퀘스트, 자동 여부(항상 false).
-- 포기 기록 db.abandoned[퀘스트] = 시각: QUEST_REMOVED 뒤 1초 안에 제출(QUEST_TURNED_IN)·완료 기록이 없으면 포기로 봄.
--   다시 받으면 지웁니다. 포기한 퀘스트는 다시 받을 수 있어서 포기 잔여는 처음에 선택하지 않습니다.
-- 알림(db.itemNotice ~= false): 퀘스트를 내거나 포기한 뒤 지울 수 있는 아이템이 늘면 한 줄,
--   가방 빈 칸이 IC.LOW_FREE 이하이고 지울 수 있는 아이템이 있으면 한 줄(5분에 한 번).
local K = KQG
if type(K) ~= "table" then return end

local IC = {}
K.ItemClean = IC
IC.LOG_MAX = 100
IC.LOW_FREE = 2
IC.LOW_EVERY = 300
IC.bankOpen = false

local function db() return K.DB and K.DB() end
local function Print(m) if K.Print then K.Print(m) end end
local function isFn(f) return type(f) == "function" end
local function Now() return (GetTime and GetTime()) or 0 end
local function Secret(v)
  local f = rawget(_G, "issecretvalue")
  if not isFn(f) then return false end
  local ok, s = pcall(f, v)
  return ok and s == true
end
local function QName(id) return (K.QName and K.QName(id)) or ("퀘스트 " .. tostring(id)) end

IC.CAT = {
  need = { "지금 필요", { 0.35, 0.85, 0.45 } },
  later = { "앞으로 필요", { 1.0, 0.82, 0.30 } },
  gray = { "회색 퀘스트용", { 1.0, 0.82, 0.30 } },
  done = { "완료 잔여", { 1.0, 0.35, 0.35 } },
  never = { "받을 수 없음", { 1.0, 0.35, 0.35 } },
  abandon = { "포기 잔여", { 1.0, 0.55, 0.35 } },
  review = { "검증 필요", { 0.70, 0.50, 1.0 } },
  useful = { "기능 있음", { 0.62, 0.62, 0.62 } },
}
IC.ORDER = { "done", "never", "abandon", "review", "need", "later", "gray", "useful" }
local DELETABLE = { done = true, never = true, abandon = true, review = true }
local DEFAULT_ON = { done = true, never = true }
IC.DELETABLE, IC.DEFAULT_ON = DELETABLE, DEFAULT_ON -- (0.81.0) 카드 페이지(KitPages.lua)에서 씀

-- 가방·칸 -----------------------------------------------------------------------
local function NumSlots(bag)
  local f = (C_Container and C_Container.GetContainerNumSlots) or rawget(_G, "GetContainerNumSlots")
  if not isFn(f) then return 0 end
  local ok, n = pcall(f, bag)
  if ok and type(n) == "number" and not Secret(n) then return n end
  return 0
end
local function SlotID(bag, slot)
  local f = (C_Container and C_Container.GetContainerItemID) or rawget(_G, "GetContainerItemID")
  if not isFn(f) then return nil end
  local ok, id = pcall(f, bag, slot)
  if ok and type(id) == "number" and not Secret(id) then return id end
  return nil
end
local function SlotInfo(bag, slot)
  if C_Container and isFn(C_Container.GetContainerItemInfo) then
    local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
    if ok and type(info) == "table" then return info end
  end
  return nil
end
local function SlotCount(bag, slot)
  local info = SlotInfo(bag, slot)
  local n = info and info.stackCount
  if type(n) == "number" and not Secret(n) then return n end
  return 1
end
local function ItemName(id)
  local f = (C_Item and C_Item.GetItemInfo) or rawget(_G, "GetItemInfo")
  if not isFn(f) then return nil end
  local ok, n = pcall(f, id)
  if ok and type(n) == "string" and not Secret(n) then return n end
  return nil
end

function IC.Bags()
  local t = {}
  for b = 0, (NUM_BAG_SLOTS or 4) do t[#t + 1] = b end
  return t
end
function IC.BankBags()
  local first = (NUM_BAG_SLOTS or 4) + 1
  local t = { BANK_CONTAINER or -1 }
  for b = first, first + (NUM_BANKBAGSLOTS or 7) - 1 do t[#t + 1] = b end
  return t
end

-- 퀘스트 상태 ---------------------------------------------------------------------
local function UsesOf(id)
  local QD = K.QItemData
  local e = QD and QD.items and QD.items[id]
  local out = {}
  if type(e) == "table" then
    for _, q in ipairs(e[1] or {}) do out[#out + 1] = q end
    if type(e[3]) == "number" then out[#out + 1] = e[3] end
  end
  return out
end

-- 쓰는 퀘스트를 모두 끝냈거나 포기했고, 포기한 것이 하나 이상, 목록에 없음
local function AllAbandoned(id)
  local d = db()
  local ab = d and d.abandoned
  if type(ab) ~= "table" then return false end
  local log = (K.LogSet and K.LogSet()) or {}
  local uses = UsesOf(id)
  if #uses == 0 then return false end
  local any = false
  for _, q in ipairs(uses) do
    if log[q] then return false end
    if ab[q] then any = true
    elseif not (K.IsDone and K.IsDone(q)) then return false end
  end
  return any
end

-- 지금 안내 중인 퀘스트(진행 제어 계획·잠금, 계획 앞 12단계)에 쓰이는지
local function PlannedUse(id)
  local set = {}
  local FL = K.Flow
  if FL and isFn(FL.Planned) then
    local ok, acc, turn = pcall(FL.Planned)
    if ok then
      for q in pairs(acc or {}) do set[q] = true end
      for q in pairs(turn or {}) do set[q] = true end
    end
  end
  local steps = (K.Steps and K.Steps()) or {}
  for i = 1, math.min(#steps, 12) do
    local g = steps[i]
    if type(g) == "table" and type(g.quests) == "table" then for _, q in ipairs(g.quests) do set[q] = true end end
  end
  for _, q in ipairs(UsesOf(id)) do if set[q] then return q end end
  return nil
end

-- 아이템 하나의 분류: cat, why, names, prot
function IC.Classify(id)
  if not K.ItemJudge then return nil end
  local v, names, why, prot = K.ItemJudge(id)
  if v == nil then return nil end
  local cat
  if v == "inuse" then cat = "need"
  elseif v == "later" then cat = AllAbandoned(id) and "abandon" or "later"
  elseif v == "gray" then cat = "gray"
  elseif v == "unused" then cat = (why == "never") and "never" or "done"
  elseif v == "review" then cat = "review"
  elseif v == "useful" then cat = "useful"
  end
  return cat, why, names, prot
end

-- 훑기: { list = { 아이템별 { id, name, count, cat, why, names, prot, slots = { {bag, slot, count}, ... } } },
--         bags = { used, total, free }, bank = { used, total, free } 또는 nil(은행 창이 닫혀 있음) }
function IC.Scan()
  local byId, list = {}, {}
  local function Walk(bags, where)
    local used, total = 0, 0
    for _, bag in ipairs(bags) do
      local n = NumSlots(bag)
      total = total + n
      for slot = 1, n do
        local id = SlotID(bag, slot)
        if id then
          used = used + 1
          local it = byId[id]
          if it == nil then
            local cat, why, names, prot = IC.Classify(id)
            it = cat and { id = id, name = ItemName(id) or ("아이템 " .. id), count = 0, cat = cat, why = why,
              names = names or {}, prot = prot, slots = {}, bank = 0 } or false
            byId[id] = it
            if it then list[#list + 1] = it end
          end
          if it then
            local c = SlotCount(bag, slot)
            it.count = it.count + c
            it.slots[#it.slots + 1] = { bag = bag, slot = slot, count = c, where = where }
            if where == "bank" then it.bank = it.bank + c end
          end
        end
      end
    end
    return { used = used, total = total, free = total - used }
  end
  local r = { list = list }
  r.bags = Walk(IC.Bags(), "bag")
  if IC.bankOpen then r.bank = Walk(IC.BankBags(), "bank") end
  local rank = {}
  for i, c in ipairs(IC.ORDER) do rank[c] = i end
  table.sort(list, function(a, b)
    if a.cat ~= b.cat then return (rank[a.cat] or 99) < (rank[b.cat] or 99) end
    return a.name < b.name
  end)
  return r
end

function IC.Summary(r)
  local n, slots = {}, 0
  for _, c in ipairs(IC.ORDER) do n[c] = 0 end
  for _, it in ipairs(r.list) do
    n[it.cat] = (n[it.cat] or 0) + 1
    if DEFAULT_ON[it.cat] then
      for _, s in ipairs(it.slots) do if s.where == "bag" then slots = slots + 1 end end
    end
  end
  n.deletable = n.done + n.never
  n.freeable = slots
  return n
end

-- 지우기 --------------------------------------------------------------------------
-- 돌려줌: true 또는 false, 이유
function IC.Verify(it, s)
  if InCombatLockdown and InCombatLockdown() then return false, "전투 중" end
  if isFn(GetCursorInfo) then
    local ok, kind = pcall(GetCursorInfo)
    if ok and kind ~= nil then return false, "커서에 다른 것을 들고 있음" end
  end
  if not (K.LogSet and type(K.LogSet()) == "table") then return false, "퀘스트 목록을 읽을 수 없음" end
  if SlotID(s.bag, s.slot) ~= it.id then return false, "칸의 아이템이 바뀜" end
  local info = SlotInfo(s.bag, s.slot)
  if info and info.isLocked == true then return false, "칸이 잠겨 있음" end
  local cat = IC.Classify(it.id)
  if not DELETABLE[cat] then return false, "다시 판정하니 지울 수 없음(" .. tostring(cat and IC.CAT[cat][1] or "판단 안 함") .. ")" end
  if cat ~= it.cat then return false, "다시 판정하니 분류가 바뀜" end
  local pq = PlannedUse(it.id)
  if pq then return false, "안내 중인 퀘스트에 쓰임: " .. QName(pq) end
  return true
end

local function AddLog(it, s)
  local d = db()
  if not d then return end
  d.itemLog = d.itemLog or {}
  table.insert(d.itemLog, 1, { name = it.name, id = it.id, count = s.count, time = (time and time()) or 0,
    why = it.cat, quests = table.concat(it.names or {}, ", "), auto = false })
  while #d.itemLog > IC.LOG_MAX do table.remove(d.itemLog) end
end

-- 한 칸 지우기. 돌려줌: true 또는 false, 이유
function IC.DeleteOne(it, s)
  local ok, why = IC.Verify(it, s)
  if not ok then return false, why end
  local pick = (C_Container and C_Container.PickupContainerItem) or rawget(_G, "PickupContainerItem")
  local del = rawget(_G, "DeleteCursorItem")
  if not (isFn(pick) and isFn(del)) then return false, "이 클라이언트에서 지우는 기능을 찾지 못함" end
  pcall(pick, s.bag, s.slot)
  local kind, cid
  if isFn(GetCursorInfo) then
    local okc, k2, i2 = pcall(GetCursorInfo)
    if okc then kind, cid = k2, i2 end
  end
  if kind ~= "item" or cid ~= it.id then
    if isFn(ClearCursor) then pcall(ClearCursor) end
    return false, "집은 것이 그 아이템이 아님"
  end
  local okd = pcall(del)
  if not okd then
    if isFn(ClearCursor) then pcall(ClearCursor) end
    return false, "지우기 실패"
  end
  AddLog(it, s)
  return true
end

-- 고른 목록에서 다음 하나 지우기 (가방 칸만, 은행 칸은 지우지 않음)
function IC.DeleteNext(selected, r)
  for _, it in ipairs(r.list) do
    if selected[it.id] and DELETABLE[it.cat] then
      for i, s in ipairs(it.slots) do
        if s.where == "bag" and not s.gone then
          local ok, why = IC.DeleteOne(it, s)
          if ok then
            s.gone = true
            Print("지웠습니다: " .. it.name .. (s.count > 1 and (" x" .. s.count) or "") .. " (" .. IC.CAT[it.cat][1] .. ")")
            return true
          end
          s.gone = true -- 이번 창에서는 다시 시도하지 않음
          Print("|cffff8060지우지 않았습니다|r: " .. it.name .. " — " .. tostring(why))
          return false, why, i
        end
      end
    end
  end
  return nil
end

-- 포기 기록 -------------------------------------------------------------------------
IC.turned = {}
function IC.OnRemoved(id)
  if type(id) ~= "number" then return end
  local function check()
    if IC.turned[id] then return end
    if K.IsDone and K.IsDone(id) then return end
    local d = db()
    if not d then return end
    d.abandoned = d.abandoned or {}
    d.abandoned[id] = (time and time()) or 0
  end
  if C_Timer and isFn(C_Timer.After) then C_Timer.After(1, check) else check() end
end

-- 알림 -------------------------------------------------------------------------------
IC.lastDeletable = nil
IC.lowAt = -9999
function IC.Notice(kind)
  local d = db()
  if not d or d.itemNotice == false then return end
  if InCombatLockdown and InCombatLockdown() then return end
  local r = IC.Scan()
  local n = IC.Summary(r)
  if kind == "quest" then
    if IC.lastDeletable and n.deletable > IC.lastDeletable then
      Print(string.format("정리할 수 있는 퀘스트 아이템이 %d개로 늘었습니다 (가방 %d칸). /kqg 아이템", n.deletable, n.freeable))
    end
  elseif kind == "bag" then
    if r.bags.total > 0 and r.bags.free <= IC.LOW_FREE and n.deletable > 0 and Now() - IC.lowAt >= IC.LOW_EVERY then
      IC.lowAt = Now()
      Print(string.format("가방 빈 칸이 %d칸 남았습니다. 정리할 수 있는 퀘스트 아이템 %d개(%d칸)가 있습니다. /kqg 아이템", r.bags.free, n.deletable, n.freeable))
    end
  end
  IC.lastDeletable = n.deletable
end

-- 창 ---------------------------------------------------------------------------------
local ROWS, ROW_H, W = 12, 22, 420
local win, cur, selected, offset, armed = nil, nil, {}, 0, false
local SK = K.Skin or {}
local function C3(c) return (c and c[1]) or 0.9, (c and c[2]) or 0.9, (c and c[3]) or 0.9 end
local function Hex(c) return string.format("|cff%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255) end
local FONT_R = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Regular.ttf"
local FONT_B = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Bold.ttf"
local function Text(parent, size, bold)
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pcall(fs.SetFont, fs, bold and FONT_B or FONT_R, size or 12)
  fs:SetJustifyH("LEFT")
  return fs
end
local function Fill(tex, r, g, b, a)
  if tex.SetColorTexture then tex:SetColorTexture(r, g, b, a or 1) else tex:SetTexture(r, g, b, a or 1) end
end
local function Btn(parent, label, w, fn)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, 24)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  Fill(b.bg, 0.13, 0.13, 0.145, 1)
  b.label = Text(b, 12)
  b.label:SetPoint("CENTER")
  b.label:SetText(label)
  b:SetScript("OnClick", fn)
  return b
end

local function Selected()
  local n, slots = 0, 0
  for _, it in ipairs(cur and cur.list or {}) do
    if selected[it.id] and DELETABLE[it.cat] then
      for _, s in ipairs(it.slots) do
        if s.where == "bag" and not s.gone then n = n + 1 slots = slots + 1 end
      end
    end
  end
  return n, slots
end

function IC.Redraw()
  if not win or not cur then return end
  local n = IC.Summary(cur)
  local parts = {}
  for _, c in ipairs(IC.ORDER) do
    if n[c] > 0 then parts[#parts + 1] = Hex(IC.CAT[c][2]) .. IC.CAT[c][1] .. "|r " .. n[c] end
  end
  win.sum:SetText(#parts > 0 and table.concat(parts, " · ") or "가방에 퀘스트 아이템이 없습니다.")
  local b = cur.bags
  local bank = cur.bank and string.format("은행 %d/%d칸(빈 칸 %d)", cur.bank.used, cur.bank.total, cur.bank.free)
    or "은행: 은행을 열면 함께 셉니다"
  local sn, ss = Selected()
  win.space:SetText(string.format("가방 %d/%d칸 사용 · 빈 칸 %d · 고른 것을 지우면 %d칸 확보 · %s", b.used, b.total, b.free, ss, bank))
  local list = cur.list
  local maxOff = math.max(0, #list - ROWS)
  if offset > maxOff then offset = maxOff end
  if offset < 0 then offset = 0 end
  for i = 1, ROWS do
    local row = win.rows[i]
    local it = list[i + offset]
    row.item = it
    if it then
      local c = IC.CAT[it.cat]
      row.name:SetText(it.name .. (it.count > 1 and (" x" .. it.count) or "") .. (it.bank > 0 and " |cff9e9e9e(은행 " .. it.bank .. ")|r" or ""))
      row.cat:SetText(Hex(c[2]) .. c[1] .. "|r")
      if DELETABLE[it.cat] then
        row.box:Show()
        if selected[it.id] then Fill(row.boxFill, C3(SK.ACCENT or { 0.72, 0.70, 0.66 })) else Fill(row.boxFill, 0.078, 0.078, 0.09, 1) end
      else
        row.box:Hide()
        Fill(row.boxFill, 0, 0, 0, 0)
      end
      row:Show()
    else
      row:Hide()
    end
  end
  win.go.label:SetText(armed and string.format("|cffff6060한 번 더 누르면 지움 (남은 %d)|r", sn) or string.format("고른 것 지우기 (%d칸)", sn))
  if sn > 0 then win.go:Enable() win.go:SetAlpha(1) else win.go:Disable() win.go:SetAlpha(0.45) armed = false end
end

local function WhyText(it)
  local c = IC.CAT[it.cat]
  local lines = { "분류: " .. c[1] }
  if #(it.names or {}) > 0 then lines[#lines + 1] = "관련 퀘스트: " .. table.concat(it.names, ", ") end
  if it.cat == "abandon" then lines[#lines + 1] = "쓰는 퀘스트를 포기했습니다. 다시 받을 생각이면 남겨 두세요." end
  if it.cat == "review" then lines[#lines + 1] = "퀘스트 용도는 끝난 것 같지만 근거가 약합니다(보상 기념품·연결 자료 없음). 직접 확인하고 고르세요." end
  if it.cat == "useful" then lines[#lines + 1] = "착용·제작 재료·사용 효과가 있어 정리하지 않습니다." end
  if it.prot == "tool" then lines[#lines + 1] = "사용 효과가 있지만 퀘스트 전용 도구로 보입니다." end
  if it.bank > 0 then lines[#lines + 1] = "은행에 있는 것은 이 창에서 지우지 않습니다." end
  return lines
end
IC.WhyText = WhyText

local function Build()
  local f = CreateFrame("Frame", "KQGItemCleanFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  f:SetSize(W, 120 + ROWS * ROW_H + 70)
  f:SetPoint("CENTER", UIParent, "CENTER", 40, 30)
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f.bg = f:CreateTexture(nil, "BACKGROUND")
  f.bg:SetAllPoints()
  Fill(f.bg, 0.078, 0.078, 0.090, 0.96)
  f.line = f:CreateTexture(nil, "BORDER")
  f.line:SetPoint("TOPLEFT") f.line:SetPoint("TOPRIGHT") f.line:SetHeight(2)
  Fill(f.line, 0.72, 0.70, 0.66, 1)
  if SK.TopLine then pcall(SK.TopLine, f, f.line, 2, 0) end
  if UISpecialFrames then table.insert(UISpecialFrames, "KQGItemCleanFrame") end
  local title = Text(f, 15, true)
  title:SetPoint("TOPLEFT", 14, -12)
  title:SetText("퀘스트 아이템 정리")
  local close = Btn(f, "X", 22, function() f:Hide() end)
  close:SetPoint("TOPRIGHT", -8, -8)
  f.desc = Text(f, 11)
  f.desc:SetPoint("TOPLEFT", 14, -36)
  f.desc:SetWidth(W - 28)
  f.desc:SetTextColor(0.55, 0.51, 0.45)
  f.desc:SetText("완료 잔여·받을 수 없음은 미리 골라 두었습니다. 포기 잔여·검증 필요는 직접 고르세요. "
    .. "지우기 직전에 다시 확인하고, 한 번 누를 때마다 한 칸씩 지웁니다. 지운 것은 되돌릴 수 없습니다.")
  f.sum = Text(f, 11)
  f.sum:SetPoint("TOPLEFT", 14, -72)
  f.sum:SetWidth(W - 28)
  f.space = Text(f, 11)
  f.space:SetPoint("TOPLEFT", 14, -90)
  f.space:SetWidth(W - 28)
  f.space:SetTextColor(0.72, 0.70, 0.66)
  f.rows = {}
  for i = 1, ROWS do
    local row = CreateFrame("Button", nil, f)
    row:SetSize(W - 28, ROW_H)
    row:SetPoint("TOPLEFT", 14, -114 - (i - 1) * ROW_H)
    row.box = row:CreateTexture(nil, "ARTWORK")
    row.box:SetSize(12, 12)
    row.box:SetPoint("LEFT", 4, 0)
    Fill(row.box, 0.72, 0.70, 0.66, 1)
    row.boxFill = row:CreateTexture(nil, "OVERLAY")
    row.boxFill:SetSize(10, 10)
    row.boxFill:SetPoint("CENTER", row.box, "CENTER")
    row.name = Text(row, 12)
    row.name:SetPoint("LEFT", row.box, "RIGHT", 8, 0)
    row.name:SetPoint("RIGHT", row, "RIGHT", -90, 0)
    row.name:SetWordWrap(false)
    row.cat = Text(row, 11)
    row.cat:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    row:SetScript("OnClick", function(self)
      local it = self.item
      if not it or not DELETABLE[it.cat] then return end
      selected[it.id] = not selected[it.id]
      armed = false
      IC.Redraw()
    end)
    row:SetScript("OnEnter", function(self)
      if not self.item or not GameTooltip then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine(self.item.name, 1, 1, 1)
      for _, l in ipairs(WhyText(self.item)) do GameTooltip:AddLine(l, 0.8, 0.8, 0.8, true) end
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    f.rows[i] = row
  end
  f:EnableMouseWheel(true)
  f:SetScript("OnMouseWheel", function(_, d) offset = offset - d * 3 IC.Redraw() end)
  f.go = Btn(f, "고른 것 지우기", 200, function()
    if not armed then armed = true IC.Redraw() return end
    IC.DeleteNext(selected, cur)
    -- 서버가 지운 결과를 알려 주기 전이라 칸 내용은 다음 가방 갱신 때 다시 읽음
    IC.Redraw()
  end)
  f.go:SetPoint("BOTTOMLEFT", 14, 12)
  f.all = Btn(f, "모두 선택/해제", 110, function()
    local any = false
    for _, it in ipairs(cur and cur.list or {}) do if DEFAULT_ON[it.cat] and not selected[it.id] then any = true end end
    for _, it in ipairs(cur and cur.list or {}) do if DEFAULT_ON[it.cat] then selected[it.id] = any end end
    armed = false
    IC.Redraw()
  end)
  f.all:SetPoint("LEFT", f.go, "RIGHT", 6, 0)
  f.logBtn = Btn(f, "기록", 70, function() IC.PrintLog(10) end)
  f.logBtn:SetPoint("BOTTOMRIGHT", -14, 12)
  f:SetScript("OnHide", function() armed = false end)
  f:Hide()
  return f
end

function IC.Refresh(keepSel)
  cur = IC.Scan()
  if not keepSel then
    selected = {}
    for _, it in ipairs(cur.list) do if DEFAULT_ON[it.cat] then selected[it.id] = true end end
  end
  IC.Redraw()
end

function IC.Open()
  if InCombatLockdown and InCombatLockdown() then Print("전투 중에는 아이템을 정리할 수 없습니다.") return end
  if not win then win = Build() IC.win = win end
  offset, armed = 0, false
  IC.Refresh(false)
  win:Show()
end
K.ItemCleanOpen = function()
  local ok, err = pcall(IC.Open)
  if not ok then Print("아이템 정리 오류: " .. tostring(err)) end
end

function IC.PrintLog(n)
  local d = db()
  local log = d and d.itemLog or {}
  if #log == 0 then Print("지운 퀘스트 아이템 기록이 없습니다.") return end
  Print("지운 퀘스트 아이템 기록 (최근 " .. math.min(n, #log) .. "개 / 전체 " .. #log .. "개)")
  for i = 1, math.min(n, #log) do
    local e = log[i]
    local when = (date and e.time and e.time > 0) and date("%m-%d %H:%M", e.time) or "?"
    Print(string.format("  %s %s x%d (%d) %s%s", when, tostring(e.name), e.count or 1, e.id or 0,
      IC.CAT[e.why] and IC.CAT[e.why][1] or tostring(e.why), (e.quests and e.quests ~= "") and (" — " .. e.quests) or ""))
  end
end

-- 명령: /kqg item 정리·알림·기록 (QuestItems.lua ItemCommand가 먼저 넘겨 줌). 처리했으면 true
function IC.Command(arg)
  if arg == "정리" or arg == "clean" or arg == "창" then K.ItemCleanOpen() return true end
  if arg == "기록" or arg == "log" then IC.PrintLog(20) return true end
  if arg == "알림" or arg == "notice" then
    local d = db()
    if not d then return true end
    d.itemNotice = (d.itemNotice == false)
    Print("퀘스트 아이템 정리 알림 " .. (d.itemNotice == false and "꺼짐" or "켜짐"))
    return true
  end
  return false
end
K.ItemCleanCommand = IC.Command

-- 이벤트 ---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
for _, e in ipairs({ "QUEST_TURNED_IN", "QUEST_REMOVED", "QUEST_ACCEPTED", "BAG_UPDATE_DELAYED",
    "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYER_LOGIN" }) do
  pcall(ev.RegisterEvent, ev, e)
end
local pend = {}
local function Later(kind, sec)
  if pend[kind] then return end
  pend[kind] = true
  local function run()
    pend[kind] = nil
    local ok, err = pcall(function()
      if kind == "refresh" then
        if win and win:IsShown() then IC.Refresh(true) end
        if IC.onChange then IC.onChange() end -- (0.81.0) 카드 페이지 다시 그리기 표시
      else
        IC.Notice(kind)
      end
    end)
    if not ok and K.ReportBug then K.ReportBug("아이템정리", tostring(err), kind) end
  end
  if C_Timer and isFn(C_Timer.After) then C_Timer.After(sec, run) else run() end
end
ev:SetScript("OnEvent", function(_, e, a1, a2)
  local ok, err = pcall(function()
    if e == "QUEST_TURNED_IN" then
      IC.turned[a1] = true
      local d = db()
      if d and d.abandoned then d.abandoned[a1] = nil end
      Later("quest", 2)
    elseif e == "QUEST_REMOVED" then
      IC.OnRemoved(a1)
      Later("quest", 2)
    elseif e == "QUEST_ACCEPTED" then
      local id = (type(a2) == "number") and a2 or a1
      local d = db()
      if d and d.abandoned and type(id) == "number" then d.abandoned[id] = nil end
    elseif e == "BAG_UPDATE_DELAYED" then
      Later("bag", 2)
      Later("refresh", 0.3)
    elseif e == "BANKFRAME_OPENED" then
      IC.bankOpen = true
      Later("refresh", 0.3)
    elseif e == "BANKFRAME_CLOSED" then
      IC.bankOpen = false
      Later("refresh", 0.3)
    elseif e == "PLAYER_LOGIN" then
      -- 접속 직후 기준값만 잡음(알리지 않음)
      if C_Timer and isFn(C_Timer.After) then
        C_Timer.After(6, function()
          pcall(function()
            local r = IC.Scan()
            IC.lastDeletable = IC.Summary(r).deletable
          end)
        end)
      end
    end
  end)
  if not ok and K.ReportBug then K.ReportBug("아이템정리", tostring(err), e) end
end)
