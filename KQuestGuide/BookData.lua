-- 책 반납 퀘스트: 책 위치 표 (BookAlert.lua가 읽습니다)
-- 책(또는 문서)을 모아 반납하는 퀘스트입니다. 10개를 내면 목걸이, 20개를 내면 반지를 받고, 순서나 선행 퀘스트는 없습니다.
-- (0.95.0) 보상 단계는 10 · 20 · 25 · 35권 네 번입니다(아래 K.BookTiers). 몇 권을 냈는지는 서버가 세므로 애드온은 완료 기록으로 추정합니다.
-- 반납 NPC: 얼라이언스는 스톰윈드 마법사 지구의 Garion Wendell, 호드는 언더시티 가운데 원형 1시 방향의 Owen Thadd.
-- 60레벨 책 8권(lv60)은 반납 NPC가 다릅니다: 스톰윈드 Jennea Cannon, 언더시티 Oran Snakewrithe.
--
-- 자료 출처 (README.md "데이터 출처와 연락처" 표에도 적음)
--   * (0.32.0) 지도 번호·좌표·아이템 번호·반납 퀘스트 번호: QuestieDB(GPL-3.0)의 WoW: Forever 데이터 (2026-11-24)
--       https://github.com/Questie/QuestieDB
--     퀘스트의 수집 목표 아이템(10칸), 시작 오브젝트(2칸), 그 오브젝트의 생성 위치(4칸)를 읽고, 지역 번호를 지도 번호로 바꿨습니다.
--   * 책 이름: 게임 속 이름을 사용자가 확인한 8권은 그 이름, 나머지는 아래 인벤 글의 번역 이름입니다.
--     화면에는 게임이 알려 주는 아이템 이름(아이템 번호로 찾음)을 먼저 보여 주므로, 번역 이름은 그 이름을 받기 전까지만 보입니다.
--   * (0.27.0) 처음 목록: 인벤 와우 포에버 게시판 "책 반납을 위한 수집 위치" (2026-09-25)
--       https://www.inven.co.kr/board/wow/6567/1684
--     이 글의 원 출처는 Wowhead 시즌 오브 디스커버리 마법사 주문력 룬 가이드이고, 책 제목은 제미나이 번역입니다.
--   * 반납 장소, 줍는 요령: 유튜브 영상 "[와우 포에버] 책 반납 퀘스트 목걸이 반지 얻기" (시후XIHUGAME, 2026-09-28)
--       https://youtu.be/cKsdx2ydH6Y
--     영상과 댓글에서 본 요령: 검은바위 산 안쪽은 아이템이 몬스터보다 먼저 보이니 먼저 클릭합니다.
--     동부 역병지대는 옆의 박쥐가 가장 멀리 갔을 때 줍습니다. 티리스팔 숲은 경비병이 있어 가장 어렵습니다.
--
-- 채우는 방법
--   1) 게임에서 책 앞에 서서  /kqg 책 추가 책이름  (아이템 번호를 알면  /kqg 책 추가 12345 책이름)
--      → 저장 데이터에 들어가고 바로 알림에 쓰입니다.  /kqg 책 내보내기  로 이 표 형식으로 볼 수 있습니다.
--   2) 이 파일에 직접 적기.  /kqg 책 위치  가 지금 위치를 아래 줄 형식으로 알려 줍니다.
--
-- 한 줄 = 한 지점입니다. 칸 설명
--   map      지도 번호 (숫자). 있으면 zone보다 먼저 씁니다. /kqg 책 위치 로 확인
--   zone     지역 이름. map이 없을 때 지도 이름과 비교하고, map이 있으면 화면 표시에만 씁니다
--   x, y     좌표 0~100. 비어 있으면 알림에 쓰지 않고 목록에 "좌표 없음"으로만 보입니다
--   book     책 이름 (게임에서 아이템 이름을 받기 전까지 보일 이름)
--   item     아이템 번호 (숫자). 가방·은행에 있는지 이 번호로 확인합니다
--   itemName 아이템 이름. 번호를 모를 때 이름으로 가방을 찾습니다
--   quest    반납 퀘스트 번호. 이 퀘스트를 끝냈으면(반납했으면) 알리지 않습니다
--   lv60     true면 60레벨 책 (반납 NPC가 다름)
--   oldBook  0.31 이전의 책 이름. 그때 눌러 둔 "수집 완료" 표시를 계속 인정하는 데 씁니다
--   doubt    Forever에 없을 수 있는 책. 글을 적으면 알리지 않고 목록에 "확인 필요"로 보이며, 이 글을 함께 보여 줍니다
--   memo     메모 (알림 창에 같이 보입니다)
--   tier     (0.95.0) 책 퀘스트 레벨대 20 · 35 · 45 · 60 (QuestieDB 1.1.14 퀘스트 레벨). 책 수집 화면의 정렬과 표시에만 씁니다
--   trust    (0.95.0) 위치 신뢰도. 없으면 자료 두 곳 이상이 같음(게임 확인 전), "conflict" 자료끼리 다름, "unverified" 자료가 한 곳뿐

local K = KQG
if type(K) ~= "table" then return end

local IN_BRM = "검은바위 산 안쪽(검은바위 나락 던전 밖)입니다. 산 안에서는 지도가 바뀌어 알림이 뜨지 않을 수 있습니다."

K.BookData = {
  -- 동부 왕국
  { map = 1416, zone = "알터랙 산맥", x = 48.4, y = 57.6, book = "방어 마법 101", item = 215815, quest = 79948, tier = 35 },
  { map = 1417, zone = "아라시 고원", x = 73.6, y = 65.2, book = "거짓의 거미줄: 신화와 전설의 진실", item = 215816, quest = 79949, tier = 35 },
  { map = 1418, zone = "황야의 땅", x = 56.7, y = 39.9, book = "미라: 불쾌한 언데드 가이드", item = 215820, quest = 79951, tier = 35 },
  { map = 1428, zone = "불타는 평원", x = 29.0, y = 28.9, book = "돌로 만든 설계도", item = 220349, quest = 81953, tier = 45, trust = "conflict", memo = IN_BRM },
  { map = 1419, zone = "저주받은 땅", x = 55.4, y = 32.2, book = "소환사의 마법서", item = 220353, quest = 81956, tier = 45, trust = "unverified" },
  { map = 1428, zone = "불타는 평원", x = 26.4, y = 24.4, book = "마그마인가 라바인가?", item = 228133, quest = 84396, tier = 60, trust = "conflict", lv60 = true,
    memo = IN_BRM .. " 몬스터보다 책이 먼저 보이니 먼저 클릭합니다." },
  { map = 1431, zone = "그늘숲", x = 16.7, y = 28.4, book = "해부학에 반하는 범죄", item = 209849, quest = 78147, tier = 20 },
  { map = 1423, zone = "동부 역병지대", x = 71.9, y = 48.3, book = "빛에 대한 연구", item = 228135, quest = 84398, tier = 60, lv60 = true },
  { map = 1423, zone = "동부 역병지대", x = 26.4, y = 15.1, book = "스컬지: 언데드 위협인가 오해인가?", item = 228140, quest = 84401, tier = 60, lv60 = true },
  { map = 1423, zone = "동부 역병지대", x = 47.3, y = 42.2, book = "기사와 숙녀", item = 228138, quest = 84400, tier = 60, lv60 = true },
  { map = 1429, zone = "엘윈 숲", x = 65.4, y = 70.1, book = "대마법사 테오크리투스의 연구 일지", item = 203755, quest = 79092, tier = 20 },
  { map = 1425, zone = "동부 내륙지", x = 36.0, y = 72.8, book = "독성 여정", item = 220350, quest = 81954, tier = 45 },
  { map = 1455, zone = "아이언포지", x = 76.0, y = 10.4, book = "대마법사 안토니다스: 무삭제 자서전", item = 203754, quest = 79091, tier = 20 },
  { map = 1427, zone = "이글거리는 협곡", x = 37.8, y = 49.3, book = "금속의 마음", item = 220352, quest = 81955, tier = 45 },
  { map = 1432, zone = "모단 호수", x = 35.6, y = 48.9, book = "놈리건의 루미: 작품 모음집", item = 208860, quest = 79093, tier = 20, oldBook = "놈리건의 루미: 선집" },
  { map = 1432, zone = "모단 호수", x = 77.4, y = 14.0, book = "마술사 왕의 룬", item = 209850, quest = 78148, tier = 20, oldBook = "마법사 왕들의 룬" },
  { map = 1421, zone = "은빛소나무 숲", x = 43.4, y = 41.2, book = "아타에릭: 비전 골동품에 대하여", item = 210177, quest = 79096, tier = 20, trust = "unverified",
    memo = "한동안 보이지 않았지만 10월 중순부터 다시 있다는 보고가 있습니다." },
  { map = 1421, zone = "은빛소나무 숲", x = 63.5, y = 63.2, book = "달라란 다이제스트 제23권", item = 209844, quest = 78127, tier = 20 },
  { map = 1434, zone = "가시덤불 골짜기", x = 41.5, y = 50.8, book = "바실리스크: 석화를 두려워해야 하는가?", item = 213165, quest = 79535, tier = 35 },
  { map = 1435, zone = "슬픔의 늪", x = 61.5, y = 22.5, book = "악마 애완동물 돌보기 러다이트 가이드", item = 215824, quest = 79953, tier = 35, trust = "conflict",
    doubt = "Forever에는 이 책의 반납 퀘스트가 없다는 보고가 있어 알리지 않습니다." },
  { map = 1435, zone = "슬픔의 늪", x = 70.0, y = 51.0, book = "혈빛 마법", item = 220345, quest = 81947, tier = 45, trust = "conflict" },
  { map = 1420, zone = "티리스팔 숲", x = 59.4, y = 52.3, book = "연금술사의 형이상학 입문서", item = 208185, quest = 79095, tier = 20,
    memo = "경비병이 있어 가장 어려움. 실패하면 경비병이 사라질 때까지 기다렸다가 다시" },
  { map = 1422, zone = "서부 역병지대", x = 69.4, y = 72.8, book = "강령술 101", item = 228141, quest = 84402, tier = 60, lv60 = true },
  { map = 1422, zone = "서부 역병지대", x = 38.2, y = 54.6, book = "언데드 감자", item = 228132, quest = 84395, tier = 60, lv60 = true },
  { map = 1436, zone = "서부 몰락지대", x = 45.4, y = 70.4, book = "마술과 비술", item = 209845, quest = 78142, tier = 20, oldBook = "마법과 매혹" },
  { map = 1436, zone = "서부 몰락지대", x = 52.7, y = 53.8, book = "놈리건의 루미: 작품 모음집", item = 208860, quest = 79093, tier = 20,
    memo = "같은 책의 두 번째 지점입니다(모단 호수에도 있음). Forever에는 이 지점이 없다는 보고도 있습니다." },
  { map = 1437, zone = "저습지", x = 33.6, y = 47.9, book = "고아즈 두루마리", item = 209848, quest = 78146, tier = 20 },
  -- 칼림도어
  { map = 1447, zone = "아즈샤라", x = 20.7, y = 62.0, book = "일상 에티켓", item = 220348, quest = 81952, tier = 45 },
  { map = 1439, zone = "어둠의 해안", x = 59.6, y = 22.2, book = "나르탈라스 알마낙 제74권", item = 209843, quest = 78124, tier = 20 },
  { map = 1443, zone = "잊혀진 땅", x = 55.0, y = 26.2, book = "악마와 나", item = 215817, quest = 79950, tier = 35, oldBook = "악마와 당신" },
  { map = 1445, zone = "먼지진흙 습지대", x = 57.2, y = 20.8, book = "롸롸롸롸! (RwlRwlRwlRwl!)", item = 215822, quest = 79952, tier = 35 },
  { map = 1448, zone = "악령의 숲", x = 65.2, y = 3.3, book = "칼림도어 북부 - 종합 가이드", item = 228134, quest = 84397, tier = 60, lv60 = true,
    memo = "나무구렁 요새 안. 안에서는 지도가 바뀌어 알림이 뜨지 않을 수 있습니다." },
  { map = 1444, zone = "페랄라스", x = 50.6, y = 15.7, book = "리미널과 비전", item = 220347, quest = 81951, tier = 45, trust = "unverified",
    doubt = "Forever에는 이 책의 반납 퀘스트가 없다는 보고가 있어 알리지 않습니다." },
  { map = 1454, zone = "오그리마", x = 38.7, y = 78.4, book = "타조의 교훈", item = 207972, quest = 79094, tier = 20 },
  { map = 1442, zone = "돌발톱 산맥", x = 74.4, y = 85.7, book = "대지의 분노", item = 209851, quest = 78149, tier = 20 },
  { map = 1446, zone = "타나리스", x = 72.7, y = 47.8, book = "파도현자의 전설", item = 220346, quest = 81949, tier = 45 },
  { map = 1413, zone = "불모의 땅", x = 56.3, y = 8.8, book = "비전 시스템 매뉴얼", item = 209847, quest = 78145, tier = 20 },
  { map = 1413, zone = "불모의 땅", x = 62.7, y = 36.3, book = "박스탄: 파괴 마법에 관하여", item = 208800, quest = 79097, tier = 20, oldBook = "백스탄: 파괴 마법에 대하여" },
  { map = 1413, zone = "불모의 땅", x = 49.3, y = 33.0, book = "꿈꾸는 자의 비밀", item = 209846, quest = 78143, tier = 20, trust = "conflict", oldBook = "꿈꾸는 자들의 비밀",
    memo = "통곡의 동굴 던전 입구 바로 바깥" },
  { map = 1441, zone = "버섯구름 봉우리", x = 34.4, y = 40.1, book = "지오맨시: 차가운 돌의 진실", item = 215683, quest = 79947, tier = 35 },
  { map = 1452, zone = "여명의 설원", x = 60.7, y = 37.7, book = "콰-쾅! (Ka-Boom!)", item = 228136, quest = 84399, tier = 60, lv60 = true },
}

-- (0.95.0) 책 반납 NPC. 자료: QuestieDB 1.1.14 WoW: Forever(NPC 번호·생성 위치, 2026-12-13). 사용자가 [반납하러 가기]를 누를 때만 씁니다.
--   K.BookTurnIn[진영 "A"/"H"] = { lib = 사서(20·35·45레벨 책과 보상 단계), lv60 = 60레벨 책 담당 }
--   check: 자료끼리 다르거나 게임에서 확인하지 못한 점. 화면에 "확인 필요"로 보입니다
--   (60레벨 책의 반납 NPC는 QuestieDB는 아래 두 사람, method.gg 글은 사서로 적어 서로 다름)
local LV60_CHECK = "60레벨 책을 받는 NPC는 자료마다 달라 게임에서 확인이 필요합니다."
K.BookTurnIn = {
  A = {
    lib = { npc = 211033, name = "Garion Wendell", map = 1453, area = 1519, zone = "스톰윈드", x = 48.94, y = 86.54 },
    lv60 = { npc = 5497, name = "Jennea Cannon", map = 1453, area = 1519, zone = "스톰윈드", x = 49.56, y = 85.8, check = LV60_CHECK },
  },
  H = {
    lib = { npc = 211022, name = "Owen Thadd", map = 1458, area = 1497, zone = "언더시티", x = 73.4, y = 33.0 },
    lv60 = { npc = 7825, name = "Oran Snakewrithe", map = 1458, area = 1497, zone = "언더시티", x = 73.06, y = 32.85, check = LV60_CHECK },
  },
}

-- (0.95.0) 보상 단계 "도서관의 친구": 반납한 책이 books권에 이르면 받는 퀘스트 (번호·수락 레벨: QuestieDB 1.1.14)
--   권수 출처: 10·20권은 여러 글, 25권은 QuestieDB 목표 글, 35권은 warcraft.wiki.gg 한 곳
--   side: 시작 NPC 자료가 있는 진영(없으면 공통), at: 보상을 주는 NPC 칸(K.BookTurnIn), check: 확인 필요한 점
K.BookTiers = {
  { quest = 78150, books = 10, req = 1, at = "lib" },
  { quest = 79536, books = 20, req = 20, at = "lib" },
  { quest = 82208, books = 25, req = 35, at = "lib" },
  { quest = 84394, books = 35, req = 50, at = "lv60", side = "A",
    check = "35권은 자료가 한 곳뿐이고, 호드가 어디서 받는지는 자료가 없습니다." },
}
