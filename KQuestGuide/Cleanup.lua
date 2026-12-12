-- 퀘스트 정리: 받아 둔 퀘스트 중 더 이상 쓸모없는 회색(저레벨) 퀘스트를 골라 포기합니다.
--
-- 지울 후보 (모두 만족해야 함)
--   · 회색 퀘스트 (게임 기준: 내 레벨 - 퀘스트 레벨 > 회색 범위)
--   · 아직 완료(제출 가능) 상태가 아님
--   · 직업 전용 퀘스트가 아님
--   · 던전 퀘스트(연계 뒤 포함)는 지우지 않고 "(던전)" 표시로 올리되 체크하지 않음 (사용자가 판단)
--     던전 판정: 게임 퀘스트 태그 → KQG 데이터 지역 → Questie 순서
--   · 연계를 따라가도 내 레벨에 맞는(회색이 아닌) 받을 수 있는 퀘스트가 없음
--   · 판정할 데이터가 있음 (KQuestGuide 데이터 → 없으면 Questie 데이터베이스). 둘 다 없으면 남김
-- 바로 지우지 않고 확인 창을 먼저 엽니다. Questie에서 가져온 정보는 화면이나 툴팁에 출처를 꼭 남깁니다.
-- /kqg 정리 : 확인 창 열기   /kqg 정리 버튼 : 퀘스트 목록(L) 창의 버튼 숨기기/보이기
local KQG = KQG
if not KQG then return end

local Q, F = KQG.Q, KQG.F
local function Print(m) if KQG.Print then KQG.Print(m) end end
local function db() return KQG.DB and KQG.DB() end

local SRC_KQG = "KQuestGuide 기본 데이터 (Questie/QuestieDB 기반)"
local SRC_QUESTIE = "Questie 데이터베이스 (실시간 조회)"
local SRC_LOG = "게임 퀘스트 목록"

-- 상수 스타일 색 (KQuestGuide.lua와 같은 값)
local C_TEXT = { 0.949, 0.933, 0.902 }
local C_MUTED = { 0.55, 0.51, 0.45 }
local C_ACCENT = { 0.72, 0.70, 0.66 }
local C_SEL = { 0.26, 0.25, 0.24 }
local C_BG = { 0.078, 0.078, 0.090 }
local C_BTN = { 0.13, 0.13, 0.145 }
local C_WARN = { 1.0, 0.45, 0.35 }
local C_DUNGEON = { 1.0, 0.70, 0.30 }  -- (던전) 표시

local FONT_R = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Regular.ttf"
local FONT_B = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Bold.ttf"
local function SetF(fs, size, bold)
  pcall(fs.SetFont, fs, bold and FONT_B or FONT_R, size or 12)
  return fs
end
local function Solid(tex, r, g, b, a)
  if tex.SetColorTexture then
    tex:SetColorTexture(r, g, b, a or 1)
  else
    tex:SetTexture("Interface\\Buttons\\WHITE8X8")
    tex:SetVertexColor(r, g, b, a or 1)
  end
end
local function Hex(c)
  return string.format("|cff%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255)
end

local function Plain(v)
  if type(issecretvalue) == "function" then
    local ok, sec = pcall(issecretvalue, v)
    if ok and sec then return nil end
  end
  return v
end

-- 퀘스트 로그 읽기 -------------------------------------------------------------

local function ReadLogEntries()
  local out = {}
  local n = 0
  if C_QuestLog and C_QuestLog.GetNumQuestLogEntries then
    local ok, v = pcall(C_QuestLog.GetNumQuestLogEntries)
    if ok and type(Plain(v)) == "number" then n = v end
  elseif GetNumQuestLogEntries then
    local ok, v = pcall(GetNumQuestLogEntries)
    if ok and type(Plain(v)) == "number" then n = v end
  end
  for i = 1, n do
    local e
    if C_QuestLog and C_QuestLog.GetInfo then
      local ok, info = pcall(C_QuestLog.GetInfo, i)
      if ok and type(info) == "table" and not Plain(info.isHeader) and not Plain(info.isHidden) then
        local qid = Plain(info.questID)
        if type(qid) == "number" and qid > 0 then
          e = { id = qid, title = Plain(info.title), level = Plain(info.level), index = i }
          if C_QuestLog.IsComplete then
            local ok2, c = pcall(C_QuestLog.IsComplete, qid)
            e.complete = ok2 and Plain(c) and true or false
          end
        end
      end
    elseif GetQuestLogTitle then
      local ok, title, level, _, isHeader, _, isComplete, _, qid = pcall(GetQuestLogTitle, i)
      if ok and not isHeader and type(qid) == "number" and qid > 0 then
        e = { id = qid, title = title, level = level, index = i, complete = (isComplete == 1 or isComplete == true) }
      end
    end
    if e then
      if type(e.level) ~= "number" then e.level = nil end
      if not e.complete and KQG.LogComplete and KQG.LogComplete(e.id) then e.complete = true end
      out[#out + 1] = e
    end
  end
  return out
end

-- Questie (읽기만) ------------------------------------------------------------

-- 쓸 수 있으면 QuestieDB 모듈, 아니면 nil과 이유
local function QuestieDBModule()
  local QL = _G.QuestieLoader
  if type(QL) ~= "table" or type(QL.ImportModule) ~= "function" then return nil, "Questie 없음" end
  local qs = _G.Questie
  if type(qs) ~= "table" or qs.started ~= true then return nil, "Questie 준비 중" end
  local ok, mod = pcall(QL.ImportModule, QL, "QuestieDB")
  if not ok or type(mod) ~= "table" or type(mod.QueryQuestSingle) ~= "function" then return nil, "Questie 데이터 없음" end
  return mod
end

local function QField(mod, id, field)
  local ok, v = pcall(mod.QueryQuestSingle, id, field)
  if ok then return Plain(v) end
  return nil
end

-- 판정 ------------------------------------------------------------------------

local SRC_TAG = "게임 퀘스트 태그 (퀘스트 목록의 '던전' 표시)"

local function IsDone(id) return KQG.IsDone and KQG.IsDone(id) or false end
local function IsDungeonZone(area) return KQG.IsDungeonZone and KQG.IsDungeonZone(area) or false end

-- 게임이 퀘스트에 붙인 '던전' 태그 (퀘스트 목록에 보이는 것과 같음)
local function GameDungeonTag(id)
  local QC = Constants and Constants.QuestConsts
  local DUNGEON = (QC and QC.QUEST_INFO_DUNGEON_ID) or 81
  local tag
  if C_QuestLog and C_QuestLog.GetQuestTagInfo then
    local ok, info = pcall(C_QuestLog.GetQuestTagInfo, id)
    if ok and type(info) == "table" then tag = Plain(info.tagID) end
  elseif GetQuestTagInfo then
    local ok, t = pcall(GetQuestTagInfo, id)
    if ok then tag = Plain(t) end
  end
  return tag ~= nil and tag == DUNGEON
end

local function QuestieDungeon(mod, id)
  if not mod then return false end
  if IsDungeonZone(QField(mod, id, "zoneOrSort")) then return true end
  if type(mod.IsDungeonQuest) == "function" then
    local ok, d = pcall(mod.IsDungeonQuest, id)
    return ok and Plain(d) == true
  end
  return false
end

-- 던전 퀘스트이면 판정 출처, 아니면 nil. 받아 둔 퀘스트는 게임 태그를 먼저 봅니다.
local function DungeonSource(id, mod, inLog)
  if inLog and GameDungeonTag(id) then return SRC_TAG end
  local r = Q[id]
  if r and IsDungeonZone(r[F.ZONE]) then return SRC_KQG end
  if QuestieDungeon(mod, id) then return SRC_QUESTIE end
  return nil
end

-- Questie 연계(다음 퀘스트, 안내 퀘스트가 가리키는 퀘스트)를 따라갑니다.
-- 돌려주는 값: "dungeon"(던전 퀘스트가 있음, 출처), "fit"(내 레벨 퀘스트), "unknown"(레벨 모름), nil
local function QuestieChain(mod, id, level)
  local cur, seen = id, { [id] = true }
  for _ = 1, 8 do
    local nx = QField(mod, cur, "nextQuestInChain")
    if type(nx) ~= "number" or nx == 0 then nx = QField(mod, cur, "breadcrumbForQuestId") end
    if type(nx) ~= "number" or nx == 0 or seen[nx] then return nil end
    seen[nx] = true
    if not IsDone(nx) then
      local ds = DungeonSource(nx, mod, false)
      if ds then return "dungeon", ds end
      local r = Q[nx]
      local lv = r and r[F.LVL] or QField(mod, nx, "questLevel")
      if type(lv) ~= "number" or lv <= 0 then return "unknown" end
      if not KQG.IsGrayLevel(lv, level) then return "fit" end
    end
    cur = nx
  end
  return nil
end

-- 한 퀘스트 판정. 돌려주는 값: nil(회색 아님, 목록에 안 나옴) 또는
-- { remove = 목록에 올림, reason = 이유, src = 판정 데이터 출처, lvSrc = 레벨 출처,
--   questie = Questie를 썼는지, dungeon = "던전"/"던전 연계"(처음엔 체크 안 함), dsrc = 던전 판정 출처 }
local function BaseJudge(e, level)
  local r = Q[e.id]
  local lv, lvSrc = e.level, SRC_LOG
  local mod, why = QuestieDBModule()
  if type(lv) ~= "number" or lv <= 0 then
    if r and (r[F.LVL] or 0) > 0 then
      lv, lvSrc = r[F.LVL], SRC_KQG
    else
      lv = mod and QField(mod, e.id, "questLevel")
      lvSrc = SRC_QUESTIE
      if type(lv) ~= "number" or lv <= 0 then return nil end -- 레벨을 모르면 회색인지도 모름
    end
  end
  if not KQG.IsGrayLevel(lv, level) then return nil end
  local res = { lv = lv, lvSrc = lvSrc, questie = (lvSrc == SRC_QUESTIE) }
  local function keep(reason) res.remove = false res.reason = reason return res end
  local function dungeon(kind, dsrc, reason)
    res.remove, res.dungeon, res.dsrc, res.reason = true, kind, dsrc, reason
    if dsrc == SRC_QUESTIE then res.questie = true end
    return res
  end
  if e.complete then res.src = SRC_LOG return keep("완료됨 (제출만 하면 됨)") end

  -- 던전 퀘스트는 지우지 않고 '(던전)' 표시로 올려서 사용자가 판단하게 합니다.
  local DUN_SELF = "던전 안에서 하는 퀘스트입니다. 던전에 다시 갈지 보고 직접 고르세요."
  local DUN_CHAIN = "연계를 따라가면 던전 퀘스트가 나옵니다. 던전에 갈지 보고 직접 고르세요."

  if r then
    res.src = SRC_KQG
    if r[F.CLASSES] and r[F.CLASSES] ~= 0 then return keep("직업 전용 퀘스트") end
    local ds = DungeonSource(e.id, mod, true)
    if ds then return dungeon("던전", ds, DUN_SELF) end
    local chainSrc
    if KQG.ChainHas(e.id, function(n)
      if IsDone(n) then return false end
      chainSrc = DungeonSource(n, mod, false)
      return chainSrc ~= nil
    end) then
      return dungeon("던전 연계", chainSrc, DUN_CHAIN)
    end
    if KQG.ChainLeadsToFit(e.id, level) then return keep("연계 뒤에 내 레벨에 맞는 퀘스트가 있음") end
    res.remove = true
    res.reason = "회색이고 이어지는 연계·던전 퀘스트 없음"
    return res
  end

  -- KQuestGuide 데이터에 없음: Questie로 판정
  res.src = SRC_QUESTIE
  res.questie = true
  if not mod then
    res.src = nil
    if GameDungeonTag(e.id) then return dungeon("던전", SRC_TAG, DUN_SELF) end
    return keep("판정할 데이터 없음 (" .. tostring(why) .. ")")
  end
  if QField(mod, e.id, "name") == nil and QField(mod, e.id, "questLevel") == nil then
    res.src = nil
    if GameDungeonTag(e.id) then return dungeon("던전", SRC_TAG, DUN_SELF) end
    return keep("판정할 데이터 없음 (Questie에도 없음)")
  end
  local cls = QField(mod, e.id, "requiredClasses")
  if type(cls) == "number" and cls ~= 0 then return keep("직업 전용 퀘스트") end
  local ds = DungeonSource(e.id, mod, true)
  if ds then return dungeon("던전", ds, DUN_SELF) end
  local kind, cds = QuestieChain(mod, e.id, level)
  if kind == "dungeon" then return dungeon("던전 연계", cds, DUN_CHAIN) end
  if kind == "fit" then return keep("연계 뒤에 내 레벨에 맞는 퀘스트가 있음") end
  if kind == "unknown" then return keep("연계 다음 퀘스트의 레벨을 알 수 없음") end
  res.remove = true
  res.reason = "회색이고 이어지는 연계·던전 퀘스트 없음"
  return res
end

-- (0.51.0) 4분류 ---------------------------------------------------------------
-- cat: "rec" 정리 추천(처음부터 체크) | "cond" 조건부 정리(던전 등, 체크 안 함) | "keep" 유지 권장 | "ban" 정리 금지
-- 보호(무조건 남김): 지금 안내 중, 직업 전용, 전문기술, 추천 퀘스트(가방·침낭 등), 가방 보상, 판정할 데이터 없음
-- 유지 권장: 완료됨, 연계 뒤 내 레벨 퀘스트, 지금 장비보다 좋은 보상(장비 추천과 같은 판정), 보상 판정 중
local CAT_NAME = { rec = "정리 추천", cond = "조건부 정리", keep = "유지 권장", ban = "정리 금지" }

-- 지금 안내 중인 퀘스트: 계획 앞 12단계의 모든 퀘스트 + 진행 제어(Flow.lua)의 계획·잠금
local function TargetSet()
  local t = {}
  local steps = KQG.Steps and KQG.Steps() or {}
  for i = 1, math.min(#steps, 12) do
    local g = steps[i]
    if type(g) == "table" and type(g.quests) == "table" then
      for _, q in ipairs(g.quests) do t[q] = true end
    end
  end
  local FL = KQG.Flow
  if FL and FL.Planned then
    local ok, acc, turn = pcall(FL.Planned)
    if ok then
      for q in pairs(acc or {}) do t[q] = true end
      for q in pairs(turn or {}) do t[q] = true end
    end
  end
  local d = db()
  if d and type(d.planLock) == "table" then for _, q in ipairs(d.planLock) do t[q] = true end end
  return t
end

-- 추천 퀘스트 관리(RecommendData.lua)에 있는 퀘스트: 가방·침낭·탈것·열쇠 같은 오래 쓰는 보상
local recSet
local function RecommendSet()
  if recSet then return recSet end
  recSet = {}
  local D = KQG.RecommendData
  for _, e in ipairs(D and D.list or {}) do
    for _, s in ipairs(e.steps or {}) do
      if type(s) == "table" then
        for _, q in ipairs(s) do recSet[q] = e.key or true end
      else
        recSet[s] = e.key or true
      end
    end
  end
  return recSet
end

local function ItemClass(id)
  local f = (C_Item and C_Item.GetItemInfoInstant) or rawget(_G, "GetItemInfoInstant")
  if type(f) ~= "function" then return nil end
  local ok, _, _, _, _, _, cls = pcall(f, id)
  if ok then return Plain(cls) end
  return nil
end
local function ItemName(id)
  local f = (C_Item and C_Item.GetItemInfo) or rawget(_G, "GetItemInfo")
  if type(f) ~= "function" then return nil end
  local ok, n = pcall(f, id)
  if ok and type(Plain(n)) == "string" then return n end
  return nil
end

-- 보상 보기: 돌려줌 { names = { "이름", ... }, bag = 이름, good = { 이름, 칸, 점수 차 }, loading = 참 }
local function RewardInfo(id)
  local out = { names = {} }
  local REW = rawget(_G, "KQG_REW")
  local rows = type(REW) == "table" and REW[id]
  if type(rows) ~= "table" then return out end
  for _, r in ipairs(rows) do
    local item = type(r) == "table" and r[1]
    if type(item) == "number" then
      local nm = ItemName(item) or ("아이템 " .. item)
      out.names[#out.names + 1] = nm
      local cls = r[4] or ItemClass(item)
      if cls == 1 then out.bag = out.bag or nm end
      if KQG.GearJudge and not out.good then
        local ok, j, why = pcall(KQG.GearJudge, item)
        if ok and type(j) == "table" and j.good then
          out.good = { nm, j.slot, j.diff }
        elseif ok and why == "loading" then
          out.loading = true
        end
      end
    end
  end
  return out
end

local function HasFollow(id)
  local r = Q[id]
  if r and (r[F.NEXT] or r[F.BCFOR]) then return true end
  return false
end

-- 기본 판정(BaseJudge) 결과에 분류와 보호를 붙임
local function Classify(res, e, level)
  if not res then return nil end
  local id = e.id
  res.myLevel = level
  res.grayRange = KQG.GrayRange and KQG.GrayRange() or 7
  res.follow = HasFollow(id)
  local rw = RewardInfo(id)
  res.rewards = rw.names
  local base = res.reason
  local function set(cat, reason)
    res.cat = cat
    if reason then
      if res.remove and base then res.base = base end
      res.reason = reason
    end
    res.remove = (cat == "rec" or cat == "cond")
    return res
  end
  -- 정리 금지
  if TargetSet()[id] then return set("ban", "지금 안내 중인 퀘스트") end
  if base == "직업 전용 퀘스트" then return set("ban") end
  if not res.remove and type(base) == "string" and string.find(base, "판정할 데이터 없음", 1, true) then return set("ban") end
  local mod = QuestieDBModule()
  if mod then
    local sk = QField(mod, id, "requiredSkill")
    if sk ~= nil and sk ~= 0 and sk ~= false then return set("ban", "전문기술 퀘스트 (Questie)") end
  end
  if RecommendSet()[id] then return set("ban", "추천 퀘스트(오래 쓰는 보상, /kqg 추천)") end
  if rw.bag then return set("ban", "가방 보상: " .. rw.bag) end
  -- 유지 권장
  if not res.remove then return set("keep") end
  if rw.good then
    return set("keep", string.format("좋은 장비 보상: %s (%s %+.1f)", tostring(rw.good[1]), tostring(rw.good[2]), tonumber(rw.good[3]) or 0))
  end
  if rw.loading then return set("keep", "보상 장비를 판정하는 중 (잠시 뒤 다시 열어 보세요)") end
  -- 조건부·추천
  if res.dungeon then return set("cond") end
  return set("rec")
end

local function Judge(e, level)
  return Classify(BaseJudge(e, level), e, level)
end

local function Collect()
  local level = UnitLevel("player") or 1
  local remove, kept = {}, {}
  local entries = ReadLogEntries()
  for _, e in ipairs(entries) do
    local ok, res = pcall(Judge, e, level)
    if ok and res then
      res.id, res.title = e.id, e.title or (KQG.QName and KQG.QName(e.id)) or ("퀘스트 " .. e.id)
      if res.remove then remove[#remove + 1] = res else kept[#kept + 1] = res end
    end
  end
  return remove, kept, #entries
end

-- 포기 ------------------------------------------------------------------------

local function LogIndexOf(id)
  for _, e in ipairs(ReadLogEntries()) do
    if e.id == id then return e.index end
  end
  return nil
end

-- 게임의 기본 포기 절차(선택 → 포기 표시 → 포기)를 그대로 씁니다.
local function AbandonOne(id)
  if not LogIndexOf(id) then return false end
  local QL = C_QuestLog
  if QL and QL.SetSelectedQuest and QL.SetAbandonQuest and QL.AbandonQuest then
    local before
    if QL.GetSelectedQuest then
      local ok, v = pcall(QL.GetSelectedQuest)
      if ok then before = Plain(v) end
    end
    local ok = pcall(QL.SetSelectedQuest, id)
    ok = ok and pcall(QL.SetAbandonQuest)
    ok = ok and pcall(QL.AbandonQuest)
    if type(before) == "number" and before ~= id then pcall(QL.SetSelectedQuest, before) end
    return ok and true or false
  elseif SelectQuestLogEntry and SetAbandonQuest and AbandonQuest then
    local idx = LogIndexOf(id)
    local ok = pcall(SelectQuestLogEntry, idx)
    ok = ok and pcall(SetAbandonQuest)
    ok = ok and pcall(AbandonQuest)
    return ok and true or false
  end
  return false
end

local busy = false
local function AbandonList(ids)
  if busy then return end
  busy = true
  local done, fail, names = 0, 0, {}
  local i = 0
  local function step()
    i = i + 1
    local item = ids[i]
    if not item then
      busy = false
      if done > 0 then
        Print(string.format("퀘스트 정리: %d개를 포기했습니다. [%s]", done, table.concat(names, ", ")))
      end
      if fail > 0 then Print(string.format("퀘스트 정리: %d개는 포기하지 못했습니다.", fail)) end
      if KQG.Compute then pcall(KQG.Compute) end
      return
    end
    if InCombatLockdown and InCombatLockdown() then
      busy = false
      Print("전투가 시작되어 퀘스트 정리를 멈췄습니다. 전투가 끝난 뒤 다시 눌러 주세요.")
      return
    end
    if AbandonOne(item.id) then
      done = done + 1
      names[#names + 1] = item.title
    else
      fail = fail + 1
    end
    C_Timer.After(0.4, step)
  end
  step()
end

-- 확인 창 ---------------------------------------------------------------------

local ROWS, ROW_H, W = 12, 22, 400
local cf
local list, keptList, checked, offset = {}, {}, {}, 0

local function FlatButton(parent, text, w, primary, fn)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, 24)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  local base = primary and C_SEL or C_BTN
  local hover = primary and { 0.34, 0.33, 0.31 } or { 0.18, 0.18, 0.20 }
  Solid(b.bg, base[1], base[2], base[3], 1)
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.label:SetPoint("CENTER")
  SetF(b.label, 12, primary)
  b.label:SetText(text)
  if primary then b.label:SetTextColor(1, 1, 1) else b.label:SetTextColor(C_TEXT[1], C_TEXT[2], C_TEXT[3]) end
  b:SetScript("OnEnter", function() Solid(b.bg, hover[1], hover[2], hover[3], 1) end)
  b:SetScript("OnLeave", function() Solid(b.bg, base[1], base[2], base[3], 1) end)
  b:SetScript("OnClick", fn)
  return b
end

local function CountChecked()
  local n = 0
  for _, it in ipairs(list) do if checked[it.id] then n = n + 1 end end
  return n
end

-- (0.51.0) 줄 툴팁의 분류·레벨·보상·후속 (시험에서도 씀): { 글, ... }
local function InfoLines(it)
  local out = {}
  out[#out + 1] = "분류: " .. (CAT_NAME[it.cat] or "?")
  out[#out + 1] = string.format("퀘스트 레벨 %s · 내 레벨 %s (내 레벨보다 %s레벨 넘게 낮으면 회색)",
    tostring(it.lv), tostring(it.myLevel or "?"), tostring(it.grayRange or "?"))
  if it.base and it.base ~= it.reason then out[#out + 1] = "기본 판정: " .. it.base end
  local rw = it.rewards or {}
  out[#out + 1] = "보상: " .. (#rw > 0 and table.concat(rw, ", ") or "장비 보상 자료 없음")
  out[#out + 1] = "후속 퀘스트: " .. (it.follow and "있음" or "없음")
  return out
end

local function SourceLines(it)
  GameTooltip:AddLine("판정 이유: " .. it.reason, C_TEXT[1], C_TEXT[2], C_TEXT[3], true)
  for _, l in ipairs(InfoLines(it)) do GameTooltip:AddLine(l, C_MUTED[1], C_MUTED[2], C_MUTED[3], true) end
  GameTooltip:AddLine("퀘스트 레벨 " .. tostring(it.lv) .. " (출처: " .. it.lvSrc .. ")", C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
  GameTooltip:AddLine("판정 데이터 출처: " .. (it.src or "없음"), C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
  if it.dungeon then
    GameTooltip:AddLine("던전 판정 출처: " .. tostring(it.dsrc), C_DUNGEON[1], C_DUNGEON[2], C_DUNGEON[3], true)
  end
end

local function Redraw()
  if not cf then return end
  local maxOff = math.max(0, #list - ROWS)
  if offset > maxOff then offset = maxOff end
  if offset < 0 then offset = 0 end
  for i = 1, ROWS do
    local row = cf.rows[i]
    local it = list[i + offset]
    if it then
      row.item = it
      local tag = ""
      if it.cat == "cond" and not it.dungeon then tag = tag .. " " .. Hex(C_DUNGEON) .. "(조건부)|r" end
      if it.dungeon then tag = tag .. " " .. Hex(C_DUNGEON) .. "(" .. it.dungeon .. ")|r" end
      if it.questie then tag = tag .. " " .. Hex(C_ACCENT) .. "(Questie)|r" end
      row.name:SetText(it.title .. tag)
      row.lv:SetText(tostring(it.lv))
      if checked[it.id] then
        Solid(row.boxFill, C_ACCENT[1], C_ACCENT[2], C_ACCENT[3], 1)
      else
        Solid(row.boxFill, C_BG[1], C_BG[2], C_BG[3], 1)
      end
      row:Show()
    else
      row.item = nil
      row:Hide()
    end
  end
  local n = CountChecked()
  if #list == 0 then
    cf.empty:Show()
  else
    cf.empty:Hide()
  end
  cf.more:SetText(#list > ROWS and string.format("%d~%d / %d (마우스 휠로 넘김)", offset + 1, math.min(#list, offset + ROWS), #list) or "")
  local nc = { rec = 0, cond = 0, keep = 0, ban = 0 }
  for _, it in ipairs(list) do nc[it.cat or "rec"] = (nc[it.cat or "rec"] or 0) + 1 end
  for _, it in ipairs(keptList) do nc[it.cat or "keep"] = (nc[it.cat or "keep"] or 0) + 1 end
  cf.keptBtn.label:SetText(string.format("남긴 회색 퀘스트 %d개: 유지 %d · 금지 %d (마우스를 올리면 이유)", #keptList, nc.keep, nc.ban))
  if cf.count then
    cf.count:SetText(string.format("받은 퀘스트 %d개 · 회색 %d · 정리 추천 %d · 조건부 %d · 유지 %d · 금지 %d",
      cf.total or 0, #list + #keptList, nc.rec, nc.cond, nc.keep, nc.ban))
  end
  cf.go.label:SetText(string.format("선택한 퀘스트 포기 (%d)", n))
  if n > 0 and not busy then cf.go:Enable() cf.go:SetAlpha(1) else cf.go:Disable() cf.go:SetAlpha(0.45) end
end

local function BuildFrame()
  local f = CreateFrame("Frame", "KQGCleanupFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  f:SetSize(W, 112 + ROWS * ROW_H + 124)
  f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f.bg = f:CreateTexture(nil, "BACKGROUND")
  f.bg:SetAllPoints()
  Solid(f.bg, C_BG[1], C_BG[2], C_BG[3], 0.96)
  f.line = f:CreateTexture(nil, "BORDER")
  f.line:SetPoint("TOPLEFT") f.line:SetPoint("TOPRIGHT") f.line:SetHeight(2)
  Solid(f.line, C_ACCENT[1], C_ACCENT[2], C_ACCENT[3], 1)
  if KQG.Skin then KQG.Skin.TopLine(f, f.line, 2, 0) end
  if UISpecialFrames then table.insert(UISpecialFrames, "KQGCleanupFrame") end

  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  SetF(title, 15, true)
  title:SetPoint("TOPLEFT", 14, -12)
  title:SetTextColor(C_TEXT[1], C_TEXT[2], C_TEXT[3])
  title:SetText("퀘스트 정리")

  local close = CreateFrame("Button", nil, f)
  close:SetSize(20, 20)
  close:SetPoint("TOPRIGHT", -8, -10)
  close.label = close:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  close.label:SetPoint("CENTER")
  SetF(close.label, 15, true)
  close.label:SetText("X")
  close.label:SetTextColor(C_MUTED[1], C_MUTED[2], C_MUTED[3])
  close:SetScript("OnEnter", function() close.label:SetTextColor(C_TEXT[1], C_TEXT[2], C_TEXT[3]) end)
  close:SetScript("OnLeave", function() close.label:SetTextColor(C_MUTED[1], C_MUTED[2], C_MUTED[3]) end)
  close:SetScript("OnClick", function() f:Hide() end)

  local desc = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  SetF(desc, 11)
  desc:SetPoint("TOPLEFT", 14, -36)
  desc:SetWidth(W - 28)
  desc:SetJustifyH("LEFT")
  desc:SetTextColor(C_MUTED[1], C_MUTED[2], C_MUTED[3])
  f.desc = desc
  -- (0.51.0) 분류별 개수
  f.count = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  SetF(f.count, 11)
  f.count:SetPoint("TOPLEFT", 14, -96)
  f.count:SetWidth(W - 28)
  f.count:SetJustifyH("LEFT")
  f.count:SetTextColor(C_ACCENT[1], C_ACCENT[2], C_ACCENT[3])

  f.rows = {}
  for i = 1, ROWS do
    local row = CreateFrame("Button", nil, f)
    row:SetSize(W - 28, ROW_H)
    row:SetPoint("TOPLEFT", 14, -112 - (i - 1) * ROW_H)
    row.hl = row:CreateTexture(nil, "BACKGROUND")
    row.hl:SetAllPoints()
    Solid(row.hl, 1, 1, 1, 0.05)
    row.hl:Hide()
    row.box = row:CreateTexture(nil, "ARTWORK")
    row.box:SetSize(12, 12)
    row.box:SetPoint("LEFT", 4, 0)
    Solid(row.box, C_ACCENT[1], C_ACCENT[2], C_ACCENT[3], 1)
    row.boxFill = row:CreateTexture(nil, "OVERLAY")
    row.boxFill:SetSize(10, 10)
    row.boxFill:SetPoint("CENTER", row.box, "CENTER")
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    SetF(row.name, 12)
    row.name:SetPoint("LEFT", row.box, "RIGHT", 8, 0)
    row.name:SetPoint("RIGHT", row, "RIGHT", -34, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.name:SetTextColor(C_TEXT[1], C_TEXT[2], C_TEXT[3])
    row.lv = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    SetF(row.lv, 12)
    row.lv:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    row.lv:SetTextColor(0.62, 0.62, 0.62)
    row:SetScript("OnClick", function(self)
      if not self.item or busy then return end
      checked[self.item.id] = not checked[self.item.id]
      Redraw()
    end)
    row:SetScript("OnEnter", function(self)
      row.hl:Show()
      if not self.item then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine(self.item.title, 1, 1, 1)
      SourceLines(self.item)
      GameTooltip:AddLine("클릭: 선택/해제", C_ACCENT[1], C_ACCENT[2], C_ACCENT[3])
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() row.hl:Hide() GameTooltip:Hide() end)
    f.rows[i] = row
  end
  f:EnableMouseWheel(true)
  f:SetScript("OnMouseWheel", function(_, d)
    offset = offset - d * 3
    Redraw()
  end)

  f.empty = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  SetF(f.empty, 12)
  f.empty:SetPoint("TOPLEFT", 14, -116)
  f.empty:SetWidth(W - 28)
  f.empty:SetJustifyH("LEFT")
  f.empty:SetTextColor(C_TEXT[1], C_TEXT[2], C_TEXT[3])
  f.empty:SetText("정리할 퀘스트가 없습니다.")

  local listBottom = -112 - ROWS * ROW_H
  f.more = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  SetF(f.more, 10)
  f.more:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, listBottom - 2)
  f.more:SetTextColor(C_MUTED[1], C_MUTED[2], C_MUTED[3])

  f.keptBtn = CreateFrame("Button", nil, f)
  f.keptBtn:SetSize(W - 28, 18)
  f.keptBtn:SetPoint("TOPLEFT", 14, listBottom - 18)
  f.keptBtn.label = f.keptBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  SetF(f.keptBtn.label, 11)
  f.keptBtn.label:SetPoint("LEFT")
  f.keptBtn.label:SetTextColor(C_ACCENT[1], C_ACCENT[2], C_ACCENT[3])
  f.keptBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("남긴 회색 퀘스트", 1, 1, 1)
    if #keptList == 0 then GameTooltip:AddLine("없음", C_MUTED[1], C_MUTED[2], C_MUTED[3]) end
    for i, it in ipairs(keptList) do
      if i > 25 then
        GameTooltip:AddLine(string.format("… 외 %d개", #keptList - 25), C_MUTED[1], C_MUTED[2], C_MUTED[3])
        break
      end
      local tag = it.questie and " (Questie)" or ""
      local pre = it.cat == "ban" and "[금지] " or "[유지] "
      GameTooltip:AddDoubleLine(pre .. it.title .. tag, it.reason, C_TEXT[1], C_TEXT[2], C_TEXT[3], C_MUTED[1], C_MUTED[2], C_MUTED[3])
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("(Questie) 표시: " .. SRC_QUESTIE .. "로 판정", C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
    GameTooltip:AddLine("표시 없음: " .. SRC_KQG .. " 또는 " .. SRC_LOG .. "로 판정", C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
    GameTooltip:Show()
  end)
  f.keptBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  f.warn = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  SetF(f.warn, 11)
  f.warn:SetPoint("TOPLEFT", 14, listBottom - 40)
  f.warn:SetWidth(W - 28)
  f.warn:SetJustifyH("LEFT")
  f.warn:SetTextColor(C_WARN[1], C_WARN[2], C_WARN[3])
  f.warn:SetText("포기하면 진행도와 퀘스트 아이템이 사라지며 되돌릴 수 없습니다. (같은 NPC에게서 다시 받을 수는 있습니다)")

  f.go = FlatButton(f, "선택한 퀘스트 포기", 180, true, function()
    if busy then return end
    if InCombatLockdown and InCombatLockdown() then
      Print("전투 중에는 퀘스트를 정리할 수 없습니다.")
      return
    end
    local ids = {}
    for _, it in ipairs(list) do if checked[it.id] then ids[#ids + 1] = it end end
    if #ids == 0 then return end
    f:Hide()
    AbandonList(ids)
  end)
  f.go:SetPoint("BOTTOMLEFT", 14, 12)
  f.all = FlatButton(f, "모두 선택/해제", 110, false, function()
    local any = CountChecked() < #list
    for _, it in ipairs(list) do checked[it.id] = any end
    Redraw()
  end)
  f.all:SetPoint("LEFT", f.go, "RIGHT", 6, 0)
  f.cancel = FlatButton(f, "취소", 70, false, function() f:Hide() end)
  f.cancel:SetPoint("BOTTOMRIGHT", -14, 12)
  f:Hide()
  return f
end

local function Open()
  if not db() then return end
  if InCombatLockdown and InCombatLockdown() then
    Print("전투 중에는 퀘스트를 정리할 수 없습니다.")
    return
  end
  if busy then Print("퀘스트 정리가 진행 중입니다.") return end
  if not cf then cf = BuildFrame() end
  list, keptList, cf.total = Collect()
  table.sort(list, function(a, b) if a.lv ~= b.lv then return a.lv < b.lv end return a.id < b.id end)
  table.sort(keptList, function(a, b) if a.lv ~= b.lv then return a.lv < b.lv end return a.id < b.id end)
  checked, offset = {}, 0
  for _, it in ipairs(list) do checked[it.id] = (it.cat == "rec") end -- (0.51.0) 정리 추천만 처음부터 체크 (조건부·던전은 직접)
  local gr = KQG.GrayRange and KQG.GrayRange() or 7
  cf.desc:SetText(string.format("회색 퀘스트(내 레벨보다 %d레벨 넘게 낮음)입니다. 정리 추천만 체크했고, %s(조건부)·(던전)|r은 직접 고르세요. "
    .. "안내 중·직업·전문기술·추천 퀘스트·가방 보상은 정리 금지, 좋은 장비 보상·연계는 유지입니다. "
    .. "줄에 마우스를 올리면 이유·보상·출처가 나옵니다. %s(Questie)|r = Questie 데이터로 판정.", gr, Hex(C_DUNGEON), Hex(C_ACCENT)))
  Redraw()
  cf:Show()
end

-- (0.54.0) 정리 추천(cat "rec") 퀘스트 목록: { { id=, title=, lv= }, ... } 낮은 레벨부터. Flow.lua 목록 가득 안내에서 씀
KQG.CleanupRecommend = function()
  local ok, list = pcall(Collect)
  local out = {}
  for _, it in ipairs(ok and list or {}) do
    if it.cat == "rec" then out[#out + 1] = { id = it.id, title = it.title, lv = it.lv } end
  end
  table.sort(out, function(a, b)
    if (a.lv or 0) ~= (b.lv or 0) then return (a.lv or 0) < (b.lv or 0) end
    return a.id < b.id
  end)
  return out
end

KQG.CleanupOpen = function()
  local ok, err = pcall(Open)
  if not ok then Print("퀘스트 정리 오류: " .. tostring(err)) end
end

-- (0.80.0) 통합 창 모험 › 정리 카드 페이지(KitPages.lua)용 함수. 판정·포기 절차는 위 확인 창과 같습니다.
local CAPI = {}
KQG.CleanupAPI = CAPI
CAPI.CAT_NAME = CAT_NAME
-- 정리 대상(list), 남긴 회색 퀘스트(kept), 받은 퀘스트 수. 둘 다 낮은 레벨부터
function CAPI.Collect()
  local l, k, total = Collect()
  local function byLv(a, b) if a.lv ~= b.lv then return a.lv < b.lv end return a.id < b.id end
  table.sort(l, byLv)
  table.sort(k, byLv)
  return l, k, total
end
CAPI.InfoLines = InfoLines
function CAPI.Busy() return busy end
function CAPI.GrayRange() return KQG.GrayRange and KQG.GrayRange() or 7 end
CAPI.SRC = { questie = SRC_QUESTIE, kqg = SRC_KQG, log = SRC_LOG }
-- 고른 퀘스트 포기 (items = Collect 줄). 전투 중·진행 중이면 false
function CAPI.Abandon(items)
  if busy then Print("퀘스트 정리가 진행 중입니다.") return false end
  if InCombatLockdown and InCombatLockdown() then Print("전투 중에는 퀘스트를 정리할 수 없습니다.") return false end
  if type(items) ~= "table" or #items == 0 then return false end
  AbandonList(items)
  return true
end

-- 퀘스트 목록(L) 창 버튼 -------------------------------------------------------
-- 게임의 퀘스트 패널(QuestMapFrame) 오른쪽 위, 지도 창 제목 줄에 작은 버튼을 둡니다.
-- 버튼은 QuestMapFrame의 자식이 아니라 지도 창(QuestMapFrame의 부모)의 자식입니다. DaylightUI 퀘스트 일지가
-- QuestMapFrame의 자식을 모두 투명하게 만들기 때문입니다. 대신 QuestMapFrame이 보일 때만 보이게 합니다.
-- Shift+끌기로 옮길 수 있고, 위치는 KQGDB.cleanBtnPos에 저장합니다.
local logBtn

local function PlaceLogBtn()
  if not logBtn then return end
  local anchor = logBtn.anchor
  local p = db() and db().cleanBtnPos
  logBtn:ClearAllPoints()
  if type(p) == "table" and type(p.x) == "number" and type(p.y) == "number" then
    logBtn:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", p.x, p.y)
  else
    logBtn:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", -60, 22)
  end
end

local function ApplyLogBtn()
  if not logBtn then return end
  local off = db() and db().cleanBtnOff
  if not off and logBtn.anchor:IsShown() then logBtn:Show() else logBtn:Hide() end
end

-- (0.52.1) 두 버튼 옮기기: 어느 버튼을 끌어도 퀘스트 정리 버튼(부모)이 움직이고, 위치는 KQGDB.cleanBtnPos
local function LogBtnDragStart()
  if not logBtn then return end
  logBtn:StartMoving()
  logBtn.moving = true
end
local function LogBtnDragStop()
  local self = logBtn
  if not (self and self.moving) then return end
  self.moving = nil
  self:StopMovingOrSizing()
  local par = self.anchor
  local r, t = self:GetRight(), self:GetTop()
  local pr, pt = par:GetRight(), par:GetTop()
  local d = db()
  if d and r and t and pr and pt then
    local s = self:GetEffectiveScale() / par:GetEffectiveScale()
    d.cleanBtnPos = { x = math.floor((r * s - pr) + 0.5), y = math.floor((t * s - pt) + 0.5) }
  end
  PlaceLogBtn()
end
KQG.CleanupResetLogButton = function()
  local d = db()
  if d then d.cleanBtnPos = nil end
  PlaceLogBtn()
  Print("퀘스트 목록(L) 창의 [퀘스트 정리]·[추적 해제] 버튼을 원래 자리로 옮겼습니다.")
end

-- (0.52.1) 추적 중인 퀘스트 번호들. 새 API(C_QuestLog)가 없으면 예전 API(목록 위치)로 셈
local function WatchedIDs()
  local out = {}
  local QL = C_QuestLog
  if QL and type(QL.GetNumQuestWatches) == "function" and type(QL.GetQuestIDForQuestWatchIndex) == "function" then
    local ok, n = pcall(QL.GetNumQuestWatches)
    if ok and type(n) == "number" and Plain(n) ~= nil then
      for i = 1, n do
        local ok2, id = pcall(QL.GetQuestIDForQuestWatchIndex, i)
        if ok2 and type(id) == "number" and Plain(id) ~= nil and id > 0 then out[#out + 1] = id end
      end
    end
  end
  return out
end

-- (0.52.1) 추적 중인 퀘스트를 모두 추적 해제. 돌려줌: 해제한 개수
local function UntrackAll()
  local n = 0
  local QL = C_QuestLog
  if QL and type(QL.RemoveQuestWatch) == "function" then
    for _, id in ipairs(WatchedIDs()) do
      if pcall(QL.RemoveQuestWatch, id) then n = n + 1 end
    end
  end
  -- 예전 API: 목록 위치로 뒤에서부터 해제
  local num, idxOf, remove = rawget(_G, "GetNumQuestWatches"), rawget(_G, "GetQuestIndexForWatch"), rawget(_G, "RemoveQuestWatch")
  if n == 0 and type(num) == "function" and type(idxOf) == "function" and type(remove) == "function" then
    local ok, c = pcall(num)
    if ok and type(c) == "number" and Plain(c) ~= nil then
      for i = c, 1, -1 do
        local ok2, idx = pcall(idxOf, i)
        if ok2 and type(idx) == "number" and pcall(remove, idx) then n = n + 1 end
      end
    end
  end
  return n
end
KQG.UntrackAll = UntrackAll

local function BuildLogBtn()
  if logBtn then return true end
  local qm = _G.QuestMapFrame
  if type(qm) ~= "table" or type(qm.GetObjectType) ~= "function" then return false end
  local parent = qm:GetParent() or _G.WorldMapFrame or UIParent
  local b = CreateFrame("Button", nil, parent)
  b.anchor = qm
  b:SetSize(78, 20)
  b:SetFrameLevel(math.max(520, (qm:GetFrameLevel() or 0) + 20))
  b:SetClampedToScreen(true)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  Solid(b.bg, C_BTN[1], C_BTN[2], C_BTN[3], 0.9)
  b.edge = b:CreateTexture(nil, "BORDER")
  b.edge:SetPoint("BOTTOMLEFT") b.edge:SetPoint("BOTTOMRIGHT") b.edge:SetHeight(1)
  Solid(b.edge, C_ACCENT[1], C_ACCENT[2], C_ACCENT[3], 0.9)
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.label:SetPoint("CENTER", 0, 1)
  SetF(b.label, 11, true)
  b.label:SetText("퀘스트 정리")
  b.label:SetTextColor(C_ACCENT[1], C_ACCENT[2], C_ACCENT[3])
  b:SetMovable(true)
  -- (0.52.1) 끌면 두 버튼이 같이 옮겨짐(Shift 없이도), 오른쪽 클릭은 원래 자리로
  b:RegisterForDrag("LeftButton")
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnDragStart", function() LogBtnDragStart() end)
  b:SetScript("OnDragStop", function() LogBtnDragStop() end)
  b:SetScript("OnClick", function(_, btn)
    if btn == "RightButton" then KQG.CleanupResetLogButton() return end
    KQG.CleanupOpen()
  end)
  b:SetScript("OnEnter", function(self)
    Solid(self.bg, 0.18, 0.18, 0.20, 0.95)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine("퀘스트 정리 (KQuestGuide)", 1, 1, 1)
    GameTooltip:AddLine("더 이상 쓸모없는 회색 퀘스트를 골라 포기합니다. 확인 창이 먼저 열립니다.", C_TEXT[1], C_TEXT[2], C_TEXT[3], true)
    GameTooltip:AddLine("끌기: 두 버튼 같이 옮기기 · 오른쪽 클릭: 원래 자리 · /kqg 정리 버튼: 숨기기", C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function(self)
    Solid(self.bg, C_BTN[1], C_BTN[2], C_BTN[3], 0.9)
    GameTooltip:Hide()
  end)
  -- (0.52.1) [추적 해제] 버튼: 퀘스트 정리 버튼 왼쪽에 붙어서 같이 움직이고 같이 숨음
  local u = CreateFrame("Button", nil, b)
  u:SetSize(70, 20)
  u:SetPoint("RIGHT", b, "LEFT", -4, 0)
  u.bg = u:CreateTexture(nil, "BACKGROUND")
  u.bg:SetAllPoints()
  Solid(u.bg, C_BTN[1], C_BTN[2], C_BTN[3], 0.9)
  u.edge = u:CreateTexture(nil, "BORDER")
  u.edge:SetPoint("BOTTOMLEFT") u.edge:SetPoint("BOTTOMRIGHT") u.edge:SetHeight(1)
  Solid(u.edge, C_ACCENT[1], C_ACCENT[2], C_ACCENT[3], 0.9)
  u.label = u:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  u.label:SetPoint("CENTER", 0, 1)
  SetF(u.label, 11, true)
  u.label:SetText("추적 해제")
  u.label:SetTextColor(C_ACCENT[1], C_ACCENT[2], C_ACCENT[3])
  u:RegisterForDrag("LeftButton")
  u:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  u:SetScript("OnDragStart", function() LogBtnDragStart() end)
  u:SetScript("OnDragStop", function() LogBtnDragStop() end)
  u:SetScript("OnClick", function(_, btn)
    if btn == "RightButton" then KQG.CleanupResetLogButton() return end
    local ok, n = pcall(UntrackAll)
    if not ok then Print("추적 해제 오류: " .. tostring(n)) return end
    if n > 0 then Print("추적 중인 퀘스트 " .. n .. "개를 모두 추적 해제했습니다.")
    else Print("추적 중인 퀘스트가 없습니다.") end
    GameTooltip:Hide()
  end)
  u:SetScript("OnEnter", function(self)
    Solid(self.bg, 0.18, 0.18, 0.20, 0.95)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    GameTooltip:AddLine("전체 추적 해제 (KQuestGuide)", 1, 1, 1)
    GameTooltip:AddLine(string.format("오른쪽 목록에 추적 중인 퀘스트 %d개를 한 번에 추적 해제합니다. 퀘스트는 포기하지 않습니다.", #WatchedIDs()),
      C_TEXT[1], C_TEXT[2], C_TEXT[3], true)
    GameTooltip:AddLine("끌기: 두 버튼 같이 옮기기 · 오른쪽 클릭: 원래 자리", C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
    GameTooltip:Show()
  end)
  u:SetScript("OnLeave", function(self)
    Solid(self.bg, C_BTN[1], C_BTN[2], C_BTN[3], 0.9)
    GameTooltip:Hide()
  end)
  b.untrack = u
  logBtn = b
  PlaceLogBtn()
  ApplyLogBtn()
  qm:HookScript("OnShow", function() pcall(ApplyLogBtn) end)
  qm:HookScript("OnHide", function() pcall(ApplyLogBtn) end)
  return true
end

KQG.CleanupToggleLogButton = function()
  local d = db()
  if not d then return end
  d.cleanBtnOff = not d.cleanBtnOff
  if not d.cleanBtnOff then pcall(BuildLogBtn) end
  ApplyLogBtn()
  Print("퀘스트 목록(L) 창의 [퀘스트 정리] 버튼 " .. (d.cleanBtnOff and "숨김" or "표시"))
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", function(self, e, name)
  if e == "ADDON_LOADED" and name ~= "Blizzard_WorldMap" then return end
  local ok, built = pcall(BuildLogBtn)
  if ok and built then self:UnregisterAllEvents() end
end)
