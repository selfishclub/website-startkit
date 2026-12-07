-- 셀피쉬클럽 퀵스타트 키트 — 기본 표 (Supabase · PostgreSQL)
--
-- 그대로 실행하지 않는다.
--   1. 인터뷰에서 고른 기능에 필요한 표만 남긴다.
--   2. 사이트에 맞게 칸을 고친다.
--   3. 어떤 표가 왜 필요한지 사용자에게 설명하고, 승인받은 뒤 실행한다.
--
-- 모든 표는 만들자마자 잠근다(RLS 켜기). 접근 규칙을 하나도 만들지 않으면
-- 방문자 브라우저는 읽지도 쓰지도 못하고, 서버(서비스 키를 가진 쪽)만 읽고 쓴다.
-- 서비스 키는 서버에만 두고, 브라우저로 나가는 코드에 넣지 않는다.
--
-- 시각은 모두 표준시(UTC)로 저장한다. 화면에 보여 줄 때 한국 시각으로 바꾼다.
--
-- 이미 데이터베이스가 있는 사이트라면: 같은 이름의 표가 있는지 먼저 확인한다.
--   「create table if not exists」는 같은 이름의 표가 있으면 조용히 건너뛰고,
--   뒤따르는 명령이 원래 있던 표에 적용된다. 이름을 바꾸거나 필요한 칸만 더한다.
-- Supabase 가 아닌 PostgreSQL 이라면: 표 주인 계정은 이 잠금을 그냥 통과한다.
--   잠금을 켠 것만으로 안전하다고 보지 않는다. 데이터베이스 주소가 인터넷에 열려 있지 않은지,
--   접속 값이 코드에 없는지를 따로 확인한다.
-- 로그인 도구가 나중에 자동으로 만드는 표도 잠겨 있는지 따로 확인한다.

-- ─────────────────────────────────────────────
-- 1. 상품 — 파는 것(상품 · 수업 · 프로그램)
--    필요한 기능: 상품 목록 · 상세, 신청 · 결제
-- ─────────────────────────────────────────────
create table if not exists public.product (
  id            bigint generated always as identity primary key,  -- 상품 번호. 결제 · 자료 · 설문을 모두 이 번호에 묶는다
  slug          text not null unique,          -- 주소에 쓰는 이름 (예: /product/first-class)
  title         text not null,
  kind          text,                          -- 상품 종류 (예: 강의 · 워크숍)
  price         integer not null default 0 check (price >= 0),  -- 원 단위. 결제할 때 서버가 이 값을 읽어 확인한다
  capacity      integer check (capacity is null or capacity >= 0),  -- 정원. 없으면 비워 둔다
  is_visible    boolean not null default false, -- 목록에 보이나
  is_closed     boolean not null default false, -- 마감했나. 마감이면 서버에서 결제를 막는다
  opens_at      timestamptz,
  closes_at     timestamptz,
  thumbnail_url text,                          -- 목록용 작은 그림 주소
  body_html     text,                          -- 상세 내용. 어드민에서 등록한다
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()   -- 자동으로 바뀌지 않는다. 고칠 때 서버가 같이 넣는다
);
alter table public.product enable row level security;

-- ─────────────────────────────────────────────
-- 2. 회원
--    필요한 기능: 로그인, 마이페이지
--    로그인 도구가 만드는 표(계정 · 세션)와는 따로 둔다. auth_user_id 로 잇는다.
-- ─────────────────────────────────────────────
create table if not exists public.member (
  id               uuid primary key default gen_random_uuid(),
  auth_user_id     text unique,                -- 로그인 도구가 준 계정 번호. 한 사람이 카카오 · 구글을 둘 다 잇게 하려면 연결 표를 따로 둔다
  email            text,
  name             text,
  phone            text,
  agree_marketing  boolean not null default false,  -- 광고성 메시지 수신 동의
  agreed_at        timestamptz,
  created_at       timestamptz not null default now()
);
create index if not exists member_email_idx on public.member (email);
alter table public.member enable row level security;

-- ─────────────────────────────────────────────
-- 2-2. 회차 — 날짜 · 시간을 골라 예약받을 때
--    필요한 기능: 예약
--    정원이 찼는지는 서버가 이 표를 보고 확인한다.
-- ─────────────────────────────────────────────
create table if not exists public.product_slot (
  id          bigint generated always as identity primary key,
  product_id  bigint not null references public.product (id),
  starts_at   timestamptz not null,            -- 회차가 시작하는 시각
  capacity    integer not null check (capacity >= 0),  -- 이 회차의 정원
  is_closed   boolean not null default false,
  created_at  timestamptz not null default now()
);
create unique index if not exists product_slot_unique_idx on public.product_slot (product_id, starts_at);  -- 같은 상품에 같은 시각 회차가 두 번 생기지 않게
alter table public.product_slot enable row level security;

-- ─────────────────────────────────────────────
-- 3. 신청 · 결제
--    필요한 기능: 신청 · 결제, 어드민, 결제 알림, 고객 묶음
--    실물을 배송하면 배송지 · 배송비 · 수량 · 발송 상태 칸을 더한다.
-- ─────────────────────────────────────────────
create table if not exists public.purchase (
  id            bigint generated always as identity primary key,
  product_id    bigint not null references public.product (id),
  slot_id       bigint references public.product_slot (id),  -- 예약이면 고른 회차. 예약이 없으면 이 칸과 2-2 표를 뺀다
  member_id     uuid references public.member (id),   -- 로그인 없이 신청받으면 비워 둔다
  buyer_name    text,
  buyer_phone   text,
  buyer_email   text,
  agree_marketing boolean not null default false,  -- 광고성 메시지 수신 동의. 로그인 없이 신청받아도 여기에 남긴다
  agree_marketing_at timestamptz,               -- 동의한 시각. 2년마다 동의 여부를 다시 알릴 때 기준이 된다
  amount        integer not null check (amount >= 0), -- 실제로 결제된 금액
  status        text not null default 'pending'
                check (status in ('pending', 'paid', 'cancelled', 'refunded')),
  payment_id    text unique,                   -- 결제대행 서비스가 준 결제 번호. 같은 결제가 두 번 기록되지 않게 한다
  utm_source    text,                          -- 어디서 들어왔나 (유입 표시 링크)
  utm_medium    text,
  utm_campaign  text,
  created_at    timestamptz not null default now(),
  paid_at       timestamptz
);
create index if not exists purchase_product_idx on public.purchase (product_id);
create index if not exists purchase_member_idx  on public.purchase (member_id);
create index if not exists purchase_created_idx on public.purchase (created_at);
alter table public.purchase enable row level security;

-- ─────────────────────────────────────────────
-- 4. 상품에 묶는 자료 — 혜택 자료 · 다시보기
--    필요한 기능: 마이페이지, 상품 번호로 묶기
-- ─────────────────────────────────────────────
create table if not exists public.product_asset (
  id          bigint generated always as identity primary key,
  product_id  bigint not null references public.product (id),
  kind        text not null,                   -- 자료 종류 (예: 자료 · 다시보기)
  title       text not null,
  url         text,
  condition   text not null default 'paid',    -- 누구에게 보여 주나 (예: paid = 결제한 사람, survey = 설문까지 낸 사람)
  opens_at    timestamptz,                     -- 이때부터 보인다
  closes_at   timestamptz,                     -- 이때까지 보인다
  created_at  timestamptz not null default now()
);
create index if not exists product_asset_product_idx on public.product_asset (product_id);
alter table public.product_asset enable row level security;

-- ─────────────────────────────────────────────
-- 5. 후기 · 설문
--    필요한 기능: 후기 · 설문, 상품 번호로 묶기
-- ─────────────────────────────────────────────
create table if not exists public.survey_response (
  id          bigint generated always as identity primary key,
  product_id  bigint not null references public.product (id),
  member_id   uuid references public.member (id),
  rating      integer check (rating between 1 and 5),
  answers     jsonb not null default '{}'::jsonb,  -- 질문별 답
  is_public   boolean not null default false,      -- 후기로 사이트에 보여도 되나
  created_at  timestamptz not null default now()
);
create index if not exists survey_response_product_idx on public.survey_response (product_id);
alter table public.survey_response enable row level security;

-- ─────────────────────────────────────────────
-- 6. 행동 기록 — 페이지 조회 · 신청 시작 · 결제창 열림 · 결제 완료
--    필요한 기능: 단계별 이탈 화면
--    이름 · 연락처 · 회원 번호는 넣지 않는다. 익명 방문자 번호만 쓴다.
-- ─────────────────────────────────────────────
create table if not exists public.event_log (
  id          bigint generated always as identity primary key,
  visitor_id  text not null,                   -- 익명 방문자 번호 (브라우저마다 만든 무작위 값)
  name        text not null,                   -- 한 일 (예: page_view · apply_start · pay_open · pay_done)
  path        text,
  product_id  bigint,
  device      text,                            -- mobile / desktop
  is_test     boolean not null default false,  -- 운영자 · 테스트 방문. 숫자를 셀 때 뺀다
  meta        jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now()
);
create index if not exists event_log_created_idx on public.event_log (created_at);
create index if not exists event_log_name_idx    on public.event_log (name, created_at);
alter table public.event_log enable row level security;

-- ─────────────────────────────────────────────
-- 7. 스크롤 기록 — 히트맵
--    필요한 기능: 스크롤 히트맵 (직접 만들 때만)
-- ─────────────────────────────────────────────
create table if not exists public.page_heat (
  id          bigint generated always as identity primary key,
  visitor_id  text not null,
  path        text not null,
  device      text not null check (device in ('mobile', 'desktop')),
  max_depth   integer not null check (max_depth between 0 and 100),  -- 가장 깊이 내려간 곳 (%)
  dwell       jsonb not null default '[]'::jsonb,  -- 20칸별 머문 시간(초). 누구나 보내는 값이므로 서버가 길이(20칸)와 숫자 범위를 확인하고 넣는다
  is_test     boolean not null default false,
  created_at  timestamptz not null default now()
);
create index if not exists page_heat_path_idx on public.page_heat (path, device, created_at);
alter table public.page_heat enable row level security;

-- 실행한 뒤 확인: 모든 표의 잠금이 켜져 있는지
--   select tablename, rowsecurity from pg_tables where schemaname = 'public';
--   → Supabase 라면 rowsecurity 가 전부 true 여야 한다. Supabase 가 아니면 머리말의 확인을 따른다.
