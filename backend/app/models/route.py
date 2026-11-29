from typing import Literal
from pydantic import BaseModel, Field

PlaceCategory = Literal["attraction", "cafe", "restaurant"]
MealSlot = Literal["lunch", "dinner", "both"]
TransportMode = Literal["car", "publicTransit", "walking"]
SegmentTravelMode = Literal["none", "walk", "transit", "car"]
TripDuration = Literal[
    "dayTrip",
    "oneNightTwoDays",
    "twoNightsThreeDays",
    "fourNightsFiveDays",
]
PartySize = Literal["solo", "duo", "smallGroup", "largeGroup"]


class Place(BaseModel):
    id: str = Field(..., description="장소 고유 슬러그 ID")
    region_slug: str = Field(..., description="소속 권역 슬러그")
    cluster: str = Field(..., description="도보 생활권 마이크로 클러스터 구역")
    parking_walk_min: int | None = Field(
        default=None,
        ge=0,
        le=30,
        description="주차 접근성(분): 자체 주차장=0, 인근 주차장 도보 분 수, 주차 불가=null",
    )
    name: str = Field(..., description="장소명")
    category: PlaceCategory = Field(..., description="장소 카테고리 (attraction/cafe/restaurant)")
    meal_slot: MealSlot | None = Field(
        default=None,
        description="식당인 경우 적합한 식사 시간대 (lunch/dinner/both)",
    )
    lat: float = Field(..., description="위도")
    lng: float = Field(..., description="경도")
    stay_minutes: int = Field(..., ge=15, le=240, description="예상 체류시간(분)")
    signature: str = Field(..., description="대표 메뉴 또는 핵심 특징")
    description: str = Field(..., description="장소 한 줄 소개")
    tags: list[str] = Field(default_factory=list, description="동행·테마 매칭 태그")


class CoordinatePoint(BaseModel):
    lat: float
    lng: float


class RouteStop(BaseModel):
    order: int = Field(..., ge=1, description="해당 일차 방문 순서 (1부터 시작)")
    place: Place
    arrival_time: str = Field(..., description="예상 도착 시각 (HH:MM)")
    departure_time: str = Field(..., description="예상 출발 시각 (HH:MM)")
    travel_minutes_from_prev: int = Field(default=0, ge=0, description="직전 장소에서의 이동 시간(분)")
    distance_km_from_prev: float = Field(default=0.0, ge=0.0, description="직전 장소에서의 이동 거리(km)")
    travel_mode_from_prev: SegmentTravelMode = Field(
        default="none",
        description="직전 장소에서의 실제 이동 방식 (none/walk/transit/car)",
    )
    slot_label: str = Field(..., description="일정 시간대 역할 라벨 (예: 점심 식사, 카페 휴식)")


class DayRoute(BaseModel):
    day_number: int = Field(..., ge=1, description="여행 일차 (1부터 시작)")
    day_title: str = Field(..., description="일차 표시 제목 (예: 1일차 · 서촌·부암동)")
    region_slug: str = Field(..., description="해당 일차 권역 슬러그")
    region_name: str = Field(..., description="해당 일차 권역명")
    total_distance_km: float = Field(..., ge=0.0)
    total_travel_minutes: int = Field(..., ge=0)
    total_stay_minutes: int = Field(..., ge=0)
    transit_hop_count: int = Field(default=0, ge=0, description="해당 일차 대중교통 이동 횟수")
    solver_status: str
    stops: list[RouteStop]
    route_polyline: list[CoordinatePoint]


class RouteRecommendRequest(BaseModel):
    region_slug: str = Field(default="seochon-buamdong", description="1일차 시작 권역 슬러그")
    transport: TransportMode = Field(default="walking", description="이동수단")
    duration: TripDuration = Field(default="dayTrip", description="여행 기간")
    party_size: PartySize = Field(default="duo", description="여행 인원")
    relationship: str = Field(default="coupleDate", description="동행 관계")
    start_time: str = Field(default="10:00", description="일정 시작 시각 (HH:MM)")


class RouteRecommendResponse(BaseModel):
    region_slug: str
    region_name: str
    transport: TransportMode
    duration: TripDuration
    party_size: PartySize
    relationship: str
    total_days: int = Field(..., ge=1)
    total_distance_km: float
    total_travel_minutes: int
    total_stay_minutes: int
    solver_status: str
    note: str | None = None
    days: list[DayRoute]


class RouteSwapRequest(BaseModel):
    day_number: int = Field(default=1, ge=1, description="교체 대상 일차 (1부터 시작)")
    region_slug: str = Field(default="seochon-buamdong", description="해당 일차 권역 슬러그")
    transport: TransportMode = Field(default="walking")
    duration: TripDuration = Field(default="dayTrip")
    party_size: PartySize = Field(default="duo")
    relationship: str = Field(default="coupleDate")
    current_place_ids: list[str] = Field(..., min_length=1, description="해당 일차의 순서별 장소 ID 목록")
    target_index: int = Field(..., ge=0, description="교체할 장소의 0-based 인덱스")
    excluded_place_ids: list[str] = Field(
        default_factory=list,
        description="이미 제외했거나 추천에서 빼고 싶은 장소 ID 목록",
    )
    start_time: str = Field(default="10:00")


class SwapCandidate(BaseModel):
    place: Place
    detour_km: float = Field(..., description="기존 동선 대비 거리 변화량(km, 음수면 더 짧아짐)")
    reason: str = Field(..., description="대체 추천 이유")


class RouteSwapResponse(BaseModel):
    day_number: int
    replaced_place_id: str
    replacement: Place
    candidates: list[SwapCandidate]
    updated_day: DayRoute
