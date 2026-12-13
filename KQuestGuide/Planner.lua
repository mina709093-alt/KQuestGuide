-- (0.39.0) 한 동선 계획: KQG.LinePlan(ctx)
--   지역 안의 할 일(수락 NPC, 목표 위치, 제출 NPC)을 한 경로로 이어 순서를 정합니다.
--   * 이미 받은 퀘스트뿐 아니라 이번에 받을 퀘스트의 목표 위치도 경로에 넣습니다.
--   * 퀘스트마다 "수락 → 그 퀘스트의 목표 → 제출" 순서를 지킵니다.
--   * 가까운 곳부터 고른 첫 경로를, 지점 옮기기(Or-opt)·구간 뒤집기(2-opt)로 고쳐 전체 이동 거리를 줄입니다.
--   * 안정 기준: 새 경로가 지난 순서(+새 지점 끼워 넣기)보다 10% 넘게 짧거나, 경로를 벗어났을 때만 바꿉니다.
-- KQuestGuide.lua의 BuildPlan이 필요한 값을 ctx 표 하나로 넘겨 부릅니다(그 파일의 바깥 local을 늘리지 않기 위해).
-- 예전 방식(/kqg 동선 예전, db.routeMode = "classic")에서는 부르지 않습니다.

local K = KQG
if type(K) ~= "table" then return end

local P = {}
K.Planner = P              -- 시험·진단(/kqg debug)용
P.LINK = 150               -- 목표 위치끼리 한 곳으로 묶는 거리 (야드)
P.KEEP_RATIO = 0.9         -- 새 경로가 지난 순서보다 이 비율보다 짧을 때만 바꿈 (10% 넘게 짧음)
P.STRAY = 300              -- 지난 첫 목적지보다 이만큼(야드) 더 가까운 첫 목적지가 있으면 경로를 벗어난 것으로 봄
P.MAX_PASS = 8             -- 경로 고치기 반복 한도
P.BIG = 80                 -- 지점이 이보다 많으면 고치기를 2번만 (게임 Lua 5.1 계산 시간)
P.last = nil               -- 지난 계산 { m = 지도, order = { 지점 key, ... } }
P.stats = nil              -- 지난 계산 요약 (진단용)
P.pick = {}                -- (0.56.0) 받은 퀘스트의 목표 이름마다 지난번 고른 위치 { x, y } (key "퀘스트|이름")
-- (0.96.0) 흔들림 줄이기(S3): 첫 목적지를 자주 바꾸지 않음
P.HOLD = 20                -- 첫 목적지를 정한 뒤 이 초 안에는 "더 짧은 길"·"벗어남"으로 바꾸지 않음
P.GAIN = 150               -- "더 짧은 길"로 첫 목적지를 바꾸려면 전체 거리가 이만큼(야드) 넘게 줄어야 함
P.BAN = 60                 -- 방금 버린 첫 목적지는 이 초 동안 다시 첫 목적지로 고르지 않음 (A→B→A 왕복 방지)
P.firstKey, P.firstAt = nil, nil   -- 지금 첫 목적지 key, 정한 시각
P.dropKey, P.dropAt = nil, nil     -- 방금 버린 첫 목적지 key, 버린 시각

-- 경로 계산 --------------------------------------------------------------------

-- order: 지점 목록, D(a, b): 거리 (a == 0 이면 내 위치)
local function Cost(order, D)
  local c, prev = 0, 0
  for _, n in ipairs(order) do
    c = c + D(prev, n)
    prev = n
  end
  return c
end

-- 순서 조건: 모든 지점의 앞선 지점(pre)이 목록에서 먼저 나와야 함. 목록에 없는 앞선 지점은 따지지 않음
local function Valid(order)
  local pos = {}
  for i, n in ipairs(order) do pos[n] = i end
  for i, n in ipairs(order) do
    for _, p in ipairs(n.pre) do
      local pi = pos[p]
      if pi and pi > i then return false end
    end
  end
  return true
end

-- 가까운 곳부터: 앞선 지점을 모두 지난 지점 중 가장 가까운 곳
local function Greedy(nodes, D)
  local order, placed = {}, {}
  local cur = 0
  while #order < #nodes do
    local best, bc
    for _, n in ipairs(nodes) do
      if not placed[n] then
        local ok = true
        for _, p in ipairs(n.pre) do
          if p.inPlan and not placed[p] then ok = false break end
        end
        if ok then
          local c = D(cur, n)
          if not bc or c < bc then best, bc = n, c end
        end
      end
    end
    if not best then break end   -- (순환은 생기지 않지만 혹시 몰라)
    placed[best] = true
    order[#order + 1] = best
    cur = best
  end
  return order
end

local function Copy(t)
  local o = {}
  for i, v in ipairs(t) do o[i] = v end
  return o
end

-- (0.65.0) 바로 옆(P.NEAR야드 안)의 수락·제출은 먼저: 전체 거리로는 "나중에 돌아올 때 들르기"가 조금 짧아도,
--   눈앞의 NPC를 두고 멀리 갔다 오는 것은 사람에게 시간 낭비로 보입니다(늘어나는 거리는 많아야 2 × P.NEAR).
--   순서 조건(Valid: 수락 → 목표 → 제출)을 어기면 옮기지 않습니다. 목표 지점(doing)은 옮기지 않습니다.
P.NEAR = 60
function P.NearFirst(order, D)
  local first = order[1]
  if not first then return order end
  local f0 = D(0, first)
  local best, bd
  for i = 2, #order do
    local n = order[i]
    if n.kind == "accept" or n.kind == "turnin" then
      local d = D(0, n)
      if d <= P.NEAR and d + P.NEAR < f0 and (not bd or d < bd) then
        local try = Copy(order)
        table.remove(try, i)
        table.insert(try, 1, n)
        if Valid(try) then best, bd = try, d end
      end
    end
  end
  return best or order
end

-- 지점 옮기기(연속 1~3개, 뒤집어 넣기 포함)와 구간 뒤집기로 거리를 줄임. 순서 조건을 어기면 버림
local function Improve(order, D, maxPass)
  local n = #order
  if n < 3 then return order end
  local eps = 0.01
  for _ = 1, maxPass do
    local improved = false
    -- 구간 뒤집기 (2-opt): order[i..j]를 뒤집음. 바꾸면 그 자리에서 계속 찾음
    for i = 1, n - 1 do
      for j = i + 1, n do
        local p = (i > 1) and order[i - 1] or 0
        local q = order[j + 1]
        local before = D(p, order[i]) + (q and D(order[j], q) or 0)
        local after = D(p, order[j]) + (q and D(order[i], q) or 0)
        if after - before < -eps then
          local cand = Copy(order)
          for k = 0, j - i do cand[i + k] = order[j - k] end
          if Valid(cand) then
            order = cand
            improved = true
          end
        end
      end
    end
    -- 지점 옮기기 (Or-opt): 연속 L개를 떼어 가장 좋은 자리(뒤집어 넣기 포함)로. 바꾸면 다음 i로 계속
    for L = 1, 3 do
      for i = 1, n - L + 1 do
        local seg, rest = {}, {}
        for k = 1, n do
          if k >= i and k < i + L then seg[#seg + 1] = order[k] else rest[#rest + 1] = order[k] end
        end
        local p = (i > 1) and order[i - 1] or 0
        local q = order[i + L]
        local gain = D(p, seg[1]) + (q and D(seg[L], q) or 0) - (q and D(p, q) or 0)
        -- 거리가 줄어드는 자리를 좋은 순서로 모아, 순서 조건을 지키는 첫 자리를 씀
        local cands = {}
        for r = 0, 1 do
          local s1, sL = seg[1], seg[L]
          if r == 1 then s1, sL = seg[L], seg[1] end
          for j = 1, #rest + 1 do
            if j ~= i then
              local u = (j > 1) and rest[j - 1] or 0
              local v = rest[j]
              local delta = D(u, s1) + (v and D(sL, v) or 0) - (v and D(u, v) or 0) - gain
              if delta < -eps then cands[#cands + 1] = { delta, j, r } end
            end
          end
        end
        if #cands > 0 then
          table.sort(cands, function(a, b) return a[1] < b[1] end)
          for _, c in ipairs(cands) do
            local j, rev = c[2], c[3] == 1
            local cand = {}
            for k = 1, j - 1 do cand[#cand + 1] = rest[k] end
            if rev then
              for k = L, 1, -1 do cand[#cand + 1] = seg[k] end
            else
              for k = 1, L do cand[#cand + 1] = seg[k] end
            end
            for k = j, #rest do cand[#cand + 1] = rest[k] end
            if Valid(cand) then
              order = cand
              improved = true
              break
            end
          end
        end
      end
    end
    if not improved then break end
  end
  return order
end

-- 지난 순서를 살리고, 새 지점은 거리가 가장 적게 늘어나는 자리에 끼워 넣음 (지점 번호 순서 = 순서 조건 순서)
local function KeepOrder(nodes, byKey, last, D)
  local order, used = {}, {}
  for _, k in ipairs(last) do
    local n = byKey[k]
    if n and not used[n] then
      order[#order + 1] = n
      used[n] = true
    end
  end
  if #order == 0 then return nil end
  for _, n in ipairs(nodes) do
    if not used[n] then
      local bj, bc
      for j = 1, #order + 1 do
        local u = (j > 1) and order[j - 1] or 0
        local v = order[j]
        local add = D(u, n) + (v and D(n, v) or 0) - (v and D(u, v) or 0)
        if not bc or add < bc then
          local cand = Copy(order)
          table.insert(cand, j, n)
          if Valid(cand) then bj, bc = j, add end
        end
      end
      if not bj then return nil end
      table.insert(order, bj, n)
      used[n] = true
    end
  end
  if not Valid(order) then return nil end
  return order
end

-- 계획 만들기 ------------------------------------------------------------------
-- ctx = {
--   m, px, py,               기준 지도, 내 위치(지도 좌표 %, 다른 지도면 nil)
--   hubs = { 수락 단계 },     BuildPlan이 만든 NPC별 수락 단계(hardOnly 포함)
--   turns = { 제출 단계 },    완료한 퀘스트의 제출 단계(NPC별)
--   items = { { qid, pts = { { x, y, name, area } } } },  받은 퀘스트 중 진행 중(보류 제외)인 것의 이 지도 목표
--   Q, OBJ, F_END, inLog, logComplete,
--   hard(qid),               받을 퀘스트가 어려운지(레벨 +5 이상)
--   dist(x1, y1, x2, y2),    야드 거리 (BuildPlan의 MapDist)
--   mapOf(area), xy(x, y),   지역 번호 → 지도, 좌표 확인
--   mk(kind, state, key, quests, loc), sortQ(ids),
-- }
-- 돌려줌: 단계 목록 (BuildPlan이 차례로 Add 함)
function K.LinePlan(ctx)
  local m, px, py = ctx.m, ctx.px, ctx.py
  local Q, OBJ, F_END = ctx.Q, ctx.OBJ, ctx.F_END
  local nodes, byKey = {}, {}
  local function AddNode(n)
    n.pre = n.pre or {}
    n.inPlan = true
    nodes[#nodes + 1] = n
    n.id = #nodes
    byKey[n.key] = n
    return n
  end

  -- 1) 수락 NPC
  local accOf, hardNodes, accList = {}, {}, {}
  for _, g in ipairs(ctx.hubs or {}) do
    local n = { kind = "accept", x = g.loc[4], y = g.loc[5], key = "A" .. tostring(g.key), step = g }
    if g.hardOnly then
      n.pre = {}
      hardNodes[#hardNodes + 1] = n     -- 어려운 것만 있는 NPC: 경로 끝에 붙임(지금 방식과 같음)
    else
      AddNode(n)
      for _, q in ipairs(g.quests) do
        accOf[q] = n
        accList[#accList + 1] = q
      end
    end
  end
  -- 2) 완료한 퀘스트 제출
  for _, g in ipairs(ctx.turns or {}) do
    AddNode({ kind = "turnin", x = g.loc[4], y = g.loc[5], key = "C" .. tostring(g.key), step = g })
  end

  -- 3) 목표 위치: 목표 이름마다 한 곳(여러 곳이면 기준점에서 가장 가까운 곳)
  local pts, needQ, order = {}, {}, {}
  -- (0.56.0) sticky: 받은 퀘스트는 지난번 고른 위치가 아직 후보면 그대로 씀
  --   (움직일 때마다 가장 가까운 위치가 바뀌어 묶음·순서가 흔들리던 문제). 새 위치가 P.STRAY야드 넘게 가까울 때만 바꿈
  local function Pick(q, list, ox, oy, sticky)
    local best = {}
    local names = {}
    for _, p in ipairs(list) do
      local nm = tostring(p.name)
      local d = (ox and oy) and ctx.dist(ox, oy, p.x, p.y) or 0
      if not best[nm] or d < best[nm].d then
        if not best[nm] then names[#names + 1] = nm end
        best[nm] = { p = p, d = d }
      end
    end
    if sticky then
      for _, p in ipairs(list) do
        local nm = tostring(p.name)
        local old = P.pick[q .. "|" .. nm]
        if old and old.x == p.x and old.y == p.y and best[nm].p ~= p then
          local d = (ox and oy) and ctx.dist(ox, oy, p.x, p.y) or 0
          if d <= best[nm].d + P.STRAY then best[nm] = { p = p, d = d } end
        end
      end
    end
    for _, nm in ipairs(names) do
      local p = best[nm].p
      if sticky then P.pick[q .. "|" .. nm] = { x = p.x, y = p.y } end
      pts[#pts + 1] = { x = p.x, y = p.y, name = p.name, area = p.area, q = q }
    end
    needQ[q] = true
    order[#order + 1] = q
  end
  for _, it in ipairs(ctx.items or {}) do Pick(it.qid, it.pts, px, py, true) end
  local planned = {}
  for _, q in ipairs(accList) do
    local an = accOf[q]
    if not ctx.inLog[q] and not needQ[q] and not ctx.hard(q) then
      local rows = OBJ[q]
      if rows then
        local list = {}
        for _, o in ipairs(rows) do
          if ctx.mapOf(o[3]) == m and ctx.xy(o[4], o[5]) then
            list[#list + 1] = { x = o[4], y = o[5], name = (o[1] == "e") and "탐험 지점" or o[2], area = o[3] }
          end
        end
        if #list > 0 then
          planned[q] = true
          Pick(q, list, an.x, an.y)
        end
      else
        planned[q] = true        -- 목표 자료가 없는 퀘스트(전달 등): 수락 → 제출
        order[#order + 1] = q
      end
    end
  end

  -- 4) 목표 위치를 가까운 것끼리 묶음 (P.LINK 야드 안이면 같은 곳)
  local root = {}
  for i = 1, #pts do root[i] = i end
  local function Find(i)
    while root[i] ~= i do
      root[i] = root[root[i]]
      i = root[i]
    end
    return i
  end
  for i = 1, #pts do
    for j = i + 1, #pts do
      if ctx.dist(pts[i].x, pts[i].y, pts[j].x, pts[j].y) <= P.LINK then
        local a, b = Find(i), Find(j)
        if a ~= b then
          if a < b then root[b] = a else root[a] = b end
        end
      end
    end
  end
  local groups, gOrder = {}, {}
  for i = 1, #pts do
    local r = Find(i)
    if not groups[r] then
      groups[r] = {}
      gOrder[#gOrder + 1] = r
    end
    table.insert(groups[r], pts[i])
  end
  local doOf = {}
  for _, r in ipairs(gOrder) do
    local list = groups[r]
    local sx, sy, ids, seen = 0, 0, {}, {}
    for _, p in ipairs(list) do
      sx, sy = sx + p.x, sy + p.y
      if not seen[p.q] then
        seen[p.q] = true
        ids[#ids + 1] = p.q
      end
    end
    local cx, cy = sx / #list, sy / #list
    local rep, rd = list[1], nil
    for _, p in ipairs(list) do
      local d = ctx.dist(cx, cy, p.x, p.y)
      if not rd or d < rd then rep, rd = p, d end
    end
    ctx.sortQ(ids)
    local g = ctx.mk("doing", "MOVING_TO_OBJECTIVE", "exec" .. ids[1], ids, { "q", ids[1], rep.area, rep.x, rep.y, rep.name, nil })
    -- (0.56.0) 지점 key에 목표 이름을 넣음: 한 퀘스트의 목표 지점 여러 개가 모두 "D퀘스트"로 겹쳐
    --   지난 순서(KeepOrder)를 되살리지 못하던 문제
    local pk = {}
    for _, p in ipairs(list) do pk[#pk + 1] = tostring(p.q) .. ":" .. tostring(p.name) end
    table.sort(pk)
    local n = AddNode({ kind = "doing", x = rep.x, y = rep.y, key = "D" .. table.concat(pk, ","), step = g })
    for _, q in ipairs(ids) do
      if planned[q] then
        g.planned = true
        if accOf[q] then n.pre[#n.pre + 1] = accOf[q] end
      end
      doOf[q] = doOf[q] or {}
      table.insert(doOf[q], n)
    end
  end

  -- 5) 받은·받을 퀘스트의 제출 (퀘스트마다 한 지점, 이어서 같은 NPC면 나중에 합침)
  for _, q in ipairs(order) do
    local e = Q[q] and Q[q][F_END]
    if e and e[3] and ctx.xy(e[4], e[5]) and ctx.mapOf(e[3]) == m then
      local n = AddNode({ kind = "turnin", x = e[4], y = e[5], key = "T" .. q, q = q, loc = e, planned = planned[q] })
      for _, d in ipairs(doOf[q] or {}) do n.pre[#n.pre + 1] = d end
      if planned[q] and accOf[q] then n.pre[#n.pre + 1] = accOf[q] end
    end
  end

  -- 6) 순서 정하기 (거리는 지점 번호로 미리 계산해 둠)
  local N = #nodes
  local d0, dm = {}, {}
  for i = 1, N do
    local a = nodes[i]
    d0[i] = (px and py) and ctx.dist(px, py, a.x, a.y) or 0
    local row = {}
    for j = 1, N do
      if i == j then row[j] = 0
      elseif j < i then row[j] = dm[j][i]
      else row[j] = ctx.dist(a.x, a.y, nodes[j].x, nodes[j].y) end
    end
    dm[i] = row
  end
  local function D(a, b)
    if a == 0 then return d0[b.id] end
    return dm[a.id][b.id]
  end
  local passes = (N > P.BIG) and 2 or P.MAX_PASS
  local greedy = Greedy(nodes, D)
  local how = "new"
  local last = P.last
  local kept = (last and last.m == m) and KeepOrder(nodes, byKey, last.order, D) or nil
  local fresh
  -- 경로를 벗어남: 지난 첫 목적지보다 지금 갈 수 있는 가장 가까운 곳이 STRAY야드 넘게 가까움
  local stray = kept and kept[1] and greedy[1] and kept[1] ~= greedy[1] and (D(0, kept[1]) > D(0, greedy[1]) + P.STRAY)
  -- (0.96.0) S3: 방금 정한 첫 목적지는 HOLD초 동안 유지, 방금 버린 곳으로는 BAN초 동안 돌아가지 않음
  local now = ctx.now or (GetTime and GetTime()) or 0
  local held   -- 바꿀 뻔했지만 참은 이유 (진행 기록 g 줄 hold)
  local function Young() return P.firstAt ~= nil and (now - P.firstAt) < P.HOLD end
  local function Banned(n) return n and P.dropKey ~= nil and n.key == P.dropKey and (now - (P.dropAt or 0)) < P.BAN end
  if stray and (Young() or Banned(greedy[1])) then
    stray = false
    held = "stray"
  end
  local ck, cf, k1, g1   -- (0.95.1) 진행 기록용: 지난 순서·새 경로 비용, 지난·새 첫 지점까지 거리 (야드)
  if kept and kept[1] then k1 = D(0, kept[1]) end
  if greedy[1] then g1 = D(0, greedy[1]) end
  if kept and not stray then
    -- 지난 순서에서 시작해 고친 길과, 처음부터 만든 길 중 짧은 것 (처음부터는 가까운 순서가 더 짧을 때만 고쳐 봄)
    fresh = Improve(Copy(kept), D, passes)
    if Cost(greedy, D) < Cost(fresh, D) then
      local g2 = Improve(greedy, D, passes)
      if Cost(g2, D) < Cost(fresh, D) then fresh = g2 end
    end
    ck, cf = Cost(kept, D), Cost(fresh, D)
    if cf < ck * P.KEEP_RATIO and fresh[1] ~= kept[1] and (ck - cf < P.GAIN or Young() or Banned(fresh[1])) then
      fresh = kept           -- (0.96.0) S3: 첫 목적지가 바뀌는 "더 짧은 길"은 절약이 크고, 정한 지 오래됐을 때만
      how = "kept"
      held = held or "better"
    elseif cf < ck * P.KEEP_RATIO then
      how = "better"
    else
      fresh = kept
      how = "kept"
    end
  else
    fresh = Improve(greedy, D, passes)
    if stray then how = "stray" end
  end
  local final = P.NearFirst(fresh, D)
  if final ~= fresh then how = how .. "+near" end
  -- (0.96.0) 첫 목적지가 바뀌었으면 시각을 적고, 아직 남아 있는 지난 첫 목적지는 "방금 버림"으로 기억
  local f1 = final[1] and final[1].key or nil
  if f1 ~= P.firstKey then
    if P.firstKey and byKey[P.firstKey] then P.dropKey, P.dropAt = P.firstKey, now end
    P.firstKey, P.firstAt = f1, now
  end
  local keys = {}
  for i, n in ipairs(final) do keys[i] = n.key end
  P.last = { m = m, order = keys }
  local function Yd(v) return type(v) == "number" and math.floor(v + 0.5) or nil end
  P.stats = { nodes = #nodes, hard = #hardNodes, cost = Cost(final, D), how = how,
    ck = Yd(ck), cf = Yd(cf), k1 = Yd(k1), g1 = Yd(g1), hold = held }

  -- 어려운 것만 있는 NPC는 끝에서 가까운 순서로
  local tail, cur = {}, final[#final]
  local cx, cy = px, py
  if cur then cx, cy = cur.x, cur.y end
  local rest = Copy(hardNodes)
  while #rest > 0 do
    local bi, bc = 1, nil
    for i, n in ipairs(rest) do
      local c = (cx and cy) and ctx.dist(cx, cy, n.x, n.y) or 0
      if not bc or c < bc then bi, bc = i, c end
    end
    cur = table.remove(rest, bi)
    cx, cy = cur.x, cur.y
    tail[#tail + 1] = cur
  end
  for _, n in ipairs(tail) do final[#final + 1] = n end

  -- 7) 단계로 바꾸기: 이어서 같은 NPC에 제출하면 한 단계로 합침
  local out, usedKey = {}, {}
  local function UniqueKey(k)
    if not usedKey[k] then usedKey[k] = 1 return k end
    usedKey[k] = usedKey[k] + 1
    return k .. "@" .. usedKey[k]
  end
  for _, n in ipairs(final) do
    if n.step then
      n.step.key = UniqueKey(n.step.key)
      out[#out + 1] = n.step
    else
      local e = n.loc
      local prev = out[#out]
      local same = prev and prev.kind == "turnin" and prev.loc and prev.loc[1] == e[1] and prev.loc[2] == e[2]
        and prev.loc[4] == e[4] and prev.loc[5] == e[5]
      if same then
        prev.quests[#prev.quests + 1] = n.q
        if n.planned then prev.planned = true end
        ctx.sortQ(prev.quests)
      else
        local g = ctx.mk("turnin", "MOVING_TO_TURN_IN_NPC", UniqueKey("t" .. tostring(e[1]) .. tostring(e[2])), { n.q }, e)
        g.planned = n.planned or nil
        out[#out + 1] = g
      end
    end
  end
  return out
end
