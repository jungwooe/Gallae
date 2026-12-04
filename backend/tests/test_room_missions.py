from collections.abc import Generator
from datetime import datetime, timezone
import json
from pathlib import Path
import re

import httpx
import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.models.room import RoomMissionItem
from app.services.room_missions import (
    InMemoryRoomMissionStore,
    SupabaseRoomMissionStore,
    _mask_sensitive_text,
    set_room_mission_store,
)

client = TestClient(app)


def _sample_missions(room_id: str) -> list[RoomMissionItem]:
    now = datetime(2026, 12, 3, 11, 0, 0, tzinfo=timezone.utc)
    return [
        RoomMissionItem(
            id="11111111-1111-4111-8111-111111111111",
            room_id=room_id,
            day_number=1,
            stop_order=1,
            place_id="seochon-daelim-museum",
            place_name="대림미술관",
            category="attraction",
            mission_content="전시 공간 앞 파사드에서 인증샷 남기기",
            status="completed",
            is_completed=True,
            completed_by="지민",
            completed_at=now,
        ),
        RoomMissionItem(
            id="22222222-2222-4222-8222-222222222222",
            room_id=room_id,
            day_number=1,
            stop_order=2,
            place_id="seochon-archivist",
            place_name="아키비스트 서촌",
            category="cafe",
            mission_content="아인슈페너 크림 건배 샷 남기기",
            status="pending",
            is_completed=False,
        ),
        RoomMissionItem(
            id="33333333-3333-4333-8333-333333333333",
            room_id=room_id,
            day_number=2,
            stop_order=1,
            place_id="buam-gyeyeolsa",
            place_name="계열사",
            category="restaurant",
            mission_content="바삭한 치킨과 통감자튀김 완주 건배 인증하기",
            status="pending",
            is_completed=False,
        ),
    ]


@pytest.fixture()
def seeded_store() -> Generator[InMemoryRoomMissionStore, None, None]:
    store = InMemoryRoomMissionStore()
    room_id = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    store.seed_room(
        room_code="ABC123",
        room_id=room_id,
        missions=_sample_missions(room_id),
    )
    set_room_mission_store(store)
    yield store
    set_room_mission_store(None)


def test_skip_mission_sets_skipped_status_reason_and_distinguishes_from_completed(
    seeded_store: InMemoryRoomMissionStore,
) -> None:
    # 1) 소문자 코드 입력도 대문자로 정규화되며, 사유·실행자 저장과 완료 미션 구분 확인
    skip_resp = client.post(
        "/api/rooms/abc123/missions/22222222-2222-4222-8222-222222222222/skip",
        json={"reason": "휴무/웨이팅", "skipped_by": "민수"},
    )
    assert skip_resp.status_code == 200
    body = skip_resp.json()
    assert body["room_code"] == "ABC123"

    mission = body["mission"]
    assert mission["id"] == "22222222-2222-4222-8222-222222222222"
    assert mission["status"] == "skipped"
    assert mission["is_completed"] is False
    assert mission["completed_by"] is None
    assert mission["completed_at"] is None
    assert mission["skip_reason"] == "휴무/웨이팅"
    assert mission["skipped_by"] == "민수"
    assert mission["skipped_at"] is not None

    # Day 1은 completed 1 + skipped 1 = 완료 판단, Day 2는 pending 1 남아 있어 전체는 아직 미완료
    progress = body["progress"]
    assert progress["total_count"] == 3
    assert progress["completed_count"] == 1
    assert progress["skipped_count"] == 1
    assert progress["pending_count"] == 1
    assert progress["resolved_count"] == 2
    assert progress["is_trip_completed"] is False
    assert progress["can_enter_recap"] is False
    assert progress["days"][0]["day_number"] == 1
    assert progress["days"][0]["completed_count"] == 1
    assert progress["days"][0]["skipped_count"] == 1
    assert progress["days"][0]["is_day_completed"] is True
    assert progress["days"][1]["day_number"] == 2
    assert progress["days"][1]["is_day_completed"] is False

    # 2) 마지막 남은 Day 2 미션을 본문 없이 건너뛰면 전체 여행 완료 + 리캡 진입 허용
    final_skip = client.post(
        "/api/rooms/ABC123/missions/33333333-3333-4333-8333-333333333333/skip",
    )
    assert final_skip.status_code == 200
    final_body = final_skip.json()
    assert final_body["mission"]["status"] == "skipped"
    assert final_body["mission"]["is_completed"] is False
    assert final_body["mission"]["skip_reason"] is None

    final_progress = final_body["progress"]
    assert final_progress["completed_count"] == 1
    assert final_progress["skipped_count"] == 2
    assert final_progress["pending_count"] == 0
    assert final_progress["resolved_count"] == 3
    assert final_progress["progress_ratio"] == 1.0
    assert final_progress["is_trip_completed"] is True
    assert final_progress["can_enter_recap"] is True

    # 3) 목록 조회에서도 기존 완료 미션과 건너뛴 미션이 명확히 구분되는지 확인
    list_resp = client.get("/api/rooms/ABC123/missions")
    assert list_resp.status_code == 200
    list_body = list_resp.json()
    by_id = {item["id"]: item for item in list_body["missions"]}
    assert by_id["11111111-1111-4111-8111-111111111111"]["status"] == "completed"
    assert by_id["11111111-1111-4111-8111-111111111111"]["is_completed"] is True
    assert by_id["11111111-1111-4111-8111-111111111111"]["completed_by"] == "지민"
    assert by_id["22222222-2222-4222-8222-222222222222"]["status"] == "skipped"
    assert by_id["22222222-2222-4222-8222-222222222222"]["is_completed"] is False
    assert by_id["22222222-2222-4222-8222-222222222222"]["skip_reason"] == "휴무/웨이팅"
    assert list_body["progress"]["is_trip_completed"] is True
    assert list_body["progress"]["can_enter_recap"] is True


def test_patch_status_transitions_cleanly_between_completed_skipped_and_pending(
    seeded_store: InMemoryRoomMissionStore,
) -> None:
    mission_id = "11111111-1111-4111-8111-111111111111"

    # completed -> skipped 전환 시 완료 필드가 초기화되고 건너뛰기 필드가 채워져야 함
    to_skipped = client.patch(
        f"/api/rooms/ABC123/missions/{mission_id}/status",
        json={"status": "skipped", "actor_nickname": "서연", "reason": "일정 변경"},
    )
    assert to_skipped.status_code == 200
    m_skip = to_skipped.json()["mission"]
    assert m_skip["status"] == "skipped"
    assert m_skip["is_completed"] is False
    assert m_skip["completed_by"] is None
    assert m_skip["completed_at"] is None
    assert m_skip["skip_reason"] == "일정 변경"
    assert m_skip["skipped_by"] == "서연"
    assert m_skip["skipped_at"] is not None

    # skipped -> completed 전환 시 건너뛰기 필드가 초기화되고 완료 필드가 채워져야 함
    to_completed = client.patch(
        f"/api/rooms/ABC123/missions/{mission_id}/status",
        json={"status": "completed", "actor_nickname": "지민"},
    )
    assert to_completed.status_code == 200
    m_done = to_completed.json()["mission"]
    assert m_done["status"] == "completed"
    assert m_done["is_completed"] is True
    assert m_done["completed_by"] == "지민"
    assert m_done["completed_at"] is not None
    assert m_done["skip_reason"] is None
    assert m_done["skipped_by"] is None
    assert m_done["skipped_at"] is None

    # completed -> pending 전환 시 양쪽 메타데이터 모두 초기화
    to_pending = client.patch(
        f"/api/rooms/ABC123/missions/{mission_id}/status",
        json={"status": "pending"},
    )
    assert to_pending.status_code == 200
    m_pending = to_pending.json()["mission"]
    assert m_pending["status"] == "pending"
    assert m_pending["is_completed"] is False
    assert m_pending["completed_by"] is None
    assert m_pending["skipped_at"] is None


def test_skip_mission_returns_422_for_invalid_code_and_404_for_missing_entities(
    seeded_store: InMemoryRoomMissionStore,
) -> None:
    bad_code = client.post("/api/rooms/AB1/missions/22222222-2222-4222-8222-222222222222/skip")
    assert bad_code.status_code == 422

    missing_room = client.post("/api/rooms/ZZZZ99/missions/22222222-2222-4222-8222-222222222222/skip")
    assert missing_room.status_code == 404

    missing_mission = client.post("/api/rooms/ABC123/missions/99999999-9999-4999-8999-999999999999/skip")
    assert missing_mission.status_code == 404


def test_supabase_room_mission_store_patches_skipped_and_masks_sensitive_tokens() -> None:
    room_id = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
    m1_id = "11111111-1111-4111-8111-111111111111"
    m2_id = "22222222-2222-4222-8222-222222222222"
    patched_payloads: list[dict] = []

    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.path == "/rest/v1/rooms" and request.method == "GET":
            return httpx.Response(200, json=[{"id": room_id, "invite_code": "XYZ789"}])

        if request.url.path == "/rest/v1/room_missions" and request.method == "PATCH":
            payload = json.loads(request.content.decode("utf-8"))
            patched_payloads.append(payload)
            assert request.headers.get("Prefer") == "return=representation"
            return httpx.Response(
                200,
                json=[
                    {
                        "id": m2_id,
                        "room_id": room_id,
                        "day_number": 1,
                        "stop_order": 2,
                        "place_id": "seochon-archivist",
                        "place_name": "아키비스트 서촌",
                        "category": "cafe",
                        "mission_content": "아인슈페너 건배 샷",
                        "status": "skipped",
                        "is_completed": False,
                        "completed_by": None,
                        "completed_at": None,
                        "skip_reason": payload["skip_reason"],
                        "skipped_by": payload["skipped_by"],
                        "skipped_at": payload["skipped_at"],
                    }
                ],
            )

        if request.url.path == "/rest/v1/room_missions" and request.method == "GET":
            return httpx.Response(
                200,
                json=[
                    {
                        "id": m1_id,
                        "room_id": room_id,
                        "day_number": 1,
                        "stop_order": 1,
                        "place_id": "seochon-daelim-museum",
                        "place_name": "대림미술관",
                        "category": "attraction",
                        "mission_content": "전시 앞 인증샷",
                        "status": "completed",
                        "is_completed": True,
                        "completed_by": "지민",
                        "completed_at": "2026-12-03T11:00:00+00:00",
                        "skip_reason": None,
                        "skipped_by": None,
                        "skipped_at": None,
                    },
                    {
                        "id": m2_id,
                        "room_id": room_id,
                        "day_number": 1,
                        "stop_order": 2,
                        "place_id": "seochon-archivist",
                        "place_name": "아키비스트 서촌",
                        "category": "cafe",
                        "mission_content": "아인슈페너 건배 샷",
                        "status": "skipped",
                        "is_completed": False,
                        "completed_by": None,
                        "completed_at": None,
                        "skip_reason": "휴무/웨이팅",
                        "skipped_by": "민수",
                        "skipped_at": "2026-12-03T11:30:00+00:00",
                    },
                ],
            )

        return httpx.Response(404, json=[])

    transport = httpx.MockTransport(handler)
    store = SupabaseRoomMissionStore(
        supabase_url="https://example.supabase.co",
        api_key="eyJ-test-jwt-key",
        client_factory=lambda: httpx.Client(transport=transport),
    )

    updated, all_missions = store.update_mission_status(
        "XYZ789",
        m2_id,
        status="skipped",
        actor_nickname="민수",
        reason="휴무/웨이팅",
    )
    assert len(patched_payloads) == 1
    assert patched_payloads[0]["status"] == "skipped"
    assert patched_payloads[0]["is_completed"] is False
    assert patched_payloads[0]["skip_reason"] == "휴무/웨이팅"
    assert updated.status == "skipped"
    assert updated.is_completed is False
    assert len(all_missions) == 2

    # 민감 쿼리 파라미터 마스킹 확인
    masked = _mask_sensitive_text("https://api.example.com/v1?serviceKey=SECRET123&apikey=KEY456")
    assert "SECRET123" not in masked
    assert "KEY456" not in masked
    assert "serviceKey=***" in masked
    assert "apikey=***" in masked


def test_room_missions_code_columns_match_supabase_schema_and_migration_sql() -> None:
    """room_missions 조회·수정 백엔드 코드의 모든 컬럼이 schema.sql 및 마이그레이션 SQL과 100% 일치하는지 검증."""
    backend_root = Path(__file__).resolve().parents[1]
    schema_sql = (backend_root / "supabase" / "schema.sql").read_text(encoding="utf-8")
    migration_sql = (
        backend_root / "supabase" / "migrations" / "20261203_add_room_missions_skipped_status.sql"
    ).read_text(encoding="utf-8")

    # schema.sql의 CREATE TABLE public.room_missions (...) 블록에서 컬럼명 추출
    table_match = re.search(
        r"CREATE TABLE IF NOT EXISTS public\.room_missions\s*\((.*?)\n\);",
        schema_sql,
        flags=re.DOTALL,
    )
    assert table_match is not None
    schema_columns: set[str] = set()
    for line in table_match.group(1).splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("--") or stripped.upper().startswith("CONSTRAINT "):
            continue
        col_match = re.match(r"^([a-z_][a-z0-9_]*)\s+", stripped)
        if col_match:
            schema_columns.add(col_match.group(1))

    # 코드에서 SELECT/매핑하는 전체 컬럼 및 Pydantic 모델 필드 비교
    select_columns = {
        col.strip()
        for col in SupabaseRoomMissionStore.MISSION_SELECT_COLS.split(",")
        if col.strip()
    }
    model_columns = set(RoomMissionItem.model_fields.keys())
    assert select_columns == model_columns
    assert select_columns.issubset(schema_columns), (
        f"Missing columns in schema.sql: {sorted(select_columns - schema_columns)}"
    )

    # 신규 컬럼(status, skip_reason, skipped_by, skipped_at)이 마이그레이션 SQL과
    # schema.sql의 idempotent ALTER TABLE 양쪽 모두에 선언되어 있는지 확인
    new_columns = {"status", "skip_reason", "skipped_by", "skipped_at"}
    for col in new_columns:
        pattern = rf"ADD COLUMN IF NOT EXISTS\s+{re.escape(col)}\b"
        assert re.search(pattern, migration_sql), f"Missing {col} in migration SQL"
        assert re.search(pattern, schema_sql), f"Missing idempotent ALTER TABLE for {col} in schema.sql"
