from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)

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
