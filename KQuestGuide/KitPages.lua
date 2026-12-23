-- (0.80.0) 통합 메인 창 카드 페이지 — 코어 공통 페이지 틀(AzerothCompanion.Get("Kit"), 코어 0.5.0+)로 새로 그린 길잡이 화면
--   AGENTS.md 0-0절 / research/main_ui/14_PAGE_KIT.md: 메인 창의 모든 페이지는 틀(대시보드·목록+상세·설정)로만 조립합니다.
--   예전 창(KQGQuestSearchFrame 등)은 그대로 남습니다: 코어가 없거나 0.5.0보다 오래되었거나, 예전 창 스위치를 켜면 예전처럼 따로 뜹니다.
--   (0.92.0) 파티, (0.93.0) 추천은 예전 창을 없앴고 이 페이지만 있습니다. (0.98.0) 레벨링은 처음부터 이 페이지만 있습니다.
--   여는 함수(명령·≡ 메뉴·단추)는 감싸서, 메인 창을 쓰는 동안에는 메인 창의 그 페이지를 열고 닫습니다.
--   이 파일이 맡은 페이지는 MainPages.lua E.NATIVE에 적혀 있고, 그 페이지는 EmbedWindow(옛 창 띄우기)로 등록하지 않습니다.
local K = KQG
if type(K) ~= "table" then return end
local E = K.MainPages
if type(E) ~= "table" then return end

local KP = {}
K.KitPages = KP

local function Core() return rawget(_G, "AzerothCompanion") end
local function Kit()
  local a = Core()
  if type(a) ~= "table" or type(a.Get) ~= "function" then return nil end
  local ok, k = pcall(a.Get, "Kit")
  return ok and type(k) == "table" and k or nil
end
KP.Kit = Kit
local function Skin()
  local a = Core()
  local ok, s = pcall(a.Get, "Skin")
  return ok and s or nil
end
local function Print(m) if K.Print then K.Print(m) end end

-- 페이지 정의: key = MainPages E.NATIVE 열쇠
KP.PAGES = {}
KP.pg = {} -- 만든 페이지 표(시험용)

local function Dirty(cat, id)
  local a = Core()
  if a and type(a.MarkPageDirty) == "function" then pcall(a.MarkPageDirty, cat, id) end
end

-- 여는 함수 감싸기: 메인 창을 쓰는 동안은 메인 창의 그 페이지를 열고, 이미 그 페이지면 메인 창을 닫음
--   pass(...)가 true를 돌려주면 원래 함수를 그대로 부름 (예: /kqg 던전 on|off 알림 설정)
local function Route(t, fname, cat, id, pass)
  if type(t) ~= "table" or type(t[fname]) ~= "function" then return end
  local mark = "__kitRoute_" .. fname
  if rawget(t, mark) then return end
  local orig = t[fname]
  t[mark] = orig
  t[fname] = function(...)
    if pass and pass(...) then return orig(...) end
    local a = Core()
    if E.Embedded() and a then
      local shown, c, i = a.MainState()
      if shown and c == cat and i == id then a.CloseMain() else Dirty(cat, id) a.OpenMain(cat, id) end
      return
    end
    return orig(...)
  end
end
KP.Route = Route


---------------------------------------------------------------------------
-- 모험 › 추천 (목록+상세형) — (0.93.0) 엔진 등급·이유 (RecommendEngine.lua, research/recommended_quest/ 승인 D-1~D-7)
--   도구줄: (0.95.0) 보기 알약 [추천 퀘스트 | 책 수집 N/M] + 등급 알약(전체/최우선/추천/조건부/향후/제외, 있을 때만 검증 대기·완료)
--   목록: 제목 / 첫 이유 한 줄 / 추천 레벨 / 등급 알약. 정렬 = 등급 → 가치 → 진행 중 → 가까운 곳 → 레벨 여유 → 자료 순서
--   상세: 등급·상태 알약, 값 표(상태·레벨·보상 "지금 N칸 → M칸"·꼬리표), 이유·조건·주의, 단계 목록(누르면 그 단계 길 안내),
--         [길 안내] [관심 없음]/[다시 추천]
--   (0.93.0) 예전 추천 창(KQGRecommendFrame)은 없앴습니다. 여는 함수는 KP.OpenRecommend로 이 페이지를 엽니다.
---------------------------------------------------------------------------
local function Strip(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

local function RecState(st)
  local T = Skin().T
  if st == "done" then return "완료", T.success end
  if st == "owned" then return "보유", T.success end
  if st == "progress" then return "진행 중", T.info end
  if st == "none" then return "미수락", T.text2 end
  return "확인 불가", T.muted
end
local function QState(st)
  local T = Skin().T
  if st == "done" then return "완료", T.success end
  if st == "complete" then return "제출 가능", T.gold end
  if st == "accepted" then return "진행 중", T.info end
  if st == "none" then return "미수락", T.muted end
  return "확인 불가", T.muted
end
-- 등급 알약 색
local function GradeColor(g)
  local T = Skin().T
  if g == "top" then return T.accent end
  if g == "rec" then return T.info end
  if g == "cond" then return T.warning end
  if g == "later" then return T.text2 end
  if g == "done" then return T.success end
  return T.muted
end
-- 엔진 상태 알약 색
local function StatusColor(st)
  local T = Skin().T
  if st == "complete" then return T.gold end
  if st == "accepted" then return T.info end
  if st == "ok" then return T.success end
  if st == "done" or st == "owned" then return T.success end
  if st == "unknown" then return T.muted end
  return T.warning
end
KP.RecState, KP.QState, KP.GradeColor = RecState, QState, GradeColor

-- 알약 순서. 검증 대기·완료는 개수가 있을 때만
KP.REC_PILLS = { "all", "top", "rec", "cond", "later", "skip", "wait", "done" }

local function RecBuild(parent, pg)
  pg.view = "rec"   -- "rec" 추천 퀘스트 / "book" 책 수집 (0.95.0, 저장하지 않음)
  local Kt = Kit()
  local P = Kt.ListDetail(parent, {
    toolbar = true, listTitle = "추천 퀘스트", detailTitle = "자세히", ratio = 0.5,
    list = { twoLine = true, rightW = 54, empty = "이 등급에 지금 캐릭터가 할 추천 퀘스트가 없습니다.",
      onSelect = function(it)
        if pg.view == "book" then
          pg.bookSel = it.key ~= pg.bookSel and it.key or nil   -- 같은 줄을 다시 누르면 요약
          return KP.BookRefresh(pg, true)
        end
        local r = K.RecAPI.DB()
        if r then r.sel = it.key end
        KP.RecRefresh(pg, true)
      end },
  })
  pg.P = P
end

---------------------------------------------------------------------------
-- 모험 › 추천의 [책 수집] 보기 (0.95.0, research/book_collection/ 승인 D-1~D-8)
--   같은 목록+상세 틀을 그대로 씁니다. 수집 상태는 KQG.BookAPI(BookAlert.lua), 길 안내는 KQG.BookGuide(BookGuide.lua)만 부릅니다.
--   목록: 미수집(내 레벨에 맞는 것 → 같은 지도 가까운 순 → 같은 대륙 → 낮은 레벨대) → 보유 → 기록만 → 직접 표시 → 확인 필요 → 반납 완료
--   상세: 고른 책 / 고른 책이 없으면(같은 줄을 다시 누르면) 전체 요약과 보상 단계
---------------------------------------------------------------------------
local BOOK_ORDER = { none = 1, owned = 2, seen = 3, marked = 4, doubt = 5, turned = 6 }
local function BookPill(st)
  local T = Skin().T
  if st == "owned" then return { "✓ 수집 · 반납 대기", T.gold } end
  if st == "turned" then return { "✓ 반납 완료", T.success } end
  if st == "seen" then return { "가방·은행에 없음", T.warning } end
  if st == "marked" then return { "직접 표시", T.muted } end
  if st == "doubt" then return { "확인 필요", T.warning } end
  return { "미수집", T.muted }
end
local function TrustPill(b)
  local T = Skin().T
  if b.user then return { "직접 기록한 위치", T.info } end
  if b.trust == "conflict" then return { "위치 자료 엇갈림", T.warning } end
  if b.trust == "unverified" then return { "위치 미확인", T.warning } end
  return { "위치 일부 확인", T.info }
end
KP.BookPill = BookPill

local function BookApi() return type(K.BookAPI) == "table" and K.BookAPI or nil end
local function BookProgress()
  local A = BookApi()
  local ok, p = pcall(function() return A.Progress() end)
  return ok and type(p) == "table" and p or nil
end

-- 보기 알약 [추천 퀘스트 | 책 수집 N/M] (도구줄 맨 왼쪽)
local function ViewPills()
  local p = BookProgress()
  return { { "view:rec", "추천 퀘스트" }, { "view:book", p and string.format("책 수집 %d/%d", p.turned, p.total) or "책 수집" } }
end
-- 보기 알약을 눌렀으면 보기를 바꾸고 true
local function PickView(pg, key)
  if key ~= "view:rec" and key ~= "view:book" then return false end
  pg.view = key == "view:book" and "book" or "rec"
  KP.RecRefresh(pg)
  return true
end

local function BookIcon(item)
  local f = C_Item and C_Item.GetItemIconByID
  if type(f) == "function" and item then
    local ok, icon = pcall(f, item)
    if ok and icon then return icon end
  end
  return "Interface\\Icons\\INV_Misc_Book_09"
end

-- 보상 단계 한 줄
local function TierLine(p, t)
  local s = string.format("%d권: ", t.books)
  if t.done then s = s .. "✓ 받음"
  elseif t.other then s = s .. "확인 필요"
  elseif p.next == t then
    if p.need > 0 then s = s .. string.format("%d권 남음", p.need)
    elseif p.ready then s = s .. "받을 수 있음(추정)"
    else s = s .. string.format("%d레벨부터", t.req) end
  else s = s .. string.format("수락 %d레벨", t.req) end
  if t.check and not t.done then s = s .. " · " .. t.check end
  return s
end

local function NpcText(n) return string.format("%s · %s %.1f, %.1f", n.name, n.zone, n.x, n.y) end

function KP.BookRefresh(pg, keepOff)
  local T = Skin().T
  local P = pg.P
  P.toolbar:SetPills(ViewPills(), "view:book", function(key) PickView(pg, key) end)
  P.list.rightW = 36
  local A, BG = BookApi(), K.BookGuide
  local p = BookProgress()
  if not (A and BG and p) then
    P.listCard:SetTitle("책 수집")
    P.list:SetEmpty("책 자료를 읽지 못했습니다. 게임을 완전히 다시 시작해 주세요.")
    P.list:SetItems({})
    P.detail:ShowItem({ empty = "책 자료가 없습니다." })
    pg.count = 0
    return
  end
  P.listCard:SetTitle(string.format("반납 %d / %d권", p.turned, p.total)
    .. (p.next and (p.need > 0 and string.format(" · 다음 보상(%d권)까지 %d권", p.next.books, p.need)
      or string.format(" · %d권 보상 %s", p.next.books, p.ready and "받을 차례" or (p.next.req .. "레벨부터"))) or ""))
  P.list:SetEmpty("책 자료가 비어 있습니다.")
  -- 목록
  local here, cur = BG.Here(), BG.Current()
  local rows, sel = {}, nil
  for _, b in ipairs(A.Books()) do
    local st, where = A.State(b)
    local r = { b = b, st = st, where = where, rank = BG.Rank(b, here) }
    rows[#rows + 1] = r
    if b.key == pg.bookSel then sel = r end
  end
  table.sort(rows, function(x, y)
    if x.st ~= y.st then return BOOK_ORDER[x.st] < BOOK_ORDER[y.st] end
    if x.st == "none" and x.rank.fit ~= y.rank.fit then return x.rank.fit end
    return BG.Closer(x.rank, y.rank, x.b.idx, y.b.idx)
  end)
  local items = {}
  for _, r in ipairs(rows) do
    local b, s = r.b, r.rank.spot or r.b.spots[1]
    local now = b.key == cur
    items[#items + 1] = { key = b.key, icon = BookIcon(b.item), title = A.Title(b),
      sub = A.Where(s) .. (r.rank.dist and string.format(" · %d야드", r.rank.dist) or ""),
      right = b.tier and ("Lv " .. b.tier) or nil, pill = BookPill(r.st),
      dim = not now and (r.st == "turned" or r.st == "marked" or r.st == "doubt"), color = now and T.accentText or nil }
  end
  P.list.sel = sel and sel.b.key
  P.list:SetItems(items, keepOff)
  pg.count = #items
  -- 단추: 반납은 낼 책이 있거나 보상을 받을 차례면 주 단추, 모두 끝났으면 누를 수 없음
  local again = function() KP.BookRefresh(pg, true) end
  local turnMain = not p.allDone and (p.owned > 0 or p.ready)
  local buttons = {}
  if sel and sel.rank.spot and sel.rank.near <= 3 then
    buttons[#buttons + 1] = { sel.b.trust == "conflict" and "대략 위치 안내" or "위치 안내",
      (sel.st == "none" and not turnMain) and "primary" or "secondary", function() BG.GoBook(sel.b) again() end, 100 }
  end
  if p.left > 0 then
    buttons[#buttons + 1] = { "다음 미수집 책", (not turnMain and not (sel and sel.st == "none")) and "primary" or "secondary", function()
      local b = BG.GoNext(pg.bookSel)
      if b then pg.bookSel = b.key end
      again()
    end, 106 }
  end
  if p.allDone then
    buttons[#buttons + 1] = { "모두 반납", "ghost", nil, 106 }
  else
    buttons[#buttons + 1] = { "반납하러 가기", turnMain and "primary" or "secondary", function() BG.TurnIn() again() end, 106 }
  end
  -- 상세: 요약
  if not sel then
    local lines = { "보상 단계 (남은 권수는 완료 기록으로 센 추정)" }
    for _, t in ipairs(p.tiers) do lines[#lines + 1] = "• " .. TierLine(p, t) end
    lines[#lines + 1] = "왼쪽에서 책을 고르면 위치와 메모가 나옵니다."
    local kv = {
      { "반납 완료", string.format("%d / %d권", p.turned, p.total), p.turned > 0 and T.success or nil },
      { "반납 대기", p.owned .. "권", p.owned > 0 and T.gold or nil },
      { "미수집", p.left .. "권" },
    }
    if p.seen + p.marked + p.doubt > 0 then
      kv[#kv + 1] = { "그 밖", string.format("기록만 %d · 직접 표시 %d · 확인 필요 %d", p.seen, p.marked, p.doubt) }
    end
    P.detail:ShowItem({ title = "도서관 책 수집", sub = "책을 주워 사서에게 내는 한 번짜리 퀘스트 모음",
      badges = p.allDone and { { "✓ 모두 반납", T.success } } or nil,
      kv = kv, text = table.concat(lines, "\n"), buttons = buttons })
    return
  end
  -- 상세: 책 한 권
  local b, s = sel.b, sel.rank.spot or sel.b.spots[1]
  local badges = { BookPill(sel.st), TrustPill(b) }
  if b.key == cur then badges[#badges + 1] = { "안내 중", T.accentText } end
  local near = ({ " (지금 지역)", " (같은 대륙)" })[sel.rank.near] or " (다른 지역)"
  local kv = {
    { "지역", (s.zone or (s.map and K.MapName and K.MapName(s.map)) or "?") .. near },
    { "좌표", s.x and string.format("%.1f, %.1f%s", s.x, s.y, sel.rank.dist and string.format(" · %d야드", sel.rank.dist) or "") or "좌표 없음" },
  }
  local npc = b.quest and BG.Npc(b.lv60 and "lv60" or "lib")
  if npc then kv[#kv + 1] = { "반납 NPC", NpcText(npc), npc.check and T.warning or nil } end
  kv[#kv + 1] = { "번호", (b.quest and ("퀘스트 " .. b.quest) or "퀘스트 없음") .. (b.item and (" · 아이템 " .. b.item) or "") }
  local lines = {}
  if sel.st == "owned" then lines[#lines + 1] = "지금 " .. tostring(sel.where) .. "에 있습니다." end
  if sel.st == "seen" then lines[#lines + 1] = "가방이나 은행에서 본 기록은 있지만 지금은 없고 반납 기록도 없습니다." end
  if sel.st == "marked" then lines[#lines + 1] = "직접 '수집 완료'로 표시한 책입니다. 풀기: /kqg 책 목록 전체 → /kqg 책 취소 번호" end
  if b.trust == "conflict" then lines[#lines + 1] = "위치가 자료마다 조금씩 다릅니다. 근처를 넓게 찾아보세요." end
  for _, sp in ipairs(b.spots) do
    local m = table.concat({ sp.doubt or "", (sp.doubt and sp.memo) and " " or "", sp.memo or "" })   -- 60레벨 반납 NPC는 위 표에 있음
    if sp ~= s then m = "다른 위치: " .. A.Where(sp) .. (m ~= "" and (" — " .. m) or "") end
    if m ~= "" then lines[#lines + 1] = m end
  end
  if npc and npc.check then lines[#lines + 1] = npc.check end
  P.detail:ShowItem({ title = A.Title(b), sub = (b.tier and (b.tier .. "레벨대 책") or "직접 기록한 책") .. " · 줄을 다시 누르면 전체 요약",
    badges = badges, kv = kv, text = #lines > 0 and table.concat(lines, "\n") or nil, buttons = buttons })
end

-- 책 수집 보기로 바꿈 (추천 목록 "도서관의 친구" [책 수집 보기])
function KP.ShowBooks(pg)
  pg = pg or KP.pg.recommend
  if not (pg and pg.P) then return false end
  pg.view, pg.bookSel = "book", nil
  KP.RecRefresh(pg)
  return true
end

-- 보상 한 줄: "이름 16칸 (지금 가장 작은 가방 6칸 → 16칸)"
local function RewardLine(R, RE, rr, ev)
  local slots = RE and RE.Slots and RE.Slots(rr) or (rr.slots or (R.Items()[rr.item] and R.Items()[rr.item][2]))
  local t = R.ItemName(rr.item) .. ((slots and slots > 0) and (" " .. slots .. "칸") or "")
  local bag = ev and ev.bag
  if bag and bag.r == rr and bag.base ~= nil then
    t = t .. string.format(" (지금 %d칸 → %d칸)", bag.base, bag.slots)
  end
  if rr.choice then t = t .. " (고르는 보상)" end
  if R.HasItem(rr.item) then t = t .. " · 보유 중" end
  return t
end

function KP.RecRefresh(pg, keepOff)
  if pg.view == "book" then return KP.BookRefresh(pg, keepOff) end   -- (0.95.0) 보기 알약
  pg.P.listCard:SetTitle("추천 퀘스트")
  pg.P.list.rightW = 54
  pg.P.list:SetEmpty("이 등급에 지금 캐릭터가 할 추천 퀘스트가 없습니다.")
  local R, RE = K.RecAPI, K.RecEngine
  if not (R and R.Ready() and RE) then
    pg.P.list:SetEmpty("추천 퀘스트 자료(RecommendData.lua·RecommendEngine.lua)를 읽지 못했습니다. 게임을 완전히 다시 시작해 주세요.")
    pg.P.list:SetItems({})
    pg.P.detail:ShowItem({ empty = "추천 자료가 없습니다." })
    return
  end
  if K.ReadLog then pcall(K.ReadLog) end
  local r = R.DB() or {}
  local cur = r.grade
  local okAll, all = pcall(RE.All)
  if not okAll or type(all) ~= "table" then all = {} end
  local c = RE.Counts(all)
  c.all = c.top + c.rec + c.cond + c.later + c.skip + c.wait
  local valid = false
  for _, k in ipairs(KP.REC_PILLS) do if k == cur then valid = true end end
  if not valid then cur = "all" end
  -- 보기 알약 + 등급 알약 (개수)
  local pills = ViewPills()
  for _, k in ipairs(KP.REC_PILLS) do
    if (k ~= "wait" and k ~= "done") or (c[k] or 0) > 0 or k == cur then
      pills[#pills + 1] = { k, (k == "all" and "전체" or RE.NAME[k]) .. " " .. (c[k] or 0) }
    end
  end
  pg.P.toolbar:SetPills(pills, cur, function(key)
    if PickView(pg, key) then return end
    local rr = R.DB()
    if rr then rr.grade = key end
    KP.RecRefresh(pg)
  end)
  pg.P.toolbar.pills[1]:SetKind("selected")   -- 지금 보기 = 추천 퀘스트
  -- 목록
  local items, selV, shown = {}, nil, {}
  for _, ev in ipairs(all) do
    local hit = (cur == "all" and ev.grade ~= "done") or ev.grade == cur
    if hit then
      shown[#shown + 1] = ev
      local e = ev.e
      local _, recL = R.EntryLevels(e)
      local reason = RE.FirstReason(ev)
      if reason == "" then reason = (R.CatName[e.cat] or "") end
      items[#items + 1] = { key = e.key, title = R.EntryTitle(e), sub = reason,
        right = (recL and recL > 0) and ("Lv " .. recL) or nil, pill = { RE.NAME[ev.grade] or "", GradeColor(ev.grade) },
        dim = ev.grade == "done" or ev.grade == "skip" or ev.grade == "wait" }
      if e.key == r.sel then selV = ev end
    end
  end
  if not selV then selV = shown[1] end
  pg.P.list.sel = selV and selV.e.key
  pg.P.list:SetItems(items, keepOff)
  pg.count = #items
  -- 상세
  if not selV then
    pg.P.detail:ShowItem({ empty = "왼쪽에서 추천 퀘스트를 고르면 추천 이유·보상·단계·길 안내가 여기에 나옵니다." })
    return
  end
  local ev, e = selV, selV.e
  local st, dn, total, curIdx = R.EntryState(e)
  local minL, recL = R.EntryLevels(e)
  local first = R.Quests()[R.StepPick(e.steps[1])[1] or 0]
  local zone = first and R.ZoneText(first[6])
  local T = Skin().T
  local stText = RE.STATUS_TEXT[ev.status or st] or (RecState(st))
  local kv = {
    { "상태", stText .. (total > 1 and string.format(" (%d / %d 단계)", dn, total) or ""), StatusColor(ev.status or st) },
    { "레벨", string.format("추천 %s · 수락 %s", (recL and recL > 0) and recL or "-", (minL and minL > 0) and minL or "-") },
  }
  local rewards = {}
  for _, rr in ipairs(R.MyRewards(e)) do rewards[#rewards + 1] = RewardLine(R, RE, rr, ev) end
  if #rewards > 0 then kv[#kv + 1] = { "보상", table.concat(rewards, ", "), T.gold } end
  local tags = Strip(R.TagText(e))
  if tags ~= "" then kv[#kv + 1] = { "꼬리표", tags } end
  local lines = {}
  for _, t in ipairs(ev.reasons or {}) do lines[#lines + 1] = "• " .. t end
  for _, t in ipairs(ev.cond or {}) do lines[#lines + 1] = "조건: " .. t end
  if ev.slotNote then lines[#lines + 1] = "참고: " .. ev.slotNote end
  if ev.grade == "wait" then lines[#lines + 1] = "검증 대기: 게임에서 보상·연계를 확인하기 전이라 안내하지 않습니다." end
  if e.note then lines[#lines + 1] = "주의: " .. e.note end
  local steps = {}
  local curId
  for _, ln in ipairs(R.StepLines(e)) do
    local ql, qc = QState(ln.state)
    local now = ln.n == curIdx and st ~= "done"
    if now then curId = ln.id end
    steps[#steps + 1] = { key = ln.id, title = ln.text .. (now and "  ◀ 지금" or ""), sub = ln.sub, pill = { ql, qc }, dim = ln.state == "done" }
  end
  local buttons = {}
  if e.books then buttons[1] = { "책 수집 보기", "primary", function() KP.ShowBooks(pg) end, 100 } end
  if st ~= "done" and st ~= "owned" and curId and ev.grade ~= "wait" then
    buttons[#buttons + 1] = { "길 안내", e.books and "secondary" or "primary", function() R.GuideTo(curId) end, 100 }
  end
  if ev.grade ~= "done" then
    if ev.ignored then
      buttons[#buttons + 1] = { "다시 추천", "secondary", function() RE.SetIgnore(e.key, false) KP.RecRefresh(pg, true) end, 100 }
    else
      buttons[#buttons + 1] = { "관심 없음", "secondary", function() RE.SetIgnore(e.key, true) KP.RecRefresh(pg, true) end, 100 }
    end
  end
  pg.P.detail:ShowItem({
    title = R.EntryTitle(e), sub = (R.CatName[e.cat] or "") .. (zone and (" · 시작 지역 " .. zone) or ""),
    badges = { { RE.NAME[ev.grade] or "", GradeColor(ev.grade) }, { stText, StatusColor(ev.status or st) } },
    kv = kv, text = #lines > 0 and table.concat(lines, "\n") or nil,
    listTitle = total > 1 and string.format("단계 %d개 · 줄을 누르면 그 단계로 길 안내", total) or "퀘스트 · 줄을 누르면 길 안내",
    list = steps, listSel = curId, onPick = function(it) R.GuideTo(it.key) end,
    buttons = #buttons > 0 and buttons or nil,
  })
end

-- (0.93.0) 길잡이 [추천 퀘스트 관리] 단추·≡ 메뉴·/kqg 추천: 메인 창 모험 › 추천을 열고, 이미 그 화면이면 닫음
function KP.OpenRecommend()
  local a = Core()
  if not (KP.registered and type(a) == "table" and type(a.OpenMain) == "function" and type(a.MainState) == "function") then return false end
  local shown, c, i = a.MainState()
  if shown and c == "adventure" and i == "recommend" then a.CloseMain() else Dirty("adventure", "recommend") a.OpenMain("adventure", "recommend") end
  return true
end

KP.PAGES.recommend = {
  cat = "adventure", id = "recommend", title = "추천", order = 30,
  build = RecBuild, refresh = function(pg) KP.RecRefresh(pg, true) end,
  events = { "QUEST_LOG_UPDATE", "QUEST_TURNED_IN", "QUEST_ACCEPTED", "QUEST_REMOVED", "BAG_UPDATE_DELAYED", "PLAYER_LEVEL_UP", "ZONE_CHANGED_NEW_AREA" },
}

---------------------------------------------------------------------------
-- 모험 › 던전 (목록+상세형, 숫자 칸 4개)
--   도구줄: 진영·보스별 탭 알약(개수) / 숫자 칸: 완료 · 받음 · 준비 · 추천 장비 칸
--   왼쪽 목록 = 던전(점 색 = 지금 가기 좋은지, 둘째 줄 판정 글, 오른쪽 완료 수) · 오른쪽 상세 = 던전 이름·입장·권장·입구,
--   퀘스트 목록(구역 제목 줄 + 퀘스트 두 줄, 누르면 길 안내·연계 펼치기) · [입구 길 안내]
---------------------------------------------------------------------------
-- 길잡이 INK 색 → B안 색
local function InkToT(c)
  local T, I = Skin().T, K.Skin and K.Skin.INK or {}
  if c == nil then return T.text2 end
  if c == I.good then return T.success end
  if c == I.warn then return T.warning end
  if c == I.bad then return T.danger end
  if c == I.blue then return T.info end
  if c == I.off then return T.muted end
  if c == I.label then return T.text2 end
  return c
end
local function FitCol(cls)
  local T = Skin().T
  if cls == "good" then return T.success end
  if cls == "soon" then return T.warning end
  if cls == "low" then return T.danger end
  return T.muted
end
KP.InkToT, KP.FitCol = InkToT, FitCol

local function DunBuild(parent, pg)
  local Kt = Kit()
  local A = K.DungeonAPI
  local P = Kt.ListDetail(parent, {
    toolbar = true, stats = 4, listTitle = "던전", detailTitle = "던전 퀘스트", ratio = 0.34,
    list = { twoLine = true, rightW = 40, empty = "던전 자료(DungeonData.lua)를 읽지 못했습니다.",
      onSelect = function(it)
        A.SetSel(it.key)
        pg.qoff = nil
        KP.DunRefresh(pg, true)
      end,
      onEnter = function(row, it) if it.d then A.DungeonTip(row, it.d) end end,
      onLeave = function() GameTooltip:Hide() end },
  })
  pg.P = P
  -- 숫자 칸 4번(추천 장비 칸)에 마우스를 올리면 칸별 비교 툴팁
  local c4 = P.stats.cards[4]
  if c4 and c4.EnableMouse then
    c4:EnableMouse(true)
    c4:SetScript("OnEnter", function(self) if pg.snap then A.CompareTip(self, pg.snap) end end)
    c4:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  parent:HookScript("OnHide", function() A.Reset() end)
end

function KP.DunRefresh(pg, keepOff)
  local A = K.DungeonAPI
  local T = Skin().T
  if not (A and A.Ready()) then
    pg.P.list:SetEmpty("던전 자료(DungeonData.lua)를 읽지 못했습니다.")
    pg.P.list:SetItems({})
    pg.P.detail:ShowItem({ empty = "던전 자료가 없습니다." })
    return
  end
  if K.ReadLog then pcall(K.ReadLog) end
  local level = A.Level()
  local cur = A.Sel()
  -- 왼쪽: 던전 목록
  local items = {}
  for _, o in ipairs(A.Order(level)) do
    local d = o.d
    local _, rec = A.Fit(d, level)
    items[#items + 1] = { key = d.key, d = d, dot = FitCol(o.cls),
      title = A.DName(d) .. (d.raid and " (공격대)" or "") .. (d.up and " (개방 예정)" or ""),
      sub = A.FitText(d, o.cls, rec, o.tt), right = o.tt > 0 and (o.dn .. "/" .. o.tt) or "-",
      dim = o.cls == "past" or o.cls == "done" or o.cls == "off" }
  end
  pg.P.list.sel = cur and cur.key
  pg.P.list:SetItems(items, keepOff)
  if (not keepOff or not pg.scrolled) and cur then
    pg.scrolled = true
    -- 고른 던전이 보이게 넘김
    for i, it in ipairs(items) do
      if it.key == cur.key then
        local fit = pg.P.list:Fit()
        if i > fit then pg.P.list.off = i - math.floor(fit / 2) pg.P.list:Redraw() end
        break
      end
    end
  end
  pg.count = #items
  if not cur then pg.P.detail:ShowItem({ empty = "왼쪽에서 던전을 고르세요." }) return end
  local o = A.Snapshot(cur)
  pg.snap = o
  -- 도구줄: 탭 알약
  local pills = {}
  for _, t in ipairs(o.tabs) do pills[#pills + 1] = { t[1], t[2] .. " " .. t[3] } end
  pg.P.toolbar:SetPills(pills, o.active, function(key)
    A.SetTab(key)
    pg.qoff = nil
    KP.DunRefresh(pg, true)
  end)
  -- 숫자 칸
  local st = pg.P.stats
  st:Set(1, "완료", o.total > 0 and (o.dn .. " / " .. o.total) or "-", o.nw > 0 and ("검증 대기 " .. o.nw) or "내 진영 퀘스트", T.text)
  st:Set(2, "받음", tostring(o.got), "제출·진행 중", o.got > 0 and T.info or T.text)
  local rtxt = o.readyText:gsub("^준비 끝 · ", ""):gsub("^준비 · ", "")
  st:Set(3, "준비", o.ready == true and "끝" or o.ready == false and "남음" or "-", rtxt,
    o.ready == true and T.success or o.ready == false and (o.cls == "past" and T.muted or T.warning) or T.muted)
  st:Set(4, "추천 장비", o.cmp > 0 and (o.cmp .. "칸") or "없음", "보상·드롭 · 올리면 비교", o.cmp > 0 and T.success or T.muted)
  -- 상세: 퀘스트 목록
  local list = {}
  for i, it in ipairs(o.list) do
    if it.section then
      list[#list + 1] = { key = "sec" .. i, head = true, raw = it, dim = it.dim,
        title = it.section, color = it.wait and T.warning or nil }
    else
      local title, sub, pill, flag = A.RowText(it, cur, level)
      list[#list + 1] = { key = "q" .. i .. ":" .. tostring(it.id), raw = it, title = title, sub = sub ~= "" and sub or nil,
        pill = pill and { pill[1], InkToT(pill[2]) } or nil, dim = it.state == "done",
        color = flag.reward and T.success or (flag.miss and T.warning) or nil }
    end
  end
  local guided = A.EntGuided(cur)
  pg.P.detail:ShowItem({
    title = A.DName(cur) .. "  ·  " .. o.fitText,
    sub = o.info ~= "" and o.info or nil,
    listTitle = (o.empty or (#list > 0 and "줄을 누르면 받는 곳(받은 퀘스트는 제출 NPC)으로 길 안내 · 연계는 눌러서 펼치기")) or "",
    list = list, listKeepOff = keepOff,
    onPick = function(it) if A.Click(it.raw) then KP.DunRefresh(pg, true) end end,
    onEnter = function(row, it) if it.raw and (not it.raw.section or it.raw.drops) then A.QuestTip(row, it.raw) end end,
    onLeave = function() GameTooltip:Hide() end,
    buttons = cur.ent and { { guided and "입구 안내 취소" or "입구 길 안내", guided and "secondary" or "primary", function()
      A.GuideEntrance(cur)
      KP.DunRefresh(pg, true)
    end, 120 } } or nil,
  })
end

KP.PAGES.dungeon = {
  cat = "adventure", id = "dungeon", title = "던전", order = 20,
  build = DunBuild, refresh = function(pg) KP.DunRefresh(pg, true) end,
  route = function() Route(K, "DungeonCommand", "adventure", "dungeon", function(arg) return arg == "on" or arg == "off" end) end,
  events = { "QUEST_LOG_UPDATE", "QUEST_TURNED_IN", "QUEST_ACCEPTED", "QUEST_REMOVED", "PLAYER_LEVEL_UP",
    "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED", "GET_ITEM_INFO_RECEIVED" },
  -- 아이템 정보 도착은 읽는 중인 장비 평가가 있을 때만 다시 그림
  check = function(ev) return ev ~= "GET_ITEM_INFO_RECEIVED" or (K.DungeonAPI and K.DungeonAPI.Pending() or 0) > 0 end,
}

---------------------------------------------------------------------------
-- 모험 › 정리 (목록+상세형, 숫자 칸 4개)
--   도구줄: [정리 대상 n] [남긴 퀘스트 n] 알약 + 오른쪽 [선택한 퀘스트 포기 (n)](위험 단추)
--   숫자 칸: 받은 퀘스트 · 회색 · 정리 추천 · 조건부 / 목록: 체크 + 제목 + 판정 이유 + 레벨 + 분류 알약
--   상세: 판정 이유·레벨·보상·후속·출처 + 포기 주의 글 + [체크/해제]. 처음에는 정리 추천만 체크(예전 창과 같음)
---------------------------------------------------------------------------
local function CatPill(cat)
  local T = Skin().T
  if cat == "rec" then return { "정리 추천", T.warning } end
  if cat == "cond" then return { "조건부", T.info } end
  if cat == "keep" then return { "유지", T.success } end
  if cat == "ban" then return { "정리 금지", T.muted } end
  return { "?", T.muted }
end

local function CleanBuild(parent, pg)
  local Kt = Kit()
  pg.checked, pg.view = {}, "list"
  local P = Kt.ListDetail(parent, {
    toolbar = true, stats = 4, listTitle = "정리 대상", detailTitle = "판정", ratio = 0.56,
    list = { twoLine = true, rightW = 44, empty = "정리할 회색 퀘스트가 없습니다.",
      onSelect = function(it) pg.sel = it.key KP.CleanDraw(pg, true) end,
      onCheck = function(it, on)
        if K.CleanupAPI.Busy() then return end
        pg.checked[it.key] = on and true or nil
        KP.CleanDraw(pg, true)
      end },
  })
  pg.P = P
  pg.allBtn = P.listCard:AddHeadButton("모두 선택/해제", "secondary", 104, function()
    local any = false
    for _, it in ipairs(pg.list or {}) do if not pg.checked[it.id] then any = true break end end
    for _, it in ipairs(pg.list or {}) do pg.checked[it.id] = any or nil end
    KP.CleanDraw(pg, true)
  end)
  pg.go = P.toolbar:SetPrimary("선택한 퀘스트 포기 (0)", function()
    local ids = {}
    for _, it in ipairs(pg.list or {}) do if pg.checked[it.id] then ids[#ids + 1] = it end end
    if K.CleanupAPI.Abandon(ids) then pg.checked = {} KP.CleanDraw(pg, true) end
  end, 170)
  pg.go:SetKind("danger")
end

-- 자료 다시 모으기 (체크는 남아 있는 퀘스트만 유지, 새로 보인 정리 추천은 체크)
function KP.CleanRefresh(pg, keepOff)
  local C = K.CleanupAPI
  if not C then return end
  local seen = pg.seen or {}
  pg.list, pg.kept, pg.total = C.Collect()
  local keep = {}
  for _, it in ipairs(pg.list) do
    if seen[it.id] then keep[it.id] = pg.checked[it.id]
    else keep[it.id] = (it.cat == "rec") or nil end
  end
  pg.checked = keep
  pg.seen = {}
  for _, it in ipairs(pg.list) do pg.seen[it.id] = true end
  KP.CleanDraw(pg, keepOff)
end

function KP.CleanDraw(pg, keepOff)
  local C = K.CleanupAPI
  local T = Skin().T
  local list, kept = pg.list or {}, pg.kept or {}
  local nc = { rec = 0, cond = 0, keep = 0, ban = 0 }
  for _, it in ipairs(list) do nc[it.cat or "rec"] = (nc[it.cat or "rec"] or 0) + 1 end
  for _, it in ipairs(kept) do nc[it.cat or "keep"] = (nc[it.cat or "keep"] or 0) + 1 end
  local st = pg.P.stats
  st:Set(1, "받은 퀘스트", tostring(pg.total or 0), "퀘스트 목록 전체", T.text)
  st:Set(2, "회색", tostring(#list + #kept), string.format("내 레벨보다 %d레벨 넘게 낮음", C.GrayRange()), T.text)
  st:Set(3, "정리 추천", tostring(nc.rec), "처음부터 체크됨", nc.rec > 0 and T.warning or T.muted)
  st:Set(4, "조건부", tostring(nc.cond), string.format("유지 %d · 금지 %d", nc.keep, nc.ban), nc.cond > 0 and T.info or T.muted)
  pg.P.toolbar:SetPills({ { "list", "정리 대상 " .. #list }, { "kept", "남긴 퀘스트 " .. #kept } }, pg.view, function(key)
    pg.view = key
    pg.sel = nil
    KP.CleanDraw(pg)
  end)
  local n = 0
  for _, it in ipairs(list) do if pg.checked[it.id] then n = n + 1 end end
  pg.go:SetLabel(string.format("선택한 퀘스트 포기 (%d)", n))
  local can = n > 0 and not C.Busy()
  if can then pg.go:Enable() else pg.go:Disable() end
  pg.go:SetAlpha(can and 1 or 0.45)
  pg.nChecked = n
  local isList = pg.view ~= "kept"
  pg.P.listCard:SetTitle(isList and "정리 대상" or "남긴 회색 퀘스트")
  pg.allBtn:SetShown(isList and #list > 0)
  local src = isList and list or kept
  local items, selIt = {}, nil
  for _, it in ipairs(src) do
    local tags = {}
    if it.dungeon then tags[#tags + 1] = "던전 " .. it.dungeon end
    if it.questie then tags[#tags + 1] = "Questie 판정" end
    items[#items + 1] = { key = it.id, raw = it, title = it.title, sub = it.reason .. (#tags > 0 and (" · " .. table.concat(tags, " · ")) or ""),
      right = "Lv " .. tostring(it.lv), pill = CatPill(it.cat) }
    if isList then items[#items].check = pg.checked[it.id] and true or false end
    if it.id == pg.sel then selIt = it end
  end
  pg.P.list:SetEmpty(isList and "정리할 회색 퀘스트가 없습니다." or "남긴 회색 퀘스트가 없습니다.")
  if not selIt then selIt = src[1] end
  pg.P.list.sel = selIt and selIt.id
  pg.P.list:SetItems(items, keepOff)
  pg.count = #items
  if not selIt then
    pg.P.detail:ShowItem({ empty = isList and "회색 퀘스트가 없어 정리할 것이 없습니다. 회색 퀘스트 = 내 레벨보다 "
      .. C.GrayRange() .. "레벨 넘게 낮은 퀘스트입니다." or "남긴 퀘스트가 없습니다." })
    return
  end
  local it = selIt
  local pill = CatPill(it.cat)
  local kv = { { "판정", (C.CAT_NAME[it.cat] or "?") .. " · " .. it.reason, pill[2] } }
  kv[#kv + 1] = { "레벨", string.format("퀘스트 %s · 내 레벨 %s", tostring(it.lv), tostring(it.myLevel or "?")) }
  local rw = it.rewards or {}
  kv[#kv + 1] = { "보상", #rw > 0 and table.concat(rw, ", ") or "장비 보상 자료 없음", #rw > 0 and T.gold or nil }
  kv[#kv + 1] = { "후속 퀘스트", it.follow and "있음" or "없음" }
  if it.base and it.base ~= it.reason then kv[#kv + 1] = { "기본 판정", it.base } end
  kv[#kv + 1] = { "판정 출처", it.questie and "Questie 데이터베이스" or (it.src or "길잡이 기본 데이터") }
  if it.dungeon then kv[#kv + 1] = { "던전", it.dungeon .. " (" .. tostring(it.dsrc or "?") .. ")" } end
  local text = isList and "포기하면 진행도와 퀘스트 아이템이 사라지며 되돌릴 수 없습니다. 같은 NPC에게서 다시 받을 수는 있습니다."
    or "이 퀘스트는 정리하지 않고 남깁니다. 안내 중·직업·전문기술·추천 퀘스트·가방 보상은 정리 금지, 좋은 장비 보상·연계는 유지입니다."
  local on = pg.checked[it.id]
  pg.P.detail:ShowItem({
    title = it.title, sub = "퀘스트 #" .. tostring(it.id),
    kv = kv, text = text,
    buttons = isList and { { on and "체크 해제" or "포기할 목록에 넣기", on and "secondary" or "primary", function()
      pg.checked[it.id] = (not pg.checked[it.id]) or nil
      KP.CleanDraw(pg, true)
    end, 140 } } or nil,
  })
end

KP.PAGES.cleanup = {
  cat = "adventure", id = "cleanup", title = "정리", order = 40, secure = true,
  build = CleanBuild, refresh = function(pg) KP.CleanRefresh(pg, true) end,
  route = function() Route(K, "CleanupOpen", "adventure", "cleanup") end,
  events = { "QUEST_LOG_UPDATE", "QUEST_REMOVED", "QUEST_ACCEPTED", "PLAYER_LEVEL_UP" },
}

---------------------------------------------------------------------------
-- 모험 › 퀘스트 (목록+상세형) — 퀘스트 찾기(QuestSearch.lua)의 탭·검색·상세를 공통 틀로
--   도구줄: [안내 순서][진행 중][이 지역][찾기] 알약 + (찾기 탭) 오른쪽 검색칸 · 목록 카드 머리: (찾기 탭) [상태: …][진영: …]
--   목록: 퀘스트 이름 / 지역·NPC / 레벨 / 상태 알약 · 상세: 상태·레벨·지역·받는 곳·제출·다음, 못 받는 이유·선행 사슬, [길 안내][건너뛰기 해제]
--   탭·검색어·필터는 QuestSearch의 view 표를 같이 씀(예전 창과 같은 상태)
---------------------------------------------------------------------------
local function QsLook(st)
  local T = Skin().T
  if st == "ok" then return "가능", T.success end
  if st == "inlog" then return "진행", T.quest or T.info end
  if st == "done" then return "완료", T.muted end
  return "불가", T.danger
end

local function QsBuild(parent, pg)
  local Kt = Kit()
  local QS = K.QuestSearch
  local P = Kt.ListDetail(parent, {
    toolbar = true, listTitle = "퀘스트", detailTitle = "자세히", ratio = 0.56,
    list = { twoLine = true, rightW = 40, empty = "",
      onSelect = function(it) QS.View().sel = it.key KP.QsDraw(pg, true) end },
  })
  pg.P = P
  local pending = 0
  pg.search = P.toolbar:AddSearch(220, function(text)
    pending = pending + 1
    local my = pending
    C_Timer.After(QS.DELAY, function()
      if my == pending and parent:IsShown() then QS.View().q = text KP.QsRun(pg) end
    end)
  end, "이름 · NPC · 지역 · 레벨(20-30) · 번호")
  pg.search:SetScript("OnEnterPressed", function(e) e:ClearFocus() QS.View().q = e:GetText() or "" KP.QsRun(pg) end)
  pg.sideBtn = P.listCard:AddHeadButton("진영: 내 진영", "secondary", 96, function()
    local v = QS.View()
    v.anySide = not v.anySide
    KP.QsRun(pg)
  end)
  pg.stateBtn = P.listCard:AddHeadButton("상태: 전체", "secondary", 100, function()
    local v = QS.View()
    local i = 1
    for k, x in ipairs(QS.FILTERS) do if x == v.state then i = k end end
    v.state = QS.FILTERS[i % #QS.FILTERS + 1]
    KP.QsRun(pg)
  end)
end

-- 목록 다시 모으기 (QS.Run과 같은 규칙, 창은 그리지 않음)
function KP.QsRun(pg, keepOff)
  local QS = K.QuestSearch
  local v = QS.View()
  local tl = v.tab ~= "find" and QS.TabList(v.tab)
  if tl then v.list, v.cut = tl, false
  else v.list, v.cut = QS.Search(v.q or "", { state = v.state, anySide = v.anySide }) end
  if v.sel then
    local keep = false
    for _, it in ipairs(v.list) do if it.id == v.sel then keep = true break end end
    if not keep then v.sel = nil end
  end
  KP.QsDraw(pg, keepOff)
end

function KP.QsDraw(pg, keepOff)
  local QS = K.QuestSearch
  local v = QS.View()
  local pills = {}
  for _, d in ipairs(QS.TABS) do pills[#pills + 1] = { d[1], d[2] } end
  pg.P.toolbar:SetPills(pills, v.tab, function(key)
    v.tab = key
    v.sel = nil
    KP.QsRun(pg)
  end)
  local find = v.tab == "find"
  pg.search:SetShown(find)
  if find and (pg.search:GetText() or "") ~= (v.q or "") then pg.search:SetText(v.q or "") end
  pg.stateBtn:SetShown(find)
  pg.sideBtn:SetShown(find)
  pg.stateBtn:SetLabel(QS.FILTER_NAME[v.state] or "상태: 전체")
  pg.sideBtn:SetLabel(v.anySide and "진영: 전체" or "진영: 내 진영")
  local names = { guide = "안내 순서", log = "진행 중", zone = "이 지역", find = "찾은 퀘스트" }
  local n = #(v.list or {})
  pg.P.listCard:SetTitle((names[v.tab] or "퀘스트") .. " " .. n .. (v.cut and ("(앞의 " .. QS.MAX .. "개만)") or ""))
  local empty = { guide = "지금 안내 중인 퀘스트가 없습니다.", log = "퀘스트 목록이 비어 있습니다.",
    zone = "이 지역에서 받을 수 있거나 진행 중인 퀘스트가 없습니다." }
  pg.P.list:SetEmpty(find and ((v.q or "") == "" and v.state == "all" and "위 검색칸에 이름 · NPC · 지역 · 레벨(20-30) · 번호를 넣으면 찾습니다."
    or "찾은 퀘스트가 없습니다.") or empty[v.tab] or "")
  local items = {}
  for _, it in ipairs(v.list or {}) do
    local txt, col = QsLook(it.state)
    local where = (it.zone ~= "" and it.zone) or it.npc or ""
    items[#items + 1] = { key = it.id, title = it.name, sub = where ~= "" and where or nil,
      right = (it.lvl or 0) > 0 and ("Lv " .. it.lvl) or nil, pill = { txt, col }, dim = it.state == "done" }
  end
  if not v.sel and #items > 0 and (v.tab ~= "find" or #items == 1) then v.sel = items[1].key end
  pg.P.list.sel = v.sel
  pg.P.list:SetItems(items, keepOff)
  pg.count = #items
  local info = v.sel and QS.DetailInfo(v.sel)
  if not info then
    pg.P.detail:ShowItem({ empty = "왼쪽 목록에서 퀘스트를 고르면 상태와 못 받는 이유, 선행 사슬을 보여 줍니다." })
    return
  end
  local txt, col = QsLook(info.state)
  local kv = { { "상태", (QS.STATE[info.state] and QS.STATE[info.state][1]) or txt, col } }
  for _, x in ipairs(info.kv) do kv[#kv + 1] = x end
  local lines = {}
  for _, r in ipairs(info.reasons) do lines[#lines + 1] = "· " .. r end
  if info.chain then lines[#lines + 1] = "선행 사슬: " .. info.chain end
  local sel = v.sel
  local buttons = { { "길 안내", "primary", function() QS.Guide(sel) end, 110 } }
  if info.skipped then
    buttons[2] = { "건너뛰기 해제", "secondary", function()
      if QS.Unskip(sel) then Print("「" .. (K.QName and K.QName(sel) or sel) .. "」 건너뛰기를 풀었습니다.") end
      KP.QsDraw(pg, true)
    end, 120 }
  end
  pg.P.detail:ShowItem({ title = K.QName and K.QName(sel) or tostring(sel), sub = "퀘스트 #" .. tostring(sel),
    kv = kv, text = #lines > 0 and table.concat(lines, "\n") or nil, buttons = buttons })
end

-- 여는 함수: QS.Open(q, tab)·QS.Toggle(q). 메인 창을 쓰는 동안은 상태(view)만 맞추고 메인 창 페이지를 엶
local function QsRoute()
  local QS = K.QuestSearch
  if type(QS) ~= "table" or rawget(QS, "__kitRoute") then return end
  QS.__kitRoute = true
  local open, toggle = QS.Open, QS.Toggle
  local function apply(q, tab)
    local v = QS.View()
    if q and q ~= "" then v.q = q v.tab = "find" v.sel = nil
    elseif tab then v.tab = tab v.sel = nil end
  end
  QS.Open = function(q, tab)
    local a = Core()
    if not (E.Embedded() and a) then return open(q, tab) end
    apply(q, tab)
    local shown, c, i = a.MainState()
    if shown and c == "adventure" and i == "quests" and KP.pg.quests then KP.QsRun(KP.pg.quests)
    else Dirty("adventure", "quests") a.OpenMain("adventure", "quests") end
  end
  QS.Toggle = function(q)
    local a = Core()
    if not (E.Embedded() and a) then return toggle(q) end
    local shown, c, i = a.MainState()
    if shown and c == "adventure" and i == "quests" and (not q or q == "") then a.CloseMain() return end
    QS.Open(q)
  end
end

KP.PAGES.quests = {
  cat = "adventure", id = "quests", title = "퀘스트", order = 10,
  build = QsBuild, refresh = function(pg) KP.QsRun(pg, true) end,
  route = QsRoute,
  events = { "QUEST_LOG_UPDATE", "QUEST_TURNED_IN", "QUEST_ACCEPTED", "QUEST_REMOVED", "ZONE_CHANGED_NEW_AREA" },
}

---------------------------------------------------------------------------
-- 아이템 › 정리·보호 (목록+상세형, 숫자 칸 4개) — 퀘스트 아이템 정리(ItemClean.lua)
--   도구줄: [지울 수 있음 n][보호·필요 n][전체 n] 알약 + 오른쪽 위험 단추 [고른 것 지우기 (n칸)] (한 번 더 눌러야 지움, 누를 때마다 한 칸)
--   숫자 칸: 가방 빈 칸 · 지울 수 있음 · 고른 것 · 은행 / 목록: 체크(지울 수 있는 분류만) + 이름 + 관련 퀘스트 + 분류 알약
--   상세: 분류·수량·관련 퀘스트·은행 + 이유 글 + [고르기/빼기]. 판정·지우기 안전장치는 예전 창과 같음(IC.DeleteNext)
---------------------------------------------------------------------------
local function ICCol(cat)
  local T = Skin().T
  if cat == "done" or cat == "never" then return T.danger end
  if cat == "abandon" then return T.warning end
  if cat == "review" then return T.info end
  if cat == "need" then return T.success end
  if cat == "later" or cat == "gray" then return T.gold end
  return T.muted
end

local function ICBuild(parent, pg)
  local Kt = Kit()
  local IC = K.ItemClean
  pg.selected, pg.view, pg.armed = {}, "del", false
  local P = Kt.ListDetail(parent, {
    toolbar = true, stats = 4, listTitle = "퀘스트 아이템", detailTitle = "판정", ratio = 0.56,
    list = { twoLine = true, rightW = 56, empty = "",
      onSelect = function(it) pg.sel = it.key KP.ICDraw(pg, true) end,
      onCheck = function(it, on)
        if not IC.DELETABLE[it.raw.cat] then return end
        pg.selected[it.key] = on or nil
        pg.armed = false
        KP.ICDraw(pg, true)
      end },
  })
  pg.P = P
  pg.allBtn = P.listCard:AddHeadButton("모두 선택/해제", "secondary", 104, function()
    local any = false
    for _, it in ipairs(pg.cur and pg.cur.list or {}) do if IC.DEFAULT_ON[it.cat] and not pg.selected[it.id] then any = true end end
    for _, it in ipairs(pg.cur and pg.cur.list or {}) do if IC.DEFAULT_ON[it.cat] then pg.selected[it.id] = any or nil end end
    pg.armed = false
    KP.ICDraw(pg, true)
  end)
  pg.logBtn = P.listCard:AddHeadButton("지운 기록", "secondary", 76, function() IC.PrintLog(10) end)
  pg.go = P.toolbar:SetPrimary("고른 것 지우기 (0칸)", function()
    if not pg.armed then pg.armed = true KP.ICDraw(pg, true) return end
    IC.DeleteNext(pg.selected, pg.cur)
    KP.ICDraw(pg, true)
  end, 200)
  pg.go:SetKind("danger")
  parent:HookScript("OnHide", function() pg.armed = false end)
  IC.onChange = function() Dirty("item", "clean") end
end

function KP.ICRefresh(pg, keepOff)
  local IC = K.ItemClean
  local first = pg.cur == nil
  pg.cur = IC.Scan()
  if first then
    pg.selected = {}
    for _, it in ipairs(pg.cur.list) do if IC.DEFAULT_ON[it.cat] then pg.selected[it.id] = true end end
  else
    local keep = {}
    for _, it in ipairs(pg.cur.list) do if pg.selected[it.id] and IC.DELETABLE[it.cat] then keep[it.id] = true end end
    pg.selected = keep
  end
  KP.ICDraw(pg, keepOff)
end

function KP.ICDraw(pg, keepOff)
  local IC = K.ItemClean
  local T = Skin().T
  local cur = pg.cur or { list = {}, bags = { used = 0, total = 0, free = 0 } }
  local n = IC.Summary(cur)
  -- 고른 칸 수 (가방 칸만)
  local sn = 0
  for _, it in ipairs(cur.list) do
    if pg.selected[it.id] and IC.DELETABLE[it.cat] then
      for _, sl in ipairs(it.slots) do if sl.where == "bag" and not sl.gone then sn = sn + 1 end end
    end
  end
  local b = cur.bags
  local st = pg.P.stats
  st:Set(1, "가방 빈 칸", string.format("%d / %d", b.free, b.total), string.format("사용 %d칸", b.used),
    b.free <= (IC.LOW_FREE or 2) and T.warning or T.text)
  st:Set(2, "지울 수 있음", tostring(n.deletable), string.format("완료 잔여·받을 수 없음 · %d칸", n.freeable), n.deletable > 0 and T.danger or T.muted)
  st:Set(3, "고른 것", sn .. "칸", "지우면 가방 빈 칸이 늘어남", sn > 0 and T.text or T.muted)
  st:Set(4, "은행", cur.bank and string.format("%d / %d", cur.bank.used, cur.bank.total) or "-",
    cur.bank and "은행 칸은 지우지 않음" or "은행을 열면 함께 셈", T.text)
  -- 알약
  local nDel, nKeep = 0, 0
  for _, it in ipairs(cur.list) do if IC.DELETABLE[it.cat] then nDel = nDel + 1 else nKeep = nKeep + 1 end end
  pg.P.toolbar:SetPills({ { "del", "지울 수 있음 " .. nDel }, { "keep", "보호·필요 " .. nKeep }, { "all", "전체 " .. #cur.list } },
    pg.view, function(key) pg.view = key pg.sel = nil KP.ICDraw(pg) end)
  pg.go:SetLabel(pg.armed and string.format("한 번 더 누르면 지움 (남은 %d)", sn) or string.format("고른 것 지우기 (%d칸)", sn))
  if sn > 0 then pg.go:Enable() pg.go:SetAlpha(1) else pg.go:Disable() pg.go:SetAlpha(0.45) pg.armed = false end
  pg.nSel = sn
  -- 목록
  local items, selIt = {}, nil
  for _, it in ipairs(cur.list) do
    local del = IC.DELETABLE[it.cat]
    if pg.view == "all" or (pg.view == "del") == (del and true or false) then
      local c = IC.CAT[it.cat]
      local row = { key = it.id, raw = it, title = it.name .. (it.count > 1 and (" x" .. it.count) or ""),
        sub = #(it.names or {}) > 0 and table.concat(it.names, ", ") or nil,
        right = it.bank > 0 and ("은행 " .. it.bank) or nil, pill = { c and c[1] or "?", ICCol(it.cat) } }
      if del then row.check = pg.selected[it.id] and true or false end
      items[#items + 1] = row
      if it.id == pg.sel then selIt = it end
    end
  end
  pg.allBtn:SetShown(pg.view ~= "keep")
  pg.P.list:SetEmpty(#cur.list == 0 and "가방에 퀘스트 아이템이 없습니다."
    or pg.view == "del" and "지울 수 있는 퀘스트 아이템이 없습니다." or "보호하거나 아직 필요한 아이템이 없습니다.")
  if not selIt and items[1] then selIt = items[1].raw end
  pg.P.list.sel = selIt and selIt.id
  pg.P.list:SetItems(items, keepOff)
  pg.count = #items
  if not selIt then
    pg.P.detail:ShowItem({ empty = "완료 잔여·받을 수 없음은 미리 골라 둡니다. 포기 잔여·검증 필요는 직접 고르세요. 지운 것은 되돌릴 수 없습니다." })
    return
  end
  local it = selIt
  local c = IC.CAT[it.cat]
  local kv = { { "분류", c and c[1] or "?", ICCol(it.cat) }, { "수량", tostring(it.count) .. (it.bank > 0 and (" (은행 " .. it.bank .. ")") or "") } }
  if #(it.names or {}) > 0 then kv[#kv + 1] = { "관련 퀘스트", table.concat(it.names, ", ") } end
  local lines = IC.WhyText(it)
  table.remove(lines, 1) -- "분류: …"는 값 줄에
  if IC.DELETABLE[it.cat] then lines[#lines + 1] = "지우기 직전에 다시 확인하고, 한 번 누를 때마다 한 칸씩 지웁니다. 지운 것은 되돌릴 수 없습니다." end
  local on = pg.selected[it.id]
  pg.P.detail:ShowItem({ title = it.name, sub = "아이템 #" .. tostring(it.id), kv = kv,
    text = #lines > 0 and table.concat(lines, "\n") or nil,
    buttons = IC.DELETABLE[it.cat] and { { on and "고른 것에서 빼기" or "지울 것으로 고르기", on and "secondary" or "primary", function()
      pg.selected[it.id] = (not pg.selected[it.id]) or nil
      pg.armed = false
      KP.ICDraw(pg, true)
    end, 140 } } or nil })
end

KP.PAGES.itemclean = {
  cat = "item", id = "clean", title = "정리·보호", order = 30, secure = true,
  build = ICBuild, refresh = function(pg) KP.ICRefresh(pg, true) end,
  route = function() Route(K, "ItemCleanOpen", "item", "clean") end,
  events = { "QUEST_TURNED_IN", "QUEST_REMOVED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED" },
}

---------------------------------------------------------------------------
-- (0.82.0) 아이템 › 업그레이드 작은 탭 [퀘스트 보상] (목록+상세형, 예전 추천 장비 창 KQGGearFrame 대신)
--   도구줄: [추천 N] [교체 기록 N] 알약 · [기준 바꾸기](전리품 도우미 → 부 특성 → 자동 → 자체 역할 차례로)
--   숫자 칸: 추천 · 기준 · 지금 안내 · 관심 없음 / 목록 = 보상 아이템(부위·퀘스트 / 등급·거리, 안내 중 알약)
--   상세: 부위·지금 장비·등급·능력치 변화·퀘스트·위치 + [길 안내/안내 취소] [관심 없음]. 오른쪽 클릭 = 관심 없음
--   계산·판정은 Gear.lua(K.GearAPI)가 예전 창과 똑같이 합니다.
---------------------------------------------------------------------------
local function GearBuild(parent, pg)
  local Kt = Kit()
  local A = K.GearAPI
  pg.view = "rec"
  local P = Kt.ListDetail(parent, {
    toolbar = true, stats = 4, listTitle = "추천 보상", detailTitle = "자세히", ratio = 0.5,
    list = { twoLine = true, rightW = 130, empty = "",
      onSelect = function(it)
        if it.e and A.ModifiedClick(it.e.id) then return end -- Shift 링크·Ctrl 미리보기
        if it.e then A.Select(it.e) end
        pg.sel = it.key
        KP.GearDraw(pg, true)
      end,
      onRight = function(it)
        if pg.view ~= "rec" or not it.e then return end
        A.Ignore(it.e)
        A.Ensure(true)
        KP.GearDraw(pg, true)
      end,
      onEnter = function(row, it) if it.e then A.ItemTip(row, it.e.id, it.e.loc) end end,
      onLeave = function() A.HideTip() end },
  })
  pg.P = P
  pg.roleBtn = P.toolbar:SetPrimary("기준 바꾸기", function()
    local opts, cur = A.RoleOptions(), A.RoleKey()
    local idx = 0
    for i, o in ipairs(opts) do if o[1] == cur then idx = i end end
    local nx = opts[idx % #opts + 1]
    A.SetRole(nx[1])
    A.Ensure(true)
    KP.GearDraw(pg, true)
  end, 110)
  pg.unBtn = P.listCard:AddHeadButton("관심 없음 되돌리기", "secondary", 120, function()
    A.Unignore()
    A.Ensure(true)
    KP.GearDraw(pg, true)
  end)
  parent:HookScript("OnHide", function() A.HideTip() end)
end

-- (0.94.1) 숫자 칸 "기준": 값은 특성·역할 이름만(칸이 좁아 잘리지 않게), 어디 기준인지는 아래 설명 글에
local function GearBasis(t)
  local s = (Strip(t):gsub("^기준: ", ""):gsub("^역할: ", ""))
  local name, why = s:match("^(.-)%s*%((.*)%)$")
  name = name or s
  local la = name:match("^전리품 도우미 부 특성%s*(.*)$")
  if la then return la ~= "" and la or "부 특성", "전리품 도우미 부 특성" end
  la = name:match("^전리품 도우미%s*(.*)$")
  if la then return la ~= "" and la or "전리품 도우미", "전리품 도우미" .. (why and (" · " .. why) or "") end
  return name, why or "자체 역할 점수"
end
KP.GearBasis = GearBasis

function KP.GearRefresh(pg, keepOff)
  K.GearAPI.Ensure()
  KP.GearDraw(pg, keepOff)
end

function KP.GearDraw(pg, keepOff)
  local A = K.GearAPI
  local T = Skin().T
  local results, pending = A.Results()
  local log = A.Log()
  local ni = A.IgnoreCount()
  local st = pg.P.stats
  st:Set(1, "추천", tostring(#results), pending > 0 and ("읽는 중 " .. pending) or "지금 장비보다 좋은 보상", #results > 0 and T.success or T.muted)
  local bv, bn = GearBasis(A.RoleLine())
  st:Set(2, "기준", bv, bn, T.info)
  local active
  for _, e in ipairs(results) do if A.IsActive(e) then active = e end end
  st:Set(3, "지금 안내", active and A.Info(active).quest or "없음", active and "퀘스트 보상 길 안내 중" or "줄을 고르고 [길 안내]",
    active and T.accent or T.muted)
  st:Set(4, "관심 없음", tostring(ni), ni > 0 and "목록 머리에서 되돌리기" or "오른쪽 클릭으로 숨김", ni > 0 and T.warning or T.muted)
  pg.P.toolbar:SetPills({ { "rec", "추천 " .. #results }, { "log", "교체 기록 " .. #log } }, pg.view,
    function(key) pg.view = key pg.sel = nil KP.GearDraw(pg) end)
  pg.unBtn:SetShown(pg.view == "rec" and ni > 0)
  if pg.view == "log" then return KP.GearLog(pg, log, keepOff) end
  pg.P.listCard:SetTitle("추천 보상")
  local sel = A.Selected()
  local items, selIt = {}, nil
  for _, e in ipairs(results) do
    local inf = A.Info(e)
    local right = {}
    right[#right + 1] = inf.grade
    right[#right + 1] = inf.dist and (math.floor(inf.dist) .. "야드") or inf.map
    local it = { key = A.KeyOf(e), e = e, title = inf.name .. (inf.bis and "  |cffffd100[BiS]|r" or ""),
      sub = inf.slotShort .. " · " .. (inf.turnin and "[제출] " or "[수락] ") .. inf.quest,
      right = table.concat(right, " · "),
      pill = A.IsActive(e) and { "안내 중", T.accent } or (inf.soon and { inf.soon .. "레벨부터", T.warning }) or nil }
    items[#items + 1] = it
    if e == sel then selIt = it end
  end
  pg.P.list:SetEmpty(pending > 0 and "아이템 정보를 읽는 중입니다. 잠시 뒤 저절로 다시 계산합니다."
    or "지금 착용한 장비보다 확실히 좋은 퀘스트 보상이 없습니다. 레벨이 오르거나 퀘스트를 끝내면 다시 찾아봅니다.")
  selIt = selIt or items[1]
  pg.sel = selIt and selIt.key or nil
  pg.P.list.sel = pg.sel
  pg.P.list:SetItems(items, keepOff)
  pg.count = #items
  if not selIt then
    pg.P.detail:ShowItem({ empty = "줄을 누르면 여기에 보상·퀘스트·위치가 나옵니다. 오른쪽 클릭하면 관심 없음으로 숨깁니다." })
    return
  end
  local e = selIt.e
  local inf = A.Info(e)
  local gc = InkToT(inf.gradeInk)
  -- (0.94.1) 값 표를 줄여 아래 판정 이유 글이 [길 안내] 단추에 붙지 않게: 부위는 부제, 위치·좌표·거리는 한 줄, 선행·던전은 퀘스트 줄에
  local kv = { { "지금 장비", inf.now or "없음" }, { "등급", inf.grade, gc } }
  if inf.soon then kv[#kv + 1] = { "착용 레벨", inf.soon .. "레벨부터", T.warning } end
  local ups, downs = {}, {}
  for _, d in ipairs(inf.diffs) do if d[2] then ups[#ups + 1] = d[1] else downs[#downs + 1] = d[1] end end
  if #ups > 0 then kv[#kv + 1] = { "오르는 능력치", table.concat(ups, ", "), T.success } end
  if #downs > 0 then kv[#kv + 1] = { "내리는 능력치", table.concat(downs, ", "), T.danger } end
  local qx = {}
  if inf.lvl then qx[#qx + 1] = "Lv" .. inf.lvl end
  if inf.pre > 0 then qx[#qx + 1] = "선행 " .. inf.pre .. "단계" end
  if inf.dungeon then qx[#qx + 1] = "던전 " .. inf.dungeon end
  kv[#kv + 1] = { inf.turnin and "제출할 퀘스트" or "받을 퀘스트", inf.quest .. (#qx > 0 and ("  (" .. table.concat(qx, " · ") .. ")") or ""),
    inf.turnin and T.success or T.warning }
  local loc = tostring(inf.place or "?") .. " · " .. tostring(inf.map)
  if inf.x and inf.y then loc = loc .. string.format("  (%.0f, %.0f)", inf.x, inf.y) end
  if inf.dist then loc = loc .. "  ·  " .. math.floor(inf.dist) .. "야드" end
  kv[#kv + 1] = { "위치", loc, inf.x and T.info or nil }
  local on = A.IsActive(e)
  pg.P.detail:ShowItem({ title = inf.name .. (inf.bis and "  |cffffd100[BiS]|r" or ""), sub = inf.slot, kv = kv,
    text = inf.why and #inf.why > 0 and table.concat(inf.why, "\n") or nil,
    buttons = {
      { on and "안내 취소" or "길 안내", on and "danger" or "primary", function() A.ToggleGuide(e) KP.GearDraw(pg, true) end, 120 },
      { "관심 없음", "secondary", function() A.Ignore(e) A.Ensure(true) KP.GearDraw(pg, true) end, 90 },
    } })
end

-- 교체 기록 (최근이 위, 최근 60개까지)
function KP.GearLog(pg, log, keepOff)
  local A = K.GearAPI
  pg.P.listCard:SetTitle("교체 기록 (최근 60개까지)")
  local items, selIt = {}, nil
  for i = #log, 1, -1 do
    local r = log[i]
    local it = { key = "log" .. i, r = r, title = A.SlotName(r.slot) .. "  " .. A.Plain(r.new or "(비움)"),
      sub = "이전: " .. A.Plain(r.old or "(없음)"),
      right = (r.t and r.t > 0 and date) and date("%m/%d %H:%M", r.t) or nil }
    items[#items + 1] = it
    if it.key == pg.sel then selIt = it end
  end
  pg.P.list:SetEmpty("아직 장비를 바꾼 기록이 없습니다. 장비를 바꾸면 무엇이 얼마나 달라졌는지 여기에 남습니다.")
  selIt = selIt or items[1]
  pg.sel = selIt and selIt.key or nil
  pg.P.list.sel = pg.sel
  pg.P.list:SetItems(items, keepOff)
  pg.count = #items
  if not selIt then
    pg.P.detail:ShowItem({ empty = "장비를 바꾸면 여기에 남습니다." })
    return
  end
  local r = selIt.r
  pg.P.detail:ShowItem({ title = A.Plain(r.new or "(비움)"), sub = A.SlotName(r.slot),
    kv = { { "이전", A.Plain(r.old or "(없음)") }, { "때", selIt.right or "-" } },
    text = (r.text and r.text ~= "") and r.text or "능력치 변화 기록이 없습니다." })
end

KP.PAGES.gear = {
  cat = "item", id = "upgrade", part = "quest", title = "퀘스트 보상", order = 30, pageTitle = "업그레이드", pageOrder = 20,
  build = GearBuild, refresh = function(pg) KP.GearRefresh(pg, true) end,
  route = function()
    if rawget(K, "__kitRoute_ToggleGear") or type(K.ToggleGear) ~= "function" then return end
    local orig = K.ToggleGear
    K.__kitRoute_ToggleGear = orig
    K.ToggleGear = function(...)
      local a = Core()
      if E.Embedded() and a then
        local shown, c, i, part = a.MainState()
        if shown and c == "item" and i == "upgrade" and part == "quest" then a.CloseMain() else Dirty("item", "upgrade") a.OpenMain("item", "upgrade", "quest") end
        return
      end
      return orig(...)
    end
  end,
}

---------------------------------------------------------------------------
-- (0.91.0) 모험 › 파티 (카드 배치, 시안 승인 2026-12-13) — 자료는 PartyView.lua PV.Model(), 동작은 PV.Act
--   위: 참여 확인 띠([참여][이번엔 안 함])·복구 띠([새로 시작]/[지금 버리기]) = 머리만 있는 Section 카드
--   왼쪽: "파티원" = StatRow(칸이 좁아지면 한 줄 List) / "함께하는 퀘스트" = List(두 줄, 오른쪽에 파티원별 진행, 줄을 누르면 길 안내)
--   오른쪽: "지금 함께"·"세션"·"공유 기록" = Section + Detail(창이 낮으면 세션과 공유 기록을 한 카드로), 맨 아래 단추 하나 = Toolbar 주 단추
--   파티원 칸·줄에 마우스를 올리면 자세히(레벨·동기화·응답 없음·예전 버전·지금 단계)
--   (0.92.0) 예전 파티 창은 없앴습니다. 길잡이 [파티] 단추·≡ 메뉴(KQG.ToggleParty)가 KP.OpenParty로 이 페이지를 엽니다.
---------------------------------------------------------------------------
local PT_CELL = 76   -- 목록 오른쪽 글에서 한 사람이 쓰는 폭
local PT_CARD = 120  -- 파티원 칸의 가장 작은 폭. 이보다 좁으면 한 줄 목록으로

local function Tone(t)
  local T = Skin().T
  if t == "accent" then return T.accent end
  if t == "warn" then return T.warning end
  if t == "muted" then return T.muted end
  return T.text
end
local function Tint(c, text)
  return string.format("|cff%02x%02x%02x%s|r", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5), tostring(text or ""))
end

local function PtAct(pg, act, val)
  K.PartyView.Act(act, val)
  KP.PartyRefresh(pg)
end

local function PtQuestTip(pg, row, it)
  local q = it.raw
  local T = Skin().T
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  GameTooltip:AddLine(tostring(q.title), T.text[1], T.text[2], T.text[3], true)
  local nc = Tone(q.tone)
  if q.note then GameTooltip:AddLine(q.note, nc[1], nc[2], nc[3], true) end
  for i, name in ipairs(pg.m and pg.m.cols or {}) do
    local c = q.cells[i]
    local cc = Tone(c and c[2])
    GameTooltip:AddDoubleLine(name, c and c[1] or "—", T.text2[1], T.text2[2], T.text2[3], cc[1], cc[2], cc[3])
  end
  GameTooltip:AddLine("줄을 누르면 길 안내", T.muted[1], T.muted[2], T.muted[3])
  GameTooltip:Show()
end

local function PtMemTip(owner, e)
  if not e then return end
  local T = Skin().T
  local c = Tone(e.tone)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:AddDoubleLine(e.name .. (e.level and ("  Lv " .. e.level) or ""), e.status, T.text[1], T.text[2], T.text[3], c[1], c[2], c[3])
  GameTooltip:AddLine(e.sub, T.text2[1], T.text2[2], T.text2[3], true)
  if e.detail then GameTooltip:AddLine(e.detail, T.text2[1], T.text2[2], T.text2[3], true) end
  GameTooltip:Show()
end

local function PartyBuild(parent, pg)
  local Kt = Kit()
  pg.parent = parent
  -- 띠
  pg.join = Kt.Section(parent, "")
  pg.join.yes = pg.join:AddHeadButton("참여", "selected", 64, function() PtAct(pg, "join") end)
  pg.join.no = pg.join:AddHeadButton("이번엔 안 함", "secondary", 92, function() PtAct(pg, "skip") end)
  pg.strip = Kt.Section(parent, "")
  pg.strip.btn = pg.strip:AddHeadButton("", "secondary", 92, function()
    local s = pg.m and pg.m.strip
    if s and s.btn then PtAct(pg, s.btn[2]) end
  end)
  -- 왼쪽
  pg.memCard = Kt.Section(parent, "파티원")
  pg.memRows = {}   -- [사람 수] = StatRow
  pg.memList = Kt.List(pg.memCard.body, { rowH = 30, titleW = 96, empty = "",
    onSelect = function() pg.memList:Select(nil) end,
    onEnter = function(row, it) PtMemTip(row, it.raw) end,
    onLeave = function() GameTooltip:Hide() end })
  pg.qCard = Kt.Section(parent, "함께하는 퀘스트")
  pg.qList = Kt.List(pg.qCard.body, { twoLine = true, empty = "",
    onSelect = function(it) PtAct(pg, "guide", it.key) end,
    onEnter = function(row, it) PtQuestTip(pg, row, it) end,
    onLeave = function() GameTooltip:Hide() end })
  -- 오른쪽
  pg.coopCard = Kt.Section(parent, "지금 함께")
  pg.coop = Kt.Detail(pg.coopCard.body)
  pg.sesCard = Kt.Section(parent, "세션")
  pg.ses = Kt.Detail(pg.sesCard.body)
  pg.ledCard = Kt.Section(parent, "공유 기록")
  pg.led = Kt.Detail(pg.ledCard.body)
  pg.foot = Kt.Toolbar(parent)
  pg.go = pg.foot:SetPrimary("", function()
    local p = pg.m and pg.m.primary
    if p and p.enabled then PtAct(pg, p.act) end
  end)
  -- 창 크기를 바꾸면 받아 둔 자료로 다시 배치
  Kt.OnSize(parent, function() if pg.m then KP.PartyDraw(pg) end end)
  -- 화면을 열면 내 상태를 보내고 파티원 소식을 요청(묶음 처리 PM.Dirty가 함)
  parent:HookScript("OnShow", function()
    local PM = K.PartyPM
    if PM then PM.needReq, PM.dirtyAt = true, GetTime() + 0.2 end
  end)
  parent:HookScript("OnHide", function() GameTooltip:Hide() end)
end

function KP.PartyRefresh(pg)
  pg.m = K.PartyView.Model()
  KP.PartyDraw(pg)
end

-- 카드 자리. 돌려주는 값: 왼쪽 카드 안쪽 폭, 파티원을 칸으로 그릴지, 세션·공유 기록을 나눠 그릴지
local function PartyLayout(pg)
  local Kt, m, parent = Kit(), pg.m, pg.parent
  local G = Kt.GAP
  local w, h = Kt.W(parent), Kt.H(parent)
  local rw = math.max(206, math.min(270, math.floor(w * 0.32)))
  local lw = w - rw - G
  local inner = lw - Kt.PAD * 2
  local top = 0
  for _, s in ipairs({ { pg.join, m.join }, { pg.strip, m.strip } }) do
    s[1]:SetShown(s[2] ~= nil)
    if s[2] then
      s[1]:ClearAllPoints()
      s[1]:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -top)
      s[1]:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -top)
      s[1]:SetHeight(Kt.HEAD + 1)
      top = top + Kt.HEAD + 1 + G
    end
  end
  -- 왼쪽
  local frameH = Kt.HEAD + 8 + Kt.PAD -- 카드 머리 + 안 여백
  local n = #m.members
  local asCards = n > 0 and (inner - G * (n - 1)) / n >= PT_CARD
  local memH = frameH + (asCards and Kt.STAT_H or (math.min(n, h >= 560 and 5 or 3) * 30 + 16))
  pg.memCard:ClearAllPoints()
  pg.memCard:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -top)
  pg.memCard:SetSize(lw, memH)
  pg.qCard:ClearAllPoints()
  pg.qCard:SetPoint("TOPLEFT", pg.memCard, "BOTTOMLEFT", 0, -G)
  pg.qCard:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 0, 0)
  pg.qCard:SetWidth(lw)
  -- 오른쪽
  pg.foot:ClearAllPoints()
  pg.foot:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
  pg.foot:SetWidth(rw)
  local coopH = frameH + (m.coop and 112 or 56)
  local sesH = frameH + 28 + 22 * math.max(0, #m.session - 1)
  local ledH = frameH + 60 + 30 * math.max(2, #m.ledger.lines) -- 줄이 생겼다 없어져도 배치가 바뀌지 않게 두 줄 자리는 늘
  local split = coopH + sesH + ledH + G * 2 <= h - top - Kt.TOOL_H - G
  pg.coopCard:ClearAllPoints()
  pg.coopCard:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -top)
  pg.coopCard:SetSize(rw, coopH)
  pg.sesCard:ClearAllPoints()
  pg.sesCard:SetPoint("TOPRIGHT", pg.coopCard, "BOTTOMRIGHT", 0, -G)
  pg.sesCard:SetWidth(rw)
  if split then pg.sesCard:SetHeight(sesH) else pg.sesCard:SetPoint("BOTTOM", pg.foot, "TOP", 0, G) end
  pg.ledCard:SetShown(split)
  pg.ledCard:ClearAllPoints()
  pg.ledCard:SetPoint("TOPRIGHT", pg.sesCard, "BOTTOMRIGHT", 0, -G)
  pg.ledCard:SetSize(rw, ledH)
  return inner, asCards, split, rw
end

function KP.PartyDraw(pg)
  local Kt, T, m = Kit(), Skin().T, pg.m
  local PV = K.PartyView
  local inner, asCards, split, rw = PartyLayout(pg)
  pg.asCards, pg.split = asCards, split
  -- 띠
  if m.join then pg.join:SetTitle(m.join.name .. " 님이 파티 세션을 시작했어요") end
  if m.strip then
    local b = m.strip.btn
    pg.strip.btn:SetShown(b ~= nil)
    if b then pg.strip.btn:SetLabel(b[1]) end
    pg.strip:SetTitle(m.strip.title .. (m.strip.detail and Tint(T.text2, "  ·  " .. m.strip.detail) or ""))
  end
  -- 파티원
  pg.memCard:SetTitle("파티원  " .. Tint(T.muted, m.head.sub))
  pg.memCard:SetHeadPill(m.phase ~= "idle" and m.phase ~= "solo" and "세션 진행 중" or nil, T.accent)
  local n = #m.members
  for k, r in pairs(pg.memRows) do r:SetShown(asCards and k == n) end
  pg.memList:SetShown(not asCards)
  if asCards then
    local row = pg.memRows[n]
    if not row then
      row = Kt.StatRow(pg.memCard.body, n)
      row:SetPoint("TOPLEFT", pg.memCard.body, "TOPLEFT", 0, 0)
      pg.memRows[n] = row
      for i, c in ipairs(row.cards) do
        c:EnableMouse(true)
        c:SetScript("OnEnter", function(self) PtMemTip(self, pg.m and pg.m.members[i]) end)
        c:SetScript("OnLeave", function() GameTooltip:Hide() end)
      end
    end
    row:SetWidth(inner)
    row:Layout()
    for i, e in ipairs(m.members) do row:Set(i, e.name .. (e.me and " (나)" or ""), e.status, e.sub, Tone(e.tone)) end
  else
    local items = {}
    for i, e in ipairs(m.members) do
      local c = Tone(e.tone)
      items[i] = { key = e.name, raw = e, title = e.name .. (e.me and " (나)" or ""), sub = e.sub, dot = c, pill = { e.status, c } }
    end
    pg.memList:SetItems(items, true)
  end
  -- 함께하는 퀘스트: 사람마다 "이름 진행"을 오른쪽에. 사람이 많아 폭이 모자라면 둘째 줄로
  pg.qCard:SetTitle("함께하는 퀘스트  " .. Tint(T.muted, "기다리는 사람이 많은 순"))
  local need = #m.cols * PT_CELL
  local atRight = need <= inner * 0.53
  pg.qList.rightW = atRight and math.max(1, need) or 1
  local items, sel = {}, nil
  for i, q in ipairs(m.quests) do
    local cells = {}
    for c, name in ipairs(m.cols) do
      local v = q.cells[c] or { "—", "muted" }
      cells[c] = Tint(T.muted, PV.Cut(name, 12)) .. " " .. Tint(Tone(v[2]), v[1])
    end
    local line = table.concat(cells, "  ")
    items[i] = { key = q.qid, raw = q, title = q.rank .. "  " .. tostring(q.title),
      sub = atRight and Tint(Tone(q.tone), q.note) or line, right = atRight and line or nil }
    if q.target then sel = q.qid end
  end
  pg.qList:SetEmpty(m.hint)
  pg.qList.sel = sel
  pg.qList:SetItems(items, true)
  pg.count = #items
  -- 지금 함께
  local co = m.coop
  if co then
    local lines = {}
    if co.lagText then lines[#lines + 1] = "늦은 사람 " .. Tint(T.warning, co.lagText) end
    lines[#lines + 1] = co.waitN > 0 and (co.waitN .. "명이 끝내고 기다리는 중") or (co.needN .. "명이 진행 중")
    pg.coop:ShowItem({ title = co.title, text = table.concat(lines, "\n"),
      buttons = { { "길잡이로 안내", "primary", function() PtAct(pg, "guide", co.qid) end, rw - Kt.PAD * 2 } } })
  else
    pg.coop:ShowItem({ empty = m.hint })
  end
  -- 세션: 첫 값(상태)은 길어서 제목으로, 나머지는 값 줄
  local kv = {}
  for i = 2, #m.session do kv[#kv + 1] = m.session[i] end
  pg.sesCard:SetTitle(split and "세션" or "세션 · 공유 기록")
  local led = { m.ledger.text }
  for _, l in ipairs(m.ledger.lines) do led[#led + 1] = Tint(Tone(l[2]), l[1]) end
  pg.ses:ShowItem({ title = m.session[1] and m.session[1][2] or "-", kv = kv, text = not split and table.concat(led, "\n") or nil })
  led[1] = Tint(T.text2, led[1])
  led[#led + 1] = m.ledger.sub
  pg.led:ShowItem({ empty = table.concat(led, "\n") })
  -- 맨 아래 단추 하나
  local p = m.primary
  pg.foot:SetPrimary(p.text, pg.go.fn, rw)
  pg.go:SetKind(p.act == "start" and "primary" or "secondary")
  if p.enabled then pg.go:Enable() else pg.go:Disable() end
  pg.go:SetAlpha(p.enabled and 1 or 0.45)
end

-- 메인 창 모험 › 파티를 열고, 이미 그 화면이면 닫음. 페이지를 등록하지 못했으면(코어 없음·공통 틀 없음) false
--   예전 창이 없으므로 코어의 예전 창 스위치와 상관없이 메인 창을 엽니다.
function KP.OpenParty()
  local a = Core()
  if not (KP.registered and type(a) == "table" and type(a.OpenMain) == "function" and type(a.MainState) == "function") then return false end
  local shown, c, i = a.MainState()
  if shown and c == "adventure" and i == "party" then a.CloseMain() else Dirty("adventure", "party") a.OpenMain("adventure", "party") end
  return true
end

KP.PAGES.party = {
  cat = "adventure", id = "party", title = "파티", order = 25,
  build = PartyBuild, refresh = function(pg) KP.PartyRefresh(pg) end,
  -- 등록될 때만: Party.lua의 3초 틱·참여 확인이 부르는 "다시 그릴 것" 표시
  route = function() K.PartyPageDirty = function() Dirty("adventure", "party") end end,
  events = { "GROUP_ROSTER_UPDATE" },
}

---------------------------------------------------------------------------
-- (0.98.0) 모험 › 레벨링 — 레벨링 엔진(LevelEngine.lua LE.Page)이 만든 자료를 그림
--   시안: research/leveling_route (2026-12-22 사용자 승인). 위 숫자 칸 4개 + 지금 판단 카드,
--   왼쪽 아래 다음 지역 후보 / 가운데 보류 퀘스트·예상 경로(추정) / 오른쪽 내 속도·설정·아래 단추 하나
---------------------------------------------------------------------------
local LV_RISK = { { "safe", "안전" }, { "normal", "보통" }, { "bold", "공격" } }
local LV_MODE = { { "advise", "추천만" }, { "auto", "자동" } }   -- (0.99.0)
local LV_MODE_DESC = { advise = "안내 순서는 그대로, 추천만 보여 줌", auto = "[다음 지역]·이동 단계·보류가 판단을 따름", off = "꺼짐 · 아래 단추로 켭니다" }
local LV_RISK_DESC = { safe = "+5레벨 이상 보류 · 정예는 1레벨 늦게", normal = "+5레벨 이상 보류 · 정예는 직업 기준", bold = "+6레벨부터 보류 · 정예는 1레벨 일찍" }
local LV_STATE = {
  off = { "레벨링 추천이 꺼져 있습니다", "길잡이 안내는 예전과 같습니다. 아래 단추로 켤 수 있습니다." },
  wait = { "아직 판단이 없습니다", "길잡이가 기준 지역을 정하면 계산합니다." },
  city = { "도시에서는 지역을 판단하지 않습니다", "도시를 벗어나면 다시 계산합니다." },
  broken = { "레벨링 계산에 오류가 나서 멈췄습니다", "길잡이 안내는 그대로 됩니다. /kqg 레벨링 켬 으로 다시 켭니다." },
}

local function LvAct(pg, fn, ...)
  local LE = K.Level
  if LE and LE[fn] then LE[fn](...) end
  if K.Compute then pcall(K.Compute) end
  KP.LevelRefresh(pg)
end

local function LevelBuild(parent, pg)
  local Kt = Kit()
  pg.parent = parent
  pg.stats = Kt.StatRow(parent, 4)
  pg.nowCard = Kt.Section(parent, "지금 판단")
  pg.nowCard.diag = pg.nowCard:AddHeadButton("진단 보기", "secondary", 76, function()
    if K.LevelCommand then K.LevelCommand("진단") end
  end)
  pg.nowCard.stay = pg.nowCard:AddHeadButton("여기 머물기", "selected", 84, function() LvAct(pg, "Stay") end)
  pg.now = Kt.Detail(pg.nowCard.body)
  pg.zCard = Kt.Section(parent, "다음 지역 후보")
  pg.zList = Kt.List(pg.zCard.body, { twoLine = true, rightW = 168, empty = "",
    onSelect = function() pg.zList:Select(nil) end })
  pg.hCard = Kt.Section(parent, "보류 퀘스트")
  pg.hList = Kt.List(pg.hCard.body, { twoLine = true, rightW = 64, empty = "보류한 퀘스트가 없습니다.",
    onSelect = function() pg.hList:Select(nil) end })
  pg.pCard = Kt.Section(parent, "예상 경로")
  pg.pList = Kt.List(pg.pCard.body, { twoLine = true, rightW = 52, empty = "",
    onSelect = function() pg.pList:Select(nil) end })
  pg.paceCard = Kt.Section(parent, "내 속도")
  pg.pace = Kt.Detail(pg.paceCard.body)
  pg.modeCard = Kt.Section(parent, "모드")
  pg.mode = Kt.Detail(pg.modeCard.body)
  pg.setCard = Kt.Section(parent, "위험 성향")
  pg.set = Kt.Detail(pg.setCard.body)
  pg.foot = Kt.Toolbar(parent)
  pg.go = pg.foot:SetPrimary("", function() local f = pg.footFn if f then f() end end)
  Kt.OnSize(parent, function() if pg.m then KP.LevelDraw(pg) end end)
end

function KP.LevelRefresh(pg)
  local LE = K.Level
  pg.m = LE and LE.Page and LE.Page() or { state = "broken", pace = {} }
  KP.LevelDraw(pg)
end

local function LevelLayout(pg)
  local Kt, parent = Kit(), pg.parent
  local G = Kt.GAP
  local w = Kt.W(parent)
  local rw = math.max(200, math.min(250, math.floor(w * 0.25)))
  local lw = w - rw - G
  local mw = math.max(190, math.min(290, math.floor(lw * 0.4)))
  local frameH = Kt.HEAD + 8 + Kt.PAD
  pg.stats:ClearAllPoints()
  pg.stats:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
  pg.stats:SetWidth(lw)
  pg.stats:Layout()
  pg.nowCard:ClearAllPoints()
  pg.nowCard:SetPoint("TOPLEFT", pg.stats, "BOTTOMLEFT", 0, -G)
  pg.nowCard:SetSize(lw, frameH + 62)
  pg.zCard:ClearAllPoints()
  pg.zCard:SetPoint("TOPLEFT", pg.nowCard, "BOTTOMLEFT", 0, -G)
  pg.zCard:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 0, 0)
  pg.zCard:SetWidth(lw - mw - G)
  local nh = math.max(1, math.min(3, #(pg.m.holds or {})))
  pg.hCard:ClearAllPoints()
  pg.hCard:SetPoint("TOPRIGHT", pg.nowCard, "BOTTOMRIGHT", 0, -G)
  pg.hCard:SetSize(mw, frameH + nh * 44 + 16)
  pg.pCard:ClearAllPoints()
  pg.pCard:SetPoint("TOPRIGHT", pg.hCard, "BOTTOMRIGHT", 0, -G)
  pg.pCard:SetPoint("BOTTOMLEFT", pg.zCard, "BOTTOMRIGHT", G, 0)
  -- 오른쪽
  pg.foot:ClearAllPoints()
  pg.foot:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
  pg.foot:SetWidth(rw)
  pg.paceCard:ClearAllPoints()
  pg.paceCard:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, 0)
  pg.paceCard:SetSize(rw, frameH + 22 * 4 + 12)   -- (0.99.1) 4줄: 내 퀘스트 속도
  pg.modeCard:ClearAllPoints()
  pg.modeCard:SetPoint("TOPRIGHT", pg.paceCard, "BOTTOMRIGHT", 0, -G)
  pg.modeCard:SetSize(rw, frameH + 64)
  pg.setCard:ClearAllPoints()
  pg.setCard:SetPoint("TOPRIGHT", pg.modeCard, "BOTTOMRIGHT", 0, -G)
  pg.setCard:SetSize(rw, frameH + 64)
  return rw
end

function KP.LevelDraw(pg)
  local Kt, T, m = Kit(), Skin().T, pg.m
  local rw = LevelLayout(pg)
  local ok = m.state == "ok"
  -- 숫자 칸
  for i = 1, 4 do
    local st = ok and m.stats[i]
    if st then pg.stats:Set(i, st[1], st[2], st[3], Tone(st[4]))
    else pg.stats:Set(i, ({ "지금 지역 (분당)", "기준선 (분당)", "남은 퀘스트", "다음 레벨까지" })[i], i == 4 and m.etaText or "-", "", T.muted) end
  end
  -- 지금 판단
  pg.nowCard:SetTitle("지금 판단" .. (m.where and Tint(T.muted, "  ·  " .. m.where) or ""))
  local now = m.now
  pg.nowCard.stay:SetShown(ok and now and now.canStay or false)
  pg.nowCard.diag:SetShown(m.state ~= "off")
  if ok and now then
    local text = now.t2
    if now.note then text = (text ~= "" and (text .. "\n") or "") .. Tint(T.muted, now.note) end
    pg.now:ShowItem({ title = Tint(now.ink == "warn" and T.warning or T.accent, now.t1), text = text })
  else
    local s = LV_STATE[m.state] or LV_STATE.wait
    pg.now:ShowItem({ title = s[1], text = s[2] })
  end
  -- 다음 지역 후보
  pg.zCard:SetTitle("다음 지역 후보  " .. Tint(T.muted, "60분 동안 얻을 경험치 (이동 시간 뺌)"))
  local zi = {}
  for i, z in ipairs(ok and m.zones or {}) do
    local right = string.format("%.0f/분 · %d개", z.v, z.n) .. (z.here and "" or (" · 약 " .. z.travel .. "분"))
    zi[i] = { key = z.m, title = (z.here and "· " or (i .. "  ")) .. z.name .. (z.lv ~= "" and Tint(T.muted, "  " .. z.lv) or ""),
      sub = Tint(Tone(z.tone), z.note), right = z.top and Tint(T.accent, right) or right, dim = z.here }
  end
  pg.zList:SetEmpty(ok and "비교할 다른 지역이 없습니다." or "")
  pg.zList:SetItems(zi, true)
  -- 보류
  local holds = ok and m.holds or {}
  pg.hCard:SetTitle("보류 퀘스트" .. (#holds > 0 and Tint(T.muted, "  " .. #holds .. "개") or ""))
  local hi = {}
  for i, h in ipairs(holds) do
    hi[i] = { key = h.id, title = h.name, sub = (h.re and (h.re .. "레벨에 다시 추천") or "조건이 바뀌면 다시 봅니다"), pill = { h.why, T.warning } }
  end
  pg.hList:SetItems(hi, true)
  -- 예상 경로
  pg.pCard:SetTitle("예상 경로  " .. Tint(T.muted, "추정"))
  local pi = {}
  for i, p in ipairs(ok and m.path or {}) do
    pi[i] = { key = i, title = p.name, sub = p.sub, right = p.lv, dot = p.now and T.accent or T.muted, dim = p.last }
  end
  pg.pList:SetItems(pi, true)
  -- 내 속도
  local kv = {}
  for i, r in ipairs(m.pace or {}) do kv[i] = { r[1], r[2] } end
  pg.pace:ShowItem({ title = "", kv = kv })
  -- (0.99.0) 모드: 추천만 / 자동 (꺼짐은 아래 단추)
  local mw2 = math.floor((rw - Kt.PAD * 2 - 6) / 2)
  local mbtn = {}
  for i, r in ipairs(LV_MODE) do
    local key = r[1]
    mbtn[i] = { r[2], m.mode == key and "selected" or "secondary", function() LvAct(pg, "SetMode", key) end, mw2 }
  end
  pg.mode:ShowItem({ title = "", text = Tint(T.muted, LV_MODE_DESC[m.mode] or LV_MODE_DESC.off), buttons = mbtn })
  -- 위험 성향
  local btns, bw = {}, math.floor((rw - Kt.PAD * 2 - 12) / 3)
  for i, r in ipairs(LV_RISK) do
    local key = r[1]
    btns[i] = { r[2], m.risk == key and "selected" or "secondary", function() LvAct(pg, "SetRisk", key) end, bw }
  end
  pg.set:ShowItem({ title = "", text = Tint(T.muted, LV_RISK_DESC[m.risk] or ""), buttons = btns })
  -- 아래 단추 하나: 꺼짐 → 켜기, 머무는 중 → 머물기 해제, 그 밖 → 끄기
  local label, kind
  if m.mode == "off" or m.state == "broken" then
    label, kind, pg.footFn = "레벨링 추천 켜기", "primary", function() LvAct(pg, "SetMode", "advise") end
  elseif m.staying then
    label, kind, pg.footFn = "머물기 해제", "primary", function() LvAct(pg, "Unstay") end
  else
    label, kind, pg.footFn = "레벨링 추천 끄기", "secondary", function() LvAct(pg, "SetMode", "off") end
  end
  pg.foot:SetPrimary(label, pg.go.fn, rw)
  pg.go:SetKind(kind)
  pg.label = label
end

-- 메인 창 모험 › 레벨링을 열고, 이미 그 화면이면 닫음. 페이지를 등록하지 못했으면 false (그때는 /kqg 레벨링이 진단 글을 씀)
function KP.OpenLeveling()
  local a = Core()
  if not (KP.registered and E.NATIVE and E.NATIVE.leveling and type(a) == "table" and type(a.OpenMain) == "function"
    and type(a.MainState) == "function") then return false end
  local shown, c, i = a.MainState()
  if shown and c == "adventure" and i == "leveling" then a.CloseMain() else Dirty("adventure", "leveling") a.OpenMain("adventure", "leveling") end
  return true
end

KP.PAGES.leveling = {
  cat = "adventure", id = "leveling", title = "레벨링", order = 15,
  build = LevelBuild, refresh = function(pg) KP.LevelRefresh(pg) end,
  -- 엔진이 새로 판단하면(LevelEngine LE.Hook) 이 페이지를 "다시 그릴 것"으로 표시
  route = function() K.LevelPageDirty = function() Dirty("adventure", "leveling") end end,
  events = { "PLAYER_LEVEL_UP", "PLAYER_XP_UPDATE" },
}

---------------------------------------------------------------------------
-- 등록
---------------------------------------------------------------------------
local evFrame
local function Register()
  local a = Core()
  if type(a) ~= "table" or type(a.RegisterPage) ~= "function" or not Kit() then return false end
  if KP.registered then return true end
  KP.registered = true
  local watch = {}
  for key, def in pairs(KP.PAGES) do
    if E.NATIVE and E.NATIVE[key] then
      local reg = { title = def.title, order = def.order, module = "KQuestGuide", secure = def.secure,
        tick = false, -- 2초마다 다시 계산하지 않고 events로 MarkPageDirty
        build = function(parent, pg) KP.pg[key] = pg def.build(parent, pg) end,
        refresh = function(pg) local ok, err = pcall(def.refresh, pg) if not ok then Print("화면 오류(" .. def.title .. "): " .. tostring(err)) end end }
      if def.part then
        -- (0.82.0) 작은 탭: 페이지(업그레이드)의 2초 갱신으로 다시 그림(바뀐 것이 있을 때만 다시 계산)
        reg.pageTitle, reg.pageOrder = def.pageTitle, def.pageOrder
        if type(a.RegisterPagePart) == "function" then a.RegisterPagePart(def.cat, def.id, def.part, reg) end
      else
        a.RegisterPage(def.cat, def.id, reg)
      end
      if def.route then def.route() end
      for _, ev in ipairs(def.events or {}) do
        watch[ev] = watch[ev] or {}
        table.insert(watch[ev], def)
      end
    end
  end
  -- 자료가 바뀌면 그 페이지를 "다시 그릴 것"으로 표시(보일 때 코어가 다시 그림)
  evFrame = CreateFrame("Frame")
  for ev in pairs(watch) do pcall(evFrame.RegisterEvent, evFrame, ev) end
  evFrame:SetScript("OnEvent", function(_, ev)
    for _, def in ipairs(watch[ev] or {}) do
      if not def.check or def.check(ev) then Dirty(def.cat, def.id) end
    end
  end)
  return true
end
KP.Register = Register

if not Register() then
  local w = CreateFrame("Frame")
  w:RegisterEvent("PLAYER_LOGIN")
  w:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_LOGIN")
    Register()
  end)
end
