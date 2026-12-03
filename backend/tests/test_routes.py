from collections.abc import Generator
from typing import Any

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.models.route import Place
from app.services.place_catalog import set_supabase_places_fetcher
from app.services.route_optimizer import _is_open_for_visit

client = TestClient(app)


@pytest.fixture(autouse=True)
def _reset_catalog_fetcher() -> Generator[None, None, None]:
    # 기본적으로 외부 Supabase 네트워크 호출 없이 시드 폴백으로 결정적 실행
    set_supabase_places_fetcher(lambda: [])
    yield
    set_supabase_places_fetcher(None)

PILOT_REGION_SLUGS = (
    "seochon-buamdong",
    "seongsu-seoulforest",
    "yeonnam-mangwon",
    "jamsil-songridangil",
    "ikseon-euljiro",
)


def _to_minutes(hhmm: str) -> int:
    hour, minute = hhmm.split(":")
    return int(hour) * 60 + int(minute)


def test_all_five_pilot_regions_have_rich_seed_metadata_and_mission_pool() -> None:
    total_places = 0
    for slug in PILOT_REGION_SLUGS:
        response = client.get("/api/routes/places", params={"region_slug": slug})
        assert response.status_code == 200
        places = response.json()
        assert len(places) >= 12, f"{slug} should have at least 12 curated places"
        total_places += len(places)

        categories = {p["category"] for p in places}
        assert categories == {"attraction", "cafe", "restaurant"}

        for place in places:
            # 실제 서울 권역 위경도 범위 검증
            assert 37.48 <= place["lat"] <= 37.62
            assert 126.85 <= place["lng"] <= 127.15
            assert isinstance(place["cluster"], str) and len(place["cluster"]) > 0
            assert "parking_walk_min" in place
            assert isinstance(place["parking_note"], str) and len(place["parking_note"]) > 0
            assert place["walk_difficulty"] in {"easy", "moderate", "hill"}
            assert "-" in place["operating_hours"]
            assert isinstance(place["is_large_venue"], bool)
            assert isinstance(place["mission_prompts"], list) and len(place["mission_prompts"]) >= 2

    assert total_places >= 60


def test_multiday_trip_returns_distinct_days_and_regions() -> None:
    response = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "seochon-buamdong",
            "transport": "publicTransit",
            "duration": "twoNightsThreeDays",
            "party_size": "duo",
            "relationship": "coupleDate",
        },
    )
    assert response.status_code == 200
    body = response.json()

    assert body["total_days"] == 3
    assert len(body["days"]) == 3
    assert [d["day_number"] for d in body["days"]] == [1, 2, 3]

    # 3일간 서로 다른 서울 파일럿 권역 배정 + 모든 스팟에 개성 있는 사진 미션 배정
    region_slugs = [d["region_slug"] for d in body["days"]]
    assert len(set(region_slugs)) == 3
    assert region_slugs[0] == "seochon-buamdong"
    for day in body["days"]:
        for stop in day["stops"]:
            assert isinstance(stop["recommended_mission"], str) and len(stop["recommended_mission"]) >= 10


def test_first_to_second_same_cluster_within_350m_all_transports() -> None:
    for transport in ("walking", "publicTransit", "car"):
        response = client.post(
            "/api/routes/recommend",
            json={
                "region_slug": "seochon-buamdong",
                "transport": transport,
                "duration": "fourNightsFiveDays",
                "party_size": "duo",
                "relationship": "coupleDate",
            },
        )
        assert response.status_code == 200
        body = response.json()
        assert len(body["days"]) == 5

        for day in body["days"]:
            stops = day["stops"]
            assert len(stops) >= 2
            first, second = stops[0], stops[1]
            assert first["place"]["cluster"] == second["place"]["cluster"], (
                f"[{transport}] Day {day['day_number']} 1st->2nd cluster mismatch"
            )
            assert second["distance_km_from_prev"] <= 0.35, (
                f"[{transport}] Day {day['day_number']} 1st->2nd distance {second['distance_km_from_prev']}km > 0.35km"
            )
            assert second["travel_minutes_from_prev"] <= 5
            assert second["travel_mode_from_prev"] == "walk"


def test_car_mode_strictly_filters_parking_within_3_minutes() -> None:
    response = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "seochon-buamdong",
            "transport": "car",
            "duration": "fourNightsFiveDays",
            "party_size": "smallGroup",
            "relationship": "familyTrip",
        },
    )
    assert response.status_code == 200
    body = response.json()

    for day in body["days"]:
        for stop in day["stops"]:
            parking = stop["place"]["parking_walk_min"]
            assert parking is not None and parking <= 3, (
                f"Car mode selected place {stop['place']['name']} with parking_walk_min={parking}"
            )


def test_public_transit_limits_hops_and_walks_inside_cluster() -> None:
    response = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "seochon-buamdong",
            "transport": "publicTransit",
            "duration": "fourNightsFiveDays",
            "party_size": "duo",
            "relationship": "friendsTrip",
        },
    )
    assert response.status_code == 200
    body = response.json()

    for day in body["days"]:
        assert day["transit_hop_count"] <= 2
        counted_hops = 0
        for stop in day["stops"][1:]:
            if stop["distance_km_from_prev"] < 0.70:
                assert stop["travel_mode_from_prev"] == "walk"
            else:
                assert stop["travel_mode_from_prev"] == "transit"
                counted_hops += 1
        assert counted_hops == day["transit_hop_count"]


def test_walking_mode_keeps_every_leg_within_20_min_and_1400m() -> None:
    response = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "seochon-buamdong",
            "transport": "walking",
            "duration": "fourNightsFiveDays",
            "party_size": "solo",
            "relationship": "soloHealing",
        },
    )
    assert response.status_code == 200
    body = response.json()

    for day in body["days"]:
        for stop in day["stops"][1:]:
            assert stop["travel_mode_from_prev"] == "walk"
            assert stop["distance_km_from_prev"] <= 1.40, (
                f"Day {day['day_number']} leg to {stop['place']['name']} was {stop['distance_km_from_prev']}km"
            )
            assert stop["travel_minutes_from_prev"] <= 20, (
                f"Day {day['day_number']} leg to {stop['place']['name']} was {stop['travel_minutes_from_prev']}min"
            )


def test_meal_time_windows_on_seochon_day() -> None:
    response = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "seochon-buamdong",
            "transport": "publicTransit",
            "duration": "dayTrip",
            "party_size": "duo",
            "relationship": "coupleDate",
            "start_time": "10:00",
        },
    )
    assert response.status_code == 200
    day = response.json()["days"][0]
    assert day["solver_status"] == "OPTIMAL_ORTOOLS"

    restaurants = [s for s in day["stops"] if s["place"]["category"] == "restaurant"]
    assert len(restaurants) == 2

    lunch_min = _to_minutes(restaurants[0]["arrival_time"])
    dinner_min = _to_minutes(restaurants[1]["arrival_time"])
    assert 11 * 60 + 30 <= lunch_min <= 13 * 60 + 15
    assert 17 * 60 + 15 <= dinner_min <= 19 * 60 + 30


def test_ortools_variation_seed_produces_diverse_constraint_compliant_routes() -> None:
    distinct_place_sets: set[tuple[str, ...]] = set()
    for seed in range(6):
        resp = client.post(
            "/api/routes/recommend",
            json={
                "region_slug": "seongsu-seoulforest",
                "transport": "publicTransit",
                "duration": "dayTrip",
                "party_size": "duo",
                "relationship": "coupleDate",
                "variation_seed": seed,
            },
        )
        assert resp.status_code == 200
        day = resp.json()["days"][0]
        assert day["transit_hop_count"] <= 2
        assert day["stops"][1]["distance_km_from_prev"] <= 0.35
        distinct_place_sets.add(tuple(stop["place"]["id"] for stop in day["stops"]))

    # 최소 3가지 이상의 서로 다른 동선 조합을 생성해야 함
    assert len(distinct_place_sets) >= 3


def test_ortools_respects_exclude_place_ids() -> None:
    first_resp = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "ikseon-euljiro",
            "transport": "publicTransit",
            "duration": "dayTrip",
            "party_size": "duo",
            "relationship": "coupleDate",
        },
    ).json()
    first_ids = [s["place"]["id"] for s in first_resp["days"][0]["stops"]]
    excluded_target = first_ids[0]

    second_resp = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "ikseon-euljiro",
            "transport": "publicTransit",
            "duration": "dayTrip",
            "party_size": "duo",
            "relationship": "coupleDate",
            "exclude_place_ids": [excluded_target],
        },
    )
    assert second_resp.status_code == 200
    second_ids = [s["place"]["id"] for s in second_resp.json()["days"][0]["stops"]]
    assert excluded_target not in second_ids


def test_swap_respects_car_parking_constraint_and_updates_day() -> None:
    rec = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "seochon-buamdong",
            "transport": "car",
            "duration": "oneNightTwoDays",
            "party_size": "smallGroup",
            "relationship": "familyTrip",
        },
    ).json()

    day1 = rec["days"][0]
    original_ids = [s["place"]["id"] for s in day1["stops"]]
    target_idx = 2
    target_id = original_ids[target_idx]

    swap_resp = client.post(
        "/api/routes/swap",
        json={
            "day_number": 1,
            "region_slug": day1["region_slug"],
            "transport": "car",
            "duration": "oneNightTwoDays",
            "party_size": "smallGroup",
            "relationship": "familyTrip",
            "current_place_ids": original_ids,
            "target_index": target_idx,
            "excluded_place_ids": [target_id],
        },
    )
    assert swap_resp.status_code == 200
    body = swap_resp.json()

    assert body["day_number"] == 1
    assert body["replaced_place_id"] == target_id
    assert body["replacement"]["id"] != target_id
    assert body["replacement"]["parking_walk_min"] is not None
    assert body["replacement"]["parking_walk_min"] <= 3

    updated_ids = [s["place"]["id"] for s in body["updated_day"]["stops"]]
    assert updated_ids[target_idx] == body["replacement"]["id"]
    for idx in range(len(original_ids)):
        if idx != target_idx:
            assert updated_ids[idx] == original_ids[idx]


def test_new_seoul_and_gyeonggi_db_regions_generate_routes_and_swap() -> None:
    """5개 파일럿 외 신규 서울(강남)·경기(용인/수원/가평) DB 데이터가 동선 추천·교체까지 정상 연동되는지 검증."""
    mock_rows: list[dict[str, Any]] = [
        # 경기 용인 (gyeonggi-yongin) 6곳
        {
            "id": "tour-gyeonggi-yongin-1",
            "region_slug": "gyeonggi-yongin",
            "cluster": "gyeonggi-yongin-c100100",
            "name": "한국민속촌",
            "category": "attraction",
            "lat": 37.2588,
            "lng": 127.1172,
            "address": "경기도 용인시 기흥구 민속촌로 90",
            "image_url": "https://cdn.example.com/folk-village.jpg",
            "stay_minutes": 70,
            "parking_walk_min": 0,
            "walk_difficulty": "easy",
            "operating_hours": "10:00-18:30",
            "is_large_venue": True,
            "signature": "전통 한옥 마을과 사극 촬영지",
            "description": "용인 대표 전통 문화 테마파크",
            "tags": ["coupleDate", "familyTrip", "friendsTrip"],
            "mission_prompts": ["초가집 골목 앞에서 한옥 배경 인증샷 찍기", "장터 마당에서 전통 분위기 스냅 남기기"],
        },
        {
            "id": "tour-gyeonggi-yongin-2",
            "region_slug": "gyeonggi-yongin",
            "cluster": "gyeonggi-yongin-c100100",
            "name": "민속촌 장터 국밥",
            "category": "restaurant",
            "meal_slot": "lunch",
            "lat": 37.2596,
            "lng": 127.1180,
            "address": "경기도 용인시 기흥구 민속촌로 92",
            "stay_minutes": 60,
            "parking_walk_min": 1,
            "walk_difficulty": "easy",
            "operating_hours": "11:00-20:00",
            "signature": "장터 국밥과 해물파전",
            "description": "한국민속촌 인근 전통 한식 맛집",
            "tags": ["coupleDate", "familyTrip"],
            "mission_prompts": ["뜨끈한 국밥과 파전 상차림 항공샷 남기기", "장터 간판 앞 식사 전 인증샷 찍기"],
        },
        {
            "id": "tour-gyeonggi-yongin-3",
            "region_slug": "gyeonggi-yongin",
            "cluster": "gyeonggi-yongin-c101101",
            "name": "보정동 카페거리 로스터리",
            "category": "cafe",
            "lat": 37.3210,
            "lng": 127.1095,
            "address": "경기도 용인시 기흥구 죽전로15번길 12",
            "stay_minutes": 50,
            "parking_walk_min": 2,
            "walk_difficulty": "easy",
            "operating_hours": "10:00-22:00",
            "signature": "스페셜티 핸드드립과 휘낭시에",
            "description": "보정동 감성 골목 로스터리 카페",
            "tags": ["coupleDate", "soloHealing"],
            "mission_prompts": ["테라스 창가에서 커피와 디저트 컷 남기기", "보정동 감성 간판 앞 스냅 찍기"],
        },
        {
            "id": "tour-gyeonggi-yongin-4",
            "region_slug": "gyeonggi-yongin",
            "cluster": "gyeonggi-yongin-c101101",
            "name": "보정동 이탈리안 비스트로",
            "category": "restaurant",
            "meal_slot": "dinner",
            "lat": 37.3218,
            "lng": 127.1102,
            "address": "경기도 용인시 기흥구 죽전로15번길 19",
            "stay_minutes": 60,
            "parking_walk_min": 2,
            "walk_difficulty": "easy",
            "operating_hours": "11:30-21:30",
            "signature": "트러플 파스타와 화덕 피자",
            "description": "보정동 저녁 분위기 좋은 양식당",
            "tags": ["coupleDate", "friendsTrip"],
            "mission_prompts": ["파스타 플레이팅과 조명 분위기 담아 찍기", "저녁 테이블 건배 컷 남기기"],
        },
        {
            "id": "tour-gyeonggi-yongin-5",
            "region_slug": "gyeonggi-yongin",
            "cluster": "gyeonggi-yongin-c100100",
            "name": "경기도박물관",
            "category": "attraction",
            "lat": 37.2602,
            "lng": 127.1155,
            "address": "경기도 용인시 기흥구 상갈로 6",
            "stay_minutes": 60,
            "parking_walk_min": 0,
            "walk_difficulty": "easy",
            "operating_hours": "10:00-18:00",
            "is_large_venue": True,
            "signature": "경기 천년 역사 상설 전시",
            "description": "경기도의 역사와 문화를 만나는 박물관",
            "tags": ["coupleDate", "familyTrip"],
            "mission_prompts": ["박물관 입구 조형물과 함께 인증샷 남기기", "야외 정원 산책로에서 스냅 찍기"],
        },
        {
            "id": "tour-gyeonggi-yongin-6",
            "region_slug": "gyeonggi-yongin",
            "cluster": "gyeonggi-yongin-c101101",
            "name": "보정동 베이커리 하우스",
            "category": "cafe",
            "lat": 37.3215,
            "lng": 127.1099,
            "address": "경기도 용인시 기흥구 죽전로15번길 15",
            "stay_minutes": 50,
            "parking_walk_min": 1,
            "walk_difficulty": "easy",
            "operating_hours": "09:00-21:00",
            "signature": "소금빵과 아인슈페너",
            "description": "보정동 인기 베이커리 카페",
            "tags": ["coupleDate", "friendsTrip"],
            "mission_prompts": ["소금빵 트레이와 커피 한 잔 인증샷 찍기", "매장 외관 벽돌 포토존 스냅 남기기"],
        },
        # 경기 수원 (gyeonggi-suwon) 3곳 (멀티데이 테스트용)
        {
            "id": "tour-gyeonggi-suwon-1",
            "region_slug": "gyeonggi-suwon",
            "cluster": "gyeonggi-suwon-c200200",
            "name": "수원 화성행궁",
            "category": "attraction",
            "lat": 37.2821,
            "lng": 127.0138,
            "address": "경기도 수원시 팔달구 정조로 825",
            "stay_minutes": 70,
            "parking_walk_min": 0,
            "walk_difficulty": "easy",
            "operating_hours": "09:00-18:00",
            "is_large_venue": True,
            "signature": "정조 대왕의 조선 최대 행궁",
            "description": "수원 화성 탐방의 중심지",
            "tags": ["coupleDate", "familyTrip"],
            "mission_prompts": ["행궁 정문 신풍루 앞에서 인증샷 남기기", "고궁 담장 따라 산책 스냅 찍기"],
        },
        {
            "id": "tour-gyeonggi-suwon-2",
            "region_slug": "gyeonggi-suwon",
            "cluster": "gyeonggi-suwon-c200200",
            "name": "행리단길 로스터리",
            "category": "cafe",
            "lat": 37.2835,
            "lng": 127.0128,
            "address": "경기도 수원시 팔달구 화서문로 31",
            "stay_minutes": 50,
            "parking_walk_min": 3,
            "walk_difficulty": "easy",
            "operating_hours": "11:00-21:00",
            "signature": "한옥 루프탑 필터 커피",
            "description": "성곽 뷰를 감상하는 행궁동 카페",
            "tags": ["coupleDate"],
            "mission_prompts": ["루프탑에서 성곽과 커피잔 함께 찍기", "한옥 창가 자리 인증샷 남기기"],
        },
        {
            "id": "tour-gyeonggi-suwon-3",
            "region_slug": "gyeonggi-suwon",
            "cluster": "gyeonggi-suwon-c200200",
            "name": "수원 왕갈비 본가",
            "category": "restaurant",
            "meal_slot": "both",
            "lat": 37.2828,
            "lng": 127.0145,
            "address": "경기도 수원시 팔달구 정조로 840",
            "stay_minutes": 60,
            "parking_walk_min": 0,
            "walk_difficulty": "easy",
            "operating_hours": "11:00-21:30",
            "signature": "수원 양념 왕갈비",
            "description": "수원 대표 갈비 맛집",
            "tags": ["coupleDate", "familyTrip"],
            "mission_prompts": ["숯불 위 노릇한 왕갈비 클로즈업 샷 찍기", "한 상 차림과 함께 인증샷 남기기"],
        },
        # 경기 가평 (gyeonggi-gapyeong) — 2곳이 5km 이상 떨어진 광역 권역(도보 모드 크래시 방지 검증)
        {
            "id": "tour-gyeonggi-gapyeong-1",
            "region_slug": "gyeonggi-gapyeong",
            "cluster": "gyeonggi-gapyeong-c300300",
            "name": "자라섬",
            "category": "attraction",
            "lat": 37.8148,
            "lng": 127.5234,
            "address": "경기도 가평군 가평읍 자라섬로 60",
            "stay_minutes": 70,
            "parking_walk_min": 0,
            "walk_difficulty": "easy",
            "operating_hours": "00:00-24:00",
            "is_large_venue": True,
            "signature": "북한강 수변 생태공원",
            "description": "가평 대표 수변 섬 공원",
            "tags": ["coupleDate"],
            "mission_prompts": ["자라섬 꽃길 배경 인증샷 찍기", "북한강 수변 산책로 스냅 남기기"],
        },
        {
            "id": "tour-gyeonggi-gapyeong-2",
            "region_slug": "gyeonggi-gapyeong",
            "cluster": "gyeonggi-gapyeong-c310310",
            "name": "아침고요수목원",
            "category": "attraction",
            "lat": 37.7436,
            "lng": 127.3524,
            "address": "경기도 가평군 상면 수목원로 432",
            "stay_minutes": 70,
            "parking_walk_min": 0,
            "walk_difficulty": "moderate",
            "operating_hours": "08:30-19:00",
            "is_large_venue": True,
            "signature": "한국의 미를 담은 정원 수목원",
            "description": "사계절 꽃과 숲이 펼쳐지는 수목원",
            "tags": ["coupleDate", "familyTrip"],
            "mission_prompts": ["하경정원 전망대에서 인증샷 찍기", "출렁다리 배경 스냅 남기기"],
        },
        # 서울 신규 비파일럿 자치구 (seoul-gangnam) — 300m 격자 경계에 걸친 근접 2곳 포함
        {
            "id": "tour-seoul-gangnam-1",
            "region_slug": "seoul-gangnam",
            "cluster": "seoul-gangnam-c001001",
            "name": "선정릉",
            "category": "attraction",
            "lat": 37.5088,
            "lng": 127.0489,
            "address": "서울특별시 강남구 선릉로100길 1",
            "stay_minutes": 60,
            "parking_walk_min": 1,
            "walk_difficulty": "easy",
            "operating_hours": "09:00-18:00",
            "is_large_venue": True,
            "signature": "도심 속 유네스코 조선 왕릉 숲길",
            "description": "강남 빌딩 숲 사이의 고즈넉한 왕릉 산책로",
            "tags": ["coupleDate", "soloHealing"],
            "mission_prompts": ["소나무 숲길과 고분 능선 인증샷 찍기", "선정릉 정문 앞에서 산책 기념 컷 남기기"],
        },
        {
            "id": "tour-seoul-gangnam-2",
            "region_slug": "seoul-gangnam",
            "cluster": "seoul-gangnam-c001002",  # 일부러 다른 격자 클러스터지만 실제 거리 <= 350m
            "name": "선릉 로컬 다이닝",
            "category": "restaurant",
            "meal_slot": "lunch",
            "lat": 37.5096,
            "lng": 127.0501,
            "address": "서울특별시 강남구 선릉로100길 15",
            "stay_minutes": 60,
            "parking_walk_min": 2,
            "walk_difficulty": "easy",
            "operating_hours": "11:00-21:00",
            "signature": "정갈한 솥밥 정식",
            "description": "선정릉 바로 앞 로컬 솥밥 맛집",
            "tags": ["coupleDate", "soloGourmet"],
            "mission_prompts": ["갓 지은 솥밥 뚜껑 여는 순간 인증샷 찍기", "매장 앞 골목 감성 스냅 남기기"],
        },
    ]

    set_supabase_places_fetcher(lambda: mock_rows)

    # 1. GET /api/routes/places가 신규 경기도 권역(gyeonggi-yongin)을 정상 조회
    places_resp = client.get("/api/routes/places", params={"region_slug": "gyeonggi-yongin"})
    assert places_resp.status_code == 200
    yongin_places = places_resp.json()
    assert len(yongin_places) == 6
    assert all(p["region_slug"] == "gyeonggi-yongin" for p in yongin_places)

    # 2. 경기 용인 당일 코스(자동차/대중교통) 정상 생성 (기존 서울 5개 권역 하드코딩 없이)
    for transport in ("car", "publicTransit"):
        rec_resp = client.post(
            "/api/routes/recommend",
            json={
                "region_slug": "gyeonggi-yongin",
                "transport": transport,
                "duration": "dayTrip",
                "party_size": "duo",
                "relationship": "coupleDate",
            },
        )
        assert rec_resp.status_code == 200
        body = rec_resp.json()
        assert body["region_slug"] == "gyeonggi-yongin"
        assert body["region_name"] == "용인 한국민속촌·보정동"
        day1 = body["days"][0]
        assert len(day1["stops"]) >= 4
        assert all(s["place"]["region_slug"] == "gyeonggi-yongin" for s in day1["stops"])

    # 3. 서울 신규 비파일럿 권역(seoul-gangnam) 도보 코스 정상 생성
    gangnam_resp = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "seoul-gangnam",
            "transport": "walking",
            "duration": "dayTrip",
            "party_size": "duo",
            "relationship": "coupleDate",
        },
    )
    assert gangnam_resp.status_code == 200
    g_body = gangnam_resp.json()
    assert g_body["region_slug"] == "seoul-gangnam"
    assert g_body["region_name"] == "강남·압구정"
    assert len(g_body["days"][0]["stops"]) == 2
    assert g_body["days"][0]["stops"][1]["distance_km_from_prev"] <= 0.35

    # 4. 광역 권역(gyeonggi-gapyeong, 장소 간 5km+) 도보 모드에서도 KeyError 없이 안전하게 코스 반환
    gapyeong_resp = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "gyeonggi-gapyeong",
            "transport": "walking",
            "duration": "dayTrip",
            "party_size": "duo",
            "relationship": "coupleDate",
        },
    )
    assert gapyeong_resp.status_code == 200
    assert gapyeong_resp.json()["region_slug"] == "gyeonggi-gapyeong"
    assert len(gapyeong_resp.json()["days"][0]["stops"]) == 2

    # 5. 경기 수원 시작 1박 2일 다일 코스 생성 및 note 문구에 '서울 인기 권역' 하드코딩 제거 확인
    multiday_resp = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "gyeonggi-suwon",
            "transport": "car",
            "duration": "oneNightTwoDays",
            "party_size": "duo",
            "relationship": "coupleDate",
        },
    )
    assert multiday_resp.status_code == 200
    m_body = multiday_resp.json()
    assert m_body["days"][0]["region_slug"] == "gyeonggi-suwon"
    assert len({d["region_slug"] for d in m_body["days"]}) == 2
    assert m_body["note"] is not None and "서울 인기 권역" not in m_body["note"]

    # 6. 경기 용인 단일 장소 교체(/api/routes/swap) 정상 동작 확인
    car_rec = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "gyeonggi-yongin",
            "transport": "car",
            "duration": "dayTrip",
            "party_size": "duo",
            "relationship": "coupleDate",
        },
    ).json()
    stop_ids = [s["place"]["id"] for s in car_rec["days"][0]["stops"]]
    cafe_idx = next(i for i, s in enumerate(car_rec["days"][0]["stops"]) if s["place"]["category"] == "cafe")
    swap_resp = client.post(
        "/api/routes/swap",
        json={
            "day_number": 1,
            "region_slug": "gyeonggi-yongin",
            "transport": "car",
            "duration": "dayTrip",
            "party_size": "duo",
            "relationship": "coupleDate",
            "current_place_ids": stop_ids,
            "target_index": cafe_idx,
            "excluded_place_ids": [stop_ids[cafe_idx]],
        },
    )
    assert swap_resp.status_code == 200
    assert swap_resp.json()["replacement"]["region_slug"] == "gyeonggi-yongin"
    assert swap_resp.json()["replacement"]["id"] != stop_ids[cafe_idx]


def test_supabase_failure_preserves_seed_places_seoul_fallback() -> None:
    def _broken_supabase() -> list[dict[str, Any]]:
        raise RuntimeError("supabase connection refused")

    set_supabase_places_fetcher(_broken_supabase)

    places_resp = client.get("/api/routes/places", params={"region_slug": "seochon-buamdong"})
    assert places_resp.status_code == 200
    assert len(places_resp.json()) >= 12

    rec_resp = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "seochon-buamdong",
            "transport": "walking",
            "duration": "dayTrip",
            "party_size": "duo",
            "relationship": "coupleDate",
        },
    )
    assert rec_resp.status_code == 200
    assert rec_resp.json()["region_slug"] == "seochon-buamdong"
    assert len(rec_resp.json()["days"][0]["stops"]) >= 4


def test_start_time_validation_accepts_0800_to_1800_and_rejects_invalid() -> None:
    # 기본값 생략 시 10:00 하위 호환성 유지
    default_resp = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "seochon-buamdong",
            "transport": "publicTransit",
            "duration": "dayTrip",
        },
    )
    assert default_resp.status_code == 200
    assert default_resp.json()["days"][0]["stops"][0]["arrival_time"] == "10:00"

    # 허용 범위 경계값 08:00, 18:00 정상 통과
    for valid_start in ("08:00", "10:00", "14:30", "18:00"):
        resp = client.post(
            "/api/routes/recommend",
            json={
                "region_slug": "seongsu-seoulforest",
                "transport": "publicTransit",
                "duration": "dayTrip",
                "start_time": valid_start,
            },
        )
        assert resp.status_code == 200, f"start_time={valid_start} should succeed"

    # 허용 범위 초과 또는 형식 오류는 422 반환
    for invalid_start in ("07:59", "18:01", "21:00", "10:60", "25:00", "afternoon"):
        resp = client.post(
            "/api/routes/recommend",
            json={
                "region_slug": "seongsu-seoulforest",
                "transport": "publicTransit",
                "duration": "dayTrip",
                "start_time": invalid_start,
            },
        )
        assert resp.status_code == 422, f"start_time={invalid_start} should fail validation"


def test_afternoon_start_time_1430_omits_lunch_and_shifts_timeline() -> None:
    """14:30 오후 출발 시 점심 식사 제약을 생략하고 14:30 시작 오후 관광·카페·저녁 코스를 생성한다."""
    for slug in ("seochon-buamdong", "seongsu-seoulforest", "yeonnam-mangwon"):
        resp = client.post(
            "/api/routes/recommend",
            json={
                "region_slug": slug,
                "transport": "publicTransit",
                "duration": "dayTrip",
                "party_size": "duo",
                "relationship": "coupleDate",
                "start_time": "14:30",
            },
        )
        assert resp.status_code == 200
        day = resp.json()["days"][0]
        assert day["solver_status"] == "OPTIMAL_ORTOOLS"
        stops = day["stops"]
        assert 4 <= len(stops) <= 5
        assert stops[0]["arrival_time"] == "14:30"

        # 점심 식사 슬롯이 없어야 하며 식당은 저녁 1곳만 포함
        assert all(s["slot_label"] != "점심 식사" for s in stops)
        restaurants = [s for s in stops if s["place"]["category"] == "restaurant"]
        assert len(restaurants) == 1
        assert restaurants[0]["slot_label"] == "저녁 식사"
        assert _to_minutes(restaurants[0]["arrival_time"]) >= 17 * 60 + 15

        # 카페 및 오후 관광지 포함 확인
        assert any(s["place"]["category"] == "cafe" for s in stops)
        assert any(s["place"]["category"] == "attraction" for s in stops)

        # 모든 스팟의 영업시간 및 브레이크 타임 준수 검증
        for stop in stops:
            place_obj = Place.model_validate(stop["place"])
            assert _is_open_for_visit(place_obj, _to_minutes(stop["arrival_time"])), (
                f"{slug} afternoon stop violated hours/break: {stop['place']['name']} "
                f"{stop['arrival_time']}-{stop['departure_time']} "
                f"(hours={stop['place']['operating_hours']}, break={stop['place']['break_time']})"
            )


def test_evening_start_time_1730_builds_light_dinner_and_night_cafe_course() -> None:
    """17:00 이후 출발 시 저녁 식사 및 야간·카페 중심의 3~4스팟 가벼운 코스로 구성한다."""
    for start_time in ("17:00", "17:30", "18:00"):
        resp = client.post(
            "/api/routes/recommend",
            json={
                "region_slug": "seochon-buamdong",
                "transport": "publicTransit",
                "duration": "dayTrip",
                "party_size": "duo",
                "relationship": "coupleDate",
                "start_time": start_time,
            },
        )
        assert resp.status_code == 200
        day = resp.json()["days"][0]
        assert day["solver_status"] == "OPTIMAL_ORTOOLS"
        stops = day["stops"]
        assert 3 <= len(stops) <= 4
        assert stops[0]["arrival_time"] == start_time
        assert all(s["slot_label"] != "점심 식사" for s in stops)
        assert any(s["slot_label"] == "저녁 식사" for s in stops)
        assert any(s["place"]["category"] == "cafe" for s in stops)

        # 18:00 마감 박물관 등 영업 종료 장소를 마감 이후에 배치하지 않았는지 엄격 검증
        for stop in stops:
            place_obj = Place.model_validate(stop["place"])
            assert _is_open_for_visit(place_obj, _to_minutes(stop["arrival_time"])), (
                f"Evening stop violated hours/break: {stop['place']['name']} "
                f"{stop['arrival_time']}-{stop['departure_time']} "
                f"(hours={stop['place']['operating_hours']}, break={stop['place']['break_time']})"
            )


def test_multiday_uses_custom_start_time_day1_and_1000_from_day2() -> None:
    resp = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "seongsu-seoulforest",
            "transport": "publicTransit",
            "duration": "oneNightTwoDays",
            "party_size": "duo",
            "relationship": "coupleDate",
            "start_time": "14:30",
        },
    )
    assert resp.status_code == 200
    days = resp.json()["days"]
    assert len(days) == 2

    # 1일차: 14:30 오후 출발 (점심 생략)
    day1 = days[0]
    assert day1["stops"][0]["arrival_time"] == "14:30"
    assert all(s["slot_label"] != "점심 식사" for s in day1["stops"])

    # 2일차: 기본 10:00 출발 (점심·저녁 모두 포함)
    day2 = days[1]
    assert day2["stops"][0]["arrival_time"] == "10:00"
    assert any(s["slot_label"] == "점심 식사" for s in day2["stops"])
    assert any(s["slot_label"] == "저녁 식사" for s in day2["stops"])


def test_operating_hours_and_break_time_respected_across_all_pilot_regions() -> None:
    """브레이크 타임(15:00-17:30 등)과 영업시간이 변경된 출발 시각 타임라인과 정확히 맞물리는지 검증."""
    for slug in ("yeonnam-mangwon", "jamsil-songridangil", "seongsu-seoulforest"):
        for start_time in ("10:00", "14:30", "17:00"):
            resp = client.post(
                "/api/routes/recommend",
                json={
                    "region_slug": slug,
                    "transport": "publicTransit",
                    "duration": "dayTrip",
                    "party_size": "duo",
                    "relationship": "coupleDate",
                    "start_time": start_time,
                },
            )
            assert resp.status_code == 200
            day = resp.json()["days"][0]
            for stop in day["stops"]:
                place_obj = Place.model_validate(stop["place"])
                arrival = _to_minutes(stop["arrival_time"])
                assert _is_open_for_visit(place_obj, arrival), (
                    f"[{slug} start={start_time}] {stop['place']['name']} "
                    f"scheduled {stop['arrival_time']}-{stop['departure_time']} "
                    f"violates hours={stop['place']['operating_hours']} break={stop['place']['break_time']}"
                )
