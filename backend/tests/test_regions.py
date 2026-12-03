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
        # Supabase DB에만 존재하는 강릉 권역 4곳
        {
            "id": "tour-gangneung-01",
            "region_slug": "gangwon-gangneung",
            "cluster": "anmok-beach",
            "name": "안목해변 커피거리",
            "category": "attraction",
            "lat": 37.7724,
            "lng": 128.9472,
            "address": "강원특별자치도 강릉시 창해로14번길 20-1",
            "image_url": "https://cdn.example.com/anmok.jpg",
            "stay_minutes": 60,
            "parking_walk_min": 1,
            "walk_difficulty": "easy",
            "operating_hours": "00:00-24:00",
            "signature": "동해 수평선과 로스터리 카페 거리",
            "description": "파도 소리를 들으며 걷는 강릉 대표 해변",
            "tags": ["coupleDate", "friendsTrip"],
            "mission_prompts": [
                "안목해변 바다를 배경으로 커피잔 들고 인증샷 찍기",
                "방파제 산책로에서 수평선과 함께 실루엣 샷 남기기",
            ],
        },
        {
            "id": "tour-gangneung-02",
            "region_slug": "gangwon-gangneung",
            "cluster": "anmok-beach",
            "name": "안목 해물칼국수",
            "category": "restaurant",
            "meal_slot": "lunch",
            "lat": 37.7731,
            "lng": 128.9465,
            "address": "강원특별자치도 강릉시 견소동 12",
            "stay_minutes": 60,
            "parking_walk_min": 1,
            "walk_difficulty": "easy",
            "operating_hours": "10:30-20:30",
            "signature": "장칼국수와 동해 가리비전",
            "description": "안목해변 도보 2분 거리의 로컬 칼국수 맛집",
            "tags": ["coupleDate", "familyTrip"],
            "mission_prompts": [
                "김이 모락모락 나는 장칼국수 한 그릇 항공샷 남기기",
                "가게 앞 바다 풍경과 함께 식사 전 인증샷 찍기",
            ],
        },
        {
            "id": "tour-gangneung-03",
            "region_slug": "gangwon-gangneung",
            "cluster": "anmok-beach",
            "name": "보사노바 커피로스터스",
            "category": "cafe",
            "lat": 37.7720,
            "lng": 128.9478,
            "address": "강원특별자치도 강릉시 창해로14번길 28",
            "stay_minutes": 50,
            "parking_walk_min": 2,
            "walk_difficulty": "easy",
            "operating_hours": "09:00-22:00",
            "signature": "오션뷰 루프탑 핸드드립",
            "description": "안목해변이 한눈에 내려다보이는 루프탑 카페",
            "tags": ["coupleDate", "soloHealing"],
            "mission_prompts": [
                "오션뷰 창가 자리에서 드립커피와 파도 함께 찍기",
                "루프탑 난간에서 바다 배경 브이 포즈 남기기",
            ],
        },
        {
            "id": "tour-gangneung-04",
            "region_slug": "gangwon-gangneung",
            "cluster": "gyeongpo-lake",
            "name": "초당 순두부마을 저녁상",
            "category": "restaurant",
            "meal_slot": "dinner",
            "lat": 37.7905,
            "lng": 128.9146,
            "address": "강원특별자치도 강릉시 초당순두부길 77",
            "stay_minutes": 60,
            "parking_walk_min": 0,
            "walk_difficulty": "easy",
            "operating_hours": "11:00-21:00",
            "signature": "짬뽕순두부와 모두부 정식",
            "description": "강릉 초당동 대표 순두부 전문점",
            "tags": ["coupleDate", "familyTrip"],
            "mission_prompts": [
                "하얀 초당순두부와 반찬 한 상 차림 사진 찍기",
                "초당동 소나무 길 입구에서 저녁 산책 인증샷 남기기",
            ],
        },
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
        {
            "id": "tour-gangnam-01",
            "region_slug": "seoul-gangnam",
            "cluster": "seoul-gangnam-core",
            "name": "논현문화마루도서관",
            "category": "attraction",
            "lat": 37.5112,
            "lng": 127.0315,
            "address": "서울특별시 강남구 논현로 131길",
            "image_url": "https://tong.visitkorea.or.kr/cms/resource/56/3431756_image2_1.jpg",
            "stay_minutes": 60,
            "walk_difficulty": "easy",
            "operating_hours": "09:00-20:00",
            "signature": "도심 문화 라운지",
            "description": "강남 도심 속 복합 문화 공간",
            "tags": ["soloHealing"],
            "mission_prompts": ["입구 포토존에서 인증샷 찍기"],
        },
        {
            "id": "tour-yongsan-01",
            "region_slug": "seoul-yongsan",
            "cluster": "seoul-yongsan-core",
            "name": "국립중앙박물관 전통염료식물원",
            "category": "attraction",
            "lat": 37.5238,
            "lng": 126.9804,
            "address": "서울특별시 용산구 서빙고로 137",
            "image_url": "https://tong.visitkorea.or.kr/cms/resource/52/3505552_image2_1.jpg",
            "stay_minutes": 60,
            "walk_difficulty": "easy",
            "operating_hours": "10:00-18:00",
            "signature": "남산이 보이는 박물관 정원",
            "description": "용산 국립중앙박물관 야외 산책 스팟",
            "tags": ["coupleDate"],
            "mission_prompts": ["남산타워와 정원을 한 프레임에 담기"],
        },
    ]
    set_supabase_places_fetcher(lambda: mock_rows)

    gangnam = client.get("/api/v1/regions/search", params={"q": "강남"}).json()
    assert gangnam["matched_count"] == 1
    assert gangnam["matched_regions"][0]["region"]["name"] == "강남·압구정"
    assert gangnam["matched_regions"][0]["hero_image_url"] == "https://tong.visitkorea.or.kr/cms/resource/56/3431756_image2_1.jpg"

    yongsan = client.get("/api/v1/regions/search", params={"q": "용산"}).json()
    assert yongsan["matched_count"] == 1
    assert yongsan["matched_regions"][0]["region"]["name"] == "용산·이태원"
    assert yongsan["matched_regions"][0]["hero_image_url"] == "https://tong.visitkorea.or.kr/cms/resource/52/3505552_image2_1.jpg"


def test_regions_list_and_search_include_new_seoul_and_gyeonggi_regions_by_default() -> None:
    mock_rows: list[dict[str, Any]] = [
        {
            "id": "tour-gyeonggi-yongin-01",
            "region_slug": "gyeonggi-yongin",
            "cluster": "gyeonggi-yongin-c001001",
            "name": "한국민속촌",
            "category": "attraction",
            "lat": 37.2588,
            "lng": 127.1172,
            "address": "경기도 용인시 기흥구 민속촌로 90",
            "stay_minutes": 70,
            "walk_difficulty": "easy",
            "operating_hours": "10:00-18:30",
            "signature": "전통 한옥 테마파크",
            "description": "용인 대표 명소",
            "tags": ["familyTrip"],
            "mission_prompts": ["입구에서 인증샷 찍기", "한옥 골목 스냅 남기기"],
        },
        {
            "id": "tour-gyeonggi-seongnam-01",
            "region_slug": "gyeonggi-seongnam",
            "cluster": "gyeonggi-seongnam-c001001",
            "name": "율동공원",
            "category": "attraction",
            "lat": 37.3812,
            "lng": 127.1489,
            "address": "경기도 성남시 분당구 문정로 145",
            "stay_minutes": 60,
            "walk_difficulty": "easy",
            "operating_hours": "00:00-24:00",
            "signature": "분당 호수 산책로",
            "description": "성남 분당 대표 호수 공원",
            "tags": ["soloHealing"],
            "mission_prompts": ["호수 산책로 인증샷 찍기", "수변 데크 스냅 남기기"],
        },
        {
            "id": "tour-seoul-nowon-01",
            "region_slug": "seoul-nowon",
            "cluster": "seoul-nowon-c001001",
            "name": "화랑대 철도공원",
            "category": "attraction",
            "lat": 37.6242,
            "lng": 127.0928,
            "address": "서울특별시 노원구 공릉동 29-51",
            "stay_minutes": 60,
            "walk_difficulty": "easy",
            "operating_hours": "00:00-24:00",
            "signature": "경춘선숲길 레트로 기차공원",
            "description": "노원 공릉동 철길 산책 공원",
            "tags": ["coupleDate"],
            "mission_prompts": ["구 화랑대역 간판 앞 인증샷 찍기", "기차 옆 산책 스냅 남기기"],
        },
    ]
    set_supabase_places_fetcher(lambda: mock_rows)

    # 기본 GET /api/v1/regions 가 5개 파일럿 + 신규 서울/경기 DB 권역을 함께 노출
    all_resp = client.get("/api/v1/regions")
    assert all_resp.status_code == 200
    all_slugs = {r["slug"] for r in all_resp.json()["regions"]}
    assert {"gyeonggi-yongin", "gyeonggi-seongnam", "seoul-nowon"}.issubset(all_slugs)
    assert len(all_slugs) == 8

    # include_expanded=false 지정 시에는 5개 파일럿만 반환
    pilot_only = client.get("/api/v1/regions", params={"include_expanded": False}).json()
    assert pilot_only["count"] == 5

    # 신규 경기도/서울 권역 한글 키워드·별칭 검색 확인
    assert client.get("/api/v1/regions/search", params={"q": "용인"}).json()["matched_regions"][0]["region"]["slug"] == "gyeonggi-yongin"
    assert client.get("/api/v1/regions/search", params={"q": "분당"}).json()["matched_regions"][0]["region"]["slug"] == "gyeonggi-seongnam"
    assert client.get("/api/v1/regions/search", params={"q": "공릉"}).json()["matched_regions"][0]["region"]["slug"] == "seoul-nowon"
