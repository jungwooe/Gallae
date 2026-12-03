from collections.abc import Generator
from typing import Any

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.services.place_catalog import set_supabase_places_fetcher

client = TestClient(app)


@pytest.fixture(autouse=True)
def _reset_catalog_fetcher() -> Generator[None, None, None]:
    # 기본적으로 외부 네트워크 호출 없이 시드 카탈로그가 결정적으로 동작하도록 초기화
    set_supabase_places_fetcher(lambda: [])
    yield
    set_supabase_places_fetcher(None)


def test_health_check() -> None:
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


def test_list_seoul_pilot_regions() -> None:
    response = client.get("/api/v1/regions")
    assert response.status_code == 200

    body = response.json()
    assert body["count"] == 5
    names = [region["name"] for region in body["regions"]]
    assert names == [
        "서촌·부암동",
        "성수·서울숲",
        "연남·망원",
        "잠실·송리단길",
        "익선동·을지로",
    ]


def test_get_single_region() -> None:
    response = client.get("/api/v1/regions/seongsu-seoulforest")
    assert response.status_code == 200
    assert response.json()["name"] == "성수·서울숲"


def test_get_unknown_region_returns_404() -> None:
    response = client.get("/api/v1/regions/unknown-region")
    assert response.status_code == 404


def test_search_regions_matches_korean_keywords_and_aliases() -> None:
    resp = client.get(
        "/api/v1/regions/search",
        params={"q": "성수", "transport": "walking", "duration": "dayTrip"},
    )
    assert resp.status_code == 200
    body = resp.json()
    assert body["matched_count"] >= 1
    assert body["matched_regions"][0]["region"]["slug"] == "seongsu-seoulforest"
    assert len(body["matched_regions"][0]["preview_spots"]) == 3
    assert body["message"] is None

    # 장소명·별칭 기반 매칭 (경복궁/통인시장 -> 서촌·부암동)
    alias_resp = client.get("/api/v1/regions/search", params={"q": "통인시장"})
    assert alias_resp.status_code == 200
    assert alias_resp.json()["matched_regions"][0]["region"]["slug"] == "seochon-buamdong"


def test_search_regions_unmatched_returns_friendly_message_and_suggestions() -> None:
    resp = client.get("/api/v1/regions/search", params={"q": "제주도애월"})
    assert resp.status_code == 200
    body = resp.json()
    assert body["matched_count"] == 0
    assert body["matched_regions"] == []
    assert isinstance(body["message"], str) and "제주도애월" in body["message"]
    assert len(body["suggested_keywords"]) >= 5


def test_random_destination_candidates_returns_three_distinct_cards() -> None:
    resp = client.get(
        "/api/v1/regions/random-candidates",
        params={
            "transport": "publicTransit",
            "duration": "oneNightTwoDays",
            "party_size": "duo",
            "relationship": "coupleDate",
            "count": 3,
            "variation_seed": 42,
        },
    )
    assert resp.status_code == 200
    body = resp.json()
    assert body["count"] == 3
    assert body["variation_seed"] == 42

    slugs = [card["region"]["slug"] for card in body["candidates"]]
    assert len(set(slugs)) == 3

    for card in body["candidates"]:
        assert isinstance(card["tagline"], str) and len(card["tagline"]) > 0
        assert isinstance(card["recommendation_reason"], str) and len(card["recommendation_reason"]) > 0
        assert card["estimated_spot_count"] >= 4
        assert card["estimated_mission_count"] >= 4
        assert len(card["preview_spots"]) == 3
        assert isinstance(card["transport_fit_label"], str) and len(card["transport_fit_label"]) > 0


def _make_dense_mock_rows(
    region_slug: str,
    *,
    attractions: int = 4,
    restaurants: int = 3,
    cafes: int = 2,
    base_lat: float = 37.50,
    base_lng: float = 127.00,
    address_prefix: str = "경기도 용인시 기흥구",
    hero_image_url: str | None = None,
    first_attraction_name: str | None = None,
) -> list[dict[str, Any]]:
    """테스트용 Supabase `public.places` 레코드를 지정된 카테고리 밀도만큼 생성합니다."""
    rows: list[dict[str, Any]] = []
    idx = 0
    for i in range(attractions):
        idx += 1
        name = first_attraction_name if (i == 0 and first_attraction_name) else f"{region_slug} 명소 {i + 1}"
        row: dict[str, Any] = {
            "id": f"mock-{region_slug}-attr-{i + 1}",
            "region_slug": region_slug,
            "cluster": f"{region_slug}-c001001",
            "name": name,
            "category": "attraction",
            "lat": round(base_lat + i * 0.0004, 5),
            "lng": round(base_lng + i * 0.0004, 5),
            "address": f"{address_prefix} 관광로 {idx}",
            "stay_minutes": 60,
            "parking_walk_min": 0,
            "walk_difficulty": "easy",
            "operating_hours": "09:00-20:00",
            "signature": f"{name} 대표 포토 스팟",
            "description": f"{name} 여행지 설명",
            "tags": ["coupleDate", "familyTrip"],
            "mission_prompts": [f"{name} 입구에서 인증샷 찍기", f"{name} 풍경 스냅 남기기"],
        }
        if i == 0 and hero_image_url:
            row["image_url"] = hero_image_url
        else:
            row["image_url"] = f"https://tong.visitkorea.or.kr/cms/resource/00/{region_slug}_{idx}.jpg"
        rows.append(row)

    for i in range(restaurants):
        idx += 1
        rows.append(
            {
                "id": f"mock-{region_slug}-rest-{i + 1}",
                "region_slug": region_slug,
                "cluster": f"{region_slug}-c001001",
                "name": f"{region_slug} 맛집 {i + 1}",
                "category": "restaurant",
                "meal_slot": "lunch" if i == 0 else ("dinner" if i == 1 else "both"),
                "lat": round(base_lat + 0.0006 + i * 0.0003, 5),
                "lng": round(base_lng + 0.0006 + i * 0.0003, 5),
                "address": f"{address_prefix} 미식길 {idx}",
                "image_url": f"https://tong.visitkorea.or.kr/cms/resource/00/{region_slug}_r{idx}.jpg",
                "stay_minutes": 60,
                "parking_walk_min": 1,
                "walk_difficulty": "easy",
                "operating_hours": "11:00-21:30",
                "signature": "로컬 시그니처 한상",
                "description": f"{region_slug} 인기 식당",
                "tags": ["coupleDate", "familyTrip"],
                "mission_prompts": ["대표 메뉴 항공샷 남기기", "식당 앞 인증샷 찍기"],
            }
        )

    for i in range(cafes):
        idx += 1
        rows.append(
            {
                "id": f"mock-{region_slug}-cafe-{i + 1}",
                "region_slug": region_slug,
                "cluster": f"{region_slug}-c001001",
                "name": f"{region_slug} 카페 {i + 1}",
                "category": "cafe",
                "lat": round(base_lat + 0.0009 + i * 0.0003, 5),
                "lng": round(base_lng + 0.0009 + i * 0.0003, 5),
                "address": f"{address_prefix} 카페거리 {idx}",
                "image_url": f"https://tong.visitkorea.or.kr/cms/resource/00/{region_slug}_c{idx}.jpg",
                "stay_minutes": 50,
                "parking_walk_min": 2,
                "walk_difficulty": "easy",
                "operating_hours": "10:00-22:00",
                "signature": "스페셜티 커피와 디저트",
                "description": f"{region_slug} 감성 카페",
                "tags": ["coupleDate", "soloHealing"],
                "mission_prompts": ["창가 자리에서 커피잔 들고 찍기", "디저트 플레이팅 컷 남기기"],
            }
        )
    return rows


def test_supabase_places_merge_dynamic_region_and_fallback_to_seed() -> None:
    mock_db_rows: list[dict[str, Any]] = [
        # 서울 파일럿 권역(성수)에 DB 행 1건만 존재 -> 시드 데이터와 자연스럽게 병합(hybrid_db_seed)
        {
            "id": "tour-seongsu-hero-01",
            "region_slug": "seongsu-seoulforest",
            "cluster": "seoulforest-atelier",
            "name": "서울숲 갤러리아 포레 전시관",
            "category": "attraction",
            "lat": 37.5453,
            "lng": 127.0422,
            "address": "서울특별시 성동구 서울숲2길 32-14",
            "image_url": "https://cdn.example.com/seongsu-hero.jpg",
            "stay_minutes": 60,
            "parking_walk_min": 0,
            "walk_difficulty": "easy",
            "operating_hours": "10:00-20:00",
            "signature": "미디어아트 기획전과 서울숲 뷰",
            "description": "TourAPI로 적재된 성수 전시 스팟",
            "tags": ["coupleDate", "soloPhotoWalk"],
            "mission_prompts": ["전시관 입구 조형물 앞에서 인증샷 찍기"],
        },
        # Supabase DB에만 존재하는 강릉 권역 (최소 밀도 충족: 총 8곳 이상, 명소 4, 식당 2, 카페 2)
        *_make_dense_mock_rows(
            "gangwon-gangneung",
            attractions=4,
            restaurants=2,
            cafes=2,
            base_lat=37.7724,
            base_lng=128.9472,
            address_prefix="강원특별자치도 강릉시 창해로14번길",
            hero_image_url="https://cdn.example.com/anmok.jpg",
            first_attraction_name="안목해변 커피거리",
        ),
    ]

    set_supabase_places_fetcher(lambda: mock_db_rows)

    # 1. 성수 권역은 DB 1건 + 시드 보강(hybrid_db_seed)으로 동작하며 대표 이미지 반영
    seongsu_search = client.get("/api/v1/regions/search", params={"q": "성수"})
    assert seongsu_search.status_code == 200
    seongsu_card = seongsu_search.json()["matched_regions"][0]
    assert seongsu_card["data_source"] == "hybrid_db_seed"
    assert seongsu_card["hero_image_url"] == "https://cdn.example.com/seongsu-hero.jpg"

    # 2. DB에만 존재하는 '강릉' 키워드 검색 성공 및 동선 생성까지 연결
    gangneung_search = client.get("/api/v1/regions/search", params={"q": "강릉"})
    assert gangneung_search.status_code == 200
    g_body = gangneung_search.json()
    assert g_body["matched_count"] == 1
    assert g_body["matched_regions"][0]["region"]["slug"] == "gangwon-gangneung"
    assert g_body["matched_regions"][0]["hero_image_url"] == "https://cdn.example.com/anmok.jpg"

    # 3. 강릉 동선 추천 API도 DB 데이터 기반으로 정상 생성
    route_resp = client.post(
        "/api/routes/recommend",
        json={
            "region_slug": "gangwon-gangneung",
            "transport": "car",
            "duration": "dayTrip",
            "party_size": "duo",
            "relationship": "coupleDate",
        },
    )
    assert route_resp.status_code == 200
    route_body = route_resp.json()
    assert route_body["region_slug"] == "gangwon-gangneung"
    assert len(route_body["days"][0]["stops"]) >= 3


def test_supabase_fetcher_error_falls_back_gracefully_to_seed() -> None:
    def _boom() -> list[dict[str, Any]]:
        raise RuntimeError("simulated network error")

    set_supabase_places_fetcher(_boom)

    resp = client.get("/api/v1/regions/random-candidates", params={"count": 3})
    assert resp.status_code == 200
    body = resp.json()
    assert body["count"] == 3
    assert body["data_source"] == "seed_fallback"
    for card in body["candidates"]:
        assert isinstance(card["hero_image_url"], str)
        assert card["hero_image_url"].startswith("https://")


def test_all_five_pilot_regions_have_real_tour_api_hero_images() -> None:
    for keyword in ("서촌", "성수", "연남", "잠실", "익선동"):
        resp = client.get("/api/v1/regions/search", params={"q": keyword})
        assert resp.status_code == 200
        body = resp.json()
        assert body["matched_count"] >= 1
        top_card = body["matched_regions"][0]
        assert isinstance(top_card["hero_image_url"], str)
        assert top_card["hero_image_url"].startswith("https://tong.visitkorea.or.kr/")


def test_dynamic_seoul_districts_have_korean_display_names_and_photos() -> None:
    mock_rows: list[dict[str, Any]] = [
        *_make_dense_mock_rows(
            "seoul-gangnam",
            attractions=3,
            restaurants=3,
            cafes=2,
            base_lat=37.5112,
            base_lng=127.0315,
            address_prefix="서울특별시 강남구 논현로",
            hero_image_url="https://tong.visitkorea.or.kr/cms/resource/56/3431756_image2_1.jpg",
            first_attraction_name="논현문화마루도서관",
        ),
        *_make_dense_mock_rows(
            "seoul-yongsan",
            attractions=3,
            restaurants=3,
            cafes=2,
            base_lat=37.5238,
            base_lng=126.9804,
            address_prefix="서울특별시 용산구 서빙고로",
            hero_image_url="https://tong.visitkorea.or.kr/cms/resource/52/3505552_image2_1.jpg",
            first_attraction_name="국립중앙박물관 전통염료식물원",
        ),
    ]
    set_supabase_places_fetcher(lambda: mock_rows)

    gangnam = client.get("/api/v1/regions/search", params={"q": "강남"}).json()
    assert gangnam["matched_count"] == 1
    assert gangnam["matched_regions"][0]["region"]["name"] == "강남·압구정"
    assert gangnam["matched_regions"][0]["hero_image_url"] == "https://tong.visitkorea.or.kr/cms/resource/56/3431756_image2_1.jpg"
    assert gangnam["matched_regions"][0]["region"]["hero_image_url"] == "https://tong.visitkorea.or.kr/cms/resource/56/3431756_image2_1.jpg"

    yongsan = client.get("/api/v1/regions/search", params={"q": "용산"}).json()
    assert yongsan["matched_count"] == 1
    assert yongsan["matched_regions"][0]["region"]["name"] == "용산·이태원"
    assert yongsan["matched_regions"][0]["hero_image_url"] == "https://tong.visitkorea.or.kr/cms/resource/52/3505552_image2_1.jpg"
    assert yongsan["matched_regions"][0]["region"]["hero_image_url"] == "https://tong.visitkorea.or.kr/cms/resource/52/3505552_image2_1.jpg"


def test_regions_list_and_search_include_new_seoul_and_gyeonggi_regions_by_default() -> None:
    mock_rows: list[dict[str, Any]] = [
        *_make_dense_mock_rows(
            "gyeonggi-yongin",
            attractions=4,
            restaurants=3,
            cafes=2,
            base_lat=37.2588,
            base_lng=127.1172,
            address_prefix="경기도 용인시 기흥구",
            first_attraction_name="한국민속촌",
        ),
        *_make_dense_mock_rows(
            "gyeonggi-seongnam",
            attractions=4,
            restaurants=3,
            cafes=2,
            base_lat=37.3812,
            base_lng=127.1489,
            address_prefix="경기도 성남시 분당구",
            first_attraction_name="율동공원",
        ),
        *_make_dense_mock_rows(
            "seoul-nowon",
            attractions=4,
            restaurants=3,
            cafes=2,
            base_lat=37.6242,
            base_lng=127.0928,
            address_prefix="서울특별시 노원구 공릉동",
            first_attraction_name="화랑대 철도공원",
        ),
    ]
    set_supabase_places_fetcher(lambda: mock_rows)

    # 기본 GET /api/v1/regions 가 5개 파일럿 + 밀도 기준 충족 신규 서울/경기 DB 권역을 함께 노출
    all_resp = client.get("/api/v1/regions")
    assert all_resp.status_code == 200
    all_regions = all_resp.json()["regions"]
    all_slugs = {r["slug"] for r in all_regions}
    assert {"gyeonggi-yongin", "gyeonggi-seongnam", "seoul-nowon"}.issubset(all_slugs)
    assert len(all_slugs) == 8
    for region in all_regions:
        assert isinstance(region["hero_image_url"], str) and region["hero_image_url"].startswith("https://")

    # include_expanded=false 지정 시에는 5개 파일럿만 반환
    pilot_only = client.get("/api/v1/regions", params={"include_expanded": False}).json()
    assert pilot_only["count"] == 5

    # 신규 경기도/서울 권역 한글 키워드·별칭 검색 확인
    assert client.get("/api/v1/regions/search", params={"q": "용인"}).json()["matched_regions"][0]["region"]["slug"] == "gyeonggi-yongin"
    assert client.get("/api/v1/regions/search", params={"q": "분당"}).json()["matched_regions"][0]["region"]["slug"] == "gyeonggi-seongnam"
    assert client.get("/api/v1/regions/search", params={"q": "공릉"}).json()["matched_regions"][0]["region"]["slug"] == "seoul-nowon"


def test_minimum_density_filter_excludes_incomplete_regions_and_exposes_active_regions() -> None:
    """최소 밀도 기준(총 8곳+, 관광지 3곳+, 식당 1곳+) 미달 권역은 제외하고 파일럿 5곳+충족 권역만 노출."""
    active_specs = [
        ("seoul-gangnam", 37.5112, 127.0315, "서울특별시 강남구"),
        ("seoul-yongsan", 37.5238, 126.9804, "서울특별시 용산구"),
        ("gyeonggi-yongin", 37.2588, 127.1172, "경기도 용인시 기흥구"),
        ("gyeonggi-goyang", 37.6562, 126.7660, "경기도 고양시 일산동구"),
        ("gyeonggi-gapyeong", 37.8148, 127.5234, "경기도 가평군 가평읍"),
        ("gyeonggi-suwon", 37.2821, 127.0138, "경기도 수원시 팔달구"),
        ("gyeonggi-yangpyeong", 37.5335, 127.3168, "경기도 양평군 양서면"),
        ("gyeonggi-paju", 37.7897, 126.6989, "경기도 파주시 탄현면"),
    ]
    mock_rows: list[dict[str, Any]] = []
    for slug, lat, lng, addr in active_specs:
        mock_rows.extend(
            _make_dense_mock_rows(
                slug,
                attractions=3,
                restaurants=3,
                cafes=2,
                base_lat=lat,
                base_lng=lng,
                address_prefix=addr,
            )
        )

    # 밀도 기준 미달 권역 4종:
    # 1) 총 7곳 (8곳 미만)
    mock_rows.extend(
        _make_dense_mock_rows(
            "gyeonggi-siheung",
            attractions=5,
            restaurants=1,
            cafes=1,
            base_lat=37.3801,
            base_lng=126.8030,
            address_prefix="경기도 시흥시",
        )
    )
    # 2) 1~5건짜리 소수 권역 (총 3곳)
    mock_rows.extend(
        _make_dense_mock_rows(
            "seoul-gwanak",
            attractions=2,
            restaurants=1,
            cafes=0,
            base_lat=37.4784,
            base_lng=126.9516,
            address_prefix="서울특별시 관악구",
        )
    )
    # 3) 총 10곳이지만 관광지(attraction)가 2곳 (< 3곳)
    mock_rows.extend(
        _make_dense_mock_rows(
            "gyeonggi-gwangju",
            attractions=2,
            restaurants=5,
            cafes=3,
            base_lat=37.4292,
            base_lng=127.2551,
            address_prefix="경기도 광주시",
        )
    )
    # 4) 총 9곳이지만 식당(restaurant)이 0곳 (< 1곳)
    mock_rows.extend(
        _make_dense_mock_rows(
            "gyeonggi-icheon",
            attractions=6,
            restaurants=0,
            cafes=3,
            base_lat=37.2720,
            base_lng=127.4350,
            address_prefix="경기도 이천시",
        )
    )

    set_supabase_places_fetcher(lambda: mock_rows)

    resp = client.get("/api/v1/regions")
    assert resp.status_code == 200
    body = resp.json()
    returned_slugs = {r["slug"] for r in body["regions"]}

    # 서울 5개 파일럿 + 활성 8개 = 총 13개 권역 노출
    assert body["count"] == 13
    expected_active = {
        "seochon-buamdong",
        "seongsu-seoulforest",
        "yeonnam-mangwon",
        "jamsil-songridangil",
        "ikseon-euljiro",
        *(slug for slug, _, _, _ in active_specs),
    }
    assert returned_slugs == expected_active

    # 미완성 4개 권역은 목록·상세·검색·랜덤 추천에서 모두 제외
    for excluded_slug in ("gyeonggi-siheung", "seoul-gwanak", "gyeonggi-gwangju", "gyeonggi-icheon"):
        assert excluded_slug not in returned_slugs
        assert client.get(f"/api/v1/regions/{excluded_slug}").status_code == 404

    assert client.get("/api/v1/regions/search", params={"q": "관악"}).json()["matched_count"] == 0
    assert client.get("/api/v1/regions/search", params={"q": "시흥"}).json()["matched_count"] == 0

    # 한글 지역명 및 대표 이미지 URL 매핑 검증
    for region in body["regions"]:
        assert any("가" <= ch <= "힣" for ch in region["name"]), f"Non-Korean region name: {region['name']}"
        assert isinstance(region["hero_image_url"], str) and region["hero_image_url"].startswith("https://")

    # '경기 용인', '서울 강남' 등 축약 한글 지역명 키워드 검색 정상 동작
    for query, expected_slug in (
        ("경기 용인", "gyeonggi-yongin"),
        ("경기 고양", "gyeonggi-goyang"),
        ("경기 가평", "gyeonggi-gapyeong"),
        ("경기 수원", "gyeonggi-suwon"),
        ("경기 양평", "gyeonggi-yangpyeong"),
        ("경기 파주", "gyeonggi-paju"),
        ("서울 강남", "seoul-gangnam"),
        ("서울 용산", "seoul-yongsan"),
    ):
        s_resp = client.get("/api/v1/regions/search", params={"q": query})
        assert s_resp.status_code == 200
        matched = s_resp.json()["matched_regions"]
        assert len(matched) >= 1, f"Query '{query}' did not match any region"
        assert matched[0]["region"]["slug"] == expected_slug
