-- (0.55.0) 목표별 진행 상태: KQG.Obj
--   게임 퀘스트 목록이 보여 주는 목표 수량(C_QuestLog.GetQuestObjectives)을 목표마다 읽고,
--   KQG_OBJ 자료 줄(목표 위치)과 맞춰서 "이미 끝낸 목표"의 위치를 안내·경로 계산에서 뺍니다.
--   * 기준은 게임 UI의 진행 수량입니다. 가방 수량은 보지 않습니다.
--   * 읽지 못하면(오류·비밀값) 추정하지 않고 마지막으로 확인한 상태를 쓰며 "확인 필요"(unsure)로 표시합니다.
--     확인한 적이 없으면 끝나지 않은 것으로 봅니다(위치를 빼지 않음).
--   * 게임 목표와 맞추지 못한 자료 줄은 빼지 않습니다(끝났다고 증명할 수 없음).
--   * 특정 퀘스트 예외는 없습니다. 모든 퀘스트에 같은 규칙을 씁니다.
-- KQuestGuide.lua의 Compute가 시작할 때 KQG.ObjBegin()으로 한 번 계산 동안의 캐시를 새로 엽니다.

local K = KQG
if type(K) ~= "table" then return end

local O = {}
K.Obj = O
O.gen = 0          -- 계산 번호 (ObjBegin마다 1 증가)
O.state = {}       -- [퀘스트] = { list = { 목표 }, gen = 읽은 계산 번호, unsure = 읽기 실패 }
O.match = {}       -- [퀘스트] = { gen =, rows = 자료 표, map = { [줄 번호] = 목표 번호 } }

-- 게임 목표 종류 → 자료 종류 (Discover.lua와 같은 대응)
O.TYPE = { monster = "k", item = "i", object = "o", event = "e", log = "e" }

local function Secret(v)
  if type(issecretvalue) ~= "function" then return false end
  local ok, s = pcall(issecretvalue, v)
  return ok and s and true or false
end

-- 목표 글에서 수량·꾸밈말을 떼어 이름만 남김 ("거대한 가재 껍데기: 1/4" → "거대한 가재 껍데기")
local function CleanName(t)
  if type(t) ~= "string" then return "" end
  t = t:gsub("^%s*%d+%s*/%s*%d+%s*", ""):gsub("[:：]?%s*%d+%s*/%s*%d+%s*$", ""):gsub("%s*%(%d+/%d+%)%s*$", "")
  t = t:gsub("%s*%(완료%)", ""):gsub("%s+처치$", ""):gsub("%s+처치함$", "")
  return (t:gsub("^%s+", ""):gsub("%s+$", ""))
end
O.CleanName = CleanName

-- 목표 하나를 표로. 비밀값이 섞이면 nil (읽기 실패로 봄)
local function Entry(text, otype, finished, have, need)
  if Secret(text) or Secret(otype) or Secret(finished) or Secret(have) or Secret(need) then return nil end
  if type(have) ~= "number" or type(need) ~= "number" then
    local a, b = tostring(text or ""):match("(%d+)%s*/%s*(%d+)")
    have, need = tonumber(a), tonumber(b)
  end
  local done = (finished == true or finished == 1)
  if not done and type(have) == "number" and type(need) == "number" and need > 0 and have >= need then done = true end
  return {
    text = type(text) == "string" and text or "",
    name = CleanName(text),
    type = O.TYPE[otype] or "?",
    have = have, need = need,
    done = done,
  }
end

-- 게임에서 목표 목록을 읽음. 실패하면 nil
local function ReadGame(qid)
  if C_QuestLog and type(C_QuestLog.GetQuestObjectives) == "function" then
    local ok, objs = pcall(C_QuestLog.GetQuestObjectives, qid)
    if not ok or type(objs) ~= "table" then return nil end
    local list = {}
    for i, ob in ipairs(objs) do
      if type(ob) ~= "table" then return nil end
      local e = Entry(ob.text, ob.type, ob.finished, ob.numFulfilled, ob.numRequired)
      if not e then return nil end
      list[i] = e
    end
    return list
  end
  -- 예전 API (이 클라이언트에 새 API가 없을 때만)
  if type(GetNumQuestLeaderBoards) == "function" and type(GetQuestLogLeaderBoard) == "function" then
    local idx = K.LogIndex and K.LogIndex(qid)
    if not idx then return nil end
    local ok, n = pcall(GetNumQuestLeaderBoards, idx)
    if not ok or type(n) ~= "number" or Secret(n) then return nil end
    local list = {}
    for i = 1, n do
      local ok2, text, otype, finished = pcall(GetQuestLogLeaderBoard, i, idx)
      if not ok2 then return nil end
      local e = Entry(text, otype, finished)
      if not e then return nil end
      list[i] = e
    end
    return list
  end
  return nil
end

-- 새 계산 시작: 이번 계산 동안 퀘스트마다 한 번만 읽습니다
function K.ObjBegin()
  O.gen = O.gen + 1
end

-- 받은 퀘스트의 목표 상태 { list, unsure } (목록에 없으면 nil)
function K.ObjState(qid)
  if type(qid) ~= "number" then return nil end
  if K.InLog and not K.InLog(qid) then
    O.state[qid], O.match[qid] = nil, nil
    return nil
  end
  local s = O.state[qid]
  if s and s.gen == O.gen then return s end
  local list = ReadGame(qid)
  if list then
    -- 전에는 목표가 있었는데 갑자기 비어 오면(정보를 받는 중) 지난 상태를 그대로 씀
    if #list == 0 and s and s.list and #s.list > 0 then
      s.gen, s.unsure = O.gen, true
      return s
    end
    s = { list = list, gen = O.gen, unsure = false }
  elseif s then
    s.gen, s.unsure = O.gen, true      -- 읽기 실패: 마지막 확인 상태 유지, 확인 필요
  else
    s = { list = {}, gen = O.gen, unsure = true }
  end
  O.state[qid] = s
  return s
end

local function Has(a, b)
  return a ~= "" and b ~= "" and (string.find(a, b, 1, true) ~= nil or string.find(b, a, 1, true) ~= nil)
end

-- 자료 줄(rows) ↔ 게임 목표(list) 맞추기. 돌려줌: { [줄 번호] = 목표 번호 }
--   1) 이름이 서로 포함되면 그 목표 (같은 이름의 줄은 모두 같은 목표)
--   2) 남은 줄은 같은 종류 안에서 "서로 다른 이름의 순서"로, 남은 게임 목표 수와 같을 때만
function O.Match(rows, list)
  local map, used = {}, {}
  if type(rows) ~= "table" or type(list) ~= "table" or #list == 0 then return map end
  local byName = {}
  for i, o in ipairs(rows) do
    local nm = tostring(o[2] or "")
    if o[1] ~= "e" and nm ~= "" then
      if byName[nm] == nil then
        byName[nm] = false
        for j, ob in ipairs(list) do      -- 같은 이름 먼저
          if ob.name == nm then byName[nm] = j break end
        end
        if not byName[nm] then
          local hit, n = nil, 0
          for j, ob in ipairs(list) do
            if Has(ob.name, nm) then hit, n = j, n + 1 end
          end
          if n == 1 then byName[nm] = hit end   -- 포함 관계는 하나만 맞을 때만 (짧은 이름이 여럿에 걸리면 안 씀)
        end
      end
      if byName[nm] then
        map[i] = byName[nm]
        used[byName[nm]] = true
      end
    end
  end
  -- 2) 종류별 순서
  local kinds = {}
  for i, o in ipairs(rows) do
    if not map[i] then
      local t = o[1]
      kinds[t] = kinds[t] or { names = {}, idx = {}, rows = {} }
      local k = kinds[t]
      local nm = (t == "e") and ("#e" .. tostring(o[2])) or tostring(o[2])
      if not k.idx[nm] then
        k.names[#k.names + 1] = nm
        k.idx[nm] = #k.names
      end
      k.rows[i] = k.idx[nm]
    end
  end
  for t, k in pairs(kinds) do
    local free = {}
    for j, ob in ipairs(list) do
      if not used[j] and ob.type == t then free[#free + 1] = j end
    end
    if #free > 0 and #free == #k.names then
      for i, n in pairs(k.rows) do map[i] = free[n] end
    end
  end
  return map
end

-- 끝낸 자료 줄 표 { [줄 번호] = true }. 받지 않은 퀘스트·상태 모름이면 빈 표
function K.ObjDoneRows(qid, rows)
  local out = {}
  local s = K.ObjState(qid)
  if not s or #s.list == 0 or type(rows) ~= "table" then return out end
  local m = O.match[qid]
  if not (m and m.gen == s.gen and m.rows == rows) then
    m = { gen = s.gen, rows = rows, map = O.Match(rows, s.list) }
    O.match[qid] = m
  end
  for i, j in pairs(m.map) do
    local ob = s.list[j]
    if ob and ob.done then out[i] = true end
  end
  return out
end

-- 창 표시용 목표 줄: { { name, have, need, done, row = 맞춘 첫 자료 줄 } }, unsure
function K.ObjLines(qid)
  local s = K.ObjState(qid)
  if not s then return nil end
  local all = rawget(_G, "KQG_OBJ")
  local rows = type(all) == "table" and all[qid] or nil
  local rowOf = {}
  if rows then
    K.ObjDoneRows(qid, rows)
    local m = O.match[qid]
    for i, j in pairs(m and m.map or {}) do
      if not rowOf[j] or i < rowOf[j] then rowOf[j] = i end
    end
  end
  local out = {}
  for j, ob in ipairs(s.list) do
    out[#out + 1] = { name = (ob.name ~= "" and ob.name) or ob.text, have = ob.have, need = ob.need, done = ob.done, row = rowOf[j] }
  end
  return out, s.unsure
end

-- 목표 이벤트: 있으면 다시 계산하게 함 (없는 이벤트는 등록 오류를 무시)
if type(CreateFrame) == "function" then
  local ev = CreateFrame("Frame")
  for _, e in ipairs({ "UNIT_QUEST_LOG_CHANGED", "QUEST_WATCH_UPDATE" }) do
    pcall(ev.RegisterEvent, ev, e)
  end
  ev:SetScript("OnEvent", function(_, e, unit)
    if e == "UNIT_QUEST_LOG_CHANGED" and unit and unit ~= "player" then return end
    if K.MarkDirty then pcall(K.MarkDirty) end
  end)
end
