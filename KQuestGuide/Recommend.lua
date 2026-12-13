-- 추천 퀘스트 판정 (0.30.0, 0.93.0 개편): 레벨링에 꼭 필요하지는 않지만 오래 도움이 되는 퀘스트의 기본 판정
--   * 목록은 RecommendData.lua(직접 고른 표)만 씁니다.
--   * 받을 수 있는지: 각 단계의 퀘스트 종족·직업 조건(QuestieDB 사실값, D.quests)으로 판정합니다.
--     한 단계라도 내가 받을 수 있는 퀘스트가 없으면 그 항목은 보이지 않습니다(진영 전용 퀘스트가 자동으로 빠짐).
--     보상을 쓸 수 있는 직업 제한(classes, 예: 사냥꾼 화살통)도 봅니다.
--   * 진행 상태: 퀘스트 로그(진행 중·완료 가능)와 C_QuestLog.IsQuestFlaggedCompleted(없으면 IsQuestFlaggedCompleted).
--     완료 여부를 물을 수 없거나 비밀값이면 추측하지 않고 "확인 불가"로 둡니다.
--     반복 퀘스트(완료 기록이 남지 않음)는 보상 아이템을 가지고 있으면 "보유"로 표시합니다.
--   * 이름·NPC·위치: KQuestGuide 자료(한글) → 게임이 아는 제목 → 설치된 Questie 자료(읽기만, "(Questie)" 표시) 순서.
--   * 길 안내: 진행 중이면 KQG.RouteQuest(목표·제출), 아직 안 받았으면 시작 NPC·물건으로 KQG.SetForced(kind "accept").
--   * (0.93.0) 등급·이유·알림은 RecommendEngine.lua(KQG.RecEngine), 화면은 메인 창 모험 › 추천(KitPages.lua). 예전 창은 없앰.
-- 명령: /kqg 추천 (페이지 열기/닫기), /kqg 추천 진단, /kqg 추천 알림.
-- 저장: KQGDB.recommend = { grade, sel, notify, byChar }
local KQG = KQG
if not KQG then return end

local D = KQG.RecommendData
local Q, F = KQG.Q, KQG.F
local function Print(m) if KQG.Print then KQG.Print(m) end end
local function db()
  local d = KQG.DB and KQG.DB()
  if type(d) ~= "table" then return nil end
  if type(d.recommend) ~= "table" then d.recommend = {} end
  local r = d.recommend
  if r.grade == nil then r.grade = "all" end
  return r
end

local function Secret(v)
  if issecretvalue then
    local ok, r = pcall(issecretvalue, v)
    return ok and r
  end
  return false
end

---------------------------------------------------------------------------
-- 판정 (창 없이도 쓰는 부분. 오프라인 시험에서 직접 부름)
---------------------------------------------------------------------------
local function MyClassFile()
  local ok, _, file = pcall(UnitClass, "player")
  if ok and type(file) == "string" then return file end
  return nil
end

-- 이 퀘스트를 내 종족·직업이 받을 수 있는지 (D.quests의 Questie 마스크. 자료가 없으면 KQG 자료, 그것도 없으면 받을 수 있다고 봄)
local function QuestOK(id)
  local qi = D and D.quests and D.quests[id]
  local races, classes
  if qi then
    races, classes = qi[4], qi[5]
  elseif Q and Q[id] then
    races, classes = Q[id][F.RACES], Q[id][F.CLASSES]
  end
  if not KQG.Bit(races, KQG.RaceBit()) then return false end
  if not KQG.Bit(classes, KQG.ClassBit()) then return false end
  return true
end

-- 한 단계(번호 또는 { 번호, 번호 })에서 내가 받을 수 있는 퀘스트 목록
local function StepPick(step)
  local out = {}
  if type(step) == "table" then
    for _, id in ipairs(step) do if QuestOK(id) then out[#out + 1] = id end end
  elseif type(step) == "number" and QuestOK(step) then
    out[1] = step
  end
  return out
end

-- 이 항목을 지금 캐릭터에게 보여 줄지
local function EntryOK(e)
  if type(e) ~= "table" or type(e.steps) ~= "table" or #e.steps == 0 then return false end
  if e.side and KQG.Faction and e.side ~= KQG.Faction() then return false end
  if e.classes then
    local mine, hit = MyClassFile(), false
    for _, c in ipairs(e.classes) do if c == mine then hit = true end end
    if not hit then return false end
  end
  for _, s in ipairs(e.steps) do
    if #StepPick(s) == 0 then return false end
  end
  return true
end

-- 완료 기록: true / false / nil(물을 수 없음)
local function Completed(id)
  local fn = (C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted) or rawget(_G, "IsQuestFlaggedCompleted")
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, id)
  if not ok or Secret(v) then return nil end
  return v and true or false
end

-- 퀘스트 하나의 상태: "done" "complete"(제출 가능) "accepted"(진행 중) "none"(미수락) "unknown"(확인 불가)
local function QState(id)
  if KQG.InLog and KQG.InLog(id) then
    return (KQG.LogComplete and KQG.LogComplete(id)) and "complete" or "accepted"
  end
  local c = Completed(id)
  if c == nil then return "unknown" end
  return c and "done" or "none"
end

-- 한 단계의 상태 (내가 받을 수 있는 퀘스트 중 하나라도 끝냈으면 끝)
local STEP_RANK = { done = 5, complete = 4, accepted = 3, none = 2, unknown = 1 }
local function StepState(step)
  local best, bestId = nil, nil
  local list = StepPick(step)
  local anyUnknown = false
  for _, id in ipairs(list) do
    local s = QState(id)
    if s == "unknown" then anyUnknown = true end
    if not best or STEP_RANK[s] > STEP_RANK[best] then best, bestId = s, id end
  end
  -- 끝낸 것이 없고, 어느 하나라도 확인 불가이면 단계도 확인 불가
  if best == "none" and anyUnknown then best = "unknown" end
  return best or "unknown", bestId or list[1]
end

local function HasItem(item)
  local fn = (C_Item and C_Item.GetItemCount) or rawget(_G, "GetItemCount")
  if type(fn) ~= "function" then return nil end
  local ok, n = pcall(fn, item, true)
  if not ok or Secret(n) or type(n) ~= "number" then return nil end
  return n > 0
end

-- 내 진영에 해당하는 보상만 (side가 없으면 공통)
local function MyRewards(e)
  local out, fac = {}, KQG.Faction and KQG.Faction()
  for _, r in ipairs(e.rewards or {}) do
    if not r.side or r.side == fac then out[#out + 1] = r end
  end
  return out
end

-- 이 항목 보상 중 가장 큰 가방 칸 수 (가방이 아니면 0)
local function MaxSlots(e)
  local m = 0
  for _, r in ipairs(MyRewards(e)) do
    local s = r.slots or (D.items[r.item] and D.items[r.item][2]) or 0
    if s > m then m = s end
  end
  return m
end

-- 항목 상태: state("done" "progress" "none" "unknown" "owned"), 끝낸 단계 수, 전체 단계 수, 지금 단계 번호
local function EntryState(e)
  local n = #e.steps
  if e.repeatable then
    for _, r in ipairs(MyRewards(e)) do
      if HasItem(r.item) then return "owned", n, n, n end
    end
    local s = StepState(e.steps[1])
    if s == "complete" or s == "accepted" then return "progress", 0, n, 1 end
    return "unknown", 0, n, 1
  end
  local doneN, cur, anyLog, anyUnknown = 0, nil, false, false
  for i, step in ipairs(e.steps) do
    local s = StepState(step)
    if s == "done" then
      doneN = doneN + 1
    else
      if not cur then cur = i end
      if s == "complete" or s == "accepted" then anyLog = true end
      if s == "unknown" then anyUnknown = true end
    end
  end
  if StepState(e.steps[n]) == "done" then return "done", n, n, n end
  if anyLog or doneN > 0 then return "progress", doneN, n, cur or n end
  if anyUnknown then return "unknown", doneN, n, cur or 1 end
  return "none", doneN, n, cur or 1
end

-- 탭과 완료 보기 설정으로 목록 만들기 (보이는 순서 = 자료 순서)
local function BuildList(tab, showDone)
  local out = {}
  for _, e in ipairs(D and D.list or {}) do
    if (tab == "all" or e.cat == tab) and EntryOK(e) then
      local st = EntryState(e)
      if showDone or (st ~= "done" and st ~= "owned") then out[#out + 1] = e end
    end
  end
  return out
end

-- 탭마다 보이는 항목 수 (완료 포함 전체, 완료)
local function CountTab(tab)
  local all, done = 0, 0
  for _, e in ipairs(D and D.list or {}) do
    if (tab == "all" or e.cat == tab) and EntryOK(e) then
      all = all + 1
      local st = EntryState(e)
      if st == "done" or st == "owned" then done = done + 1 end
    end
  end
  return all, done
end

---------------------------------------------------------------------------
-- 이름·위치 (KQG 자료 → 게임 → Questie)
---------------------------------------------------------------------------
local function QDB()
  local QL = rawget(_G, "QuestieLoader")
  local qs = rawget(_G, "Questie")
  if type(QL) ~= "table" or type(QL.ImportModule) ~= "function" then return nil end
  if type(qs) ~= "table" or qs.started ~= true then return nil end
  local ok, mod = pcall(QL.ImportModule, QL, "QuestieDB")
  if ok and type(mod) == "table" and type(mod.QueryQuestSingle) == "function" then return mod end
  return nil
end

local function QGet(fn, id, field)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, id, field)
  if ok then return v end
  return nil
end

local function AreaMap(area)
  local m = KQG.UiMapOf and KQG.UiMapOf(area)
  if m then return m end
  local QL = rawget(_G, "QuestieLoader")
  if type(QL) ~= "table" or type(QL.ImportModule) ~= "function" then return nil end
  local ok, Z = pcall(QL.ImportModule, QL, "ZoneDB")
  if not ok or type(Z) ~= "table" or type(Z.GetUiMapIdByAreaId) ~= "function" then return nil end
  local ok2, mm = pcall(Z.GetUiMapIdByAreaId, Z, area)
  if ok2 and type(mm) == "number" and mm > 0 then return mm end
  return nil
end

local function ZoneText(area)
  if type(area) ~= "number" or area <= 0 then return nil end
  local map = AreaMap(area)
  if map and KQG.MapName then return KQG.MapName(map) end
  if C_Map and C_Map.GetAreaInfo then
    local ok, n = pcall(C_Map.GetAreaInfo, area)
    if ok and type(n) == "string" and n ~= "" and not Secret(n) then return n end
  end
  return nil
end

local function GameTitle(id)
  if C_QuestLog and C_QuestLog.GetTitleForQuestID then
    local ok, t = pcall(C_QuestLog.GetTitleForQuestID, id)
    if ok and type(t) == "string" and t ~= "" and not Secret(t) then return t end
  end
  return nil
end

-- 퀘스트 이름과 출처("kqg" "game" "data")
local function QTitle(id)
  local r = Q and Q[id]
  if r and r[F.NAME] then return r[F.NAME], "kqg" end
  local g = GameTitle(id)
  if g then return g, "game" end
  local qi = D.quests[id]
  if qi and qi[1] then return qi[1], "data" end
  return "퀘스트 #" .. id, "data"
end

local function ItemName(item)
  local fn = (C_Item and C_Item.GetItemNameByID) or rawget(_G, "GetItemInfo")
  if type(fn) == "function" then
    local ok, n = pcall(fn, item)
    if ok and type(n) == "string" and n ~= "" and not Secret(n) then return n end
  end
  local it = D.items[item]
  return (it and it[1]) or ("아이템 #" .. item)
end

-- Questie 시작/완료 대상({ {npc...}, {object...}, {item...} })의 첫 위치: { kind, id, area, x, y, name }
local function QuestieUnit(list)
  local qdb = QDB()
  if not qdb or type(list) ~= "table" then return nil end
  local kinds = { { "n", qdb.QueryNPCSingle }, { "o", qdb.QueryObjectSingle } }
  for k, kind in ipairs(kinds) do
    for _, uid in ipairs(type(list[k]) == "table" and list[k] or {}) do
      if type(uid) == "number" then
        local nm = QGet(kind[2], uid, "name")
        local sp = QGet(kind[2], uid, "spawns")
        if type(sp) == "table" then
          for area, pts in pairs(sp) do
            local p = type(pts) == "table" and pts[1]
            if type(area) == "number" and type(p) == "table" and type(p[1]) == "number" and p[1] > 0 then
              return { kind[1], uid, area, p[1], p[2], type(nm) == "string" and nm or "?" }
            end
          end
        end
        if type(nm) == "string" then return { kind[1], uid, nil, nil, nil, nm } end
      end
    end
  end
  local items = type(list[3]) == "table" and list[3] or {}
  if type(items[1]) == "number" then return { "i", items[1], nil, nil, nil, ItemName(items[1]) } end
  return nil
end

-- 시작(which = "start") 또는 완료("end") 위치. 두 번째 값 = "(Questie)" 출처 표시 여부
local function Spot(id, which)
  local r = Q and Q[id]
  local s = r and r[which == "start" and F.START or F.END]
  if type(s) == "table" then return s, false end
  local bs = KQG.BookGuide and KQG.BookGuide.TierSpot(id)   -- (0.95.0) 도서관의 친구: 내 진영 사서
  if bs then return bs, false end
  local qdb = QDB()
  if qdb then
    local u = QuestieUnit(QGet(qdb.QueryQuestSingle, id, which == "start" and "startedBy" or "finishedBy"))
    if u then return u, true end
  end
  return nil, false
end

local function SpotText(s, fromQ)
  if not s then return "정보 없음" end
  local name = tostring(s[6] or "?")
  if s[1] == "i" then return "아이템「" .. name .. "」" .. (fromQ and " (Questie)" or "") end
  local t = name
  local z = ZoneText(s[3])
  if z then t = t .. " · " .. z end
  if type(s[4]) == "number" and s[4] >= 0 and type(s[5]) == "number" then t = t .. string.format(" (%.0f, %.0f)", s[4], s[5]) end
  if fromQ then t = t .. " (Questie)" end
  return t
end

local function GoalText(id)
  local r = Q and Q[id]
  if r and type(r[F.TEXT]) == "string" and r[F.TEXT] ~= "" then return r[F.TEXT], false end
  local qdb = QDB()
  local t = qdb and QGet(qdb.QueryQuestSingle, id, "objectivesText")
  if type(t) == "table" and type(t[1]) == "string" and t[1] ~= "" then return t[1], true end
  return nil, false
end

-- 지금 할 단계의 퀘스트로 길 안내
local function GuideTo(id)
  if type(id) ~= "number" then return false end
  if KQG.InLog and KQG.InLog(id) then
    if KQG.RouteQuest then return KQG.RouteQuest(id) end
    return false
  end
  local s, fromQ = Spot(id, "start")
  if not s or s[1] == "i" then
    Print((s and "아이템으로 시작하는 퀘스트입니다: " or "시작 위치 정보가 없습니다: ") .. (QTitle(id)))
    return false
  end
  local map = AreaMap(s[3])
  if not map or type(s[4]) ~= "number" or s[4] < 0 or not KQG.SetForced then
    Print("시작 위치 정보가 없습니다: " .. (QTitle(id)))
    return false
  end
  local name = QTitle(id)
  local loc = { s[1], s[2], s[3], s[4], s[5], tostring(s[6] or "?") .. (fromQ and " (Questie)" or ""), s[7] }
  KQG.SetForced({ kind = "accept", key = "rcm" .. id, loc = loc, map = map, quests = { id }, label = "[추천 퀘스트] " .. name })
  Print("안내 시작: " .. SpotText(s, fromQ) .. " - " .. name)
  return true
end

---------------------------------------------------------------------------
-- 표시용 글 (모험 › 추천 페이지·비서가 씀)
---------------------------------------------------------------------------
local C_TEXT = { 0.949, 0.933, 0.902 }
local C_MUTED = { 0.55, 0.51, 0.45 }
local C_DONE = { 0.24, 0.50, 0.30 }
local C_GOLD = { 1.0, 0.82, 0.0 }
local function Hex(c) return string.format("|cff%02x%02x%02x", math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255)) end

local STATE_TEXT = {
  done = Hex(C_DONE) .. "완료|r",
  owned = Hex(C_DONE) .. "보유|r",
  progress = "|cff4db8e0진행 중|r",
  none = Hex(C_TEXT) .. "미수락|r",
  unknown = Hex(C_MUTED) .. "확인 불가|r",
}
local QSTATE_TEXT = {
  done = Hex(C_DONE) .. "완료|r",
  complete = Hex(C_GOLD) .. "제출 가능|r",
  accepted = "|cff4db8e0진행 중|r",
  none = Hex(C_MUTED) .. "미수락|r",
  unknown = Hex(C_MUTED) .. "확인 불가|r",
}
-- 꼬리표 색 (열쇠·입장은 금색, 기간한정은 주황 등)
local TAG_COLOR = {
  ["열쇠"] = "|cffffd200", ["입장"] = "|cffffd200", ["지름길"] = "|cffffd200", ["공격대"] = "|cffff8c40",
  ["탈것"] = "|cffb8b3a8", ["장비"] = "|cff4db8e0", ["기간한정"] = "|cffff8c40", ["평판 필요"] = "|cffc080ff",
  ["직업 전용"] = "|cffe0c070", ["재료 필요"] = "|cffc2b59e", ["숨은 연계"] = "|cffb8b3a8", ["Forever 신규"] = "|cff80c8ff",
}
local function TagText(e)
  local t = {}
  for _, g in ipairs(e.tags or {}) do t[#t + 1] = (TAG_COLOR[g] or "|cffc2b59e") .. "[" .. g .. "]|r" end
  for _, r in ipairs(MyRewards(e)) do
    if r.check then t[#t + 1] = "|cffff6060[게임 확인 필요]|r" break end
  end
  return table.concat(t, " ")
end
local CAT_NAME = {}
for _, c in ipairs(D and D.cats or {}) do CAT_NAME[c[1]] = c[2] end

local function RewardShort(e)
  local best, bestSlots = nil, -1
  for _, r in ipairs(MyRewards(e)) do
    local s = r.slots or (D.items[r.item] and D.items[r.item][2]) or 0
    if s > bestSlots then best, bestSlots = r, s end
  end
  if not best then return "" end
  return ItemName(best.item) .. (bestSlots > 0 and (" " .. bestSlots .. "칸") or "")
end

local function EntryTitle(e)
  if e.title then return e.title end
  local last = StepPick(e.steps[#e.steps])
  return (QTitle(last[1] or 0))
end

local function EntryLevels(e)
  local first = StepPick(e.steps[1])[1]
  local last = StepPick(e.steps[#e.steps])[1]
  local qf, ql = first and D.quests[first], last and D.quests[last]
  local minL = qf and qf[3]
  local recL = ql and ql[2]
  if Q and first and Q[first] and Q[first][F.MIN] then minL = Q[first][F.MIN] end
  return minL, recL
end

-- 상세의 단계 줄 목록: { id, n, state, text, sub, alt }
local function StepLines(e)
  local out = {}
  for i, step in ipairs(e.steps) do
    local s, id = StepState(step)
    local name = QTitle(id or 0)
    local sp, fromQ = Spot(id, "start")
    local qi = D.quests[id]
    local lv = qi and qi[3] and ("수락 " .. qi[3] .. " · ") or ""
    out[#out + 1] = { id = id, n = i, state = s, alt = #StepPick(step) > 1,
      text = string.format("%d. %s", i, name), sub = lv .. "시작: " .. SpotText(sp, fromQ) }
  end
  return out
end

---------------------------------------------------------------------------
-- 여는 함수·명령
--   (0.93.0) 예전 추천 창 KQGRecommendFrame은 없앴습니다(승인 D-6). 길잡이 [추천 퀘스트 관리] 단추·≡ 메뉴·/kqg 추천은
--   메인 창 모험 › 추천 페이지(KitPages.lua)를 열고, 이미 그 화면이면 닫습니다.
---------------------------------------------------------------------------
KQG.RecommendToggle = function()
  local KP = KQG.KitPages
  if KP and KP.OpenRecommend and KP.OpenRecommend() then return end
  Print("추천 퀘스트 화면은 아제로스 비서 메인 창(/비서)에서 엽니다. AzerothCompanion을 설치하거나 업데이트해 주세요.")
end

-- /kqg 추천 [진단|알림]
KQG.RecommendCommand = function(rest)
  rest = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local RE = KQG.RecEngine
  if rest ~= "" and RE and RE.Command then
    local ok, done = pcall(RE.Command, rest)
    if ok and done then return end
    if not ok then Print("추천 퀘스트 명령 오류: " .. tostring(done)) return end
    Print("/kqg 추천 · /kqg 추천 진단 · /kqg 추천 알림 (알림 켜기/끄기)")
    return
  end
  KQG.RecommendToggle()
end

-- (0.64.0) 비서용 읽기 전용 목록: 지금 캐릭터에게 보이고 아직 끝나지 않은 추천 항목의 복사본
--   { key, cat, catName, title, why, tags = {}, state("progress" "none" "unknown"), doneN, total, quest(지금 단계 퀘스트), minL, recL, reward }
--   (0.93.0) 엔진(RecommendEngine.lua)이 있으면 grade(등급 열쇠)·gradeName·reason(첫 이유)을 더하고, 등급 순서로 돌려줌.
--   제외·검증 대기 항목은 넣지 않습니다. 화면·저장 자료는 건드리지 않습니다.
KQG.RecommendEntries = function()
  local out = {}
  local RE = KQG.RecEngine
  local evs
  if RE and RE.All then
    local ok, all = pcall(RE.All)
    if ok and type(all) == "table" then evs = all end
  end
  local function add(e, ev)
    local st, doneN, total, cur = EntryState(e)
    if st == "done" or st == "owned" then return end
    local minL, recL = EntryLevels(e)
    local tags = {}
    for _, g in ipairs(e.tags or {}) do tags[#tags + 1] = g end
    local _, qid = StepState(e.steps[cur or 1])
    out[#out + 1] = {
      key = e.key, cat = e.cat, catName = CAT_NAME[e.cat], title = EntryTitle(e), why = e.why, tags = tags,
      state = st, doneN = doneN, total = total, quest = qid, minL = minL, recL = recL, reward = RewardShort(e),
      grade = ev and ev.grade or nil, gradeName = ev and RE.NAME[ev.grade] or nil, reason = ev and RE.FirstReason(ev) or nil,
    }
  end
  if evs then
    for _, ev in ipairs(evs) do
      if ev.grade ~= "skip" and ev.grade ~= "wait" and ev.grade ~= "done" then add(ev.e, ev) end
    end
    return out
  end
  for _, e in ipairs(D and D.list or {}) do
    if EntryOK(e) then add(e, nil) end
  end
  return out
end

-- (0.80.0) 통합 창 모험 › 추천 카드 페이지(KitPages.lua)와 (0.93.0) 엔진(RecommendEngine.lua)이 쓰는 읽기 함수들
KQG.RecAPI = {
  BuildList = BuildList, CountTab = CountTab, EntryState = EntryState, EntryLevels = EntryLevels, EntryTitle = EntryTitle,
  RewardShort = RewardShort, TagText = TagText, StepLines = StepLines, MyRewards = MyRewards, ItemName = ItemName,
  HasItem = HasItem, ZoneText = ZoneText, StepPick = StepPick, GuideTo = GuideTo, CatName = CAT_NAME,
  EntryOK = EntryOK, QState = QState, StepState = StepState, Completed = Completed, QTitle = QTitle,
  Spot = Spot, SpotText = SpotText, AreaMap = AreaMap, MaxSlots = MaxSlots,
  Cats = function() return D and D.cats or {} end, Quests = function() return D and D.quests or {} end,
  Items = function() return D and D.items or {} end, Data = function() return D and D.list or {} end,
  DB = db, StateText = STATE_TEXT, QStateText = QSTATE_TEXT,
  Ready = function() return D ~= nil and D.list ~= nil end,
}
