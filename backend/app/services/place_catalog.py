"""Supabase `public.places` + 서울 5개 시드(`seed_places_seoul.py`) 통합 카탈로그 서비스.

- Supabase `public.places` 테이블에 적재된 공공데이터(TourAPI 4.0) 장소가 있으면 우선 함께 조회합니다.
- DB 미설정, 네트워크 오류, 또는 해당 권역 데이터가 부족(< 5개)할 경우
  기존 `seed_places_seoul.py` 시드 데이터로 자연스럽게 폴백·보강합니다.
- 키워드 검색(`/api/v1/regions/search`)과 3장 랜덤 카드 후보(`/api/v1/regions/random-candidates`)
  및 동선 최적화(`route_optimizer.py`)가 모두 이 단일 카탈로그를 공유합니다.
"""

from __future__ import annotations

import logging
import random
import time
from dataclasses import dataclass, field
from typing import Any, Callable

import httpx

from app.core.config import get_settings
from app.data.seed_places_seoul import PLACES_BY_REGION as SEED_PLACES_BY_REGION
from app.data.seed_regions import PILOT_SEOUL_REGIONS
from app.models.region import (
    Coordinates,
    DestinationCardCandidate,
    PreviewSpot,
    RandomDestinationCandidatesResponse,
    Region,
    RegionSearchResponse,
)
from app.models.route import (
    PartySize,
    Place,
    PlaceCategory,
    TransportMode,
    TripDuration,
    WalkDifficulty,
)

logger = logging.getLogger("travel_mission.place_catalog")

CACHE_TTL_SECONDS = 60.0
MIN_DB_PLACES_WITHOUT_FALLBACK = 5
SUPABASE_FETCH_TIMEOUT_SECONDS = 1.5

# 권역별 카드 비주얼 테마 & 매력 문구 & 검색 별칭 & 공식 TourAPI 4.0 대표 실제 사진 URL
REGION_CARD_META: dict[str, dict[str, Any]] = {
    "seochon-buamdong": {
        "theme": "hanokIndigo",
        "tagline": "인왕산 자락 한옥 골목과 미술관 산책",
        "default_hero_image_url": "https://tong.visitkorea.or.kr/cms/resource/98/3487598_image2_1.jpg",
        "aliases": ("서촌", "부암동", "경복궁", "통인", "통인시장", "효자동", "체부동", "옥인동", "인왕산", "대림미술관"),
    },
    "seongsu-seoulforest": {
        "theme": "forestEmerald",
        "tagline": "감각적인 팝업과 초록빛 서울숲의 하루",
        "default_hero_image_url": "https://tong.visitkorea.or.kr/cms/resource_photo/99/3580599_image2_1.jpg",
        "aliases": ("성수", "성수동", "서울숲", "뚝섬", "연무장", "성동구", "성수카페"),
    },
    "yeonnam-mangwon": {
        "theme": "sunsetCoral",
        "tagline": "경의선숲길 소품샵부터 망원시장 미식까지",
        "default_hero_image_url": "https://tong.visitkorea.or.kr/cms/resource/29/4067529_image2_1.jpg",
        "aliases": ("연남", "연남동", "망원", "망원동", "망원시장", "홍대", "경의선숲길", "망리단길", "한강", "마포"),
    },
    "jamsil-songridangil": {
        "theme": "lakeSapphire",
        "tagline": "석촌호수 윤슬과 디저트 골목 감성 코스",
        "default_hero_image_url": "https://tong.visitkorea.or.kr/cms/resource_photo/10/2907610_image2_1.jpg",
        "aliases": ("잠실", "송리단길", "석촌호수", "석촌", "송파", "방이동", "롯데월드", "올림픽공원"),
    },
    "ikseon-euljiro": {
        "theme": "retroAmber",
        "tagline": "레트로 한옥 골목과 힙지로 노포의 반전 매력",
        "default_hero_image_url": "https://tong.visitkorea.or.kr/cms/resource/54/3497254_image2_1.jpg",
        "aliases": ("익선동", "익선", "을지로", "힙지로", "종로3가", "세운상가", "인사동", "낙원동", "충무로"),
    },
}

# TourAPI 기반 확장 권역 한글 명칭/도시/테마 매핑
DYNAMIC_REGION_DISPLAY: dict[str, dict[str, Any]] = {
    "seoul-gangnam": {
        "name": "강남·압구정",
        "name_en": "Gangnam & Apgujeong",
        "city": "서울특별시",
        "theme": "lakeSapphire",
        "tagline": "세련된 문화 공간과 트렌디한 미식이 어우러진 도심 산책",
        "tags": ["강남", "압구정", "가로수길", "도심문화"],
        "aliases": ("강남", "강남구", "압구정", "신사", "가로수길", "논현", "청담", "코엑스", "삼성동"),
    },
    "seoul-yongsan": {
        "name": "용산·이태원",
        "name_en": "Yongsan & Itaewon",
        "city": "서울특별시",
        "theme": "forestEmerald",
        "tagline": "국립박물관 정원과 남산 자락 감성 골목 탐험",
        "tags": ["용산", "이태원", "국립중앙박물관", "해방촌"],
        "aliases": ("용산", "용산구", "이태원", "한남동", "해방촌", "경리단길", "국립중앙박물관", "용리단길"),
    },
    "seoul-gwanak": {
        "name": "관악·샤로수길",
        "name_en": "Gwanak & Sharosu-gil",
        "city": "서울특별시",
        "theme": "forestEmerald",
        "tagline": "관악산 숲길과 개성 넘치는 샤로수길 로컬 맛집 코스",
        "tags": ["관악산", "샤로수길", "로컬맛집", "숲길산책"],
        "aliases": ("관악", "관악구", "관악산", "샤로수길", "서울대입구", "낙성대", "신림"),
    },
    "seoul-seocho": {
        "name": "서초·반포",
        "name_en": "Seocho & Banpo",
        "city": "서울특별시",
        "theme": "lakeSapphire",
        "tagline": "반포한강공원 노을과 예술의전당 문화 산책",
        "tags": ["서초", "반포한강", "세빛섬", "야경"],
        "aliases": ("서초", "서초구", "반포", "양재", "예술의전당", "서래마을"),
    },
    "seoul-yeongdeungpo": {
        "name": "여의도·문래",
        "name_en": "Yeouido & Mullae",
        "city": "서울특별시",
        "theme": "retroAmber",
        "tagline": "한강 공원 피크닉과 문래창작촌 공방 골목 투어",
        "tags": ["여의도", "문래창작촌", "한강", "공방"],
        "aliases": ("영등포", "여의도", "문래", "문래동", "선유도", "더현대"),
    },
    "seoul-seongbuk": {
        "name": "성북·혜화",
        "name_en": "Seongbuk & Hyehwa",
        "city": "서울특별시",
        "theme": "hanokIndigo",
        "tagline": "한양도성 성곽길과 고즈넉한 성북동 문화 산책",
        "tags": ["성북동", "성곽길", "미술관", "한옥"],
        "aliases": ("성북", "성북구", "성북동", "혜화", "낙산공원", "길상사"),
    },
    "incheon-jung": {
        "name": "인천 개항장·차이나타운",
        "name_en": "Incheon Open Port & Chinatown",
        "city": "인천광역시",
        "theme": "sunsetCoral",
        "tagline": "근대 개항장 거리와 바다 노을이 어우러진 항구 산책",
        "tags": ["개항장", "차이나타운", "월미도", "바다노을"],
        "aliases": ("인천", "개항장", "차이나타운", "월미도", "신포"),
    },
    "incheon-yeonsu": {
        "name": "인천 송도·센트럴파크",
        "name_en": "Incheon Songdo Central Park",
        "city": "인천광역시",
        "theme": "lakeSapphire",
        "tagline": "수변 공원과 미래도시 야경이 펼쳐지는 도심 산책",
        "tags": ["송도", "센트럴파크", "수변산책", "야경"],
        "aliases": ("송도", "연수구", "센트럴파크", "인천송도"),
    },
    "gyeonggi-suwon": {
        "name": "수원 화성·행리단길",
        "name_en": "Suwon Hwaseong & Haenggung",
        "city": "경기도",
        "theme": "hanokIndigo",
        "tagline": "유네스코 성곽길과 행궁동 감성 카페 투어",
        "tags": ["수원화성", "행리단길", "성곽산책", "한옥카페"],
        "aliases": ("수원", "화성", "행궁동", "행리단길", "팔달문"),
    },
    "gyeonggi-paju": {
        "name": "파주 헤이리·출판도시",
        "name_en": "Paju Heyri & Book City",
        "city": "경기도",
        "theme": "forestEmerald",
        "tagline": "건축 예술과 북카페가 숨 쉬는 감성 드라이브",
        "tags": ["헤이리", "출판도시", "북카페", "드라이브"],
        "aliases": ("파주", "헤이리", "출판도시", "임진각", "마장호수"),
    },
    "gyeonggi-gapyeong": {
        "name": "가평 자라섬·아침고요",
        "name_en": "Gapyeong Jarasum & Morning Calm",
        "city": "경기도",
        "theme": "forestEmerald",
        "tagline": "북한강 숲길과 정원에서 만나는 자연 리프레시",
        "tags": ["가평", "자라섬", "수목원", "자연힐링"],
        "aliases": ("가평", "자라섬", "남이섬", "아침고요수목원", "청평"),
    },
    "gangwon-gangneung": {
        "name": "강릉 안목·경포",
        "name_en": "Gangneung Anmok & Gyeongpo",
        "city": "강원특별자치도",
        "theme": "lakeSapphire",
        "tagline": "동해 파도 소리와 커피거리의 여유로운 바다 여행",
        "tags": ["강릉", "안목해변", "커피거리", "바다산책"],
        "aliases": ("강릉", "안목", "경포대", "경포", "초당", "강원", "동해바다"),
    },
    "busan-haeundae": {
        "name": "부산 해운대·광안리",
        "name_en": "Busan Haeundae & Gwangalli",
        "city": "부산광역시",
        "theme": "lakeSapphire",
        "tagline": "푸른 해변 산책로와 오션뷰 카페·미식 코스",
        "tags": ["부산", "해운대", "광안리", "오션뷰"],
        "aliases": ("부산", "해운대", "광안리", "달맞이길", "송정", "전포"),
    },
}

DURATION_LABELS: dict[TripDuration, str] = {
    "dayTrip": "약 6~7시간 당일 코스",
    "oneNightTwoDays": "1박 2일 주말 코스",
    "twoNightsThreeDays": "2박 3일 여유 탐방",
    "fourNightsFiveDays": "4박 5일 풀코스 완주",
}

DURATION_TO_DAYS_COUNT: dict[TripDuration, int] = {
    "dayTrip": 1,
    "oneNightTwoDays": 2,
    "twoNightsThreeDays": 3,
    "fourNightsFiveDays": 5,
}

RELATIONSHIP_REASON_LABELS: dict[str, str] = {
    "soloHealing": "혼자 천천히 쉬어가기 좋은 감성 코스",
    "soloGourmet": "혼밥·로컬 미식과 디저트까지 알찬 구성",
    "soloPhotoWalk": "골목 스냅과 건축 뷰가 빛나는 출사 동선",
    "coupleDate": "분위기 있는 산책과 감성 카페가 이어지는 데이트",
    "friendsTrip": "사진 미션과 핫플 탐방이 즐거운 친구 코스",
    "parentsCare": "이동 부담은 줄이고 볼거리를 꽉 채운 효도 동선",
    "familyTrip": "온 가족이 함께 걷고 머물기 편한 구성",
    "friendsGathering": "대화하기 좋은 아지트와 맛집 중심 루트",
    "groupSocial": "여럿이 협동 미션을 즐기기 좋은 넓은 스팟",
    "workshopMT": "팀 빌딩과 리프레시를 함께 챙기는 단체 코스",
}

PILOT_REGION_BY_SLUG: dict[str, Region] = {r.slug: r for r in PILOT_SEOUL_REGIONS}


@dataclass
class CatalogSnapshot:
    loaded_at: float
    db_loaded: bool
    places_by_region: dict[str, list[Place]] = field(default_factory=dict)
    places_by_id: dict[str, Place] = field(default_factory=dict)
    source_by_region: dict[str, str] = field(default_factory=dict)
    image_url_by_place_id: dict[str, str] = field(default_factory=dict)
    address_by_place_id: dict[str, str] = field(default_factory=dict)
    regions_by_slug: dict[str, Region] = field(default_factory=dict)
    ordered_region_slugs: list[str] = field(default_factory=list)


_catalog_cache: CatalogSnapshot | None = None
_custom_supabase_fetcher: Callable[[], list[dict[str, Any]]] | None = None


def set_supabase_places_fetcher(
    fetcher: Callable[[], list[dict[str, Any]]] | None,
) -> None:
    """테스트에서 Supabase `public.places` 조회 함수를 주입하거나 초기화합니다."""
    global _custom_supabase_fetcher
    _custom_supabase_fetcher = fetcher
    invalidate_catalog_cache()


def invalidate_catalog_cache() -> None:
    """메모리 캐시를 비워 다음 조회 시 최신 DB/시드 카탈로그를 재구성합니다."""
    global _catalog_cache
    _catalog_cache = None


def _fetch_supabase_place_rows_default() -> list[dict[str, Any]]:
    """Supabase PostgREST API로 `public.places` 레코드를 조회합니다.

    환경 변수가 미설정이거나 네트워크 오류 시 예외를 발생시키지 않고 빈 리스트를 반환합니다.
    """
    settings = get_settings()
    base_url = settings.supabase_url.strip().rstrip("/")
    api_key = (
        settings.supabase_service_role_key.strip()
        or settings.supabase_anon_key.strip()
    )
    if not base_url or not api_key:
        return []

    url = f"{base_url}/rest/v1/places"
    headers = {
        "apikey": api_key,
        "Authorization": f"Bearer {api_key}",
        "Accept": "application/json",
    }
    params = {
        "select": (
            "id,region_slug,cluster,name,category,meal_slot,lat,lng,address,image_url,"
            "stay_minutes,parking_walk_min,parking_note,walk_difficulty,operating_hours,"
            "closed_days,break_time,is_large_venue,signature,description,tags,mission_prompts"
        ),
        "limit": "1000",
    }

    try:
        with httpx.Client(timeout=SUPABASE_FETCH_TIMEOUT_SECONDS) as client:
            resp = client.get(url, headers=headers, params=params)
            if resp.status_code != 200:
                logger.warning(
                    "Supabase public.places query returned HTTP %s; falling back to seed data.",
                    resp.status_code,
                )
                return []
            payload = resp.json()
            if isinstance(payload, list):
                return [row for row in payload if isinstance(row, dict)]
            return []
    except Exception as exc:
        logger.debug("Supabase public.places fetch skipped/failed (%s); using seed fallback.", exc)
        return []


def _coerce_string_list(value: Any) -> list[str]:
    if isinstance(value, list):
        return [str(item).strip() for item in value if str(item).strip()]
    return []


def _row_to_place(row: dict[str, Any]) -> tuple[Place, str | None, str] | None:
    """Supabase `public.places` 행을 `Place` 모델과 (image_url, address)로 안전 변환합니다."""
    try:
        place_id = str(row.get("id") or "").strip()
        region_slug = str(row.get("region_slug") or "").strip()
        name = str(row.get("name") or "").strip()
        if not place_id or not region_slug or not name:
            return None

        lat = float(row["lat"])
        lng = float(row["lng"])
        if not (33.0 <= lat <= 38.7 and 124.5 <= lng <= 132.0):
            return None

        raw_category = str(row.get("category") or "attraction").strip()
        category: PlaceCategory = (
            raw_category if raw_category in ("attraction", "cafe", "restaurant") else "attraction"  # type: ignore[assignment]
        )

        raw_meal = row.get("meal_slot")
        meal_slot = raw_meal if raw_meal in ("lunch", "dinner", "both") else None
        if category == "restaurant" and meal_slot is None:
            meal_slot = "both"

        raw_walk = str(row.get("walk_difficulty") or "easy").strip()
        walk_difficulty: WalkDifficulty = (
            raw_walk if raw_walk in ("easy", "moderate", "hill") else "easy"  # type: ignore[assignment]
        )

        raw_stay = row.get("stay_minutes", 60)
        stay_minutes = max(15, min(240, int(raw_stay)))

        raw_parking = row.get("parking_walk_min")
        parking_walk_min: int | None = None
        if raw_parking is not None:
            parking_walk_min = max(0, min(30, int(raw_parking)))

        signature = str(row.get("signature") or "").strip() or f"{name} 대표 스팟"
        description = str(row.get("description") or "").strip() or f"{name}에서 즐기는 로컬 여행 스팟"
        operating_hours = str(row.get("operating_hours") or "10:00-21:00").strip()
        if "-" not in operating_hours:
            operating_hours = "10:00-21:00"

        missions = _coerce_string_list(row.get("mission_prompts"))
        if len(missions) < 2:
            fallback_prompts = [
                f"{name}의 {signature}이(가) 잘 보이도록 현장 인증샷 남기기",
                f"{name} 입구 또는 대표 포토존에서 동행자와 함께 스냅 한 컷 찍기",
            ]
            for prompt in fallback_prompts:
                if prompt not in missions:
                    missions.append(prompt)

        place = Place(
            id=place_id,
            region_slug=region_slug,
            cluster=str(row.get("cluster") or f"{region_slug}-core").strip(),
            parking_walk_min=parking_walk_min,
            parking_note=str(row.get("parking_note") or "인근 공영주차장 이용").strip(),
            walk_difficulty=walk_difficulty,
            operating_hours=operating_hours,
            closed_days=_coerce_string_list(row.get("closed_days")),
            break_time=str(row["break_time"]).strip() if row.get("break_time") else None,
            is_large_venue=bool(row.get("is_large_venue", False)),
            name=name,
            category=category,
            meal_slot=meal_slot,
            lat=lat,
            lng=lng,
            stay_minutes=stay_minutes,
            signature=signature,
            description=description,
            tags=_coerce_string_list(row.get("tags")),
            mission_prompts=missions,
        )

        raw_image = str(row.get("image_url") or "").strip()
        if raw_image.startswith("http://"):
            raw_image = "https://" + raw_image[len("http://"):]
        image_url = raw_image if raw_image.startswith("https://") else None
        address = str(row.get("address") or "").strip()
        return place, image_url, address
    except Exception:
        return None


def _synthesize_dynamic_region(
    slug: str,
    region_id: int,
    places: list[Place],
    address_by_place_id: dict[str, str],
) -> Region:
    """서울 5개 파일럿 외 Supabase `public.places`에 적재된 권역 메타데이터를 생성합니다."""
    meta = DYNAMIC_REGION_DISPLAY.get(slug)
    avg_lat = round(sum(p.lat for p in places) / len(places), 4)
    avg_lng = round(sum(p.lng for p in places) / len(places), 4)

    districts: list[str] = []
    for p in places:
        addr = address_by_place_id.get(p.id, "")
        tokens = addr.split()
        if len(tokens) >= 2:
            district = " ".join(tokens[:2])
            if district not in districts:
                districts.append(district)
        if len(districts) >= 3:
            break

    if meta:
        name = meta["name"]
        name_en = meta["name_en"]
        city = meta["city"]
        summary = meta["tagline"]
        tags = list(meta["tags"])
    else:
        pretty = slug.replace("-", " ").title()
        name = pretty
        name_en = pretty
        city = districts[0].split()[0] if districts else "대한민국"
        summary = f"{name} 일대의 명소·카페·맛집을 연결하는 로컬 미션 여행 권역"
        tags = ["로컬탐방", "포토미션", "카페투어", "맛집"]

    if not districts:
        districts = [city]

    return Region(
        id=region_id,
        slug=slug,
        name=name,
        name_en=name_en,
        city=city,
        districts=districts,
        summary=summary,
        tags=tags,
        center=Coordinates(lat=avg_lat, lng=avg_lng),
        is_pilot=False,
    )


def _build_catalog_snapshot() -> CatalogSnapshot:
    fetcher = _custom_supabase_fetcher or _fetch_supabase_place_rows_default
    try:
        db_rows = fetcher()
    except Exception as exc:
        logger.debug("Place catalog fetcher failed (%s); falling back to seed.", exc)
        db_rows = []

    db_places_by_region: dict[str, list[Place]] = {}
    image_url_by_place_id: dict[str, str] = {}
    address_by_place_id: dict[str, str] = {}

    for row in db_rows:
        parsed = _row_to_place(row)
        if parsed is None:
            continue
        place, image_url, address = parsed
        db_places_by_region.setdefault(place.region_slug, []).append(place)
        if image_url:
            image_url_by_place_id[place.id] = image_url
        if address:
            address_by_place_id[place.id] = address

    places_by_region: dict[str, list[Place]] = {}
    places_by_id: dict[str, Place] = {}
    source_by_region: dict[str, str] = {}
    regions_by_slug: dict[str, Region] = {}
    ordered_slugs: list[str] = []

    # 1. 서울 5개 핵심 파일럿 권역: DB 우선 병합 + 부족 시 기존 시드로 자연스럽게 보강/폴백
    for pilot_region in PILOT_SEOUL_REGIONS:
        slug = pilot_region.slug
        seed_list = list(SEED_PLACES_BY_REGION.get(slug, []))
        db_list = db_places_by_region.get(slug, [])

        if db_list:
            merged: list[Place] = []
            seen_ids: set[str] = set()
            seen_names: set[str] = set()

            # DB 장소를 먼저 반영하되, 카테고리 균형과 이동수단 제약 안전성을 위해 시드 데이터와 자연스럽게 보강
            for p in db_list:
                norm_name = p.name.replace(" ", "").lower()
                if p.id not in seen_ids and norm_name not in seen_names:
                    merged.append(p)
                    seen_ids.add(p.id)
                    seen_names.add(norm_name)

            if len(merged) < MIN_DB_PLACES_WITHOUT_FALLBACK or not _has_balanced_categories(merged):
                for s in seed_list:
                    norm_name = s.name.replace(" ", "").lower()
                    if s.id not in seen_ids and norm_name not in seen_names:
                        merged.append(s)
                        seen_ids.add(s.id)
                        seen_names.add(norm_name)
                source_by_region[slug] = "hybrid_db_seed"
            else:
                # 시드 장소도 ID 조회/교체 호환성 확보를 위해 합쳐서 풍부한 풀 유지
                for s in seed_list:
                    norm_name = s.name.replace(" ", "").lower()
                    if s.id not in seen_ids and norm_name not in seen_names:
                        merged.append(s)
                        seen_ids.add(s.id)
                        seen_names.add(norm_name)
                source_by_region[slug] = "supabase_db"
        else:
            merged = seed_list
            source_by_region[slug] = "seed_fallback"

        places_by_region[slug] = merged
        for place in merged:
            places_by_id[place.id] = place
        regions_by_slug[slug] = pilot_region
        ordered_slugs.append(slug)

    # 2. Supabase `public.places`에만 존재하는 확장 권역(인천·경기·강원·부산 등) 동적 노출
    next_region_id = 100
    for slug, db_list in sorted(db_places_by_region.items()):
        if slug in regions_by_slug or not db_list:
            continue
        places_by_region[slug] = db_list
        for place in db_list:
            places_by_id[place.id] = place
        source_by_region[slug] = "supabase_db"
        regions_by_slug[slug] = _synthesize_dynamic_region(
            slug=slug,
            region_id=next_region_id,
            places=db_list,
            address_by_place_id=address_by_place_id,
        )
        ordered_slugs.append(slug)
        next_region_id += 1

    return CatalogSnapshot(
        loaded_at=time.monotonic(),
        db_loaded=bool(db_places_by_region),
        places_by_region=places_by_region,
        places_by_id=places_by_id,
        source_by_region=source_by_region,
        image_url_by_place_id=image_url_by_place_id,
        address_by_place_id=address_by_place_id,
        regions_by_slug=regions_by_slug,
        ordered_region_slugs=ordered_slugs,
    )


def _has_balanced_categories(places: list[Place]) -> bool:
    categories = {p.category for p in places}
    return {"attraction", "cafe", "restaurant"}.issubset(categories)


def get_catalog_snapshot(*, force_refresh: bool = False) -> CatalogSnapshot:
    global _catalog_cache
    now = time.monotonic()
    if (
        not force_refresh
        and _catalog_cache is not None
        and (now - _catalog_cache.loaded_at) < CACHE_TTL_SECONDS
    ):
        return _catalog_cache
    _catalog_cache = _build_catalog_snapshot()
    return _catalog_cache


def get_all_regions(*, include_dynamic_db: bool = True) -> list[Region]:
    snapshot = get_catalog_snapshot()
    if not include_dynamic_db:
        return list(PILOT_SEOUL_REGIONS)
    return [snapshot.regions_by_slug[slug] for slug in snapshot.ordered_region_slugs]


def get_region_by_slug(slug: str) -> Region | None:
    return get_catalog_snapshot().regions_by_slug.get(slug)


def get_places_for_region(region_slug: str) -> list[Place] | None:
    return get_catalog_snapshot().places_by_region.get(region_slug)


def get_place_by_id(place_id: str) -> Place | None:
    return get_catalog_snapshot().places_by_id.get(place_id)


def get_ordered_region_slugs() -> list[str]:
    return list(get_catalog_snapshot().ordered_region_slugs)


# =============================================================================
# 목적지 카드 빌더 & 키워드 검색 & 3장 랜덤 후보
# =============================================================================
def _pick_preview_spots(
    places: list[Place],
    image_url_by_place_id: dict[str, str],
) -> list[PreviewSpot]:
    """명소·카페·식당 균형을 고려해 최대 3곳의 대표 스팟 미리보기를 추출합니다."""
    chosen: list[Place] = []
    used_ids: set[str] = set()

    for category in ("attraction", "cafe", "restaurant"):
        candidates = [p for p in places if p.category == category and p.id not in used_ids]
        # 대표 이미지가 있는 스팟을 우선 배치
        candidates.sort(key=lambda p: (0 if p.id in image_url_by_place_id else 1))
        if candidates:
            chosen.append(candidates[0])
            used_ids.add(candidates[0].id)

    for p in places:
        if len(chosen) >= 3:
            break
        if p.id not in used_ids:
            chosen.append(p)
            used_ids.add(p.id)

    return [
        PreviewSpot(
            id=p.id,
            name=p.name,
            category=p.category,
            signature=p.signature,
            image_url=image_url_by_place_id.get(p.id),
        )
        for p in chosen[:3]
    ]


def _transport_fit_label(places: list[Place], transport: TransportMode) -> str:
    if not places:
        return "도보·대중교통 추천"

    if transport == "car":
        car_ready = sum(
            1 for p in places if p.parking_walk_min is not None and p.parking_walk_min <= 3
        )
        return f"주차 도보 3분 이내 스팟 {car_ready}곳 확보"
    if transport == "walking":
        easy_count = sum(1 for p in places if p.walk_difficulty != "hill")
        ratio = int(round((easy_count / len(places)) * 100))
        return f"도보 산책 최적 · 완만/평지 구간 {ratio}%"
    cluster_count = len({p.cluster for p in places})
    return f"핵심 생활권 {cluster_count}개 · 대중교통 환승 최소화"


def _recommendation_reason(
    region: Region,
    transport: TransportMode,
    relationship: str,
) -> str:
    rel_desc = RELATIONSHIP_REASON_LABELS.get(relationship, "취향에 맞춘 로컬 미션 코스")
    if transport == "car":
        return f"{region.name}의 주차 편한 핵심 스팟 위주로 {rel_desc}"
    if transport == "walking":
        return f"걸어서 즐기기 좋은 {region.name} 골목에 맞춘 {rel_desc}"
    return f"대중교통 접근성이 뛰어난 {region.name} 중심 {rel_desc}"


def build_destination_card(
    region: Region,
    snapshot: CatalogSnapshot,
    *,
    transport: TransportMode = "publicTransit",
    duration: TripDuration = "dayTrip",
    relationship: str = "coupleDate",
) -> DestinationCardCandidate:
    places = snapshot.places_by_region.get(region.slug, [])
    card_meta = REGION_CARD_META.get(region.slug) or DYNAMIC_REGION_DISPLAY.get(region.slug) or {}
    accent_theme = str(card_meta.get("theme") or "hanokIndigo")
    tagline = str(card_meta.get("tagline") or region.summary)

    preview_spots = _pick_preview_spots(places, snapshot.image_url_by_place_id)
    default_hero_url = card_meta.get("default_hero_image_url")
    hero_image_url = next(
        (spot.image_url for spot in preview_spots if spot.image_url),
        next(
            (snapshot.image_url_by_place_id[p.id] for p in places if p.id in snapshot.image_url_by_place_id),
            str(default_hero_url) if default_hero_url else None,
        ),
    )

    days_count = DURATION_TO_DAYS_COUNT.get(duration, 1)
    spots_per_day = min(6, max(4, len(places))) if places else 5
    estimated_spots = spots_per_day * days_count
    estimated_missions = estimated_spots

    return DestinationCardCandidate(
        region=region,
        tagline=tagline,
        recommendation_reason=_recommendation_reason(region, transport, relationship),
        hero_image_url=hero_image_url,
        accent_theme=accent_theme,
        estimated_spot_count=estimated_spots,
        estimated_mission_count=estimated_missions,
        estimated_duration_label=DURATION_LABELS.get(duration, "약 6~7시간 당일 코스"),
        transport_fit_label=_transport_fit_label(places, transport),
        preview_spots=preview_spots,
        data_source=snapshot.source_by_region.get(region.slug, "seed_fallback"),
    )


def _suggested_keywords(snapshot: CatalogSnapshot) -> list[str]:
    keywords: list[str] = []
    for slug in snapshot.ordered_region_slugs:
        region = snapshot.regions_by_slug[slug]
        # 짧은 대표 키워드 우선 노출 ("성수·서울숲" -> "성수"가 아니라 명확한 권역명 제공)
        keywords.append(region.name)
    return keywords[:8]


def _score_region_match(
    query_norm: str,
    query_tokens: list[str],
    region: Region,
    places: list[Place],
    address_by_place_id: dict[str, str],
) -> int:
    """사용자 검색어와 권역·소속 장소 간 관련도 점수를 계산합니다 (0이면 미매칭)."""
    score = 0
    meta = REGION_CARD_META.get(region.slug) or DYNAMIC_REGION_DISPLAY.get(region.slug) or {}
    aliases = tuple(str(a).lower() for a in meta.get("aliases", ()))

    name_lower = region.name.lower()
    name_compact = name_lower.replace("·", "").replace(" ", "")
    slug_lower = region.slug.lower()
    name_en_lower = region.name_en.lower()
    city_lower = region.city.lower()
    districts_text = " ".join(region.districts).lower()
    tags_text = " ".join(region.tags).lower()
    summary_lower = region.summary.lower()

    if query_norm in name_lower or query_norm in name_compact:
        score += 100
    if query_norm in slug_lower or query_norm in name_en_lower:
        score += 80
    if any(query_norm in alias or alias in query_norm for alias in aliases):
        score += 90
    if query_norm in districts_text or query_norm in tags_text:
        score += 65
    if query_norm in city_lower or query_norm in summary_lower:
        score += 35

    # 다중 단어 검색 토큰 매칭
    for token in query_tokens:
        if len(token) < 2:
            continue
        if token in name_lower or token in name_compact or any(token in a for a in aliases):
            score += 40
        elif token in districts_text or token in tags_text:
            score += 25

    # 소속 장소(Supabase public.places + 시드) 이름/주소 매칭
    place_hits = 0
    for p in places:
        addr = address_by_place_id.get(p.id, "").lower()
        p_name = p.name.lower()
        p_sig = p.signature.lower()
        if query_norm in p_name or (addr and query_norm in addr) or query_norm in p_sig:
            place_hits += 1
        elif any(len(tok) >= 2 and (tok in p_name or (addr and tok in addr)) for tok in query_tokens):
            place_hits += 1

    if place_hits > 0:
        score += min(60, place_hits * 20)

    return score


def search_destinations(
    query: str,
    *,
    transport: TransportMode = "publicTransit",
    duration: TripDuration = "dayTrip",
    party_size: PartySize = "duo",  # noqa: ARG001 - 확장 여지 유지
    relationship: str = "coupleDate",
) -> RegionSearchResponse:
    """사용자 입력 키워드로 Supabase `public.places` + 시드 권역을 검색·매칭합니다."""
    snapshot = get_catalog_snapshot()
    cleaned = query.strip()
    suggestions = _suggested_keywords(snapshot)

    if not cleaned:
        return RegionSearchResponse(
            query="",
            matched_count=0,
            matched_regions=[],
            suggested_keywords=suggestions,
            message="가고 싶은 동네나 여행지 이름을 입력해 보세요. 예: 성수, 서촌, 연남, 잠실, 을지로",
        )

    query_norm = cleaned.lower().replace("·", " ").strip()
    query_tokens = [tok for tok in query_norm.split() if tok]
    compact_query = query_norm.replace(" ", "")

    scored: list[tuple[int, int, Region]] = []
    for idx, slug in enumerate(snapshot.ordered_region_slugs):
        region = snapshot.regions_by_slug[slug]
        places = snapshot.places_by_region.get(slug, [])
        match_score = max(
            _score_region_match(query_norm, query_tokens, region, places, snapshot.address_by_place_id),
            _score_region_match(compact_query, query_tokens, region, places, snapshot.address_by_place_id),
        )
        if match_score > 0:
            scored.append((match_score, -idx, region))

    scored.sort(key=lambda item: (-item[0], -item[1]))

    matched_cards = [
        build_destination_card(
            region,
            snapshot,
            transport=transport,
            duration=duration,
            relationship=relationship,
        )
        for _, _, region in scored
    ]

    if not matched_cards:
        return RegionSearchResponse(
            query=cleaned,
            matched_count=0,
            matched_regions=[],
            suggested_keywords=suggestions,
            message=(
                f"'{cleaned}'와 바로 일치하는 큐레이션 여행지가 아직 없어요. "
                "아래 추천 키워드를 탭하거나 다른 동네 이름으로 검색해 보세요."
            ),
        )

    return RegionSearchResponse(
        query=cleaned,
        matched_count=len(matched_cards),
        matched_regions=matched_cards,
        suggested_keywords=suggestions,
        message=None,
    )


def pick_random_destination_candidates(
    *,
    transport: TransportMode = "publicTransit",
    duration: TripDuration = "dayTrip",
    party_size: PartySize = "duo",
    relationship: str = "coupleDate",
    count: int = 3,
    variation_seed: int | None = None,
    exclude_slugs: list[str] | None = None,
) -> RandomDestinationCandidatesResponse:
    """조건에 어울리는 서로 다른 N개(기본 3개)의 랜덤 여행지 후보 카드를 반환합니다."""
    snapshot = get_catalog_snapshot()
    all_regions = [snapshot.regions_by_slug[slug] for slug in snapshot.ordered_region_slugs]
    target_count = max(1, min(count, len(all_regions)))
    resolved_seed = (
        variation_seed
        if variation_seed is not None
        else random.SystemRandom().randint(1, 999_999)
    )
    rng = random.Random(resolved_seed)

    excluded = set(exclude_slugs or [])
    preferred_pool = [r for r in all_regions if r.slug not in excluded]
    fallback_pool = [r for r in all_regions if r.slug in excluded]

    def _region_affinity(region: Region) -> float:
        places = snapshot.places_by_region.get(region.slug, [])
        if not places:
            return 0.0
        rel_hits = sum(1 for p in places if relationship in p.tags)
        transport_bonus = 0.0
        if transport == "car":
            car_ok = sum(1 for p in places if p.parking_walk_min is not None and p.parking_walk_min <= 3)
            transport_bonus = (car_ok / len(places)) * 2.0
        elif transport == "walking":
            easy_ok = sum(1 for p in places if p.walk_difficulty != "hill")
            transport_bonus = (easy_ok / len(places)) * 2.0
        if party_size == "largeGroup":
            transport_bonus += sum(0.3 for p in places if p.is_large_venue)
        # 시드 기반 노이즈를 더해 매 셔플마다 신선한 3장 조합 보장
        return (rel_hits / len(places)) * 1.5 + transport_bonus + rng.uniform(0.0, 4.5)

    preferred_pool.sort(key=lambda r: -_region_affinity(r))
    fallback_pool.sort(key=lambda r: -_region_affinity(r))

    selected: list[Region] = []
    seen_slugs: set[str] = set()
    for pool in (preferred_pool, fallback_pool):
        for region in pool:
            if len(selected) >= target_count:
                break
            if region.slug not in seen_slugs:
                selected.append(region)
                seen_slugs.add(region.slug)

    cards = [
        build_destination_card(
            region,
            snapshot,
            transport=transport,
            duration=duration,
            relationship=relationship,
        )
        for region in selected
    ]

    overall_source = (
        "supabase_db"
        if snapshot.db_loaded and all(c.data_source == "supabase_db" for c in cards)
        else ("hybrid_db_seed" if snapshot.db_loaded else "seed_fallback")
    )

    return RandomDestinationCandidatesResponse(
        count=len(cards),
        variation_seed=resolved_seed,
        data_source=overall_source,
        candidates=cards,
    )
