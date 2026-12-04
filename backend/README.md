# TravelMission Backend

Python FastAPI 기반 백엔드 서버입니다.

## 로컬 실행 방법

```bash
cd backend
/opt/homebrew/bin/python3.12 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
uvicorn app.main:app --reload
```

## 주요 엔드포인트

- `GET /health`: 서버 상태 확인
- `GET /api/v1/regions`: 서울 5개 파일럿 권역 목록 조회
- `GET /api/v1/regions/{slug}`: 개별 권역 상세 조회
- `GET /api/routes/places`: 권역별 시드 장소 조회
- `POST /api/routes/recommend`: Google OR-Tools 다일 AI 추천 동선 생성
- `POST /api/routes/swap`: 단일 장소 최소 우회 교체
- `POST /api/missions/verify`: GPS 반경 + Gemini 3.5 Flash-Lite AI 사진 미션 인증 (`photo_only_fallback` 실내 우회 지원)
- `GET /api/missions/pool`: 서울 5개 파일럿 권역 사진 미션 풀 조회
- `GET /api/rooms/{room_code}/missions`: 동행자 방 미션 목록 및 진행률·리캡 진입 가능 여부 조회
- `POST /api/rooms/{room_code}/missions/{mission_id}/skip`: 동행자 방 미션 건너뛰기(`skipped`) 전환
- `PATCH /api/rooms/{room_code}/missions/{mission_id}/status`: 동행자 방 미션 상태(`pending`/`completed`/`skipped`) 전환
- `GET /docs`: Swagger UI 문서

## TourAPI 4.0 여행지·미션 사전 적재(ETL) 파이프라인

외부 블로그 스크랩이나 포털 크롤링 없이 **공공데이터포털 한국관광공사 TourAPI 4.0 (`KorService2`)** 공식 REST API(`areaBasedList2`, `detailCommon2`, `detailIntro2`)만 사용해 장소 메타데이터를 수집·정제하고, `gemini-3.5-flash-lite`로 사진 미션 2~3개를 1회 사전 생성해 Supabase PostgreSQL(`public.places`)에 중복 방지 upsert 합니다.

### 1. Supabase 테이블 준비

Supabase Dashboard > SQL Editor에서 [`supabase/places_schema.sql`](supabase/places_schema.sql)을 1회 실행합니다.

### 2. 환경 변수 설정 (`.env`)

`.env.example`을 참고해 `backend/.env`에 아래 키를 설정합니다(`.env`는 `.gitignore`로 Git에 커밋되지 않습니다):

- `TOUR_API_KEY`: 공공데이터포털 TourAPI 4.0 인증키 (Encoding/Decoding 키 모두 자동 지원)
- `GEMINI_API_KEY`: Google Gemini API 키 (`gemini-3.5-flash-lite` 사용)
- `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`: Supabase 프로젝트 URL 및 서비스 롤 키

### 3. 실행 예시

```bash
cd backend

# (1) API 키 없이 내장 TourAPI 4.0 표준 샘플 JSON으로 파이프라인·정제·적재 검증 (--dry-run)
.venv/bin/python scripts/fetch_tour_api.py --dry-run

# (2) 서울 종로구(areaCode=1, sigunguCode=23) 최대 20곳 수집 + 미션 생성 + Supabase upsert
.venv/bin/python scripts/fetch_tour_api.py --area-code 1 --sigungu-code 23 --limit 20

# (3) 서울 5개 파일럿 권역 수집 (이미 미션이 생성된 장소는 Gemini 호출 건너뛰기)
.venv/bin/python scripts/fetch_tour_api.py --preset seoul-pilot --limit 50 --skip-existing-missions

# (4) 서울·인천·경기 수도권 주요 권역 수집 + 배치/딜레이 조절 + 로컬 JSON 미리보기 저장
.venv/bin/python scripts/fetch_tour_api.py \
  --preset capital \
  --limit 60 \
  --skip-existing-missions \
  --mission-batch-size 5 \
  --mission-delay 1.0 \
  --output-json /tmp/tour_places_preview.json
```

## 테스트 실행

```bash
cd backend
.venv/bin/pytest -v
```
