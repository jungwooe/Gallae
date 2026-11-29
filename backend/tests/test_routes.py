from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def _to_minutes(hhmm: str) -> int:
    hour, minute = hhmm.split(":")
    return int(hour) * 60 + int(minute)


def test_seochon_seed_places_have_cluster_and_parking_fields() -> None:
    response = client.get("/api/routes/places")
    assert response.status_code == 200
    places = response.json()
    assert len(places) == 12

    counts = {"attraction": 0, "cafe": 0, "restaurant": 0}
    for place in places:
        counts[place["category"]] += 1
        assert isinstance(place["cluster"], str) and len(place["cluster"]) > 0
        assert "parking_walk_min" in place

    assert counts == {"attraction": 5, "cafe": 3, "restaurant": 4}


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

    # 3일간 서로 다른 서울 파일럿 권역 배정
    region_slugs = [d["region_slug"] for d in body["days"]]
    assert len(set(region_slugs)) == 3
    assert region_slugs[0] == "seochon-buamdong"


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
