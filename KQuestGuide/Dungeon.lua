-- 던전 안내: "갈 수 있는 레벨"이 아니라 "던전 퀘스트를 한 번에 끝낼 수 있는 레벨"에 안내합니다.
--
-- 기준 (퀘스트 데이터에 있는 값만 사용, 추측 없음)
--   · 던전 퀘스트 = 퀘스트 데이터에서 소속 지역이 그 던전인 퀘스트 중, 내 진영/종족/직업이 받을 수 있는 것
--   · 권장 레벨   = 남은 던전 퀘스트 중 가장 높은 퀘스트 레벨 - 1  (가장 어려운 퀘스트까지 같이 끝낼 수 있는 때)
--   · 준비 단계   = 권장 레벨 4레벨 전부터: 미리 받아 둘 퀘스트와 선행 퀘스트를 목록으로 보여 줌
--   · 권장 레벨에 도달하면 채팅창에 한 번만 알림 (같은 캐릭터·같은 던전은 다시 알리지 않음)
-- /kqg 던전 : 던전 안내 창 열기/닫기   /kqg dungeon off|on : 권장 알림 끄기/켜기
local KQG = KQG
if not KQG then return end

local Q, F = KQG.Q, KQG.F

-- (0.68.0) 던전 퀘스트 분류·검증 (DungeonQuest.lua, docs/tools/kqg_dungeon_classify.lua가 만듦)
--   [던전 key][퀘스트 번호] = { c = A|B|C|D|?|X, f = a|h|b, v = V|P|U|C, s 출처, d 날짜, of, nb, why }
--   D(연계 앞뒤 단계·소개·반복·Forever 불가)는 줄에서 빼고, 검증 대기(등급 C·?·X)는 맨 아래 따로 둡니다.
--   자료가 없으면(파일이 없거나 그 던전·퀘스트가 없으면) 예전 판정 그대로입니다.
local DQ = KQG.DungeonQuest or {}
local function Cls(d, id)
  local t = d and DQ[d.key]
  return t and t[id] or nil
end
local function IsWait(e) return e ~= nil and (e.v == "C" or e.c == "?" or e.c == "X") end
local function IsDrop(e) return e ~= nil and e.c == "D" and not IsWait(e) end
-- 선행이 "소개 퀘스트(안 해도 됨)"로 바뀐 퀘스트의 KQG 자료 줄 (처음 쓸 때 한 번 만듦)
local nbRec
local function NoPrereq(r)
  if not nbRec then
    nbRec = {}
    for _, t in pairs(DQ) do
      for id, e in pairs(t) do if e.nb and Q[id] then nbRec[Q[id]] = true end end
    end
  end
  return nbRec[r] == true
end
local function Print(m) if KQG.Print then KQG.Print(m) end end
local function db() return KQG.DB and KQG.DB() end

-- 던전 지역 번호 (공격대 제외). 이름은 게임 클라이언트에서 가져오고, 없을 때만 아래 이름을 씀
local DUNGEONS = {
  { 2437, "성난불길 협곡" }, { 1581, "죽음의 폐광" }, { 718, "통곡의 동굴" }, { 209, "그림자송곳니 성채" },
  { 719, "검은심연의 나락" }, { 717, "스톰윈드 지하감옥" }, { 721, "놈리건" }, { 491, "가시덩굴 우리" },
  { 796, "붉은십자군 수도원" }, { 722, "가시덩굴 구릉" }, { 1337, "울다만" }, { 1176, "줄파락" },
  { 2100, "마라우돈" }, { 1477, "아탈학카르 신전" }, { 1584, "검은바위 나락" }, { 1583, "검은바위 첨탑" },
  { 2557, "혈투의 전장" }, { 2017, "스트라솔름" }, { 2057, "스칼로맨스" },
}
-- 퀘스트 데이터가 던전 번호 대신 "던전 입구 지역" 번호를 쓰는 던전 (데이터 번호 -> 위 목록 번호)
-- 2026-11-21 확인: 아래 번호로는 KQG_DATA에 각각 6, 27, 29, 10, 10개 퀘스트가 있고, 위 목록 번호로는 0개.
local ZONE_ALIAS = {
  [1717] = 491,  -- 가시덩굴 우리
  [133] = 721,   -- 놈리건
  [1517] = 1337, -- 울다만
  [978] = 1176,  -- 줄파락
  [1417] = 1477, -- 아탈학카르 신전
}
-- (0.37.0) 퀘스트 시작 위치로만 쓰는 던전 번호 (IsDungeonZone 판정용, 권장 알림 목록에는 넣지 않음)
--   1585 = 검은바위 나락 안쪽 번호, 10022~10027 = 혈투의 전장 구역, 16xxx = Forever 던전 4곳
local START_ALIAS = {
  [1585] = 1584,
  [10022] = 2557, [10023] = 2557, [10024] = 2557, [10025] = 2557, [10026] = 2557, [10027] = 2557,
  [16544] = 16544, [16611] = 16611, [16732] = 16732, [16919] = 16919,
}
local PREP_RANGE = 4

local function AreaName(area, fallback)
  if C_Map and C_Map.GetAreaInfo then
    local ok, n = pcall(C_Map.GetAreaInfo, area)
    if ok and type(n) == "string" and n ~= "" then return n end
  end
  return fallback or ("지역 " .. tostring(area))
end

local function ZoneName(area)
  local map = KQG.UiMapOf and KQG.UiMapOf(area)
  if map and KQG.MapName then return KQG.MapName(map) end
  return AreaName(area)
end

local function CanEverTake(id)
  local r = Q[id]
  if not r then return false end
  if r[F.FLAGS] and math.floor(r[F.FLAGS]) % 2 == 1 then return false end -- 반복 퀘스트
  if (r[F.LVL] or 0) < 10 then return false end                               -- 이벤트성 저레벨 항목 제외
  if r.bl and KQG.Hidden and KQG.Hidden(id) then return false end -- (0.31.1) 받을 수 없음·닫힌 축제
  if not KQG.Bit(r[F.RACES], KQG.RaceBit()) then return false end
  if not KQG.Bit(r[F.CLASSES], KQG.ClassBit()) then return false end
  local s = r[F.START]
  if not s then return false end
  local fr = s[7]
  if fr and fr ~= "" and not string.find(fr, KQG.Faction(), 1, true) then return false end
  if r[F.EXCL] then
    for _, p in ipairs(r[F.EXCL]) do if KQG.IsDone(p) then return false end end
  end
  return true
end

local function UnmetPrereq(r)
  if NoPrereq(r) then return nil end -- (0.68.0) Questie가 소개 퀘스트로 바꾼 예전 선행 (게임 확인: 1198 없이 1200)
  if r[F.PREG] then
    for _, p in ipairs(r[F.PREG]) do if not KQG.IsDone(p) then return p end end
  end
  if r[F.PRES] then
    for _, p in ipairs(r[F.PRES]) do if KQG.IsDone(p) then return nil end end
    return r[F.PRES][1]
  end
  return nil
end

-- 던전 지역 -> 퀘스트 번호 목록 (한 번만 만든다)
local index
local function BuildIndex()
  index = {}
  for _, d in ipairs(DUNGEONS) do index[d[1]] = {} end
  for id, r in pairs(Q) do
    local z = r[F.ZONE]
    local list = index[ZONE_ALIAS[z] or z]
    if list then list[#list + 1] = id end
  end
end

-- 던전 하나의 상태
local function Evaluate(area)
  if not index then BuildIndex() end
  local quests, maxLvl, minLvl = {}, 0, 99
  for _, id in ipairs(index[area] or {}) do
    if CanEverTake(id) and not KQG.IsDone(id) then
      local r = Q[id]
      local st
      if KQG.InLog(id) then
        st = KQG.LogComplete(id) and "complete" or "accepted"
      else
        local pre = UnmetPrereq(r)
        st = pre and "locked" or "open"
        quests[#quests + 1] = { id = id, r = r, state = st, pre = pre }
        maxLvl = math.max(maxLvl, r[F.LVL] or 0)
        minLvl = math.min(minLvl, r[F.MIN] or 0)
        st = nil
      end
      if st then
        quests[#quests + 1] = { id = id, r = r, state = st }
        maxLvl = math.max(maxLvl, r[F.LVL] or 0)
        minLvl = math.min(minLvl, r[F.MIN] or 0)
      end
    end
  end
  if #quests == 0 then return nil end
  table.sort(quests, function(a, b)
    if (a.r[F.LVL] or 0) ~= (b.r[F.LVL] or 0) then return (a.r[F.LVL] or 0) < (b.r[F.LVL] or 0) end
    return a.id < b.id
  end)
  local have = 0
  for _, q in ipairs(quests) do if q.state ~= "open" and q.state ~= "locked" then have = have + 1 end end
  return { area = area, quests = quests, maxLvl = maxLvl, minLvl = minLvl, recommend = math.max(maxLvl - 1, minLvl), have = have }
end

---------------------------------------------------------------------------
-- 던전 퀘스트 창 (0.26.0)
--   (0.43.0) 새 모양: 너비 600. 왼쪽은 지금 가기 좋은 순(Fit: good·soon·low·past·done·off)과 색 점,
--     오른쪽은 머리 카드(상태 알약, 입장·권장·입구, [입구 길 안내], 진행 막대), 밑줄 필터 탭,
--     구역 제목(밖에서·안에서·확인 필요)으로 나눈 두 줄짜리 퀘스트 줄과 상태 알약. 줄 목록 자료(BuildRows의 text 배지)는 그대로이고 툴팁에 씁니다.
--   왼쪽: 던전 목록 (진영 문장, 이름, 입장 레벨, 내 퀘스트 완료/전체)
--   오른쪽: 고른 던전의 퀘스트
--     · (0.37.0) 맨 앞에 수락 위치 배지: [던전 외부] [던전 내부] [외부 연계] [내부 연계] [위치 확인 필요]
--       정렬은 외부 수락 → 내부 수락 → 확인 필요, 그 안에서 레벨 순. 오른쪽 위 [전체][외부][내부] 필터
--     · 던전 안에서 받는 퀘스트: [던전 내부] 퀘스트명
--     · 밖에서 받는 퀘스트: [던전 외부] NPC명 - 퀘스트명 - 지역 (좌표)
--     · 선행이 있는 퀘스트: [+] 배지 최종 퀘스트명 - 위치 → 펼치면 첫 단계부터 N_1, N_2 …
--     · 완료한 퀘스트는 가로줄과 "완료" 표시
--   좌표가 있는 줄을 누르면 그 NPC로 길 안내 (장비 추천과 같은 방식, 수락하면 자동 해제)
--   (0.46.0) 머리 카드 아래 준비 요약 줄(Readiness·ReadyText), 놓치기 쉬운 퀘스트 표시(Missable),
--     [보스별] 탭(BossList: DungeonBoss.lua의 보스 순서로 묶음), 끝낸 뒤 이어지는 퀘스트 구역(FollowRows, 전체 보기만),
--     받은 퀘스트는 제출 위치를 보여 주고 누르면 제출 NPC로 길 안내(SetForcedTurnIn)
-- 던전 목록·퀘스트 번호·레벨·진영은 DungeonData.lua(Dungeon Codex에서 변환)를 씁니다.
-- 퀘스트 이름·NPC·좌표·연계는 KQuestGuide 기본 데이터(Questie 기반)를 먼저 쓰고,
-- 거기 없는 퀘스트만 게임이 알려 주는 한글 제목, 그것도 없으면 Dungeon Codex의 영어 이름을 씁니다.
---------------------------------------------------------------------------
local FONT = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Regular.ttf"
local FONT_B = "Interface\\AddOns\\KQuestGuide\\fonts\\MaruBuri-Bold.ttf"

local DD = KQG.DungeonData or {}
local SRC_KQG = "KQuestGuide 기본 데이터 (Questie/QuestieDB 기반)"
local SRC_CODEX = "Dungeon Codex (영문 데이터)"
local SRC_LINE = "던전·레벨: Dungeon Codex · 추가 퀘스트·공격대·수락 위치: QuestieDB Forever · 이름·좌표: KQuestGuide 기본 데이터"

local C_TEXT = { 0.949, 0.933, 0.902 }
local C_MUTED = { 0.55, 0.51, 0.45 }
local C_ACCENT = { 0.72, 0.70, 0.66 }
local C_BG = { 0.078, 0.078, 0.090 }
-- (0.37.0) 수락 위치 배지: 그 던전 퀘스트를 실제로 받는 곳 기준 (DungeonData의 acc 칸)
local ACC = {
  E = { "[던전 외부]", { 0.30, 0.85, 0.45 } },
  I = { "[던전 내부]", { 1.00, 0.60, 0.20 } },
  EC = { "[외부 연계]", { 0.30, 0.72, 0.88 } },
  IC = { "[내부 연계]", { 0.72, 0.52, 0.96 } },
  U = { "[위치 확인 필요]", C_MUTED },
  N = { "[후속]", { 0.85, 0.78, 0.45 } }, -- (0.46.0) 던전 퀘스트를 끝낸 뒤 이어지는 퀘스트
  W = { "[검증 대기]", C_MUTED }, -- (0.68.0) 출처끼리 다르거나 받는 곳을 정할 수 없음: 안내하지 않음
}
local ACC_DESC = {
  E = "던전 밖에서 받습니다.", I = "던전 안에서 받습니다.",
  EC = "선행 퀘스트를 마친 뒤 던전 밖에서 받습니다.", IC = "선행 퀘스트를 마친 뒤 던전 안에서 받습니다.",
  U = "받는 곳을 자료로 확인하지 못했습니다.",
  N = "던전 퀘스트를 끝낸 뒤 이어지는 퀘스트입니다.",
  W = "자료끼리 맞지 않거나 받는 곳을 확인하지 못해 아직 안내하지 않습니다.",
}
local VS_TEXT = {
  ok = "확인됨 (Dungeon Codex와 QuestieDB Forever 모두 이 던전)",
  hi = "높은 신뢰도 (QuestieDB Forever 자료)",
  chk = "추가 확인 필요",
}
-- (0.68.0) 분류·검증 툴팁 글 (DungeonQuest.lua 칸 뜻)
local CLS_TEXT = { A = "미리 받아 가는 퀘스트", B = "던전 안에서 받는 퀘스트", C = "밖에서 앞 단계를 받아야 안에서 이어지는 퀘스트",
  D = "던전 퀘스트 아님(연계 앞뒤 단계)", ["?"] = "받는 곳 확인 못 함", X = "자료 없음" }
local GRADE_TEXT = { V = "확인됨(독립된 출처끼리 일치)", P = "QuestieDB와 Dungeon Codex 일치", U = "한 출처(QuestieDB)뿐", C = "출처끼리 다름" }
local SRC_NAME = { q = "QuestieDB Forever", c = "Dungeon Codex", w = "wowf.io 대조", g = "게임 확인" }
-- (0.69.0) 탭: 내 진영 · 상대 진영(보기만) · 보스별. 예전 [외부][내부] 저장값은 "all"로 봄
local FILTERS = { { "mine", "내 진영" }, { "other", "상대 진영" }, { "boss", "보스별" } }
-- (0.46.0) 던전 퀘스트 ↔ 보스 (DungeonBoss.lua: QuestieDB 퀘스트 목표·아이템 드롭을 보스 NPC 번호로 맞춘 자료)
local DBOSS = KQG.DungeonBoss or {}
local BOSS_HOW = { k = "처치", i = "보스가 떨어뜨리는 아이템", s = "보스가 떨어뜨리는 시작 아이템" }
-- 공격대·Forever 던전 이름 (게임이 이름을 알려 주지 않을 때만 씀)
local EXTRA_NAMES = {
  [1977] = "줄구룹", [2717] = "화산 심장부", [2159] = "오닉시아의 둥지", [2677] = "검은날개 둥지",
  [3429] = "안퀴라즈 폐허", [3428] = "안퀴라즈 사원", [3456] = "낙스라마스",
}
local ICON_A = "Interface\\FriendsFrame\\PlusManz-Alliance"
local ICON_H = "Interface\\FriendsFrame\\PlusManz-Horde"

local function SetF(fs, size, bold)
  if not pcall(fs.SetFont, fs, bold and FONT_B or FONT, size or 12, "") then fs:SetFontObject(GameFontHighlight) end
  return fs
end
local function Solid(tex, r, g, b, a)
  if tex.SetColorTexture then tex:SetColorTexture(r, g, b, a or 1)
  else tex:SetTexture("Interface\\Buttons\\WHITE8X8") tex:SetVertexColor(r, g, b, a or 1) end
end
local function Hex(c) return string.format("|cff%02x%02x%02x", math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255)) end
local function Shown(obj, on) if on then obj:Show() else obj:Hide() end end
local function IsDungeonZoneAny(a) return KQG.IsDungeonZone and KQG.IsDungeonZone(a) or false end

-- Dungeon Codex 퀘스트를 번호로 찾기 (선행 퀘스트 이름용)
local codexQ = {}
for _, d in ipairs(DD) do
  for _, cq in ipairs(d.q or {}) do codexQ[cq.id] = codexQ[cq.id] or cq end
end
local areaName = {}
for _, d in ipairs(DUNGEONS) do areaName[d[1]] = d[2] end
for a, n in pairs(EXTRA_NAMES) do areaName[a] = areaName[a] or n end

local function DName(d)
  local name
  if d.inst and not d.up and GetRealZoneText then
    local ok, n = pcall(GetRealZoneText, d.inst)
    if ok and type(n) == "string" and n ~= "" then name = n end
  end
  if not name and d.area then name = AreaName(d.area, areaName[d.area]) end
  name = name or d.name or d.key
  if d.wing then name = name .. " - " .. d.wing end
  return name
end

local function MyFaction() return KQG.Faction() == "H" and "h" or "a" end

-- 던전 퀘스트를 받을 수 있는 진영: "A", "H", "AH" 또는 nil (Dungeon Codex의 진영 칸)
local function DungeonFaction(d)
  local a, h = false, false
  for _, cq in ipairs(d.q or {}) do
    -- (0.68.0) 분류 자료가 있으면 그 진영(f), 빠진 줄(D)은 세지 않음
    local e = Cls(d, cq.id)
    local side = cq.side
    if e and e.f then side = (e.f ~= "b") and e.f or nil end
    if not IsDrop(e) then
      if side ~= "h" then a = true end
      if side ~= "a" then h = true end
    end
  end
  if a and h then return "AH" elseif a then return "A" elseif h then return "H" end
  return nil
end

-- 내 종족/직업/진영 조건만 보는 검사 (레벨 제외)
local function MineOK(id)
  local r = Q[id]
  if not r then return false end
  if not KQG.Bit(r[F.RACES], KQG.RaceBit()) then return false end
  if not KQG.Bit(r[F.CLASSES], KQG.ClassBit()) then return false end
  local s = r[F.START]
  local fr = s and s[7]
  if fr and fr ~= "" and not string.find(fr, KQG.Faction(), 1, true) then return false end
  return true
end

-- 내가 받을 수 있는 던전 퀘스트인지 (진영 → KQuestGuide 데이터가 있으면 종족·직업·진영)
--   (0.69.0) fac에 상대 진영("a"|"h")을 주면 보기 전용: 진영·직업만 보고 종족은 보지 않음
local function Mine(cq, e, fac)
  if cq.vs == "no" then return false end -- (0.37.0) Forever에서 받을 수 없는 퀘스트
  local me = fac or MyFaction()
  if e and e.f then
    if e.f ~= "b" and e.f ~= me then return false end -- (0.68.0) 분류 자료의 진영 하나
  elseif cq.side and cq.side ~= me then return false end
  local r = Q[cq.id]
  if r and r.bl and KQG.Hidden and KQG.Hidden(cq.id) then return false end
  if r and me ~= MyFaction() then
    if not KQG.Bit(r[F.CLASSES], KQG.ClassBit()) then return false end
    local s = r[F.START]
    local fr = s and s[7]
    return not (fr and fr ~= "" and not string.find(fr, me == "h" and "H" or "A", 1, true))
  end
  if r then return MineOK(cq.id) end
  return true
end

-- 선행 퀘스트 하나 고르기: 모두 필요(PREG)는 첫 번째, 하나만 필요(PRES)는 완료한 것 → 내가 받을 수 있는 것
local function PickPrereq(r, fac)
  if r[F.PREG] then
    for _, p in ipairs(r[F.PREG]) do if Q[p] then return p end end
  end
  if r[F.PRES] then
    -- (0.69.0) 상대 진영 보기(fac): 내 완료·종족 대신 그 진영이 받는 선행(시작 진영 칸이 비었거나 그 진영)
    if fac then
      local L = fac == "h" and "H" or "A"
      for _, p in ipairs(r[F.PRES]) do
        local s = Q[p] and Q[p][F.START]
        local fr = s and s[7]
        if Q[p] and not (fr and fr ~= "" and not string.find(fr, L, 1, true)) then return p end
      end
      return nil
    end
    for _, p in ipairs(r[F.PRES]) do if Q[p] and KQG.IsDone(p) then return p end end
    for _, p in ipairs(r[F.PRES]) do if Q[p] and MineOK(p) then return p end end
  end
  return nil
end

-- 첫 단계부터 이 퀘스트까지의 연계 (최대 15단계). (0.69.0) fac = 상대 진영 보기
local function ChainTo(id, fac)
  local list, seen, cur = { id }, { [id] = true }, id
  for _ = 1, 15 do
    if Q[cur] and NoPrereq(Q[cur]) then break end -- (0.68.0) 소개 퀘스트는 연계 단계로 묶지 않음
    local p = Q[cur] and PickPrereq(Q[cur], fac)
    if not p then
      local cq = not Q[cur] and codexQ[cur]
      p = cq and cq.pre and cq.pre[1]
    end
    if not p or seen[p] then break end
    seen[p] = true
    table.insert(list, 1, p)
    cur = p
  end
  return list
end

local function QState(id)
  if KQG.IsDone(id) then return "done" end
  if KQG.InLog(id) then return KQG.LogComplete(id) and "complete" or "accepted" end
  return "none"
end

local function Coord(s)
  if s and s[4] and s[4] >= 0 then return string.format("(%.0f, %.0f)", s[4], s[5] or 0) end
  return ""
end

-- 게임이 알려 주는 퀘스트 제목 (한 번도 보지 않은 퀘스트는 없을 수 있음)
local function GameTitle(id)
  if C_QuestLog and C_QuestLog.GetTitleForQuestID then
    local ok, t = pcall(C_QuestLog.GetTitleForQuestID, id)
    if ok and type(t) == "string" and t ~= "" then return t end
  end
  return nil
end

local function QTitle(id)
  local r = Q[id]
  if r and r[F.NAME] then return r[F.NAME] end
  local cq = codexQ[id]
  return GameTitle(id) or (cq and cq.t) or ("퀘스트 #" .. id)
end

local function ItemName(item)
  local fn = (C_Item and C_Item.GetItemNameByID) or GetItemInfo
  if fn then
    local ok, n = pcall(fn, item)
    if ok and type(n) == "string" then return n end
  end
  return "시작 아이템"
end

-- 한 줄 글: 받는 곳 형식
local function StartText(id)
  local r = Q[id]
  if r then
    local name = r[F.NAME] or ("#" .. id)
    local s = r[F.START]
    if not s then return name .. " - 받는 곳 정보 없음" end
    if s[3] and IsDungeonZoneAny(s[3]) then return name end -- (0.37.0) 안/밖은 배지가 알려 줌
    if s[1] == "i" then return "아이템「" .. (s[6] or "?") .. "」 - " .. name end
    local where = s[3] and ZoneName(s[3]) or ""
    return (s[6] or "?") .. " - " .. name .. " - " .. where .. " " .. Coord(s)
  end
  local cq = codexQ[id]
  local name = QTitle(id)
  if not cq then return name end
  if cq.item then return "아이템「" .. ItemName(cq.item) .. "」 - " .. name end
  if not cq.zm then return name end
  return (cq.g or "?") .. " - " .. name .. " - " .. (KQG.MapName and KQG.MapName(cq.zm) or "")
end

-- (0.37.0) 수락 위치: "E" | "I" | "EC" | "IC" | "U"
--   DungeonData의 acc 칸(QuestieDB Forever로 계산)을 먼저 쓰고, 없으면 KQG 시작 위치로 판정합니다.
local function AccOf(id, cq, e)
  cq = cq or codexQ[id]
  local r = Q[id]
  -- (0.68.0) 분류 자료: A 밖에서(선행 있으면 EC) · B 안에서(선행 있으면 IC) · C 밖 선행 뒤 안에서(IC)
  if e and (e.c == "A" or e.c == "B" or e.c == "C") then
    if e.c == "C" then return "IC" end
    local pre = not (r and NoPrereq(r)) and ((r and (r[F.PREG] or r[F.PRES])) or (not r and cq and cq.pre and #cq.pre > 0))
    return (e.c == "A" and "E" or "I") .. (pre and "C" or "")
  end
  if cq and cq.acc and ACC[cq.acc] then return cq.acc end
  local base = "U"
  local s = r and r[F.START]
  if s then
    if s[3] and IsDungeonZoneAny(s[3]) then base = "I"
    elseif s[1] ~= "i" then base = "E" end
  end
  if base == "U" then return "U" end
  local chain = (r and (r[F.PREG] or r[F.PRES])) or (cq and cq.pre and #cq.pre > 0)
  return chain and (base .. "C") or base
end
local function AccBadge(acc)
  local a = ACC[acc] or ACC.U
  return Hex(a[2]) .. a[1] .. "|r"
end
local ACC_ORDER = { E = 1, EC = 1, I = 2, IC = 2, U = 3, W = 3, N = 4 }
-- (0.69.0) 화면 구역: 1 미리 받기 · 2 던전 안에서 받기 · 3 앞 단계 받고 안에서 이어짐 · 4 검증 대기 · 5 끝낸 뒤 이어지는 퀘스트
--   분류 자료(A·B·C)가 있으면 그것으로, 없으면 수락 위치(E·EC → 1, I → 2, IC → 3), 받는 곳 모름(U)·검증 대기(W)는 4
local function SecOf(acc, e)
  if acc == "W" or acc == "U" then return 4 end
  if acc == "N" then return 5 end
  if e and e.c == "A" then return 1 elseif e and e.c == "B" then return 2 elseif e and e.c == "C" then return 3 end
  if acc == "I" then return 2 elseif acc == "IC" then return 3 end
  return 1
end
local function PassFilter(acc, filter)
  if filter == "ext" then return acc == "E" or acc == "EC" end
  if filter == "int" then return acc == "I" or acc == "IC" end
  return true
end

-- 연계 머리줄의 위치
local function WhereText(id)
  local r = Q[id]
  if r then
    local s = r[F.START]
    if not s then return "" end
    if s[3] and IsDungeonZoneAny(s[3]) then return "" end -- (0.37.0) 배지가 알려 줌
    return (s[3] and ZoneName(s[3]) or "") .. " " .. Coord(s)
  end
  local cq = codexQ[id]
  if not cq then return "" end
  if cq.item then return "아이템으로 시작" end
  if not cq.zm then return "" end
  return KQG.MapName and KQG.MapName(cq.zm) or ""
end

-- 고른 던전의 줄 목록 만들기
local expanded = {}
-- filter: nil/"all" 전체, "ext" 외부 수락(E·EC), "int" 내부 수락(I·IC). 완료/전체 수는 거르기 전 기준
-- (0.69.0) fac: 상대 진영("a"|"h")을 주면 보기 전용 줄(view = true, 상태 "none", 완료 수 0). 없으면 내 진영
local function BuildRows(d, filter, fac)
  if fac == MyFaction() then fac = nil end
  local mine, here, cls = {}, {}, {}
  for _, cq in ipairs(d.q or {}) do
    local e = Cls(d, cq.id)
    -- (0.68.0) D(연계 앞뒤 단계·소개·반복·Forever 불가)는 줄로 만들지 않음
    if not IsDrop(e) and Mine(cq, e, fac) and not here[cq.id] then
      mine[#mine + 1] = cq.id
      here[cq.id] = cq
      cls[cq.id] = e
    end
  end
  local acc, sec = {}, {}
  for _, id in ipairs(mine) do
    acc[id] = IsWait(cls[id]) and "W" or AccOf(id, here[id], cls[id])
    sec[id] = SecOf(acc[id], cls[id])
  end
  -- (0.37.0) 외부 수락 → 내부 수락 → 위치 확인 필요, 같은 묶음 안에서는 레벨 낮은 순 ((0.69.0) 화면 구역 순)
  table.sort(mine, function(a, b)
    local ga, gb = sec[a], sec[b]
    if ga ~= gb then return ga < gb end
    local la = (Q[a] and Q[a][F.LVL]) or (codexQ[a] and codexQ[a].lv) or 0
    local lb = (Q[b] and Q[b][F.LVL]) or (codexQ[b] and codexQ[b].lv) or 0
    if la ~= lb then return la < lb end
    return a < b
  end)
  -- 다른 던전 퀘스트의 연계 단계로 이미 들어가는 퀘스트는 따로 보여 주지 않음
  local chains, inner = {}, {}
  for _, id in ipairs(mine) do
    local ch = acc[id] == "W" and { id } or ChainTo(id, fac) -- (0.68.0) 검증 대기 줄은 다른 줄을 묶지 않음
    chains[id] = ch
    for i = 1, #ch - 1 do inner[ch[i]] = true end
  end
  local rows, n, done, total = {}, 0, 0, 0
  local count = { ext = 0, int = 0 }
  for _, id in ipairs(mine) do
    if not inner[id] then
      local a = acc[id]
      local st = fac and "none" or QState(id)
      if a ~= "W" then -- (0.68.0) 검증 대기는 완료/전체 수에 넣지 않음
        total = total + 1
        if st == "done" then done = done + 1 end
      end
      if a == "E" or a == "EC" then count.ext = count.ext + 1 elseif a == "I" or a == "IC" then count.int = count.int + 1 end
      if PassFilter(a, filter) then
        n = n + 1
        local ch = chains[id]
        if #ch == 1 then
          rows[#rows + 1] = { num = n .. ".", id = id, acc = a, sec = sec[id], view = fac, cq = here[id], cls = cls[id], text = AccBadge(a) .. " " .. StartText(id), state = st }
        else
          local cnt = 0
          if not fac then for _, c in ipairs(ch) do if KQG.IsDone(c) then cnt = cnt + 1 end end end
          local where = WhereText(id)
          rows[#rows + 1] = { num = n .. ".", id = id, chain = ch, header = true, acc = a, sec = sec[id], view = fac, cq = here[id], cls = cls[id],
            text = AccBadge(a) .. " " .. QTitle(id) .. (where ~= "" and (" - " .. where) or ""),
            state = st, progress = st ~= "done" and string.format("%d/%d", cnt, #ch) or nil }
          if expanded[d.key .. ":" .. id] then
            for i, c in ipairs(ch) do
              local ca = AccOf(c, here[c], Cls(d, c))
              rows[#rows + 1] = { num = n .. "_" .. i, id = c, acc = ca, cq = here[c], text = AccBadge(ca) .. " " .. StartText(c), state = fac and "none" or QState(c), child = true, view = fac }
            end
          end
        end
      end
    end
  end
  return rows, done, total, count
end

-- (0.46.0) 이 던전 퀘스트와 연결된 보스: { { i = 보스 순번, name, how = "k"|"i"|"s" }, ... } 또는 nil
local function BossesOf(d, id)
  local e = d and DBOSS[d.key]
  local ls = e and e.q and e.q[id]
  if not ls then return nil end
  local out = {}
  for _, l in ipairs(ls) do
    local b = e.b[l[1]]
    if b then out[#out + 1] = { i = l[1], name = b[2], how = l[2] } end
  end
  return #out > 0 and out or nil
end
-- 줄(연계면 마지막 퀘스트 먼저, 그다음 앞 단계)과 연결된 첫 보스
local function RowBosses(d, it)
  local bs = BossesOf(d, it.id)
  if bs then return bs end
  for _, c in ipairs(it.chain or {}) do
    bs = BossesOf(d, c)
    if bs then return bs end
  end
  return nil
end

-- (0.94.0) 보스가 떨어뜨리는 아이템으로 시작하는 줄이면 그 시작 아이템 이름(모르면 "보스 드롭"), 아니면 nil.
--   인스턴스 안에서는 이름표 아이콘이 쉬므로(GUID 비밀값) [보스별] 보기가 이 표시로 안내합니다. 받았거나 끝낸 줄은 nil.
local function StarterOf(d, it)
  if it.child or it.follow or it.view or it.state ~= "none" then return nil end
  for _, b in ipairs(BossesOf(d, it.id) or {}) do
    if b.how == "s" then
      local s = Q[it.id] and Q[it.id][F.START]
      return s and s[1] == "i" and type(s[6]) == "string" and s[6] ~= "" and s[6] or "보스 드롭"
    end
  end
  return nil
end
-- 둘째 줄 앞머리 "시작 아이템 「이름」" ([보스별] 보기에서만: BossList가 it.starter를 채움)
local function StarterText(it) return it.starter and ("시작 아이템 「" .. it.starter .. "」") or nil end

-- (0.46.0) 이 퀘스트를 끝내면 열리는 퀘스트 (다음 칸·선행 칸을 거꾸로 본 표, 처음 부를 때 한 번 만듦)
local follow
local function FollowersOf(id)
  if not follow then
    follow = {}
    local function add(a, b)
      if a == b then return end
      local t = follow[a]
      if not t then t = {} follow[a] = t end
      t[#t + 1] = b
    end
    for qid, r in pairs(Q) do
      if type(r[F.NEXT]) == "number" then add(qid, r[F.NEXT]) end
      for _, p in ipairs(r[F.PREG] or {}) do add(p, qid) end
      for _, p in ipairs(r[F.PRES] or {}) do add(p, qid) end
    end
  end
  return follow[id]
end

-- (0.46.0) 끝낸 뒤 이어지는 퀘스트 줄: 던전 퀘스트(연계 머리줄이면 마지막 퀘스트)의 후속 중
--   이 던전 퀘스트가 아니고, 내가 받을 수 있고, 아직 끝내지 않은 것. BuildRows 결과에는 넣지 않습니다.
local function FollowRows(d, rows)
  local here, out, seen = {}, {}, {}
  -- (0.68.0) 빠진 줄(D: 던전 밖 후속 등)은 "끝낸 뒤 이어지는 퀘스트"에 나올 수 있게 둠
  for _, cq in ipairs(d.q or {}) do if not IsDrop(Cls(d, cq.id)) then here[cq.id] = true end end
  for _, it in ipairs(rows) do
    if not it.child then
      for _, f in ipairs(FollowersOf(it.id) or {}) do
        if not here[f] and not seen[f] and CanEverTake(f) and not KQG.IsDone(f) then
          seen[f] = true
          out[#out + 1] = { num = "", id = f, acc = "N", after = it.id, follow = true, state = QState(f),
            text = AccBadge("N") .. " " .. StartText(f) }
        end
      end
    end
  end
  table.sort(out, function(a, b)
    local la, lb = Q[a.id][F.LVL] or 0, Q[b.id][F.LVL] or 0
    if la ~= lb then return la < lb end
    return a.id < b.id
  end)
  return out
end

-- (0.46.0) 놓치기 쉬운 퀘스트: 이유 글 또는 nil. 아직 받지 않은 던전 퀘스트 줄만 봅니다.
--   보스가 떨어뜨리는 시작 아이템 > 아이템으로 시작 > 안쪽 연계(IC)인데 선행을 아직 끝내지 않음
local function Missable(it, d)
  if it.child or it.follow or it.state ~= "none" or it.acc == "W" or it.view then return nil end
  local id = it.id
  local r, cq = Q[id], it.cq or codexQ[id]
  for _, b in ipairs(BossesOf(d, id) or {}) do
    if b.how == "s" then return "「" .. b.name .. "」에게서 떨어지는 아이템으로 시작합니다. 줍지 않으면 받을 수 없습니다." end
  end
  local s = r and r[F.START]
  if (s and s[1] == "i") or (not r and cq and cq.item) then
    return "아이템으로 시작합니다. 그 아이템을 먼저 구해야 받을 수 있습니다."
  end
  -- 밖에서 하는 연계(EC)의 선행 지역은 툴팁의 "선행 퀘스트 시작 지역" 줄과 준비 요약의 "선행 필요"로 알립니다
  --   (2026-11-29 실제 자료: 검은바위 나락은 16개 중 9개가 다른 지역 선행이라 표시가 너무 많아짐)
  if it.acc == "IC" and r and UnmetPrereq(r) then return "선행 퀘스트를 먼저 끝내야 던전 안에서 받을 수 있습니다." end
  return nil
end

-- (0.46.0) 준비 요약 (거르기 전 줄 기준, 끝낸 퀘스트 제외)
--   out 밖에서 지금 받을 것 · pre 선행 필요 · low 레벨 부족 · inside 안에서 받을 것 · have 받음 · miss 놓치기 쉬움
local function Readiness(d, rows, level)
  local c = { out = 0, pre = 0, low = 0, inside = 0, have = 0, miss = 0 }
  for _, it in ipairs(rows) do
    if not it.child and it.state ~= "done" and it.acc ~= "W" then
      if it.state == "accepted" or it.state == "complete" then c.have = c.have + 1
      else
        local r = Q[it.id]
        local mn = (r and r[F.MIN]) or (it.cq and it.cq.min) or 0
        local a = it.acc
        if mn > level then c.low = c.low + 1
        elseif r and UnmetPrereq(r) then c.pre = c.pre + 1
        elseif a == "I" or a == "IC" then c.inside = c.inside + 1
        elseif a == "E" or a == "EC" then c.out = c.out + 1 end
        if Missable(it, d) then c.miss = c.miss + 1 end
      end
    end
  end
  return c
end
-- 준비가 끝났는지(밖에서 받을 것·선행 필요가 없음)와 요약 글
local function ReadyText(c)
  local parts = {}
  if c.out > 0 then parts[#parts + 1] = "밖에서 받을 것 " .. c.out end
  if c.pre > 0 then parts[#parts + 1] = "선행 필요 " .. c.pre end
  if c.low > 0 then parts[#parts + 1] = "레벨 부족 " .. c.low end
  if c.inside > 0 then parts[#parts + 1] = "안에서 받을 것 " .. c.inside end
  if c.miss > 0 then parts[#parts + 1] = "놓치기 쉬움 " .. c.miss end
  local ready = c.out == 0 and c.pre == 0
  return ready, (ready and "준비 끝" or "준비") .. (#parts > 0 and (" · " .. table.concat(parts, " · ")) or "")
end

-- (0.47.0) 장비 평가: Gear.lua의 KQG.GearJudge(추천 장비와 같은 기준: 전리품 도우미 평가 → 없으면 자체 점수)
--   결과는 장비·레벨·특성이 바뀔 때까지 기억(judged). 읽는 중인 아이템은 기억하지 않고 judgePending에 셈
local judged, judgePending = {}, 0
local function JudgeItem(id)
  local c = judged[id]
  if c ~= nil then return c or nil end
  if not KQG.GearJudge then return nil end
  local ok, e, why = pcall(KQG.GearJudge, id)
  if ok and not e and why == "loading" then judgePending = judgePending + 1 return nil end
  judged[id] = (ok and e) or false
  return judged[id] or nil
end
local function ItemLabel(id)
  local fn = (C_Item and C_Item.GetItemNameByID) or GetItemInfo
  local ok, n = pcall(fn, id)
  if ok and type(n) == "string" and n ~= "" then return n end
  return "아이템 #" .. id
end
local function GradeText(e) return string.format("%s %+.1f", e.grade or "?", e.diff or 0) end

-- 퀘스트 보상 중 내가 낄 수 있는 장비 평가 (점수 차 큰 순). 좋은 것(good)만 추천으로 봄
local function Rewards(id)
  local out = {}
  local rew = rawget(_G, "KQG_REW")
  for _, row in ipairs(rew and rew[id] or {}) do
    local e = JudgeItem(row[1])
    if e then out[#out + 1] = e end
  end
  table.sort(out, function(a, b) return a.diff > b.diff end)
  return out
end
local function BestReward(id)
  local e = Rewards(id)[1]
  return e and e.good and e or nil
end

-- 보스 드롭 평가: [보스 NPC 번호] = { name, list = { { e, chance }, ... } (점수 차 큰 순) }
--   드롭 자료는 LootAssist(LootAssistAPI.DungeonBosses)에만 있으므로 없으면 nil
local function DropsByNpc(d)
  local api = rawget(_G, "LootAssistAPI")
  if type(api) ~= "table" or type(api.DungeonBosses) ~= "function" then return nil end
  local ok, info = pcall(api.DungeonBosses, d.key)
  if not ok or type(info) ~= "table" then return nil end
  local out = {}
  for _, b in ipairs(info.bosses or {}) do
    local list = {}
    for _, item in ipairs(b.items or {}) do
      local e = JudgeItem(item)
      if e then list[#list + 1] = { e = e, chance = b.drops and b.drops[item] } end
    end
    table.sort(list, function(x, y) return x.e.diff > y.e.diff end)
    out[b.npc] = { name = b.ko or b.name, list = list }
  end
  return out
end
local function GoodCount(list)
  local n = 0
  for _, x in ipairs(list or {}) do if x.e.good then n = n + 1 end end
  return n
end

-- 칸별 비교: 이 던전 퀘스트 보상 중 가장 좋은 것 / 보스 드롭 중 가장 좋은 것 / 지금 장비 점수 (추천이 있는 칸만)
local function SlotCompare(d, rows)
  local slots, order = {}, {}
  local function put(kind, e, src)
    if not e.good then return end
    local s = slots[e.slot]
    if not s then s = { slot = e.slot, eq = e.eq } slots[e.slot] = s order[#order + 1] = s end
    if not s[kind] or e.diff > s[kind].e.diff then s[kind] = { e = e, src = src } end
  end
  for _, it in ipairs(rows) do
    if not it.child and it.state ~= "done" then
      for _, e in ipairs(Rewards(it.id)) do put("q", e, QTitle(it.id)) end
    end
  end
  -- (0.48.0) 드롭 기대값 = 추천 드롭마다 (점수 차 × 떨어질 확률) 합 (확률 자료가 있는 것만)
  local ev, evn = 0, 0
  for _, b in pairs(DropsByNpc(d) or {}) do
    for _, x in ipairs(b.list) do
      put("b", x.e, b.name .. (x.chance and string.format(", %.0f%%", x.chance) or ""))
      if x.e.good and x.chance then ev = ev + x.e.diff * x.chance / 100 evn = evn + 1 end
    end
  end
  local function best(s) return math.max(s.q and s.q.e.diff or 0, s.b and s.b.e.diff or 0) end
  table.sort(order, function(a, b) return best(a) > best(b) end)
  local nq, nb = 0, 0
  for _, s in ipairs(order) do
    if s.q then nq = nq + 1 end
    if s.b then nb = nb + 1 end
  end
  return order, nq, nb, ev, evn
end

local win
local S = KQG.Skin
local list, offset, offL, sel = {}, 0, 0, nil
-- (0.69.0) 창을 닫으면 처음으로: other 상대 진영 탭(보기만), wait 검증 대기 구역 펼침. 저장하지 않음
local view = { other = false, wait = false }
local FAC_NAME = { a = "얼라이언스", h = "호드" }
local FAC_INK = { a = { 0.35, 0.60, 1.00 }, h = { 0.90, 0.32, 0.30 } } -- 진영 탭 밑줄에만 씀
local order = {} -- (0.43.0) 왼쪽 목록 순서: 지금 가기 좋은 던전부터
-- (0.43.0) 새 모양: 너비 600, 왼쪽 목록 190
local W, H, LEFT_W = 600, 540, 190
local LROWS, ROW_H = 17, 22
local LIST_TOP, LIST_BOTTOM = -164, -488 -- 오른쪽 퀘스트 목록 자리 (창 위에서). (0.46.0) 준비 요약 줄 때문에 -150에서 내림
-- (0.78.0) 통합 창(모험 › 던전) 안 넓은 배치: 배율 0.9로 줄여 왼쪽에 두지 않고 페이지 전체에 폄(AGENTS.md 0절).
--   오른쪽 퀘스트 카드는 페이지 폭, 목록 아래 끝은 창 높이 기준, 왼쪽 던전 줄은 15줄(범례가 아래 안내 글과 겹치지 않게)
local DW = { on = false, lrows = LROWS }
local function ListBottom()
  if DW.on and win and win.GetHeight then
    local h = tonumber(win:GetHeight()) or 0
    if h > 200 then return -(h - 52) end
  end
  return LIST_BOTTOM
end
local function RightW()
  local w = DW.on and win and win.GetWidth and tonumber(win:GetWidth()) or 0
  return (w > W and w or W) - LEFT_W
end
local QROW_H, SEC_H, POOL = 34, 22, 16

-- (0.37.0) 수락 위치 필터: "all" | "ext" | "int" | (0.46.0) "boss" 보스별 (저장 칸 dungeonFilter, 없으면 전체)
local function CurFilter()
  local db_ = db()
  local f = db_ and db_.dungeonFilter
  if f == "boss" then return f end -- (0.69.0) 예전 "ext"·"int"는 탭이 없어져 전체로 봄 (저장값은 그대로 둠)
  return "all"
end

local function SelD()
  for _, d in ipairs(DD) do if d.key == sel then return d end end
  return DD[1]
end

local function SetForcedTo(id)
  local r = Q[id]
  local s = r and r[F.START]
  if not s or s[1] == "i" or not s[4] or s[4] < 0 then return false end
  local map = KQG.UiMapOf and KQG.UiMapOf(s[3])
  if not map or not KQG.SetForced then return false end
  KQG.SetForced({ kind = "accept", key = "dgq" .. id, loc = s, map = map, quests = { id }, label = "[던전 퀘스트] " .. (r[F.NAME] or "") })
  Print("안내 시작: " .. (s[6] or "?") .. " - " .. (r[F.NAME] or "") .. " " .. Coord(s) .. ", " .. ZoneName(s[3]))
  return true
end

-- (0.46.0) 받은 퀘스트는 제출 NPC로 길 안내 (kind "turnin": 퀘스트를 끝내면 저절로 해제)
local function SetForcedTurnIn(id)
  local r = Q[id]
  local s = r and r[F.END]
  if not s or not s[3] or not s[4] or s[4] < 0 then return false end
  local map = KQG.UiMapOf and KQG.UiMapOf(s[3])
  if not map or not KQG.SetForced then return false end
  KQG.SetForced({ kind = "turnin", key = "dgt" .. id, loc = s, map = map, quests = { id }, label = "[던전 퀘스트 제출] " .. (r[F.NAME] or "") })
  Print("제출 안내 시작: " .. (s[6] or "?") .. " - " .. (r[F.NAME] or "") .. " " .. Coord(s) .. ", " .. ZoneName(s[3]))
  return true
end

-- (0.46.0) 제출 위치 글: "NPC · 지역 (좌표)" 또는 "NPC · 던전 안", 정보가 없으면 nil
local function TurnInText(id)
  local r = Q[id]
  local s = r and r[F.END]
  if not s then return nil end
  if s[3] and IsDungeonZoneAny(s[3]) then return (s[6] or "?") .. " · 던전 안" end
  if not s[3] then return s[6] end
  return (s[6] or "?") .. " · " .. ZoneName(s[3]) .. " " .. Coord(s)
end

-- (0.43.0) 던전 입구로 길 안내 (DungeonData의 ent 칸: 지도 번호, x, y). 다시 누르면 취소
local function EntKey(d) return "dgent" .. tostring(d.key) end
local function EntGuided(d)
  local fo = KQG.GetForced and KQG.GetForced()
  return fo ~= nil and fo.key == EntKey(d)
end
local function GuideEntrance(d)
  if not (d and d.ent and KQG.SetForced) then return false end
  if EntGuided(d) then
    KQG.SetForced(nil)
    Print("입구 안내를 껐습니다: " .. DName(d))
    return true
  end
  local e = d.ent
  KQG.SetForced({ kind = "travel", key = EntKey(d), loc = { "n", 0, nil, e[2], e[3], DName(d) .. " 입구" }, map = e[1],
    quests = {}, label = "[던전 입구] " .. DName(d) })
  Print(string.format("입구 안내 시작: %s (%.0f, %.0f, %s)", DName(d), e[2], e[3], KQG.MapName and KQG.MapName(e[1]) or "?"))
  return true
end

-- (0.43.0) 지금 이 던전에 가기 좋은지: "good" | "soon" | "low" | "past" | "done" | "off"
--   권장 레벨은 Evaluate(가장 높은 퀘스트 레벨 - 1)를 먼저 쓰고, 없으면 Dungeon Codex 권장 레벨 가운데 값
local FIT_INK = { good = S.INK.good, soon = S.INK.warn, low = S.INK.bad, past = S.INK.off, done = S.INK.off, off = S.INK.off }
local FIT_RANK = { good = 1, soon = 2, low = 3, past = 4, done = 5, off = 6 }
local function Fit(d, level)
  local _, dn, tt, cnt = BuildRows(d)
  local e = d.area and not d.wing and Evaluate(d.area) or nil
  local rec = (e and e.recommend) or (d.lv and d.lv[2] and d.lv[2] > 0 and d.lv[2]) or nil
  local cls
  if d.up then cls = "off"
  elseif tt > 0 and dn >= tt then cls = "done"
  elseif tt == 0 or not rec then cls = "off"
  elseif d.lv and d.lv[3] and d.lv[3] > 0 and level > d.lv[3] + 2 then cls = "past"
  elseif level >= rec then cls = "good"
  elseif level >= rec - PREP_RANGE then cls = "soon"
  else cls = "low" end
  return cls, rec, dn, tt, cnt
end
local function FitText(d, cls, rec, tt)
  if cls == "good" then return "지금 가기 좋음" end
  if cls == "soon" then return string.format("%d레벨부터 · 지금은 미리 받기", rec) end
  if cls == "low" then return string.format("%d레벨부터 권장", rec) end
  if cls == "past" then return "레벨 지남" end
  if cls == "done" then return "모두 완료" end
  if d.up then return "개방 예정" end
  if tt == 0 then return "받을 퀘스트 없음" end
  return "레벨 정보 없음"
end

local function BuildOrder(level)
  order = {}
  local info = {}
  for i, d in ipairs(DD) do
    local cls, _, dn, tt = Fit(d, level)
    info[d] = { cls = cls, i = i }
    order[#order + 1] = { d = d, cls = cls, dn = dn, tt = tt }
  end
  table.sort(order, function(a, b)
    local ra, rb = FIT_RANK[a.cls] or 9, FIT_RANK[b.cls] or 9
    if ra ~= rb then return ra < rb end
    local la, lb = (a.d.lv and a.d.lv[1]) or 0, (b.d.lv and b.d.lv[1]) or 0
    if la ~= lb then return la < lb end
    return info[a.d].i < info[b.d].i
  end)
end

-- (0.43.0) 상태 알약 (완료·제출 가능·받음, 선행 필요, 레벨 부족)
local STATE_PILL = {
  done = { "완료", S.INK.off },
  complete = { "제출 가능", S.INK.good },
  accepted = { "받음", S.INK.blue },
}
local function RowPill(it, level)
  if it.header then
    local cnt = 0
    for _, c in ipairs(it.chain) do if KQG.IsDone(c) then cnt = cnt + 1 end end
    if it.state == "done" then return STATE_PILL.done end
    return { string.format("%d/%d단계 %s", cnt, #it.chain, it.open and "-" or "+"), S.INK.label, true }
  end
  if STATE_PILL[it.state] then return STATE_PILL[it.state] end
  local r = Q[it.id]
  if it.acc == "W" then return { "검증 대기", S.INK.off } end -- (0.68.0)
  if it.view then return nil end -- (0.69.0) 상대 진영 탭: 상태를 판단하지 않음
  if it.follow and r and UnmetPrereq(r) then return { "던전 퀘스트 뒤", S.INK.off } end -- (0.46.0)
  if r and UnmetPrereq(r) then return { "선행 필요", S.INK.warn } end
  local mn = (r and r[F.MIN]) or (it.cq and it.cq.min) or 0
  if mn > level then return { mn .. "레벨부터", S.INK.off } end
  return nil
end

-- 둘째 줄: 받는 곳 (NPC · 지역 (좌표)), 연계면 다음 단계
local function SubText(it)
  local id = it.id
  local r = Q[id]
  local parts = {}
  -- (0.46.0) 받은 퀘스트는 받는 곳 대신 제출 위치
  local turn = (it.state == "accepted" or it.state == "complete") and TurnInText(id)
  if turn then
    parts[#parts + 1] = "제출: " .. turn
  elseif r then
    local s = r[F.START]
    if not s then parts[#parts + 1] = "받는 곳 정보 없음"
    elseif s[3] and IsDungeonZoneAny(s[3]) then parts[#parts + 1] = (s[6] and (s[6] .. " · ") or "") .. "던전 안"
    elseif s[1] == "i" then parts[#parts + 1] = "아이템「" .. (s[6] or "?") .. "」로 시작"
    else parts[#parts + 1] = (s[6] or "?") .. " · " .. (s[3] and ZoneName(s[3]) or "") .. " " .. Coord(s) end
  else
    local cq = it.cq or codexQ[id]
    if cq and cq.item then parts[#parts + 1] = "아이템「" .. ItemName(cq.item) .. "」로 시작"
    elseif cq and cq.g then parts[#parts + 1] = cq.g .. (cq.zm and KQG.MapName and (" · " .. KQG.MapName(cq.zm)) or "")
    else parts[#parts + 1] = "받는 곳 정보 없음" end
  end
  local lv = (r and r[F.LVL]) or (it.cq and it.cq.lv)
  if lv and lv > 0 then parts[#parts + 1] = "레벨 " .. lv end
  if it.follow and it.after then parts[#parts + 1] = "앞: " .. QTitle(it.after) end
  -- (0.69.0) 연계 "다음:"은 카드 셋째 줄(ThirdText)로 옮김
  -- (0.68.0) 한 출처뿐인 퀘스트는 "확인 중", 검증 대기는 이유
  if it.acc == "W" and it.cls and it.cls.why then parts[#parts + 1] = it.cls.why
  elseif it.cls and it.cls.v == "U" then parts[#parts + 1] = "확인 중" end
  return table.concat(parts, " · ")
end

-- (0.69.0) 카드 셋째 줄: 연계 진행과 다음 단계, 또는 먼저 끝낼 선행. 없으면 nil
local function ThirdText(it)
  if it.child or it.follow or it.state == "done" then return nil end
  if it.header then
    local cnt, nxt = 0, nil
    for _, c in ipairs(it.chain) do
      if not it.view and KQG.IsDone(c) then cnt = cnt + 1 elseif not nxt then nxt = c end
    end
    return string.format("연계 %d/%d단계", cnt, #it.chain) .. ((nxt and nxt ~= it.id) and (" · 다음: " .. QTitle(nxt)) or "")
  end
  local r = Q[it.id]
  local p = not it.view and r and UnmetPrereq(r)
  if p then return "먼저 끝낼 퀘스트: " .. QTitle(p) end
  return nil
end

-- (0.69.0) 구역 제목 (SecOf 번호 순). 4 검증 대기는 접힌 한 줄로 시작
local SECTION = { "미리 받기", "던전 안에서 받기", "앞 단계 받고 안에서 이어짐", "검증 대기", "끝낸 뒤 이어지는 퀘스트" }

-- (0.46.0) 보스별 보기: 줄(연계 머리줄 + 펼친 단계)을 보스 순서대로 묶고, 보스와 상관없는 줄은 맨 뒤
local function BossList(d, rows)
  local e = DBOSS[d.key]
  local blocks, cur = {}, nil
  for _, it in ipairs(rows) do
    if it.child then
      if cur then cur[#cur + 1] = it end
    else
      if it.header then it.open = expanded[d.key .. ":" .. it.id] == true end
      cur = { it }
      blocks[#blocks + 1] = cur
    end
  end
  local groups, none = {}, {}
  for _, bl in ipairs(blocks) do
    local bs = RowBosses(d, bl[1])
    bl[1].starter = StarterOf(d, bl[1]) -- (0.94.0)
    if bs then
      local g = groups[bs[1].i]
      if not g then g = {} groups[bs[1].i] = g end
      g[#g + 1] = bl
    else
      none[#none + 1] = bl
    end
  end
  local out = {}
  local function put(list)
    for _, bl in ipairs(list) do for _, it in ipairs(bl) do out[#out + 1] = it end end
  end
  -- (0.47.0) 보스 제목에 내 추천 드롭 수를 붙이고(툴팁에 목록), 퀘스트가 없어도 추천 드롭이 있는 보스는 보여 줌
  local drops = DropsByNpc(d) or {}
  for i, b in ipairs(e and e.b or {}) do
    local dl = drops[b[1]] and drops[b[1]].list
    local ng = GoodCount(dl)
    if groups[i] or ng > 0 then
      out[#out + 1] = { section = "보스: " .. b[2] .. (ng > 0 and (" · 추천 드롭 " .. ng) or "")
        .. (groups[i] and "" or " (관련 퀘스트 없음)"), drops = dl, boss = b[2] }
      if groups[i] then put(groups[i]) end
    end
  end
  if #none > 0 then
    out[#out + 1] = { section = e and "보스와 상관없는 퀘스트" or "이 던전은 보스 자료가 없습니다" }
    put(none)
  end
  return out
end

-- 줄 목록에 구역 제목을 끼워 넣은 화면 목록
--   (0.69.0) 구역 1~3은 늘 제목을 두고(0개면 흐린 제목만), 4 검증 대기·5 끝낸 뒤는 있을 때만.
--   검증 대기는 waitOpen일 때만 줄을 펼침. 보스별 보기에는 검증 대기 줄을 넣지 않음
local function DisplayList(d, rows, filter, waitOpen)
  -- 연계 머리줄과 펼친 단계를 한 묶음으로 구역별로 모음
  local blocks, cur = { {}, {}, {}, {}, {} }, nil
  for _, it in ipairs(rows) do
    if not it.child then
      if it.header then it.open = expanded[d.key .. ":" .. it.id] == true end
      local g = it.sec or SecOf(it.acc or "U", it.cls)
      cur = { it }
      if not (filter == "boss" and g == 4) then table.insert(blocks[g], cur) end
    elseif cur then
      cur[#cur + 1] = it
    end
  end
  if filter == "boss" then
    local flat = {}
    for g = 1, 5 do
      if g ~= 4 then for _, bl in ipairs(blocks[g]) do for _, it in ipairs(bl) do flat[#flat + 1] = it end end end
    end
    return BossList(d, flat)
  end
  local out = {}
  if #rows == 0 then return out end
  for g = 1, 5 do
    local n = #blocks[g]
    if g <= 3 or n > 0 then
      if g == 4 then
        out[#out + 1] = { section = string.format("%s %s %d개 · 확인 중이라 안내하지 않음", waitOpen and "-" or "+", SECTION[4], n),
          sec = 4, wait = true }
      else
        out[#out + 1] = { section = SECTION[g] .. " " .. n, sec = g, dim = n == 0 }
      end
      if g ~= 4 or waitOpen then
        for _, bl in ipairs(blocks[g]) do for _, it in ipairs(bl) do out[#out + 1] = it end end
      end
    end
  end
  return out
end

local function Ink(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function NewPill(parent)
  local p = CreateFrame("Frame", nil, parent)
  p:SetSize(40, 16)
  p.bg = p:CreateTexture(nil, "BACKGROUND")
  p.bg:SetAllPoints()
  p.fs = SetF(p:CreateFontString(nil, "OVERLAY"), 11)
  p.fs:SetPoint("CENTER")
  p:Hide()
  return p
end
local function SetPill(p, def)
  if not def then p:Hide() return end
  p.fs:SetText(def[1])
  Ink(p.fs, def[2])
  p:SetWidth(math.max(24, (p.fs:GetStringWidth() or 30) + 14))
  if def[3] then Solid(p.bg, 0, 0, 0, 0) else Solid(p.bg, def[2][1], def[2][2], def[2][3], 0.15) end
  p:Show()
end
local function FlatBtn(parent, w, h, text)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, h)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  Solid(b.bg, 1, 1, 1, 0.06)
  b.fs = SetF(b:CreateFontString(nil, "OVERLAY"), 11)
  b.fs:SetPoint("CENTER")
  b.fs:SetText(text or "")
  Ink(b.fs, S.INK.text)
  b:SetScript("OnEnter", function() Solid(b.bg, 1, 1, 1, 0.12) end)
  b:SetScript("OnLeave", function() Solid(b.bg, 1, 1, 1, 0.06) end)
  return b
end

local RenderRight

local function RenderLeft()
  local level = UnitLevel("player") or 1
  BuildOrder(level)
  local maxOff = math.max(0, #order - DW.lrows)
  if offL > maxOff then offL = maxOff end
  if offL < 0 then offL = 0 end
  for i = 1, LROWS do
    local row = win.left[i]
    local o = i <= DW.lrows and order[i + offL] or nil
    row.d = o and o.d
    if o then
      local d = o.d
      local c = FIT_INK[o.cls] or S.INK.off
      Solid(row.dot, c[1], c[2], c[3], 1)
      row.name:SetText(DName(d) .. (d.up and (" " .. Hex(C_MUTED) .. "(개방 예정)|r") or "") .. (d.raid and (" " .. Hex(C_MUTED) .. "(공격대)|r") or ""))
      if o.cls == "past" or o.cls == "done" or o.cls == "off" then Ink(row.name, C_MUTED) else Ink(row.name, C_TEXT) end
      row.cnt:SetText(o.tt > 0 and (o.dn .. "/" .. o.tt) or "-")
      local on = d.key == sel
      Solid(row.bg, 1, 1, 1, on and 0.07 or 0)
      Shown(row.mark, on)
      row:Show()
    else
      row:Hide()
    end
  end
end

-- (0.69.0) 퀘스트 카드: 테두리 상자 안에 제목+상태 알약 / 레벨·받는 곳 / (있으면) 연계·선행 셋째 줄.
--   연계를 펼친 단계 줄은 카드 없이 들여 쓴 두 줄. 돌려주는 값 = 이 줄이 차지하는 높이(카드 사이 CARD_GAP 포함)
local CARD_GAP = 6
local function CardShow(row, on)
  Shown(row.card, on)
  for _, e in ipairs(row.edge) do Shown(e, on) end
end
local function LayoutQuestRow(row, it, level, dkey, d)
  row.item = it
  row.cap:Hide() row.line:Hide()
  CardShow(row, false)
  if it.section then
    row:SetHeight(SEC_H)
    row.title:Hide() row.sub:Hide() row.sub3:Hide() row.strike:Hide() row.pill:Hide()
    row.cap:SetText(it.section)
    Ink(row.cap, it.dim and C_MUTED or it.wait and S.INK.warn or S.INK.label)
    row.cap:Show()
    return SEC_H
  end
  local child = it.child
  local x = child and 24 or 12
  local done = it.state == "done"
  local third = not child and ThirdText(it)
  row.title:ClearAllPoints()
  row.title:SetPoint("TOPLEFT", row, "TOPLEFT", x, child and -3 or -7)
  row.title:SetPoint("RIGHT", row, "RIGHT", -96, 0)
  row.sub:ClearAllPoints()
  row.sub:SetPoint("TOPLEFT", row, "TOPLEFT", x, child and -17 or -23)
  row.sub:SetPoint("RIGHT", row, "RIGHT", -12, 0)
  row.sub3:ClearAllPoints()
  row.sub3:SetPoint("TOPLEFT", row, "TOPLEFT", x, -38)
  row.sub3:SetPoint("RIGHT", row, "RIGHT", -12, 0)
  row.pill:ClearAllPoints()
  row.pill:SetPoint("TOPRIGHT", row, "TOPRIGHT", -12, child and -2 or -6)
  row.title:SetText((child and (Hex(C_MUTED) .. it.num:gsub("^%d+_", "") .. "단계|r  ") or "") .. QTitle(it.id))
  if done then Ink(row.title, C_MUTED) else Ink(row.title, C_TEXT) end
  row.title:Show()
  -- (0.46.0) 놓치기 쉬운 퀘스트는 둘째 줄 앞에 주의 표시 (이유는 툴팁)
  local miss = d and Missable(it, d)
  -- (0.47.0) 보상이 내 추천 장비면 둘째 줄 앞에 초록 "추천 보상" (던전 준비와 장비를 같이 챙기는 퀘스트)
  local rb = not done and not it.view and BestReward(it.id)
  local st = StarterText(it) -- (0.94.0) 보스별 보기: 보스가 떨어뜨리는 시작 아이템 (청록 글자)
  row.sub:SetText((st and (Hex(S.T.accentText) .. st .. "|r · ") or "")
    .. (rb and (Hex(S.INK.good) .. "추천 보상 " .. rb.slot .. "|r · ") or "")
    .. (miss and (Hex(S.INK.warn) .. "놓치기 쉬움|r · ") or "") .. SubText(it))
  Shown(row.sub, not done)
  row.sub3:SetText(third or "")
  Ink(row.sub3, (third and not it.header) and S.INK.warn or C_ACCENT)
  Shown(row.sub3, third and true or false)
  SetPill(row.pill, RowPill(it, level))
  Shown(row.strike, done)
  if done then
    local w = math.min(row.title:GetStringWidth() or 0, row.title:GetWidth() or 0)
    if w < 10 then w = row.title:GetWidth() or 100 end
    row.strike:ClearAllPoints()
    row.strike:SetPoint("LEFT", row.title, "LEFT", 0, 0)
    row.strike:SetWidth(w)
  end
  if child then
    row.line:Show()
    row:SetHeight(done and 22 or 32)
    return done and 22 or 32
  end
  local h = done and 26 or third and 56 or 42
  row:SetHeight(h + CARD_GAP)
  row.card:ClearAllPoints()
  row.card:SetPoint("TOPLEFT", row, "TOPLEFT", 4, 0)
  row.card:SetPoint("TOPRIGHT", row, "TOPRIGHT", -4, 0)
  row.card:SetHeight(h)
  CardShow(row, true)
  return h + CARD_GAP
end

RenderRight = function()
  local d = SelD()
  if not d then return end
  judgePending = 0
  local level = UnitLevel("player") or 1
  win.sub:SetText(string.format("레벨 %d · %s", level, MyFaction() == "h" and "호드" or "얼라이언스"))
  local fac = DungeonFaction(d)
  win.title2:SetText(DName(d))
  Shown(win.facA, fac == "A" or fac == "AH")
  Shown(win.facH, fac == "H" or fac == "AH")
  win.facA:ClearAllPoints()
  win.facA:SetPoint("TOPRIGHT", win, "TOPRIGHT", fac == "AH" and -34 or -14, -46)
  local cls, rec, _, tt = Fit(d, level)
  SetPill(win.state, { FitText(d, cls, rec, tt), FIT_INK[cls] or S.INK.off })
  local info = {}
  if d.lv and d.lv[1] > 0 then info[#info + 1] = "입장 " .. d.lv[1] end
  if rec then info[#info + 1] = "권장 " .. Hex(S.INK.title) .. rec .. "|r" end
  if d.ent and KQG.MapName then info[#info + 1] = "입구 " .. KQG.MapName(d.ent[1]) end
  if d.status == "beta" then info[#info + 1] = "베타 데이터" end
  win.info:SetText(table.concat(info, " · "))
  Shown(win.ent, d.ent ~= nil)
  win.ent.fs:SetText(EntGuided(d) and "안내 취소" or "입구 길 안내")
  local filter = CurFilter()
  -- (0.69.0) 머리·준비 요약·장비 비교는 늘 내 진영 줄(all) 기준, 목록(rows)은 고른 탭 기준
  local all, dn, total = BuildRows(d)
  local otherFac = MyFaction() == "h" and "a" or "h"
  local orows, _, ototal = BuildRows(d, "all", otherFac)
  local rows = view.other and orows or all
  local got, nw = 0, 0
  for _, it in ipairs(all) do
    if not it.child and (it.state == "accepted" or it.state == "complete") then got = got + 1 end
    if not it.child and it.acc == "W" then nw = nw + 1 end
  end
  win.prog:SetText(total > 0 and (string.format("%d개 중 %d 완료 · 받음 %d", total, dn, got) .. (nw > 0 and (" · 검증 대기 " .. nw) or ""))
    or "내가 받을 수 있는 퀘스트가 없습니다.")
  win.bar:SetWidth(math.max(1, (RightW() - 26) * (total > 0 and dn / total or 0)))
  Shown(win.bar, total > 0 and dn > 0)
  -- (0.46.0) 준비 요약 줄과 보스별 탭 숫자 (거르기 전 줄 기준)
  if total > 0 and dn < total then
    local ready, txt = ReadyText(Readiness(d, all, level))
    win.ready:SetText(txt)
    -- 레벨이 지난 던전은 흐린 색 (2026-11-29 게임 화면: 통곡의 동굴 41레벨에 주황색이 어색함)
    Ink(win.ready, cls == "past" and C_MUTED or ready and S.INK.good or S.INK.warn)
  else
    win.ready:SetText(total > 0 and "모든 던전 퀘스트를 끝냈습니다." or "")
    Ink(win.ready, C_MUTED)
  end
  local nb = 0
  for _, it in ipairs(all) do if not it.child and RowBosses(d, it) then nb = nb + 1 end end
  -- (0.47.0) 칸별 장비 비교 (버튼 숫자 = 추천이 있는 칸 수)
  local cd, _, _, ev, evn = SlotCompare(d, all)
  win.cmpData, win.cmpEV, win.cmpEVN = cd, ev, evn
  win.cmp.fs:SetText(#win.cmpData > 0 and ("장비 비교 " .. #win.cmpData) or "장비 비교")
  Ink(win.cmp.fs, #win.cmpData > 0 and S.INK.good or C_MUTED)
  -- (0.69.0) 탭: [내 진영 n] [상대 진영 n] [보스별 n]. 상대 진영은 보기만 (view.other, 저장 안 함)
  local active = view.other and "other" or filter == "boss" and "boss" or "mine"
  for _, b in ipairs(win.filters or {}) do
    local n, label
    if b.key == "mine" then n, label = total, FAC_NAME[MyFaction()]
    elseif b.key == "other" then n, label = ototal, FAC_NAME[otherFac]
    else n, label = nb, "보스별" end
    b.t:SetText(label .. " " .. n)
    local on = b.key == active
    Ink(b.t, on and S.INK.title or (n == 0 and C_MUTED or C_TEXT))
    Shown(b.ul, on)
    if on then Solid(b.ul, unpack(b.key == "boss" and C_ACCENT or FAC_INK[b.key == "mine" and MyFaction() or otherFac])) end
  end
  if view.other then filter = "all" end
  -- (0.46.0) 전체 보기에는 끝낸 뒤 이어지는 퀘스트를 맨 뒤 구역으로 붙임 ((0.69.0) 내 진영 탭만)
  local shownRows = rows
  if filter == "all" and not view.other then
    local fr = FollowRows(d, rows)
    if #fr > 0 then
      shownRows = {}
      for _, it in ipairs(rows) do shownRows[#shownRows + 1] = it end
      for _, it in ipairs(fr) do shownRows[#shownRows + 1] = it end
    end
  end
  list = DisplayList(d, shownRows, filter, view.wait)
  local maxOff = math.max(0, #list - 1)
  if offset > maxOff then offset = maxOff end
  if offset < 0 then offset = 0 end
  local y, shown, full = LIST_TOP, 0, false
  for i = 1, POOL do
    local row = win.right[i]
    local it = list[i + offset]
    -- (0.69.0) 카드 높이가 줄마다 달라서 먼저 그려 보고 자리를 봄. 넘치면 이 줄부터 숨김
    local h = it and not full and LayoutQuestRow(row, it, level, d.key, d)
    if h and y - h + (it.section and 0 or CARD_GAP) < ListBottom() then full = true end
    if h and not full then
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", win, "TOPLEFT", LEFT_W + 8, y)
      if DW.on then row:SetPoint("TOPRIGHT", win, "TOPRIGHT", -10, y) else row:SetWidth(W - LEFT_W - 10) end
      y = y - h
      row:Show()
      shown = shown + 1
    else
      row.item = nil
      row:Hide()
    end
  end
  win.empty:SetText(#rows == 0 and (view.other and "상대 진영이 받을 던전 퀘스트가 없습니다."
    or total > 0 and "이 필터에 맞는 퀘스트가 없습니다." or "이 던전에서 내가 받을 퀘스트가 없습니다.") or "")
  local more = #list > shown
  win.more:SetText(more and string.format("%d~%d / %d줄 · 마우스 휠로 넘김", offset + 1, offset + shown, #list) or "")
end

local function Select(key)
  sel = key
  offset = 0
  local db_ = db()
  if db_ then db_.dungeonSel = key end
  RenderLeft()
  RenderRight()
end

local function BestDungeon()
  local db_ = db()
  if db_ and type(db_.dungeonSel) == "string" then
    for _, d in ipairs(DD) do if d.key == db_.dungeonSel then return d.key end end
  end
  local level = UnitLevel("player") or 1
  local best, bestGap
  for _, d in ipairs(DD) do
    if not d.up and not d.raid and d.lv and level >= d.lv[1] then
      local gap = math.abs(level - d.lv[2])
      if not best or gap < bestGap then best, bestGap = d.key, gap end
    end
  end
  return best or (DD[1] and DD[1].key)
end

local function ScrollLeft(dlt) offL = offL - dlt * 3 RenderLeft() end
local function ScrollRight(dlt) offset = offset - dlt * 3 RenderRight() end

local function QuestTip(self, itArg)
  local it = itArg or self.item
  if not it then return end
  -- (0.47.0) 보스 제목 줄: 그 보스의 드롭 평가
  if it.section then
    if not it.drops or #it.drops == 0 then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine((it.boss or "보스") .. " 드롭 (내 기준)", 1, 1, 1)
    local ev = 0
    for _, x in ipairs(it.drops) do
      if x.e.good and x.chance then ev = ev + x.e.diff * x.chance / 100 end
    end
    -- (0.48.0) 이 보스를 한 번 잡을 때 평균으로 얻는 점수
    if ev > 0 then GameTooltip:AddLine(string.format("기대값: 한 번 잡으면 평균 +%.1f점", ev), S.INK.blue[1], S.INK.blue[2], S.INK.blue[3]) end
    for _, x in ipairs(it.drops) do
      local c = x.e.good and S.INK.good or C_MUTED
      GameTooltip:AddLine(ItemLabel(x.e.id) .. " · " .. x.e.slot .. " · " .. GradeText(x.e)
        .. (x.chance and string.format(" · %.0f%%", x.chance) or "") .. (x.e.needLevel and (" · " .. x.e.needLevel .. "레벨부터") or ""),
        c[1], c[2], c[3], true)
    end
    GameTooltip:AddLine("드롭 자료: 전리품 도우미(Dungeon Codex) · 점수: 추천 장비와 같은 기준", C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
    GameTooltip:Show()
    return
  end
  local r, cq = Q[it.id], it.cq or codexQ[it.id]
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip:AddLine(QTitle(it.id), 1, 1, 1)
  local a = it.acc or "U"
  local ac = (ACC[a] or ACC.U)[2]
  GameTooltip:AddLine((ACC[a] or ACC.U)[1] .. " " .. (ACC_DESC[a] or ""), ac[1], ac[2], ac[3], true)
  if cq and cq.pz and (a == "EC" or a == "IC") then
    GameTooltip:AddLine("선행 퀘스트 시작 지역: " .. ZoneName(cq.pz), C_TEXT[1], C_TEXT[2], C_TEXT[3], true)
  end
  local ce = it.cls -- (0.68.0) 분류·검증 자료가 있으면 그것을, 없으면 예전 vs 칸
  if ce then
    GameTooltip:AddLine("분류: " .. (CLS_TEXT[ce.c] or ce.c) .. " · 검증: " .. (GRADE_TEXT[ce.v] or ce.v), C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
    local src = {}
    for ch in tostring(ce.s or ""):gmatch(".") do src[#src + 1] = SRC_NAME[ch] or ch end
    GameTooltip:AddLine("근거: " .. table.concat(src, ", ") .. (ce.d and string.format(" · 확인 %d-%02d-%02d", math.floor(ce.d / 10000), math.floor(ce.d / 100) % 100, ce.d % 100) or ""),
      C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
    if ce.why then GameTooltip:AddLine("검증 대기 이유: " .. ce.why, S.INK.warn[1], S.INK.warn[2], S.INK.warn[3], true) end
    if ce.nb then GameTooltip:AddLine("예전 자료의 선행은 소개 퀘스트라서 먼저 하지 않아도 받을 수 있습니다.", C_TEXT[1], C_TEXT[2], C_TEXT[3], true) end
  elseif cq and cq.vs and VS_TEXT[cq.vs] then GameTooltip:AddLine("검증: " .. VS_TEXT[cq.vs], C_MUTED[1], C_MUTED[2], C_MUTED[3], true) end
  if cq and cq.wu then GameTooltip:AddLine("구역 미확인: 이 던전의 모든 구역에 보여 줍니다.", C_MUTED[1], C_MUTED[2], C_MUTED[3], true) end
  local lv = (r and r[F.LVL]) or (cq and cq.lv) or 0
  local mn = (r and r[F.MIN]) or (cq and cq.min) or 0
  GameTooltip:AddLine(string.format("퀘스트 레벨 %d · 요구 레벨 %d", lv, mn), C_TEXT[1], C_TEXT[2], C_TEXT[3])
  -- (0.46.0) 놓치기 쉬움 이유, 관련 보스, 제출 위치, 앞 퀘스트
  local d = SelD()
  local miss = Missable(it, d)
  if miss then GameTooltip:AddLine("놓치기 쉬움: " .. miss, S.INK.warn[1], S.INK.warn[2], S.INK.warn[3], true) end
  for _, b in ipairs(RowBosses(d, it) or {}) do
    GameTooltip:AddLine("관련 보스: " .. b.name .. " (" .. (BOSS_HOW[b.how] or b.how) .. ")", C_TEXT[1], C_TEXT[2], C_TEXT[3], true)
  end
  local turn = TurnInText(it.id)
  if turn then GameTooltip:AddLine("제출: " .. turn, C_TEXT[1], C_TEXT[2], C_TEXT[3], true) end
  -- (0.47.0) 보상 장비 평가 (내가 낄 수 있는 것만, 추천 장비와 같은 기준)
  for _, e in ipairs(Rewards(it.id)) do
    local c = e.good and S.INK.good or C_MUTED
    GameTooltip:AddLine("보상: " .. ItemLabel(e.id) .. " · " .. e.slot .. " · " .. GradeText(e)
      .. (e.needLevel and (" · " .. e.needLevel .. "레벨부터") or ""), c[1], c[2], c[3], true)
  end
  if it.follow and it.after then
    GameTooltip:AddLine("앞 퀘스트(던전): " .. QTitle(it.after), C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
  end
  local s = r and r[F.START]
  if s then
    if s[1] == "i" then GameTooltip:AddLine("시작: 아이템「" .. (s[6] or "?") .. "」", C_TEXT[1], C_TEXT[2], C_TEXT[3], true)
    else GameTooltip:AddLine("받는 곳: " .. (s[6] or "?") .. " · " .. ZoneName(s[3]) .. " " .. Coord(s), C_TEXT[1], C_TEXT[2], C_TEXT[3], true) end
  elseif cq then
    if cq.g then GameTooltip:AddLine("주는 NPC: " .. cq.g .. (cq.zm and KQG.MapName and (" · " .. KQG.MapName(cq.zm)) or ""), C_TEXT[1], C_TEXT[2], C_TEXT[3], true) end
    if cq.t then GameTooltip:AddLine("영어 제목: " .. cq.t, C_MUTED[1], C_MUTED[2], C_MUTED[3], true) end
    GameTooltip:AddLine("좌표 정보가 없습니다.", C_MUTED[1], C_MUTED[2], C_MUTED[3])
  end
  if it.view then -- (0.69.0) 상대 진영 탭
    GameTooltip:AddLine("상대 진영 퀘스트: 보기만 합니다 (상태·길 안내 없음)", C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
  end
  if it.header then
    GameTooltip:AddLine(string.format("연계 %d단계 (첫 단계부터)", #it.chain), C_MUTED[1], C_MUTED[2], C_MUTED[3])
    GameTooltip:AddLine("클릭: 연계 펼치기/접기", C_ACCENT[1], C_ACCENT[2], C_ACCENT[3])
  elseif it.view or it.acc == "W" then -- 길 안내 안 함
  elseif (it.state == "accepted" or it.state == "complete") and turn then
    GameTooltip:AddLine("클릭: 제출하는 곳으로 길 안내", C_ACCENT[1], C_ACCENT[2], C_ACCENT[3])
  elseif it.state ~= "done" and s then
    GameTooltip:AddLine("클릭: 받는 곳으로 길 안내", C_ACCENT[1], C_ACCENT[2], C_ACCENT[3])
  end
  GameTooltip:AddLine("퀘스트 정보 출처: " .. (r and SRC_KQG or SRC_CODEX), C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
  if cq and cq.src == "q" then GameTooltip:AddLine("던전 연결·수락 위치 출처: QuestieDB Forever", C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
  elseif cq and cq.acc then GameTooltip:AddLine("던전 연결: Dungeon Codex · 수락 위치: QuestieDB Forever", C_MUTED[1], C_MUTED[2], C_MUTED[3], true) end
  GameTooltip:Show()
end

-- (0.47.0) 칸별 장비 비교 툴팁 (RenderRight가 win.cmpData에 넣어 둔 SlotCompare 결과)
local function CompareTip(self, snap)
  local data = (snap and snap.cmpData) or (win and win.cmpData) or {}
  local cev, cevn = (snap and snap.cmpEV) or (win and win.cmpEV) or 0, (snap and snap.cmpEVN) or (win and win.cmpEVN) or 0
  GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
  GameTooltip:AddLine("칸별 장비 비교 (내 기준)", 1, 1, 1)
  if #data == 0 then
    GameTooltip:AddLine("이 던전의 퀘스트 보상·보스 드롭 중 지금 장비보다 좋은 것이 없습니다.", C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
  end
  for _, s in ipairs(data) do
    GameTooltip:AddLine(s.slot .. string.format("  ·  지금 %.1f점", s.eq or 0), S.INK.title[1], S.INK.title[2], S.INK.title[3])
    local qd, bd = s.q and s.q.e.diff or -1, s.b and s.b.e.diff or -1
    if s.q then
      local c = qd >= bd and S.INK.good or C_TEXT
      GameTooltip:AddLine("  퀘스트 보상: " .. ItemLabel(s.q.e.id) .. " " .. GradeText(s.q.e) .. " (" .. s.q.src .. ")", c[1], c[2], c[3], true)
    end
    if s.b then
      local c = bd > qd and S.INK.good or C_TEXT
      GameTooltip:AddLine("  보스 드롭: " .. ItemLabel(s.b.e.id) .. " " .. GradeText(s.b.e) .. " (" .. s.b.src .. ")"
        .. (s.b.e.needLevel and (" · " .. s.b.e.needLevel .. "레벨부터") or ""), c[1], c[2], c[3], true)
    end
  end
  -- (0.48.0) 보스 드롭 기대값: 한 번 돌 때 평균으로 얻는 점수 (확률이 있는 추천 드롭만)
  if cevn > 0 then
    GameTooltip:AddLine(string.format("보스 드롭 기대값: 한 번 돌면 평균 +%.1f점 (추천 드롭 %d개의 점수 차 × 떨어질 확률)", cev, cevn),
      S.INK.blue[1], S.INK.blue[2], S.INK.blue[3], true)
  end
  if judgePending > 0 then
    GameTooltip:AddLine(string.format("아이템 정보를 읽는 중 %d개 · 잠시 뒤 저절로 다시 계산합니다.", judgePending), S.INK.warn[1], S.INK.warn[2], S.INK.warn[3], true)
  end
  if not rawget(_G, "LootAssistAPI") then
    GameTooltip:AddLine("보스 드롭 자료는 전리품 도우미(LootAssist)가 있을 때만 봅니다.", C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
  end
  GameTooltip:AddLine("점수: 추천 장비와 같은 기준 (전리품 도우미 연동 중이면 추천 장비 창에서 고른 특성 기준)", C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
  GameTooltip:Show()
end

local function DungeonTip(self, dArg)
  local d = dArg or self.d
  if not d then return end
  if not dArg and self.bg and d.key ~= sel then Solid(self.bg, 1, 1, 1, 0.05) end
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip:AddLine(DName(d), 1, 1, 1)
  if d.lv and d.lv[1] > 0 then GameTooltip:AddLine(string.format("입장 %d레벨 · 권장 %d~%d레벨", d.lv[1], d.lv[2], d.lv[3]), C_TEXT[1], C_TEXT[2], C_TEXT[3]) end
  if d.ent and KQG.MapName then
    GameTooltip:AddLine(string.format("입구: %s (%.0f, %.0f)", KQG.MapName(d.ent[1]), d.ent[2], d.ent[3]), C_TEXT[1], C_TEXT[2], C_TEXT[3], true)
  end
  local fac = DungeonFaction(d)
  GameTooltip:AddLine("진영: " .. (fac == "AH" and "공통" or fac == "A" and "얼라이언스" or fac == "H" and "호드" or "정보 없음")
    .. " (퀘스트를 받을 수 있는 진영 기준)", C_MUTED[1], C_MUTED[2], C_MUTED[3], true)
  if d.up then GameTooltip:AddLine("아직 열리지 않은 던전입니다.", C_MUTED[1], C_MUTED[2], C_MUTED[3]) end
  GameTooltip:AddLine(d.raid and "공격대·퀘스트 출처: QuestieDB Forever" or "던전·레벨 출처: Dungeon Codex", C_MUTED[1], C_MUTED[2], C_MUTED[3])
  GameTooltip:Show()
end

local function Build()
  win = CreateFrame("Frame", "KQGDungeonFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  win:SetSize(W, H)
  win:SetPoint("CENTER", 120, 0)
  win.bg = win:CreateTexture(nil, "BACKGROUND")
  win.bg:SetAllPoints()
  Solid(win.bg, C_BG[1], C_BG[2], C_BG[3], 0.96)
  S.TopLine(win, nil, 2, 0)
  local function HLine(y, x1, x2)
    local t = win:CreateTexture(nil, "BORDER")
    t:SetPoint("TOPLEFT", x1 or 0, y) t:SetPoint("TOPRIGHT", x2 or 0, y) t:SetHeight(1)
    Solid(t, 1, 1, 1, 0.06)
    return t
  end
  HLine(-38)
  local split = win:CreateTexture(nil, "BORDER")
  split:SetPoint("TOPLEFT", LEFT_W, -38) split:SetPoint("BOTTOMLEFT", LEFT_W, 40) split:SetWidth(1)
  Solid(split, 1, 1, 1, 0.06)
  win:SetMovable(true) win:EnableMouse(true) win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving) win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:SetFrameStrata("DIALOG") win:SetClampedToScreen(true)
  tinsert(UISpecialFrames, "KQGDungeonFrame")

  local title = win:CreateFontString(nil, "OVERLAY")
  SetF(title, 15, true)
  S.Title(title, 15)
  title:SetPoint("TOPLEFT", 14, -12)
  title:SetText("던전 퀘스트")
  win.sub = SetF(win:CreateFontString(nil, "OVERLAY"), 11)
  win.sub:SetPoint("LEFT", title, "RIGHT", 10, -1)
  Ink(win.sub, C_MUTED)
  local close = CreateFrame("Button", nil, win)
  close:SetSize(20, 20)
  close:SetPoint("TOPRIGHT", -8, -9)
  close.t = SetF(close:CreateFontString(nil, "OVERLAY"), 15, true)
  close.t:SetPoint("CENTER")
  close.t:SetText("X")
  Ink(close.t, C_MUTED)
  close:SetScript("OnEnter", function() Ink(close.t, C_TEXT) end)
  close:SetScript("OnLeave", function() Ink(close.t, C_MUTED) end)
  close:SetScript("OnClick", function() win:Hide() end)

  -- 왼쪽 던전 목록 (지금 가기 좋은 순)
  local cap = SetF(win:CreateFontString(nil, "OVERLAY"), 11)
  cap:SetPoint("TOPLEFT", 12, -46)
  Ink(cap, S.INK.label)
  cap:SetText("지금 가기 좋은 순")
  win.left = {}
  for i = 1, LROWS do
    local row = CreateFrame("Button", nil, win)
    row:SetSize(LEFT_W - 2, ROW_H - 1)
    row:SetPoint("TOPLEFT", 1, -62 - (i - 1) * ROW_H)
    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()
    row.mark = row:CreateTexture(nil, "ARTWORK")
    row.mark:SetPoint("TOPLEFT")
    row.mark:SetPoint("BOTTOMLEFT") row.mark:SetWidth(2)
    Solid(row.mark, C_ACCENT[1], C_ACCENT[2], C_ACCENT[3], 1)
    row.mark:Hide()
    row.dot = row:CreateTexture(nil, "ARTWORK")
    row.dot:SetSize(6, 6)
    row.dot:SetPoint("LEFT", 12, 0)
    row.name = SetF(row:CreateFontString(nil, "OVERLAY"), 12)
    row.name:SetPoint("LEFT", 26, 0)
    row.name:SetPoint("RIGHT", row, "RIGHT", -40, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.cnt = SetF(row:CreateFontString(nil, "OVERLAY"), 11)
    row.cnt:SetPoint("RIGHT", row, "RIGHT", -10, 0)
    Ink(row.cnt, C_MUTED)
    row:EnableMouseWheel(true)
    row:SetScript("OnMouseWheel", function(_, dlt) ScrollLeft(dlt) end)
    row:SetScript("OnClick", function(self) if self.d then Select(self.d.key) end end)
    row:SetScript("OnEnter", function(self) DungeonTip(self) end)
    row:SetScript("OnLeave", function(self)
      if self.d and self.d.key ~= sel then Solid(self.bg, 0, 0, 0, 0) end
      GameTooltip:Hide()
    end)
    win.left[i] = row
  end
  -- 색 점 설명
  local legend = SetF(win:CreateFontString(nil, "OVERLAY"), 10)
  legend:SetPoint("TOPLEFT", 12, -62 - LROWS * ROW_H - 8)
  win.legend = legend
  legend:SetWidth(LEFT_W - 20)
  legend:SetJustifyH("LEFT")
  Ink(legend, C_MUTED)
  legend:SetText(Hex(S.INK.good) .. "지금 좋음|r · " .. Hex(S.INK.warn) .. "곧|r\n" .. Hex(S.INK.bad) .. "아직 이름|r · " .. Hex(S.INK.off) .. "끝남·지남|r")

  -- 오른쪽 머리 카드
  local rx = LEFT_W + 14
  win.title2 = SetF(win:CreateFontString(nil, "OVERLAY"), 14, true)
  win.title2:SetPoint("TOPLEFT", rx, -48)
  Ink(win.title2, S.INK.title)
  win.state = NewPill(win)
  win.state:SetPoint("LEFT", win.title2, "RIGHT", 8, 0)
  win.facA = win:CreateTexture(nil, "ARTWORK")
  win.facA:SetSize(18, 18)
  win.facA:SetTexture(ICON_A)
  win.facH = win:CreateTexture(nil, "ARTWORK")
  win.facH:SetSize(18, 18)
  win.facH:SetTexture(ICON_H)
  win.facH:SetPoint("TOPRIGHT", win, "TOPRIGHT", -14, -46)
  win.info = SetF(win:CreateFontString(nil, "OVERLAY"), 11)
  win.info:SetPoint("TOPLEFT", rx, -70)
  win.info:SetPoint("RIGHT", win, "RIGHT", -14, 0)
  win.info:SetJustifyH("LEFT")
  win.info:SetWordWrap(false)
  Ink(win.info, S.INK.label)
  win.ent = FlatBtn(win, 86, 20, "입구 길 안내")
  win.ent:SetPoint("TOPLEFT", rx, -88)
  win.ent:SetScript("OnClick", function()
    local d = SelD()
    if not GuideEntrance(d) then Print("이 던전은 입구 위치 정보가 없습니다.") end
    RenderRight()
  end)
  -- (0.47.0) 칸별 장비 비교: 마우스를 올리면 퀘스트 보상 / 보스 드롭 / 지금 장비
  win.cmp = FlatBtn(win, 96, 20, "장비 비교")
  win.cmp:SetPoint("LEFT", win.ent, "RIGHT", 6, 0)
  win.cmp:SetScript("OnEnter", function(self) Solid(self.bg, 1, 1, 1, 0.12) CompareTip(self) end)
  win.cmp:SetScript("OnLeave", function(self) Solid(self.bg, 1, 1, 1, 0.06) GameTooltip:Hide() end)
  win.prog = SetF(win:CreateFontString(nil, "OVERLAY"), 11)
  win.prog:SetPoint("TOPRIGHT", win, "TOPRIGHT", -14, -92)
  Ink(win.prog, C_MUTED)
  -- (0.46.0) 준비 요약 줄 (밖에서 받을 것·선행 필요·레벨 부족·안에서 받을 것·놓치기 쉬움)
  win.ready = SetF(win:CreateFontString(nil, "OVERLAY"), 11)
  win.ready:SetPoint("TOPLEFT", rx, -113)
  win.ready:SetPoint("RIGHT", win, "RIGHT", -14, 0)
  win.ready:SetJustifyH("LEFT")
  win.ready:SetWordWrap(false)
  local track = win:CreateTexture(nil, "BORDER")
  track:SetPoint("TOPLEFT", rx, -130) track:SetPoint("TOPRIGHT", -12, -130) track:SetHeight(3)
  Solid(track, 1, 1, 1, 0.08)
  win.bar = win:CreateTexture(nil, "ARTWORK")
  win.bar:SetPoint("TOPLEFT", rx, -130) win.bar:SetHeight(3)
  Solid(win.bar, C_ACCENT[1], C_ACCENT[2], C_ACCENT[3], 1)
  -- (0.37.0) 수락 위치 필터 [전체][외부][내부] → (0.43.0) 밑줄 탭
  -- (0.69.0) [내 진영][상대 진영][보스별]: 진영 탭 밑줄은 진영 색, 보스별은 오른쪽 끝
  win.filters = {}
  for i, fdef in ipairs(FILTERS) do
    local b = CreateFrame("Button", nil, win)
    b:SetSize(i == 3 and 76 or 104, 20)
    if i == 3 then b:SetPoint("TOPRIGHT", win, "TOPRIGHT", -10, -136)
    else b:SetPoint("TOPLEFT", rx - 4 + (i - 1) * 108, -136) end
    b.key, b.label = fdef[1], fdef[2]
    b.t = SetF(b:CreateFontString(nil, "OVERLAY"), 11, true)
    b.t:SetPoint("LEFT", 4, 0)
    b.t:SetText(fdef[2])
    b.ul = b:CreateTexture(nil, "ARTWORK")
    b.ul:SetPoint("BOTTOMLEFT", 4, 0) b.ul:SetPoint("BOTTOMRIGHT", b.t, "BOTTOMRIGHT", 0, -3) b.ul:SetHeight(2)
    Solid(b.ul, C_ACCENT[1], C_ACCENT[2], C_ACCENT[3], 1)
    b:SetScript("OnClick", function(self)
      local db_ = db()
      if self.key == "other" then view.other = true
      else
        view.other = false
        if db_ then db_.dungeonFilter = self.key == "boss" and "boss" or "all" end
      end
      offset = 0
      RenderRight()
    end)
    b:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine(self.key == "other" and "상대 진영 던전 퀘스트 보기 (상태·길 안내 없음, 창을 닫으면 내 진영으로)"
        or self.key == "boss" and "보스 순서대로 묶어 보기 (숫자 = 보스와 연결된 퀘스트)"
        or "내가 받을 수 있는 던전 퀘스트 + 끝낸 뒤 이어지는 퀘스트", 1, 1, 1, true)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    win.filters[#win.filters + 1] = b
  end
  HLine(-158, LEFT_W + 1, 0)

  -- 퀘스트 줄 (구역 제목 줄도 같은 틀을 씀)
  win.right = {}
  local RW = W - LEFT_W - 10
  for i = 1, POOL do
    local row = CreateFrame("Button", nil, win)
    row:SetSize(RW, QROW_H)
    row.hl = row:CreateTexture(nil, "BACKGROUND")
    row.hl:SetAllPoints()
    Solid(row.hl, 1, 1, 1, 0.05)
    row.hl:Hide()
    -- (0.69.0) 카드 상자: 바탕 + 테두리 4줄(줄 자체의 무늬라서 글자보다 아래에 그려짐), 마우스를 올리면 바탕이 밝아짐
    row.card = row:CreateTexture(nil, "BACKGROUND")
    Solid(row.card, 1, 1, 1, 0.035)
    row.edge = {}
    for k = 1, 4 do
      local e = row:CreateTexture(nil, "BORDER")
      Solid(e, 1, 1, 1, 0.09)
      e:SetPoint(k == 2 and "BOTTOMLEFT" or "TOPLEFT", row.card, k == 2 and "BOTTOMLEFT" or "TOPLEFT")
      if k <= 2 then e:SetPoint(k == 2 and "BOTTOMRIGHT" or "TOPRIGHT", row.card, k == 2 and "BOTTOMRIGHT" or "TOPRIGHT") e:SetHeight(1)
      else
        e:ClearAllPoints()
        e:SetPoint(k == 3 and "TOPLEFT" or "TOPRIGHT", row.card, k == 3 and "TOPLEFT" or "TOPRIGHT")
        e:SetPoint(k == 3 and "BOTTOMLEFT" or "BOTTOMRIGHT", row.card, k == 3 and "BOTTOMLEFT" or "BOTTOMRIGHT")
        e:SetWidth(1)
      end
      row.edge[k] = e
    end
    row.card:Hide()
    for _, e in ipairs(row.edge) do e:Hide() end
    row.cap = SetF(row:CreateFontString(nil, "OVERLAY"), 11)
    row.cap:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 6, 4)
    Ink(row.cap, S.INK.label)
    row.title = SetF(row:CreateFontString(nil, "OVERLAY"), 12, true)
    row.title:SetJustifyH("LEFT")
    row.title:SetWordWrap(false)
    row.sub = SetF(row:CreateFontString(nil, "OVERLAY"), 11)
    row.sub:SetJustifyH("LEFT")
    row.sub:SetWordWrap(false)
    Ink(row.sub, C_MUTED)
    row.sub3 = SetF(row:CreateFontString(nil, "OVERLAY"), 11) -- (0.69.0) 카드 셋째 줄 (연계·선행)
    row.sub3:SetJustifyH("LEFT")
    row.sub3:SetWordWrap(false)
    row.sub3:Hide()
    row.strike = row:CreateTexture(nil, "OVERLAY")
    row.strike:SetHeight(1)
    Solid(row.strike, 0.75, 0.75, 0.75, 0.9)
    row.pill = NewPill(row)
    row.pill:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -3)
    row.line = row:CreateTexture(nil, "BORDER")
    row.line:SetPoint("BOTTOMLEFT", 4, 0) row.line:SetPoint("BOTTOMRIGHT", -4, 0) row.line:SetHeight(1)
    Solid(row.line, 1, 1, 1, 0.04)
    row:EnableMouseWheel(true)
    row:SetScript("OnMouseWheel", function(_, dlt) ScrollRight(dlt) end)
    row:SetScript("OnClick", function(self)
      local it = self.item
      if it and it.wait then -- (0.69.0) 검증 대기 구역 제목: 펼치기/접기
        view.wait = not view.wait
        RenderRight()
        return
      end
      if not it or it.section then return end
      if it.view and not it.header then return end -- (0.69.0) 상대 진영 탭은 보기만
      if it.header then
        local k = sel .. ":" .. it.id
        expanded[k] = not expanded[k]
        RenderRight()
      elseif it.state == "accepted" or it.state == "complete" then
        -- (0.46.0) 받은 퀘스트는 제출 NPC로
        if not SetForcedTurnIn(it.id) then Print("이 퀘스트는 제출 위치 정보가 없습니다.") end
      elseif it.state ~= "done" and it.acc ~= "W" then
        if not SetForcedTo(it.id) then Print("이 퀘스트는 길 안내할 위치 정보가 없습니다.") end
      end
    end)
    row:SetScript("OnEnter", function(self)
      local it = self.item
      if it and row.card:IsShown() then Solid(row.card, 1, 1, 1, 0.08)
      elseif it and (not it.section or it.wait) then row.hl:Show() end
      QuestTip(self)
    end)
    row:SetScript("OnLeave", function() row.hl:Hide() Solid(row.card, 1, 1, 1, 0.035) GameTooltip:Hide() end)
    row:Hide()
    win.right[i] = row
  end
  win.empty = SetF(win:CreateFontString(nil, "OVERLAY"), 12)
  win.empty:SetPoint("TOPLEFT", rx, LIST_TOP - 16)
  Ink(win.empty, C_MUTED)
  win:EnableMouseWheel(true)
  win:SetScript("OnMouseWheel", function(_, dlt)
    local x = GetCursorPosition() / (win:GetEffectiveScale() or 1)
    if x < (win:GetLeft() or 0) + LEFT_W then ScrollLeft(dlt) else ScrollRight(dlt) end
  end)
  -- (0.78.0) 아래 선은 창 아래 기준(따로 뜬 창은 같은 자리 -(H - 40), 통합 창에서는 페이지 높이를 따라감)
  local bl = win:CreateTexture(nil, "BORDER")
  bl:SetPoint("BOTTOMLEFT", 0, 40) bl:SetPoint("BOTTOMRIGHT", 0, 40) bl:SetHeight(1)
  Solid(bl, 1, 1, 1, 0.06)
  local hint = SetF(win:CreateFontString(nil, "OVERLAY"), 10)
  hint:SetPoint("BOTTOMLEFT", 14, 24)
  Ink(hint, C_MUTED)
  hint:SetText("줄을 누르면 받는 곳으로 길 안내 · 연계는 눌러서 펼치기")
  win.more = SetF(win:CreateFontString(nil, "OVERLAY"), 10)
  win.more:SetPoint("BOTTOMRIGHT", -14, 24)
  Ink(win.more, C_MUTED)
  local src = SetF(win:CreateFontString(nil, "OVERLAY"), 9)
  src:SetPoint("BOTTOMLEFT", 14, 8)
  src:SetPoint("BOTTOMRIGHT", -14, 8)
  src:SetJustifyH("LEFT")
  src:SetWordWrap(false)
  Ink(src, C_MUTED)
  src:SetText(SRC_LINE)
  win:SetScript("OnHide", function() expanded = {} view.other = false view.wait = false end) -- (0.69.0) 탭·검증 대기도 처음으로
  win:Hide()
end

local function Toggle()
  if not win then Build() end
  if win:IsShown() then win:Hide() else
    if KQG.ReadLog then KQG.ReadLog() end
    if #DD == 0 then Print("던전 데이터(DungeonData.lua)를 읽지 못했습니다.") return end
    win:Show()
    local key = sel or BestDungeon()
    -- 고른 던전이 목록에서 보이게 왼쪽 목록 위치를 맞춤
    BuildOrder(UnitLevel("player") or 1)
    offL = 0
    for i, o in ipairs(order) do if o.d.key == key then offL = math.max(0, i - math.floor(DW.lrows / 2)) end end
    Select(key)
  end
end

---------------------------------------------------------------------------
-- 권장 레벨 도달 알림 (한 번만)
---------------------------------------------------------------------------
local function CheckNotify()
  local d = db()
  if not d or d.dungeonNotice == false then return end
  local level = UnitLevel("player") or 1
  local key = (UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "")
  d.dungeonTold = d.dungeonTold or {}
  d.dungeonTold[key] = d.dungeonTold[key] or {}
  local told = d.dungeonTold[key]
  for _, dg in ipairs(DUNGEONS) do
    local e = Evaluate(dg[1])
    if e and not told[dg[1]] and level >= e.recommend and level <= e.maxLvl + 3 then
      told[dg[1]] = true
      local missing = 0
      for _, q in ipairs(e.quests) do if q.state == "open" or q.state == "locked" then missing = missing + 1 end end
      Print(("|cffffd200%s|r 퀘스트를 한 번에 끝내기 좋은 레벨이 됐어요. (던전 퀘스트 %d개%s) /kqg 던전 으로 준비 목록을 확인하세요.")
        :format(AreaName(dg[1], dg[2]), #e.quests, missing > 0 and (", 아직 안 받은 퀘스트 " .. missing .. "개") or ""))
    end
  end
end

-- (0.48.0) 던전 입구 근처 경고: 입구에서 ENT_NEAR야드 안에 들어왔는데 밖에서 받을 퀘스트(받을 수 있음·선행 필요)가
--   남았으면 채팅에 한 번 알림 (접속마다 던전당 한 번, 지난 레벨 던전 제외, 권장 레벨이 가깝거나 지금 갈 만한 던전만, /kqg 던전 off로 같이 꺼짐)
local ENT_NEAR = 200
local entTold = {}
local function CheckEntrance()
  local d0 = db()
  if not d0 or d0.dungeonNotice == false or not KQG.Measure then return end
  if IsInInstance then
    local ok, inside = pcall(IsInInstance)
    if ok and inside then return end
  end
  local level = UnitLevel("player") or 1
  -- 날개가 여러 개인 던전(입구가 같음)은 한 줄로 합침
  local groups, gorder = {}, {}
  for _, d in ipairs(DD) do
    if d.ent and not entTold[d.key] then
      local dist = KQG.Measure(d.ent[1], d.ent[2], d.ent[3])
      if dist and dist <= ENT_NEAR then
        entTold[d.key] = true
        local cls = Fit(d, level)
        local c = (cls == "good" or cls == "soon") and Readiness(d, (BuildRows(d)), level)
        if c and c.out + c.pre > 0 then
          local ek = d.ent[1] .. ":" .. d.ent[2] .. ":" .. d.ent[3]
          local g = groups[ek]
          if not g then g = { names = {}, out = 0, pre = 0 } groups[ek] = g gorder[#gorder + 1] = g end
          g.names[#g.names + 1] = DName(d)
          g.out, g.pre = g.out + c.out, g.pre + c.pre
        end
      end
    end
  end
  for _, g in ipairs(gorder) do
    local parts = {}
    if g.out > 0 then parts[#parts + 1] = "밖에서 받을 퀘스트 " .. g.out .. "개" end
    if g.pre > 0 then parts[#parts + 1] = "선행이 필요한 퀘스트 " .. g.pre .. "개" end
    Print(("|cffffd200%s|r 입구 근처예요. 들어가기 전에 %s가 남았어요. /kqg 던전 으로 확인하세요.")
      :format(table.concat(g.names, " · "), table.concat(parts, ", ")))
  end
end
local entF = CreateFrame("Frame")
local entT = 0
entF:SetScript("OnUpdate", function(_, el)
  entT = entT + (el or 0)
  if entT < 5 then return end
  entT = 0
  if InCombatLockdown and InCombatLockdown() then return end
  pcall(CheckEntrance)
end)

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LEVEL_UP")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:SetScript("OnEvent", function(_, e)
  C_Timer.After(e == "PLAYER_LEVEL_UP" and 3 or 15, function() pcall(CheckNotify) end)
end)

-- (0.47.0) 장비 평가 기억 비우기와 창 다시 그리기: 장비·가방·레벨·전리품 도우미 특성이 바뀌면 비우고,
--   읽는 중이던 아이템 정보가 오면 다시 그림 (창이 열려 있을 때만, 0.5초에 한 번)
local queued = false
local function Rerender()
  if queued or not (win and win:IsShown()) then return end
  queued = true
  C_Timer.After(0.5, function()
    queued = false
    if win and win:IsShown() and not (InCombatLockdown and InCombatLockdown()) then pcall(RenderRight) end
  end)
end
local jev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED", "PLAYER_LEVEL_UP", "GET_ITEM_INFO_RECEIVED", "PLAYER_LOGIN" }) do
  pcall(jev.RegisterEvent, jev, e)
end
jev:SetScript("OnEvent", function(_, e)
  if e == "PLAYER_LOGIN" then
    local api = rawget(_G, "LootAssistAPI")
    if type(api) == "table" and type(api.OnChange) == "function" then
      pcall(api.OnChange, function() judged = {} Rerender() end)
    end
    return
  end
  if e == "GET_ITEM_INFO_RECEIVED" then
    if judgePending > 0 then Rerender() end
    return
  end
  judged = {}
  Rerender()
end)

-- (0.47.0) 퀘스트 → 던전 이름 (추천 장비 카드가 "던전: …"으로 씀). DungeonData 순서로 처음 나온 던전
local qDungeon
KQG.DungeonOfQuest = function(id)
  if not qDungeon then
    qDungeon = {}
    for _, d in ipairs(DD) do
      for _, cq in ipairs(d.q or {}) do
        -- (0.68.0) 빠진 줄(D)·검증 대기는 그 던전 퀘스트로 답하지 않음
        local e = Cls(d, cq.id)
        if qDungeon[cq.id] == nil and not IsDrop(e) and not IsWait(e) then qDungeon[cq.id] = d end
      end
    end
  end
  local d = qDungeon[id]
  return d and DName(d) or nil
end

KQG.DungeonCommand = function(arg)
  local d = db()
  if arg == "off" then d.dungeonNotice = false; Print("던전 권장 알림 꺼짐")
  elseif arg == "on" then d.dungeonNotice = true; Print("던전 권장 알림 켜짐")
  else Toggle() end
end
KQG.DungeonEvaluate = Evaluate
-- (0.64.0) 비서용 읽기 전용 목록: 지금 레벨에 가기 좋은(good)·곧 갈(soon) 던전, 던전 창 왼쪽 목록과 같은 판정(Fit)·순서
--   { key, name, fit("good"|"soon"), fitText, rec(권장 레벨), lv = { 입장, 권장, 최고 } 복사본, done, total, ready(true/false), readyText }
--   공격대·개방 예정·모두 완료·레벨 지남·받을 퀘스트 없음은 뺍니다. 창·저장 자료는 건드리지 않습니다.
KQG.DungeonFitList = function(level)
  level = tonumber(level) or UnitLevel("player") or 1
  local out = {}
  for i, d in ipairs(DD) do
    if not d.raid and not d.up then
      local cls, rec, dn, tt = Fit(d, level)
      if cls == "good" or cls == "soon" then
        local rows = BuildRows(d)
        local ready, rtext = ReadyText(Readiness(d, rows, level))
        local lv
        if type(d.lv) == "table" then lv = { d.lv[1], d.lv[2], d.lv[3] } end
        out[#out + 1] = { key = d.key, name = DName(d), fit = cls, fitText = FitText(d, cls, rec, tt), rec = rec, lv = lv,
          done = dn, total = tt, ready = ready, readyText = rtext, i = i }
      end
    end
  end
  table.sort(out, function(a, b)
    if a.fit ~= b.fit then return a.fit == "good" end
    local la, lb = (a.lv and a.lv[1]) or 0, (b.lv and b.lv[1]) or 0
    if la ~= lb then return la < lb end
    return a.i < b.i
  end)
  for _, it in ipairs(out) do it.i = nil end
  return out
end
-- 이 지역 번호가 던전(공격대 제외)인지 (Cleanup.lua에서 씀)
local dungeonSet
KQG.IsDungeonZone = function(area)
  if not dungeonSet then
    dungeonSet = {}
    for _, d in ipairs(DUNGEONS) do dungeonSet[d[1]] = true end
  end
  if area == nil then return false end
  if START_ALIAS[area] then return true end
  return dungeonSet[ZONE_ALIAS[area] or area] == true
end

-- (0.78.0) 통합 창 모험 › 던전 넓은 배치 켜기/끄기 (MainPages.lua dungeon onDock). 떼면 600×540 원래 배치
function KQG.DungeonSetWide(on)
  DW.on = on and true or false
  DW.lrows = DW.on and (LROWS - 2) or LROWS
  if win then
    if win.legend then
      win.legend:ClearAllPoints()
      win.legend:SetPoint("TOPLEFT", 12, -62 - DW.lrows * ROW_H - 8)
    end
    if win.bg then win.bg:SetShown(not DW.on) end
    if win:IsShown() and sel then
      RenderLeft()
      RenderRight()
    end
  end
  return DW.on
end
KQG.DungeonWide = function() return DW.on, DW.lrows, ListBottom() end -- 시험용

-- (0.80.0) 통합 창 모험 › 던전 카드 페이지(KitPages.lua)용 읽기·조작 함수. 따로 뜨는 던전 창과 같은 판정·순서·상태(sel·view·expanded)를 씁니다.
--   화면을 그리지 않고 자료만 돌려줍니다. 길 안내·펼치기 같은 조작은 예전 창의 줄 누르기와 같은 규칙입니다.
local API = {}
KQG.DungeonAPI = API
function API.Ready() return #DD > 0 end
function API.DB() return db() end
function API.Level() return UnitLevel("player") or 1 end
-- 왼쪽 목록 순서(지금 가기 좋은 던전부터): { d, cls, dn, tt }
function API.Order(level) BuildOrder(level or API.Level()) return order end
function API.DName(d) return DName(d) end
function API.Fit(d, level) return Fit(d, level or API.Level()) end
function API.FitText(d, cls, rec, tt) return FitText(d, cls, rec, tt) end
function API.Sel()
  if not sel then sel = BestDungeon() end
  return SelD()
end
function API.SetSel(key)
  sel = key
  offset = 0
  local db_ = db()
  if db_ then db_.dungeonSel = key end
end
function API.EntGuided(d) return EntGuided(d) end
function API.GuideEntrance(d) return GuideEntrance(d) end
function API.QuestTip(owner, it) return QuestTip(owner, it) end
function API.DungeonTip(owner, d) return DungeonTip(owner, d) end
function API.Pending() return judgePending end
-- 탭: "mine" | "other" | "boss" (예전 창 탭 단추와 같음)
function API.SetTab(key)
  local db_ = db()
  if key == "other" then view.other = true
  else
    view.other = false
    if db_ then db_.dungeonFilter = key == "boss" and "boss" or "all" end
  end
end
-- 페이지가 닫힐 때 처음으로 (예전 창 OnHide와 같음)
function API.Reset() expanded = {} view.other = false view.wait = false end
-- 한 던전 화면 자료 (RenderRight와 같은 계산). 돌려주는 표:
--   d, cls, rec, fitText, info(입장·권장·입구 글), total, dn, got, nw, ready(true/false/nil), readyText,
--   cmp(추천이 있는 칸 수), tabs = { { key, label, n } ×3 }, active, list(구역 제목이 낀 화면 목록), empty(빈 목록 글)
function API.Snapshot(d)
  d = d or API.Sel()
  if not d then return nil end
  judgePending = 0
  local level = API.Level()
  local o = { d = d, level = level }
  local cls, rec, _, tt = Fit(d, level)
  o.cls, o.rec, o.fitText = cls, rec, FitText(d, cls, rec, tt)
  local info = {}
  if d.lv and d.lv[1] > 0 then info[#info + 1] = "입장 " .. d.lv[1] end
  if rec then info[#info + 1] = "권장 " .. rec end
  if d.ent and KQG.MapName then info[#info + 1] = "입구 " .. KQG.MapName(d.ent[1]) end
  if d.status == "beta" then info[#info + 1] = "베타 데이터" end
  o.info = table.concat(info, " · ")
  local filter = CurFilter()
  local all, dn, total = BuildRows(d)
  local otherFac = MyFaction() == "h" and "a" or "h"
  local orows, _, ototal = BuildRows(d, "all", otherFac)
  local rows = view.other and orows or all
  local got, nw, nb = 0, 0, 0
  for _, it in ipairs(all) do
    if not it.child and (it.state == "accepted" or it.state == "complete") then got = got + 1 end
    if not it.child and it.acc == "W" then nw = nw + 1 end
    if not it.child and RowBosses(d, it) then nb = nb + 1 end
  end
  o.total, o.dn, o.got, o.nw = total, dn, got, nw
  if total > 0 and dn < total then
    o.ready, o.readyText = ReadyText(Readiness(d, all, level))
  else
    o.readyText = total > 0 and "모든 던전 퀘스트를 끝냈습니다." or "받을 퀘스트 없음"
  end
  local cd, _, _, cev, cevn = SlotCompare(d, all)
  o.cmpData, o.cmpEV, o.cmpEVN = cd, cev, cevn
  o.cmp = #cd
  o.active = view.other and "other" or filter == "boss" and "boss" or "mine"
  o.tabs = { { "mine", FAC_NAME[MyFaction()], total }, { "other", FAC_NAME[otherFac], ototal }, { "boss", "보스별", nb } }
  if view.other then filter = "all" end
  local shownRows = rows
  if filter == "all" and not view.other then
    local fr = FollowRows(d, rows)
    if #fr > 0 then
      shownRows = {}
      for _, it in ipairs(rows) do shownRows[#shownRows + 1] = it end
      for _, it in ipairs(fr) do shownRows[#shownRows + 1] = it end
    end
  end
  o.list = DisplayList(d, shownRows, filter, view.wait)
  o.empty = #rows == 0 and (view.other and "상대 진영이 받을 던전 퀘스트가 없습니다."
    or total > 0 and "이 필터에 맞는 퀘스트가 없습니다." or "이 던전에서 내가 받을 퀘스트가 없습니다.") or nil
  return o
end
-- 퀘스트 줄 글: 제목, 둘째 줄(시작 아이템·추천 보상·놓치기 쉬움 앞머리 + 받는 곳·레벨 + 연계·선행), 상태 알약 { 글, 색(INK) } 또는 nil
function API.RowText(it, d, level)
  d = d or SelD()
  level = level or API.Level()
  local done = it.state == "done"
  local title = (it.child and ("ㄴ " .. it.num:gsub("^%d+_", "") .. "단계  ") or "") .. QTitle(it.id)
  local parts = {}
  local rb = not done and not it.view and BestReward(it.id)
  parts[1] = StarterText(it) -- (0.94.0) 보스별 보기에서만
  if rb then parts[#parts + 1] = "추천 보상 " .. rb.slot end
  if d and Missable(it, d) then parts[#parts + 1] = "놓치기 쉬움" end
  if not done then parts[#parts + 1] = SubText(it) end
  local third = not it.child and ThirdText(it)
  if third then parts[#parts + 1] = third end
  return title, table.concat(parts, " · "), RowPill(it, level), { reward = rb and true or false, miss = d and Missable(it, d) and true or false }
end
-- 줄 누르기 (예전 창과 같은 규칙). 돌려주는 값: true면 화면을 다시 그려야 함
function API.Click(it)
  if not it then return false end
  if it.wait then view.wait = not view.wait return true end
  if it.section then return false end
  if it.view and not it.header then return false end
  local d = SelD()
  if it.header then
    local k = (d and d.key or "") .. ":" .. it.id
    expanded[k] = not expanded[k]
    return true
  elseif it.state == "accepted" or it.state == "complete" then
    if not SetForcedTurnIn(it.id) then Print("이 퀘스트는 제출 위치 정보가 없습니다.") end
  elseif it.state ~= "done" and it.acc ~= "W" then
    if not SetForcedTo(it.id) then Print("이 퀘스트는 길 안내할 위치 정보가 없습니다.") end
  end
  return false
end
-- 칸별 장비 비교 툴팁 (snap = Snapshot 결과)
function API.CompareTip(owner, snap) return CompareTip(owner, snap) end
