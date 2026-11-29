from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.core.config import get_settings
from app.routers import missions, regions, routes

settings = get_settings()

app = FastAPI(
    title=settings.app_name,
    version=settings.app_version,
    description="TravelMission 백엔드 API (서울 5개 파일럿 권역, 동선 최적화 및 복기 영상 합성)",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/", tags=["health"], summary="루트 상태 확인")
def root() -> dict[str, str]:
    return {
        "service": settings.app_name,
        "version": settings.app_version,
        "status": "ok",
    }


@app.get("/health", tags=["health"], summary="헬스 체크")
def health_check() -> dict[str, str]:
    return {"status": "ok"}


app.include_router(regions.router, prefix=settings.api_v1_prefix)
app.include_router(routes.router)
app.include_router(missions.router)
