from fastapi import APIRouter, HTTPException

from app.data.seed_regions import PILOT_SEOUL_REGIONS
from app.models.region import Region, RegionListResponse

router = APIRouter(prefix="/regions", tags=["regions"])


@router.get("", response_model=RegionListResponse, summary="서울 5개 파일럿 권역 목록 조회")
def list_regions() -> RegionListResponse:
    """서울 5개 핵심 파일럿 권역 목록을 반환합니다."""
    return RegionListResponse(
        count=len(PILOT_SEOUL_REGIONS),
        regions=PILOT_SEOUL_REGIONS,
    )


@router.get("/{slug}", response_model=Region, summary="특정 서울 파일럿 권역 상세 조회")
def get_region(slug: str) -> Region:
    """슬러그(slug)로 서울 5개 파일럿 권역 중 하나를 조회합니다."""
    for region in PILOT_SEOUL_REGIONS:
        if region.slug == slug:
            return region
    raise HTTPException(status_code=404, detail=f"Region '{slug}' not found")
