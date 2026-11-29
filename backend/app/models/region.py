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


class RegionListResponse(BaseModel):
    count: int = Field(..., description="반환된 권역 수")
    regions: list[Region] = Field(..., description="서울 파일럿 5개 권역 목록")
