from fastapi import APIRouter, HTTPException, Query

from app.data.seed_places_seoul import PLACES_BY_REGION, SEOCHON_BUAMDONG_PLACES
from app.models.route import (
    Place,
    RouteRecommendRequest,
    RouteRecommendResponse,
    RouteSwapRequest,
    RouteSwapResponse,
)
from app.services.route_optimizer import recommend_route, swap_place_in_route

router = APIRouter(prefix="/api/routes", tags=["routes"])


@router.get("/places", response_model=list[Place], summary="서울 파일럿 권역 시드 장소 조회")
def list_seed_places(
    region_slug: str | None = Query(default=None, description="권역 슬러그 (미지정 시 서촌·부암동 12개 반환)")
) -> list[Place]:
    """권역별 시드 장소 목록(cluster, parking_walk_min 포함)을 반환합니다."""
    if region_slug is None:
        return SEOCHON_BUAMDONG_PLACES
    places = PLACES_BY_REGION.get(region_slug)
    if places is None:
        raise HTTPException(status_code=404, detail=f"Unknown region_slug: {region_slug}")
    return places


@router.post("/recommend", response_model=RouteRecommendResponse, summary="Google OR-Tools 다일 AI 추천 동선 생성")
def post_recommend_route(payload: RouteRecommendRequest) -> RouteRecommendResponse:
    """이동수단·기간(1~5일)·동행 조건과 마이크로 클러스터 제약을 반영해 일차별 최적 동선을 계산합니다."""
    return recommend_route(payload)


@router.post("/swap", response_model=RouteSwapResponse, summary="단일 장소 교체 (이동수단 제약 준수 최소 우회)")
def post_swap_place(payload: RouteSwapRequest) -> RouteSwapResponse:
    """특정 일차의 장소를 제외하고 앞뒤 동선과 이동수단 제약을 유지하는 대체 장소로 교체합니다."""
    try:
        return swap_place_in_route(payload)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
