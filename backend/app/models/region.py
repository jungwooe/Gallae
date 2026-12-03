from pydantic import BaseModel, Field


class Coordinates(BaseModel):
    lat: float = Field(..., description="위도")
    lng: float = Field(..., description="경도")


class Region(BaseModel):
    id: int = Field(..., description="권역 고유 ID")
    slug: str = Field(..., description="권역 URL 슬러그")
    name: str = Field(..., description="권역 한글 명칭")
    name_en: str = Field(..., description="권역 영문 명칭")
    city: str = Field(default="서울특별시", description="도시명")
    districts: list[str] = Field(..., description="포함 자치구/동 정보")
    summary: str = Field(..., description="권역 한 줄 소개")
    tags: list[str] = Field(default_factory=list, description="대표 분위기 태그")
    center: Coordinates = Field(..., description="권역 중심 좌표")
    is_pilot: bool = Field(default=True, description="파일럿 권역 여부")
    hero_image_url: str | None = Field(default=None, description="권역 대표 이미지 URL")


class RegionListResponse(BaseModel):
    count: int = Field(..., description="반환된 권역 수")
    regions: list[Region] = Field(..., description="권역 목록")


class PreviewSpot(BaseModel):
    id: str = Field(..., description="장소 고유 ID")
    name: str = Field(..., description="장소명")
    category: str = Field(..., description="장소 카테고리 (attraction/cafe/restaurant)")
    signature: str = Field(..., description="대표 특징 또는 시그니처 메뉴")
    image_url: str | None = Field(default=None, description="대표 이미지 URL")


class DestinationCardCandidate(BaseModel):
    region: Region = Field(..., description="추천 권역 기본 정보")
    tagline: str = Field(..., description="카드 앞면 한 줄 매력 요약")
    recommendation_reason: str = Field(..., description="선택 조건 기반 한 줄 추천 이유")
    hero_image_url: str | None = Field(default=None, description="대표 썸네일 이미지 URL")
    accent_theme: str = Field(default="hanokIndigo", description="카드 비주얼 테마 키")
    estimated_spot_count: int = Field(..., ge=1, description="예상 방문 스팟 수")
    estimated_mission_count: int = Field(..., ge=1, description="예상 사진 미션 수")
    estimated_duration_label: str = Field(..., description="예상 소요 시간 라벨")
    transport_fit_label: str = Field(..., description="이동수단 적합도 안내")
    preview_spots: list[PreviewSpot] = Field(default_factory=list, description="대표 스팟 최대 3곳 미리보기")
    data_source: str = Field(
        default="seed_fallback",
        description="데이터 출처 (supabase_db / hybrid_db_seed / seed_fallback)",
    )


class RegionSearchResponse(BaseModel):
    query: str = Field(..., description="사용자 입력 검색어")
    matched_count: int = Field(..., ge=0, description="매칭된 권역 수")
    matched_regions: list[DestinationCardCandidate] = Field(
        default_factory=list,
        description="검색 키워드와 매칭된 여행지 카드 목록",
    )
    suggested_keywords: list[str] = Field(
        default_factory=list,
        description="빠른 선택 추천 키워드 칩 목록",
    )
    message: str | None = Field(
        default=None,
        description="검색 결과가 없거나 보충 안내가 필요할 때의 친절한 안내 문구",
    )


class RandomDestinationCandidatesResponse(BaseModel):
    count: int = Field(..., ge=0, description="반환된 랜덤 후보 카드 수")
    variation_seed: int = Field(..., description="이번 카드 추첨에 사용된 시드")
    data_source: str = Field(default="seed_fallback", description="통합 데이터 출처")
    candidates: list[DestinationCardCandidate] = Field(
        default_factory=list,
        description="서로 다른 랜덤 여행지 후보 카드 목록 (기본 3장)",
    )
