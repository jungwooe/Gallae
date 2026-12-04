import logging

from fastapi import FastAPI, Request
from fastapi.encoders import jsonable_encoder
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

from app.core.config import get_settings
from app.routers import missions, regions, rooms, routes

logger = logging.getLogger("travel_mission.api")
settings = get_settings()

app = FastAPI(
    title=settings.app_name,
    version=settings.app_version,
    description="TravelMission 백엔드 API (서울 5개 파일럿 권역, 동선 최적화, 현장 AI 사진 인증 및 복기 영상 합성)",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.exception_handler(RequestValidationError)
async def validation_exception_handler(request: Request, exc: RequestValidationError) -> JSONResponse:
    """잘못된 요청 파라미터나 스키마 오류를 사용자 친화적인 한국어 JSON으로 반환합니다."""
    return JSONResponse(
        status_code=422,
        content={
            "detail": "요청 형식이 올바르지 않아요. 필수 항목과 입력값을 다시 확인해 주세요.",
            "error_code": "VALIDATION_ERROR",
            "retryable": False,
            "errors": jsonable_encoder(exc.errors()),
        },
    )


@app.exception_handler(StarletteHTTPException)
async def http_exception_handler(request: Request, exc: StarletteHTTPException) -> JSONResponse:
    """HTTP 예외에 대해 일관된 JSON 포맷과 재시도 가능 여부를 반환합니다."""
    detail = exc.detail if isinstance(exc.detail, str) else "요청을 처리하지 못했어요. 잠시 후 다시 시도해 주세요."
    return JSONResponse(
        status_code=exc.status_code,
        content={
            "detail": detail,
            "error_code": f"HTTP_{exc.status_code}",
            "retryable": exc.status_code in {408, 429, 500, 502, 503, 504},
        },
    )


@app.exception_handler(Exception)
async def unhandled_exception_handler(request: Request, exc: Exception) -> JSONResponse:
    """예기치 못한 서버 내부 오류 시 스택 트레이스 노출 없이 친화적인 한국어 안내를 반환합니다."""
    logger.exception("Unhandled error on %s %s: %s", request.method, request.url.path, exc)
    return JSONResponse(
        status_code=500,
        content={
            "detail": "서버에 일시적인 오류가 발생했어요. 잠시 후 다시 시도해 주세요.",
            "error_code": "INTERNAL_SERVER_ERROR",
            "retryable": True,
        },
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
app.include_router(rooms.router)
