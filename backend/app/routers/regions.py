from fastapi import APIRouter, HTTPException, Query

from app.models.region import (
    RandomDestinationCandidatesResponse,
    Region,
    RegionListResponse,
    RegionSearchResponse,
)
from app.models.route import PartySize, TransportMode, TripDuration
from app.services.place_catalog import (
    get_all_regions,
    get_region_by_slug,
    pick_random_destination_candidates,
    search_destinations,
)

router = APIRouter(prefix="/regions", tags=["regions"])


@router.get("", response_model=RegionListResponse, summary="권역 목록 조회 (서울 5개 파일럿 + Supabase DB 확장 권역)")
def list_regions(
    include_expanded: bool = Query(
        default=True,
        description="true(기본값)일 경우 Supabase public.places에 적재된 서울·경기 등 추가 권역도 함께 반환",
    ),
) -> RegionListResponse:
    """서울 5개 핵심 파일럿 권역 및 Supabase `public.places` 확장 권역 목록을 반환합니다."""
    regions = get_all_regions(include_dynamic_db=include_expanded)
    return RegionListResponse(
        count=len(regions),
        regions=regions,
    )


@router.get(
    "/search",
    response_model=RegionSearchResponse,
    summary="사용자 입력 목적지 키워드 검색·매칭 (Supabase DB + 시드 통합)",
)
def search_regions_by_keyword(
    q: str = Query(default="", description="사용자가 입력한 목적지 키워드 (예: 성수, 강릉, 부산, 경복궁)"),
    transport: TransportMode = Query(default="publicTransit", description="선택한 이동수단"),
    duration: TripDuration = Query(default="dayTrip", description="선택한 여행 기간"),
    party_size: PartySize = Query(default="duo", description="선택한 여행 인원"),
    relationship: str = Query(default="coupleDate", description="선택한 동행 관계"),
) -> RegionSearchResponse:
    """키워드를 Supabase `public.places`와 시드 데이터에 매칭하고, 미매칭 시 추천 키워드 칩과 안내를 반환합니다."""
    return search_destinations(
        query=q,
        transport=transport,
        duration=duration,
        party_size=party_size,
        relationship=relationship,
    )


@router.get(
    "/random-candidates",
    response_model=RandomDestinationCandidatesResponse,
    summary="서로 다른 3가지 랜덤 여행지 후보 카드 조회",
)
def get_random_destination_candidates(
    transport: TransportMode = Query(default="publicTransit", description="선택한 이동수단"),
    duration: TripDuration = Query(default="dayTrip", description="선택한 여행 기간"),
    party_size: PartySize = Query(default="duo", description="선택한 여행 인원"),
    relationship: str = Query(default="coupleDate", description="선택한 동행 관계"),
    count: int = Query(default=3, ge=1, le=5, description="반환할 랜덤 후보 카드 수 (기본 3장)"),
    variation_seed: int | None = Query(default=None, ge=0, description="카드 셔플 다양성 시드"),
    exclude_slugs: str | None = Query(
        default=None,
        description="직전 카드와 겹치지 않도록 가급적 제외할 쉼표 구분 권역 슬러그 목록",
    ),
) -> RandomDestinationCandidatesResponse:
    """조건에 어울리는 서로 다른 여행지 후보 카드(대표 이미지, 한 줄 요약, 예상 코스/미션 수, 대표 스팟 3곳)를 반환합니다."""
    excluded = (
        [item.strip() for item in exclude_slugs.split(",") if item.strip()]
        if exclude_slugs
        else None
    )
    return pick_random_destination_candidates(
        transport=transport,
        duration=duration,
        party_size=party_size,
        relationship=relationship,
        count=count,
        variation_seed=variation_seed,
        exclude_slugs=excluded,
    )


@router.get("/{slug}", response_model=Region, summary="특정 권역 상세 조회")
def get_region(slug: str) -> Region:
    """슬러그(slug)로 서울 파일럿 또는 Supabase DB 확장 권역 상세 정보를 조회합니다."""
    region = get_region_by_slug(slug)
    if region is not None:
        return region
    raise HTTPException(status_code=404, detail=f"Region '{slug}' not found")
