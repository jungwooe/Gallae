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
- `GET /docs`: Swagger UI 문서
