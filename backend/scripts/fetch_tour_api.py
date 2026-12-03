#!/usr/bin/env python3
"""한국관광공사 TourAPI 4.0 기반 여행지 수집·정제 및 Gemini 사진 미션 사전 적재(ETL) 파이프라인.

핵심 설계 및 법적·정책적 원칙:
- 외부 블로그 스크랩이나 포털 크롤링을 절대 사용하지 않으며, 공공데이터포털 TourAPI 4.0 공식 REST API만 호출합니다.
- 앱 요청 시 실시간 호출하지 않고, 본 독립 실행형 ETL 스크립트를 통해 정제된 장소 메타데이터와
  Gemini 3.5 Flash-Lite로 1회 사전 생성한 사진 미션을 Supabase PostgreSQL(`public.places`)에 upsert 합니다.
- 정제 결과는 `app.models.route.Place`, `seed_places_seoul.py`, `route_optimizer.py` 스키마와 100% 호환됩니다.

필수/선택 환경 변수 (`backend/.env` 또는 셸 환경 변수):
- TOUR_API_KEY: 공공데이터포털 TourAPI 4.0 인증키 (Encoding/Decoding 키 모두 자동 처리)
- GEMINI_API_KEY: Google Gemini API 키 (`gemini-3.5-flash-lite` 사진 미션 사전 생성용)
- SUPABASE_URL: Supabase 프로젝트 URL (예: https://<project-id>.supabase.co)
- SUPABASE_SERVICE_ROLE_KEY: Supabase 서비스 롤 키 (미설정 시 SUPABASE_ANON_KEY 폴백)

실행 예시:
    # 1. API 키 없이 내장 TourAPI 4.0 표준 샘플 JSON으로 파이프라인·정제·적재 검증 (--dry-run)
    cd backend
    .venv/bin/python scripts/fetch_tour_api.py --dry-run

    # 2. 서울 전역(areaCode=1) 관광지·문화시설·음식점/카페 각 타입별 최대 100건 대량 수집 (기존 적재 스킵)
    .venv/bin/python scripts/fetch_tour_api.py --area-code 1 --content-types 12,14,39 --limit-per-type 100 --skip-existing

    # 3. 경기도 전 지역(areaCode=31) 대량 수집 (기존 적재 스킵 기본 활성화)
    .venv/bin/python scripts/fetch_tour_api.py --area-code 31 --content-types 12,14,39 --limit-per-type 100

    # 4. 특정 시군구만 지정 수집 (예: 경기 수원시 areaCode=31, sigunguCode=13)
    .venv/bin/python scripts/fetch_tour_api.py --area-code 31 --sigungu-code 13 --limit-per-type 30

    # 5. 서울 + 경기 전역 일괄 수집 후 결과 JSON 로컬 백업 병행
    .venv/bin/python scripts/fetch_tour_api.py --area-code 1,31 --limit-per-type 100 --output-json /tmp/places_preview.json

    # 6. 서울 관광지(12)·문화시설(14)·레포츠/체험(28)만 대표이미지 필수 정렬(Q)로 집중 보강
    .venv/bin/python scripts/fetch_tour_api.py --area-code 1 --content-types 12,14,28 --arrange Q --limit-per-type 40 --skip-existing
"""

from __future__ import annotations

import argparse
import html
import json
import logging
import math
import os
import re
import sys
import time
import urllib.parse
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable

import httpx
from dotenv import load_dotenv
from pydantic import BaseModel, Field

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.core.config import get_settings  # noqa: E402
from app.models.route import (  # noqa: E402
    MealSlot,
    Place,
    PlaceCategory,
    WalkDifficulty,
)
from app.services.mission_verifier import LARGE_VENUE_KEYWORDS  # noqa: E402
from app.services.route_optimizer import haversine_km  # noqa: E402

logger = logging.getLogger("travel_mission.tour_etl")

# =============================================================================
# TourAPI 4.0 상수 및 권역/시군구 매핑
# =============================================================================
DEFAULT_TOUR_API_BASE_URL = "https://apis.data.go.kr/B551011/KorService2"
DEFAULT_MOBILE_OS = "ETC"
DEFAULT_MOBILE_APP = "TravelMission"
DEFAULT_CONTENT_TYPES: tuple[str, ...] = ("12", "14", "39")
DEFAULT_ARRANGE = "Q"
VALID_ARRANGE_OPTIONS: tuple[str, ...] = ("A", "C", "D", "O", "Q", "R")
DEFAULT_MAX_PAGES = 5


def mask_service_key(text: str) -> str:
    """URL 및 에러 문자열 내 serviceKey 쿼리 파라미터 값을 '***'로 마스킹합니다."""
    return re.sub(
        r"(serviceKey=)[^&\s'\"}\]>]+",
        r"\1***",
        str(text),
        flags=re.IGNORECASE,
    )


class ServiceKeyMaskingFilter(logging.Filter):
    """httpx 등 외부 로거가 출력하는 URL(httpx.URL 포함) 내 serviceKey 값까지 '***'로 마스킹하는 로그 필터."""

    @staticmethod
    def _mask_arg(arg: Any) -> Any:
        if isinstance(arg, (int, float, bool)) or arg is None:
            return arg
        text = str(arg)
        if "servicekey=" in text.lower():
            return mask_service_key(text)
        return arg

    def filter(self, record: logging.LogRecord) -> bool:
        if isinstance(record.msg, str):
            record.msg = mask_service_key(record.msg)
        if record.args:
            if isinstance(record.args, tuple):
                record.args = tuple(self._mask_arg(arg) for arg in record.args)
            elif isinstance(record.args, dict):
                record.args = {k: self._mask_arg(v) for k, v in record.args.items()}
        return True

# 대한민국 위경도 유효 범위 (이상치·좌표 반전 필터링)
KR_LAT_MIN, KR_LAT_MAX = 33.0, 38.7
KR_LNG_MIN, KR_LNG_MAX = 124.5, 132.0

# 권역별 느슨한 지오펜싱 유효 범위 (명백한 타 지역 오매핑 좌표 필터링)
AREA_BBOX: dict[str, tuple[float, float, float, float]] = {
    "1": (37.40, 37.72, 126.75, 127.20),   # 서울특별시
    "2": (37.00, 37.90, 124.50, 126.85),   # 인천광역시
    "31": (36.85, 38.35, 126.35, 127.90),  # 경기도
}

AREA_SLUG_MAP: dict[str, str] = {
    "1": "seoul",
    "2": "incheon",
    "31": "gyeonggi",
}

SIGUNGU_SLUG_MAP: dict[str, dict[str, str]] = {
    "1": {
        "1": "gangnam",
        "2": "gangdong",
        "3": "gangbuk",
        "4": "gangseo",
        "5": "gwanak",
        "6": "gwangjin",
        "7": "guro",
        "8": "geumcheon",
        "9": "nowon",
        "10": "dobong",
        "11": "dongdaemun",
        "12": "dongjak",
        "13": "mapo",
        "14": "seodaemun",
        "15": "seocho",
        "16": "seongdong",
        "17": "seongbuk",
        "18": "songpa",
        "19": "yangcheon",
        "20": "yeongdeungpo",
        "21": "yongsan",
        "22": "eunpyeong",
        "23": "jongno",
        "24": "jung",
        "25": "jungnang",
    },
    "2": {
        "1": "ganghwa",
        "2": "gyeyang",
        "3": "michuhol",
        "4": "namdong",
        "5": "dong",
        "6": "bupyeong",
        "7": "seo",
        "8": "yeonsu",
        "9": "ongjin",
        "10": "jung",
    },
    "31": {
        "1": "gapyeong",
        "2": "goyang",
        "3": "gwacheon",
        "4": "gwangmyeong",
        "5": "gwangju",
        "6": "guri",
        "7": "gunpo",
        "8": "gimpo",
        "9": "namyangju",
        "10": "dongducheon",
        "11": "bucheon",
        "12": "seongnam",
        "13": "suwon",
        "14": "siheung",
        "15": "ansan",
        "16": "anseong",
        "17": "anyang",
        "18": "yangju",
        "19": "yangpyeong",
        "20": "yeoju",
        "21": "yeoncheon",
        "22": "osan",
        "23": "yongin",
        "24": "uiwang",
        "25": "uijeongbu",
        "26": "icheon",
        "27": "paju",
        "28": "pyeongtaek",
        "29": "pocheon",
        "30": "hanam",
        "31": "hwaseong",
    },
}

# 프리셋별 (areaCode, sigunguCode) 수집 타깃 목록
COLLECTION_PRESETS: dict[str, list[tuple[str, str | None]]] = {
    # 서울 5개 핵심 파일럿 권역 소속 자치구
    "seoul-pilot": [
        ("1", "23"),  # 종로구 (서촌·부암동, 익선동)
        ("1", "16"),  # 성동구 (성수·서울숲)
        ("1", "13"),  # 마포구 (연남·망원)
        ("1", "18"),  # 송파구 (잠실·송리단길)
        ("1", "24"),  # 중구 (을지로)
    ],
    # 서울 + 인천·경기 수도권 주요 관광 권역
    "capital": [
        ("1", "23"),   # 서울 종로구
        ("1", "16"),   # 서울 성동구
        ("1", "13"),   # 서울 마포구
        ("1", "18"),   # 서울 송파구
        ("1", "24"),   # 서울 중구
        ("2", "10"),   # 인천 중구 (개항장·차이나타운·월미도)
        ("2", "8"),    # 인천 연수구 (송도 센트럴파크)
        ("31", "13"),  # 경기 수원시 (화성행궁·행리단길)
        ("31", "27"),  # 경기 파주시 (헤이리·출판도시)
        ("31", "1"),   # 경기 가평군 (자라섬·아침고요수목원)
    ],
    "seoul": [("1", None)],
    "incheon": [("2", "10"), ("2", "8"), ("2", "1")],
    "gyeonggi": [("31", None)],
    "seoul-gyeonggi": [("1", None), ("31", None)],
}

# 서울 5개 파일럿 권역 매핑 앵커 (주소 키워드 + 중심 좌표 + 기존 마이크로 클러스터 중심)
PILOT_REGION_SPECS: list[dict[str, Any]] = [
    {
        "slug": "seochon-buamdong",
        "center": (37.5818, 126.9707),
        "radius_km": 2.2,
        "keywords": ("서촌", "부암동", "체부동", "통인동", "통의동", "효자동", "옥인동", "사직동", "청운동", "누하동", "창성동", "경복궁"),
        "clusters": {
            "seochon-south": (37.5778, 126.9718),
            "seochon-north": (37.5813, 126.9660),
            "buam-hill": (37.5922, 126.9655),
        },
    },
    {
        "slug": "seongsu-seoulforest",
        "center": (37.5446, 127.0442),
        "radius_km": 2.0,
        "keywords": ("성수동", "성수", "서울숲", "연무장", "뚝섬"),
        "clusters": {
            "seoulforest-atelier": (37.5448, 127.0415),
            "seongsu-yeonmujang": (37.5439, 127.0552),
        },
    },
    {
        "slug": "yeonnam-mangwon",
        "center": (37.5597, 126.9154),
        "radius_km": 2.2,
        "keywords": ("연남동", "연남", "망원동", "망원", "경의선숲길", "동진시장", "망리단길"),
        "clusters": {
            "yeonnam-park": (37.5620, 126.9248),
            "mangwon-hub": (37.5562, 126.9045),
        },
    },
    {
        "slug": "jamsil-songridangil",
        "center": (37.5096, 127.1086),
        "radius_km": 2.4,
        "keywords": ("잠실", "송리단길", "석촌호수", "석촌동", "송파동", "방이동", "올림픽공원"),
        "clusters": {
            "seokchon-lake": (37.5105, 127.1045),
            "songridan-bangi": (37.5092, 127.1108),
        },
    },
    {
        "slug": "ikseon-euljiro",
        "center": (37.5701, 126.9910),
        "radius_km": 1.8,
        "keywords": ("익선동", "을지로", "낙원동", "종로3가", "세운상가", "인사동", "종묘"),
        "clusters": {
            "ikseon-hanok": (37.5740, 126.9898),
            "euljiro-hip": (37.5665, 126.9922),
        },
    },
]

CAFE_CAT3_CODES: frozenset[str] = frozenset({"A05020900"})
CAFE_KEYWORDS: tuple[str, ...] = (
    "카페",
    "커피",
    "로스터리",
    "베이커리",
    "디저트",
    "찻집",
    "전통차",
    "티하우스",
    "브런치",
    "에스프레소",
    "제과",
    "케이크",
    "빵집",
    "cafe",
    "coffee",
    "bakery",
    "roastery",
    "dessert",
)

HILL_KEYWORDS: tuple[str, ...] = (
    "부암동",
    "언덕",
    "인왕산",
    "북악산",
    "남산",
    "성곽",
    "전망대",
    "등산",
    "산책로",
    "케이블카",
    "오르막",
    "계단길",
)
MODERATE_WALK_KEYWORDS: tuple[str, ...] = (
    "계곡",
    "골목",
    "성곽길",
    "수목원",
    "산성",
    "행궁",
    "성길",
    "둘레길",
)

EXTRA_LARGE_VENUE_KEYWORDS: tuple[str, ...] = (
    *LARGE_VENUE_KEYWORDS,
    "궁",
    "박물관",
    "수목원",
    "유원지",
    "랜드",
    "테마파크",
    "미술관",
    "차이나타운",
    "행궁",
    "마을",
    "해수욕장",
)

WEEKDAY_ORDER: tuple[str, ...] = ("월", "화", "수", "목", "금", "토", "일")
DEFAULT_OPERATING_HOURS: dict[PlaceCategory, str] = {
    "attraction": "09:00-18:00",
    "cafe": "10:00-21:00",
    "restaurant": "11:00-21:00",
}

DEFAULT_STAY_MINUTES: dict[PlaceCategory, int] = {
    "attraction": 60,
    "cafe": 50,
    "restaurant": 60,
}


# =============================================================================
# 예외 및 데이터 모델
# =============================================================================
class TourAPIError(RuntimeError):
    """TourAPI 4.0 요청 또는 응답 파싱 오류."""


class SupabaseUpsertError(RuntimeError):
    """Supabase PostgREST 조회/적재 오류."""


class PlaceMissionsItem(BaseModel):
    """Gemini 구조화 출력 단건 모델."""

    place_id: str = Field(..., description="장소 고유 ID")
    mission_prompts: list[str] = Field(
        ...,
        min_length=2,
        max_length=3,
        description="현장에서 인증하기 좋은 재치 있는 한국어 사진 미션 2~3개",
    )


class MissionBatchResponse(BaseModel):
    """Gemini 3.5 Flash-Lite 배치 사진 미션 생성 응답 스키마."""

    items: list[PlaceMissionsItem] = Field(default_factory=list)


@dataclass
class RawTourPlace:
    """TourAPI 4.0 (areaBasedList2 + detailCommon2 + detailIntro2) 병합 원천 레코드."""

    content_id: str
    content_type_id: str
    title: str
    area_code: str
    sigungu_code: str
    lat: float
    lng: float
    addr1: str = ""
    addr2: str = ""
    cat1: str = ""
    cat2: str = ""
    cat3: str = ""
    first_image: str = ""
    first_image2: str = ""
    overview: str = ""
    raw_operating_hours: str = ""
    raw_closed_days: str = ""
    raw_parking: str = ""
    first_menu: str = ""
    treat_menu: str = ""
    use_fee: str = ""


@dataclass
class IngestedPlace:
    """`app.models.route.Place` 호환 모델 + Supabase `public.places` 적재 메타데이터."""

    place: Place
    tour_content_id: str
    tour_content_type_id: str
    area_code: str
    sigungu_code: str
    address: str
    image_url: str | None
    raw_operating_hours: str | None
    raw_closed_days: str | None
    raw_parking: str | None
    source: str = "tour_api_4.0"

    def to_supabase_row(self) -> dict[str, Any]:
        """Supabase `public.places` 테이블 upsert용 딕셔너리를 반환합니다."""
        p = self.place
        return {
            "id": p.id,
            "tour_content_id": self.tour_content_id,
            "tour_content_type_id": self.tour_content_type_id,
            "source": self.source,
            "area_code": self.area_code or None,
            "sigungu_code": self.sigungu_code or None,
            "region_slug": p.region_slug,
            "cluster": p.cluster,
            "name": p.name,
            "category": p.category,
            "meal_slot": p.meal_slot,
            "lat": p.lat,
            "lng": p.lng,
            "address": self.address,
            "image_url": self.image_url,
            "stay_minutes": p.stay_minutes,
            "parking_walk_min": p.parking_walk_min,
            "parking_note": p.parking_note,
            "walk_difficulty": p.walk_difficulty,
            "operating_hours": p.operating_hours,
            "closed_days": list(p.closed_days),
            "break_time": p.break_time,
            "is_large_venue": p.is_large_venue,
            "signature": p.signature,
            "description": p.description,
            "tags": list(p.tags),
            "mission_prompts": list(p.mission_prompts),
            "raw_operating_hours": self.raw_operating_hours,
            "raw_closed_days": self.raw_closed_days,
            "raw_parking": self.raw_parking,
        }


@dataclass
class PipelineSummary:
    """ETL 파이프라인 1회 실행 요약 리포트."""

    dry_run: bool
    raw_fetched: int = 0
    skipped_existing_count: int = 0
    filtered_missing_image: int = 0
    filtered_invalid_coords: int = 0
    deduplicated_count: int = 0
    filtered_other: int = 0
    mapped_count: int = 0
    missions_generated: int = 0
    missions_skipped: int = 0
    missions_fallback: int = 0
    upserted_count: int = 0
    failed_count: int = 0
    places: list[IngestedPlace] = field(default_factory=list)

    @property
    def filtered_excluded_count(self) -> int:
        """이미지 누락, 좌표 이상치, 중복 제거, 기타 필터로 제외된 총 건수."""
        return (
            self.filtered_missing_image
            + self.filtered_invalid_coords
            + self.deduplicated_count
            + self.filtered_other
        )


# =============================================================================
# 정제·검증·스키마 매핑 유틸리티 (순수 함수)
# =============================================================================
def normalize_service_key(raw_key: str) -> str:
    """공공데이터포털 인증키의 Encoding/Decoding 형태를 모두 안전하게 정규화합니다."""
    cleaned = raw_key.strip()
    if not cleaned:
        return ""
    # 이미 URL 인코딩된 키(%2B, %2F, %3D 등)는 한 번 디코딩해 httpx 이중 인코딩 방지
    return urllib.parse.unquote(cleaned)


def strip_html_text(raw: str | None) -> str:
    """TourAPI 응답 문자열 내 HTML 태그(<br> 등)와 엔티티를 제거하고 공백을 정규화합니다."""
    if not raw:
        return ""
    text = str(raw)
    text = re.sub(r"<\s*br\s*/?\s*>", ", ", text, flags=re.IGNORECASE)
    text = re.sub(r"<[^>]+>", " ", text)
    text = html.unescape(text)
    text = re.sub(r"\s+", " ", text).strip()
    text = re.sub(r"(,\s*){2,}", ", ", text)
    return text.strip(" ,")


def normalize_image_url(url: str | None) -> str | None:
    """대표 이미지 URL을 https로 정규화하고 빈 값은 None으로 반환합니다."""
    cleaned = (url or "").strip()
    if not cleaned:
        return None
    if cleaned.startswith("http://"):
        cleaned = "https://" + cleaned[len("http://"):]
    if not cleaned.startswith("https://"):
        return None
    return cleaned


def extract_tour_items(payload: dict[str, Any]) -> list[dict[str, Any]]:
    """TourAPI 4.0 표준 JSON 응답에서 item 리스트를 안전하게 추출합니다.

    TourAPI 특유의 엣지 케이스(`items == ""`, `item`이 단일 dict인 경우, 비정상 resultCode)를 처리합니다.
    """
    if not isinstance(payload, dict):
        raise TourAPIError("TourAPI 응답 형식이 JSON 객체가 아닙니다.")

    response = payload.get("response")
    if not isinstance(response, dict):
        # 일부 인증키 오류는 {"cmmMsgHeader": ...} 형태로 내려옴
        err_header = payload.get("cmmMsgHeader")
        if isinstance(err_header, dict):
            msg = err_header.get("returnAuthMsg") or err_header.get("errMsg") or "인증 오류"
            raise TourAPIError(f"TourAPI 인증/요청 오류: {msg}")
        raise TourAPIError("TourAPI 응답에 'response' 필드가 없습니다.")

    header = response.get("header") or {}
    result_code = str(header.get("resultCode", "")).strip()
    result_msg = str(header.get("resultMsg", "")).strip()
    if result_code and result_code != "0000":
        raise TourAPIError(f"TourAPI 오류 응답 ({result_code}): {result_msg}")

    body = response.get("body")
    if not isinstance(body, dict):
        return []

    items_wrapper = body.get("items")
    if not items_wrapper or isinstance(items_wrapper, str):
        return []
    if not isinstance(items_wrapper, dict):
        return []

    raw_items = items_wrapper.get("item")
    if not raw_items:
        return []
    if isinstance(raw_items, dict):
        return [raw_items]
    if isinstance(raw_items, list):
        return [item for item in raw_items if isinstance(item, dict)]
    return []


def parse_and_validate_coordinates(
    mapy: Any,
    mapx: Any,
    *,
    area_code: str | None = None,
) -> tuple[float, float] | None:
    """TourAPI 좌표(`mapy`=위도, `mapx`=경도)를 파싱하고 누락·이상치를 필터링합니다."""
    if mapy is None or mapx is None:
        return None
    lat_str = str(mapy).strip()
    lng_str = str(mapx).strip()
    if not lat_str or not lng_str:
        return None

    try:
        lat = float(lat_str)
        lng = float(lng_str)
    except ValueError:
        return None

    if not (math.isfinite(lat) and math.isfinite(lng)):
        return None
    if lat == 0.0 or lng == 0.0:
        return None
    if not (KR_LAT_MIN <= lat <= KR_LAT_MAX and KR_LNG_MIN <= lng <= KR_LNG_MAX):
        return None

    if area_code and area_code in AREA_BBOX:
        min_lat, max_lat, min_lng, max_lng = AREA_BBOX[area_code]
        if not (min_lat <= lat <= max_lat and min_lng <= lng <= max_lng):
            return None

    return round(lat, 6), round(lng, 6)


def classify_category(
    content_type_id: str,
    title: str,
    *,
    cat3: str = "",
    overview: str = "",
    first_menu: str = "",
) -> PlaceCategory:
    """TourAPI contentTypeId(12/14/28/39) 및 소분류/키워드를 앱 카테고리(attraction/cafe/restaurant)로 매핑합니다."""
    ctype = str(content_type_id).strip()
    if ctype in {"12", "14", "28"}:
        return "attraction"

    if ctype == "39":
        if cat3.strip().upper() in CAFE_CAT3_CODES:
            return "cafe"
        combined = f"{title} {first_menu} {overview}".lower()
        if any(kw in combined for kw in CAFE_KEYWORDS):
            return "cafe"
        return "restaurant"

    return "attraction"


def _normalize_hhmm(hour_str: str, minute_str: str) -> str | None:
    try:
        hour = int(hour_str)
        minute = int(minute_str)
    except ValueError:
        return None
    if minute < 0 or minute > 59:
        return None
    if hour == 24 and minute == 0:
        return "24:00"
    if 0 <= hour <= 23:
        return f"{hour:02d}:{minute:02d}"
    return None


def _extract_time_range(text: str) -> str | None:
    """문자열에서 첫 번째 영업시간 구간을 'HH:MM-HH:MM' 형식으로 추출합니다."""
    colon_match = re.search(
        r"(\d{1,2})\s*:\s*(\d{2})\s*[~\-–—]\s*(\d{1,2})\s*:\s*(\d{2})",
        text,
    )
    if colon_match:
        start = _normalize_hhmm(colon_match.group(1), colon_match.group(2))
        end = _normalize_hhmm(colon_match.group(3), colon_match.group(4))
        if start and end:
            return f"{start}-{end}"

    korean_match = re.search(
        r"(\d{1,2})\s*시(?:\s*(\d{1,2})\s*분?)?\s*[~\-–—]\s*(\d{1,2})\s*시(?:\s*(\d{1,2})\s*분?)?",
        text,
    )
    if korean_match:
        start = _normalize_hhmm(korean_match.group(1), korean_match.group(2) or "00")
        end = _normalize_hhmm(korean_match.group(3), korean_match.group(4) or "00")
        if start and end:
            return f"{start}-{end}"

    return None


def parse_operating_hours(
    raw_hours: str | None,
    category: PlaceCategory,
) -> tuple[str, str | None]:
    """TourAPI 이용시간/영업시간 문자열에서 ('HH:MM-HH:MM', break_time)을 추출합니다."""
    cleaned = strip_html_text(raw_hours)
    if not cleaned:
        return DEFAULT_OPERATING_HOURS[category], None

    # 브레이크타임 먼저 분리 추출
    break_time: str | None = None
    break_match = re.search(
        r"(?:브레이크\s*타임|break\s*time|휴게\s*시간|준비\s*시간)[^0-9]{0,12}"
        r"(\d{1,2}\s*:\s*\d{2}\s*[~\-–—]\s*\d{1,2}\s*:\s*\d{2})",
        cleaned,
        flags=re.IGNORECASE,
    )
    cleaned_without_break = cleaned
    if break_match:
        break_time = _extract_time_range(break_match.group(1))
        cleaned_without_break = cleaned[: break_match.start()] + " " + cleaned[break_match.end() :]

    if re.search(r"24\s*시간|상시\s*개방|상시\s*이용|연중\s*개방", cleaned_without_break):
        return "00:00-24:00", break_time

    extracted = _extract_time_range(cleaned_without_break)
    if extracted:
        return extracted, break_time

    return DEFAULT_OPERATING_HOURS[category], break_time


def parse_closed_days(raw_restdate: str | None) -> list[str]:
    """TourAPI 휴무일 문자열에서 정기 휴무 요일 목록(예: ['월', '화'])을 추출합니다."""
    cleaned = strip_html_text(raw_restdate)
    if not cleaned:
        return []

    if re.search(r"연중\s*무휴|무휴|휴무\s*없음|^없음$", cleaned) and not re.search(
        r"[월화수목금토일]\s*요일", cleaned
    ):
        return []

    found: set[str] = set()

    # 패턴 1: "화요일", "월, 화요일", "월·화요일" 등 명시적 요일 표현 우선 추출
    remaining = cleaned
    for match in re.finditer(
        r"((?:[월화수목금토일]\s*[,·/및]\s*)*[월화수목금토일])\s*요일",
        cleaned,
    ):
        for ch in match.group(1):
            if ch in WEEKDAY_ORDER:
                found.add(ch)
    remaining = re.sub(
        r"((?:[월화수목금토일]\s*[,·/및]\s*)*[월화수목금토일])\s*요일",
        " ",
        remaining,
    )

    # 날짜("1월 1일") 및 "공휴일/휴일/평일/매일/기념일/당일"의 "일" 오탐 방지
    remaining = re.sub(r"\d+\s*[월일]", " ", remaining)
    remaining = re.sub(r"(?:공휴일|법정휴일|휴일|평일|매일|기념일|당일|다음날|전날|명절)", " ", remaining)

    # 패턴 2: "매주 월, 화", "정기휴무: 월·화" 형태
    for match in re.finditer(
        r"(?:매주|정기\s*휴무)\s*[:\-]?\s*([월화수목금토일](?:\s*[,·/및]\s*[월화수목금토일])*)(?![가-힣0-9])",
        remaining,
    ):
        for ch in match.group(1):
            if ch in WEEKDAY_ORDER:
                found.add(ch)

    # 패턴 3: "월/화 휴무", "월, 화 휴무" 형태
    for match in re.finditer(
        r"(?<![가-힣0-9])([월화수목금토일](?:\s*[,·/]\s*[월화수목금토일])*)\s*휴무",
        remaining,
    ):
        for ch in match.group(1):
            if ch in WEEKDAY_ORDER:
                found.add(ch)

    return [day for day in WEEKDAY_ORDER if day in found]


def parse_parking_info(raw_parking: str | None) -> tuple[int | None, str]:
    """TourAPI 주차 안내 문자열을 (parking_walk_min, parking_note)로 정제합니다."""
    cleaned = strip_html_text(raw_parking)
    if not cleaned:
        return None, "주차 정보 현장 확인 필요"

    note = cleaned[:140]

    walk_match = re.search(r"도보\s*(\d{1,2})\s*분", cleaned)
    if walk_match:
        walk_min = max(1, min(30, int(walk_match.group(1))))
        return walk_min, note

    has_nearby = bool(re.search(r"인근|주변|공영\s*주차|민영\s*주차", cleaned))
    has_negative = bool(re.search(r"주차\s*불가|불가|불가능|주차장\s*없음|^없음$|없음|미제공|주차\s*안\s*됨", cleaned))
    has_own_lot = bool(
        re.search(
            r"자체\s*주차|전용\s*주차|지하\s*주차|옥외\s*주차|노외\s*주차|주차장\s*보유|보유|"
            r"발렛|무료\s*주차|유료\s*주차|\d+\s*대|주차\s*가능|있음|가능",
            cleaned,
        )
    )

    if has_negative and not has_nearby:
        return None, note

    if has_nearby and not re.search(r"자체\s*주차|전용\s*주차|지하\s*주차|보유", cleaned):
        return 3, note

    if has_own_lot and not has_negative:
        return 0, note

    return None, note


def resolve_region_and_cluster(
    *,
    lat: float,
    lng: float,
    area_code: str,
    sigungu_code: str,
    title: str,
    address: str,
) -> tuple[str, str]:
    """좌표·주소·행정구역 코드로 `region_slug`와 도보 생활권 `cluster`를 결정합니다.

    서울 5개 파일럿 권역에 속하면 기존 `seed_places_seoul.py`와 동일한 `region_slug`와 `cluster`에 매핑합니다.
    그 외 수도권 권역은 `{area}-{sigungu}` 슬러그와 약 300m 공간 격자 클러스터를 부여합니다.
    """
    searchable = f"{title} {address}"

    # 1. 서울 권역이면 5개 핵심 파일럿 권역 우선 매칭 (주소 키워드 -> 중심 거리 순)
    if area_code == "1" or "서울" in address:
        matched_spec: dict[str, Any] | None = None
        for spec in PILOT_REGION_SPECS:
            if any(kw in searchable for kw in spec["keywords"]):
                matched_spec = spec
                break

        if matched_spec is None:
            best_dist = float("inf")
            for spec in PILOT_REGION_SPECS:
                c_lat, c_lng = spec["center"]
                dist = haversine_km(lat, lng, c_lat, c_lng)
                if dist <= spec["radius_km"] and dist < best_dist:
                    best_dist = dist
                    matched_spec = spec

        if matched_spec is not None:
            clusters: dict[str, tuple[float, float]] = matched_spec["clusters"]
            nearest_cluster = min(
                clusters.keys(),
                key=lambda key: haversine_km(lat, lng, clusters[key][0], clusters[key][1]),
            )
            return matched_spec["slug"], nearest_cluster

    # 2. 그 외 서울 비파일럿 구 및 인천·경기 수도권 권역
    area_slug = AREA_SLUG_MAP.get(area_code, f"area{area_code or 'kr'}")
    sigungu_slug = SIGUNGU_SLUG_MAP.get(area_code, {}).get(sigungu_code, "")
    if not sigungu_slug and sigungu_code:
        sigungu_slug = f"sg{sigungu_code}"
    region_slug = f"{area_slug}-{sigungu_slug}" if sigungu_slug else area_slug

    # 약 300m 공간 그리드 기반 마이크로 클러스터 생성 (route_optimizer <= 350m 클러스터 호환)
    lat_cell = int(round(lat / 0.0027))
    lng_cell = int(round(lng / 0.0034))
    cluster = f"{region_slug}-c{lat_cell % 1000:03d}{lng_cell % 1000:03d}"
    return region_slug, cluster


def infer_walk_difficulty(
    title: str,
    address: str,
    overview: str,
    cluster: str,
) -> WalkDifficulty:
    """장소명·주소·설명·클러스터로 도보 접근 난이도(easy/moderate/hill)를 추정합니다."""
    if cluster == "buam-hill":
        return "hill"
    combined = f"{title} {address} {overview}"
    if any(kw in combined for kw in HILL_KEYWORDS):
        return "hill"
    if any(kw in combined for kw in MODERATE_WALK_KEYWORDS):
        return "moderate"
    return "easy"


def infer_is_large_venue(
    title: str,
    overview: str,
    category: PlaceCategory,
) -> bool:
    """공원·시장·궁·대형 문화시설 여부(GPS 허용 반경 250m 적용 기준)를 판별합니다."""
    if category in {"cafe", "restaurant"}:
        return False
    combined = f"{title} {overview}"
    return any(kw in combined for kw in EXTRA_LARGE_VENUE_KEYWORDS)


def infer_meal_slot(
    category: PlaceCategory,
    operating_hours: str,
    title: str,
    first_menu: str,
) -> MealSlot | None:
    """식당 카테고리일 때 영업시간과 메뉴 단서를 바탕으로 lunch/dinner/both를 추론합니다."""
    if category != "restaurant":
        return None
    try:
        open_str, close_str = operating_hours.split("-", 1)
        open_hour = int(open_str.split(":")[0])
        close_hour = int(close_str.split(":")[0])
    except (ValueError, IndexError):
        return "both"

    if open_hour >= 16:
        return "dinner"
    if close_hour <= 16 and close_hour > open_hour:
        return "lunch"

    evening_text = f"{title} {first_menu}"
    if any(kw in evening_text for kw in ("호프", "포차", "이자카야", "와인바", "펍", "야장", "치킨")):
        return "dinner"
    return "both"


def infer_tags(
    category: PlaceCategory,
    is_large_venue: bool,
    walk_difficulty: WalkDifficulty,
    parking_walk_min: int | None,
    searchable_text: str,
) -> list[str]:
    """`route_optimizer._affinity_score`가 사용하는 동행·테마 태그 목록을 추론합니다."""
    tags: list[str] = []

    if category == "attraction":
        tags.extend(["soloPhotoWalk", "coupleDate", "friendsTrip"])
        if is_large_venue:
            tags.extend(["familyTrip", "parentsCare", "workshopMT"])
        if any(kw in searchable_text for kw in ("박물관", "미술관", "한옥", "궁", "문학관", "공원", "숲", "정원")):
            tags.extend(["soloHealing", "parentsCare", "familyTrip"])
        if any(kw in searchable_text for kw in ("시장", "거리", "팝업", "스트리트", "차이나타운")):
            tags.extend(["soloGourmet", "friendsGathering", "groupSocial"])
    elif category == "cafe":
        tags.extend(["soloHealing", "coupleDate", "friendsTrip", "soloPhotoWalk", "friendsGathering"])
        if any(kw in searchable_text for kw in ("전망", "정원", "한옥", "테라스")):
            tags.extend(["parentsCare", "familyTrip"])
    else:  # restaurant
        tags.extend(["soloGourmet", "coupleDate", "friendsTrip", "friendsGathering"])
        if is_large_venue or parking_walk_min == 0:
            tags.extend(["familyTrip", "parentsCare", "groupSocial"])

    if walk_difficulty == "hill" and "parentsCare" in tags and not is_large_venue:
        tags.remove("parentsCare")

    # 순서 유지 중복 제거
    deduped: list[str] = []
    for tag in tags:
        if tag not in deduped:
            deduped.append(tag)
    return deduped


def _summarize_one_line(text: str, max_len: int = 120, fallback: str = "") -> str:
    cleaned = strip_html_text(text)
    if not cleaned:
        return fallback
    # 첫 문장 우선 추출
    sentence_end = re.search(r"[.!?다요]\s", cleaned)
    if sentence_end and 20 <= sentence_end.end() <= max_len:
        return cleaned[: sentence_end.end()].strip()
    if len(cleaned) <= max_len:
        return cleaned
    return cleaned[: max_len - 1].rstrip(" ,") + "…"


def _normalize_title_for_dedup(title: str) -> str:
    cleaned = strip_html_text(title).lower()
    return re.sub(r"[^0-9a-z가-힣]", "", cleaned)


def _record_richness_score(record: RawTourPlace) -> int:
    score = 0
    if record.first_image:
        score += 3
    elif record.first_image2:
        score += 2
    if record.overview:
        score += 3
    if record.raw_operating_hours:
        score += 2
    if record.raw_parking:
        score += 2
    if record.raw_closed_days:
        score += 1
    if record.first_menu:
        score += 1
    return score


def deduplicate_tour_records(records: list[RawTourPlace]) -> tuple[list[RawTourPlace], int]:
    """content_id 중복 및 동일명·근접좌표(<= 100m) 중복 장소를 제거합니다.

    메타데이터(대표 이미지·설명·영업시간·주차)가 더 풍부한 레코드를 보존합니다.
    """
    by_content_id: dict[str, RawTourPlace] = {}
    dup_count = 0

    for rec in records:
        cid = rec.content_id.strip()
        if cid in by_content_id:
            dup_count += 1
            if _record_richness_score(rec) > _record_richness_score(by_content_id[cid]):
                by_content_id[cid] = rec
        else:
            by_content_id[cid] = rec

    kept: list[RawTourPlace] = []
    for rec in by_content_id.values():
        norm_title = _normalize_title_for_dedup(rec.title)
        merged_idx: int | None = None
        for idx, existing in enumerate(kept):
            if norm_title and norm_title == _normalize_title_for_dedup(existing.title):
                if haversine_km(rec.lat, rec.lng, existing.lat, existing.lng) <= 0.12:
                    merged_idx = idx
                    break
        if merged_idx is not None:
            dup_count += 1
            if _record_richness_score(rec) > _record_richness_score(kept[merged_idx]):
                kept[merged_idx] = rec
        else:
            kept.append(rec)

    return kept, dup_count


def build_place_id(region_slug: str, content_id: str) -> str:
    """앱/동선 엔진 호환 고유 장소 슬러그 ID를 생성합니다."""
    region_prefix = region_slug.split("-")[0]
    safe_cid = re.sub(r"[^0-9a-zA-Z_-]", "", content_id.strip())
    return f"tour-{region_prefix}-{safe_cid}"


def generate_fallback_missions(place: Place) -> list[str]:
    """오프라인 `--dry-run` 또는 Gemini 누락 항목 보완용 장소 맞춤형 사진 미션 3개를 생성합니다."""
    name = place.name
    sig = place.signature or name

    if place.category == "cafe":
        return [
            f"{name}에서 주문한 {sig} 메뉴와 매장 분위기가 함께 담기게 테이블 인증샷 찍기",
            f"{name}의 감성적인 창가 또는 외관 간판 앞에서 커피잔 들고 여유로운 스냅 남기기",
            f"동행자와 음료 잔을 맞대고 {name} 방문 기념 건배 컷 촬영하기",
        ]
    if place.category == "restaurant":
        return [
            f"{name}의 대표 메뉴({sig})가 가장 먹음직스럽게 보이도록 항공 샷 기록하기",
            f"첫 젓가락을 들기 직전 설레는 표정과 {name} 상차림을 한 프레임에 담아 찍기",
            f"{name} 입구 간판 앞에서 든든한 미식 탐방 완주 인증샷 남기기",
        ]
    return [
        f"{name}의 핵심 포인트({sig})가 배경으로 또렷하게 나오게 현장 인증샷 남기기",
        f"{name} 입구 또는 대표 포토존에서 여행 기분을 살린 포즈로 한 컷 촬영하기",
        f"{name}의 건축·풍경 디테일이 돋보이는 나만의 베스트 스냅 찍기",
    ]


def transform_to_ingested_place(
    raw: RawTourPlace,
    *,
    mission_prompts: list[str] | None = None,
) -> IngestedPlace:
    """정제된 TourAPI 원천 레코드를 `app.models.route.Place` 및 Supabase 적재 스키마로 변환합니다."""
    name = strip_html_text(raw.title)
    address = " ".join(part for part in (strip_html_text(raw.addr1), strip_html_text(raw.addr2)) if part)
    overview = strip_html_text(raw.overview)
    first_menu = strip_html_text(raw.first_menu)
    image_url = normalize_image_url(raw.first_image) or normalize_image_url(raw.first_image2)

    category = classify_category(
        raw.content_type_id,
        name,
        cat3=raw.cat3,
        overview=overview,
        first_menu=first_menu,
    )
    region_slug, cluster = resolve_region_and_cluster(
        lat=raw.lat,
        lng=raw.lng,
        area_code=raw.area_code,
        sigungu_code=raw.sigungu_code,
        title=name,
        address=address,
    )
    operating_hours, break_time = parse_operating_hours(raw.raw_operating_hours, category)
    closed_days = parse_closed_days(raw.raw_closed_days)
    parking_walk_min, parking_note = parse_parking_info(raw.raw_parking)
    walk_difficulty = infer_walk_difficulty(name, address, overview, cluster)
    is_large_venue = infer_is_large_venue(name, overview, category)
    meal_slot = infer_meal_slot(category, operating_hours, name, first_menu)

    stay_minutes = DEFAULT_STAY_MINUTES[category]
    if category == "attraction" and is_large_venue:
        stay_minutes = 70

    category_label = {"attraction": "로컬 명소", "cafe": "감성 카페", "restaurant": "로컬 맛집"}[category]
    if first_menu:
        signature = _summarize_one_line(first_menu, max_len=60)
    elif overview:
        signature = _summarize_one_line(overview, max_len=60)
    else:
        signature = f"{address or region_slug} {category_label}"

    description = _summarize_one_line(
        overview,
        max_len=140,
        fallback=f"{address}에 위치한 {name} ({category_label})",
    )
    searchable_text = f"{name} {address} {overview} {first_menu}"
    tags = infer_tags(
        category=category,
        is_large_venue=is_large_venue,
        walk_difficulty=walk_difficulty,
        parking_walk_min=parking_walk_min,
        searchable_text=searchable_text,
    )

    place = Place(
        id=build_place_id(region_slug, raw.content_id),
        region_slug=region_slug,
        cluster=cluster,
        parking_walk_min=parking_walk_min,
        parking_note=parking_note,
        walk_difficulty=walk_difficulty,
        operating_hours=operating_hours,
        closed_days=closed_days,
        break_time=break_time,
        is_large_venue=is_large_venue,
        name=name,
        category=category,
        meal_slot=meal_slot,
        lat=raw.lat,
        lng=raw.lng,
        stay_minutes=stay_minutes,
        signature=signature,
        description=description,
        tags=tags,
        mission_prompts=list(mission_prompts or []),
    )

    return IngestedPlace(
        place=place,
        tour_content_id=raw.content_id.strip(),
        tour_content_type_id=raw.content_type_id.strip(),
        area_code=raw.area_code.strip(),
        sigungu_code=raw.sigungu_code.strip(),
        address=address,
        image_url=image_url,
        raw_operating_hours=strip_html_text(raw.raw_operating_hours) or None,
        raw_closed_days=strip_html_text(raw.raw_closed_days) or None,
        raw_parking=strip_html_text(raw.raw_parking) or None,
    )


def merge_tour_responses(
    list_item: dict[str, Any],
    common_item: dict[str, Any] | None = None,
    intro_item: dict[str, Any] | None = None,
    *,
    fallback_area_code: str = "",
    fallback_sigungu_code: str = "",
) -> RawTourPlace | None:
    """areaBasedList2 + detailCommon2 + detailIntro2 응답을 하나의 RawTourPlace로 병합합니다.

    좌표가 누락되었거나 유효 범위를 벗어나면 None을 반환합니다.
    """
    common = common_item or {}
    intro = intro_item or {}

    content_id = str(list_item.get("contentid") or common.get("contentid") or "").strip()
    content_type_id = str(
        list_item.get("contenttypeid") or common.get("contenttypeid") or intro.get("contenttypeid") or "12"
    ).strip()
    title = strip_html_text(list_item.get("title") or common.get("title"))
    if not content_id or not title:
        return None

    area_code = str(list_item.get("areacode") or common.get("areacode") or fallback_area_code).strip()
    sigungu_code = str(
        list_item.get("sigungucode") or common.get("sigungucode") or fallback_sigungu_code
    ).strip()

    coords = parse_and_validate_coordinates(
        list_item.get("mapy") if list_item.get("mapy") not in (None, "") else common.get("mapy"),
        list_item.get("mapx") if list_item.get("mapx") not in (None, "") else common.get("mapx"),
        area_code=area_code or None,
    )
    if coords is None:
        return None
    lat, lng = coords

    # contentTypeId별 detailIntro2 필드 분기 추출
    if content_type_id == "14":
        raw_hours = str(intro.get("usetimeculture") or intro.get("usetime") or "")
        raw_closed = str(intro.get("restdateculture") or intro.get("restdate") or "")
        raw_parking = str(intro.get("parkingculture") or intro.get("parking") or "")
        use_fee = str(intro.get("usefee") or "")
    elif content_type_id == "28":
        raw_hours = str(intro.get("usetimeleports") or intro.get("usetime") or "")
        raw_closed = str(intro.get("restdateleports") or intro.get("restdate") or "")
        raw_parking = str(intro.get("parkingleports") or intro.get("parking") or "")
        use_fee = str(intro.get("usefeeleports") or intro.get("usefee") or "")
    elif content_type_id == "39":
        raw_hours = str(intro.get("opentimefood") or intro.get("usetime") or "")
        raw_closed = str(intro.get("restdatefood") or intro.get("restdate") or "")
        raw_parking = str(intro.get("parkingfood") or intro.get("parking") or "")
        use_fee = ""
    else:
        raw_hours = str(intro.get("usetime") or "")
        raw_closed = str(intro.get("restdate") or "")
        raw_parking = str(intro.get("parking") or "")
        use_fee = ""

    return RawTourPlace(
        content_id=content_id,
        content_type_id=content_type_id,
        title=title,
        area_code=area_code,
        sigungu_code=sigungu_code,
        lat=lat,
        lng=lng,
        addr1=str(common.get("addr1") or list_item.get("addr1") or ""),
        addr2=str(common.get("addr2") or list_item.get("addr2") or ""),
        cat1=str(list_item.get("cat1") or common.get("cat1") or ""),
        cat2=str(list_item.get("cat2") or common.get("cat2") or ""),
        cat3=str(list_item.get("cat3") or common.get("cat3") or ""),
        first_image=str(common.get("firstimage") or list_item.get("firstimage") or ""),
        first_image2=str(common.get("firstimage2") or list_item.get("firstimage2") or ""),
        overview=str(common.get("overview") or ""),
        raw_operating_hours=raw_hours,
        raw_closed_days=raw_closed,
        raw_parking=raw_parking,
        first_menu=str(intro.get("firstmenu") or ""),
        treat_menu=str(intro.get("treatmenu") or ""),
        use_fee=use_fee,
    )


# =============================================================================
# TourAPI 4.0 공식 REST API 클라이언트
# =============================================================================
class TourAPIClient:
    """한국관광공사 TourAPI 4.0 (KorService2) 공식 REST API 클라이언트."""

    def __init__(
        self,
        api_key: str,
        *,
        base_url: str = DEFAULT_TOUR_API_BASE_URL,
        mobile_app: str = DEFAULT_MOBILE_APP,
        request_delay: float = 0.15,
        timeout: float = 15.0,
        max_retries: int = 3,
        http_client: httpx.Client | None = None,
        sleep_fn: Callable[[float], None] = time.sleep,
    ) -> None:
        self.service_key = normalize_service_key(api_key)
        if not self.service_key:
            raise TourAPIError("TOUR_API_KEY가 설정되지 않았습니다. (--dry-run 옵션으로 샘플 테스트 가능)")
        self.base_url = base_url.rstrip("/")
        self.mobile_app = mobile_app
        self.request_delay = max(0.0, request_delay)
        self.max_retries = max(1, max_retries)
        self._owns_client = http_client is None
        self._client = http_client or httpx.Client(timeout=timeout)
        self._sleep = sleep_fn
        self.last_total_count: int | None = None

    def close(self) -> None:
        if self._owns_client:
            self._client.close()

    def __enter__(self) -> TourAPIClient:
        return self

    def __exit__(self, *args: object) -> None:
        self.close()

    @staticmethod
    def _parse_retry_after(header_value: str | None) -> float | None:
        if not header_value:
            return None
        try:
            seconds = float(header_value.strip())
            if math.isfinite(seconds) and seconds > 0:
                return min(30.0, seconds)
        except ValueError:
            return None
        return None

    @staticmethod
    def _extract_total_count(payload: dict[str, Any]) -> int | None:
        response = payload.get("response")
        if not isinstance(response, dict):
            return None
        body = response.get("body")
        if not isinstance(body, dict):
            return None
        raw_total = body.get("totalCount")
        if raw_total is None or raw_total == "":
            return None
        try:
            parsed = int(raw_total)
            return parsed if parsed >= 0 else None
        except (TypeError, ValueError):
            return None

    def _get(self, operation: str, extra_params: dict[str, Any]) -> list[dict[str, Any]]:
        self.last_total_count = None
        params: dict[str, Any] = {
            "serviceKey": self.service_key,
            "MobileOS": DEFAULT_MOBILE_OS,
            "MobileApp": self.mobile_app,
            "_type": "json",
            **{k: v for k, v in extra_params.items() if v is not None and v != ""},
        }
        url = f"{self.base_url}/{operation}"

        last_exc: Exception | None = None
        # 최초 1회 시도 + 최대 max_retries(기본 3)회 지수 백오프 재시도
        for attempt in range(self.max_retries + 1):
            try:
                response = self._client.get(url, params=params)
                response.raise_for_status()
                try:
                    payload = response.json()
                except ValueError as exc:
                    masked_url = mask_service_key(str(response.request.url))
                    body_snippet = mask_service_key(response.text[:500])
                    logger.error(
                        "TourAPI %s JSON 파싱 실패 (HTTP %d) | url=%s | body=%s",
                        operation,
                        response.status_code,
                        masked_url,
                        body_snippet,
                    )
                    raise TourAPIError(
                        f"TourAPI {operation} JSON 파싱 실패 (HTTP {response.status_code}): {body_snippet}"
                    ) from exc

                items = extract_tour_items(payload)
                self.last_total_count = self._extract_total_count(payload)
                if self.request_delay > 0:
                    self._sleep(self.request_delay)
                return items
            except httpx.HTTPStatusError as exc:
                last_exc = exc
                status_code = exc.response.status_code
                masked_url = mask_service_key(str(exc.request.url))
                body_snippet = mask_service_key(exc.response.text[:500])

                # 4xx 클라이언트 오류(429 제외)는 일시 장애가 아니므로 재시도 없이 즉시 실패
                if 400 <= status_code < 500 and status_code != 429:
                    logger.error(
                        "TourAPI %s 클라이언트 오류 HTTP %d | url=%s | body=%s",
                        operation,
                        status_code,
                        masked_url,
                        body_snippet,
                    )
                    raise TourAPIError(
                        f"TourAPI {operation} 호출 실패 (HTTP {status_code}): {body_snippet}"
                    ) from exc

                if attempt < self.max_retries:
                    base = 1.0 if status_code == 429 else 0.5
                    backoff = min(16.0, base * (2**attempt))
                    if status_code == 429:
                        retry_after = self._parse_retry_after(exc.response.headers.get("Retry-After"))
                        if retry_after is not None:
                            backoff = max(backoff, retry_after)
                    logger.warning(
                        "TourAPI %s 일시 오류 HTTP %d (재시도 %d/%d) | url=%s | body=%s -> %.1fs 후 재시도",
                        operation,
                        status_code,
                        attempt + 1,
                        self.max_retries,
                        masked_url,
                        body_snippet,
                        backoff,
                    )
                    self._sleep(backoff)
                    continue

                logger.error(
                    "TourAPI %s 최종 실패 HTTP %d | url=%s | body=%s",
                    operation,
                    status_code,
                    masked_url,
                    body_snippet,
                )
                raise TourAPIError(
                    f"TourAPI {operation} 호출 실패 (HTTP {status_code}): {body_snippet}"
                ) from exc
            except TourAPIError:
                # API 결과 코드 오류 / JSON 파싱 오류는 즉시 전파
                raise
            except httpx.HTTPError as exc:
                last_exc = exc
                masked_err = mask_service_key(str(exc))
                if attempt < self.max_retries:
                    backoff = min(16.0, 0.5 * (2**attempt))
                    logger.warning(
                        "TourAPI %s 네트워크 오류 (재시도 %d/%d): %s -> %.1fs 후 재시도",
                        operation,
                        attempt + 1,
                        self.max_retries,
                        masked_err,
                        backoff,
                    )
                    self._sleep(backoff)
                    continue
                raise TourAPIError(f"TourAPI {operation} 호출 실패: {masked_err}") from exc

        raise TourAPIError(f"TourAPI {operation} 호출 실패: {mask_service_key(str(last_exc))}")

    def fetch_area_based_list(
        self,
        *,
        area_code: str,
        content_type_id: str,
        sigungu_code: str | None = None,
        arrange: str = DEFAULT_ARRANGE,
        num_of_rows: int = 20,
        page_no: int = 1,
    ) -> list[dict[str, Any]]:
        """지역기반 관광정보조회 (`areaBasedList2`)."""
        resolved_arrange = (arrange or DEFAULT_ARRANGE).strip().upper()
        return self._get(
            "areaBasedList2",
            {
                "areaCode": area_code,
                "sigunguCode": sigungu_code,
                "contentTypeId": content_type_id,
                "arrange": resolved_arrange,
                "numOfRows": num_of_rows,
                "pageNo": page_no,
            },
        )

    def fetch_detail_common(self, content_id: str, content_type_id: str | None = None) -> dict[str, Any]:
        """공통정보조회 (`detailCommon2`).

        TourAPI 4.0 `KorService2` 스펙에서는 `defaultYN`/`firstImageYN`/`overviewYN` 등의
        레거시 플래그 파라미터가 제거되어 전달 시 400 Bad Request가 발생합니다.
        """
        _ = content_type_id  # KorService2 detailCommon2는 contentId만으로 공통정보 전체 반환
        items = self._get(
            "detailCommon2",
            {
                "contentId": content_id,
            },
        )
        return items[0] if items else {}

    def fetch_detail_intro(self, content_id: str, content_type_id: str) -> dict[str, Any]:
        """소개정보조회 (`detailIntro2`)."""
        items = self._get(
            "detailIntro2",
            {
                "contentId": content_id,
                "contentTypeId": content_type_id,
            },
        )
        return items[0] if items else {}


# =============================================================================
# Gemini 3.5 Flash-Lite 사진 미션 1회 일괄 사전 생성기
# =============================================================================
def _build_mission_generation_prompt(places: list[IngestedPlace]) -> str:
    payload_rows = [
        {
            "place_id": item.place.id,
            "name": item.place.name,
            "category": item.place.category,
            "address": item.address,
            "signature": item.place.signature,
            "description": item.place.description,
        }
        for item in places
    ]
    return (
        "당신은 한국 로컬 여행 미션 앱 'TravelMission'의 감각적인 여행 콘텐츠 에디터입니다.\n"
        "아래 장소 목록 각각에 대해 여행자가 현장에서 스마트폰 카메라로 바로 찍어 AI 인증하기 좋은\n"
        "재치 있고 구체적인 한국어 사진 미션 2~3개씩을 생성해 주세요.\n\n"
        "작성 규칙:\n"
        "1. 각 장소마다 반드시 2개 또는 3개의 서로 다른 사진 미션을 작성합니다.\n"
        "2. 장소의 실제 특징(건축물, 풍경, 메뉴, 골목 분위기, 포토존 등)을 구체적으로 반영하고, "
        "'사진 찍기' 같은 뻔한 표현만 반복하지 마세요.\n"
        "3. 각 미션 문구는 20~65자 이내의 자연스러운 한국어 명사형/행동형으로 작성합니다.\n"
        "   예: \"붉은 벽돌 가옥 현관과 푸른 정원이 한 프레임에 담기게 인증샷 찍기\"\n"
        "4. 실내 촬영이 제한될 수 있는 전시관·박물관은 외관, 입구, 포스터 월, 정원 등 촬영 가능한 포인트 위주로 제안합니다.\n"
        "5. 반드시 요청된 place_id를 그대로 사용하여 지정된 JSON 스키마로만 응답하세요.\n\n"
        f"대상 장소 목록(JSON):\n{json.dumps(payload_rows, ensure_ascii=False, indent=2)}"
    )


class GeminiMissionGenerator:
    """`gemini-3.5-flash-lite`로 장소별 사진 미션 2~3개를 배치 사전 생성합니다."""

    def __init__(
        self,
        api_key: str,
        *,
        model: str = "gemini-3.5-flash-lite",
        batch_size: int = 5,
        delay_seconds: float = 1.0,
        max_retries: int = 3,
        genai_client: Any | None = None,
        sleep_fn: Callable[[float], None] = time.sleep,
    ) -> None:
        self.api_key = api_key.strip()
        self.model = model
        self.batch_size = max(1, batch_size)
        self.delay_seconds = max(0.0, delay_seconds)
        self.max_retries = max(1, max_retries)
        self._sleep = sleep_fn

        if genai_client is not None:
            self._client = genai_client
        else:
            if not self.api_key:
                raise RuntimeError("GEMINI_API_KEY가 설정되지 않았습니다.")
            from google import genai  # lazy import for fast CLI startup

            self._client = genai.Client(api_key=self.api_key)

    def _generate_batch_once(self, batch: list[IngestedPlace]) -> dict[str, list[str]]:
        from google.genai import types

        prompt = _build_mission_generation_prompt(batch)
        last_exc: Exception | None = None

        for attempt in range(self.max_retries + 1):
            try:
                response = self._client.models.generate_content(
                    model=self.model,
                    contents=prompt,
                    config=types.GenerateContentConfig(
                        response_mime_type="application/json",
                        response_schema=MissionBatchResponse,
                        temperature=0.7,
                    ),
                )
                parsed = getattr(response, "parsed", None)
                if not isinstance(parsed, MissionBatchResponse):
                    raw_text = (getattr(response, "text", None) or "").strip()
                    if not raw_text:
                        raise ValueError("Gemini 응답이 비어 있습니다.")
                    parsed = MissionBatchResponse.model_validate_json(raw_text)

                result: dict[str, list[str]] = {}
                for item in parsed.items:
                    cleaned_prompts = [
                        strip_html_text(p) for p in item.mission_prompts if strip_html_text(p)
                    ][:3]
                    if len(cleaned_prompts) >= 2:
                        result[item.place_id] = cleaned_prompts
                return result
            except Exception as exc:
                last_exc = exc
                err_text = str(exc).lower()
                is_non_retryable = any(
                    k in err_text
                    for k in ("api_key_invalid", "permission_denied", "unauthenticated", "invalid_argument")
                )
                is_rate_limit = any(k in err_text for k in ("429", "resource_exhausted", "quota", "rate"))
                if not is_non_retryable and attempt < self.max_retries:
                    backoff = min(30.0, (2.0 if is_rate_limit else 1.0) * (2**attempt))
                    logger.warning(
                        "Gemini 배치 생성 재시도 (%d/%d, %.1fs 대기): %s",
                        attempt + 1,
                        self.max_retries,
                        backoff,
                        exc,
                    )
                    self._sleep(backoff)
                    continue
                raise RuntimeError(f"Gemini 사진 미션 배치 생성 실패: {last_exc}") from exc

        return {}

    def generate_for_places(
        self,
        targets: list[IngestedPlace],
        *,
        tolerate_batch_errors: bool = False,
    ) -> dict[str, list[str]]:
        """대상 장소 목록에 대해 배치 단위 + Rate Limit 딜레이로 미션을 사전 생성합니다."""
        generated: dict[str, list[str]] = {}
        total_batches = math.ceil(len(targets) / self.batch_size) if targets else 0

        for batch_idx in range(total_batches):
            start = batch_idx * self.batch_size
            batch = targets[start : start + self.batch_size]
            logger.info(
                "Gemini(%s) 사진 미션 배치 생성 [%d/%d] (%d개 장소)",
                self.model,
                batch_idx + 1,
                total_batches,
                len(batch),
            )
            try:
                batch_result = self._generate_batch_once(batch)
                generated.update(batch_result)
            except RuntimeError as exc:
                if not tolerate_batch_errors:
                    raise
                logger.warning(
                    "Gemini 배치 [%d/%d] 최종 실패 (폴백 미션으로 전환): %s",
                    batch_idx + 1,
                    total_batches,
                    exc,
                )

            if batch_idx + 1 < total_batches and self.delay_seconds > 0:
                self._sleep(self.delay_seconds)

        return generated


# =============================================================================
# Supabase PostgreSQL (PostgREST) 저장소
# =============================================================================
class SupabasePlacesRepository:
    """Supabase PostgREST를 통해 `public.places` 조회 및 중복 방지 upsert를 수행합니다."""

    def __init__(
        self,
        supabase_url: str,
        api_key: str,
        *,
        table_name: str = "places",
        timeout: float = 20.0,
        max_retries: int = 3,
        http_client: httpx.Client | None = None,
        sleep_fn: Callable[[float], None] = time.sleep,
    ) -> None:
        self.supabase_url = supabase_url.strip().rstrip("/")
        self.api_key = api_key.strip()
        self.table_name = table_name
        self.max_retries = max(0, max_retries)
        if not self.supabase_url or not self.api_key:
            raise SupabaseUpsertError(
                "SUPABASE_URL 또는 SUPABASE_SERVICE_ROLE_KEY(또는 SUPABASE_ANON_KEY)가 설정되지 않았습니다."
            )
        self._owns_client = http_client is None
        self._client = http_client or httpx.Client(timeout=timeout)
        self._sleep = sleep_fn

    def close(self) -> None:
        if self._owns_client:
            self._client.close()

    def __enter__(self) -> SupabasePlacesRepository:
        return self

    def __exit__(self, *args: object) -> None:
        self.close()

    @property
    def _headers(self) -> dict[str, str]:
        return {
            "apikey": self.api_key,
            "Authorization": f"Bearer {self.api_key}",
            "Content-Type": "application/json",
        }

    def _request_with_retry(
        self,
        method: str,
        url: str,
        *,
        headers: dict[str, str],
        params: dict[str, Any] | None = None,
        json_body: Any | None = None,
        action_label: str = "Supabase 요청",
    ) -> httpx.Response:
        last_exc: Exception | None = None
        for attempt in range(self.max_retries + 1):
            try:
                if method == "GET":
                    response = self._client.get(url, headers=headers, params=params)
                else:
                    response = self._client.post(url, headers=headers, params=params, json=json_body)

                if response.status_code in {429, 500, 502, 503, 504} and attempt < self.max_retries:
                    backoff = min(16.0, (1.0 if response.status_code == 429 else 0.5) * (2**attempt))
                    logger.warning(
                        "%s 일시 오류 HTTP %d (재시도 %d/%d) -> %.1fs 후 재시도",
                        action_label,
                        response.status_code,
                        attempt + 1,
                        self.max_retries,
                        backoff,
                    )
                    self._sleep(backoff)
                    continue
                return response
            except httpx.HTTPError as exc:
                last_exc = exc
                if attempt < self.max_retries:
                    backoff = min(16.0, 0.5 * (2**attempt))
                    logger.warning(
                        "%s 네트워크 오류 (재시도 %d/%d): %s -> %.1fs 후 재시도",
                        action_label,
                        attempt + 1,
                        self.max_retries,
                        exc,
                        backoff,
                    )
                    self._sleep(backoff)
                    continue
                raise SupabaseUpsertError(f"{action_label} 실패: {exc}") from exc

        raise SupabaseUpsertError(f"{action_label} 실패: {last_exc}")

    def fetch_existing_content_ids(
        self,
        *,
        page_size: int = 1000,
        max_pages: int = 50,
    ) -> set[str]:
        """Supabase `public.places`에 이미 적재된 `tour_content_id` 전체 집합을 페이지네이션으로 조회합니다."""
        existing_ids: set[str] = set()
        endpoint = f"{self.supabase_url}/rest/v1/{self.table_name}"
        offset = 0

        for _ in range(max_pages):
            response = self._request_with_retry(
                "GET",
                endpoint,
                headers=self._headers,
                params={
                    "select": "tour_content_id",
                    "tour_content_id": "not.is.null",
                    "limit": str(page_size),
                    "offset": str(offset),
                },
                action_label="기존 tour_content_id 조회",
            )
            if response.status_code >= 400:
                raise SupabaseUpsertError(
                    f"기존 tour_content_id 조회 실패 (HTTP {response.status_code}): {response.text[:300]}"
                )
            rows = response.json()
            if not isinstance(rows, list) or not rows:
                break

            page_ids: set[str] = set()
            for row in rows:
                if not isinstance(row, dict):
                    continue
                cid = str(row.get("tour_content_id") or "").strip()
                if cid:
                    page_ids.add(cid)

            if page_ids and page_ids.issubset(existing_ids):
                break
            existing_ids.update(page_ids)

            if len(rows) < page_size:
                break
            offset += page_size

        return existing_ids

    def fetch_existing_missions(
        self,
        tour_content_ids: list[str],
        *,
        chunk_size: int = 50,
    ) -> dict[str, list[str]]:
        """이미 DB에 저장되어 2개 이상 사진 미션이 존재하는 장소들의 미션을 조회합니다.

        Returns:
            `{tour_content_id: [mission_prompt, ...]}` 딕셔너리
        """
        existing: dict[str, list[str]] = {}
        clean_ids = [cid.strip() for cid in tour_content_ids if cid and cid.strip()]
        if not clean_ids:
            return existing

        endpoint = f"{self.supabase_url}/rest/v1/{self.table_name}"
        for start in range(0, len(clean_ids), chunk_size):
            chunk = clean_ids[start : start + chunk_size]
            in_expr = "(" + ",".join(chunk) + ")"
            response = self._request_with_retry(
                "GET",
                endpoint,
                headers=self._headers,
                params={
                    "select": "id,tour_content_id,mission_prompts",
                    "tour_content_id": f"in.{in_expr}",
                },
                action_label="기존 미션 조회",
            )
            if response.status_code >= 400:
                raise SupabaseUpsertError(
                    f"기존 미션 조회 실패 (HTTP {response.status_code}): {response.text[:300]}"
                )
            rows = response.json()
            if not isinstance(rows, list):
                continue
            for row in rows:
                cid = str(row.get("tour_content_id") or "").strip()
                prompts = row.get("mission_prompts")
                if cid and isinstance(prompts, list):
                    valid_prompts = [str(p).strip() for p in prompts if str(p).strip()]
                    if len(valid_prompts) >= 2:
                        existing[cid] = valid_prompts
        return existing

    def upsert_places(self, rows: list[dict[str, Any]], *, chunk_size: int = 50) -> int:
        """장소 및 사진 미션 데이터를 `tour_content_id` 기준으로 중복 방지 upsert 합니다."""
        if not rows:
            return 0

        endpoint = f"{self.supabase_url}/rest/v1/{self.table_name}"
        headers = {
            **self._headers,
            "Prefer": "resolution=merge-duplicates,return=representation",
        }
        total_upserted = 0
        for start in range(0, len(rows), chunk_size):
            chunk = rows[start : start + chunk_size]
            response = self._request_with_retry(
                "POST",
                endpoint,
                headers=headers,
                params={"on_conflict": "tour_content_id"},
                json_body=chunk,
                action_label="Supabase places upsert",
            )
            if response.status_code >= 400:
                raise SupabaseUpsertError(
                    f"Supabase places upsert 실패 (HTTP {response.status_code}): {response.text[:400]}"
                )
            try:
                returned = response.json()
                total_upserted += len(returned) if isinstance(returned, list) else len(chunk)
            except ValueError:
                total_upserted += len(chunk)

        return total_upserted


# =============================================================================
# 개발·테스트용 내장 TourAPI 4.0 표준 응답 샘플 JSON (`--dry-run`)
# =============================================================================
DRY_RUN_SAMPLE_LIST_RESPONSE: dict[str, Any] = {
    "response": {
        "header": {"resultCode": "0000", "resultMsg": "OK"},
        "body": {
            "numOfRows": 12,
            "pageNo": 1,
            "totalCount": 12,
            "items": {
                "item": [
                    # 1. 서울 서촌·부암동 - 관광지(12)
                    {
                        "contentid": "126508",
                        "contenttypeid": "12",
                        "title": "경복궁",
                        "areacode": "1",
                        "sigungucode": "23",
                        "addr1": "서울특별시 종로구 사직로 161",
                        "addr2": "(세종로)",
                        "cat1": "A02",
                        "cat2": "A0201",
                        "cat3": "A02010100",
                        "firstimage": "http://tong.visitkorea.or.kr/cms/resource/33/2678633_image2_1.jpg",
                        "mapx": "126.977041",
                        "mapy": "37.579617",
                    },
                    # 2. 서울 서촌·부암동 - 문화시설(14)
                    {
                        "contentid": "129854",
                        "contenttypeid": "14",
                        "title": "대림미술관",
                        "areacode": "1",
                        "sigungucode": "23",
                        "addr1": "서울특별시 종로구 자하문로4길 21",
                        "addr2": "(통의동)",
                        "cat1": "A02",
                        "cat2": "A0206",
                        "cat3": "A02060500",
                        "firstimage": "http://tong.visitkorea.or.kr/cms/resource/21/2612321_image2_1.jpg",
                        "mapx": "126.973520",
                        "mapy": "37.577510",
                    },
                    # 3. 서울 성수·서울숲 - 관광지(12)
                    {
                        "contentid": "789696",
                        "contenttypeid": "12",
                        "title": "서울숲",
                        "areacode": "1",
                        "sigungucode": "16",
                        "addr1": "서울특별시 성동구 뚝섬로 273",
                        "addr2": "(성수동1가)",
                        "cat1": "A01",
                        "cat2": "A0101",
                        "cat3": "A01010500",
                        "firstimage": "http://tong.visitkorea.or.kr/cms/resource/88/2733988_image2_1.jpg",
                        "mapx": "127.037610",
                        "mapy": "37.544420",
                    },
                    # 4. 서울 성수·서울숲 - 카페(39, cat3=A05020900)
                    {
                        "contentid": "2754321",
                        "contenttypeid": "39",
                        "title": "카페 어니언 성수",
                        "areacode": "1",
                        "sigungucode": "16",
                        "addr1": "서울특별시 성동구 아차산로9길 8",
                        "addr2": "(성수동2가)",
                        "cat1": "A05",
                        "cat2": "A0502",
                        "cat3": "A05020900",
                        "firstimage": "http://tong.visitkorea.or.kr/cms/resource/45/2754345_image2_1.jpg",
                        "mapx": "127.058210",
                        "mapy": "37.544810",
                    },
                    # 5. 서울 연남·망원 - 음식점(39)
                    {
                        "contentid": "2841102",
                        "contenttypeid": "39",
                        "title": "망원동 즉석우동",
                        "areacode": "1",
                        "sigungucode": "13",
                        "addr1": "서울특별시 마포구 동교로 83",
                        "addr2": "(망원동)",
                        "cat1": "A05",
                        "cat2": "A0502",
                        "cat3": "A05020100",
                        "firstimage": "http://tong.visitkorea.or.kr/cms/resource/12/2841112_image2_1.jpg",
                        "mapx": "126.909450",
                        "mapy": "37.555320",
                    },
                    # 6. 인천 중구(수도권) - 관광지(12)
                    {
                        "contentid": "126612",
                        "contenttypeid": "12",
                        "title": "인천 차이나타운",
                        "areacode": "2",
                        "sigungucode": "10",
                        "addr1": "인천광역시 중구 차이나타운로26번길 12-17",
                        "addr2": "",
                        "cat1": "A02",
                        "cat2": "A0203",
                        "cat3": "A02030600",
                        "firstimage": "http://tong.visitkorea.or.kr/cms/resource/77/2541077_image2_1.jpg",
                        "mapx": "126.617750",
                        "mapy": "37.475720",
                    },
                    # 7. 경기 수원시(수도권) - 관광지(12)
                    {
                        "contentid": "126535",
                        "contenttypeid": "12",
                        "title": "수원 화성행궁",
                        "areacode": "31",
                        "sigungucode": "13",
                        "addr1": "경기도 수원시 팔달구 정조로 825",
                        "addr2": "",
                        "cat1": "A02",
                        "cat2": "A0201",
                        "cat3": "A02010200",
                        "firstimage": "http://tong.visitkorea.or.kr/cms/resource/91/2692191_image2_1.jpg",
                        "mapx": "127.013820",
                        "mapy": "37.282150",
                    },
                    # 8. 경기 수원시 행리단길(수도권) - 카페(39)
                    {
                        "contentid": "2910455",
                        "contenttypeid": "39",
                        "title": "행궁동 킵댓 로스터리",
                        "areacode": "31",
                        "sigungucode": "13",
                        "addr1": "경기도 수원시 팔달구 화서문로 31",
                        "addr2": "",
                        "cat1": "A05",
                        "cat2": "A0502",
                        "cat3": "A05020900",
                        "firstimage": "",
                        "mapx": "127.012410",
                        "mapy": "37.284920",
                    },
                    # 9. [필터링 검증용] 좌표 누락 레코드
                    {
                        "contentid": "9990001",
                        "contenttypeid": "12",
                        "title": "좌표 누락 샘플 관광지",
                        "areacode": "1",
                        "sigungucode": "23",
                        "addr1": "서울특별시 종로구 효자로 12",
                        "mapx": "",
                        "mapy": "",
                    },
                    # 10. [필터링 검증용] 좌표 이상치(위경도 반전/0,0) 레코드
                    {
                        "contentid": "9990002",
                        "contenttypeid": "39",
                        "title": "좌표 이상치 샘플 식당",
                        "areacode": "1",
                        "sigungucode": "16",
                        "addr1": "서울특별시 성동구 성수일로 10",
                        "mapx": "37.5440",
                        "mapy": "127.0550",
                    },
                    # 11. [중복 제거 검증용] 동일명 + 근접 좌표 중복 레코드 (이미지 없음)
                    {
                        "contentid": "129854_dup",
                        "contenttypeid": "14",
                        "title": "대림 미술관",
                        "areacode": "1",
                        "sigungucode": "23",
                        "addr1": "서울특별시 종로구 자하문로4길 21",
                        "firstimage": "",
                        "mapx": "126.973550",
                        "mapy": "37.577530",
                    },
                ]
            },
        },
    }
}

DRY_RUN_SAMPLE_COMMON_BY_ID: dict[str, dict[str, Any]] = {
    "126508": {
        "contentid": "126508",
        "overview": "조선 왕조 제일의 법궁으로 근정전과 경회루가 장엄하게 펼쳐지는 서울 대표 고궁입니다.<br>계절마다 다채로운 고궁 산책을 즐길 수 있습니다.",
    },
    "129854": {
        "contentid": "129854",
        "overview": "서촌 통의동 골목 안쪽에서 현대 사진과 디자인 기획전을 감상할 수 있는 감각적인 미술관입니다.",
    },
    "789696": {
        "contentid": "789696",
        "overview": "울창한 메타세쿼이아 길과 거울연못, 사슴 방사장이 어우러진 도심 속 대표 생태 공원입니다.",
    },
    "2754321": {
        "contentid": "2754321",
        "overview": "옛 금속공장의 빈티지한 콘크리트 감성과 눈꽃 팡도르 베이커리로 유명한 성수 대표 카페입니다.",
    },
    "2841102": {
        "contentid": "2841102",
        "overview": "직접 반죽한 쫄깃한 면발의 얼큰한 즉석우동과 바삭한 돈까스를 맛볼 수 있는 망원 로컬 맛집입니다.",
    },
    "126612": {
        "contentid": "126612",
        "overview": "붉은 패루와 근대 개항장 건축물이 이어지는 이국적인 미식·산책 명소입니다.",
    },
    "126535": {
        "contentid": "126535",
        "overview": "정조 대왕의 효심과 조선 건축미가 담긴 국내 최대 규모의 행궁이자 수원 화성 탐방의 중심지입니다.",
    },
    "2910455": {
        "contentid": "2910455",
        "overview": "수원 화성 성곽길 근처 한옥 골목에서 스페셜티 필터 커피를 즐기는 로스터리 카페입니다.",
    },
}

DRY_RUN_SAMPLE_INTRO_BY_ID: dict[str, dict[str, Any]] = {
    "126508": {
        "contentid": "126508",
        "contenttypeid": "12",
        "usetime": "09:00 ~ 18:00<br>(입장마감 17:00)",
        "restdate": "매주 화요일 휴무",
        "parking": "경복궁 동편 지하주차장 보유 (유료, 소형 240대 수용)",
    },
    "129854": {
        "contentid": "129854",
        "contenttypeid": "14",
        "usetimeculture": "11:00 ~ 19:00<br>금·토 11:00~20:00",
        "restdateculture": "매주 월요일 휴관",
        "parkingculture": "주차 불가 (인근 통의동 공영주차장 도보 2분 이용)",
    },
    "789696": {
        "contentid": "789696",
        "contenttypeid": "12",
        "usetime": "상시 개방 (연중무휴 24시간)",
        "restdate": "연중무휴",
        "parking": "서울숲 공영주차장 보유 (유료)",
    },
    "2754321": {
        "contentid": "2754321",
        "contenttypeid": "39",
        "opentimefood": "08:00 ~ 22:00 (라스트오더 21:30)",
        "restdatefood": "연중무휴",
        "parkingfood": "주차 불가",
        "firstmenu": "팡도르, 아메리카노, 아보카도 명란 바게트",
    },
    "2841102": {
        "contentid": "2841102",
        "contenttypeid": "39",
        "opentimefood": "11:30 ~ 21:00<br>브레이크타임 15:00~17:00",
        "restdatefood": "매주 월, 화요일 휴무",
        "parkingfood": "인근 망원동 공영주차장 이용",
        "firstmenu": "얼큰 즉석우동, 수제 돈까스",
    },
    "126612": {
        "contentid": "126612",
        "contenttypeid": "12",
        "usetime": "상시 개방",
        "restdate": "연중무휴",
        "parking": "차이나타운 공영주차장 도보 3분",
    },
    "126535": {
        "contentid": "126535",
        "contenttypeid": "12",
        "usetime": "09:00 ~ 18:00",
        "restdate": "연중무휴",
        "parking": "화성행궁 노외주차장 보유 (유료)",
    },
    "2910455": {
        "contentid": "2910455",
        "contenttypeid": "39",
        "opentimefood": "11:00 ~ 21:00",
        "restdatefood": "매주 수요일",
        "parkingfood": "인근 행궁동 공영주차장 도보 4분",
        "firstmenu": "필터 커피, 바닐라 빈 라떼",
    },
}


# =============================================================================
# 파이프라인 오케스트레이터
# =============================================================================
def resolve_collection_targets(
    *,
    area_codes: list[str] | None,
    sigungu_codes: list[str] | None,
    preset: str,
) -> list[tuple[str, str | None]]:
    """CLI 인자로부터 (areaCode, sigunguCode) 수집 대상 리스트를 구성합니다."""
    if area_codes:
        targets: list[tuple[str, str | None]] = []
        if sigungu_codes:
            for ac in area_codes:
                for sc in sigungu_codes:
                    targets.append((ac, sc))
        else:
            for ac in area_codes:
                targets.append((ac, None))
        return targets

    return list(COLLECTION_PRESETS.get(preset, COLLECTION_PRESETS["capital"]))


def collect_dry_run_records(
    *,
    area_codes: list[str] | None = None,
    sigungu_codes: list[str] | None = None,
    content_types: list[str] | None = None,
    existing_content_ids: set[str] | None = None,
    limit_per_type: int | None = None,
    require_image: bool = False,
) -> tuple[list[RawTourPlace], int, int, int, int, int]:
    """내장 TourAPI 4.0 표준 샘플 JSON을 파싱·병합해 수집 결과와 필터링 통계를 반환합니다.

    Returns:
        (유효 레코드, 전체 원본 수, 이미지 누락 수, 좌표 이상치 수, 기타 필터 수, 기존 스킵 수)
    """
    raw_items = extract_tour_items(DRY_RUN_SAMPLE_LIST_RESPONSE)
    filtered_items: list[dict[str, Any]] = []
    for item in raw_items:
        if area_codes and str(item.get("areacode") or "") not in area_codes:
            continue
        if sigungu_codes and str(item.get("sigungucode") or "") not in sigungu_codes:
            continue
        if content_types and str(item.get("contenttypeid") or "") not in content_types:
            continue
        filtered_items.append(item)

    valid_records: list[RawTourPlace] = []
    missing_image_count = 0
    invalid_coord_count = 0
    other_filtered_count = 0
    skipped_existing_count = 0
    per_type_counts: dict[str, int] = {}
    existing_set = existing_content_ids or set()

    for item in filtered_items:
        cid = str(item.get("contentid") or "").strip()
        ctype = str(item.get("contenttypeid") or "12").strip()
        if limit_per_type is not None and per_type_counts.get(ctype, 0) >= limit_per_type:
            continue
        if cid and cid in existing_set:
            skipped_existing_count += 1
            continue
        common = DRY_RUN_SAMPLE_COMMON_BY_ID.get(cid, {})
        intro = DRY_RUN_SAMPLE_INTRO_BY_ID.get(cid, {})
        if require_image and not (
            normalize_image_url(common.get("firstimage") or item.get("firstimage"))
            or normalize_image_url(common.get("firstimage2") or item.get("firstimage2"))
        ):
            missing_image_count += 1
            continue
        merged = merge_tour_responses(item, common, intro)
        if merged is None:
            coords = parse_and_validate_coordinates(
                item.get("mapy") if item.get("mapy") not in (None, "") else common.get("mapy"),
                item.get("mapx") if item.get("mapx") not in (None, "") else common.get("mapx"),
                area_code=str(item.get("areacode") or common.get("areacode") or "") or None,
            )
            if coords is None:
                invalid_coord_count += 1
            else:
                other_filtered_count += 1
            continue
        valid_records.append(merged)
        per_type_counts[ctype] = per_type_counts.get(ctype, 0) + 1

    return (
        valid_records,
        len(filtered_items),
        missing_image_count,
        invalid_coord_count,
        other_filtered_count,
        skipped_existing_count,
    )


def _is_fatal_tour_auth_error(exc: TourAPIError) -> bool:
    msg = str(exc).upper()
    return any(
        marker in msg
        for marker in (
            "SERVICE_KEY",
            "SERVICE KEY",
            "HTTP 401",
            "HTTP 403",
            "인증",
            "UNREGISTERED",
        )
    )


def run_pipeline(
    *,
    area_codes: list[str] | None = None,
    sigungu_codes: list[str] | None = None,
    preset: str = "capital",
    content_types: list[str] | None = None,
    arrange: str = DEFAULT_ARRANGE,
    max_pages: int = DEFAULT_MAX_PAGES,
    require_image: bool = False,
    limit: int | None = None,
    limit_per_type: int | None = None,
    dry_run: bool = False,
    skip_existing: bool | None = None,
    skip_existing_missions: bool = False,
    mission_batch_size: int = 5,
    mission_delay: float = 1.0,
    tour_delay: float = 0.15,
    max_retries: int = 3,
    output_json: Path | None = None,
    tour_client: TourAPIClient | None = None,
    mission_generator: GeminiMissionGenerator | None = None,
    repository: SupabasePlacesRepository | None = None,
    existing_content_ids_override: set[str] | list[str] | None = None,
    existing_missions_override: dict[str, list[str]] | None = None,
) -> PipelineSummary:
    """TourAPI 4.0 수집 -> 정제·중복제거 -> Gemini 사진 미션 생성 -> Supabase upsert 전체 파이프라인."""
    load_dotenv(BACKEND_DIR / ".env", override=False)
    settings = get_settings()

    active_content_types = content_types or list(DEFAULT_CONTENT_TYPES)
    resolved_arrange = (arrange or DEFAULT_ARRANGE).strip().upper()
    resolved_max_pages = max(1, max_pages)
    summary = PipelineSummary(dry_run=dry_run)

    # `--skip-existing` 기본값은 True (기존 `--skip-existing-missions` 단독 호출 하위 호환 유지)
    resolved_skip_existing = (not skip_existing_missions) if skip_existing is None else skip_existing

    # 수집 수량 상한 계산 (`--limit-per-type` 지정 시 전역 기본 30건 캡을 걸지 않음)
    effective_per_type_limit = limit_per_type if (limit_per_type is not None and limit_per_type > 0) else None
    if limit is not None and limit > 0:
        effective_total_limit: int | None = limit
    elif effective_per_type_limit is None:
        effective_total_limit = 30
    else:
        effective_total_limit = None

    # -------------------------------------------------------------------------
    # Stage 0: Supabase 연결 및 기존 적재 tour_content_id 사전 조회 (--skip-existing)
    # -------------------------------------------------------------------------
    repo = repository
    owns_repo = False
    if repo is None and not dry_run:
        supabase_url = os.getenv("SUPABASE_URL") or settings.supabase_url
        supabase_key = (
            os.getenv("SUPABASE_SERVICE_ROLE_KEY")
            or settings.supabase_service_role_key
            or os.getenv("SUPABASE_ANON_KEY")
            or settings.supabase_anon_key
        )
        if supabase_url and supabase_key:
            repo = SupabasePlacesRepository(
                supabase_url=supabase_url,
                api_key=supabase_key,
                max_retries=max_retries,
            )
            owns_repo = True

    try:
        existing_content_ids: set[str] = {
            str(cid).strip() for cid in (existing_content_ids_override or ()) if str(cid).strip()
        }
        if resolved_skip_existing and repo is not None:
            fetched_ids = repo.fetch_existing_content_ids()
            existing_content_ids.update(fetched_ids)
            logger.info(
                "Supabase public.places 기존 적재 tour_content_id %d건 사전 조회 완료 (--skip-existing 활성)",
                len(existing_content_ids),
            )

        # ---------------------------------------------------------------------
        # Stage 1: Extract (TourAPI 4.0 페이지네이션 수집 또는 --dry-run 샘플)
        # ---------------------------------------------------------------------
        valid_records: list[RawTourPlace] = []
        if dry_run and tour_client is None:
            logger.info("[DRY-RUN] 내장 TourAPI 4.0 표준 샘플 JSON으로 파이프라인을 실행합니다.")
            (
                valid_records,
                raw_fetched,
                missing_images,
                invalid_coords,
                other_filtered,
                skipped_existing,
            ) = collect_dry_run_records(
                area_codes=area_codes,
                sigungu_codes=sigungu_codes,
                content_types=active_content_types,
                existing_content_ids=existing_content_ids if resolved_skip_existing else None,
                limit_per_type=effective_per_type_limit,
                require_image=require_image,
            )
            summary.raw_fetched = raw_fetched
            summary.filtered_missing_image = missing_images
            summary.filtered_invalid_coords = invalid_coords
            summary.filtered_other = other_filtered
            summary.skipped_existing_count = skipped_existing
        else:
            targets = resolve_collection_targets(
                area_codes=area_codes,
                sigungu_codes=sigungu_codes,
                preset=preset,
            )
            api_key = os.getenv("TOUR_API_KEY") or settings.tour_api_key
            base_url = os.getenv("TOUR_API_BASE_URL") or settings.tour_api_base_url
            owns_tour_client = tour_client is None
            client = tour_client or TourAPIClient(
                api_key=api_key,
                base_url=base_url,
                mobile_app=settings.tour_api_mobile_app,
                request_delay=tour_delay,
                max_retries=max_retries,
            )

            total_slots = max(1, len(targets) * len(active_content_types))
            if effective_per_type_limit is not None:
                slot_target = effective_per_type_limit
            else:
                slot_target = max(2, math.ceil(((effective_total_limit or 30) * 1.5) / total_slots))

            # 오버페칭: 기존 DB 스킵 및 필터링 탈락 이후에도 목표 신규 건수(slot_target)를 채울 수 있도록 넉넉하게 조회
            page_size = min(100, max(slot_target * 3, 40))
            seen_run_cids: set[str] = set()

            try:
                for ac, sc in targets:
                    for ctype in active_content_types:
                        if effective_total_limit is not None and len(valid_records) >= effective_total_limit * 2:
                            break

                        collected_for_slot = 0
                        seen_slot_cids: set[str] = set()
                        page_no = 1

                        while page_no <= resolved_max_pages and collected_for_slot < slot_target:
                            if effective_total_limit is not None and len(valid_records) >= effective_total_limit * 2:
                                break

                            logger.info(
                                "TourAPI areaBasedList2 조회: areaCode=%s, sigunguCode=%s, "
                                "contentTypeId=%s, arrange=%s, page=%d/%d, rows=%d (현재 확보 %d/%d)",
                                ac,
                                sc or "ALL",
                                ctype,
                                resolved_arrange,
                                page_no,
                                resolved_max_pages,
                                page_size,
                                collected_for_slot,
                                slot_target,
                            )
                            try:
                                items = client.fetch_area_based_list(
                                    area_code=ac,
                                    sigungu_code=sc,
                                    content_type_id=ctype,
                                    arrange=resolved_arrange,
                                    num_of_rows=page_size,
                                    page_no=page_no,
                                )
                                page_total_count = getattr(client, "last_total_count", None)
                            except TourAPIError as exc:
                                if _is_fatal_tour_auth_error(exc):
                                    raise
                                summary.failed_count += 1
                                logger.error(
                                    "TourAPI 목록 조회 실패 (areaCode=%s, sigunguCode=%s, type=%s, page=%d): %s",
                                    ac,
                                    sc or "ALL",
                                    ctype,
                                    page_no,
                                    mask_service_key(str(exc)),
                                )
                                break

                            if not items:
                                break

                            page_cids = [
                                str(it.get("contentid") or "").strip()
                                for it in items
                                if str(it.get("contentid") or "").strip()
                            ]
                            if page_cids and all(c in seen_slot_cids for c in page_cids):
                                break
                            seen_slot_cids.update(page_cids)

                            summary.raw_fetched += len(items)

                            for list_item in items:
                                if collected_for_slot >= slot_target:
                                    break
                                if effective_total_limit is not None and len(valid_records) >= effective_total_limit * 2:
                                    break

                                cid = str(list_item.get("contentid") or "").strip()
                                if not cid:
                                    summary.filtered_other += 1
                                    continue

                                # 1) 이미 Supabase에 적재된 장소는 상세 API 및 Gemini 호출을 즉시 스킵 (멱등성 보장)
                                if resolved_skip_existing and cid in existing_content_ids:
                                    summary.skipped_existing_count += 1
                                    continue

                                # 2) 이번 실행 내 중복 contentId는 상세 API 재호출 방지
                                if cid in seen_run_cids:
                                    summary.deduplicated_count += 1
                                    continue

                                # 3) 이미지 필수 필터 활성 시 대표 이미지 사전 확인 (불필요한 상세 API 호출 절약)
                                if require_image and not (
                                    normalize_image_url(list_item.get("firstimage"))
                                    or normalize_image_url(list_item.get("firstimage2"))
                                ):
                                    summary.filtered_missing_image += 1
                                    continue

                                # 4) 좌표 1차 사전 필터링 (불필요한 detailCommon2/detailIntro2 호출 절약)
                                pre_coords = parse_and_validate_coordinates(
                                    list_item.get("mapy"),
                                    list_item.get("mapx"),
                                    area_code=str(list_item.get("areacode") or ac) or None,
                                )
                                if pre_coords is None:
                                    summary.filtered_invalid_coords += 1
                                    continue

                                try:
                                    common = client.fetch_detail_common(cid, ctype)
                                    intro = client.fetch_detail_intro(cid, ctype)
                                except TourAPIError as exc:
                                    if _is_fatal_tour_auth_error(exc):
                                        raise
                                    summary.failed_count += 1
                                    logger.warning(
                                        "TourAPI 상세 조회 실패 (contentId=%s, type=%s): %s",
                                        cid,
                                        ctype,
                                        mask_service_key(str(exc)),
                                    )
                                    continue

                                merged = merge_tour_responses(
                                    list_item,
                                    common,
                                    intro,
                                    fallback_area_code=ac,
                                    fallback_sigungu_code=sc or "",
                                )
                                if merged is None:
                                    rechecked_coords = parse_and_validate_coordinates(
                                        list_item.get("mapy") if list_item.get("mapy") not in (None, "") else common.get("mapy"),
                                        list_item.get("mapx") if list_item.get("mapx") not in (None, "") else common.get("mapx"),
                                        area_code=str(list_item.get("areacode") or common.get("areacode") or ac) or None,
                                    )
                                    if rechecked_coords is None:
                                        summary.filtered_invalid_coords += 1
                                    else:
                                        summary.filtered_other += 1
                                    continue

                                if require_image and not (
                                    normalize_image_url(merged.first_image)
                                    or normalize_image_url(merged.first_image2)
                                ):
                                    summary.filtered_missing_image += 1
                                    continue

                                # 동일명·근접좌표(<=120m) 중복은 슬롯 목표 건수에 산입하지 않고 더 풍부한 메타데이터 유지
                                norm_title = _normalize_title_for_dedup(merged.title)
                                near_dup_idx: int | None = None
                                if norm_title:
                                    for idx, existing_rec in enumerate(valid_records):
                                        if norm_title == _normalize_title_for_dedup(existing_rec.title):
                                            if (
                                                haversine_km(
                                                    merged.lat,
                                                    merged.lng,
                                                    existing_rec.lat,
                                                    existing_rec.lng,
                                                )
                                                <= 0.12
                                            ):
                                                near_dup_idx = idx
                                                break
                                if near_dup_idx is not None:
                                    summary.deduplicated_count += 1
                                    seen_run_cids.add(cid)
                                    if _record_richness_score(merged) > _record_richness_score(
                                        valid_records[near_dup_idx]
                                    ):
                                        valid_records[near_dup_idx] = merged
                                    continue

                                seen_run_cids.add(cid)
                                valid_records.append(merged)
                                collected_for_slot += 1

                            if page_total_count is not None and page_no * page_size >= page_total_count:
                                break
                            page_no += 1

                        logger.info(
                            "슬롯 수집 완료 (areaCode=%s, sigunguCode=%s, contentTypeId=%s): 목표 %d건 중 %d건 확보",
                            ac,
                            sc or "ALL",
                            ctype,
                            slot_target,
                            collected_for_slot,
                        )
            finally:
                if owns_tour_client:
                    client.close()

        # ---------------------------------------------------------------------
        # Stage 2: Clean, Deduplicate & Map to `Place` Schema
        # ---------------------------------------------------------------------
        deduped_records, dup_count = deduplicate_tour_records(valid_records)
        summary.deduplicated_count += dup_count
        logger.info(
            "필터링 요약: 총 제외 %d건 (이미지 누락 %d, 좌표 이상치 %d, 중복 %d, 기타 필터 %d) / 기존 스킵 %d건",
            summary.filtered_excluded_count,
            summary.filtered_missing_image,
            summary.filtered_invalid_coords,
            summary.deduplicated_count,
            summary.filtered_other,
            summary.skipped_existing_count,
        )

        if effective_total_limit is not None:
            deduped_records = deduped_records[:effective_total_limit]

        ingested_places: list[IngestedPlace] = []
        for rec in deduped_records:
            try:
                ingested_places.append(transform_to_ingested_place(rec))
            except Exception as exc:
                summary.failed_count += 1
                logger.warning("장소 스키마 매핑 실패 (contentId=%s): %s", rec.content_id, exc)
        summary.mapped_count = len(ingested_places)

        # ---------------------------------------------------------------------
        # Stage 3: Existing Mission Lookup (`--skip-existing-missions`) & Gemini Batch Generation
        # ---------------------------------------------------------------------
        existing_missions: dict[str, list[str]] = dict(existing_missions_override or {})
        if skip_existing_missions and repo is not None and ingested_places:
            cids = [item.tour_content_id for item in ingested_places]
            fetched_existing = repo.fetch_existing_missions(cids)
            existing_missions.update(fetched_existing)

        need_missions: list[IngestedPlace] = []
        for item in ingested_places:
            if skip_existing_missions and item.tour_content_id in existing_missions:
                item.place.mission_prompts = list(existing_missions[item.tour_content_id])
                summary.missions_skipped += 1
            else:
                need_missions.append(item)

        if need_missions:
            if mission_generator is not None:
                generated_map = mission_generator.generate_for_places(need_missions)
                for item in need_missions:
                    prompts = generated_map.get(item.place.id)
                    if prompts and len(prompts) >= 2:
                        item.place.mission_prompts = prompts
                        summary.missions_generated += 1
                    else:
                        item.place.mission_prompts = generate_fallback_missions(item.place)
                        summary.missions_fallback += 1
            elif dry_run:
                for item in need_missions:
                    item.place.mission_prompts = generate_fallback_missions(item.place)
                    summary.missions_fallback += 1
            else:
                gemini_key = os.getenv("GEMINI_API_KEY") or settings.gemini_api_key
                gemini_model = os.getenv("GEMINI_MODEL") or settings.gemini_model or "gemini-3.5-flash-lite"
                if gemini_key:
                    generator = GeminiMissionGenerator(
                        api_key=gemini_key,
                        model=gemini_model,
                        batch_size=mission_batch_size,
                        delay_seconds=mission_delay,
                        max_retries=max_retries,
                    )
                    generated_map = generator.generate_for_places(
                        need_missions,
                        tolerate_batch_errors=True,
                    )
                    for item in need_missions:
                        prompts = generated_map.get(item.place.id)
                        if prompts and len(prompts) >= 2:
                            item.place.mission_prompts = prompts
                            summary.missions_generated += 1
                        else:
                            item.place.mission_prompts = generate_fallback_missions(item.place)
                            summary.missions_fallback += 1
                else:
                    logger.warning("GEMINI_API_KEY가 미설정되어 기본 맞춤형 사진 미션 폴백을 적용합니다.")
                    for item in need_missions:
                        item.place.mission_prompts = generate_fallback_missions(item.place)
                        summary.missions_fallback += 1

        # ---------------------------------------------------------------------
        # Stage 4: Load (Supabase PostgreSQL Upsert 또는 Dry-Run 검증)
        # ---------------------------------------------------------------------
        validated_places: list[IngestedPlace] = []
        rows: list[dict[str, Any]] = []
        for item in ingested_places:
            try:
                Place.model_validate(item.place.model_dump())
                validated_places.append(item)
                rows.append(item.to_supabase_row())
            except Exception as exc:
                summary.failed_count += 1
                logger.warning("Place Pydantic 최종 검증 실패 (id=%s): %s", item.place.id, exc)

        if dry_run:
            summary.upserted_count = len(rows)
            logger.info("[DRY-RUN] Supabase upsert 페이로드 %d건 검증 완료 (실제 DB 쓰기 생략)", len(rows))
        elif repo is not None:
            if not rows:
                logger.info(
                    "신규 Supabase upsert 대상 장소가 없습니다 (기존 스킵 %d건).",
                    summary.skipped_existing_count,
                )
            else:
                chunk_size = 50
                for start in range(0, len(rows), chunk_size):
                    chunk = rows[start : start + chunk_size]
                    try:
                        summary.upserted_count += repo.upsert_places(chunk, chunk_size=chunk_size)
                    except SupabaseUpsertError as exc:
                        err_msg = str(exc)
                        if "HTTP 401" in err_msg or "HTTP 403" in err_msg:
                            raise
                        summary.failed_count += len(chunk)
                        logger.error("Supabase 청크 upsert 실패 (%d건): %s", len(chunk), err_msg)
                logger.info("Supabase public.places 테이블에 %d건 upsert 완료", summary.upserted_count)
        else:
            logger.warning(
                "SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY가 미설정되어 DB 업서트를 건너뛰었습니다. "
                "(--output-json으로 로컬 파일 저장 가능)"
            )

        if output_json is not None:
            output_json.parent.mkdir(parents=True, exist_ok=True)
            output_json.write_text(
                json.dumps(rows, ensure_ascii=False, indent=2),
                encoding="utf-8",
            )
            logger.info("정제 결과 JSON 저장 완료: %s (%d건)", output_json, len(rows))

        summary.places = validated_places
        return summary
    finally:
        if owns_repo and repo is not None:
            repo.close()


# =============================================================================
# CLI 진입점
# =============================================================================
def _parse_csv_arg(value: str | None) -> list[str] | None:
    if not value:
        return None
    parts = [part.strip() for part in value.split(",") if part.strip()]
    return parts or None


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="한국관광공사 TourAPI 4.0 여행지·미션 사전 적재(ETL) 파이프라인",
    )
    parser.add_argument(
        "--area-code",
        type=str,
        default=None,
        help="TourAPI 지역코드 (예: 1=서울, 2=인천, 31=경기; 쉼표로 복수 지정 가능: 1,31)",
    )
    parser.add_argument(
        "--sigungu-code",
        type=str,
        default=None,
        help="TourAPI 시군구코드 (선택, 예: 서울 23=종로/16=성동, 경기 13=수원/27=파주)",
    )
    parser.add_argument(
        "--preset",
        type=str,
        choices=sorted(COLLECTION_PRESETS.keys()),
        default="capital",
        help="--area-code 미지정 시 사용할 수집 권역 프리셋 (기본: capital)",
    )
    parser.add_argument(
        "--content-types",
        type=str,
        default="12,14,39",
        help="수집할 TourAPI contentTypeId 목록 (기본: 12,14,39 = 관광지, 문화시설, 음식점/카페; 28=레포츠/체험 지원)",
    )
    parser.add_argument(
        "--arrange",
        type=lambda v: v.strip().upper(),
        choices=VALID_ARRANGE_OPTIONS,
        default=DEFAULT_ARRANGE,
        help=(
            "TourAPI areaBasedList2 정렬 옵션 "
            "(기본: Q=수정일순·대표이미지 필수, O=제목순·이미지 필수, R=생성일순·이미지 필수, "
            "A=제목순, C=수정일순, D=생성일순)"
        ),
    )
    parser.add_argument(
        "--max-pages",
        type=int,
        default=DEFAULT_MAX_PAGES,
        help="슬롯별 areaBasedList2 최대 조회 페이지 상한 (무한 루프 방지, 기본: 5)",
    )
    parser.add_argument(
        "--require-image",
        action=argparse.BooleanOptionalAction,
        default=False,
        help="대표 이미지(firstimage/firstimage2)가 없는 항목을 클라이언트 측에서 추가 필터링합니다 (기본: False).",
    )
    parser.add_argument(
        "--limit-per-type",
        type=int,
        default=None,
        help="대상 권역·contentTypeId별 신규 수집 상한 (대량 수집 시 권장, 예: 100)",
    )
    parser.add_argument(
        "--limit",
        type=int,
        default=None,
        help="전체 최종 적재 최대 장소 수 상한 (--limit-per-type 미지정 시 기본 30)",
    )
    parser.add_argument(
        "--skip-existing",
        action=argparse.BooleanOptionalAction,
        default=True,
        help="Supabase public.places에 이미 적재된 tour_content_id는 상세 API·Gemini 호출을 건너뜁니다 (기본: True, 해제: --no-skip-existing).",
    )
    parser.add_argument(
        "--skip-existing-missions",
        action="store_true",
        help="--no-skip-existing와 함께 사용 시, 기존 사진 미션이 있는 장소의 Gemini 호출만 건너뜁니다.",
    )
    parser.add_argument(
        "--mission-batch-size",
        type=int,
        default=5,
        help="Gemini 1회 요청당 처리할 장소 수 (기본: 5)",
    )
    parser.add_argument(
        "--mission-delay",
        type=float,
        default=1.0,
        help="Gemini 배치 요청 간 대기 시간(초) (Rate Limit 방지, 기본: 1.0)",
    )
    parser.add_argument(
        "--tour-delay",
        type=float,
        default=0.15,
        help="TourAPI 요청 간 대기 시간(초) (기본: 0.15)",
    )
    parser.add_argument(
        "--max-retries",
        type=int,
        default=3,
        help="429/일시적 네트워크 오류 시 지수 백오프 최대 재시도 횟수 (기본: 3)",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="API 키/외부 네트워크 없이 내장 TourAPI 4.0 표준 샘플 JSON으로 전체 파이프라인을 검증합니다.",
    )
    parser.add_argument(
        "--output-json",
        type=Path,
        default=None,
        help="정제된 장소 및 미션 JSON 결과를 저장할 파일 경로 (선택)",
    )
    parser.add_argument(
        "--verbose",
        action="store_true",
        help="상세 디버그 로그 출력",
    )
    return parser


def format_summary_report(summary: PipelineSummary) -> str:
    mode_label = "DRY-RUN (내장 표준 샘플)" if summary.dry_run else "LIVE (TourAPI 4.0 -> Supabase)"
    lines = [
        "============================================================",
        f"TravelMission TourAPI 4.0 ETL 실행 결과 [{mode_label}]",
        "============================================================",
        f"- 신규 Upsert 건수        : {summary.upserted_count}",
        f"- 기존 스킵 건수          : {summary.skipped_existing_count}",
        f"- 필터링 제외 건수        : {summary.filtered_excluded_count} "
        f"(이미지 누락 {summary.filtered_missing_image}, 좌표 이상치 {summary.filtered_invalid_coords}, "
        f"중복 {summary.deduplicated_count}, 기타 필터 {summary.filtered_other})",
        f"- 실패 건수               : {summary.failed_count}",
        "------------------------------------------------------------",
        f"- 원본 수집 건수          : {summary.raw_fetched}",
        f"- 스키마 정제 완료        : {summary.mapped_count}",
        f"- Gemini 미션 신규 생성   : {summary.missions_generated}",
        f"- 기존 미션 재사용(스킵)  : {summary.missions_skipped}",
        f"- 오프라인 폴백 미션 적용 : {summary.missions_fallback}",
    ]
    if summary.places:
        lines.append("------------------------------------------------------------")
        lines.append("적재 대상 장소 미리보기 (상위 5건):")
        for item in summary.places[:5]:
            p = item.place
            parking_label = (
                "주차 불가/미확인"
                if p.parking_walk_min is None
                else ("자체주차(0분)" if p.parking_walk_min == 0 else f"주차 도보 {p.parking_walk_min}분")
            )
            lines.append(
                f"  • [{p.region_slug} / {p.cluster}] {p.name} ({p.category}, "
                f"영업 {p.operating_hours}, 휴무 {p.closed_days or '없음'}, "
                f"{parking_label}, 미션 {len(p.mission_prompts)}개)"
            )
    lines.append("============================================================")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = build_arg_parser()
    args = parser.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
    )
    mask_filter = ServiceKeyMaskingFilter()
    for handler in logging.getLogger().handlers:
        handler.addFilter(mask_filter)
    logging.getLogger("httpx").addFilter(mask_filter)

    try:
        summary = run_pipeline(
            area_codes=_parse_csv_arg(args.area_code),
            sigungu_codes=_parse_csv_arg(args.sigungu_code),
            preset=args.preset,
            content_types=_parse_csv_arg(args.content_types),
            arrange=args.arrange,
            max_pages=args.max_pages,
            require_image=args.require_image,
            limit=args.limit,
            limit_per_type=args.limit_per_type,
            dry_run=args.dry_run,
            skip_existing=args.skip_existing,
            skip_existing_missions=args.skip_existing_missions,
            mission_batch_size=args.mission_batch_size,
            mission_delay=args.mission_delay,
            tour_delay=args.tour_delay,
            max_retries=args.max_retries,
            output_json=args.output_json,
        )
    except (TourAPIError, SupabaseUpsertError, RuntimeError) as exc:
        logger.error("파이프라인 실행 중단: %s", mask_service_key(str(exc)))
        return 1

    print(format_summary_report(summary))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
