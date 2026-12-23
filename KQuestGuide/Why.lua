-- (0.67.0) 안내 이유: 왜 이 단계를 안내하는지 이미 있는 자료만 읽어서 보여 줍니다.
--   · /kqg 왜 [n], /kqg 이유 [n]: 지금(또는 목록 n번째) 단계의 이유를 채팅에 보여 줍니다.
--     (영어 /kqg why는 예전부터 있던 진단 명령이라 그대로 둡니다.)
--   · 간단 보기 "다음" 목록 툴팁에 두 줄까지 붙입니다(Hud.lua).
--   · 안내 계산(Compute·단계·화살표·SPF)은 바꾸지 않습니다. 단계 표와 KQG 공개 함수를 읽기만 합니다.
--   · 자료에 없는 이유는 적지 않습니다(보상 평가가 아직 읽는 중이면 그 줄은 뺍니다).
local K = KQG
if type(K) ~= "table" then return end

local WY = {}
K.Why = WY

WY.REW_MAX = 4      -- 한 단계에서 평가해 볼 보상 아이템 수 한도

local STATE = {
  TRAVELING_TO_PREREQUISITE_REGION = "다른 지역의 선행 퀘스트를 하러 가는 단계입니다",
  COMPLETING_PREREQUISITE_QUEST = "이 지역 퀘스트를 열기 위한 선행 퀘스트입니다",
  RETURNING_TO_TARGET_REGION = "선행 퀘스트를 마쳐서 원래 지역으로 돌아가는 단계입니다",
  GRINDING_NEARBY = "다음 레벨이 조금 남아 근처에서 사냥하는 단계입니다 (레벨링 자동)",   -- (0.99.0)
}
local ACTIVE = { plan = "경로 계획이 고름", pick = "직접 고름", escort = "호위 시작" }

local function QN(id) return (K.QName and K.QName(id)) or ("#" .. tostring(id)) end
local function MN(m) return (K.MapName and m and K.MapName(m)) or "다른 지역" end
local function Has(list, q)
  if type(list) ~= "table" or not q then return false end
  for _, v in ipairs(list) do if v == q then return true end end
  return false
end

local function ItemName(id)
  local fn = (C_Item and C_Item.GetItemNameByID) or rawget(_G, "GetItemInfo")
  if not fn then return "아이템 #" .. id end
  local ok, n = pcall(fn, id)
  if ok and type(n) == "string" and n ~= "" then return n end
  return "아이템 #" .. id
end

-- 보상 중 지금 장비보다 좋은 것(Gear.lua 판정의 good) 가운데 점수 차가 가장 큰 것
local function BestReward(quests)
  local rew = rawget(_G, "KQG_REW")
  if type(rew) ~= "table" or not K.GearJudge then return nil end
  local best, bestQ, n = nil, nil, 0
  for _, q in ipairs(quests) do
    local rows = rew[q]
    for _, row in ipairs(type(rows) == "table" and rows or {}) do
      if n >= WY.REW_MAX then break end
      n = n + 1
      local ok, e = pcall(K.GearJudge, type(row) == "table" and row[1] or nil)
      if ok and type(e) == "table" and e.good and (not best or (e.diff or 0) > (best.diff or 0)) then
        best, bestQ = e, q
      end
    end
  end
  return best, bestQ
end

-- 단계 g의 이유 줄(최대 max줄, 없으면 빈 목록)
function WY.Lines(g, max)
  local out = {}
  max = max or 6
  local function add(s) if s and s ~= "" and #out < max then out[#out + 1] = s end end
  if type(g) ~= "table" then return out end
  local qs = type(g.quests) == "table" and g.quests or {}
  local q1 = qs[1]
  local d = K.DB and K.DB()

  -- 직접 고른 안내(직업 퀘스트·던전 입구 등)
  local forced = K.GetForced and K.GetForced()
  if forced and forced == g then add("직접 고른 안내입니다" .. (type(g.label) == "string" and (": " .. g.label) or "")) end

  -- 진행 고정
  local aq = K.ActiveGet and K.ActiveGet()
  if aq and Has(qs, aq) then
    local a = d and d.active
    local why = type(a) == "table" and a.why
    add("진행 고정 퀘스트입니다(" .. (ACTIVE[why] or "저장됨") .. "). 끝내거나 포기할 때까지 먼저 안내합니다")
  end

  -- 파티
  local PM = K.PartyPM
  local nq = PM and PM.NextQ and PM.NextQ()
  if nq and Has(qs, nq) then add("파티장이 다음 퀘스트로 지정했습니다") end
  if type(g.need) == "string" and g.need ~= "" then add("이 단계가 필요한 파티원: " .. g.need) end

  -- 연계·미리 받기 (안내 창의 설명과 같은 글)
  if K.ChainBadge then
    local ok, s = pcall(K.ChainBadge, g)
    if ok and type(s) == "string" then add(s) end
  end

  -- 단계 종류
  if STATE[g.state] then
    add(STATE[g.state])
  elseif g.kind == "travel" then
    add(MN(g.map) .. "(으)로 옮겨 가는 단계입니다" .. (q1 and (" (「" .. QN(q1) .. "」)") or ""))
  elseif g.kind == "accept" then
    add("이 NPC에게 받을 퀘스트가 " .. #qs .. "개 있습니다")
  elseif g.kind == "turnin" then
    add("목표를 마친 퀘스트를 제출하는 단계입니다")
  elseif g.kind == "doing" then
    add("받아 둔 퀘스트의 목표를 하는 단계입니다")
  end

  -- 레벨
  local Q, F = K.Q, K.F
  local r = q1 and Q and Q[q1]
  local ql = r and F and r[F.LVL]
  local lv = UnitLevel and UnitLevel("player")
  if type(ql) == "number" and type(lv) == "number" and g.kind ~= "travel" then
    add("퀘스트 레벨 " .. ql .. " (내 레벨 " .. lv .. ")" .. (g.hardOnly and ", 레벨이 높아 뒤로 미룬 퀘스트입니다" or ""))
  end

  -- 보상
  if g.kind ~= "travel" then
    local okR, e, bq = pcall(BestReward, qs)
    if okR and e then
      add("보상 " .. ItemName(e.id) .. ": " .. tostring(e.slot or "?") .. " "
        .. string.format("%+.1f", e.diff or 0) .. "점" .. (bq ~= q1 and (" (「" .. QN(bq) .. "」)") or ""))
    end
  end

  -- 거리
  if type(g.dist) == "number" then add(string.format("지금 위치에서 약 %d야드", math.floor(g.dist))) end
  return out
end

-- 지금 안내 목록 n번째 단계
local function StepAt(n)
  local s = K.Steps and K.Steps()
  if type(s) ~= "table" then return nil end
  return s[n or 1]
end

function WY.Command(msg)
  if type(msg) ~= "string" then return false end
  local sub = (msg == "왜" or msg == "이유") and "" or msg:match("^왜%s+(.*)$") or msg:match("^이유%s+(.*)$")
  if not sub then return false end
  local n = tonumber(sub) or 1
  local P = K.Print or print
  local g = StepAt(n)
  if not g then
    P("안내 목록 " .. n .. "번째 단계가 없습니다.")
    return true
  end
  local ok, lines = pcall(WY.Lines, g, 8)
  if not ok or #lines == 0 then
    P(n .. "번째 단계: 보여 줄 이유 자료가 없습니다.")
    return true
  end
  P(n .. "번째 단계를 안내하는 이유:")
  for _, s in ipairs(lines) do P("  · " .. s) end
  return true
end

K.WhyLines = WY.Lines
K.WhyCommand = WY.Command
