import base64
from collections.abc import Generator

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.models.mission import GeminiMissionJudgment
from app.services import mission_verifier
from app.services.place_catalog import set_supabase_places_fetcher

client = TestClient(app)

# 테스트용 최소 유효 이미지 바이트 (JPEG, PNG, WebP)
SAMPLE_JPEG_BYTES = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xd9"
SAMPLE_JPEG_B64 = base64.b64encode(SAMPLE_JPEG_BYTES).decode("ascii")
SAMPLE_PNG_BYTES = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00"
SAMPLE_PNG_B64 = base64.b64encode(SAMPLE_PNG_BYTES).decode("ascii")
SAMPLE_WEBP_BYTES = b"RIFF\x1a\x00\x00\x00WEBPVP8 \x0e\x00\x00\x00\x00\x00\x00\x00"
SAMPLE_WEBP_B64 = base64.b64encode(SAMPLE_WEBP_BYTES).decode("ascii")


@pytest.fixture(autouse=True)
def clear_soft_lock() -> Generator[None, None, None]:
    mission_verifier.reset_soft_lock_state()
    set_supabase_places_fetcher(lambda: [])
    yield
    set_supabase_places_fetcher(None)


def test_haversine_distance_unit_accuracy() -> None:
    assert mission_verifier.haversine_distance_meters(37.5775, 126.9735, 37.5775, 126.9735) == 0.0
    # 위도 0.001도 차이는 약 111m
    dist = mission_verifier.haversine_distance_meters(37.5775, 126.9735, 37.5785, 126.9735)
    assert 108.0 <= dist <= 114.0


def test_allowed_radius_resolution_uses_seed_metadata_and_overrides() -> None:
    assert mission_verifier.resolve_allowed_radius_meters(place_id="seochon-daelim-museum") == 150
    assert mission_verifier.resolve_allowed_radius_meters(place_id="seongsu-seoul-forest") == 250
    assert mission_verifier.resolve_allowed_radius_meters(place_id="seongsu-d-museum") == 250
    assert mission_verifier.resolve_allowed_radius_meters(place_id="seochon-daelim-museum", is_large_venue=True) == 250
    assert mission_verifier.resolve_allowed_radius_meters(place_id="seongsu-seoul-forest", is_large_venue=False) == 150


def test_gps_gate_rejects_alley_spot_outside_150m(monkeypatch: pytest.MonkeyPatch) -> None:
    ai_called = False

    def fake_judge(*args, **kwargs) -> GeminiMissionJudgment:
        nonlocal ai_called
        ai_called = True
        return GeminiMissionJudgment(passed=True, comment="통과")

    monkeypatch.setattr(mission_verifier, "evaluate_photo_with_gemini", fake_judge)

    # 서촌 대림미술관(37.5775, 126.9735)에서 약 200m 북쪽(위도 +0.0018)
    response = client.post(
        "/api/missions/verify",
        json={
            "mission_id": "mission-gps-alley-fail",
            "place_id": "seochon-daelim-museum",
            "place_name": "대림미술관",
            "mission_description": "전시 공간 앞 파사드에서 인증샷 남기기",
            "current_lat": 37.5793,
            "current_lng": 126.9735,
            "target_lat": 37.5775,
            "target_lng": 126.9735,
            "image_base64": SAMPLE_JPEG_B64,
        },
    )

    assert response.status_code == 200
    body = response.json()
    assert body["passed"] is False
    assert body["gps_verified"] is False
    assert body["allowed_radius_meters"] == 150
    assert body["distance_meters"] > 150
    assert body["verification_stage"] == "gps_failed"
    assert body["failure_count"] == 0
    assert ai_called is False


def test_gps_gate_allows_large_park_venue_up_to_250m(monkeypatch: pytest.MonkeyPatch) -> None:
    def fake_judge(*args, **kwargs) -> GeminiMissionJudgment:
        return GeminiMissionJudgment(
            passed=True,
            comment="거울연못 수면에 숲이 반짝이네요! 완벽한 서울숲 인증샷!",
        )

    monkeypatch.setattr(mission_verifier, "evaluate_photo_with_gemini", fake_judge)

    # 서울숲(37.5444, 127.0376)에서 약 200m 떨어진 위치 -> 250m 이내 통과
    response = client.post(
        "/api/missions/verify",
        json={
            "mission_id": "mission-park-250m",
            "place_id": "seongsu-seoul-forest",
            "place_name": "서울숲 거울연못·사슴방사장",
            "mission_description": "거울연못 수면에 숲과 우리 모습이 함께 비치는 반영 사진 촬영하기",
            "current_lat": 37.5462,
            "current_lng": 127.0376,
            "target_lat": 37.5444,
            "target_lng": 127.0376,
            "image_base64": f"data:image/jpeg;base64,{SAMPLE_JPEG_B64}",
        },
    )

    assert response.status_code == 200
    body = response.json()
    assert body["passed"] is True
    assert body["gps_verified"] is True
    assert body["allowed_radius_meters"] == 250
    assert 150 < body["distance_meters"] <= 250
    assert body["verification_stage"] == "ai_passed"
    assert body["soft_lock_applied"] is False
    assert "서울숲" in body["comment"]


def test_soft_lock_auto_passes_on_third_attempt_after_two_ai_failures(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    ai_calls = 0

    def always_fail_judge(*args, **kwargs) -> GeminiMissionJudgment:
        nonlocal ai_calls
        ai_calls += 1
        return GeminiMissionJudgment(
            passed=False,
            comment="음식이나 카페 배경이 조금 더 잘 보이게 다시 한 번 찍어볼까요?",
        )

    monkeypatch.setattr(mission_verifier, "evaluate_photo_with_gemini", always_fail_judge)

    payload = {
        "mission_id": "mission-soft-lock-test",
        "place_id": "seochon-archivist",
        "place_name": "아키비스트 서촌",
        "mission_description": "아인슈페너 크림이 사라지기 전에 건배 샷 남기기",
        "current_lat": 37.57875,
        "current_lng": 126.97215,
        "target_lat": 37.5787,
        "target_lng": 126.9721,
        "image_base64": SAMPLE_JPEG_B64,
    }

    # 1회차 AI 실패
    first = client.post("/api/missions/verify", json=payload).json()
    assert first["passed"] is False
    assert first["gps_verified"] is True
    assert first["verification_stage"] == "ai_failed"
    assert first["soft_lock_applied"] is False
    assert first["failure_count"] == 1
    assert first["remaining_attempts_until_soft_lock"] == 1

    # 2회차 AI 실패
    second = client.post("/api/missions/verify", json=payload).json()
    assert second["passed"] is False
    assert second["gps_verified"] is True
    assert second["verification_stage"] == "ai_failed"
    assert second["soft_lock_applied"] is False
    assert second["failure_count"] == 2
    assert second["remaining_attempts_until_soft_lock"] == 0

    # 3회차: 소프트 락(신뢰 통과) 자동 통과 -> AI 재호출 없이 즉시 통과
    third = client.post("/api/missions/verify", json=payload).json()
    assert third["passed"] is True
    assert third["gps_verified"] is True
    assert third["verification_stage"] == "soft_lock_passed"
    assert third["soft_lock_applied"] is True
    assert third["failure_count"] == 0
    assert third["ai_provider"] == "soft-lock"
    assert ai_calls == 2


def test_multipart_upload_supported_for_verify_endpoint(monkeypatch: pytest.MonkeyPatch) -> None:
    def fake_judge(image_bytes: bytes, mime_type: str, mission_description: str, place_name: str | None) -> GeminiMissionJudgment:
        assert image_bytes == SAMPLE_JPEG_BYTES
        assert mime_type == "image/jpeg"
        return GeminiMissionJudgment(
            passed=True,
            comment="한옥 처마와 골목 감성이 그대로 담겼어요! 미션 통과!",
        )

    monkeypatch.setattr(mission_verifier, "evaluate_photo_with_gemini", fake_judge)

    response = client.post(
        "/api/missions/verify",
        data={
            "mission_id": "mission-multipart-01",
            "place_id": "ikseon-hanok-alley",
            "place_name": "익선동 한옥거리",
            "mission_description": "100년 한옥 골목 처마 아래서 뉴트로 감성 인물 사진 남기기",
            "current_lat": "37.57435",
            "current_lng": "126.98985",
            "target_lat": "37.5743",
            "target_lng": "126.9898",
        },
        files={"image": ("mission.jpg", SAMPLE_JPEG_BYTES, "image/jpeg")},
    )

    assert response.status_code == 200
    body = response.json()
    assert body["passed"] is True
    assert body["gps_verified"] is True
    assert body["allowed_radius_meters"] == 150
    assert body["verification_stage"] == "ai_passed"


def test_rejects_invalid_image_format_with_friendly_korean_error() -> None:
    corrupt_b64 = base64.b64encode(b"this-is-plain-text-not-an-image").decode("ascii")
    response = client.post(
        "/api/missions/verify",
        json={
            "mission_id": "mission-bad-image",
            "place_id": "seochon-daelim-museum",
            "mission_description": "전시 공간 앞 인증샷",
            "current_lat": 37.5775,
            "current_lng": 126.9735,
            "target_lat": 37.5775,
            "target_lng": 126.9735,
            "image_base64": corrupt_b64,
        },
    )
    assert response.status_code == 400
    body = response.json()
    assert "이미지 형식" in body["detail"]
    assert body["retryable"] is False


def test_accepts_png_and_webp_magic_bytes(monkeypatch: pytest.MonkeyPatch) -> None:
    seen_mimes: list[str] = []

    def fake_judge(image_bytes: bytes, mime_type: str, mission_description: str, place_name: str | None) -> GeminiMissionJudgment:
        seen_mimes.append(mime_type)
        return GeminiMissionJudgment(passed=True, comment="선명하게 잘 찍혔어요!")

    monkeypatch.setattr(mission_verifier, "evaluate_photo_with_gemini", fake_judge)

    for b64, expected_mime in [(SAMPLE_PNG_B64, "image/png"), (SAMPLE_WEBP_B64, "image/webp")]:
        resp = client.post(
            "/api/missions/verify",
            json={
                "mission_id": f"mission-{expected_mime}",
                "place_id": "seochon-daelim-museum",
                "mission_description": "인증샷 촬영하기",
                "current_lat": 37.5775,
                "current_lng": 126.9735,
                "target_lat": 37.5775,
                "target_lng": 126.9735,
                "image_base64": b64,
                "mime_type": expected_mime,
            },
        )
        assert resp.status_code == 200
        assert resp.json()["passed"] is True

    assert seen_mimes == ["image/png", "image/webp"]


def test_gemini_timeout_returns_retryable_504_korean_error(monkeypatch: pytest.MonkeyPatch) -> None:
    def timeout_judge(*args, **kwargs) -> GeminiMissionJudgment:
        raise mission_verifier.MissionVerificationError(
            "AI 사진 판별 응답이 지연되고 있어요. 잠시 후 다시 시도해 주세요.",
            status_code=504,
        )

    monkeypatch.setattr(mission_verifier, "evaluate_photo_with_gemini", timeout_judge)

    resp = client.post(
        "/api/missions/verify",
        json={
            "mission_id": "mission-timeout",
            "place_id": "seochon-daelim-museum",
            "mission_description": "전시 공간 앞 인증샷",
            "current_lat": 37.5775,
            "current_lng": 126.9735,
            "target_lat": 37.5775,
            "target_lng": 126.9735,
            "image_base64": SAMPLE_JPEG_B64,
        },
    )
    assert resp.status_code == 504
    body = resp.json()
    assert body["retryable"] is True
    assert "지연" in body["detail"]


def test_mission_pool_endpoint_covers_all_five_pilot_regions() -> None:
    resp = client.get("/api/missions/pool")
    assert resp.status_code == 200
    body = resp.json()
    assert body["count"] >= 60
    assert body["total_missions"] >= 120
    regions_seen = {item["region_slug"] for item in body["items"]}
    assert regions_seen == {
        "seochon-buamdong",
        "seongsu-seoulforest",
        "yeonnam-mangwon",
        "jamsil-songridangil",
        "ikseon-euljiro",
    }


def test_mission_pool_and_radius_support_new_gyeonggi_db_region() -> None:
    set_supabase_places_fetcher(
        lambda: [
            {
                "id": "tour-gyeonggi-126535",
                "region_slug": "gyeonggi-suwon",
                "cluster": "gyeonggi-suwon-c001001",
                "name": "수원 화성행궁",
                "category": "attraction",
                "lat": 37.28215,
                "lng": 127.01382,
                "address": "경기도 수원시 팔달구 정조로 825",
                "stay_minutes": 70,
                "is_large_venue": True,
                "signature": "조선 최대 규모의 행궁",
                "description": "수원 화성 대표 유적지",
                "mission_prompts": ["신풍루 정문 앞 인증샷 찍기", "행궁 돌담길 스냅 남기기"],
            }
        ]
    )

    pool_resp = client.get("/api/missions/pool", params={"region_slug": "gyeonggi-suwon"})
    assert pool_resp.status_code == 200
    body = pool_resp.json()
    assert body["count"] == 1
    assert body["items"][0]["place_id"] == "tour-gyeonggi-126535"
    assert body["items"][0]["allowed_radius_meters"] == 250
    assert mission_verifier.resolve_allowed_radius_meters(place_id="tour-gyeonggi-126535") == 250
