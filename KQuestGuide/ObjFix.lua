-- KQuestGuide 목표 위치 보정 (자동 생성 파일 - 직접 수정하지 마세요)
-- 출처: 상수가 직접 플레이한 진행 기록(목표가 오른 순간의 위치). 자료 지점이 실제와 크게 다른 목표만 실제 위치로 바꿉니다.
-- 만든 도구: AddOns 최상위 저장소 docs/tools/kqg_obj_fix.lua (기준은 도구 머리말). 점검 보고서 B-3·E4.
-- Objectives.lua·ObjectivesForever.lua는 바꾸지 않고, 읽은 뒤 해당 목표 줄만 바꿉니다. 다른 목표 줄·표시(gen 등)는 그대로.
-- 퀘스트 11개, 목표 12개
-- [퀘스트 번호] = { [목표 이름] = { { 지역, x, y, 기록 수 }, ... } }
local FIX = {
[20]={["마모된 도끼"]={{44,36.0,12.9,4},{44,38.9,18.7,2},{44,31.2,10.9,3}}}, -- 검은바위부족의 위협
[91]={["잿빛가죽일족 펜던트"]={{44,76.3,47.0,2},{44,75.3,41.3,3},{44,72.8,35.3,3},{44,67.4,41.3,2}}}, -- 솔로몬의 법
[92]={["질긴 독수리 고기"]={{44,55.0,76.7,5}},["파삭파삭한 거미 고기"]={{44,23.7,74.5,2},{44,14.1,70.9,2}}}, -- 붉은마루산 굴라시 스튜
[103]={["기름 주머니"]={{40,46.9,67.5,5}}}, -- 불꽃을 지키는 자
[127]={["점박이 개복치"]={{44,43.9,71.2,10}}}, -- 물고기 매매
[150]={["멀록 지느러미"]={{44,44.4,70.9,8}}}, -- 침입자 멀록
[275]={["수렁이끼괴물"]={{11,39.7,32.7,6},{11,22.4,29.6,4},{11,17.8,26.8,2}}}, -- 대지의 상처
[484]={["새끼 악어 가죽"]={{11,29.2,36.9,4}}}, -- 새끼 악어 가죽
[986]={["고급 달표범 모피"]={{148,60.5,10.7,4}}}, -- 사라진 주인
[1138]={["맛좋은 게살"]={{148,35.8,75.2,6}}}, -- 바다의 열매
[2138]={["광포한 엉겅퀴곰"]={{148,38.4,73.3,14},{148,37.6,78.3,2},{148,39.2,68.1,4}}}, -- 병든 엉겅퀴곰 처치
}
if KQG then KQG.ObjFix = FIX end   -- 생성 도구가 기존 보정을 읽는 데 씀
local OBJ = KQG_OBJ
if not OBJ then return end
for q, t in pairs(FIX) do
  local list = OBJ[q]
  if type(list) == "table" then
    local kind = {}
    for _, o in ipairs(list) do if type(o) == "table" and o[2] then kind[o[2]] = kind[o[2]] or o[1] end end
    local new = {}
    for k, v in pairs(list) do if type(k) ~= "number" then new[k] = v end end   -- gen 등 표시는 그대로
    for _, o in ipairs(list) do
      if not (type(o) == "table" and t[o[2]] and kind[o[2]]) then new[#new + 1] = o end
    end
    for name, pts in pairs(t) do
      if kind[name] then
        for _, p in ipairs(pts) do new[#new + 1] = { kind[name], name, p[1], p[2], p[3] } end
      end
    end
    OBJ[q] = new
  end
end
