import base64

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.models.mission import GeminiMissionJudgment
from app.services import mission_verifier

client = TestClient(app)

# 테스트용 1x1 JPEG 최소 바이트(헤더+바디)
SAMPLE_IMAGE_BYTES = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xd9"
SAMPLE_IMAGE_B64 = base64.b64encode(SAMPLE_IMAGE_BYTES).decode("ascii")


@pytest.fixture(autouse=True)
def clear_soft_lock() -> None:
    mission_verifier.reset_soft_lock_state()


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
            "image_base64": SAMPLE_IMAGE_B64,
        },
    )

    assert response.status_code == 200
    body = response.json()
    assert body["passed"] is False
    assert body["gps_verified"] is False
    assert body["allowed_radius_meters"] == 150
    assert body["distance_meters"] > 150
    assert body["verification_stage"] == "gps_failed"
    assert body["failure_count"] == 0  # GPS 실패는 소프트 락 AI 실패 카운트에 포함되지 않음
    assert ai_called is False


def test_gps_gate_allows_large_park_venue_up_to_250m(monkeypatch: pytest.MonkeyPatch) -> None:
    def fake_judge(*args, **kwargs) -> GeminiMissionJudgment:
        return GeminiMissionJudgment(
            passed=True,
            comment="거울연못 수면에 숲이 반짝이네요! 완벽한 서울숲 인증샷!",
        )

    monkeypatch.setattr(mission_verifier, "evaluate_photo_with_gemini", fake_judge)

    # 서울숲(37.5444, 127.0376)에서 약 200m 떨어진 위치(위도 +0.0018) -> 250m 이내이므로 통과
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
            "image_base64": f"data:image/jpeg;base64,{SAMPLE_IMAGE_B64}",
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
        "image_base64": SAMPLE_IMAGE_B64,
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
        assert image_bytes == SAMPLE_IMAGE_BYTES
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
        files={"image": ("mission.jpg", SAMPLE_IMAGE_BYTES, "image/jpeg")},
    )

    assert response.status_code == 200
    body = response.json()
    assert body["passed"] is True
    assert body["gps_verified"] is True
    assert body["allowed_radius_meters"] == 150
    assert body["verification_stage"] == "ai_passed"
