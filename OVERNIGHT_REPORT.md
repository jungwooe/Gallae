# TravelMission 야간 자율 개발 완료 보고서 (`OVERNIGHT_REPORT.md`)

> **작성 시각**: 2026-11-30  
> **적용 스킬**: `swiftui-expert-skill`, `ios-design-agent-skill`, `swiftui-microinteractions`  
> **검증 결과**: 백엔드 `pytest` **24/24 통과** · iOS `xcodebuild` (`iPhone 18 Pro` Simulator) **컴파일 에러 0건 · Swift 경고 0건**

---

## 1. 핵심 구현 요약 (5대 과제 100% 완료)

### ① 현장 GPS + Gemini 2.5 Flash-Lite 사진 미션 인증 (백엔드 + iOS)
- **백엔드 (`POST /api/missions/verify`, `GET /api/missions/pool`)**:
  - 서울 골목 권역 **150m**, 공원·대형 장소 **250m** Haversine 1차 GPS 반경 검증(자체 시드 DB `is_large_venue` 메타데이터 자동 연동).
  - 매직 바이트(JPEG / PNG / WebP / HEIC) 포맷 검증 및 좌표 유효성 검사 추가 — 손상·비지원 파일 업로드 시 친화적 한국어 `400` JSON 반환.
  - `.env`의 `GEMINI_API_KEY` + `google-genai` SDK(`gemini-2.5-flash-lite`)로 `passed: bool`과 재치 있는 한국어 한 줄 `comment` 구조화 JSON 판별.
  - 동일 미션 AI 2회 연속 실패 시 **3회차 자동 신뢰 통과(소프트 락)** 로직 및 `504` 타임아웃 / `429` 요청 폭주 분류 처리 완료.
- **iOS (`/TravelMission`)**:
  - 미션 카드 및 히어로 카드에 **[미션 인증하기]** 버튼 탑재.
  - `LocationVerificationManager` CoreLocation 반경 측정 + 시뮬레이터용 **'위치 시뮬레이션 허용'** 디버그 토글.
  - 카메라(`CameraImagePicker`) / 사진 보관함(`PhotosPicker`) 선택 후 `MissionImageProcessor`로 **최대 768×768px JPEG 다운샘플링·압축**.
  - 인증 통과 시 `MissionCelebrationBurstView` 스프링 파티클 애니메이션·`HapticsManager` 4박자 축하 햅틱·Supabase `room_missions` 실시간 완료 반영 + 인증 사진 자동 저장(`MissionMediaStoring`).

### ② 서울 5개 파일럿 권역 시드 데이터 & 미션 풀 고도화 (`/backend` + iOS 동기화)
- 자체 시드 DB(`seed_places_seoul.py`)를 **총 62개 장소 · 130개 장소별 개성 사진 미션**으로 대폭 확장(외부 포털 크롤링·네이버 검색 API 미사용):
  - `서촌·부암동`: 14개 장소 · 33개 사진 미션
  - `성수·서울숲`: 12개 장소 · 25개 사진 미션
  - `연남·망원`: 12개 장소 · 24개 사진 미션
  - `잠실·송리단길`: 12개 장소 · 24개 사진 미션
  - `익선동·을지로`: 12개 장소 · 24개 사진 미션
- 모든 장소에 실제 서울 위경도, 영업시간(`operating_hours`), 정기 휴무(`closed_days`), 브레이크 타임(`break_time`), 도보 난이도(`walk_difficulty`), 주차 안내(`parking_walk_min`, `parking_note`), 대형 장소 여부(`is_large_venue`), 사진 미션 풀(`mission_prompts`) 추가.
- **OR-Tools 추천 다양성 강화 (`route_optimizer.py`)**:
  - `variation_seed`, `exclude_place_ids`, `party_size`, `walk_difficulty`, `operating_hours`를 반영한 결정적 다양성 랭킹 도입.
  - 기존 핵심 제약(1→2차 같은 클러스터 350m 이내 도보, 자동차 주차 3분 이내, 대중교통 하루 2회 이하, 도보 전용 1.4km/20분 이내, 점심·저녁 시간 창)을 100% 유지하면서 시드별 다채로운 코스 및 스팟별 `recommended_mission` 자동 배정.

### ③ 여행 종료 추억 리캡 슬라이드쇼 (iOS 로컬 프로토타입 + 스토리지 추상화)
- **스토리지 추상화 프로토콜 (`MissionMediaStorage.swift`)**:
  - `protocol MissionMediaStoring: Sendable` 정의.
  - 로컬 프로토타입 구현체 `LocalMissionMediaStorage` (`Application Support/TravelMissionMedia/<roomId>/` 영속 저장) 및 향후 1줄 교체로 연동 가능한 `CloudflareR2MediaStorage` (Presigned URL PUT 어댑터) 분리 구현.
- **리캡 슬라이드쇼 UI & BGM (`TripRecapSlideshowView.swift`, `RecapAudioEngine.swift`)**:
  - 에디토리얼 세리프 타이포그래피, 이미지 컬러 앰비언트 글로우, 스토리 세그먼트 프로그레스 바, 3종 트랜지션(**크로스 디졸브 / 켄 번즈 줌 / 필름 슬라이드**), AVFoundation 로컬 코드 신디사이저 BGM 3곡(**서촌 산책 / 성수 칠 / 한강 노을** + 무음) 제공.
  - 인증 사진이 아직 없을 때도 시뮬레이터에서 바로 체험할 수 있는 서울 감성 샘플 엽서 생성기(`SampleRecapCardRenderer`) 및 `PhotosPicker` 다중 사진 추가 지원.
- **AVFoundation MP4 내보내기 & 앨범 저장 (`RecapVideoExporter.swift`)**:
  - iOS 26/27 최신 비동기 `AVAssetWriter.inputPixelBufferReceiver` API 기반 **1080×1920 세로 HD · 30fps · H.264 MP4** 렌더링(경고 0건).
  - 합성 BGM 오디오 트랙을 `AVMutableComposition` + `AVAssetExportSession`으로 머지한 뒤 `PHPhotoLibrary`로 iOS 사진 앨범에 저장 및 `ShareLink` 공유 지원(`Info.plist`에 `NSPhotoLibraryAddUsageDescription` 추가).

### ④ Google Cloud Run 배포 준비 & 앱 전역 예외 처리 강화
- **Cloud Run 배포 컨테이너**:
  - `backend/Dockerfile`: `python:3.12-slim` + 시스템 `ffmpeg` + 비루트 `appuser` + `${PORT:-8080}` 자동 바인딩 + `/health` `HEALTHCHECK`.
  - `backend/.dockerignore`: `.env`, `.venv`, `tests`, 캐시·비밀 파일 빌드 컨텍스트 완전 차단.
- **백엔드 전역 예외 처리 (`backend/app/main.py`)**:
  - `RequestValidationError(422)`, `HTTPException`, 미처리 `Exception(500)`을 일관된 한국어 `detail`, `error_code`, `retryable` JSON 응답으로 통일(스택 트레이스 노출 차단).
- **iOS 전역 한국어 오류 안내 & 재시도 UX**:
  - `AppErrorMapper.swift` + `FriendlyErrorBannerView` 공통 컴포넌트 도입.
  - 네트워크 지연(`URLError.timedOut`), 오프라인, 손상된 이미지 포맷, Supabase 일시 오류(`5xx`/`429`) 시 강제 종료 없이 친화적 한국어 안내 메시지와 **[다시 시도]** 버튼을 표시하도록 `MissionVerificationSheet`, `MissionBoardView`, `JoinRoomSheet`, `RouteRecommendationView`, `TripRecapSlideshowView` 전체 보강.
  - `RegionAPIService`, `RouteAPIService`, `MissionVerificationAPIService` 모두 `API_BASE_URL` 환경 변수 통일 지원.

---

## 2. 생성 및 수정된 파일 목록

### 백엔드 (`/backend`)
| 구분 | 파일 경로 | 주요 변경 내용 |
|---|---|---|
| 신규 | `backend/Dockerfile` | Google Cloud Run 배포용 Docker 이미지 (Python 3.12 + 시스템 FFmpeg + `$PORT`) |
| 신규 | `backend/.dockerignore` | `.env`·`.venv`·테스트·캐시 파일 제외 보안 설정 |
| 수정 | `backend/app/main.py` | 전역 예외 핸들러(`422`/`HTTP`/`500`) 한국어 JSON 표준화 |
| 수정 | `backend/app/models/route.py` | 영업시간·휴무·브레이크타임·도보난이도·주차안내·대형장소·미션풀·`variation_seed` 스키마 확장 |
| 수정 | `backend/app/data/seed_places_seoul.py` | 서울 5개 권역 62개 장소 + 130개 개성 사진 미션 풀 고도화 |
| 수정 | `backend/app/services/route_optimizer.py` | OR-Tools 추천 다양성(`variation_seed`, `exclude_place_ids`, `party_size`, `walk_difficulty`, `operating_hours`) 및 스팟 미션 배정 |
| 수정 | `backend/app/services/mission_verifier.py` | 이미지 매직 바이트 검증, 시드 DB `is_large_venue` 연동, Gemini `504`/`429`/`502` 친화적 오류 분류 |
| 수정 | `backend/app/routers/missions.py` | Multipart 이미지 포맷 검증 강화 및 `GET /api/missions/pool` 엔드포인트 추가 |
| 수정 | `backend/tests/test_missions.py` | GPS Haversine·반경·소프트 락·Multipart·이미지 포맷 오류·504 타임아웃·미션 풀 테스트 (10개) |
| 수정 | `backend/tests/test_routes.py` | 5개 권역 시드 무결성·OR-Tools 다양성·제외 장소·이동수단 제약·식사 시간 창·스왑 테스트 (10개) |

### iOS 클라이언트 (`/TravelMission`)
| 구분 | 파일 경로 | 주요 변경 내용 |
|---|---|---|
| 신규 | `TravelMission/TravelMission/Models/RecapModels.swift` | 미션 사진 레코드, 리캡 슬라이드, 트랜지션·BGM 열거형 모델 |
| 신규 | `TravelMission/TravelMission/Services/MissionMediaStorage.swift` | `MissionMediaStoring` 프로토콜, `LocalMissionMediaStorage`, `CloudflareR2MediaStorage` 어댑터, 샘플 엽서 렌더러 |
| 신규 | `TravelMission/TravelMission/Services/RecapAudioEngine.swift` | AVFoundation 로컬 코드 신디사이저(3곡) 및 `AVAudioPlayer` 제어기 |
| 신규 | `TravelMission/TravelMission/Services/RecapVideoExporter.swift` | iOS 26/27 최신 `AVAssetWriter` 기반 1080×1920 MP4 합성기 + `PHPhotoLibrary` 앨범 저장 |
| 신규 | `TravelMission/TravelMission/Services/AppErrorMapper.swift` | 네트워크·이미지·Supabase·내보내기 오류 한국어 매퍼 & `FriendlyErrorBannerView` 재시도 배너 |
| 신규 | `TravelMission/TravelMission/Views/CompanionRoom/TripRecapSlideshowView.swift` | 추억 리캡 슬라이드쇼, 트랜지션/BGM 선택, MP4 내보내기·앨범 저장·공유 뷰 |
| 수정 | `TravelMission/Info.plist` | 사진 앨범 저장 권한 문구(`NSPhotoLibraryAddUsageDescription`) 추가 |
| 수정 | `TravelMission/TravelMission/Models/RouteModels.swift` | 확장된 백엔드 장소 메타데이터 및 `recommendedMission` 하위 호환 디코딩 추가 |
| 수정 | `TravelMission/TravelMission/Models/RoomModels.swift` | 신규 18개 장소 미션 동기화 및 서버 추천 미션 우선 적용 |
| 수정 | `TravelMission/TravelMission/Models/MissionVerificationModels.swift` | 신규 대형 장소 반경 250m 정책 및 `isLargeVenue` 반영 |
| 수정 | `TravelMission/TravelMission/Services/MissionVerificationService.swift` | 타임아웃(`504`)·잘못된 이미지 포맷(`400`/`413`) 오류 세분화 |
| 수정 | `TravelMission/TravelMission/Services/CompanionRoomService.swift` | Supabase 네트워크/타임아웃/5xx 일시 장애 친화적 오류 매핑 |
| 수정 | `TravelMission/TravelMission/Services/RegionAPIService.swift` | `API_BASE_URL` 환경 변수 지원 |
| 수정 | `TravelMission/TravelMission/Services/RouteAPIService.swift` | `API_BASE_URL` 환경 변수 지원 |
| 수정 | `TravelMission/TravelMission/ViewModels/MissionBoardViewModel.swift` | 인증 사진 스토리지 보존, 저장 사진 수 추적, 동기화 오류 재시도 액션 |
| 수정 | `TravelMission/TravelMission/ViewModels/RouteRecommendationViewModel.swift` | 방 생성 오류 `AppErrorMapper` 적용 |
| 수정 | `TravelMission/TravelMission/Views/CompanionRoom/MissionVerificationSheet.swift` | 인증 통과 사진 콜백 전달, `FriendlyErrorBannerView` 재시도 버튼 연동 |
| 수정 | `TravelMission/TravelMission/Views/CompanionRoom/MissionBoardView.swift` | 툴바·완료카드·하단 리캡 진입점 추가, 동기화 오류 재시도 배너 연동 |
| 수정 | `TravelMission/TravelMission/Views/CompanionRoom/JoinRoomSheet.swift` | 친화적 오류 안내 + 재시도 버튼 적용 |
| 수정 | `TravelMission/TravelMission/Views/RouteRecommendation/RouteRecommendationView.swift` | 방 생성 실패 Alert에 **[다시 시도]** 버튼 추가 |

---

## 3. 자동 검증 결과

### 백엔드 `pytest` (24 passed, 0 failed)
```text
tests/test_missions.py   10 passed (GPS 반경·Haversine·소프트 락·Multipart·이미지 포맷 검증·504 타임아웃·미션 풀)
tests/test_regions.py     4 passed (헬스체크·5개 파일럿 권역 조회·404 처리)
tests/test_routes.py     10 passed (62개 시드 무결성·OR-Tools 다양성/제외·이동수단 제약·식사 시간 창·스왑)
Total: 24 passed in 5.73s
```

### iOS `xcodebuild` 시뮬레이터 클린 빌드
- 명령어:
  ```bash
  xcodebuild -project TravelMission/TravelMission.xcodeproj \
    -scheme TravelMission \
    -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
    clean build
  ```
- 결과: **`** BUILD SUCCEEDED **`** (컴파일 에러 **0건**, Swift 컴파일러 경고 **0건**)

### 보안 점검
- `git ls-files backend/.env` → 출력 없음 (`.env` 미추적 확인 완료)
- `backend/.dockerignore` 및 루트 `.gitignore` 모두 `.env` 차단 확인

---

## 4. 내일 아침 바로 테스트하는 방법

### Step 1. FastAPI 백엔드 실행
```bash
cd /Users/admin/Documents/travel-mission-app/backend
.venv/bin/uvicorn app.main:app --reload --host 127.0.0.1 --port 8000
```
- 브라우저에서 `http://127.0.0.1:8000/docs` 접속 후 아래 API 바로 확인 가능:
  - `GET /api/missions/pool` (62개 장소, 130개 사진 미션 풀 확인)
  - `POST /api/routes/recommend` (`variation_seed`를 `0`, `1`, `2`로 바꿔 다양한 코스 생성 확인)
  - `POST /api/missions/verify` (GPS + Gemini 2.5 Flash-Lite 인증 확인)

### Step 2. Xcode에서 iOS 시뮬레이터 실행 (`iPhone 18 Pro`)
1. `TravelMission/TravelMission.xcodeproj` 열기 → `Cmd + R` 실행.
2. **여행 조건 설정 → AI 추천 동선 → 여행 시작하기** 순서로 미션 보드 진입 (또는 상단 **초대 코드로 방 입장하기**에서 Mock 코드 `SEOUL1` 입력).
3. **현장 GPS + Gemini 사진 인증 테스트**:
   - 미션 카드의 **[미션 인증하기]** 탭.
   - 시뮬레이터이므로 **'위치 시뮬레이션 허용'** 토글 ON → 즉시 150m/250m 현장 도착 확인.
   - **[사진 보관함]**에서 사진 선택(자동 768×768 리사이징) → **[AI 사진 미션 인증하기]** 탭.
   - 무관한 사진으로 2회 연속 실패 시 3회차에 **'3회차 신뢰 통과로 인증하기'** 소프트 락 통과 확인.
4. **추억 리캡 슬라이드쇼 & MP4 앨범 저장 테스트**:
   - 미션 보드 우상단 필름 아이콘(**추억 리캡**) 또는 하단 **[여행 종료 · 추억 리캡 슬라이드쇼]** 카드 탭.
   - 트랜지션(크로스 디졸브 / 켄 번즈 줌 / 필름 슬라이드)과 BGM(서촌 산책 / 성수 칠 / 한강 노을)을 바꿔 재생 확인.
   - **[MP4 영상 생성 및 앨범 저장]** 탭 → 시뮬레이터 사진 앱(Photos)에 1080×1920 MP4 저장 확인!

### Step 3. (선택) Google Cloud Run 배포 명령어
```bash
cd /Users/admin/Documents/travel-mission-app/backend
gcloud run deploy travel-mission-api \
  --source . \
  --region asia-northeast3 \
  --allow-unauthenticated \
  --set-env-vars "APP_ENV=production,DEBUG=false,GEMINI_MODEL=gemini-2.5-flash-lite" \
  --set-secrets "GEMINI_API_KEY=GEMINI_API_KEY:latest"
```
- 배포 후 Xcode Scheme 환경 변수에 `API_BASE_URL=https://<발급된-cloud-run-url>`을 넣으면 iOS 앱 전체 API가 즉시 Cloud Run으로 전환됩니다.
