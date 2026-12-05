---------------------------------------------------------------------------
-- (0.59.0) 아제로스 비서 코어(AzerothCompanion)에 "연결"만 합니다.
--   · 코어가 없으면 아무것도 하지 않습니다. 길잡이는 지금처럼 혼자 동작합니다.
--   · 코어가 있으면: 모듈 "KQuestGuide"(주축, 끌 수 없음 toggle = false), /비서 상태 줄(지금 안내 단계),
--     읽기 전용 서비스 "Quest"(지금 단계·다음 단계 복사본, 퀘스트 이름)
--   · 안내 흐름(Compute·단계·화살표·SPF·자동 수락)은 바꾸지 않습니다. KQG.Steps()의 결과를 읽기만 합니다.
--   · 끄기는 아직 지원하지 않습니다(길잡이 전체를 쉬게 하는 일은 따로 단계로). 그래서 코어 설정 창에 [항상]으로 보입니다.
--   · 코어는 PLAYER_LOGIN 때 찾습니다. 코어가 OptionalDeps로 KQuestGuide를 두고 있어서 반대 방향 OptionalDeps는 넣지 않습니다.
--   · 새 전역·새 저장 칸은 만들지 않습니다. 모든 코어 호출은 pcall.
---------------------------------------------------------------------------
local K = KQG
if type(K) ~= "table" then return end

local MODULE_ID = "KQuestGuide"
local KIND_KO = { accept = "수락", turnin = "제출", doing = "수행", travel = "이동" }
local MAX_STEPS = 12

local function core()
  local ac = rawget(_G, "AzerothCompanion")
  if type(ac) ~= "table" or type(ac.version) ~= "number" or ac.version < 1 then return nil end
  if type(ac.RegisterModule) ~= "function" then return nil end
  return ac
end

local function plain(v)
  local f = rawget(_G, "issecretvalue")
  if type(f) == "function" then
    local ok, s = pcall(f, v)
    if not ok or s then return nil end
  end
  if type(v) ~= "string" then return nil end
  return v
end

-- 비밀값이 아닌 숫자만
local function num(v)
  local f = rawget(_G, "issecretvalue")
  if type(f) == "function" then
    local ok, s = pcall(f, v)
    if not ok or s then return nil end
  end
  return type(v) == "number" and v or nil
end

local function qname(id)
  if type(id) ~= "number" or not K.QName then return nil end
  local ok, n = pcall(K.QName, id)
  return ok and plain(n) or nil
end

-- 단계 하나를 바깥에 줄 복사본으로 (원본 표는 넘기지 않음)
local function copyStep(g)
  if type(g) ~= "table" then return nil end
  local o = { kind = plain(g.kind), map = num(g.map) }
  if type(g.quests) == "table" then
    o.quests = {}
    for i, id in ipairs(g.quests) do
      if num(id) then o.quests[#o.quests + 1] = id end
      if i >= 20 then break end
    end
    o.name = qname(o.quests[1])
  end
  if type(g.loc) == "table" then
    o.x, o.y = num(g.loc[4]), num(g.loc[5])
    o.npc = plain(g.loc[6])
  end
  if type(g.title) == "string" and not o.name then o.name = plain(g.title) end
  return o
end

local function rawSteps()
  if not K.Steps then return {} end
  local ok, s = pcall(K.Steps)
  return (ok and type(s) == "table") and s or {}
end

-- 읽기 전용 서비스 "Quest"
local Service = { version = 1 }
-- 바깥에서 부르는 함수라 오류가 밖으로 나가지 않게 감쌈
local function safeCopy(g)
  local ok, o = pcall(copyStep, g)
  return ok and o or nil
end

function Service.Current()
  return safeCopy(rawSteps()[1])
end
function Service.Steps(n)
  n = math.min(tonumber(n) or 3, MAX_STEPS)
  local out, s = {}, rawSteps()
  for i = 1, math.min(n, #s) do out[#out + 1] = safeCopy(s[i]) end
  return out
end
function Service.Name(id) return qname(id) end

-- /비서 상태 줄: "퀘스트 길잡이 0.59.0: 수락 · 이름 외 1개 (NPC, 지역)"
local function version()
  local f = (C_AddOns and C_AddOns.GetAddOnMetadata) or rawget(_G, "GetAddOnMetadata")
  local ok, v = pcall(f, "KQuestGuide", "Version")
  return (ok and plain(v)) or "?"
end

local function statusLines()
  local s = rawSteps()
  local head = "퀘스트 길잡이 " .. version()
  local g = copyStep(s[1])
  if not g then return { head .. ": 지금 안내할 단계가 없습니다" } end
  local what = KIND_KO[g.kind] or "이동"
  local name = g.name or ""
  if g.quests and #g.quests > 1 then name = name .. " 외 " .. (#g.quests - 1) .. "개" end
  local where = {}
  if g.npc and g.npc ~= "" then where[#where + 1] = g.npc end
  if g.map and K.MapName then
    local ok, m = pcall(K.MapName, g.map)
    if ok and plain(m) then where[#where + 1] = m end
  end
  local line = head .. ": " .. what .. (name ~= "" and (" · " .. name) or "")
  if #where > 0 then line = line .. " (" .. table.concat(where, ", ") .. ")" end
  return { line, "  남은 단계 " .. #s .. "개" }
end

local function connect()
  local ac = core()
  if not ac then return end
  pcall(ac.RegisterModule, MODULE_ID, {
    title = "퀘스트 길잡이",
    kind = "pillar",
    addon = "KQuestGuide",
    toggle = false, -- 끄기 미지원: 설정 창에 [항상] (코어 0.1.4. 그보다 옛 코어는 이 칸을 모르고 켬·끔을 보여 주지만 끔이 아무것도 안 함)
  })
  if type(ac.AddStatus) == "function" then pcall(ac.AddStatus, MODULE_ID, statusLines, 50) end
  if type(ac.Provide) == "function" then pcall(ac.Provide, "Quest", Service) end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(self)
  self:UnregisterEvent("PLAYER_LOGIN")
  local ok, err = pcall(connect)
  if not ok and K.Print then K.Print("비서 연결 중 오류: " .. tostring(err)) end
end)

-- 시험용
K.CompanionStatus = statusLines
K.CompanionService = Service
