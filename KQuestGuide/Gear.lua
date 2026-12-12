-- KQuestGuide 장비 추천 모듈
-- 퀘스트 보상 장비 중 지금 착용한 장비보다 좋은 것을 찾아, 받을 곳(선행 퀘스트 포함)을 안내합니다.
-- 점수는 직업/특성에서 정한 "역할"별 능력치 가중치로 계산하고, 근거(능력치 변화)를 같이 보여 줍니다.
-- 아이템 능력치를 아직 읽을 수 없는 보상은 계산하지 않고 "읽는 중"으로 둡니다. 추측하지 않습니다.
-- 명령어: /kqg gear (창)  /kqg gear role (역할 바꾸기)  /kqg gear off (안내 해제)  /kqg gear reset (관심없음 초기화)

local REW = KQG_REW or {}
local K = KQG
local F = K.F
local Q = K.Q

local gframe
local results = {}
-- 이 클라이언트에는 전역 아이템 함수가 없을 수 있어 C_Item 쪽도 함께 확인한다
local function InfoInstant(x)
  local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not f then return nil end
  return f(x)
end
local function ItemInfo(x)
  local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if not f then return nil end
  return f(x)
end
local function ItemCount(x, bank)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  if not f then return 0 end
  return f(x, bank) or 0
end
local pendingCount = 0
local stat = {}
local gearDirty = true
local lastEval = 0
local offset = 0
local tab = "rec"
local lastEq = {}
local ROWS = 7

local function db() return K.DB() end
local function Print(t) K.Print(t) end

-- 역할 / 가중치 ----------------------------------------------------------------

local ROLE_ORDER = { "melee_str", "melee_agi", "melee_hyb", "hunter", "caster", "healer", "tank" }
local ROLE_NAME = {
  melee_str = "근접(힘)", melee_agi = "근접(민첩)", melee_hyb = "근접(혼합)", hunter = "원거리 물리",
  caster = "주문 딜러", healer = "치유", tank = "탱커",
}
local W = {
  melee_str = { STR = 1, AGI = 0.6, STA = 0.3, ARMOR = 0.02, DPS = 3, AP = 0.5, CRIT = 0.8, HIT = 0.8 },
  melee_agi = { STR = 0.4, AGI = 1, STA = 0.3, ARMOR = 0.02, DPS = 3, AP = 0.5, CRIT = 0.8, HIT = 0.8, DODGE = 0.3 },
  melee_hyb = { STR = 0.8, AGI = 0.8, INT = 0.3, STA = 0.3, ARMOR = 0.02, DPS = 3, AP = 0.5, CRIT = 0.8, HIT = 0.8, SP = 0.2 },
  hunter = { AGI = 1, STR = 0.1, INT = 0.35, STA = 0.3, ARMOR = 0.02, DPS = 3, AP = 0.5, RAP = 0.5, CRIT = 0.8, HIT = 0.8, MP5 = 0.3 },
  caster = { INT = 1, SPI = 0.3, STA = 0.4, ARMOR = 0.02, DPS = 0.3, SP = 0.8, CRIT = 0.8, HIT = 0.8, MP5 = 0.4 },
  healer = { INT = 1, SPI = 0.8, STA = 0.4, ARMOR = 0.02, DPS = 0.2, SP = 0.8, HEAL = 0.8, MP5 = 0.8, CRIT = 0.5 },
  tank = { STA = 1, STR = 0.4, AGI = 0.4, ARMOR = 0.05, DPS = 0.5, DEFENSE = 1, DODGE = 1, PARRY = 1, BLOCK = 0.5 },
}
local STAT_LABEL = {
  STR = "힘", AGI = "민첩성", STA = "체력", INT = "지능", SPI = "정신력", ARMOR = "방어도", DPS = "초당 공격력",
  AP = "전투력", CRIT = "치명타", HIT = "적중", SP = "주문력", MP5 = "마나 회복", DEFENSE = "방어 숙련",
  DODGE = "회피", PARRY = "무기 막기", BLOCK = "방패 막기",
  RAP = "원거리 전투력", HEAL = "치유량", FIRE = "화염 공격력", FROST = "냉기 공격력", SHADOW = "암흑 공격력",
  NATURE = "자연 공격력", ARCANE = "비전 공격력", HOLY = "신성 공격력",
}
-- (0.43.1) 계열 주문 공격력: 주문 딜러 역할에서 그 직업이 쓰는 계열만 주문력과 같은 값으로 셉니다.
--   특성 줄기 번호를 읽었으면 그 줄기의 계열, 못 읽었으면 직업의 모든 계열.
local SCHOOL_OF = {
  MAGE = { { "ARCANE" }, { "FIRE" }, { "FROST" } },
  WARLOCK = { { "SHADOW" }, { "SHADOW" }, { "SHADOW", "FIRE" } },
  PRIEST = { {}, {}, { "SHADOW" } },
  SHAMAN = { { "NATURE" }, {}, {} },
  DRUID = { { "NATURE", "ARCANE" }, {}, {} },
}

-- 특성 트리의 세 줄기 순서(왼쪽→오른쪽)에 대응하는 기본 역할. 맞지 않으면 /kqg gear role 로 바꾸세요.
local SPEC_ROLE = {
  WARRIOR = { "melee_str", "melee_str", "tank" },
  PALADIN = { "healer", "tank", "melee_str" },
  HUNTER = { "hunter", "hunter", "hunter" },
  ROGUE = { "melee_agi", "melee_agi", "melee_agi" },
  PRIEST = { "healer", "healer", "caster" },
  SHAMAN = { "caster", "melee_hyb", "healer" },
  MAGE = { "caster", "caster", "caster" },
  WARLOCK = { "caster", "caster", "caster" },
  DRUID = { "caster", "melee_agi", "healer" },
}

local function ClassToken()
  local _, token = UnitClass("player")
  return token
end

-- 활성 특성 트리에서 줄기별 투자 포인트를 읽어 가장 많은 줄기를 돌려줍니다.
local function SpecIndex()
  local ok, idx, sums = pcall(function()
    local cfg = C_ClassTalents.GetActiveConfigID()
    local info = C_Traits.GetConfigInfo(cfg)
    local tree = info.treeIDs[1]
    local nodes = C_Traits.GetTreeNodes(tree)
    local infos, minX, maxX = {}, 1e9, -1e9
    for _, id in ipairs(nodes) do
      local ni = C_Traits.GetNodeInfo(cfg, id)
      if ni and type(ni.posX) == "number" then
        infos[#infos + 1] = ni
        if ni.posX < minX then minX = ni.posX end
        if ni.posX > maxX then maxX = ni.posX end
      end
    end
    local third = (maxX - minX) / 3
    local s = { 0, 0, 0 }
    for _, ni in ipairs(infos) do
      local r = ni.currentRank or 0
      if r > 0 then
        local t = 1
        if ni.posX >= minX + 2 * third then t = 3 elseif ni.posX >= minX + third then t = 2 end
        s[t] = s[t] + r
      end
    end
    local best, bv = nil, 0
    for i = 1, 3 do if s[i] > bv then best, bv = i, s[i] end end
    return best, s
  end)
  if ok then return idx, sums end
  return nil
end

local function CurrentRole()
  local d = db()
  if d and d.gearRole and W[d.gearRole] then return d.gearRole, "수동" end
  local list = SPEC_ROLE[ClassToken() or ""]
  if not list then return "melee_str", "기본" end
  local idx = SpecIndex()
  if idx and list[idx] then return list[idx], "특성 " .. idx .. "번 줄기" end
  return list[1], "특성 읽기 실패(기본값)"
end

-- (0.43.1) 역할 가중치 + 주문 딜러면 직업·특성의 계열 공격력. 결과는 역할마다 새 표(W는 고치지 않음)
local function RoleWeights(role)
  local base = W[role] or W.melee_str
  if role ~= "caster" then return base end
  local by = SCHOOL_OF[ClassToken() or ""]
  if not by then return base end
  local w = {}
  for k, v in pairs(base) do w[k] = v end
  local idx = SpecIndex()
  local lists = (idx and by[idx] and #by[idx] > 0) and { by[idx] } or by
  for _, l in ipairs(lists) do
    for _, s in ipairs(l) do w[s] = base.SP or 0 end
  end
  return w
end

-- (0.44.0) 전리품 도우미(LootAssist 0.10.0+) 연동 --------------------------------------
-- 공개 함수 LootAssistAPI가 있고 /전리품 창에서 주 특성을 골랐으면 그 평가(wowsims 가중치, 가방 장비 비교,
-- 고유 장착, 적중 상한, 주 방어구)를 씁니다. 없거나 옛 버전, 특성 미선택, 오류, db.gearLA == false면 위 자체 점수.
local LA_BID = { BID_STRONG = "1순위", BID = "2순위", BID_WEAK = "2순위(약함)" }
local function LAApi()
  local d = db()
  if d and d.gearLA == false then return nil, "off" end
  local api = rawget(_G, "LootAssistAPI")
  if type(api) ~= "table" or type(api.version) ~= "number" or api.version < 1
    or type(api.GetSpec) ~= "function" or type(api.Evaluate) ~= "function" then return nil, "none" end
  local ok, spec = pcall(api.GetSpec)
  if not ok or type(spec) ~= "table" then return nil, "nospec" end
  return api, spec
end
local function LAEval(api, id)
  local ok, r = pcall(api.Evaluate, id, { ignoreEquipped = true })
  if ok and type(r) == "table" then return r end
  return nil
end
-- (0.61.0) 전리품 도우미 BiS 꼬리표(표시만): LootAssistAPI.BiS가 있고 계산해 둔 순위에서 칸별 3위 안이면 { text, list }.
--   없거나 옛 버전·db.gearLA == false·오류면 nil (지금과 같음)
local function BisInfo(id)
  local d = db()
  if d and d.gearLA == false then return nil end
  local api = rawget(_G, "LootAssistAPI")
  if type(api) ~= "table" or type(api.BiS) ~= "function" then return nil end
  local ok, r = pcall(api.BiS, id)
  if ok and type(r) == "table" and type(r.text) == "string" then return r end
  return nil
end
local BIS_TAG = "  |cffffd100[BiS]|r"
-- (0.48.0) 부 특성 기준(db.gearLASpec == "S"): 전리품 도우미의 부 특성 점수 차(deltaS, LootAssist 0.10.2+)를 씁니다.
--   부 특성을 안 골랐거나 옛 LootAssist라 deltaS가 없으면 주 특성 기준 그대로.
local function UseSecondary()
  local d = db()
  return d and d.gearLASpec == "S" or false
end
-- 전리품 도우미 평가 → 점수 차, 지금 장비 점수. 차비 판정은 개선 부족(0)으로 셈
local function LAScore(r)
  if UseSecondary() and type(r.deltaS) == "number" then
    return ((LA_BID[r.verdict] or r.deltaS > 0) and r.deltaS or 0), r.curS
  end
  return (LA_BID[r.verdict] and (r.deltaP or r.delta or 0) or 0), (r.curP or r.cur)
end

-- 아이템 능력치 -------------------------------------------------------------------

local function StatsFn()
  return (C_Item and C_Item.GetItemStats) or GetItemStats
end

local function Category(key)
  if string.find(key, "STRENGTH", 1, true) then return "STR" end
  if string.find(key, "AGILITY", 1, true) then return "AGI" end
  if string.find(key, "STAMINA", 1, true) then return "STA" end
  if string.find(key, "INTELLECT", 1, true) then return "INT" end
  if string.find(key, "SPIRIT", 1, true) then return "SPI" end
  if key == "RESISTANCE0_NAME" then return "ARMOR" end
  if string.find(key, "DAMAGE_PER_SECOND", 1, true) then return "DPS" end
  if string.find(key, "SPELL_POWER", 1, true) or string.find(key, "SPELL_DAMAGE", 1, true)
    or string.find(key, "HEALING_POWER", 1, true) then return "SP" end
  -- (0.43.1) 치유량(ITEM_MOD_SPELL_HEALING_DONE_SHORT), 계열 공격력(ITEM_MOD_FIRE_DAMAGE_DONE_SHORT 등), 원거리 전투력
  if string.find(key, "SPELL_HEALING", 1, true) then return "HEAL" end
  local school = string.match(key, "^ITEM_MOD_(%u+)_DAMAGE_DONE")
  if school == "FIRE" or school == "FROST" or school == "SHADOW" or school == "NATURE" or school == "ARCANE"
    or school == "HOLY" then return school end
  if string.find(key, "RANGED_ATTACK_POWER", 1, true) then return "RAP" end
  if string.find(key, "ATTACK_POWER", 1, true) then return "AP" end
  if string.find(key, "CRIT", 1, true) then return "CRIT" end
  if string.find(key, "_HIT_", 1, true) or string.find(key, "HIT_RATING", 1, true) then return "HIT" end
  if string.find(key, "MANA_REGENERATION", 1, true) or string.find(key, "MP5", 1, true) then return "MP5" end
  if string.find(key, "DEFENSE", 1, true) then return "DEFENSE" end
  if string.find(key, "DODGE", 1, true) then return "DODGE" end
  if string.find(key, "PARRY", 1, true) then return "PARRY" end
  if string.find(key, "BLOCK", 1, true) then return "BLOCK" end
  return nil
end

-- 능력치를 분류별 합계로 바꿉니다.
local function Bucket(stats)
  local b = {}
  for k, v in pairs(stats or {}) do
    local c = Category(k)
    if c and type(v) == "number" then b[c] = (b[c] or 0) + v end
  end
  return b
end

-- (0.43.1) 툴팁 "착용 효과:" 문장의 치명타·적중 (LootAssist ItemReader와 같은 규칙).
--   % 문장은 레이팅으로 바꿔(치명타 14, 적중 10 = 1%) 능력치 키 값을 대신합니다(같은 효과를 두 번 세지 않음).
local RATING_PER_PCT = { CRIT = 14, HIT = 10 }
local function IsSecret(v)
  if not issecretvalue then return false end
  local ok, r = pcall(issecretvalue, v)
  return ok and r
end
local function TipStats(link, b)
  if not (C_TooltipInfo and C_TooltipInfo.GetHyperlink) then return b end
  local ok, data = pcall(C_TooltipInfo.GetHyperlink, link)
  if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return b end
  local got = {}
  for _, line in ipairs(data.lines) do
    local t = line.leftText
    if type(t) == "string" and not IsSecret(t) and string.find(t, "^착용 효과:") then
      local crit = string.match(t, "치명타[^%d]*(%d+%.?%d*)%%")
      local critR = not crit and string.match(t, "치명타[^%d]*%+(%d+)")
      local hit = not crit and not critR and string.match(t, "적중[^%d]*(%d+%.?%d*)%%")
      local hitR = not crit and not critR and not hit and string.match(t, "적중[^%d]*%+(%d+)")
      if crit then got.CRIT = (got.CRIT or 0) + tonumber(crit) * RATING_PER_PCT.CRIT
      elseif critR then got.CRIT = (got.CRIT or 0) + tonumber(critR)
      elseif hit then got.HIT = (got.HIT or 0) + tonumber(hit) * RATING_PER_PCT.HIT
      elseif hitR then got.HIT = (got.HIT or 0) + tonumber(hitR) end
    end
  end
  for c, v in pairs(got) do b[c] = v end
  return b
end

local function ScoreOf(bucket, weights)
  local s = 0
  for c, v in pairs(bucket) do s = s + v * (weights[c] or 0) end
  return s
end

local cache = {}
-- 후보 아이템 능력치. 서버에서 아직 안 왔으면 nil(읽는 중).
local function ItemBucket(id)
  local c = cache[id]
  if c then return c end
  if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
  local name = ItemInfo(id)
  if not name then return nil end
  local fn = StatsFn()
  if not fn then return nil end
  local t = fn("item:" .. id)
  if type(t) ~= "table" then return nil end
  c = TipStats("item:" .. id, Bucket(t))
  cache[id] = c
  return c
end

local linkCache = {} -- (0.43.1) 낀 장비 링크별 능력치(툴팁을 매번 읽지 않게)
local function LinkBucket(link)
  local fn = StatsFn()
  if not fn or not link or IsSecret(link) then return {} end
  if linkCache[link] then return linkCache[link] end
  local ok, t = pcall(fn, link)
  if ok and type(t) == "table" then
    local b = TipStats(link, Bucket(t))
    linkCache[link] = b
    return b
  end
  return {}
end

-- 착용 부위 -----------------------------------------------------------------------

local SLOT_OF = {
  INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 },
  INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 },
  INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 },
  INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_2HWEAPON = { 16, 17 }, INVTYPE_WEAPON = { 16, 17 },
  INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 }, INVTYPE_HOLDABLE = { 17 },
  INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 },
}
local SLOT_NAME = {
  [1] = "머리", [2] = "목", [3] = "어깨", [5] = "가슴", [6] = "허리", [7] = "다리", [8] = "발", [9] = "손목",
  [10] = "손", [11] = "반지", [12] = "반지", [13] = "장신구", [14] = "장신구", [15] = "등",
  [16] = "주무기", [17] = "보조무기", [18] = "원거리",
}
local LOC_NAME = {
  INVTYPE_2HWEAPON = "양손 무기", INVTYPE_WEAPON = "한손 무기", INVTYPE_WEAPONMAINHAND = "주무기",
  INVTYPE_WEAPONOFFHAND = "보조 무기", INVTYPE_SHIELD = "방패", INVTYPE_HOLDABLE = "보조 장비",
}

local function SlotLabel(loc)
  if LOC_NAME[loc] then return LOC_NAME[loc] end
  local s = SLOT_OF[loc]
  return s and SLOT_NAME[s[1]] or "?"
end

-- 현재 장비 중 후보와 비교할 대상(점수, 능력치 합계)
local function Equipped(loc, weights)
  local slots = SLOT_OF[loc]
  if not slots then return 0, {} end
  local function one(slot)
    local link = GetInventoryItemLink("player", slot)
    if not link then return nil end
    local b = LinkBucket(link)
    return ScoreOf(b, weights), b
  end
  if loc == "INVTYPE_FINGER" or loc == "INVTYPE_TRINKET" then
    local s1, b1 = one(slots[1])
    local s2, b2 = one(slots[2])
    if not s1 or not s2 then return 0, {} end -- 빈 칸이 있으면 비교 대상 없음
    if s1 <= s2 then return s1, b1 end
    return s2, b2
  end
  if loc == "INVTYPE_2HWEAPON" then
    local s1, b1 = one(16)
    local s2, b2 = one(17)
    local merged, sc = {}, 0
    for _, bb in ipairs({ b1 or {}, b2 or {} }) do
      for c, v in pairs(bb) do merged[c] = (merged[c] or 0) + v end
    end
    return (s1 or 0) + (s2 or 0), merged
  end
  if loc == "INVTYPE_WEAPON" then
    local s1, b1 = one(16)
    local link2 = GetInventoryItemLink("player", 17)
    local dual = false
    if link2 then
      local _, _, _, l2 = InfoInstant(link2)
      dual = (l2 == "INVTYPE_WEAPON" or l2 == "INVTYPE_WEAPONOFFHAND")
    end
    if dual then
      local s2, b2 = one(17)
      if s1 and s2 then
        if s2 < s1 then return s2, b2 end
        return s1, b1
      end
    end
    return s1 or 0, b1 or {}
  end
  local s, b = one(slots[1])
  return s or 0, b or {}
end

-- 착용 가능 판정 ---------------------------------------------------------------------

local WEAPON_OK = {
  WARRIOR = { [0] = 1, 1, [4] = 1, [5] = 1, [6] = 1, [7] = 1, [8] = 1, [10] = 1, [13] = 1, [15] = 1, [2] = 1, [3] = 1, [16] = 1, [18] = 1 },
  PALADIN = { [0] = 1, 1, [4] = 1, [5] = 1, [6] = 1, [7] = 1, [8] = 1 },
  HUNTER = { [0] = 1, 1, [2] = 1, [3] = 1, [6] = 1, [7] = 1, [8] = 1, [10] = 1, [13] = 1, [15] = 1, [18] = 1, [16] = 1 },
  ROGUE = { [0] = 1, [2] = 1, [3] = 1, [4] = 1, [7] = 1, [13] = 1, [15] = 1, [16] = 1, [18] = 1 },
  PRIEST = { [4] = 1, [10] = 1, [15] = 1, [19] = 1 },
  SHAMAN = { [0] = 1, 1, [4] = 1, [5] = 1, [10] = 1, [13] = 1, [15] = 1 },
  MAGE = { [7] = 1, [10] = 1, [15] = 1, [19] = 1 },
  WARLOCK = { [7] = 1, [10] = 1, [15] = 1, [19] = 1 },
  DRUID = { [4] = 1, [5] = 1, [6] = 1, [10] = 1, [13] = 1, [15] = 1 },
}
local ARMOR_MAX = { WARRIOR = 4, PALADIN = 4, HUNTER = 3, SHAMAN = 3, ROGUE = 2, DRUID = 2, PRIEST = 1, MAGE = 1, WARLOCK = 1 }
local SHIELD_OK = { WARRIOR = 1, PALADIN = 1, SHAMAN = 1 }

local function BestArmorTier(level)
  local tok = ClassToken()
  local mx = ARMOR_MAX[tok] or 1
  if (tok == "WARRIOR" or tok == "PALADIN") and level < 40 then return 3 end
  if (tok == "HUNTER" or tok == "SHAMAN") and level < 40 then return 2 end
  return mx
end

local RELIC_CLASS = { [7] = "PALADIN", [8] = "DRUID", [9] = "SHAMAN" } -- 성서 / 우상 / 토템

local function Usable(it, level)
  local cls, sub = it[4], it[5]
  local tok = ClassToken()
  if cls == 2 then
    local ok = WEAPON_OK[tok]
    return ok and ok[sub] and true or false
  end
  if cls == 4 then
    -- (0.43.1) 망토는 분류가 천(4, 1)이라도 누구나 낍니다
    local _, _, _, loc = InfoInstant(it[1])
    if loc == "INVTYPE_CLOAK" then return true end
    if RELIC_CLASS[sub] then return RELIC_CLASS[sub] == tok end
    if sub == 6 then return SHIELD_OK[tok] and true or false end
    if sub >= 1 and sub <= 4 then return sub == BestArmorTier(level) end
    return true -- 장신구, 반지, 목걸이 등
  end
  return false
end

-- 퀘스트 판정 ------------------------------------------------------------------------

local function BasicOk(id, level, range)
  local r = Q[id]
  if not r then return false end
  local d = db()
  if d.skipped[id] or (K.autoSkip and K.autoSkip[id]) or (d.gearIgnore and d.gearIgnore[id]) then return false end
  if r[F.MIN] and r[F.MIN] > level + range then return false end
  if r[F.MAXLVL] and level > r[F.MAXLVL] then return false end
  if r[F.FLAGS] and math.floor(r[F.FLAGS]) % 2 == 1 then return false end
  if r.bl and K.Hidden and K.Hidden(id) then return false end -- (0.31.1) 받을 수 없음·닫힌 축제
  if r[F.PARENT] then return false end
  if not K.Bit(r[F.RACES], K.RaceBit()) then return false end
  if not K.Bit(r[F.CLASSES], K.ClassBit()) then return false end
  local s = r[F.START]
  local fr = s and s[7]
  if fr and fr ~= "" and not string.find(fr, K.Faction(), 1, true) then return false end
  if r[F.EXCL] then
    for _, p in ipairs(r[F.EXCL]) do
      if K.IsDone(p) or K.InLog(p) then return false end
    end
  end
  return true
end

-- 이 퀘스트까지 가는 선행 퀘스트 사슬(처음 받을 곳부터). 불가능하면 nil.
local function Chain(id, level, range, depth)
  if depth > 8 then return nil end
  local r = Q[id]
  if not r then return nil end
  if K.InLog(id) then return { id } end
  if not BasicOk(id, level, range + 10 * depth) then return nil end
  local unmet = {}
  if r[F.PREG] then
    for _, p in ipairs(r[F.PREG]) do
      if not K.IsDone(p) then unmet[#unmet + 1] = p end
    end
  end
  if r[F.PRES] then
    local any = false
    for _, p in ipairs(r[F.PRES]) do
      if K.IsDone(p) then any = true break end
    end
    if not any then
      for _, p in ipairs(r[F.PRES]) do unmet[#unmet + 1] = p end
    end
  end
  if #unmet == 0 then
    local s = r[F.START]
    if not s or not s[3] then return nil end
    return { id }
  end
  for _, p in ipairs(unmet) do
    local sub = Chain(p, level, range, depth + 1)
    if sub then
      sub[#sub + 1] = id
      return sub
    end
  end
  return nil
end

-- 사슬에서 지금 해야 할 행동(받기/제출)의 위치
local function Action(chain)
  for _, id in ipairs(chain) do
    local r = Q[id]
    if K.InLog(id) then
      local e = r[F.END]
      if e and e[3] then
        return id, "turnin", e
      end
    else
      local s = r[F.START]
      if s and s[3] then return id, "accept", s end
    end
  end
  return nil
end

-- 평가 -------------------------------------------------------------------------------

local function Grade(diff, eq)
  if eq <= 0 then
    if diff >= 6 then return "높음", "ff66ff66" end
    return "보통", "ffffd100"
  end
  local pct = diff / eq
  if pct >= 0.4 and diff >= 8 then return "매우 높음", "ff33ff99" end
  if pct >= 0.2 and diff >= 4 then return "높음", "ff66ff66" end
  if diff >= 1 then return "보통", "ffffd100" end
  return "낮음", "ffaaaaaa"
end

-- (0.42.0) 능력치 변화 목록 (가중치를 곱한 영향이 큰 순서, 최대 n개): { c, d, text }
local function DiffList(cb, eb, weights, n)
  local cats, list = {}, {}
  for c in pairs(cb or {}) do cats[c] = true end
  for c in pairs(eb or {}) do cats[c] = true end
  for c in pairs(cats) do
    local delta = ((cb or {})[c] or 0) - ((eb or {})[c] or 0)
    local w = weights[c] or 0
    if delta ~= 0 and w > 0 then list[#list + 1] = { c = c, d = delta, v = math.abs(delta * w) } end
  end
  table.sort(list, function(a, b) return a.v > b.v end)
  local out = {}
  for i = 1, math.min(n or 3, #list) do
    local e = list[i]
    local v = e.d
    if math.floor(v) ~= v then v = string.format("%.1f", v) end
    e.text = (STAT_LABEL[e.c] or e.c) .. " " .. (e.d > 0 and "+" or "") .. v
    out[#out + 1] = e
  end
  return out
end

local function DiffText(cb, eb, weights)
  local parts = {}
  local cats = {}
  for c in pairs(cb) do cats[c] = true end
  for c in pairs(eb) do cats[c] = true end
  local list = {}
  for c in pairs(cats) do
    local delta = (cb[c] or 0) - (eb[c] or 0)
    local w = weights[c] or 0
    if delta ~= 0 and w > 0 then list[#list + 1] = { c = c, d = delta, v = math.abs(delta * w) } end
  end
  table.sort(list, function(a, b) return a.v > b.v end)
  for i = 1, math.min(3, #list) do
    local e = list[i]
    local v = e.d
    if math.floor(v) ~= v then v = string.format("%.1f", v) end
    parts[#parts + 1] = (STAT_LABEL[e.c] or e.c) .. " " .. (e.d > 0 and "+" or "") .. v
  end
  return table.concat(parts, ", ")
end

local function Evaluate()
  local d = db()
  if not d then return end
  d.skipped = d.skipped or {}
  d.gearIgnore = d.gearIgnore or {}
  K.ReadLog()
  local level = UnitLevel("player") or 1
  local range = d.gearRange or 2
  local role = CurrentRole()
  local weights = RoleWeights(role)
  local la, laSpec = LAApi()
  local tmp = {}
  pendingCount = 0
  stat = { total = 0, done = 0, lvl = 0, items = 0, req = 0, unusable = 0, slot = 0, owned = 0, pend = 0, weak = 0, nochain = 0, nomap = 0, ok = 0, level = level, role = role,
    la = la and laSpec.primary or laSpec }

  for qid, items in pairs(REW) do
    local r = Q[qid]
    stat.total = stat.total + 1
    if r and K.IsDone(qid) then stat.done = stat.done + 1 end
    if r and (r[F.LVL] or 0) > level + range + 3 then stat.lvl = stat.lvl + 1 end
    if r and not K.IsDone(qid) and (r[F.LVL] or 0) <= level + range + 3 then
      local best
      for _, it in ipairs(items) do
        stat.items = stat.items + 1
        local req = it[3] > 0 and it[3] or (r[F.MIN] or 0)
        if req > level + range then stat.req = stat.req + 1 end
        -- (0.44.0) 연동 중에는 착용 가능 판정도 전리품 도우미가 함(주 방어구가 아니면 한 단계 낮춤)
        local usable = req <= level + range and (la ~= nil or Usable(it, level))
        if req <= level + range and not usable then stat.unusable = stat.unusable + 1 end
        if usable then
          local _, _, _, loc = InfoInstant(it[1])
          if not (loc and SLOT_OF[loc]) then stat.slot = stat.slot + 1
          elseif ItemCount(it[1], true) ~= 0 then stat.owned = stat.owned + 1 end
          if loc and SLOT_OF[loc] and ItemCount(it[1], true) == 0 then
            local cb = ItemBucket(it[1])
            local r = cb and la and LAEval(la, it[1])
            -- 전리품 도우미 평가가 오류면(r = nil) 그 아이템만 자체 점수
            if not cb or (r and r.loading) then
              pendingCount = pendingCount + 1
              stat.pend = stat.pend + 1
            elseif r and (not r.eligible or r.notGear) then
              stat.unusable = stat.unusable + 1
            else
              local es, eb = Equipped(loc, weights)
              local diff
              if r then
                -- 차비 판정은 개선 부족으로 셈. 점수는 주 특성 기준(deltaP): 부 특성으로만 입찰인 아이템
                -- (예: 고양 주술사의 복원용 지팡이)은 주 특성 점수가 오르지 않으면 개선 부족
                -- (0.48.0) 부 특성 기준을 고르면 부 특성 점수 차(LAScore)
                local cur
                diff, cur = LAScore(r)
                es = cur or es
              else
                diff = ScoreOf(cb, weights) - es
              end
              if not best or diff > best.diff then
                best = { id = it[1], loc = loc, diff = diff, eq = es, cb = cb, eb = eb, req = req, la = r or nil }
              end
            end
          end
        end
      end
      if best and best.diff < 1 then stat.weak = stat.weak + 1 end
      if best and best.diff >= 1 then
        local chain = Chain(qid, level, range, 0)
        if not chain then stat.nochain = stat.nochain + 1 end
        if chain then
          local aq, kind, loc = Action(chain)
          -- (0.38.1) (-1, -1)은 인스턴스 안이라 좌표 없음 → 안내할 위치 없음으로 셈
          local map = loc and type(loc[4]) == "number" and loc[4] >= 0 and K.UiMapOf(loc[3])
          if not (aq and map) then stat.nomap = stat.nomap + 1 end
          if aq and map then
            stat.ok = stat.ok + 1
            best.qid = qid
            best.chain = chain
            best.actionQuest = aq
            best.kind = kind
            best.loc = best.loc
            best.target = loc
            best.map = map
            -- (0.44.0) 획득 가치 = 점수 차 ÷ 연계 길이 ÷ 거리(같은 지도면 3000야드마다 1배 더, 다른 지도는 1.25배)
            local dist = K.Measure and K.Measure(map, loc[4], loc[5])
            best.dist = dist
            best.value = best.diff / (1 + 0.12 * (#chain - 1)) / (dist and (1 + dist / 3000) or 1.25)
            tmp[#tmp + 1] = best
          end
        end
      end
    end
  end

  -- 같은 아이템을 주는 퀘스트가 여럿이면 가장 짧은 경로만 남김
  table.sort(tmp, function(a, b) return a.value > b.value end)
  local seen, out = {}, {}
  for _, e in ipairs(tmp) do
    if not seen[e.id] then
      seen[e.id] = true
      out[#out + 1] = e
    end
  end
  results = out
  gearDirty = false
  lastEval = GetTime()
end

-- 목적지 안내 --------------------------------------------------------------------------

local function Target(e)
  local loc = e.target
  local aq = Q[e.actionQuest]
  local label = (e.kind == "turnin" and "[제출] " or "[수락] ") .. aq[F.NAME]
  K.SetForced({ kind = e.kind, key = "gear" .. e.qid, loc = loc, map = e.map, quests = { e.actionQuest }, label = label })
  Print("안내 시작: " .. label .. " - " .. loc[6] .. " (" .. string.format("%.0f, %.0f", loc[4], loc[5]) .. ", " .. K.MapName(e.map) .. ")")
end

-- 창 -----------------------------------------------------------------------------------
-- (0.42.0) 새 모양: 고른 추천 하나를 크게 보여 주는 카드 + 다른 추천 목록 + 교체 기록 탭 (색·도우미는 Skin.lua)

local S = K.Skin
local INK = S.INK
local GW, GPAD = 340, 14
local GIW = GW - GPAD * 2      -- 안쪽 너비 312
local NL = 6                   -- 다른 추천 줄 수
local NL_MAX = 14              -- (0.78.0) 메인 창 넓은 배치에서 오른쪽 목록 줄 수
local nl = NL                  -- 지금 보이는 줄 수 (따로 뜬 창 6, 넓은 배치 14)
local wide = false             -- (0.78.0) 메인 창 안 넓은 배치
local LOGN = 7                 -- 교체 기록 줄 수
local rows, logRows = {}, {}
local selKey                   -- 카드에 보여 줄 추천 (아이템 번호..":"..퀘스트 번호)

local function Hex(c)
  return string.format("ff%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end
local function Col(c, t) return "|c" .. Hex(c) .. t .. "|r" end

local function RoleLine()
  local api, spec = LAApi()
  if api then
    if UseSecondary() and spec.secondary then
      return "기준: |cff7db8ff전리품 도우미 부 특성 " .. tostring(spec.secondaryName or spec.secondary) .. "|r"
    end
    return "기준: |cff7db8ff전리품 도우미 " .. tostring(spec.primaryName or spec.primary) .. "|r (" .. (spec.sim and "시뮬 가중치" or "추정 가중치") .. ")"
  end
  local role, why = CurrentRole()
  return "역할: |cff7db8ff" .. (ROLE_NAME[role] or role) .. "|r (" .. why .. ")"
end

local function ItemLinkOf(id)
  local _, link = ItemInfo(id)
  return link or ("아이템 " .. id)
end

local function IconOf(id)
  local _, _, _, _, icon = InfoInstant(id)
  return icon or 134400
end

-- 링크에서 [ ] 빼고 이름만 (색은 그대로)
local function Plain(link)
  return (tostring(link):gsub("%[(.-)%]", "%1"))
end

-- 비교 대상으로 쓴 지금 장비 링크 (Equipped와 같은 기준)
local function EquippedLink(loc, weights)
  local slots = SLOT_OF[loc]
  if not slots then return nil end
  local function sc(slot)
    local link = GetInventoryItemLink("player", slot)
    if not link then return nil end
    return ScoreOf(LinkBucket(link), weights), link
  end
  if loc == "INVTYPE_FINGER" or loc == "INVTYPE_TRINKET" or loc == "INVTYPE_WEAPON" then
    local s1, l1 = sc(slots[1])
    local s2, l2 = sc(slots[2])
    if loc == "INVTYPE_WEAPON" and l2 then
      local _, _, _, t2 = InfoInstant(l2)
      if not (t2 == "INVTYPE_WEAPON" or t2 == "INVTYPE_WEAPONOFFHAND") then s2, l2 = nil, nil end
    end
    if s1 and s2 then return (s2 < s1) and l2 or l1 end
    return l1 or l2
  end
  return GetInventoryItemLink("player", slots[1])
end

local GRADE_INK = { ["매우 높음"] = INK.good, ["높음"] = INK.good, ["보통"] = INK.warn, ["낮음"] = INK.off,
  ["1순위"] = INK.good, ["2순위"] = INK.good, ["2순위(약함)"] = INK.warn }
-- (0.44.0) 전리품 도우미 평가가 있으면 그 판정(1순위·2순위·2순위(약함)), 없으면 자체 등급
local function GradeOf(e)
  -- (0.48.0) 부 특성 기준이면 판정 이름(주 특성 기준) 대신 점수 차로 등급
  if e.la and LA_BID[e.la.verdict] and not (UseSecondary() and type(e.la.deltaS) == "number") then return LA_BID[e.la.verdict] end
  return (Grade(e.diff, e.eq))
end

-- (0.47.0) 아이템 하나를 추천 장비와 같은 기준(전리품 도우미 평가 → 없으면 자체 점수)으로 평가. 던전 창(Dungeon.lua)이 씀.
--   반환: { id, loc, slot, diff(주 특성 기준 점수 차), eq(지금 장비 점수), la, grade, good(diff >= 1), needLevel } 또는
--         nil, "loading"(아이템 정보 읽는 중) | "noslot"(장비 칸 없음) | "unusable"(못 낌)
--   레벨 제한은 거르지 않고 needLevel로 알려 줍니다(던전 드롭은 나중 레벨에 쓸 수도 있으므로).
local function Judge(id)
  local _, _, _, loc, _, cls, sub = InfoInstant(id)
  if not (loc and SLOT_OF[loc]) then return nil, "noslot" end
  local level = UnitLevel("player") or 1
  local la = LAApi()
  local weights = RoleWeights(CurrentRole())
  local cb = ItemBucket(id)
  local r = cb and la and LAEval(la, id)
  if not cb or (r and r.loading) then return nil, "loading" end
  if r and (not r.eligible or r.notGear) then return nil, "unusable" end
  if not r and not Usable({ id, 0, 0, cls, sub }, level) then return nil, "unusable" end
  local es, eb = Equipped(loc, weights)
  local diff
  if r then
    local cur
    diff, cur = LAScore(r)
    es = cur or es
  else
    diff = ScoreOf(cb, weights) - es
  end
  local need = r and r.needLevel
  if not r then
    local req = select(5, ItemInfo(id))
    if type(req) == "number" and req > level then need = req end
  end
  local e = { id = id, loc = loc, slot = SlotLabel(loc), diff = diff, eq = es, cb = cb, eb = eb, la = r, needLevel = need }
  e.grade = GradeOf(e)
  e.good = diff >= 1
  return e
end
K.GearJudge = Judge

local function KeyOf(e) return e.id .. ":" .. e.qid end

local function Selected()
  for _, e in ipairs(results) do
    if KeyOf(e) == selKey then return e end
  end
  selKey = results[1] and KeyOf(results[1]) or nil
  return results[1]
end

local function IgnoreCount()
  local n = 0
  for _ in pairs(db().gearIgnore or {}) do n = n + 1 end
  return n
end

local function Ignore(e)
  local d = db()
  d.gearIgnore = d.gearIgnore or {}
  d.gearIgnore[e.qid] = true
  Print("관심 없음: " .. Q[e.qid][F.NAME] .. " (창 아래 '되돌리기' 또는 /kqg gear reset)")
  if selKey == KeyOf(e) then selKey = nil end
  gearDirty = true
end

local function DockGear()
  if not gframe or gframe.acDocked then return end -- (0.76.0) 메인 창 안에 붙어 있으면 길잡이 옆으로 옮기지 않음
  local main = _G["KQGFrame"]
  gframe:ClearAllPoints()
  if main then
    local right = main:GetRight()
    local sw = UIParent:GetWidth()
    if right and sw and right + gframe:GetWidth() > sw then
      gframe:SetPoint("TOPRIGHT", main, "TOPLEFT", 0, 0)
    else
      gframe:SetPoint("TOPLEFT", main, "TOPRIGHT", 0, 0)
    end
  else
    gframe:SetPoint("LEFT", UIParent, "LEFT", 60, 0)
  end
end

-- (0.60.0) 색 있는 전체 아이템 링크. 정보가 아직 없거나 비밀값이면 nil
local function FullLink(id)
  if not id then return nil end
  local ok, _, link = pcall(ItemInfo, id)
  if ok and type(link) == "string" and not IsSecret(link) then return link end
  return nil
end

-- (0.60.0) 지금 장비 비교 툴팁: 마우스를 올린 아이템과 같은 칸에 낀 아이템(반지·장신구·무기는 최대 2개)을
--   자체 툴팁 KQGGearCompareTip1·2로 옆에 보여 줍니다. 게임 비교(Shift·"항상 비교")가 나오는 중이면 겹치지 않게 안 띄웁니다.
--   (LootAssist 주사위 비교 RollCompare와 같은 방식. DaylightUI가 Shift 없이 게임 비교 툴팁을 숨길 수 있어서)
local cmpTips = {}
local function GameCompares()
  local TU = rawget(_G, "TooltipUtil")
  if type(TU) == "table" and type(TU.ShouldDoItemComparison) == "function" then
    local ok, want = pcall(TU.ShouldDoItemComparison, GameTooltip)
    if ok then return want == true end
  end
  local imc = rawget(_G, "IsModifiedClick")
  if type(imc) == "function" then
    local ok, want = pcall(imc, "COMPAREITEMS")
    return ok and want == true
  end
  return false
end
local function CompareLinks(loc)
  local out = {}
  for _, slot in ipairs(SLOT_OF[loc] or {}) do
    local link = GetInventoryItemLink("player", slot)
    if type(link) == "string" and not IsSecret(link) then
      local ok = true
      if slot == 17 and loc == "INVTYPE_WEAPON" then
        local _, _, _, t2 = InfoInstant(link)
        ok = (t2 == "INVTYPE_WEAPON" or t2 == "INVTYPE_WEAPONOFFHAND")
      end
      if ok and #out < 2 then out[#out + 1] = link end
    end
  end
  return out
end
local function HideCompare()
  for _, t in ipairs(cmpTips) do if t:IsShown() then t:Hide() end end
end
local function ShowCompare(loc)
  HideCompare()
  if not (loc and GameTooltip and GameTooltip:IsShown()) or GameCompares() then return end
  local prev = GameTooltip
  for i, link in ipairs(CompareLinks(loc)) do
    local t = cmpTips[i]
    if not t then
      t = CreateFrame("GameTooltip", "KQGGearCompareTip" .. i, UIParent, "GameTooltipTemplate")
      t.head = t:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
      t.head:SetPoint("BOTTOMLEFT", t, "TOPLEFT", 2, 2)
      t.head:SetText("지금 장비")
      cmpTips[i] = t
    end
    -- 주인을 GameTooltip으로 두어, 다른 곳에서 GameTooltip을 숨겨도 같이 숨게 함
    t:SetOwner(GameTooltip, "ANCHOR_NONE")
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", prev, "TOPRIGHT", 2, 0)
    local ok = pcall(t.SetHyperlink, t, link)
    if ok then t:Show() prev = t else t:Hide() end
  end
end

local function ShowItemTip(owner, id, loc)
  if not (id and GameTooltip) then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:SetHyperlink(FullLink(id) or ("item:" .. id))
  GameTooltip:Show()
  if not loc then
    local _, _, _, l = InfoInstant(id)
    loc = l
  end
  pcall(ShowCompare, loc)
end
local function HideItemTip()
  HideCompare()
  if GameTooltip then GameTooltip:Hide() end
end

-- (0.60.0) Shift+클릭: 채팅 입력창에 링크 넣기(입력창이 닫혀 있으면 링크를 넣은 채로 엶), Ctrl+클릭: 미리보기.
--   Shift·Ctrl을 누르지 않았으면 아무것도 하지 않고 false(카드 선택은 예전 그대로).
--   누른 채면 게임 기본 HandleModifiedItemClick에 맡기고 true(돌려주는 값과 상관없이: 링크가 두 번 들어가지 않게).
--   그 함수가 없을 때만 Shift면 직접 넣습니다.
local function KeyDown(name)
  local f = rawget(_G, name)
  if type(f) ~= "function" then return false end
  local ok, r = pcall(f)
  return ok and r and true or false
end
local function ModifiedClick(id)
  local shiftDown, ctrlDown = KeyDown("IsShiftKeyDown"), KeyDown("IsControlKeyDown")
  if not (shiftDown or ctrlDown) then return false end
  local link = FullLink(id)
  if not link then return false end
  local h = rawget(_G, "HandleModifiedItemClick")
  if type(h) == "function" then
    pcall(h, link)
    return true
  end
  if shiftDown then
    local ins = rawget(_G, "ChatEdit_InsertLink")
    if type(ins) == "function" then
      local ok, r = pcall(ins, link)
      if ok and r then return true end
    end
    local open = rawget(_G, "ChatFrame_OpenChat")
    if type(open) == "function" then
      local ok = pcall(open, link)
      if ok then return true end
    end
  end
  return false
end

local function RefreshGear()
  if not gframe or not gframe:IsShown() then return end
  local f = gframe
  DockGear()
  f.role.fs:SetText(RoleLine() .. "  |cff8c8273▼|r")
  local log = db().gearLog or {}
  f.tabRec.fs:SetText("추천")
  f.tabLog.fs:SetText("교체 기록 " .. #log)
  local onRec = (tab == "rec")
  for _, t in ipairs({ { f.tabRec, onRec }, { f.tabLog, not onRec } }) do
    local c = t[2] and INK.title or INK.off
    t[1].fs:SetTextColor(c[1], c[2], c[3])
    if t[2] then t[1].bar:Show() else t[1].bar:Hide() end
  end
  local ni = IgnoreCount()
  if ni > 0 then
    f.unignore.fs:SetText("관심 없음 " .. ni .. "개 되돌리기")
    f.unignore:Show()
  else
    f.unignore:Hide()
  end

  if onRec then
    for i = 1, LOGN do logRows[i]:Hide() end
    local msg = #results .. "개 추천"
    if pendingCount > 0 then msg = msg .. " · 읽는 중 " .. pendingCount end
    f.count:SetText(msg)
    local e = Selected()
    local c = f.card
    if e then
      f.empty:Hide()
      c:Show()
      c.e = e
      c.icon:SetTexture(IconOf(e.id))
      local bis = BisInfo(e.id) -- (0.61.0)
      c.bis = bis
      c.name:SetText(Plain(ItemLinkOf(e.id)) .. (bis and BIS_TAG or ""))
      local w = RoleWeights((CurrentRole()))
      local now = EquippedLink(e.loc, w)
      local slotText = SlotLabel(e.loc)
      if e.la and e.la.swapLabel then slotText = e.la.swapLabel end -- (0.44.0) 두 칸 부위는 바꿀 칸
      -- (0.48.0) 아직 못 끼는 레벨이면 "N레벨부터" (미리 보기 범위: /kqg gear 미리 N)
      local soon = (e.req and e.req > (UnitLevel("player") or 1)) and Col(INK.warn, e.req .. "레벨부터") .. "  ·  " or ""
      c.sub:SetText(soon .. slotText .. "  ·  지금: " .. (now and Plain(now) or "없음"))
      -- (0.44.0) 판정 이유 첫 줄 (전부는 등급 알약 툴팁)
      local why = e.la and e.la.reasons and e.la.reasons[1]
      if why then c.why:SetText(Col(INK.label, why)) c.why:Show() else c.why:Hide() end
      local g = GradeOf(e)
      local gc = GRADE_INK[g] or INK.off
      c.grade.fs:SetText(g)
      c.grade.fs:SetTextColor(gc[1], gc[2], gc[3])
      S.Solid(c.grade.bg, gc, 0.18)
      c.grade:SetWidth(math.max(40, (#g / 3) * 12 + 18))
      local list = DiffList(e.cb, e.eb, w, 4)
      local x = 0
      for i, chip in ipairs(c.chips) do
        local d = list[i]
        if d then
          local cc = d.d > 0 and INK.good or INK.bad
          chip.fs:SetText(d.text)
          chip.fs:SetTextColor(cc[1], cc[2], cc[3])
          S.Solid(chip.bg, cc, 0.14)
          local okw, tw = pcall(chip.fs.GetStringWidth, chip.fs)
          local cw = ((okw and type(tw) == "number" and tw > 0) and tw or 50) + 14
          if x + cw > GIW - 20 then chip:Hide()
          else
            chip:SetWidth(cw)
            chip:ClearAllPoints()
            chip:SetPoint("TOPLEFT", c, "TOPLEFT", 10 + x, -78)
            chip:Show()
            x = x + cw + 6
          end
        else
          chip:Hide()
        end
      end
      local q = Q[e.qid]
      local tag = (e.kind == "turnin") and Col(INK.good, "제출") or Col(INK.warn, "수락")
      local extra = "Lv" .. tostring(q[F.LVL] or "?")
      if #e.chain > 1 then extra = extra .. " · 선행 " .. (#e.chain - 1) .. "단계" end
      -- (0.47.0) 던전 퀘스트면 던전 이름 (던전 준비와 장비를 같이 챙기는 퀘스트)
      local dn = K.DungeonOfQuest and K.DungeonOfQuest(e.qid)
      c.quest:SetText(tag .. "  " .. q[F.NAME] .. "  " .. Col(INK.off, extra) .. (dn and ("  " .. Col(INK.blue, "던전: " .. dn)) or ""))
      local t = e.target
      local where = Col(INK.label, tostring(t[6] or "?")) .. Col(INK.off, "  ·  " .. K.MapName(e.map) .. "  ·  " .. string.format("%.0f, %.0f", t[4], t[5]))
      local dist = K.Measure(e.map, t[4], t[5])
      if dist then where = where .. Col(INK.off, "  ·  " .. math.floor(dist) .. "야드") end
      c.where:SetText(where)
      local fo = K.GetForced and K.GetForced()
      c.active = fo and fo.key == ("gear" .. e.qid) and true or false
      c.go.fs:SetText(c.active and "안내 취소" or "길 안내")
      if c.active then S.Solid(c.go.bg, INK.bad, 0.30) c.go.baseC, c.go.baseA = INK.bad, 0.30
      else
        local ac = S.Accent()
        S.Solid(c.go.bg, ac, 0.28) c.go.baseC, c.go.baseA = ac, 0.28
      end
    else
      c.e = nil
      c.bis = nil
      c:Hide()
      f.empty:SetText(pendingCount > 0 and "아이템 정보를 읽는 중입니다. 잠시 뒤 저절로 다시 계산합니다."
        or "지금 착용한 장비보다 확실히 좋은 퀘스트 보상이 없습니다.\n레벨이 오르거나 퀘스트를 끝내면 다시 찾아봅니다.")
      f.empty:Show()
    end
    -- 다른 추천 (카드에 보인 것 빼고)
    local rest = {}
    for _, r in ipairs(results) do if r ~= e then rest[#rest + 1] = r end end
    if offset > #rest - nl then offset = #rest - nl end
    if offset < 0 then offset = 0 end
    if #rest > 0 then
      f.restCap:SetText("다른 추천" .. (#rest > nl and Col(INK.off, "  (휠로 넘기기 " .. (offset + 1) .. "~" .. math.min(#rest, offset + nl) .. " / " .. #rest .. ")") or ""))
      f.restCap:Show()
    else
      f.restCap:Hide()
    end
    for i = 1, NL_MAX do
      local row, r = rows[i], i <= nl and rest[offset + i] or nil
      if r then
        row.e = r
        row.icon:SetTexture(IconOf(r.id))
        row.name:SetText(Plain(ItemLinkOf(r.id)) .. (BisInfo(r.id) and BIS_TAG or "")) -- (0.61.0) BiS 꼬리표
        local g = GradeOf(r)
        local gc = GRADE_INK[g] or INK.off
        local right = SlotLabel(r.loc) .. "  " .. Col(gc, "●") .. " " .. g
        local dist = K.Measure(r.map, r.target[4], r.target[5])
        right = right .. "  ·  " .. (dist and (math.floor(dist) .. "야드") or K.MapName(r.map))
        row.right:SetText(right)
        local fo = K.GetForced and K.GetForced()
        if fo and fo.key == ("gear" .. r.qid) then row.mark:Show() else row.mark:Hide() end
        row:Show()
      else
        row.e = nil
        row:Hide()
      end
    end
  else
    f.card:Hide()
    f.empty:Hide()
    f.restCap:Hide()
    for i = 1, NL_MAX do rows[i]:Hide() end
    f.count:SetText("최근 60개까지")
    local mxo = #log - LOGN
    if mxo < 0 then mxo = 0 end
    if offset > mxo then offset = mxo end
    if offset < 0 then offset = 0 end
    if #log == 0 then
      f.empty:SetText("아직 장비를 바꾼 기록이 없습니다.\n장비를 바꾸면 무엇이 얼마나 달라졌는지 여기에 남습니다.")
      f.empty:Show()
    end
    for i = 1, LOGN do
      local row = logRows[i]
      local e = log[#log - i + 1 - offset]
      if e then
        row.t1:SetText(Col(INK.label, (SLOT_NAME[e.slot] or tostring(e.slot))) .. "  " .. Plain(e.new or "(비움)"))
        row.t2:SetText("이전: " .. Plain(e.old or "(없음)") .. ((e.t and e.t > 0 and date) and ("  ·  " .. date("%m/%d %H:%M", e.t)) or ""))
        row.t3:SetText((e.text and e.text ~= "") and e.text or "")
        row:Show()
      else
        row:Hide()
      end
    end
  end
end

-- 만들기 도우미
local function NewFS(parent, size, bold, c, w, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pcall(fs.SetFont, fs, bold and S.FONT_B or S.FONT_R, size, "")
  if c then fs:SetTextColor(c[1], c[2], c[3]) end
  if w then fs:SetWidth(w) end
  fs:SetJustifyH(justify or "LEFT")
  return fs
end
local function NoWrap(fs) pcall(fs.SetWordWrap, fs, false) return fs end

-- 옅은 면 버튼 (baseC/baseA = 평소, 마우스를 올리면 조금 진하게)
local function WashBtn(parent, w, h, size, bold)
  local b = CreateFrame("Button", nil, parent)
  b:SetWidth(w)
  b:SetHeight(h)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints(b)
  b.baseC, b.baseA = { 1, 1, 1 }, 0.05
  S.Solid(b.bg, b.baseC, b.baseA)
  b.fs = NewFS(b, size or 12, bold, INK.text, nil, "CENTER")
  b.fs:SetPoint("CENTER", b, "CENTER", 0, 0)
  b:SetScript("OnEnter", function()
    S.Solid(b.bg, b.baseC, b.baseA + 0.08)
    if b.tip then pcall(b.tip, b) end
  end)
  b:SetScript("OnLeave", function()
    S.Solid(b.bg, b.baseC, b.baseA)
    if GameTooltip then GameTooltip:Hide() end
  end)
  return b
end

local function CycleRole()
  local d = db()
  if LAApi() then
    Print("지금은 전리품 도우미 특성으로 계산합니다. 특성은 /전리품 창에서 바꾸세요. 자체 역할로 보려면 /kqg gear la")
    return
  end
  local cur = d.gearRole
  if not cur then
    d.gearRole = ROLE_ORDER[1]
  else
    local idx
    for i, r in ipairs(ROLE_ORDER) do if r == cur then idx = i end end
    if not idx or idx >= #ROLE_ORDER then d.gearRole = nil else d.gearRole = ROLE_ORDER[idx + 1] end
  end
  gearDirty = true
end

local function BuildCard(f)
  local c = CreateFrame("Frame", nil, f)
  c:SetWidth(GIW)
  c:SetHeight(176)
  c:SetPoint("TOPLEFT", f, "TOPLEFT", GPAD, -108)
  c.bg = c:CreateTexture(nil, "BACKGROUND")
  c.bg:SetAllPoints(c)
  S.Solid(c.bg, { 1, 1, 1 }, 0.045)
  c.cap = NewFS(c, 10, false, INK.off)
  c.cap:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -8)
  c.cap:SetText("가장 좋은 업그레이드")
  -- 아이콘 (마우스를 올리면 아이템 정보)
  c.ib = CreateFrame("Button", nil, c)
  c.ib:SetWidth(36)
  c.ib:SetHeight(36)
  c.ib:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -24)
  c.icon = c.ib:CreateTexture(nil, "ARTWORK")
  c.icon:SetAllPoints(c.ib)
  c.ib:SetScript("OnEnter", function() if c.e then ShowItemTip(c.ib, c.e.id, c.e.loc) end end)
  c.ib:SetScript("OnLeave", HideItemTip)
  c.ib:SetScript("OnClick", function() if c.e then ModifiedClick(c.e.id) end end) -- (0.60.0) Shift 링크·Ctrl 미리보기
  c.name = NoWrap(NewFS(c, 14, true, INK.title, GIW - 20 - 46 - 70))
  c.name:SetPoint("TOPLEFT", c, "TOPLEFT", 56, -26)
  c.sub = NoWrap(NewFS(c, 11, false, INK.off, GIW - 20 - 46))
  c.sub:SetPoint("TOPLEFT", c, "TOPLEFT", 56, -45)
  c.grade = CreateFrame("Frame", nil, c)
  c.grade:SetHeight(18)
  c.grade:SetWidth(60)
  c.grade:SetPoint("TOPRIGHT", c, "TOPRIGHT", -10, -26)
  c.grade.bg = c.grade:CreateTexture(nil, "BACKGROUND")
  c.grade.bg:SetAllPoints(c.grade)
  c.grade.fs = NewFS(c.grade, 11, true, INK.good, nil, "CENTER")
  c.grade.fs:SetPoint("CENTER", c.grade, "CENTER", 0, 0)
  -- (0.44.0) 등급 알약에 마우스: 전리품 도우미 판정 이유 전부
  c.grade:EnableMouse(true)
  c.grade:SetScript("OnEnter", function()
    local e = c.e
    if not (e and GameTooltip) then return end
    GameTooltip:SetOwner(c.grade, "ANCHOR_RIGHT")
    if c.bis then GameTooltip:AddLine(c.bis.text, 1, 0.82, 0) end -- (0.61.0) 전리품 도우미 BiS 순위
    if e.la then
      GameTooltip:AddLine("전리품 도우미: " .. tostring(e.la.label or e.la.verdict))
      GameTooltip:AddLine(string.format("주 특성 기준 현재 장비 대비 %+.1f점", e.diff or 0), 0.8, 0.8, 0.8)
      if e.la.usedSecondary then GameTooltip:AddLine("판정은 부 특성(" .. tostring(e.la.spec or "?") .. ") 기준입니다.", 0.8, 0.8, 0.8, true) end
      for _, t in ipairs(e.la.reasons or {}) do GameTooltip:AddLine(t, 0.8, 0.8, 0.8, true) end
    else
      GameTooltip:AddLine("자체 점수 (역할 가중치)")
      GameTooltip:AddLine(string.format("현재 장비 대비 %+.1f점", e.diff or 0), 0.8, 0.8, 0.8)
      GameTooltip:AddLine("전리품 도우미(LootAssist)에서 주 특성을 고르면 그 평가를 씁니다.", 0.8, 0.8, 0.8, true)
    end
    GameTooltip:Show()
  end)
  c.grade:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  c.why = NoWrap(NewFS(c, 10, false, INK.label, GIW - 20))
  c.why:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -61)
  c.why:Hide()
  c.chips = {}
  for i = 1, 4 do
    local ch = CreateFrame("Frame", nil, c)
    ch:SetHeight(17)
    ch.bg = ch:CreateTexture(nil, "BACKGROUND")
    ch.bg:SetAllPoints(ch)
    ch.fs = NewFS(ch, 11, false, INK.good, nil, "CENTER")
    ch.fs:SetPoint("CENTER", ch, "CENTER", 0, 0)
    ch:Hide()
    c.chips[i] = ch
  end
  c.quest = NoWrap(NewFS(c, 12, false, INK.text, GIW - 20))
  c.quest:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -104)
  c.where = NoWrap(NewFS(c, 11, false, INK.off, GIW - 20))
  c.where:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -122)
  c.go = WashBtn(c, GIW - 20 - 86, 24, 12, true)
  c.go:SetPoint("BOTTOMLEFT", c, "BOTTOMLEFT", 10, 10)
  c.go:SetScript("OnClick", function()
    local e = c.e
    if not e then return end
    if c.active then
      K.SetForced(nil)
      Print("안내 취소")
    else
      Target(e)
    end
    RefreshGear()
  end)
  c.no = WashBtn(c, 80, 24, 12)
  c.no:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -10, 10)
  c.no.fs:SetText("관심 없음")
  c.no:SetScript("OnClick", function() if c.e then Ignore(c.e) RefreshGear() end end)
  c.no.tip = function(b)
    if not GameTooltip then return end
    GameTooltip:SetOwner(b, "ANCHOR_TOP")
    GameTooltip:AddLine("관심 없음")
    GameTooltip:AddLine("이 퀘스트의 보상은 더 추천하지 않습니다. 창 아래에서 되돌릴 수 있습니다.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end
  f.card = c
end

local function BuildGear()
  local f = CreateFrame("Frame", "KQGGearFrame", UIParent)
  f:SetWidth(GW)
  f:SetHeight(500)
  f:EnableMouse(true)
  f:EnableMouseWheel(true)
  f:SetScript("OnMouseWheel", function(_, delta)
    delta = delta or arg1 or 0
    offset = offset - delta
    RefreshGear()
  end)
  f:SetPoint("LEFT", UIParent, "LEFT", 60, 0)
  f.bg = f:CreateTexture(nil, "BACKGROUND")
  f.bg:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
  f.bg:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, 1)
  S.Solid(f.bg, S.BG, 0.95)
  f.edges = {} -- (0.76.0) 메인 창 안에서 숨길 테두리
  for _, def in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" },
    { "TOPLEFT", "BOTTOMLEFT", "w" }, { "TOPRIGHT", "BOTTOMRIGHT", "w" } }) do
    local t = f:CreateTexture(nil, "BORDER")
    f.edges[#f.edges + 1] = t
    t:SetPoint(def[1], f, def[1], 0, 0)
    t:SetPoint(def[2], f, def[2], 0, 0)
    if def[3] == "h" then t:SetHeight(1) else t:SetWidth(1) end
    S.Solid(t, S.BORDER, 1)
  end

  -- 머리: 제목, X, 위쪽 선
  local title = NewFS(f, 16, true, INK.title)
  title:SetPoint("TOPLEFT", f, "TOPLEFT", GPAD, -12)
  title:SetText("추천 장비")
  f.title = title
  local x = CreateFrame("Button", nil, f)
  x:SetWidth(20)
  x:SetHeight(20)
  x:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -9)
  x.fs = NewFS(x, 14, true, INK.off, nil, "CENTER")
  x.fs:SetPoint("CENTER", x, "CENTER", 0, 0)
  x.fs:SetText("X")
  x:SetScript("OnEnter", function() x.fs:SetTextColor(1, 1, 1) end)
  x:SetScript("OnLeave", function() x.fs:SetTextColor(INK.off[1], INK.off[2], INK.off[3]) end)
  x:SetScript("OnClick", function() f:Hide() end)
  f.close = x
  local g1 = f:CreateTexture(nil, "ARTWORK")
  local gl = S.TopLine(f, g1, 2, 0)
  gl:ClearAllPoints()
  gl:SetPoint("TOPLEFT", f, "TOPLEFT", GPAD, -38)
  gl:SetPoint("TOPRIGHT", f, "TOP", 0, -38)
  gl.kqgPair:ClearAllPoints()
  gl.kqgPair:SetPoint("TOPLEFT", f, "TOP", 0, -38)
  gl.kqgPair:SetPoint("TOPRIGHT", f, "TOPRIGHT", -GPAD, -38)
  f.gline = { gl, gl.kqgPair }

  -- 역할 고르기 (알약) + 추천 개수
  local rb = WashBtn(f, 230, 20, 11)
  rb:SetPoint("TOPLEFT", f, "TOPLEFT", GPAD, -50)
  rb.fs:ClearAllPoints()
  rb.fs:SetPoint("LEFT", rb, "LEFT", 9, 0)
  rb.fs:SetTextColor(INK.label[1], INK.label[2], INK.label[3])
  f.role = rb
  f.count = NoWrap(NewFS(f, 11, false, INK.off, 80, "RIGHT"))
  f.count:SetPoint("TOPRIGHT", f, "TOPRIGHT", -GPAD, -54)
  local menu = CreateFrame("Frame", nil, f)
  pcall(menu.SetFrameStrata, menu, "FULLSCREEN_DIALOG")
  menu:SetWidth(230)
  -- (0.44.0) 맨 위 = 전리품 도우미 기준(gearLA 지움). 다른 항목을 고르면 자체 역할 점수(gearLA = false)
  local opts = { { "LA", "전리품 도우미 기준 (/전리품 특성)" }, { "LAS", "전리품 도우미 부 특성 기준" }, { nil, "자동 (특성 기준)" } }
  for _, r in ipairs(ROLE_ORDER) do opts[#opts + 1] = { r, ROLE_NAME[r] or r } end
  menu:SetHeight(#opts * 20 + 8)
  menu:SetPoint("TOPLEFT", rb, "BOTTOMLEFT", 0, -2)
  menu.bg = menu:CreateTexture(nil, "BACKGROUND")
  menu.bg:SetAllPoints(menu)
  S.Solid(menu.bg, S.BORDER, 1)
  menu.in_ = menu:CreateTexture(nil, "BORDER")
  menu.in_:SetPoint("TOPLEFT", menu, "TOPLEFT", 1, -1)
  menu.in_:SetPoint("BOTTOMRIGHT", menu, "BOTTOMRIGHT", -1, 1)
  S.Solid(menu.in_, { 0.11, 0.11, 0.125 }, 0.98)
  for i, o in ipairs(opts) do
    local ob = WashBtn(menu, 222, 20, 12)
    ob.baseA = 0
    S.Solid(ob.bg, ob.baseC, 0)
    ob:SetPoint("TOPLEFT", menu, "TOPLEFT", 4, -4 - (i - 1) * 20)
    ob.fs:ClearAllPoints()
    ob.fs:SetPoint("LEFT", ob, "LEFT", 8, 0)
    ob.fs:SetText(o[2])
    ob:SetScript("OnClick", function()
      local d = db()
      if o[1] == "LA" or o[1] == "LAS" then
        d.gearLA = nil
        d.gearLASpec = (o[1] == "LAS") and "S" or nil
        local api, spec = LAApi()
        if not api then Print("전리품 도우미가 없거나 주 특성을 고르지 않았습니다. /전리품 창에서 주 특성을 고르세요.")
        elseif o[1] == "LAS" and not spec.secondary then Print("부 특성을 고르지 않아 주 특성 기준으로 계산합니다. /전리품 창에서 부 특성을 고르세요.") end
      else
        d.gearRole = o[1]
        d.gearLA = false
      end
      menu:Hide()
      gearDirty = true
      RefreshGear()
    end)
  end
  menu:Hide()
  f.menu = menu
  rb:SetScript("OnClick", function() if menu:IsShown() then menu:Hide() else menu:Show() end end)

  -- 탭: 추천 / 교체 기록
  local function Tab(x0, key)
    local t = CreateFrame("Button", nil, f)
    t:SetHeight(20)
    t:SetWidth(90)
    t:SetPoint("TOPLEFT", f, "TOPLEFT", x0, -78)
    t.fs = NewFS(t, 12, false, INK.off)
    t.fs:SetPoint("LEFT", t, "LEFT", 0, 1)
    t.bar = t:CreateTexture(nil, "ARTWORK")
    t.bar:SetHeight(2)
    t.bar:SetPoint("BOTTOMLEFT", t, "BOTTOMLEFT", 0, 0)
    t.bar:SetWidth(30)
    S.Solid(t.bar, S.ACCENT, 1)
    t:SetScript("OnClick", function()
      tab = key
      offset = 0
      menu:Hide()
      RefreshGear()
    end)
    return t
  end
  f.tabRec = Tab(GPAD, "rec")
  f.tabLog = Tab(GPAD + 60, "log")
  f.tabRec:SetWidth(50)

  BuildCard(f)
  f.empty = NewFS(f, 12, false, INK.label, GIW - 20)
  f.empty:SetPoint("TOPLEFT", f, "TOPLEFT", GPAD + 10, -120)

  -- 다른 추천
  f.restCap = NewFS(f, 10, false, INK.off, GIW)
  f.restCap:SetPoint("TOPLEFT", f, "TOPLEFT", GPAD, -296)
  for i = 1, NL_MAX do
    local row = CreateFrame("Button", nil, f)
    row:SetWidth(GIW)
    row:SetHeight(24)
    row:SetPoint("TOPLEFT", f, "TOPLEFT", GPAD, -312 - (i - 1) * 26)
    row.hl = row:CreateTexture(nil, "BACKGROUND")
    row.hl:SetAllPoints(row)
    S.Solid(row.hl, { 1, 1, 1 }, 0)
    row.mark = row:CreateTexture(nil, "ARTWORK")
    row.mark:SetWidth(2)
    row.mark:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.mark:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    S.Solid(row.mark, S.ACCENT, 1)
    row.mark:Hide()
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetWidth(20)
    row.icon:SetHeight(20)
    row.icon:SetPoint("LEFT", row, "LEFT", 4, 0)
    row.name = NoWrap(NewFS(row, 12, false, INK.text, 130))
    row.name:SetPoint("LEFT", row, "LEFT", 30, 0)
    row.right = NoWrap(NewFS(row, 11, false, INK.off, GIW - 30 - 134, "RIGHT"))
    row.right:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnEnter", function()
      S.Solid(row.hl, { 1, 1, 1 }, 0.06)
      if row.e then ShowItemTip(row, row.e.id, row.e.loc) end
    end)
    row:SetScript("OnLeave", function()
      S.Solid(row.hl, { 1, 1, 1 }, 0)
      HideItemTip()
    end)
    row:SetScript("OnClick", function(s, button)
      button = button or arg1
      if not row.e then return end
      -- (0.60.0) Shift·Ctrl 왼쪽 클릭은 링크 넣기·미리보기만 하고 카드 선택은 그대로
      if button ~= "RightButton" and ModifiedClick(row.e.id) then return end
      if button == "RightButton" then
        Ignore(row.e)
      else
        selKey = KeyOf(row.e)
      end
      RefreshGear()
    end)
    row:Hide()
    rows[i] = row
  end

  -- 교체 기록 줄
  for i = 1, LOGN do
    local lr = CreateFrame("Frame", nil, f)
    lr:SetWidth(GIW)
    lr:SetHeight(48)
    lr:SetPoint("TOPLEFT", f, "TOPLEFT", GPAD, -108 - (i - 1) * 52)
    lr.t1 = NoWrap(NewFS(lr, 12, false, INK.text, GIW - 8))
    lr.t1:SetPoint("TOPLEFT", lr, "TOPLEFT", 4, -2)
    lr.t2 = NoWrap(NewFS(lr, 11, false, INK.off, GIW - 8))
    lr.t2:SetPoint("TOPLEFT", lr.t1, "BOTTOMLEFT", 0, -2)
    lr.t3 = NoWrap(NewFS(lr, 11, false, INK.good, GIW - 8))
    lr.t3:SetPoint("TOPLEFT", lr.t2, "BOTTOMLEFT", 0, -2)
    lr:Hide()
    logRows[i] = lr
  end

  -- 아래: 안내 글, 관심 없음 되돌리기
  local hint = NewFS(f, 10, false, INK.off)
  hint:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", GPAD, 14)
  hint:SetText("줄을 누르면 위 카드에 · 오른쪽 클릭: 관심 없음 · 휠: 넘기기")
  f.hint = hint
  local un = CreateFrame("Button", nil, f)
  un:SetHeight(16)
  un:SetWidth(130)
  un:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -GPAD, 12)
  un.fs = NewFS(un, 10, false, INK.label, 130, "RIGHT")
  un.fs:SetPoint("RIGHT", un, "RIGHT", 0, 0)
  un:SetScript("OnEnter", function() un.fs:SetTextColor(1, 1, 1) end)
  un:SetScript("OnLeave", function() un.fs:SetTextColor(INK.label[1], INK.label[2], INK.label[3]) end)
  un:SetScript("OnClick", function()
    db().gearIgnore = {}
    gearDirty = true
    Print("관심 없음 표시를 모두 되돌렸습니다.")
    RefreshGear()
  end)
  un:Hide()
  f.unignore = un

  f:SetScript("OnHide", function() menu:Hide() HideItemTip() end)
  local acc, lastKey = 0, nil
  f:SetScript("OnUpdate", function(_, el)
    acc = acc + (el or arg1 or 0)
    if acc < 0.5 then return end
    acc = 0
    local fo = K.GetForced and K.GetForced()
    local k = fo and fo.key or false
    if k ~= lastKey then lastKey = k RefreshGear() end
  end)
  f:SetScript("OnShow", function() gearDirty = true end)
  f:Hide()
  gframe = f
end

-- (0.78.0) 메인 창 › 아이템 › 업그레이드 [퀘스트 보상] 안에서 넓은 배치 (AGENTS.md 0절: 큰 화면에 작은 창을 띄우지 않기)
--   왼쪽 = 역할·탭·추천 카드(지금 그대로), 오른쪽 = 다른 추천 목록(14줄). 교체 기록 줄은 페이지 폭 전체.
--   떼면(따로 뜬 창) 원래 340폭 세로 배치로 되돌림
local function PlaceGear(f)
  f.restCap:ClearAllPoints()
  f.count:ClearAllPoints()
  if wide then
    f.restCap:SetPoint("TOPLEFT", f, "TOPLEFT", GW, -54)
    f.restCap:SetPoint("TOPRIGHT", f, "TOPRIGHT", -GPAD, -54)
    f.count:SetPoint("TOPLEFT", f.role, "TOPRIGHT", 10, -4)
  else
    f.restCap:SetPoint("TOPLEFT", f, "TOPLEFT", GPAD, -296)
    f.restCap:SetWidth(GIW)
    f.count:SetPoint("TOPRIGHT", f, "TOPRIGHT", -GPAD, -54)
  end
  for i, row in ipairs(rows) do
    row:ClearAllPoints()
    row.name:ClearAllPoints()
    row.name:SetPoint("LEFT", row, "LEFT", 30, 0)
    if wide then
      local y = -72 - (i - 1) * 26
      row:SetPoint("TOPLEFT", f, "TOPLEFT", GW, y)
      row:SetPoint("TOPRIGHT", f, "TOPRIGHT", -GPAD, y)
      row.name:SetPoint("RIGHT", row.right, "LEFT", -8, 0)
    else
      row:SetPoint("TOPLEFT", f, "TOPLEFT", GPAD, -312 - (i - 1) * 26)
      row:SetWidth(GIW)
      row.name:SetWidth(130)
    end
  end
  for i, lr in ipairs(logRows) do
    local y = -108 - (i - 1) * 52
    lr:ClearAllPoints()
    lr:SetPoint("TOPLEFT", f, "TOPLEFT", GPAD, y)
    if wide then lr:SetPoint("TOPRIGHT", f, "TOPRIGHT", -GPAD, y) else lr:SetWidth(GIW) end
  end
end

function K.GearSetWide(on)
  on = on and true or false
  wide = on
  nl = on and NL_MAX or NL
  offset = 0
  if gframe then
    PlaceGear(gframe)
    gearDirty = true
    if gframe:IsShown() then RefreshGear() end
  end
  return on
end

K.GearUI = { Refresh = function() RefreshGear() end, Wide = function() return wide, nl end, Selected = function() return Selected() end,
  SetTab = function(t) tab = t offset = 0 end, Ignore = function(e) Ignore(e) end }   -- 시험용

-- (0.82.0) 메인 창 아이템 › 업그레이드 [퀘스트 보상] 카드 페이지(KitPages.lua)가 쓰는 읽기·조작 함수.
--   계산·판정·안내·관심 없음은 예전 창과 같은 함수를 그대로 씁니다(새 저장 칸 없음).
K.GearAPI = {
  -- 바뀐 것이 있으면 다시 계산(전투 중·1.5초 안에는 안 함). 계산했으면 true
  Ensure = function(force)
    if not db() then return false end
    if InCombatLockdown and InCombatLockdown() then return false end
    if not (gearDirty or force or not stat.total) then return false end
    if not force and stat.total and GetTime() - lastEval < 1.5 then return false end
    local ok, err = pcall(Evaluate)
    if not ok then gearDirty = false Print("장비 추천 계산 오류: " .. tostring(err)) return false end
    return true
  end,
  Dirty = function() gearDirty = true end,
  Results = function() return results, pendingCount, stat end,
  Selected = function() return Selected() end,
  KeyOf = KeyOf,
  Select = function(e) selKey = e and KeyOf(e) or nil end,
  Ignore = function(e) Ignore(e) end,
  IgnoreCount = function() return IgnoreCount() end,
  Unignore = function() db().gearIgnore = {} gearDirty = true Print("관심 없음 표시를 모두 되돌렸습니다.") end,
  IsActive = function(e)
    local fo = K.GetForced and K.GetForced()
    return (e and fo and fo.key == ("gear" .. e.qid)) and true or false
  end,
  ToggleGuide = function(e)
    local fo = K.GetForced and K.GetForced()
    if fo and fo.key == ("gear" .. e.qid) then K.SetForced(nil) Print("안내 취소") else Target(e) end
  end,
  ForcedKey = function() local fo = K.GetForced and K.GetForced() return fo and fo.key or false end,
  RoleLine = function() return RoleLine() end,
  -- 기준 고르기 항목: { 열쇠, 이름 } (LA = 전리품 도우미 주 특성, LAS = 부 특성, false = 자동, 그 밖 = 자체 역할)
  RoleOptions = function()
    local o = { { "LA", "전리품 도우미 기준" }, { "LAS", "전리품 도우미 부 특성" }, { false, "자동 (특성 기준)" } }
    for _, r in ipairs(ROLE_ORDER) do o[#o + 1] = { r, ROLE_NAME[r] or r } end
    return o
  end,
  RoleKey = function()
    local d = db()
    if d.gearLA ~= false then return d.gearLASpec == "S" and "LAS" or "LA" end
    return d.gearRole or false
  end,
  SetRole = function(key)
    local d = db()
    if key == "LA" or key == "LAS" then
      d.gearLA = nil
      d.gearLASpec = (key == "LAS") and "S" or nil
      local api, spec = LAApi()
      if not api then Print("전리품 도우미가 없거나 주 특성을 고르지 않았습니다. /전리품 창에서 주 특성을 고르세요.")
      elseif key == "LAS" and not spec.secondary then Print("부 특성을 고르지 않아 주 특성 기준으로 계산합니다. /전리품 창에서 부 특성을 고르세요.") end
    else
      d.gearRole = key or nil
      d.gearLA = false
    end
    gearDirty = true
  end,
  -- 추천 하나를 보여 줄 글·값으로 (예전 카드와 같은 내용)
  Info = function(e)
    local w = RoleWeights((CurrentRole()))
    local now = EquippedLink(e.loc, w)
    local q = Q[e.qid] or {}
    local t = e.target or {}
    local slot = SlotLabel(e.loc)
    if e.la and e.la.swapLabel then slot = e.la.swapLabel end
    local diffs = {}
    for _, d in ipairs(DiffList(e.cb, e.eb, w, 6)) do diffs[#diffs + 1] = { d.text, d.d > 0 } end
    local g = GradeOf(e)
    return {
      name = Plain(ItemLinkOf(e.id)), icon = IconOf(e.id), bis = BisInfo(e.id) and true or false,
      slot = slot, slotShort = SlotLabel(e.loc), now = now and Plain(now) or nil,
      soon = (e.req and e.req > (UnitLevel("player") or 1)) and e.req or nil,
      why = e.la and e.la.reasons, grade = g, gradeInk = GRADE_INK[g] or INK.off,
      diffs = diffs, quest = q[F.NAME] or ("퀘스트 " .. tostring(e.qid)), turnin = e.kind == "turnin",
      lvl = q[F.LVL], pre = #(e.chain or {}) - 1, dungeon = K.DungeonOfQuest and K.DungeonOfQuest(e.qid) or nil,
      place = t[6], map = K.MapName(e.map), x = t[4], y = t[5], dist = K.Measure(e.map, t[4], t[5]),
    }
  end,
  Log = function() return db().gearLog or {} end,
  SlotName = function(slot) return SLOT_NAME[slot] or tostring(slot) end,
  Plain = Plain,
  ItemTip = function(owner, id, loc) ShowItemTip(owner, id, loc) end,
  HideTip = function() HideItemTip() end,
  ModifiedClick = function(id) return ModifiedClick(id) end,
}

function K.ToggleGear()
  if not gframe then return end
  if gframe:IsShown() then gframe:Hide() else gframe:Show() end
end

function K.GearCommand(arg)
  arg = arg or ""
  if arg == "role" then
    CycleRole()
    Print(RoleLine())
  elseif arg == "la" then
    local d = db()
    if d.gearLA == false then d.gearLA = nil else d.gearLA = false end
    gearDirty = true
    Print(d.gearLA == false and "전리품 도우미 평가를 쓰지 않고 자체 역할 점수로 계산합니다." or "전리품 도우미 평가를 씁니다(설치되어 있고 주 특성을 골랐을 때).")
  elseif arg == "부" or arg == "spec" then
    -- (0.48.0) 전리품 도우미 주 특성 ↔ 부 특성 기준
    local d = db()
    d.gearLASpec = (d.gearLASpec ~= "S") and "S" or nil
    d.gearLA = nil
    gearDirty = true
    Print(RoleLine())
    RefreshGear()
  elseif arg == "보상" or arg == "pick" then
    -- (0.48.0) 퀘스트 보상 선택 창의 추천 표시 켜기·끄기
    local d = db()
    d.gearPick = (d.gearPick == false) and nil or false
    Print(d.gearPick == false and "퀘스트 보상 선택 창의 추천 표시를 껐습니다." or "퀘스트 보상 선택 창에서 내 기준 가장 좋은 보상을 표시합니다.")
  elseif arg:match("^미리") or arg:match("^soon") then
    -- (0.48.0) 지금 레벨보다 몇 레벨 위 보상까지 미리 보여 줄지 (0~10, 기본 2)
    local n = tonumber(arg:match("(%d+)"))
    local d = db()
    if n then
      d.gearRange = math.max(0, math.min(10, n))
      gearDirty = true
      RefreshGear()
    end
    Print("추천 장비 미리 보기: 지금 레벨 + " .. (d.gearRange or 2) .. "레벨 보상까지 보여 줍니다. (바꾸기: /kqg gear 미리 0~10)")
  elseif arg == "off" then
    K.SetForced(nil)
    Print("안내를 해제했습니다.")
  elseif arg == "reset" then
    db().gearIgnore = {}
    gearDirty = true
    Print("관심 없음 표시를 모두 되돌렸습니다.")
  elseif arg == "debug" then
    -- (0.44.0) 창을 안 열었으면 계산이 안 돌았으므로 여기서 한 번 계산(전투 중 제외)
    if (gearDirty or not stat.total) and not (InCombatLockdown and InCombatLockdown()) then
      local ok, err = pcall(Evaluate)
      if not ok then Print("장비 추천 계산 오류: " .. tostring(err)) end
    end
    local role, why = CurrentRole()
    local idx, sums = SpecIndex()
    Print("자체 역할 " .. role .. " (" .. why .. ", 전리품 도우미 연동 중에는 안 씀) / 줄기 투자 " .. (sums and (sums[1] .. "," .. sums[2] .. "," .. sums[3]) or "읽기 실패")
      .. " / 추천 " .. #results .. " / 읽는 중 " .. pendingCount)
    local api, spec = LAApi()
    Print("전리품 도우미: " .. (api and ("연동 중, 주 특성 " .. tostring(spec.primary)) or
      ({ off = "끔(/kqg gear la)", none = "없음 또는 옛 버전", nospec = "주 특성 미선택(/전리품)" })[spec] or "?"))
    if stat and stat.total then
      Print("진단 레벨 " .. tostring(stat.level) .. " 역할 " .. tostring(stat.role) .. " / 보상퀘스트 " .. stat.total .. " 완료 " .. stat.done .. " 레벨초과 " .. stat.lvl
        .. " / 보상 " .. stat.items .. " 요구초과 " .. stat.req .. " 사용불가 " .. stat.unusable .. " 슬롯없음 " .. stat.slot .. " 보유 " .. stat.owned
        .. " / 읽는중 " .. stat.pend .. " 개선부족 " .. stat.weak .. " 선행없음 " .. stat.nochain .. " 위치없음 " .. stat.nomap .. " 통과 " .. stat.ok)
    end
    for i = 1, math.min(5, #results) do
      local e = results[i]
      local q = Q[e.qid]
      Print(i .. ". 아이템 " .. e.id .. " " .. e.loc .. " +" .. string.format("%.1f", e.diff) .. " (현재 " .. string.format("%.1f", e.eq) .. ") / 퀘스트 "
        .. q[F.NAME] .. " Lv" .. tostring(q[F.LVL]) .. " / 사슬 " .. #e.chain .. "단계 / " .. e.kind .. " " .. e.target[6])
    end
  else
    K.ToggleGear()
  end
end

-- 장비 교체 이력 ------------------------------------------------------------------------

local function SnapshotEquip()
  for slot = 1, 19 do lastEq[slot] = GetInventoryItemLink("player", slot) end
end

local function RecordChange(slot)
  local newl = GetInventoryItemLink("player", slot)
  local oldl = lastEq[slot]
  if newl == oldl then return end
  lastEq[slot] = newl
  local d = db()
  d.gearLog = d.gearLog or {}
  local role = CurrentRole()
  local text = ""
  if newl and oldl then
    text = DiffText(LinkBucket(newl), LinkBucket(oldl), RoleWeights(role))
  elseif newl then
    text = "새로 착용"
  end
  table.insert(d.gearLog, { t = time and time() or 0, slot = slot, new = newl, old = oldl, text = text })
  while #d.gearLog > 60 do table.remove(d.gearLog, 1) end
end

-- 이벤트 ---------------------------------------------------------------------------------

local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "QUEST_TURNED_IN", "QUEST_ACCEPTED",
  "QUEST_REMOVED", "QUEST_LOG_UPDATE", "GET_ITEM_INFO_RECEIVED", "BAG_UPDATE_DELAYED", "TRAIT_CONFIG_UPDATED",
  "PLAYER_REGEN_ENABLED" }) do
  pcall(ev.RegisterEvent, ev, e)
end
local acc = 0
ev:SetScript("OnEvent", function(_, e, a1)
  e = e or event
  a1 = a1 or arg1
  if e == "PLAYER_LOGIN" then
    if not db() then return end
    BuildGear()
    SnapshotEquip()
    -- (0.44.0) 전리품 도우미 특성·장비·가방이 바뀌면 다시 계산
    local api = rawget(_G, "LootAssistAPI")
    if type(api) == "table" and type(api.OnChange) == "function" then
      pcall(api.OnChange, function() gearDirty = true end)
    end
    return
  end
  if e == "PLAYER_EQUIPMENT_CHANGED" then
    if a1 and a1 >= 1 and a1 <= 19 then pcall(RecordChange, a1) end
  end
  if e == "QUEST_ACCEPTED" then
    local f = K.GetForced()
    if f and f.kind == "accept" and f.quests and f.quests[1] and (a1 == f.quests[1]) then K.SetForced(nil) end
  end
  gearDirty = true
end)
ev:SetScript("OnUpdate", function(_, elapsed)
  elapsed = elapsed or arg1 or 0
  acc = acc + elapsed
  if acc < 1 then return end
  acc = 0
  if not gframe or not gframe:IsShown() then return end
  if InCombatLockdown and InCombatLockdown() then return end
  if gearDirty and GetTime() - lastEval >= 1.5 then
    local ok, err = pcall(Evaluate)
    if not ok then
      gearDirty = false
      Print("장비 추천 계산 오류: " .. tostring(err))
    end
  end
  local ok2, err2 = pcall(RefreshGear)
  if not ok2 and db() and db().debug then Print("장비 창 오류: " .. tostring(err2)) end
end)

-- (0.48.0) 퀘스트 보상 선택 창: 고를 수 있는 보상(2개 이상) 중 내 기준(추천 장비와 같은 Judge) 가장 좋은 것을
--   채팅에 한 줄 알리고, 기본 보상 버튼(QuestInfoRewardsFrameQuestInfoItemN)이 보이면 초록 테두리와 "추천"을 붙입니다.
--   보상 창을 바꾸는 다른 애드온이 버튼을 숨기면 채팅 줄만 나옵니다. 끄기: /kqg gear 보상
local pickMark
local function ChoiceButton(i)
  local b = rawget(_G, "QuestInfoRewardsFrameQuestInfoItem" .. i)
  local rf = rawget(_G, "QuestInfoRewardsFrame")
  if not b and type(rf) == "table" and type(rf.RewardButtons) == "table" then b = rf.RewardButtons[i] end
  if type(b) ~= "table" or not b.IsVisible then return nil end
  local ok, vis = pcall(b.IsVisible, b)
  return (ok and vis) and b or nil
end
local function MarkButton(b)
  if not pickMark then
    pickMark = CreateFrame("Frame")
    local function edge(p1, p2, w, h)
      local t = pickMark:CreateTexture(nil, "OVERLAY")
      t:SetPoint(p1, pickMark, p1)
      t:SetPoint(p2, pickMark, p2)
      if w then t:SetWidth(w) else t:SetHeight(h) end
      S.Solid(t, INK.good, 0.9)
    end
    edge("TOPLEFT", "BOTTOMLEFT", 2)
    edge("TOPRIGHT", "BOTTOMRIGHT", 2)
    edge("TOPLEFT", "TOPRIGHT", nil, 2)
    edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 2)
    pickMark.fs = pickMark:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    pickMark.fs:SetPoint("TOPRIGHT", pickMark, "TOPRIGHT", -4, -3)
    pickMark.fs:SetText(Col(INK.good, "추천"))
  end
  pickMark:SetParent(b)
  pickMark:ClearAllPoints()
  pickMark:SetAllPoints(b)
  pcall(pickMark.SetFrameLevel, pickMark, (b:GetFrameLevel() or 1) + 2)
  pickMark:Show()
end
local function ShowPick(retry)
  if pickMark then pickMark:Hide() end
  local d = db()
  if not d or d.gearPick == false then return end
  if not (GetNumQuestChoices and GetQuestItemLink) then return end
  local okN, n = pcall(GetNumQuestChoices)
  if not okN or type(n) ~= "number" or IsSecret(n) or n < 2 then return end
  local best, bi, blink, loading
  for i = 1, n do
    local okL, link = pcall(GetQuestItemLink, "choice", i)
    if okL and type(link) == "string" and not IsSecret(link) then
      local id = tonumber(link:match("item:(%d+)"))
      local e, why = nil, nil
      if id then e, why = Judge(id) end
      if why == "loading" then loading = true end
      if e and (not best or e.diff > best.diff) then best, bi, blink = e, i, link end
    end
  end
  -- 아이템 정보를 아직 못 받았으면 한 번만 다시
  if loading and not retry and C_Timer and C_Timer.After then
    C_Timer.After(0.6, function() pcall(ShowPick, true) end)
    return
  end
  if not (best and best.good) then return end
  Print("보상 추천: " .. blink .. "  " .. Col(INK.good, best.slot .. " · " .. GradeOf(best) .. string.format(" %+.1f", best.diff))
    .. (best.needLevel and Col(INK.warn, "  " .. best.needLevel .. "레벨부터") or ""))
  local b = ChoiceButton(bi)
  if b then MarkButton(b) end
end
local pev = CreateFrame("Frame")
pcall(pev.RegisterEvent, pev, "QUEST_COMPLETE")
pcall(pev.RegisterEvent, pev, "QUEST_FINISHED")
pev:SetScript("OnEvent", function(_, e)
  if e == "QUEST_FINISHED" then
    if pickMark then pickMark:Hide() end
    return
  end
  -- 보상 버튼이 다 그려진 뒤에 봄
  if C_Timer and C_Timer.After then C_Timer.After(0.1, function() pcall(ShowPick) end) else pcall(ShowPick) end
end)
K.GearPick = ShowPick
