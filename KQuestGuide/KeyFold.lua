-- (0.66.5) 캐릭터 키 정리: 2026-11-19 패치부터 포에버의 GetRealmName()이 빈 글을 돌려줍니다.
-- 그래서 캐릭터별 기록 키가 "이름-서버"에서 "이름-"으로 바뀌었고, 그 전 기록이 예전 키에 남아 보이지 않았습니다.
-- 접속할 때 한 번, 예전 키("이름-<서버>")가 딱 하나 있으면 그 내용을 새 키의 빈 칸에만 채웁니다.
--   * 새 키에 이미 있는 값은 그대로 둡니다. 예전 키는 지우지 않습니다.
--   * 표마다 한 번만 합칩니다(KQGDB.keyFold[표][새 키] = 예전 키). 사용자가 지운 항목이 되살아나지 않게 합니다.
--   * 예전 키가 둘 이상이면(이름이 같은 다른 서버 캐릭터) 합치지 않습니다.
--   * 서버 이름이 빈 글이 아니면 아무것도 하지 않습니다(예전 키와 새 키가 같음).
-- 채팅 출력은 없습니다. 합친 결과는 KQGDB.keyFold에 남습니다.
local KQG = KQG
if not KQG then return end

local KF = {}
KQG.KeyFold = KF

local function Secret(v)
  if type(issecretvalue) ~= "function" then return false end
  local ok, s = pcall(issecretvalue, v)
  return ok and s and true or false
end

local function Str(v)
  if type(v) ~= "string" or Secret(v) then return nil end
  return v
end

local function Copy(v, depth)
  if type(v) ~= "table" then return v end
  if depth > 12 then return nil end
  local out = {}
  for k, x in pairs(v) do out[k] = Copy(x, depth + 1) end
  return out
end

-- 예전 값을 새 값의 빈 칸에만 채움 (같은 표 객체를 고쳐서, 이미 그 표를 쥔 파일도 바로 봄)
local function Fill(dst, src, depth)
  for k, v in pairs(src) do
    local cur = dst[k]
    if cur == nil then
      dst[k] = Copy(v, depth + 1)
    elseif type(cur) == "table" and type(v) == "table" and depth < 12 then
      Fill(cur, v, depth + 1)
    end
  end
end
KF.Fill = Fill

-- root[이름-] 에 root[이름-<서버>]를 합침. 돌려주는 값: 합친 예전 키, "many"(둘 이상), nil(할 일 없음)
function KF.Fold(root, label, name, mark)
  if type(root) ~= "table" or type(mark) ~= "table" or not name or name == "" then return nil end
  local prefix = name .. "-"
  local done = mark[label]
  if type(done) == "table" and done[prefix] then return nil end
  local found
  for k, v in pairs(root) do
    if type(k) == "string" and #k > #prefix and k:sub(1, #prefix) == prefix and type(v) == "table" then
      if found then return "many" end
      found = k
    end
  end
  if not found then return nil end
  if type(root[prefix]) ~= "table" then root[prefix] = {} end
  Fill(root[prefix], root[found], 0)
  if type(done) ~= "table" then done = {}; mark[label] = done end
  done[prefix] = found
  return found
end

-- 캐릭터 키를 쓰는 KQGDB 표들 (이름-서버 꼴만. Active·Flow는 값 비교만 해서 뺌)
local function Targets(d)
  return {
    { "journal", d.journal },
    { "dungeonTold", d.dungeonTold },
    { "classQ", d.classQ },
    { "notOffered", d.notOffered },
    { "book.chars", type(d.book) == "table" and d.book.chars or nil },
    { "trace.chars", type(d.trace) == "table" and d.trace.chars or nil },
  }
end

function KF.Run()
  local d = KQG.DB and KQG.DB()
  if type(d) ~= "table" then return nil end
  local okr, realm = pcall(function() return GetRealmName and GetRealmName() end)
  realm = okr and Str(realm)
  if realm == nil or realm ~= "" then return nil end   -- 서버 이름이 있으면(예전 방식) 할 일 없음
  local okn, name = pcall(UnitName, "player")
  name = okn and Str(name)
  if not name or name == "" or name == UNKNOWNOBJECT then return nil end
  local res = {}
  for _, t in ipairs(Targets(d)) do
    if type(t[2]) == "table" then
      local mark = d.keyFold
      if type(mark) ~= "table" then mark = {}; d.keyFold = mark end
      local r = KF.Fold(t[2], t[1], name, mark)
      if r then res[t[1]] = r end
    end
  end
  return res
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(self)
  self:UnregisterAllEvents()
  local ok = pcall(KF.Run)
  if ok and not (KQG.DB and KQG.DB()) and C_Timer and C_Timer.After then
    -- 저장 자료가 아직 준비 전이면(이벤트 순서) 조금 뒤 한 번 더
    C_Timer.After(1, function() pcall(KF.Run) end)
  end
end)
