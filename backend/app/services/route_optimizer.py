"""Google OR-Tools 기반 다일 동선 최적화 및 이동수단별 현실 제약 엔진.

핵심 제약 규칙:
1. 공통 (1차 → 2차): 이동수단과 무관하게 도보 5분 내외(<= 0.35km)의 같은 클러스터 내 인접 장소로 배정.
2. 대중교통(publicTransit): 기본은 클러스터 내 도보 이동(< 0.70km). 0.70km 이상(도보 10분 이상) 구간만
   대중교통 이동을 허용하되, OR-Tools Dimension 제약으로 하루 최대 2회 이하로 제한.
3. 자동차(car): `parking_walk_min`이 3분 이내(0~3분)인 장소만 목적지 후보로 필터링.
4. 도보 전용(walking): 모든 연속 목적지 간 이동 거리가 1.40km 이내, 도보 20분 이내인 장소만 선정.
5. 식사 시간대: 식당은 점심(11:30~13:15), 저녁(17:15~19:30) 시간 창에 배치.
"""

from __future__ import annotations

import math
import random
from ortools.constraint_solver import pywrapcp, routing_enums_pb2

from app.data.seed_places_seoul import PLACES_BY_REGION
from app.services.place_catalog import (
    get_ordered_region_slugs,
    get_place_by_id,
    get_places_for_region,
    get_region_by_slug,
)
from app.models.route import (
    CoordinatePoint,
    DayRoute,
    PartySize,
    Place,
    RouteRecommendRequest,
    RouteRecommendResponse,
    RouteStop,
    RouteSwapRequest,
    RouteSwapResponse,
    SegmentTravelMode,
    SwapCandidate,
    TransportMode,
    TripDuration,
)

# 현실 이동 제약 상수
FIRST_TO_SECOND_MAX_KM = 0.35       # 1차 → 2차 도보 5분 내외
TRANSIT_WALK_THRESHOLD_KM = 0.70    # 도보 10분 이상(>= 700m)일 때만 대중교통 허용
MAX_TRANSIT_HOPS_PER_DAY = 2        # 대중교통 하루 최대 1~2회
MAX_CAR_PARKING_WALK_MIN = 3        # 자동차 주차장 도보 3분 이내
MAX_WALKING_LEG_KM = 1.40           # 도보 전용 연속 구간 최대 1.4km
MAX_WALKING_LEG_MIN = 20            # 도보 전용 연속 구간 최대 20분

DAY_CAPACITY_MINUTES = 720          # 10:00 ~ 22:00
MAX_SLACK_MINUTES = 240

DURATION_TO_DAYS: dict[TripDuration, int] = {
    "dayTrip": 1,
    "oneNightTwoDays": 2,
    "twoNightsThreeDays": 3,
    "fourNightsFiveDays": 5,
}

REGION_ORDER: list[str] = [
    "seochon-buamdong",
    "seongsu-seoulforest",
    "yeonnam-mangwon",
    "jamsil-songridangil",
    "ikseon-euljiro",
]


def haversine_km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """두 위경도 좌표 사이의 도보/도로 보정 거리(km, 직선거리 × 1.20)를 반환합니다."""
    r = 6371.0
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    d_phi = math.radians(lat2 - lat1)
    d_lambda = math.radians(lng2 - lng1)
    a = (
        math.sin(d_phi / 2) ** 2
        + math.cos(phi1) * math.cos(phi2) * math.sin(d_lambda / 2) ** 2
    )
    straight_km = 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a))
    return round(straight_km * 1.20, 2)


def estimate_walk_minutes(distance_km: float) -> int:
    """도보 이동 시간(분) 계산 (평균 시속 4.2km/h)."""
    if distance_km <= 0.01:
        return 0
    return max(2, int(round((distance_km / 4.2) * 60)))


def segment_travel_info(
    from_place: Place,
    to_place: Place,
    transport: TransportMode,
    leg_index: int,
) -> tuple[float, int, SegmentTravelMode]:
    """연속된 두 장소 사이의 (거리 km, 이동 시간 분, 실제 이동 방식)을 계산합니다."""
    dist_km = haversine_km(from_place.lat, from_place.lng, to_place.lat, to_place.lng)
    if dist_km <= 0.01:
        return 0.0, 0, "walk"

    walk_min = estimate_walk_minutes(dist_km)

    # 1차 → 2차(leg_index == 1)는 이동수단과 무관하게 같은 클러스터 도보 이동
    if leg_index == 1 and from_place.cluster == to_place.cluster and dist_km <= FIRST_TO_SECOND_MAX_KM:
        return dist_km, min(5, walk_min), "walk"

    if transport == "walking":
        return dist_km, walk_min, "walk"

    if transport == "publicTransit":
        if dist_km < TRANSIT_WALK_THRESHOLD_KM:
            return dist_km, walk_min, "walk"
        transit_min = max(7, int(round((dist_km / 14.0) * 60)) + 5)
        return dist_km, transit_min, "transit"

    # car: 아주 가까운 같은 클러스터 구간(<= 0.35km)은 도보, 그 외 차량 이동
    if from_place.cluster == to_place.cluster and dist_km <= FIRST_TO_SECOND_MAX_KM:
        return dist_km, min(5, walk_min), "walk"
    car_min = max(5, int(round((dist_km / 20.0) * 60)) + 4)
    return dist_km, car_min, "car"


def parse_start_minutes(start_time: str) -> int:
    try:
        hour_str, minute_str = start_time.split(":")
        return int(hour_str) * 60 + int(minute_str)
    except ValueError:
        return 10 * 60


def format_minutes(total_minutes: int) -> str:
    clamped = total_minutes % (24 * 60)
    return f"{clamped // 60:02d}:{clamped % 60:02d}"


def _region_display_name(region_slug: str) -> str:
    region = get_region_by_slug(region_slug)
    if region is not None:
        return region.name
    return "서촌·부암동"


def _filter_by_transport(places: list[Place], transport: TransportMode) -> list[Place]:
    """이동수단별 1차 장소 후보 필터링."""
    if transport == "car":
        return [
            p for p in places
            if p.parking_walk_min is not None and p.parking_walk_min <= MAX_CAR_PARKING_WALK_MIN
        ]
    return list(places)


def _parse_operating_window_minutes(operating_hours: str) -> tuple[int, int]:
    """'HH:MM-HH:MM' 문자열을 (오픈 분, 마감 분) 튜플로 변환합니다."""
    try:
        open_str, close_str = operating_hours.split("-", 1)
        o_h, o_m = open_str.strip().split(":")
        c_h, c_m = close_str.strip().split(":")
        open_min = int(o_h) * 60 + int(o_m)
        close_min = int(c_h) * 60 + int(c_m)
        if close_min <= open_min:
            close_min = 24 * 60
        return open_min, close_min
    except ValueError:
        return 0, 24 * 60


def _pick_mission_prompt(place: Place, seed_offset: int = 0) -> str:
    """장소별 사진 미션 풀에서 시드 기반으로 개성 있는 미션 문구를 선택합니다."""
    if place.mission_prompts:
        idx = abs(seed_offset) % len(place.mission_prompts)
        return place.mission_prompts[idx]
    return f"{place.name}에서 {place.signature}이(가) 잘 보이도록 현장 인증샷 남기기"


def _affinity_score(
    place: Place,
    relationship: str,
    party_size: PartySize = "duo",
    transport: TransportMode = "walking",
) -> float:
    score = 3.0 if relationship in place.tags else 0.0

    # 인원 규모별 현실 선호 보정
    if party_size == "solo" and any(t in place.tags for t in ("soloHealing", "soloPhotoWalk", "soloGourmet")):
        score += 1.2
    elif party_size == "largeGroup":
        if place.is_large_venue or any(t in place.tags for t in ("groupSocial", "workshopMT")):
            score += 1.5
        if place.parking_walk_min == 0:
            score += 0.6
    elif party_size == "smallGroup" and any(t in place.tags for t in ("familyTrip", "friendsGathering")):
        score += 0.8

    # 도보 이동 시 부모님 효도·가족 여행은 급경사 언덕(hill)에 부드러운 페널티 부여
    if transport == "walking" and place.walk_difficulty == "hill":
        if relationship in ("parentsCare", "familyTrip"):
            score -= 1.5
        else:
            score -= 0.3

    return score


def _variation_jitter(
    place_id: str,
    rng: random.Random | None,
    magnitude: float = 2.6,
) -> float:
    if rng is None:
        return 0.0
    # place_id를 함께 섞어 결정적 다양성 보너스 계산
    local_seed = sum((idx + 1) * ord(ch) for idx, ch in enumerate(place_id)) + rng.randint(0, 10_000)
    return random.Random(local_seed).uniform(0.0, magnitude)


def _is_valid_first_pair(first: Place, second: Place) -> bool:
    if first.id == second.id:
        return False
    if first.cluster != second.cluster:
        return False
    return haversine_km(first.lat, first.lng, second.lat, second.lng) <= FIRST_TO_SECOND_MAX_KM


def _is_walkable_leg(a: Place, b: Place) -> bool:
    dist = haversine_km(a.lat, a.lng, b.lat, b.lng)
    return dist <= MAX_WALKING_LEG_KM and estimate_walk_minutes(dist) <= MAX_WALKING_LEG_MIN


def _walkable_component_from(seed: Place, pool: list[Place]) -> list[Place]:
    """도보 전용 제약(연속 <= 1.4km, <= 20분)으로 도달 가능한 연결 컴포넌트를 찾습니다."""
    visited: dict[str, Place] = {seed.id: seed}
    queue: list[Place] = [seed]
    while queue:
        curr = queue.pop(0)
        for cand in pool:
            if cand.id not in visited and _is_walkable_leg(curr, cand):
                visited[cand.id] = cand
                queue.append(cand)
    return list(visited.values())


def _select_day_places(
    region_slug: str,
    transport: TransportMode,
    relationship: str,
    party_size: PartySize = "duo",
    variation_seed: int | None = None,
    exclude_place_ids: set[str] | None = None,
    start_min_of_day: int = 10 * 60,
) -> tuple[list[Place], tuple[str, str], str | None, str | None]:
    """단일 일차에 배치할 장소(5~6개)와 1차→2차 클러스터 앵커 쌍, 점심/저녁 식당 ID를 선별합니다."""
    raw_pool = get_places_for_region(region_slug) or PLACES_BY_REGION.get(
        region_slug, PLACES_BY_REGION["seochon-buamdong"]
    )
    base_pool = _filter_by_transport(raw_pool, transport)
    if len(base_pool) < 2:
        # DB 확장 권역에서 주차 가능 장소가 극소수일 때는 해당 권역 전체 풀로 안전 폴백
        base_pool = list(raw_pool) if len(raw_pool) >= 2 else _filter_by_transport(
            PLACES_BY_REGION["seochon-buamdong"], transport
        )

    # 제외 요청 장소는 제약 충족이 가능한 범위에서 우선 제외
    excluded = exclude_place_ids or set()
    filtered_pool = [p for p in base_pool if p.id not in excluded]
    pool = filtered_pool if len(filtered_pool) >= 5 else base_pool

    rng = random.Random(variation_seed) if variation_seed is not None else None
    jitter_by_id = {p.id: _variation_jitter(p.id, rng) for p in pool}

    def rank_score(place: Place, extra_bonus: float = 0.0) -> float:
        return _affinity_score(place, relationship, party_size, transport) + extra_bonus + jitter_by_id[place.id]

    def morning_open_bonus(place: Place) -> float:
        open_min, _ = _parse_operating_window_minutes(place.operating_hours)
        return 0.9 if open_min <= start_min_of_day + 60 else -0.4

    # 1차(오전 명소) → 2차(같은 클러스터 350m 이내 점심 식당 또는 인접 명소) 앵커 쌍 후보 수집
    attractions = [p for p in pool if p.category == "attraction"]
    lunch_restaurants = [p for p in pool if p.category == "restaurant" and p.meal_slot in ("lunch", "both")]

    # 우선순위 1: 오전 명소 -> 같은 클러스터 <= 350m 점심 식당 쌍 모두 수집 후 점수로 선택
    primary_pairs: list[tuple[float, Place, Place]] = []
    for attr in attractions:
        for rest in lunch_restaurants:
            if _is_valid_first_pair(attr, rest):
                pair_score = (
                    rank_score(attr, morning_open_bonus(attr))
                    + rank_score(rest, 1.0 if rest.meal_slot == "lunch" else 0.0)
                )
                primary_pairs.append((pair_score, attr, rest))

    anchor_pair: tuple[Place, Place] | None = None
    if primary_pairs:
        primary_pairs.sort(key=lambda item: (-item[0], item[1].lat, item[2].lat))
        if variation_seed is not None and len(primary_pairs) > 1:
            # 상위 다양성 후보군에서 시드별 앵커 분산
            top_window = primary_pairs[: min(len(primary_pairs), 4)]
            chosen_tuple = top_window[variation_seed % len(top_window)]
            anchor_pair = (chosen_tuple[1], chosen_tuple[2])
        else:
            anchor_pair = (primary_pairs[0][1], primary_pairs[0][2])

    # 우선순위 2: 같은 클러스터 <= 350m 임의의 (명소 -> 다른 장소)
    if anchor_pair is None:
        secondary_pairs: list[tuple[float, Place, Place]] = []
        for attr in attractions:
            for other in pool:
                if _is_valid_first_pair(attr, other):
                    secondary_pairs.append((rank_score(attr, morning_open_bonus(attr)) + rank_score(other), attr, other))
        if secondary_pairs:
            secondary_pairs.sort(key=lambda item: (-item[0], item[1].lat))
            pick_idx = (variation_seed % min(len(secondary_pairs), 3)) if variation_seed is not None else 0
            anchor_pair = (secondary_pairs[pick_idx][1], secondary_pairs[pick_idx][2])

    # 우선순위 3: 같은 클러스터 <= 350m 임의 쌍
    if anchor_pair is None:
        for a in pool:
            for b in pool:
                if _is_valid_first_pair(a, b):
                    anchor_pair = (a, b)
                    break
            if anchor_pair:
                break

    # 우선순위 3.5: 신규 DB 권역(300m 격자 경계)에서 클러스터 문자열이 다르더라도 실제 거리 <= 350m인 쌍 우선
    if anchor_pair is None:
        close_pairs: list[tuple[float, Place, Place]] = []
        for a in pool:
            for b in pool:
                if a.id == b.id:
                    continue
                if haversine_km(a.lat, a.lng, b.lat, b.lng) <= FIRST_TO_SECOND_MAX_KM:
                    bonus = 1.5 if (a.category == "attraction" and b.category == "restaurant") else (
                        0.8 if a.category == "attraction" else 0.0
                    )
                    close_pairs.append((rank_score(a, morning_open_bonus(a)) + rank_score(b, bonus), a, b))
        if close_pairs:
            close_pairs.sort(key=lambda item: (-item[0], item[1].lat, item[2].lat))
            pick_idx = (variation_seed % min(len(close_pairs), 3)) if variation_seed is not None else 0
            anchor_pair = (close_pairs[pick_idx][1], close_pairs[pick_idx][2])

    if anchor_pair is None:
        # 극단적 예외 방어: 가장 가까운 2개 선택
        pair_candidates = sorted(
            [(a, b, haversine_km(a.lat, a.lng, b.lat, b.lng)) for a in pool for b in pool if a.id != b.id],
            key=lambda x: x[2],
        )
        anchor_pair = (pair_candidates[0][0], pair_candidates[0][1])

    first_place, second_place = anchor_pair

    # 도보 전용이면 앵커에서 도보 20분(1.4km) 체인으로 연결 가능한 장소들만 후보로 제한
    effective_pool = _walkable_component_from(first_place, pool) if transport == "walking" else pool

    chosen: list[Place] = [first_place, second_place]
    chosen_ids: set[str] = {first_place.id, second_place.id}

    # 점심 식당 확정
    lunch_place: Place | None = second_place if second_place.category == "restaurant" else None
    if lunch_place is None:
        avail_lunch = [
            p for p in effective_pool
            if p.id not in chosen_ids and p.category == "restaurant" and p.meal_slot in ("lunch", "both")
        ]
        if avail_lunch:
            avail_lunch.sort(
                key=lambda p: (
                    -rank_score(p, 1.0 if p.meal_slot == "lunch" else 0.0),
                    haversine_km(second_place.lat, second_place.lng, p.lat, p.lng),
                )
            )
            lunch_place = avail_lunch[0]
            chosen.append(lunch_place)
            chosen_ids.add(lunch_place.id)

    # 저녁 식당 확정 (점심과 다른 식당)
    avail_dinner = [
        p for p in effective_pool
        if p.id not in chosen_ids and p.category == "restaurant" and p.meal_slot in ("dinner", "both")
    ]
    dinner_place: Place | None = None
    if avail_dinner:
        avail_dinner.sort(
            key=lambda p: (
                -rank_score(p, 1.2 if p.meal_slot == "dinner" else 0.0),
                -p.lat,
            )
        )
        dinner_place = avail_dinner[0]
        chosen.append(dinner_place)
        chosen_ids.add(dinner_place.id)

    # 카페 1곳 확정
    avail_cafes = [p for p in effective_pool if p.id not in chosen_ids and p.category == "cafe"]
    if avail_cafes:
        avail_cafes.sort(
            key=lambda p: (
                -rank_score(p),
                haversine_km(second_place.lat, second_place.lng, p.lat, p.lng),
            )
        )
        chosen.append(avail_cafes[0])
        chosen_ids.add(avail_cafes[0].id)

    # 남은 명소 채우기 (최대 총 6개, 도보 연결성이 적은 지역은 가능한 최대치)
    avail_attractions = [
        p for p in effective_pool
        if p.id not in chosen_ids and p.category == "attraction"
    ]
    avail_attractions.sort(
        key=lambda p: (
            -rank_score(p),
            haversine_km(first_place.lat, first_place.lng, p.lat, p.lng),
        )
    )
    for attr in avail_attractions:
        if len(chosen) >= 6:
            break
        chosen.append(attr)
        chosen_ids.add(attr.id)

    # 도보 전용인데 선택된 6개 중 일부가 점심/저녁으로 바로 이어질 수 없도록 고립된 경우,
    # 중간 브릿지 장소가 있으면 포함하거나 고립되지 않게 유효 서브셋 정리
    if transport == "walking":
        chosen = _prune_to_walkable_subset(chosen, first_place.id, second_place.id, effective_pool)

    return (
        chosen,
        (first_place.id, second_place.id),
        lunch_place.id if lunch_place and lunch_place.id in {p.id for p in chosen} else None,
        dinner_place.id if dinner_place and dinner_place.id in {p.id for p in chosen} else None,
    )


def _prune_to_walkable_subset(
    chosen: list[Place],
    first_id: str,
    second_id: str,
    effective_pool: list[Place],
) -> list[Place]:
    """도보 전용에서 chosen 내부가 연속 1.4km/20분 체인으로 이어질 수 있도록 보장합니다."""
    # chosen이 내부적으로 연결되어 있는지 확인 (서촌 남쪽 -> 수성동 계곡(브릿지) -> 부암동)
    by_id = {p.id: p for p in chosen}
    first = by_id[first_id]
    reachable = _walkable_component_from(first, chosen)
    if len(reachable) == len(chosen):
        return chosen

    # 만약 chosen 사이에 빠진 브릿지 장소가 effective_pool에 있으면 하나 교체해서 연결
    reachable_ids = {p.id for p in reachable}
    unreachable = [p for p in chosen if p.id not in reachable_ids]
    bridges = [
        cand for cand in effective_pool
        if cand.id not in by_id
        and any(_is_walkable_leg(cand, r) for r in reachable)
        and any(_is_walkable_leg(cand, u) for u in unreachable)
    ]
    if bridges:
        bridge = bridges[0]
        # 앵커와 식당이 아닌 여유 명소가 있으면 교체, 아니면 추가
        replaceable = [
            p for p in chosen
            if p.id not in (first_id, second_id) and p.category == "attraction" and p.id in reachable_ids
        ]
        updated = list(chosen)
        if len(updated) >= 6 and replaceable:
            updated.remove(replaceable[-1])
        updated.append(bridge)
        if len(_walkable_component_from(first, updated)) == len(updated):
            return updated

    # 브릿지가 없다면 연결된 컴포넌트만 유지 (도보 20분/1.4km 엄격 준수)
    # 단, 광역 권역(예: 경기 외곽)에서 가장 가까운 2곳조차 1.4km 초과이면 최소 2곳([first, second]) 유지
    if len(reachable) < 2 and second_id in by_id and second_id not in reachable_ids:
        return [first, by_id[second_id]]
    return reachable


def _slot_label_for_place(
    place: Place,
    arrival_min_of_day: int,
    lunch_id: str | None,
    dinner_id: str | None,
) -> str:
    if place.id == lunch_id:
        return "점심 식사"
    if place.id == dinner_id:
        return "저녁 식사"
    if place.category == "restaurant":
        return "점심 식사" if arrival_min_of_day < 15 * 60 else "저녁 식사"
    if place.category == "cafe":
        return "카페 휴식"
    if arrival_min_of_day < 12 * 60:
        return "오전 산책"
    if arrival_min_of_day < 16 * 60:
        return "오후 탐방"
    return "노을·저녁 산책"


def _solve_day_with_ortools(
    places: list[Place],
    anchor_pair_ids: tuple[str, str],
    lunch_id: str | None,
    dinner_id: str | None,
    transport: TransportMode,
    start_min_of_day: int,
) -> tuple[list[tuple[Place, int]], str]:
    """Google OR-Tools로 이동 거리 최소화 + 1→2차 클러스터 고정 + 식사 시간 창 + 이동수단 제약을 풉니다."""
    node_count = len(places) + 1  # 0 = virtual depot, 1..n = places
    id_to_node = {place.id: idx for idx, place in enumerate(places, start=1)}

    distance_matrix = [[0] * node_count for _ in range(node_count)]
    travel_matrix = [[0] * node_count for _ in range(node_count)]
    transit_hop_matrix = [[0] * node_count for _ in range(node_count)]

    for i in range(1, node_count):
        for j in range(1, node_count):
            if i == j:
                continue
            p_from = places[i - 1]
            p_to = places[j - 1]
            dist_km = haversine_km(p_from.lat, p_from.lng, p_to.lat, p_to.lng)
            walk_min = estimate_walk_minutes(dist_km)

            # 이동 거리 비용 (meter) + 대중교통일 때 클러스터 점프 억제 가중치
            cost_m = int(round(dist_km * 1000))
            if transport == "publicTransit" and dist_km >= TRANSIT_WALK_THRESHOLD_KM:
                transit_hop_matrix[i][j] = 1
                cost_m += 450  # 클러스터 내 도보 이동을 강하게 선호

            # 도보 전용일 때 1.4km 초과 또는 20분 초과 간선은 금지 처리
            if transport == "walking" and (dist_km > MAX_WALKING_LEG_KM or walk_min > MAX_WALKING_LEG_MIN):
                cost_m = 10_000_000

            distance_matrix[i][j] = cost_m

            if transport == "walking":
                travel_matrix[i][j] = walk_min
            elif transport == "publicTransit":
                travel_matrix[i][j] = (
                    walk_min if dist_km < TRANSIT_WALK_THRESHOLD_KM
                    else max(7, int(round((dist_km / 14.0) * 60)) + 5)
                )
            else:
                travel_matrix[i][j] = (
                    min(5, walk_min)
                    if p_from.cluster == p_to.cluster and dist_km <= FIRST_TO_SECOND_MAX_KM
                    else max(5, int(round((dist_km / 20.0) * 60)) + 4)
                )

    manager = pywrapcp.RoutingIndexManager(node_count, 1, 0)
    routing = pywrapcp.RoutingModel(manager)
    solver = routing.solver()

    def distance_callback(from_index: int, to_index: int) -> int:
        return distance_matrix[manager.IndexToNode(from_index)][manager.IndexToNode(to_index)]

    transit_dist_idx = routing.RegisterTransitCallback(distance_callback)
    routing.SetArcCostEvaluatorOfAllVehicles(transit_dist_idx)

    # 1. 공통 제약: 1차 → 2차 같은 클러스터 350m 이내 앵커 쌍 강제 고정
    first_node = id_to_node.get(anchor_pair_ids[0])
    second_node = id_to_node.get(anchor_pair_ids[1])
    if first_node is not None and second_node is not None:
        # 도보 전용인데 광역 권역 특성상 1차→2차 간선 자체가 1.4km 초과이면 제약 폴백으로 안전 위임
        if transport == "walking" and distance_matrix[first_node][second_node] >= 10_000_000:
            fallback_ordered = _build_constrained_fallback_order(
                places=places,
                anchor_pair_ids=anchor_pair_ids,
                lunch_id=lunch_id,
                dinner_id=dinner_id,
                transport=transport,
            )
            return _build_sequential_schedule(
                ordered_places=fallback_ordered,
                transport=transport,
                start_min_of_day=start_min_of_day,
                lunch_id=lunch_id,
                dinner_id=dinner_id,
            ), "CONSTRAINED_FALLBACK"
        first_routing_idx = manager.NodeToIndex(first_node)
        second_routing_idx = manager.NodeToIndex(second_node)
        solver.Add(routing.NextVar(routing.Start(0)) == first_routing_idx)
        solver.Add(routing.NextVar(first_routing_idx) == second_routing_idx)

    # 2. 도보 전용 제약: 1.4km 또는 20분 초과 간선 도메인 제거 (엄격 적용)
    if transport == "walking":
        for i in range(1, node_count):
            from_idx = manager.NodeToIndex(i)
            for j in range(1, node_count):
                if i == j:
                    continue
                if distance_matrix[i][j] >= 10_000_000:
                    to_idx = manager.NodeToIndex(j)
                    routing.NextVar(from_idx).RemoveValue(to_idx)

    # 3. 대중교통 제약: 700m 이상 대중교통 이동 횟수 하루 최대 2회 이하
    if transport == "publicTransit":
        def transit_hop_callback(from_index: int, to_index: int) -> int:
            return transit_hop_matrix[manager.IndexToNode(from_index)][manager.IndexToNode(to_index)]

        hop_idx = routing.RegisterTransitCallback(transit_hop_callback)
        routing.AddDimension(
            hop_idx,
            0,  # slack_max
            MAX_TRANSIT_HOPS_PER_DAY,
            True,
            "TransitHops",
        )

    # 4. 시간 창 제약: 점심(11:30~13:15), 저녁(17:15~19:30)
    def time_callback(from_index: int, to_index: int) -> int:
        from_node = manager.IndexToNode(from_index)
        to_node = manager.IndexToNode(to_index)
        if from_node == 0 or to_node == 0:
            return 0
        return places[from_node - 1].stay_minutes + travel_matrix[from_node][to_node]

    transit_time_idx = routing.RegisterTransitCallback(time_callback)
    routing.AddDimension(
        transit_time_idx,
        MAX_SLACK_MINUTES,
        DAY_CAPACITY_MINUTES,
        True,
        "Time",
    )
    time_dimension = routing.GetDimensionOrDie("Time")

    lunch_start = max(30, (11 * 60 + 30) - start_min_of_day)
    lunch_end = max(lunch_start + 60, (13 * 60 + 15) - start_min_of_day)
    dinner_start = max(lunch_end + 120, (17 * 60 + 15) - start_min_of_day)
    dinner_end = max(dinner_start + 90, (19 * 60 + 30) - start_min_of_day)

    for idx, place in enumerate(places, start=1):
        routing_index = manager.NodeToIndex(idx)
        if place.id == lunch_id:
            time_dimension.CumulVar(routing_index).SetRange(lunch_start, lunch_end)
        elif place.id == dinner_id:
            time_dimension.CumulVar(routing_index).SetRange(dinner_start, dinner_end)
        elif place.category == "cafe" and place.id not in anchor_pair_ids:
            cafe_start = max(60, (13 * 60) - start_min_of_day)
            cafe_end = max(cafe_start + 120, (17 * 60 + 15) - start_min_of_day)
            time_dimension.CumulVar(routing_index).SetRange(cafe_start, cafe_end)
        else:
            time_dimension.CumulVar(routing_index).SetRange(0, dinner_start)

    time_dimension.SetSpanCostCoefficientForAllVehicles(1)

    search_params = pywrapcp.DefaultRoutingSearchParameters()
    search_params.first_solution_strategy = (
        routing_enums_pb2.FirstSolutionStrategy.PATH_CHEAPEST_ARC
    )
    search_params.local_search_metaheuristic = (
        routing_enums_pb2.LocalSearchMetaheuristic.GUIDED_LOCAL_SEARCH
    )
    search_params.time_limit.FromMilliseconds(120)

    solution = routing.SolveWithParameters(search_params)

    if solution:
        ordered_result: list[tuple[Place, int]] = []
        index = routing.Start(0)
        while not routing.IsEnd(index):
            node = manager.IndexToNode(index)
            if node != 0:
                arrival_offset = solution.Min(time_dimension.CumulVar(index))
                ordered_result.append((places[node - 1], start_min_of_day + arrival_offset))
            index = solution.Value(routing.NextVar(index))
        return ordered_result, "OPTIMAL_ORTOOLS"

    # 엄격 제약 준수 폴백 (1차→2차 앵커 유지 + 탐욕 최단거리 + 이동수단 제약 준수)
    fallback_ordered = _build_constrained_fallback_order(
        places=places,
        anchor_pair_ids=anchor_pair_ids,
        lunch_id=lunch_id,
        dinner_id=dinner_id,
        transport=transport,
    )
    return _build_sequential_schedule(
        ordered_places=fallback_ordered,
        transport=transport,
        start_min_of_day=start_min_of_day,
        lunch_id=lunch_id,
        dinner_id=dinner_id,
    ), "CONSTRAINED_FALLBACK"


def _build_constrained_fallback_order(
    places: list[Place],
    anchor_pair_ids: tuple[str, str],
    lunch_id: str | None,
    dinner_id: str | None,
    transport: TransportMode,
) -> list[Place]:
    by_id = {p.id: p for p in places}
    ordered: list[Place] = []
    for aid in anchor_pair_ids:
        if aid in by_id and by_id[aid] not in ordered:
            ordered.append(by_id[aid])
    if not ordered and places:
        ordered.append(places[0])
    ordered_ids = {p.id for p in ordered}
    remaining = [p for p in places if p.id not in ordered_ids]

    # 저녁 식당은 마지막에 배치하도록 분리
    dinner_place = by_id.get(dinner_id) if dinner_id and dinner_id not in anchor_pair_ids else None
    if dinner_place:
        remaining = [p for p in remaining if p.id != dinner_place.id]

    transit_hops = 0
    while remaining:
        curr = ordered[-1]
        candidates = remaining
        if transport == "walking":
            walkable = [p for p in remaining if _is_walkable_leg(curr, p)]
            if not walkable:
                break
            candidates = walkable
        elif transport == "publicTransit" and transit_hops >= MAX_TRANSIT_HOPS_PER_DAY:
            within_walk = [
                p for p in remaining
                if haversine_km(curr.lat, curr.lng, p.lat, p.lng) < TRANSIT_WALK_THRESHOLD_KM
            ]
            if within_walk:
                candidates = within_walk

        # 점심이 아직 안 들어왔다면 점심 우선
        if lunch_id and any(p.id == lunch_id for p in candidates):
            next_p = next(p for p in candidates if p.id == lunch_id)
        else:
            next_p = min(candidates, key=lambda p: haversine_km(curr.lat, curr.lng, p.lat, p.lng))

        dist = haversine_km(curr.lat, curr.lng, next_p.lat, next_p.lng)
        if transport == "publicTransit" and dist >= TRANSIT_WALK_THRESHOLD_KM:
            transit_hops += 1

        ordered.append(next_p)
        remaining.remove(next_p)

    if dinner_place:
        curr = ordered[-1]
        dist = haversine_km(curr.lat, curr.lng, dinner_place.lat, dinner_place.lng)
        can_add = True
        if transport == "walking" and not _is_walkable_leg(curr, dinner_place):
            can_add = False
        if transport == "publicTransit" and dist >= TRANSIT_WALK_THRESHOLD_KM and transit_hops >= MAX_TRANSIT_HOPS_PER_DAY:
            can_add = False
        if can_add:
            ordered.append(dinner_place)

    return ordered


def _build_sequential_schedule(
    ordered_places: list[Place],
    transport: TransportMode,
    start_min_of_day: int,
    lunch_id: str | None = None,
    dinner_id: str | None = None,
) -> list[tuple[Place, int]]:
    scheduled: list[tuple[Place, int]] = []
    current_time = start_min_of_day

    for idx, place in enumerate(ordered_places):
        if idx > 0:
            _, travel, _ = segment_travel_info(ordered_places[idx - 1], place, transport, idx)
            current_time += travel

        if place.id == lunch_id or (lunch_id is None and place.category == "restaurant" and idx <= len(ordered_places) // 2):
            current_time = max(current_time, 11 * 60 + 45)
        elif place.id == dinner_id or (dinner_id is None and place.category == "restaurant" and idx > len(ordered_places) // 2):
            current_time = max(current_time, 17 * 60 + 30)

        scheduled.append((place, current_time))
        current_time += place.stay_minutes

    return scheduled


def _assemble_day_route(
    day_number: int,
    region_slug: str,
    scheduled: list[tuple[Place, int]],
    transport: TransportMode,
    solver_status: str,
    lunch_id: str | None = None,
    dinner_id: str | None = None,
    variation_seed: int | None = None,
) -> DayRoute:
    stops: list[RouteStop] = []
    polyline: list[CoordinatePoint] = []
    total_distance = 0.0
    total_travel = 0
    total_stay = 0
    transit_hops = 0

    for order_idx, (place, arrival_min) in enumerate(scheduled, start=1):
        if order_idx == 1:
            dist_from_prev = 0.0
            travel_from_prev = 0
            travel_mode: SegmentTravelMode = "none"
        else:
            prev_place = scheduled[order_idx - 2][0]
            dist_from_prev, travel_from_prev, travel_mode = segment_travel_info(
                prev_place, place, transport, order_idx - 1
            )
            if travel_mode == "transit":
                transit_hops += 1

        departure_min = arrival_min + place.stay_minutes
        total_distance += dist_from_prev
        total_travel += travel_from_prev
        total_stay += place.stay_minutes

        mission_seed = (variation_seed or 0) + day_number * 7 + order_idx
        stops.append(
            RouteStop(
                order=order_idx,
                place=place,
                arrival_time=format_minutes(arrival_min),
                departure_time=format_minutes(departure_min),
                travel_minutes_from_prev=travel_from_prev,
                distance_km_from_prev=round(dist_from_prev, 2),
                travel_mode_from_prev=travel_mode,
                slot_label=_slot_label_for_place(place, arrival_min, lunch_id, dinner_id),
                recommended_mission=_pick_mission_prompt(place, seed_offset=mission_seed),
            )
        )
        polyline.append(CoordinatePoint(lat=place.lat, lng=place.lng))

    region_name = _region_display_name(region_slug)
    return DayRoute(
        day_number=day_number,
        day_title=f"{day_number}일차 · {region_name}",
        region_slug=region_slug,
        region_name=region_name,
        total_distance_km=round(total_distance, 2),
        total_travel_minutes=total_travel,
        total_stay_minutes=total_stay,
        transit_hop_count=transit_hops,
        solver_status=solver_status,
        stops=stops,
        route_polyline=polyline,
    )


def _regions_for_multiday(start_region_slug: str, day_count: int) -> list[str]:
    """1일차는 선택 권역, 2일차~N일차는 카탈로그 내 겹치지 않는 다른 권역을 순차 배정합니다."""
    available_slugs = get_ordered_region_slugs() or list(REGION_ORDER)
    if start_region_slug not in available_slugs:
        start_region_slug = "seochon-buamdong"
    if day_count <= 1:
        return [start_region_slug]

    # 2일차 이후 자동 배정은 최소 2곳 이상 장소를 보유한 권역을 우선 후보로 사용
    viable_slugs = [
        slug
        for slug in available_slugs
        if slug == start_region_slug or len(get_places_for_region(slug) or []) >= 2
    ]
    if not viable_slugs:
        viable_slugs = available_slugs

    start_idx = viable_slugs.index(start_region_slug)
    rotated = viable_slugs[start_idx:] + viable_slugs[:start_idx]
    return [rotated[i % len(rotated)] for i in range(day_count)]


def recommend_route(req: RouteRecommendRequest) -> RouteRecommendResponse:
    """여행 기간(1~5일)에 맞춰 일차별 서울·경기 및 DB 등록 권역 OR-Tools 최적 동선을 생성합니다."""
    start_min = parse_start_minutes(req.start_time)
    total_days = DURATION_TO_DAYS.get(req.duration, 1)
    day_regions = _regions_for_multiday(req.region_slug, total_days)
    exclude_set = set(req.exclude_place_ids)

    day_routes: list[DayRoute] = []
    for day_idx, region_slug in enumerate(day_regions, start=1):
        day_seed = (req.variation_seed + (day_idx - 1) * 13) if req.variation_seed is not None else None
        selected_places, anchor_pair_ids, lunch_id, dinner_id = _select_day_places(
            region_slug=region_slug,
            transport=req.transport,
            relationship=req.relationship,
            party_size=req.party_size,
            variation_seed=day_seed,
            exclude_place_ids=exclude_set,
            start_min_of_day=start_min,
        )
        scheduled, solver_status = _solve_day_with_ortools(
            places=selected_places,
            anchor_pair_ids=anchor_pair_ids,
            lunch_id=lunch_id,
            dinner_id=dinner_id,
            transport=req.transport,
            start_min_of_day=start_min,
        )
        day_routes.append(
            _assemble_day_route(
                day_number=day_idx,
                region_slug=region_slug,
                scheduled=scheduled,
                transport=req.transport,
                solver_status=solver_status,
                lunch_id=lunch_id,
                dinner_id=dinner_id,
                variation_seed=day_seed,
            )
        )

    total_distance = round(sum(d.total_distance_km for d in day_routes), 2)
    total_travel = sum(d.total_travel_minutes for d in day_routes)
    total_stay = sum(d.total_stay_minutes for d in day_routes)
    overall_status = (
        "OPTIMAL_ORTOOLS"
        if all(d.solver_status == "OPTIMAL_ORTOOLS" for d in day_routes)
        else day_routes[0].solver_status
    )

    note: str | None = None
    if total_days > 1:
        names = " → ".join(d.region_name for d in day_routes)
        cities = {
            (get_region_by_slug(d.region_slug).city if get_region_by_slug(d.region_slug) else "서울특별시")
            for d in day_routes
        }
        area_label = "서울 인기 권역" if cities == {"서울특별시"} else "인기 여행 권역"
        note = f"{total_days}일 일정에 맞춰 {area_label}을 겹치지 않게 구성했어요 ({names})."

    primary_slug = day_routes[0].region_slug
    return RouteRecommendResponse(
        region_slug=primary_slug,
        region_name=_region_display_name(primary_slug),
        transport=req.transport,
        duration=req.duration,
        party_size=req.party_size,
        relationship=req.relationship,
        total_days=total_days,
        total_distance_km=total_distance,
        total_travel_minutes=total_travel,
        total_stay_minutes=total_stay,
        solver_status=overall_status,
        note=note,
        days=day_routes,
    )


def _passes_swap_constraints(
    candidate: Place,
    current_places: list[Place],
    target_index: int,
    transport: TransportMode,
) -> bool:
    """단일 장소 교체 후보가 모든 이동수단·클러스터 제약을 만족하는지 검사합니다."""
    if transport == "car":
        if candidate.parking_walk_min is None or candidate.parking_walk_min > MAX_CAR_PARKING_WALK_MIN:
            return False

    trial = list(current_places)
    trial[target_index] = candidate

    # 공통 (1차 → 2차): 같은 클러스터 & <= 0.35km
    if len(trial) >= 2 and target_index in (0, 1):
        if not _is_valid_first_pair(trial[0], trial[1]):
            return False

    # 도보 전용: 인접 구간 모두 <= 1.4km & <= 20분
    if transport == "walking":
        if target_index > 0 and not _is_walkable_leg(trial[target_index - 1], candidate):
            return False
        if target_index < len(trial) - 1 and not _is_walkable_leg(candidate, trial[target_index + 1]):
            return False

    # 대중교통: 일일 700m 이상 대중교통 이동 <= 2회
    if transport == "publicTransit":
        hops = 0
        for idx in range(1, len(trial)):
            _, _, mode = segment_travel_info(trial[idx - 1], trial[idx], "publicTransit", idx)
            if mode == "transit":
                hops += 1
        if hops > MAX_TRANSIT_HOPS_PER_DAY:
            return False

    return True


def swap_place_in_route(req: RouteSwapRequest) -> RouteSwapResponse:
    """특정 일차의 단일 장소를 제외하고 이동수단·클러스터 제약을 지키며 최소 우회 후보로 교체합니다."""
    if req.target_index < 0 or req.target_index >= len(req.current_place_ids):
        raise ValueError(f"target_index {req.target_index} is out of bounds")

    current_places: list[Place] = []
    for pid in req.current_place_ids:
        place = get_place_by_id(pid)
        if place is None:
            raise ValueError(f"Unknown place_id: {pid}")
        current_places.append(place)

    target_place = current_places[req.target_index]
    resolved_places = get_places_for_region(req.region_slug)
    if resolved_places is not None:
        region_slug = req.region_slug
        raw_region_pool = resolved_places
    else:
        region_slug = target_place.region_slug
        raw_region_pool = get_places_for_region(region_slug) or PLACES_BY_REGION["seochon-buamdong"]
    region_pool = _filter_by_transport(raw_region_pool, req.transport)

    prev_place = current_places[req.target_index - 1] if req.target_index > 0 else None
    next_place = (
        current_places[req.target_index + 1]
        if req.target_index < len(current_places) - 1
        else None
    )

    in_route_ids = set(req.current_place_ids)
    excluded_ids = set(req.excluded_place_ids) | {target_place.id}

    def detour_cost(candidate: Place) -> float:
        old_dist = 0.0
        new_dist = 0.0
        if prev_place is not None:
            old_dist += haversine_km(prev_place.lat, prev_place.lng, target_place.lat, target_place.lng)
            new_dist += haversine_km(prev_place.lat, prev_place.lng, candidate.lat, candidate.lng)
        if next_place is not None:
            old_dist += haversine_km(target_place.lat, target_place.lng, next_place.lat, next_place.lng)
            new_dist += haversine_km(candidate.lat, candidate.lng, next_place.lat, next_place.lng)
        return round(new_dist - old_dist, 2)

    # 엄격 제약 만족 + 같은 카테고리 + 미제외 후보 우선 탐색
    strict_pool = [
        p for p in region_pool
        if p.id not in in_route_ids
        and _passes_swap_constraints(p, current_places, req.target_index, req.transport)
    ]

    pool = [p for p in strict_pool if p.id not in excluded_ids and p.category == target_place.category]
    if not pool:
        pool = [p for p in strict_pool if p.category == target_place.category]
    if not pool:
        pool = [p for p in strict_pool if p.id not in excluded_ids]
    if not pool:
        pool = strict_pool

    if not pool:
        raise ValueError("No constraint-compliant alternative place available to swap")

    ranked_candidates: list[SwapCandidate] = []
    for candidate in pool:
        delta = detour_cost(candidate)
        if delta <= 0:
            reason = f"기존 동선보다 {abs(delta):.2f}km 더 짧은 최단 우회 후보"
        else:
            reason = f"앞뒤 동선 변화 +{delta:.2f}km 내 인접 대체 장소"
        ranked_candidates.append(
            SwapCandidate(place=candidate, detour_km=delta, reason=reason)
        )

    ranked_candidates.sort(
        key=lambda c: (
            c.detour_km,
            -_affinity_score(c.place, req.relationship, req.party_size, req.transport),
        )
    )

    best_replacement = ranked_candidates[0].place
    updated_places = list(current_places)
    updated_places[req.target_index] = best_replacement

    restaurant_ids = [p.id for p in updated_places if p.category == "restaurant"]
    lunch_id = restaurant_ids[0] if len(restaurant_ids) >= 1 else None
    dinner_id = restaurant_ids[-1] if len(restaurant_ids) >= 2 else None

    start_min = parse_start_minutes(req.start_time)
    scheduled = _build_sequential_schedule(
        ordered_places=updated_places,
        transport=req.transport,
        start_min_of_day=start_min,
        lunch_id=lunch_id,
        dinner_id=dinner_id,
    )
    updated_day = _assemble_day_route(
        day_number=req.day_number,
        region_slug=region_slug,
        scheduled=scheduled,
        transport=req.transport,
        solver_status="SWAPPED_MIN_DETOUR",
        lunch_id=lunch_id,
        dinner_id=dinner_id,
    )

    return RouteSwapResponse(
        day_number=req.day_number,
        replaced_place_id=target_place.id,
        replacement=best_replacement,
        candidates=ranked_candidates,
        updated_day=updated_day,
    )
