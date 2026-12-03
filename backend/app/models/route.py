import re
from typing import Literal
from pydantic import BaseModel, Field, field_validator

_HHMM_PATTERN = re.compile(r"^([01]\d|2[0-3]):([0-5]\d)$")
MIN_START_TIME_MINUTES = 8 * 60   # 08:00
MAX_START_TIME_MINUTES = 18 * 60  # 18:00

PlaceCategory = Literal["attraction", "cafe", "restaurant"]
MealSlot = Literal["lunch", "dinner", "both"]
WalkDifficulty = Literal["easy", "moderate", "hill"]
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
    parking_note: str = Field(
        default="인근 공영주차장 이용",
        description="주차 접근성 및 진입 제약 상세 안내",
    )
    walk_difficulty: WalkDifficulty = Field(
        default="easy",
        description="도보 접근 난이도 (easy: 평지, moderate: 완만한 골목, hill: 언덕·계단)",
    )
    operating_hours: str = Field(
        default="10:00-21:00",
        description="대표 영업시간 (HH:MM-HH:MM)",
    )
    closed_days: list[str] = Field(
        default_factory=list,
        description="정기 휴무 요일 목록 (예: ['월'])",
    )
    break_time: str | None = Field(
        default=None,
        description="브레이크 타임 (예: 15:00-17:00)",
    )
    is_large_venue: bool = Field(
        default=False,
        description="공원·대형 장소 여부 (true면 GPS 허용 반경 250m, false면 150m)",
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
    mission_prompts: list[str] = Field(
        default_factory=list,
        description="장소별 개성 있는 현장 사진 미션 문구 풀",
    )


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
    recommended_mission: str | None = Field(
        default=None,
        description="해당 스팟에 추천 배정된 개성 있는 사진 미션 문구",
    )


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
    start_time: str = Field(
        default="10:00",
        description="1일차 일정 시작 시각 (HH:MM, 허용 범위 08:00~18:00)",
    )
    variation_seed: int | None = Field(
        default=None,
        ge=0,
        description="동선 다양성 시드 (같은 조건에서 다른 시드를 넣으면 새로운 장소·미션 조합 생성)",
    )
    exclude_place_ids: list[str] = Field(
        default_factory=list,
        description="이번 추천에서 가급적 제외할 장소 ID 목록",
    )

    @field_validator("start_time")
    @classmethod
    def validate_start_time(cls, value: str) -> str:
        cleaned = value.strip()
        match = _HHMM_PATTERN.match(cleaned)
        if not match:
            raise ValueError("start_time은 HH:MM 형식이어야 합니다 (예: 10:00, 14:30).")
        total_minutes = int(match.group(1)) * 60 + int(match.group(2))
        if not (MIN_START_TIME_MINUTES <= total_minutes <= MAX_START_TIME_MINUTES):
            raise ValueError("start_time은 08:00부터 18:00 사이로 지정해 주세요.")
        return cleaned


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
    start_time: str = Field(default="10:00", description="해당 일차 시작 시각 (HH:MM)")

    @field_validator("start_time")
    @classmethod
    def validate_swap_start_time(cls, value: str) -> str:
        cleaned = value.strip()
        if not _HHMM_PATTERN.match(cleaned):
            raise ValueError("start_time은 HH:MM 형식이어야 합니다 (예: 10:00).")
        return cleaned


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
