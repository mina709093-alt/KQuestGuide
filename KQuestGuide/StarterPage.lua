-- (0.94.0) 시작 아이템 아이콘 설정 화면: 메인 창 설정 › 시작 아이템
--   코어 공통 틀(AzerothCompanion.Get("Kit"))의 설정형으로만 조립합니다(AGENTS.md 0-0절). 코어가 없거나 오래되었으면 만들지 않고
--   /kqg 아이콘 명령만 씁니다. 값은 StarterIcons.lua의 KQG.StarterSettings로 읽고 바꿉니다(저장: KQGDB.starter).
--   설정 › 모듈의 길잡이 카드 [설정] 단추도 이 화면을 엽니다(Companion.lua openSettings).
local K = KQG
if type(K) ~= "table" then return end

local function Core()
  local a = rawget(_G, "AzerothCompanion")
  if type(a) ~= "table" or type(a.RegisterPage) ~= "function" or type(a.Get) ~= "function" then return nil end
  local ok, kit = pcall(a.Get, "Kit")
  if not ok or type(kit) ~= "table" or type(kit.Settings) ~= "function" then return nil end
  return a, kit
end

local ONOFF = { { "켬", true }, { "끔", false } }
local function Def(key, label, desc, choices)
  return { key = key, label = label, desc = desc, choices = choices or ONOFF,
    get = function() return K.StarterSettings.Get(key) end,
    set = function(v) K.StarterSettings.Set(key, v) end }
end

local GROUPS = {
  { title = "시작 아이템 아이콘", defs = {
    Def("on", "이름표 아이콘", "퀘스트를 시작하는 아이템을 떨어뜨리는 몬스터 이름표에 아이템 아이콘을 붙입니다"),
    Def("tip", "몬스터 툴팁", "몬스터에 마우스를 올리면 아이템·퀘스트·떨어뜨리는 몬스터 수를 보여 줍니다"),
  } },
  { title = "모양", defs = {
    Def("size", "크기", "다른 크기는 /kqg 아이콘 크기 12~40", { { "16", 16 }, { "18", 18 }, { "20", 20 }, { "24", 24 } }),
    Def("pos", "위치", "세밀하게 옮기기는 /kqg 아이콘 위치 위 0 8", { { "위", "top" }, { "왼쪽", "left" }, { "오른쪽", "right" } }),
    Def("mode", "여러 개일 때", "하나 = 대표 아이콘과 남은 개수, 나란히 = 2개까지", { { "하나", "one" }, { "나란히", "row" } }),
    Def("mouse", "아이콘에 마우스", "켜면 아이콘 자체에도 툴팁이 뜹니다. 끄면 아이콘이 마우스를 가로막지 않습니다"),
  } },
  { title = "더 보여 줄 것 (기본은 모두 숨김)", defs = {
    Def("wide", "넓은 지역 드롭", "몬스터 30종 이상이 떨어뜨리는 아이템. 켜면 아이콘이 아주 많아집니다"),
    Def("gray", "회색 퀘스트", "지금 레벨에서 회색(저레벨)인 퀘스트의 아이템. 흐리게 보입니다"),
    Def("unverified", "미검증 자료", "출몰 위치를 확인하지 못한 아이템까지 보여 줍니다. 틀릴 수 있습니다"),
  } },
}

local registered = false
local function Register()
  local a, kit = Core()
  if registered or not a or not K.StarterSettings then return registered end
  registered = true
  a.RegisterPage("settings", "starter", { title = "시작 아이템", order = 30, module = "KQuestGuide", tick = false,
    build = function(parent, pg)
      pg.P = kit.Settings(parent, { groups = GROUPS, onChange = function() pg.P.Refresh() end })
      pg.rows = pg.P.rows
    end,
    refresh = function(pg) pg.P.Refresh() end })
  return true
end

-- 설정 화면 열기. 열었으면 true
K.OpenStarterSettings = function()
  local a = Core()
  if not a or not Register() or type(a.OpenMain) ~= "function" then return false end
  a.OpenMain("settings", "starter")
  return true
end

if not Register() then
  local w = CreateFrame("Frame")
  w:RegisterEvent("PLAYER_LOGIN")
  w:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_LOGIN")
    Register()
  end)
end
