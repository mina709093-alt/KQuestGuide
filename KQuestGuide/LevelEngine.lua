---------------------------------------------------------------------------
-- (0.97.0) 레벨링 엔진 KQG.Level: "지금 지역에 머물지, 어느 지역으로 갈지"를 지역 단위로 판단합니다.
--   연구·설계: research/leveling_route/ (09 엔진 설계, 10 통합 설계, 11 시험). 사용자 승인 L-1 = L0~L2, 모드 "추천만".
--
--   하는 일 (L1, 추천만 모드)
--     * 지역마다 "앞으로 60분 동안 얻을 경험치"(이동 시간을 빼고, 퀘스트가 모자라면 사냥으로 채움)를 계산해
--       지금 기준 지역과 비교합니다. 퀘스트 경험치는 LevelData.lua(포에버 실측 우선), 받을 수 있는지는
--       기존 KQG.Avail(받음·끝냄·같은 계열·선행·레벨·진영)을 그대로 씁니다. 상태를 따로 만들지 않습니다.
--     * 이동은 이유가 분명할 때만 권합니다: 25% 넘게 낫고, 90초 간격으로 두 번 연속 그렇고, 기준 지역에
--       10분 넘게 있었고, 진행 중인 퀘스트가 없을 때(있으면 "끝나고 이동"). 다 했으면(EMPTY) 바로 권합니다.
--     * 레벨이 높거나 정예라 지금 하기 어려운 퀘스트는 "보류"로 따로 셉니다. 영구 제외가 아니고 다시 추천할
--       레벨을 함께 기억합니다. 다음 레벨이 조금 남았고 여기서 퀘스트가 열리면 "근처 사냥"을 권합니다.
--   하지 않는 일
--     * 안내 순서·화살표·SPF·Planner·Active·Commit은 바꾸지 않습니다("추천만"). 자동 모드는 L4에서 따로 승인.
--     * 도시·대륙 지도·비행 중에는 새 판단을 하지 않습니다(연구 11 §3-1 F7).
--   화면: Hud.lua 지역 카드 두 줄(K.LevelNote) + [여기 머물기](K.LevelStay). 명령: /kqg 레벨링 [진단|끔|켬|머물기|위험 …]
--   진행 기록: z 지역 판단이 바뀜(act·why·from·to·cv·bv·lv), u 보류 목록이 바뀜(n·q)
--   저장: KQGDB.levelEngine = { mode = "advise"|"off", risk = "safe"|"normal"|"bold",
--         byChar[이름-서버] = { stay = { [uiMap] = 레벨 }, move, pend, anchor, anchorAt, lastAct } }
--   시간·직업 계수는 [추정]입니다. 화면에는 "약 n분(추정)"으로만 씁니다.
---------------------------------------------------------------------------
local K = KQG
if type(K) ~= "table" then return end
local LV = K.LV
if type(LV) ~= "table" or type(LV.Q) ~= "table" then return end

local LE = {}
K.Level = LE

LE.C = {
  GAIN = 1.25,          -- 이동 이득 문턱 (이동 시간 포함 25% 이상)
  CONFIRM = 2,          -- 같은 이동 결론 연속 횟수
  CONFIRM_GAP = 90,     -- 연속 확인 간격(초)
  DWELL = 600,          -- 기준 지역을 정한 뒤 최소 머묾(초)
  BUNDLE_T = 5400,      -- 묶음 최대 시간(초)
  POOR = 0.3,           -- 레벨대 기준선 대비 이 비율 미만이면 "소진" (DWELL 예외)
  GRIND_GAP = 0.6,      -- 다음 레벨까지 이 이하로 남고 여기서 퀘스트가 열리면 사냥 보충
  KILL_SHARE = 0.85,    -- 포에버 처치 경험치 보정 [추정]
  MOVE_TTL = 1800,      -- 이동 권고 유지 시간(초)
  HOLD_LV_RED = 5,      -- 퀘스트가 이만큼 높으면 보류
  TIE = 0.10,           -- 이 비율 안이면 동점
  MOVE_MIN = 4.0,       -- 옮겨 갈 묶음은 이동 시간의 이 배수 이상
  MOVE_MIN_T = 1200,    -- 옮겨 갈 묶음은 최소 20분 분량
  HORIZON = 3600,       -- 비교 기준 60분
  FILL = 0.6,           -- 퀘스트가 떨어진 뒤 채우는 사냥 효율 비율 [추정]
  REEVAL = 300,         -- 아무 일이 없어도 이 간격(초)마다 다시 계산
  TRAVEL_TTL = 600,     -- 이동 시간 캐시(초)
  DEATH_WIN = 600,      -- 이 시간 안 사망 2번이면 어려운 퀘스트 보류
}

-- 직업 계수 (연구 07 E-3, [추정])
LE.CLS = {
  HUNTER  = { speed = 1.08, down = 0.15, elite = 0, mob = 3 },
  WARLOCK = { speed = 1.05, down = 0.15, elite = 1, mob = 2 },
  MAGE    = { speed = 1.05, down = 0.40, elite = 3, mob = 1 },
  PALADIN = { speed = 1.00, down = 0.20, elite = 2, mob = 2 },
  SHAMAN  = { speed = 1.00, down = 0.25, elite = 2, mob = 2 },
  DRUID   = { speed = 0.98, down = 0.25, elite = 2, mob = 2 },
  PRIEST  = { speed = 0.97, down = 0.30, elite = 3, mob = 1 },
  ROGUE   = { speed = 0.97, down = 0.40, elite = 3, mob = 1 },
  WARRIOR = { speed = 0.88, down = 0.50, elite = 4, mob = 1 },
}
local DEFAULT_CLS = { speed = 1, down = 0.3, elite = 3, mob = 1 }

LE.WHY = {
  BETTER = "다른 지역 경험치가 더 많습니다",
  EMPTY = "이 지역에서 지금 할 퀘스트를 다 했습니다",
  TOOHARD = "남은 퀘스트가 레벨이 높거나 정예입니다",
  GRAYOUT = "남은 퀘스트 경험치가 너무 적습니다",
  LEVELUP = "다음 레벨에 이 지역 퀘스트가 열립니다",
}
LE.HOLD = { RED = "레벨 높음", ELITE = "정예", DEATH = "연속 사망", }

local function Secret(v)
  return type(issecretvalue) == "function" and issecretvalue(v) or false
end
local function Num(v) return type(v) == "number" and not Secret(v) and v or nil end
local function Call(f, ...)
  if type(f) ~= "function" then return nil end
  local ok, a, b, c = pcall(f, ...)
  if ok then return a, b, c end
  return nil
end
local function Clock() return Num(Call(time)) or 0 end
local function clamp(v, a, b) if v < a then return a elseif v > b then return b end return v end

---------------------------------------------------------------------------
-- 저장 (KQGDB.levelEngine)
---------------------------------------------------------------------------
function LE.Cfg()
  local db = K.DB and K.DB()
  if type(db) ~= "table" then return { mode = "advise", risk = "normal", byChar = {} } end
  local c = db.levelEngine
  if type(c) ~= "table" then c = {} db.levelEngine = c end
  if c.mode ~= "off" and c.mode ~= "advise" then c.mode = "advise" end
  if c.risk ~= "safe" and c.risk ~= "bold" then c.risk = "normal" end
  if type(c.byChar) ~= "table" then c.byChar = {} end
  return c
end

local function Me()
  local n = Call(UnitName, "player")
  if type(n) ~= "string" or Secret(n) then return "?" end
  local realm = Call(GetRealmName)
  if type(realm) ~= "string" or Secret(realm) then realm = "" end
  return n .. "-" .. realm
end

function LE.State()
  local c = LE.Cfg()
  local me = Me()
  local s = c.byChar[me]
  if type(s) ~= "table" then s = {} c.byChar[me] = s end
  if type(s.stay) ~= "table" then s.stay = {} end
  return s
end

---------------------------------------------------------------------------
-- 계산 (연구 시제품 LevelEngineCore와 같은 식. 게임 값은 env 표로 받음)
---------------------------------------------------------------------------
-- 퀘스트 경험치 감소 (연구 05 A-1): 퀘스트 레벨 Q, 내 레벨 P
function LE.Reduce(Q, P)
  return clamp(2 * (Q - P) + 20, 1, 10) / 10
end

-- 같은 레벨 몹 경험치 (연구 06 B-1)
function LE.MobXP(P) return 45 + 5 * P end

-- 레벨대 기준선(분당 경험치): 포에버 레벨링 시간 통계 중앙값에서 계산 (연구 05/06 C-1)
local BASE = { { 19, 9835 }, { 29, 13272 }, { 39, 17700 }, { 49, 25600 }, { 60, 33600 } }
function LE.Baseline(P)
  for _, b in ipairs(BASE) do if P <= b[1] then return b[2] / 60 end end
  return BASE[#BASE][2] / 60
end

-- 퀘스트 상태: "go" 진행 / "hold" 보류(이유, 다시 볼 레벨) / "skip" 생략 후보
function LE.QuestState(id, P, env)
  local q = env.quest(id)
  if not q then return "skip", "NODATA" end
  local c = LE.CLS[env.class] or DEFAULT_CLS
  local risk = env.risk or "normal"
  local adj = (risk == "safe" and 1) or (risk == "bold" and -1) or 0
  local d = q.ql - P
  if d >= LE.C.HOLD_LV_RED + (risk == "bold" and 1 or 0) then
    return "hold", "RED", q.ql - LE.C.HOLD_LV_RED + 1
  end
  if q.el and q.el > 0 and not env.party then
    local need = q.ql + c.elite + adj
    if P < need then return "hold", "ELITE", need end
  end
  if (env.deaths or 0) >= 2 and (d >= 3 or (q.el or 0) > 0) then
    return "hold", "DEATH", P + 1
  end
  if P - q.ql >= 8 then return "skip", "GRAY" end
  return "go"
end

-- 퀘스트 1개 예상 시간(초) [추정]
function LE.QuestTime(id, env)
  local q = env.quest(id)
  local c = LE.CLS[env.class] or DEFAULT_CLS
  local t = ((q and q.te) or 300) * (env.pace or 1) / c.speed
  if q and q.el and q.el > 0 then t = t * 1.5 end
  return math.max(60, t)
end

-- 지역 묶음: 지역 m에서 레벨 P일 때 할 퀘스트(점수순)와 합계. 이미 받은 퀘스트 중 여기서 내는 것도 넣음
function LE.Bundle(m, P, env, needXP)
  local list, held, holds = {}, 0, nil
  local kill1 = LE.MobXP(P) * LE.C.KILL_SHARE
  for _, id in ipairs(env.byMap(m) or {}) do
    if env.avail(id, P) then
      local st, why, re = LE.QuestState(id, P, env)
      if st == "hold" then
        held = held + 1
        if env.wantHolds then
          holds = holds or {}
          holds[#holds + 1] = { id = id, why = why, re = re }
        end
      elseif st == "go" then
        local q = env.quest(id)
        local xp = (q.xp or 0) * LE.Reduce(q.ql, P)
        local t = LE.QuestTime(id, env)
        local kill = t * 0.25 / 30 * kill1   -- 동선 위 처치 [추정]
        if xp > 0 then list[#list + 1] = { id = id, xp = xp, t = t, kill = kill, s = (xp + kill) / t } end
      end
    end
  end
  for _, id in ipairs(env.logEnd and env.logEnd(m) or {}) do
    local q = env.quest(id)
    if q and (q.xp or 0) > 0 then
      local xp = q.xp * LE.Reduce(q.ql, P)
      local t = env.logDone and env.logDone(id) and 60 or math.max(60, LE.QuestTime(id, env) * 0.6)
      list[#list + 1] = { id = id, xp = xp, t = t, kill = 0, s = xp / t, log = true }
    end
  end
  table.sort(list, function(a, b) if a.s ~= b.s then return a.s > b.s end return a.id < b.id end)
  local want = needXP or 0
  local b = { m = m, xp = 0, t = 0, n = 0, ids = {}, list = list, kill = 0, held = held, holds = holds }
  for _, e in ipairs(list) do
    if b.t >= LE.C.BUNDLE_T then break end
    if want > 0 and b.xp >= want then break end
    b.xp, b.t, b.n, b.kill = b.xp + e.xp, b.t + e.t, b.n + 1, b.kill + e.kill
    b.ids[#b.ids + 1] = e.id
  end
  b.rate = b.t > 0 and (b.xp + b.kill) / (b.t / 60) or 0
  return b
end

-- 사냥 분당 경험치 (같은 레벨 몹, 찾는 시간 10초) [추정]
function LE.GrindRate(env, P)
  local c = LE.CLS[env.class] or DEFAULT_CLS
  return LE.MobXP(P) * LE.C.KILL_SHARE / ((15 * (1 + c.down) + 10) / 60)
end

-- 지역 가치: 앞으로 horizon초 동안 얻을 분당 경험치 (먼저 travel초 이동, 퀘스트 점수순, 남는 시간은 사냥)
function LE.Value(b, env, P, travel, horizon)
  horizon = horizon or LE.C.HORIZON
  local left = horizon - (travel or 0)
  local xp, used = 0, 0
  if left <= 0 then return 0, 0 end
  for _, e in ipairs(b.list or {}) do
    if used >= left then break end
    local take = math.min(1, (left - used) / e.t)
    xp = xp + (e.xp + e.kill) * take
    used = used + e.t * take
  end
  if used < left then xp = xp + (left - used) / 60 * LE.GrindRate(env, P) * LE.C.FILL end
  return xp / (horizon / 60), used
end

local function NeedAhead(env, P)
  local need = (env.need(P) or 0) * (1 - (env.frac or 0))
  return need + (env.need(P + 1) or 0)
end

-- 지금 기준 지역과 후보 지역들
function LE.Rank(env)
  local P = env.level
  local want = NeedAhead(env, P)
  env.wantHolds = true
  local cur = LE.Bundle(env.map, P, env, want)
  env.wantHolds = nil
  cur.travel = 0
  cur.v = LE.Value(cur, env, P, 0)
  local rows = {}
  for _, m in ipairs(env.maps()) do
    if m ~= env.map then
      local b = LE.Bundle(m, P, env, want)
      if b.n >= 3 then
        local tr = env.travel(m) or 600
        b.travel = tr
        b.v = LE.Value(b, env, P, tr)
        if cur.n > 0 and cur.t < LE.C.HORIZON then
          local xpHere = cur.xp + cur.kill
          local vAfter = LE.Value(b, env, P, tr + cur.t, LE.C.HORIZON + cur.t)
          b.vAfter = (xpHere + vAfter * (LE.C.HORIZON + cur.t) / 60) / ((LE.C.HORIZON + cur.t) / 60)
        end
        if b.t >= math.max(LE.C.MOVE_MIN * tr, LE.C.MOVE_MIN_T) or b.n >= 8 then rows[#rows + 1] = b end
      end
    end
  end
  table.sort(rows, function(a, b)
    if math.abs(a.v - b.v) > LE.C.TIE * math.max(a.v, b.v) then return a.v > b.v end
    local sa, sb = env.skeleton(a.m, P), env.skeleton(b.m, P)
    if sa ~= sb then return sa > sb end
    if a.travel ~= b.travel then return a.travel < b.travel end
    return a.m < b.m
  end)
  return cur, rows
end

-- 사냥 보충 (연구 규칙 E4): 다음 레벨까지 조금 남았고 다음 레벨에 이 지역 퀘스트가 열리면
function LE.Grind(env, best)
  local P = env.level
  if P >= 60 then return nil end
  local gap = 1 - (env.frac or 0)
  if gap > LE.C.GRIND_GAP then return nil end
  local nb = LE.Bundle(env.map, P + 1, env, 0)
  if nb.n < 5 then return nil end
  local vNext = LE.Value(nb, env, P + 1, 0)
  if vNext < LE.C.GAIN * ((best and best.v) or 0) then return nil end
  local need = gap * (env.need(P) or 0)
  local c = LE.CLS[env.class] or DEFAULT_CLS
  local perKill = LE.MobXP(P) * LE.C.KILL_SHARE * (env.rested and 2 or 1)
  local kills = math.max(1, math.ceil(need / perKill))
  return { xp = need, kills = kills, minutes = kills * (15 * (1 + c.down) + 10) / 60,
    mob = { P - 2, P + c.mob }, opens = nb.n }
end

-- 판단 (히스테리시스 포함). st = 캐릭터별 저장 상태, now = 초
function LE.Decide(env, st, now)
  local cur, rows = LE.Rank(env)
  local best = rows[1]
  local base = LE.Baseline(env.level)
  local adv = { cur = cur, best = best, alt = { rows[2], rows[3] }, base = base, action = "stay", why = "STAY" }
  if env.party or env.forced then adv.why = env.party and "PARTY" or "FORCED"; st.pend = nil; return adv end
  -- 이동 권고 유지 (같은 레벨대, 30분 안)
  if st.move and now - (st.move.at or 0) < LE.C.MOVE_TTL and math.abs((st.move.lv or env.level) - env.level) < 2 then
    if env.map == st.move.to then st.move = nil
    elseif st.stay[st.move.to] == env.level then st.move = nil
    else
      adv.action, adv.why, adv.to, adv.first = "move", "KEEP", st.move.to, st.move.why
      for _, r in ipairs(rows) do if r.m == st.move.to then adv.best = r break end end
      return adv
    end
  end
  local poor = cur.n == 0 or cur.v < LE.C.POOR * base
  local g = poor and LE.Grind(env, best) or nil
  if g then adv.action, adv.why, adv.grind = "grind", "LEVELUP", g; st.pend = nil; return adv end
  if not best then return adv end
  local wants = best.v >= LE.C.GAIN * cur.v or cur.n == 0
  if st.stay[best.m] == env.level then wants = false; adv.why = "STAY_USER" end
  if not wants then st.pend = nil; return adv end
  if not poor and (now - (st.anchorAt or 0)) < LE.C.DWELL then adv.why = "DWELL"; return adv end
  if st.pend and st.pend.to == best.m and now - st.pend.at >= LE.C.CONFIRM_GAP then
    st.pend.n = st.pend.n + 1; st.pend.at = now
  elseif not (st.pend and st.pend.to == best.m) then
    st.pend = { to = best.m, n = 1, at = now }
  end
  if st.pend.n < LE.C.CONFIRM and not poor then adv.why = "CONFIRM"; return adv end
  if env.progressHere or (best.vAfter and best.vAfter >= best.v and cur.n > 0) then
    adv.action, adv.why, adv.to = "after", "AFTER", best.m
    adv.first = (cur.n == 0 and (cur.held > 0 and "TOOHARD" or "EMPTY")) or (poor and "GRAYOUT") or "BETTER"
    return adv
  end
  adv.action, adv.to = "move", best.m
  adv.why = (cur.n == 0 and (cur.held > 0 and "TOOHARD" or "EMPTY")) or (poor and "GRAYOUT") or "BETTER"
  adv.first = adv.why
  st.move = { to = best.m, at = now, why = adv.why, lv = env.level }
  st.pend = nil
  return adv
end

---------------------------------------------------------------------------
-- 게임 값으로 env 만들기
---------------------------------------------------------------------------
local qCache = {}
function LE.Quest(id)
  local v = qCache[id]
  if v ~= nil then return v or nil end
  local r = K.Q and K.Q[id]
  local d = LV.Q[id]
  local F = K.F
  if not (r and d and F) then qCache[id] = false return nil end
  v = { ql = r[F.LVL] or 0, rl = r[F.MIN] or 1, xp = d[1], te = d[2], el = d[3], src = d[4] }
  if v.ql <= 0 then qCache[id] = false return nil end
  qCache[id] = v
  return v
end

-- 이 지역에서 내는(제출 NPC가 이 지역인) 받은 퀘스트 목록. 계산 한 번마다 새로 만듦
local function LogEnds()
  local out = {}
  local F, Q = K.F, K.Q
  local set = K.LogSet and K.LogSet() or {}
  for id in pairs(set) do
    local r = Q and Q[id]
    local e = r and r[F.END]
    local em = e and e[3] and K.UiMapOf and K.UiMapOf(e[3])
    if em then
      out[em] = out[em] or {}
      table.insert(out[em], id)
    end
  end
  for _, t in pairs(out) do table.sort(t) end
  return out
end

-- 이 지역에 목표가 있는, 아직 못 끝낸 받은 퀘스트가 있는지 (진행 보호)
local function ProgressIn(m)
  local OBJ = rawget(_G, "KQG_OBJ")
  local set = K.LogSet and K.LogSet() or {}
  for id in pairs(set) do
    if not (K.LogComplete and K.LogComplete(id)) then
      local objs = type(OBJ) == "table" and OBJ[id]
      if type(objs) == "table" then
        for _, o in ipairs(objs) do
          if o[3] and K.UiMapOf and K.UiMapOf(o[3]) == m then return true end
        end
      end
    end
  end
  return false
end

local candCache = nil
function LE.Maps()
  if candCache then return candCache end
  local out = {}
  for m, z in pairs(LV.Z) do
    if z[2] == 1 and K.ByMap and #(K.ByMap(m) or {}) > 0 then out[#out + 1] = m end
  end
  table.sort(out)
  candCache = out
  return out
end

function LE.Faction()
  return (K.Faction and K.Faction() == "H") and "H" or "A"
end

function LE.Skeleton(m, P)
  local list = LV.SK and LV.SK[LE.Faction()]
  if type(list) ~= "table" then return 0 end
  for _, r in ipairs(list) do
    if r[1] == m and P >= r[2] and P <= r[3] then return r[4] end
  end
  return 0
end

-- 이동 시간(초): SPF가 있으면 지금 위치에서 그 지역 허브까지 예상 시간, 없으면 같은 대륙 5분·다른 대륙 10분 [추정]
LE.tcache = {}
function LE.PlayerPos()
  if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
  local m = Num(Call(C_Map.GetBestMapForUnit, "player"))
  if not m then return nil end
  local pos = Call(C_Map.GetPlayerMapPosition, m, "player")
  local x, y
  if pos then
    local ok, a, b = pcall(pos.GetXY, pos)
    if ok then x, y = Num(a), Num(b) end
  end
  return m, x, y
end
function LE.Travel(from, to)
  local now = Clock()
  local key = tostring(from) .. ">" .. tostring(to)
  local c = LE.tcache[key]
  if c and now - c.at < LE.C.TRAVEL_TTL then return c.sec end
  local z = LV.Z[to]
  local sec
  local sp = rawget(_G, "ShortestPathForever")
  local api = type(sp) == "table" and sp.API or nil
  if z and api and api.Estimate then
    local m, x, y = LE.PlayerPos()
    if m and x and y then
      local h = LE.Faction() == "H"
      local hx, hy = h and z[7] or z[5], h and z[8] or z[6]
      local okE, v = pcall(api.Estimate, m, x, y, to, (hx or 50) / 100, (hy or 50) / 100)
      if okE then sec = Num(v) end
    end
  end
  if not sec or sec <= 0 then
    local zf = LV.Z[from]
    sec = (zf and z and zf[1] == z[1] and zf[1] ~= 0) and 300 or 600
  end
  sec = clamp(sec, 60, 2400)
  LE.tcache[key] = { sec = sec, at = now }
  return sec
end

LE.deaths = {}
local function RecentDeaths(now)
  local n, keep = 0, {}
  for _, t in ipairs(LE.deaths) do
    if now - t < LE.C.DEATH_WIN then n = n + 1 keep[#keep + 1] = t end
  end
  LE.deaths = keep
  return n
end

function LE.Env(anchor, level)
  local cfg = LE.Cfg()
  local xp, mx = Num(Call(UnitXP, "player")), Num(Call(UnitXPMax, "player"))
  local rest = Num(Call(GetXPExhaustion))
  local _, cls = Call(UnitClass, "player")
  local ends = LogEnds()
  local now = Clock()
  local env = {
    level = level, map = anchor,
    frac = (xp and mx and mx > 0) and clamp(xp / mx, 0, 0.999) or 0,
    class = (type(cls) == "string" and not Secret(cls)) and cls or "WARRIOR",
    rested = rest and rest > 0 or false,
    party = (K.PartyActive and K.PartyActive()) and true or false,
    forced = (K.GetForced and K.GetForced() ~= nil) and true or false,
    risk = cfg.risk, deaths = RecentDeaths(now),
  }
  env.quest = LE.Quest
  env.byMap = function(m) return K.ByMap and K.ByMap(m) or {} end
  env.avail = function(id, P) return K.Avail and K.Avail(id, P) or false end
  env.logEnd = function(m) return ends[m] or {} end
  env.logDone = function(id) return K.LogComplete and K.LogComplete(id) end
  env.need = function(P) return LV.NEED[P] end
  env.maps = LE.Maps
  env.skeleton = LE.Skeleton
  env.travel = function(m) return LE.Travel(anchor, m) end
  env.progressHere = ProgressIn(anchor)
  return env
end

---------------------------------------------------------------------------
-- 길잡이 계산(Compute)에서 부름: KQG.LevelHook(기준 지역, 레벨, 지금 지도)
---------------------------------------------------------------------------
LE.advice = nil
LE.lastAt = 0
LE.dirty = true

-- 판단하지 않는 곳: 도시·대륙 지도·비행 중 (F7). 기준 지역이 도시면 추천 없음
function LE.Transit(cur)
  if type(UnitOnTaxi) == "function" then
    local ok, v = pcall(UnitOnTaxi, "player")
    if ok and v and not Secret(v) then return true end
  end
  if cur and K.IsContinent and K.IsContinent(cur) then return true end
  return false
end

local function HoldSig(holds)
  if not holds or #holds == 0 then return "" end
  local t = {}
  for i = 1, math.min(#holds, 8) do t[#t + 1] = holds[i].id .. ":" .. holds[i].why end
  return table.concat(t, ",")
end

local function TraceAdd(e)
  local TR = K.Trace
  if TR and TR.Add then pcall(TR.Add, e, true) end
end

function LE.Evaluate(anchor, level, now)
  local st = LE.State()
  if st.anchor ~= anchor then st.anchor, st.anchorAt = anchor, now end
  for m, lv in pairs(st.stay) do if lv ~= level then st.stay[m] = nil end end
  local env = LE.Env(anchor, level)
  local adv = LE.Decide(env, st, now)
  adv.map, adv.level, adv.at = anchor, level, now
  local holds = adv.cur.holds or {}
  table.sort(holds, function(a, b) if a.re ~= b.re then return (a.re or 99) < (b.re or 99) end return a.id < b.id end)
  adv.holds = holds
  -- 진행 기록: 판단이 바뀔 때만 z, 보류 목록이 바뀔 때만 u
  local sig = adv.action .. ":" .. tostring(adv.to)
  if sig ~= st.lastAct then
    st.lastAct = sig
    TraceAdd({ k = "z", act = adv.action, why = adv.first or adv.why, from = anchor, to = adv.to, lv = level,
      cv = math.floor((adv.cur.v or 0) + 0.5), bv = adv.best and math.floor((adv.best.v or 0) + 0.5) or nil,
      n = adv.cur.n, h = adv.cur.held })
  end
  local hs = HoldSig(holds)
  if hs ~= (st.lastHold or "") then
    st.lastHold = hs
    TraceAdd({ k = "u", n = #holds, q = hs ~= "" and hs or nil, lv = level })
  end
  return adv
end

function LE.Hook(anchor, level, cur)
  local cfg = LE.Cfg()
  if cfg.mode == "off" then LE.advice = nil return end
  if type(anchor) ~= "number" or type(level) ~= "number" then return end
  local z = LV.Z[anchor]
  if z and z[2] == 2 then LE.advice = { map = anchor, level = level, city = true } return end
  if LE.Transit(cur) then return end   -- 지난 판단을 그대로 둠
  local now = Clock()
  local a = LE.advice
  local st = LE.State()
  local due = LE.dirty or not a or a.map ~= anchor or a.level ~= level or now - LE.lastAt >= LE.C.REEVAL
    or (st.pend and now - (st.pend.at or 0) >= LE.C.CONFIRM_GAP)
  if not due then return end
  LE.dirty = false
  LE.lastAt = now
  LE.advice = LE.Evaluate(anchor, level, now)
end

function K.LevelHook(anchor, level, cur)
  if LE.broken then return end
  local ok, e = pcall(LE.Hook, anchor, level, cur)
  if not ok then
    LE.broken = true
    LE.advice = nil
    if K.ReportBug then pcall(K.ReportBug, "레벨링", tostring(e), "") end
  end
end

---------------------------------------------------------------------------
-- 화면 문구 (Hud.lua 지역 카드). t1, t2, 머물기 단추 여부, 색 종류("go"|"warn")
---------------------------------------------------------------------------
local function MapName(m) return (K.MapName and K.MapName(m)) or tostring(m) end
local function Kxp(v)
  v = v or 0
  if v >= 10000 then return string.format("%.0fk", v / 1000) end
  if v >= 1000 then return string.format("%.1fk", v / 1000) end
  return tostring(math.floor(v + 0.5))
end
local function Mins(sec) return math.max(1, math.floor((sec or 0) / 60 + 0.5)) end

function LE.Note()
  local a = LE.advice
  if not a or a.city or not a.cur then return nil end
  local cur = a.cur
  if a.action == "grind" and a.grind then
    local g = a.grind
    return string.format("근처 사냥 약 %d마리 (약 %d분, 추정)", g.kills, math.max(1, math.floor(g.minutes + 0.5))),
      string.format("몹 %d~%d레벨 · 다음 레벨에 이 지역 퀘스트 %d개가 열립니다", g.mob[1], g.mob[2], g.opens), false, "go"
  end
  if (a.action == "move" or a.action == "after") and a.to then
    local b = a.best
    local tr = b and b.travel and (" · 이동 약 " .. Mins(b.travel) .. "분") or ""
    local t1
    if a.action == "after" then
      t1 = string.format("남은 퀘스트 %d개 끝낸 뒤 → %s", cur.n, MapName(a.to))
    else
      t1 = "→ " .. MapName(a.to) .. "(으)로 이동 추천" .. tr
    end
    local why = a.first or a.why
    local t2 = LE.WHY[why] or ""
    if why == "BETTER" and b and cur.v and cur.v > 0 then
      t2 = string.format("이 지역보다 경험치가 약 %d%% 많습니다 (추정)", math.floor((b.v / cur.v - 1) * 100 + 0.5))
    elseif why == "TOOHARD" and a.holds and a.holds[1] and a.holds[1].re then
      t2 = t2 .. " (" .. a.holds[1].re .. "레벨에 다시 추천)"
    end
    return t1, t2, true, "warn"
  end
  if a.why == "STAY_USER" and a.best then
    -- 머물기를 누른 뒤: 예전 이동 문구로 되돌아가지 않게 엔진이 직접 알려 준다
    local t2 = MapName(a.best.m) .. " 추천은 다음 레벨까지 숨김 (해제: /kqg 레벨링 머물기 해제)"
    if cur.n > 0 then t2 = string.format("남은 퀘스트 %d개 · ", cur.n) .. t2 end
    return "여기 머무는 중", t2, false, "go"
  end
  if cur.n > 0 then
    local t2 = string.format("남은 퀘스트 %d개 · 약 %s 경험치 · 약 %d분 (추정)", cur.n, Kxp(cur.xp + cur.kill), Mins(cur.t))
    if (cur.held or 0) > 0 then t2 = t2 .. " · 보류 " .. cur.held end
    return "이 지역 계속 진행이 유리합니다", t2, false, "go"
  end
  return nil
end
K.LevelNote = function()
  local ok, a, b, c, d = pcall(LE.Note)
  if ok then return a, b, c, d end
  return nil
end

-- [여기 머물기]: 이번 레벨 동안 이 추천 지역은 다시 권하지 않음
function LE.Stay()
  local a = LE.advice
  if not (a and a.to) then return false end
  local st = LE.State()
  st.stay[a.to] = a.level
  st.unstay = { to = a.to, why = a.first or a.why, lv = a.level }   -- 해제하면 이 추천을 바로 되살림
  st.move, st.pend = nil, nil
  TraceAdd({ k = "z", act = "stay", why = "USER", from = a.map, to = a.to, lv = a.level })
  st.lastAct = "stay:nil"
  LE.dirty = true
  if K.MarkDirty then K.MarkDirty() end
  return true
end
K.LevelStay = function() return LE.Stay() end

---------------------------------------------------------------------------
-- 명령: /kqg 레벨링 [진단|끔|켬|머물기|머물기 해제|위험 안전|보통|공격]
---------------------------------------------------------------------------
local function Print(s) if K.Print then K.Print(s) end end
local ACT = { stay = "머물기", move = "이동 추천", after = "끝나고 이동", grind = "근처 사냥" }
local RISK = { ["안전"] = "safe", ["보통"] = "normal", ["공격"] = "bold", safe = "safe", normal = "normal", bold = "bold" }

function LE.Diagnose()
  local a = LE.advice
  local cfg = LE.Cfg()
  Print("레벨링 엔진: 모드 " .. (cfg.mode == "off" and "끔" or "추천만") .. " · 위험 " .. cfg.risk .. (LE.broken and " · 오류로 멈춤" or ""))
  if not a then Print("아직 판단이 없습니다(도시·비행 중이거나 계산 전).") return end
  if a.city then Print(MapName(a.map) .. "은(는) 도시라서 판단하지 않습니다.") return end
  local c = a.cur
  Print(string.format("기준 %s %d레벨: 판단 %s(%s%s)", MapName(a.map), a.level, ACT[a.action] or a.action, a.why,
    a.first and a.first ~= a.why and ("/" .. a.first) or ""))
  Print(string.format("  지금 지역: 퀘스트 %d개 · 60분 가치 %.0f/분 · 보류 %d · 기준선 %.0f/분", c.n, c.v or 0, c.held or 0, a.base or 0))
  local rows = { a.best, a.alt and a.alt[1], a.alt and a.alt[2] }
  for i, r in ipairs(rows) do
    if r then
      Print(string.format("  후보 %d: %s 퀘스트 %d개 · 60분 가치 %.0f/분 · 이동 약 %d분", i, MapName(r.m), r.n, r.v or 0, Mins(r.travel)))
    end
  end
  for i, h in ipairs(a.holds or {}) do
    if i > 6 then Print("  … 보류 " .. (#a.holds - 6) .. "개 더") break end
    local nm = K.QName and K.QName(h.id) or tostring(h.id)
    Print(string.format("  보류: %s (%s, %s레벨에 다시)", nm, LE.HOLD[h.why] or h.why, tostring(h.re or "?")))
  end
  if a.grind then
    Print(string.format("  사냥: 약 %d마리 · 약 %.0f분 · 몹 %d~%d레벨", a.grind.kills, a.grind.minutes, a.grind.mob[1], a.grind.mob[2]))
  end
  Print("  시간·가치는 추정입니다. 안내 순서는 바꾸지 않습니다(추천만).")
end

function K.LevelCommand(msg)
  msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local cfg = LE.Cfg()
  if msg == "" or msg == "진단" or msg == "diag" then
    LE.dirty = true
    if K.Compute then pcall(K.Compute) end
    LE.Diagnose()
  elseif msg == "끔" or msg == "off" then
    cfg.mode = "off"
    LE.advice = nil
    Print("레벨링 추천을 껐습니다. 안내는 예전과 같습니다. (켜기: /kqg 레벨링 켬)")
  elseif msg == "켬" or msg == "on" or msg == "추천" then
    cfg.mode = "advise"
    LE.broken, LE.dirty = nil, true
    Print("레벨링 추천을 켰습니다(추천만: 안내 순서는 바꾸지 않음).")
  elseif msg == "자동" or msg == "auto" then
    Print("자동 모드는 아직 없습니다. 지금은 추천만 합니다.")
  elseif msg == "머물기 해제" or msg == "stay off" then
    local st = LE.State()
    local n = 0
    for m in pairs(st.stay) do st.stay[m] = nil; n = n + 1 end
    -- 머물기 전 이동 추천을 그대로 되살린다 (확인·머무름 시간을 다시 기다리지 않게)
    local u = st.unstay
    if n > 0 and type(u) == "table" and u.to then st.move = { to = u.to, at = Clock(), why = u.why, lv = u.lv } end
    st.unstay = nil
    LE.dirty = true
    Print(n > 0 and "머물기를 풀었습니다. 이동 추천을 다시 합니다." or "머무는 중인 지역이 없습니다.")
  elseif msg == "머물기" or msg == "stay" then
    if LE.Stay() then Print("이번 레벨 동안 이 지역에 머물도록 했습니다.") else Print("지금은 이동 추천이 없습니다.") end
  elseif msg:match("^위험") or msg:match("^risk") then
    local v = RISK[msg:match("%S+%s+(%S+)") or ""]
    if v then
      cfg.risk = v
      LE.dirty = true
      Print("위험 성향: " .. v)
    else
      Print("쓰는 법: /kqg 레벨링 위험 안전|보통|공격")
    end
  else
    Print("쓰는 법: /kqg 레벨링 [진단|끔|켬|머물기|머물기 해제|위험 안전|보통|공격]")
  end
  if K.MarkDirty then K.MarkDirty() end
end

---------------------------------------------------------------------------
-- 다시 계산할 때: 퀘스트 받음·냄·포기, 레벨 오름, 장비 바뀜, 사망
---------------------------------------------------------------------------
if type(CreateFrame) == "function" then
  local ev = CreateFrame("Frame")
  for _, e in ipairs({ "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_LEVEL_UP", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_DEAD" }) do
    pcall(ev.RegisterEvent, ev, e)
  end
  ev:SetScript("OnEvent", function(_, e)
    if e == "PLAYER_DEAD" then LE.deaths[#LE.deaths + 1] = Clock() end
    if e == "PLAYER_LEVEL_UP" then candCache = nil end
    LE.dirty = true
  end)
end
