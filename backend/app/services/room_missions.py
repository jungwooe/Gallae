"""동행자 방 미션(`room_missions`) 상태 관리(pending/completed/skipped) 및 진행률·리캡 판정 서비스."""

from __future__ import annotations

import logging
import re
import threading
from collections import defaultdict
from datetime import datetime, timezone
from typing import Any, Protocol

import httpx

from app.core.config import get_settings
from app.models.room import (
    DayMissionProgress,
    RoomMissionCategory,
    RoomMissionItem,
    RoomMissionStatus,
    RoomProgressSummary,
)

logger = logging.getLogger("travel_mission.room_missions")

ROOM_CODE_PATTERN = re.compile(r"^[A-Z0-9]{6}$")
SUPABASE_TIMEOUT_SECONDS = 5.0
_SENSITIVE_QUERY_RE = re.compile(
    r"((?:serviceKey|apikey|api_key|token)=)[^&\s'\"}\]>]+",
    flags=re.IGNORECASE,
)


class RoomMissionError(Exception):
    """동행자 방 미션 조회/갱신 중 발생한 도메인 또는 저장소 오류."""

    def __init__(self, message: str, status_code: int = 400) -> None:
        super().__init__(message)
        self.message = message
        self.status_code = status_code


def _mask_sensitive_text(text: str) -> str:
    """로그 출력 전 URL 쿼리 내 민감 토큰(serviceKey, apikey 등)을 마스킹합니다."""
    return _SENSITIVE_QUERY_RE.sub(r"\1***", str(text))


def normalize_room_code(room_code: str) -> str:
    """6자리 영숫자 방 초대 코드를 대문자로 정규화하고 형식을 검증합니다."""
    cleaned = (room_code or "").strip().upper()
    if not ROOM_CODE_PATTERN.match(cleaned):
        raise RoomMissionError(
            "방 초대 코드는 대문자 영문·숫자 6자리여야 해요.",
            status_code=422,
        )
    return cleaned


def _clean_optional_text(value: str | None, *, max_length: int) -> str | None:
    if value is None:
        return None
    cleaned = value.strip()
    if not cleaned:
        return None
    return cleaned[:max_length]


def _parse_iso_datetime(value: Any) -> datetime | None:
    if value is None:
        return None
    if isinstance(value, datetime):
        return value if value.tzinfo is not None else value.replace(tzinfo=timezone.utc)
    text = str(value).strip()
    if not text:
        return None
    if text.endswith("Z"):
        text = f"{text[:-1]}+00:00"
    try:
        parsed = datetime.fromisoformat(text)
        return parsed if parsed.tzinfo is not None else parsed.replace(tzinfo=timezone.utc)
    except ValueError:
        return None


def _row_to_room_mission(row: dict[str, Any]) -> RoomMissionItem:
    """Supabase `public.room_missions` 행을 `RoomMissionItem`으로 정규화합니다."""
    raw_is_completed = bool(row.get("is_completed", False))
    raw_status = str(row.get("status") or "").strip().lower()
    if raw_status in ("pending", "completed", "skipped"):
        status: RoomMissionStatus = raw_status  # type: ignore[assignment]
    else:
        status = "completed" if raw_is_completed else "pending"

    raw_category = str(row.get("category") or "attraction").strip().lower()
    category: RoomMissionCategory = (
        raw_category if raw_category in ("attraction", "cafe", "restaurant") else "attraction"  # type: ignore[assignment]
    )

    is_completed = status == "completed"
    return RoomMissionItem(
        id=str(row["id"]),
        room_id=str(row["room_id"]),
        day_number=int(row.get("day_number") or 1),
        stop_order=int(row.get("stop_order") or 1),
        place_id=str(row.get("place_id") or ""),
        place_name=str(row.get("place_name") or ""),
        category=category,
        mission_content=str(row.get("mission_content") or ""),
        status=status,
        is_completed=is_completed,
        completed_by=str(row["completed_by"]) if is_completed and row.get("completed_by") else None,
        completed_at=_parse_iso_datetime(row.get("completed_at")) if is_completed else None,
        skip_reason=str(row["skip_reason"]) if status == "skipped" and row.get("skip_reason") else None,
        skipped_by=str(row["skipped_by"]) if status == "skipped" and row.get("skipped_by") else None,
        skipped_at=_parse_iso_datetime(row.get("skipped_at")) if status == "skipped" else None,
    )


def apply_mission_status_transition(
    mission: RoomMissionItem,
    *,
    status: RoomMissionStatus,
    actor_nickname: str | None = None,
    reason: str | None = None,
    now: datetime | None = None,
) -> RoomMissionItem:
    """단일 미션의 상태를 `pending` / `completed` / `skipped`로 일관되게 전환합니다."""
    timestamp = now or datetime.now(timezone.utc)
    cleaned_actor = _clean_optional_text(actor_nickname, max_length=24)
    cleaned_reason = _clean_optional_text(reason, max_length=120)

    if status == "skipped":
        return mission.model_copy(
            update={
                "status": "skipped",
                "is_completed": False,
                "completed_by": None,
                "completed_at": None,
                "skip_reason": cleaned_reason,
                "skipped_by": cleaned_actor,
                "skipped_at": timestamp,
            }
        )

    if status == "completed":
        return mission.model_copy(
            update={
                "status": "completed",
                "is_completed": True,
                "completed_by": cleaned_actor or "동행자",
                "completed_at": timestamp,
                "skip_reason": None,
                "skipped_by": None,
                "skipped_at": None,
            }
        )

    return mission.model_copy(
        update={
            "status": "pending",
            "is_completed": False,
            "completed_by": None,
            "completed_at": None,
            "skip_reason": None,
            "skipped_by": None,
            "skipped_at": None,
        }
    )


def compute_room_progress(
    room_code: str,
    missions: list[RoomMissionItem],
) -> RoomProgressSummary:
    """미션 목록에서 일차별·전체 진행률과 여행 완료/리캡 진입 가능 여부를 계산합니다.

    - `completed_count`는 실제 인증·완료(`status == 'completed'`) 미션만 집계합니다.
    - `skipped_count`는 건너뛴(`status == 'skipped'`) 미션을 별도 집계합니다.
    - `resolved_count = completed_count + skipped_count`로 계산하며,
      남은 `pending_count == 0`이면 건너뛴 미션이 있더라도 여행 완료 및 리캡 진입이 가능합니다.
    """
    ordered = sorted(missions, key=lambda m: (m.day_number, m.stop_order, m.id))
    by_day: dict[int, list[RoomMissionItem]] = defaultdict(list)
    for item in ordered:
        by_day[item.day_number].append(item)

    day_summaries: list[DayMissionProgress] = []
    for day_number in sorted(by_day):
        day_items = by_day[day_number]
        day_total = len(day_items)
        day_completed = sum(1 for m in day_items if m.status == "completed")
        day_skipped = sum(1 for m in day_items if m.status == "skipped")
        day_pending = day_total - day_completed - day_skipped
        day_resolved = day_completed + day_skipped
        day_summaries.append(
            DayMissionProgress(
                day_number=day_number,
                total_count=day_total,
                completed_count=day_completed,
                skipped_count=day_skipped,
                pending_count=day_pending,
                resolved_count=day_resolved,
                progress_ratio=round(day_resolved / day_total, 4) if day_total > 0 else 0.0,
                is_day_completed=day_total > 0 and day_pending == 0,
            )
        )

    total_count = len(ordered)
    completed_count = sum(1 for m in ordered if m.status == "completed")
    skipped_count = sum(1 for m in ordered if m.status == "skipped")
    pending_count = total_count - completed_count - skipped_count
    resolved_count = completed_count + skipped_count
    is_trip_completed = total_count > 0 and pending_count == 0

    return RoomProgressSummary(
        room_code=room_code,
        total_count=total_count,
        completed_count=completed_count,
        skipped_count=skipped_count,
        pending_count=pending_count,
        resolved_count=resolved_count,
        progress_ratio=round(resolved_count / total_count, 4) if total_count > 0 else 0.0,
        is_trip_completed=is_trip_completed,
        can_enter_recap=is_trip_completed,
        days=day_summaries,
    )


class RoomMissionStore(Protocol):
    """동행자 방 미션 조회·갱신 저장소 인터페이스."""

    def get_room_and_missions(self, room_code: str) -> tuple[str, list[RoomMissionItem]]:
        ...

    def update_mission_status(
        self,
        room_code: str,
        mission_id: str,
        *,
        status: RoomMissionStatus,
        actor_nickname: str | None = None,
        reason: str | None = None,
    ) -> tuple[RoomMissionItem, list[RoomMissionItem]]:
        ...


class InMemoryRoomMissionStore:
    """테스트 및 로컬 Supabase 미설정 환경용 스레드 안전 인메모리 저장소."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._room_ids_by_code: dict[str, str] = {}
        self._missions_by_room_id: dict[str, list[RoomMissionItem]] = {}

    def seed_room(
        self,
        *,
        room_code: str,
        room_id: str,
        missions: list[RoomMissionItem],
    ) -> None:
        code = normalize_room_code(room_code)
        with self._lock:
            self._room_ids_by_code[code] = room_id
            self._missions_by_room_id[room_id] = [
                m.model_copy(deep=True)
                for m in sorted(missions, key=lambda item: (item.day_number, item.stop_order, item.id))
            ]

    def clear(self) -> None:
        with self._lock:
            self._room_ids_by_code.clear()
            self._missions_by_room_id.clear()

    def get_room_and_missions(self, room_code: str) -> tuple[str, list[RoomMissionItem]]:
        code = normalize_room_code(room_code)
        with self._lock:
            room_id = self._room_ids_by_code.get(code)
            if room_id is None:
                raise RoomMissionError(
                    f"초대 코드 '{code}'에 해당하는 동행자 방을 찾지 못했어요.",
                    status_code=404,
                )
            missions = [m.model_copy(deep=True) for m in self._missions_by_room_id.get(room_id, [])]
            return room_id, missions

    def update_mission_status(
        self,
        room_code: str,
        mission_id: str,
        *,
        status: RoomMissionStatus,
        actor_nickname: str | None = None,
        reason: str | None = None,
    ) -> tuple[RoomMissionItem, list[RoomMissionItem]]:
        code = normalize_room_code(room_code)
        cleaned_mission_id = (mission_id or "").strip()
        if not cleaned_mission_id:
            raise RoomMissionError("미션 ID가 비어 있습니다.", status_code=422)

        with self._lock:
            room_id = self._room_ids_by_code.get(code)
            if room_id is None:
                raise RoomMissionError(
                    f"초대 코드 '{code}'에 해당하는 동행자 방을 찾지 못했어요.",
                    status_code=404,
                )

            room_missions = self._missions_by_room_id.get(room_id, [])
            target_idx = next(
                (idx for idx, item in enumerate(room_missions) if item.id == cleaned_mission_id),
                None,
            )
            if target_idx is None:
                raise RoomMissionError(
                    f"방 '{code}'에서 미션('{cleaned_mission_id}')을 찾지 못했어요.",
                    status_code=404,
                )

            updated = apply_mission_status_transition(
                room_missions[target_idx],
                status=status,
                actor_nickname=actor_nickname,
                reason=reason,
            )
            room_missions[target_idx] = updated
            snapshot = [m.model_copy(deep=True) for m in room_missions]
            return updated.model_copy(deep=True), snapshot


class SupabaseRoomMissionStore:
    """Supabase PostgREST(`public.rooms`, `public.room_missions`) 연동 저장소."""

    MISSION_SELECT_COLS = (
        "id,room_id,day_number,stop_order,place_id,place_name,category,"
        "mission_content,status,is_completed,completed_by,completed_at,"
        "skip_reason,skipped_by,skipped_at"
    )

    def __init__(
        self,
        *,
        supabase_url: str,
        api_key: str,
        client_factory: Any = None,
    ) -> None:
        self._base_url = supabase_url.strip().rstrip("/")
        self._api_key = api_key.strip()
        self._client_factory = client_factory

    def _headers(self, *, prefer: str | None = None) -> dict[str, str]:
        headers = {
            "apikey": self._api_key,
            "Accept": "application/json",
            "Content-Type": "application/json",
        }
        if self._api_key.startswith("eyJ"):
            headers["Authorization"] = f"Bearer {self._api_key}"
        if prefer:
            headers["Prefer"] = prefer
        return headers

    def _open_client(self) -> httpx.Client:
        if self._client_factory is not None:
            return self._client_factory()
        return httpx.Client(timeout=SUPABASE_TIMEOUT_SECONDS)

    def _resolve_room_id(self, client: httpx.Client, code: str) -> str:
        url = f"{self._base_url}/rest/v1/rooms"
        try:
            resp = client.get(
                url,
                headers=self._headers(),
                params={"invite_code": f"eq.{code}", "select": "id,invite_code"},
            )
        except httpx.TimeoutException as exc:
            raise RoomMissionError(
                "동행자 방 서버 응답이 지연되고 있어요. 잠시 후 다시 시도해 주세요.",
                status_code=504,
            ) from exc
        except httpx.HTTPError as exc:
            logger.warning("Supabase rooms lookup failed: %s", _mask_sensitive_text(str(exc)))
            raise RoomMissionError(
                "동행자 방 서버와 통신하지 못했어요. 잠시 후 다시 시도해 주세요.",
                status_code=502,
            ) from exc

        if resp.status_code != 200:
            logger.warning("Supabase rooms lookup returned HTTP %s", resp.status_code)
            raise RoomMissionError(
                "동행자 방 정보를 불러오지 못했어요. 잠시 후 다시 시도해 주세요.",
                status_code=502,
            )

        rows = resp.json()
        if not isinstance(rows, list) or not rows or not isinstance(rows[0], dict) or not rows[0].get("id"):
            raise RoomMissionError(
                f"초대 코드 '{code}'에 해당하는 동행자 방을 찾지 못했어요.",
                status_code=404,
            )
        return str(rows[0]["id"])

    def _fetch_room_missions(self, client: httpx.Client, room_id: str) -> list[RoomMissionItem]:
        url = f"{self._base_url}/rest/v1/room_missions"
        try:
            resp = client.get(
                url,
                headers=self._headers(),
                params={
                    "room_id": f"eq.{room_id}",
                    "select": self.MISSION_SELECT_COLS,
                    "order": "day_number.asc,stop_order.asc",
                },
            )
        except httpx.TimeoutException as exc:
            raise RoomMissionError(
                "미션 목록 조회가 지연되고 있어요. 잠시 후 다시 시도해 주세요.",
                status_code=504,
            ) from exc
        except httpx.HTTPError as exc:
            logger.warning("Supabase room_missions fetch failed: %s", _mask_sensitive_text(str(exc)))
            raise RoomMissionError(
                "미션 목록을 불러오지 못했어요. 잠시 후 다시 시도해 주세요.",
                status_code=502,
            ) from exc

        if resp.status_code != 200:
            logger.warning(
                "Supabase room_missions fetch returned HTTP %s: %s",
                resp.status_code,
                _mask_sensitive_text(resp.text[:300]),
            )
            raise RoomMissionError(
                "미션 목록을 불러오지 못했어요. 잠시 후 다시 시도해 주세요.",
                status_code=502,
            )

        rows = resp.json()
        if not isinstance(rows, list):
            return []
        return [_row_to_room_mission(row) for row in rows if isinstance(row, dict)]

    def get_room_and_missions(self, room_code: str) -> tuple[str, list[RoomMissionItem]]:
        code = normalize_room_code(room_code)
        with self._open_client() as client:
            room_id = self._resolve_room_id(client, code)
            missions = self._fetch_room_missions(client, room_id)
            return room_id, missions

    def update_mission_status(
        self,
        room_code: str,
        mission_id: str,
        *,
        status: RoomMissionStatus,
        actor_nickname: str | None = None,
        reason: str | None = None,
    ) -> tuple[RoomMissionItem, list[RoomMissionItem]]:
        code = normalize_room_code(room_code)
        cleaned_mission_id = (mission_id or "").strip()
        if not cleaned_mission_id:
            raise RoomMissionError("미션 ID가 비어 있습니다.", status_code=422)

        now_iso = datetime.now(timezone.utc).isoformat()
        cleaned_actor = _clean_optional_text(actor_nickname, max_length=24)
        cleaned_reason = _clean_optional_text(reason, max_length=120)

        if status == "skipped":
            patch_payload: dict[str, Any] = {
                "status": "skipped",
                "is_completed": False,
                "completed_by": None,
                "completed_at": None,
                "skip_reason": cleaned_reason,
                "skipped_by": cleaned_actor,
                "skipped_at": now_iso,
            }
        elif status == "completed":
            patch_payload = {
                "status": "completed",
                "is_completed": True,
                "completed_by": cleaned_actor or "동행자",
                "completed_at": now_iso,
                "skip_reason": None,
                "skipped_by": None,
                "skipped_at": None,
            }
        else:
            patch_payload = {
                "status": "pending",
                "is_completed": False,
                "completed_by": None,
                "completed_at": None,
                "skip_reason": None,
                "skipped_by": None,
                "skipped_at": None,
            }

        with self._open_client() as client:
            room_id = self._resolve_room_id(client, code)
            patch_url = f"{self._base_url}/rest/v1/room_missions"
            try:
                resp = client.patch(
                    patch_url,
                    headers=self._headers(prefer="return=representation"),
                    params={
                        "room_id": f"eq.{room_id}",
                        "id": f"eq.{cleaned_mission_id}",
                        "select": self.MISSION_SELECT_COLS,
                    },
                    json=patch_payload,
                )
            except httpx.TimeoutException as exc:
                raise RoomMissionError(
                    "미션 상태 업데이트가 지연되고 있어요. 잠시 후 다시 시도해 주세요.",
                    status_code=504,
                ) from exc
            except httpx.HTTPError as exc:
                logger.warning("Supabase room_missions patch failed: %s", _mask_sensitive_text(str(exc)))
                raise RoomMissionError(
                    "미션 상태를 저장하지 못했어요. 잠시 후 다시 시도해 주세요.",
                    status_code=502,
                ) from exc

            if resp.status_code not in (200, 201):
                logger.warning(
                    "Supabase room_missions patch returned HTTP %s: %s",
                    resp.status_code,
                    _mask_sensitive_text(resp.text[:300]),
                )
                raise RoomMissionError(
                    "미션 상태를 업데이트하지 못했어요. DB 마이그레이션 및 요청 값을 확인해 주세요.",
                    status_code=502 if resp.status_code >= 500 else 400,
                )

            updated_rows = resp.json()
            if not isinstance(updated_rows, list) or not updated_rows or not isinstance(updated_rows[0], dict):
                raise RoomMissionError(
                    f"방 '{code}'에서 미션('{cleaned_mission_id}')을 찾지 못했어요.",
                    status_code=404,
                )

            updated_mission = _row_to_room_mission(updated_rows[0])
            all_missions = self._fetch_room_missions(client, room_id)
            return updated_mission, all_missions


_default_memory_store = InMemoryRoomMissionStore()
_custom_store: RoomMissionStore | None = None


def set_room_mission_store(store: RoomMissionStore | None) -> None:
    """테스트 또는 커스텀 환경에서 동행자 방 미션 저장소를 주입하거나 초기화합니다."""
    global _custom_store
    _custom_store = store


def get_room_mission_store() -> RoomMissionStore:
    """현재 환경에 맞는 동행자 방 미션 저장소를 반환합니다."""
    if _custom_store is not None:
        return _custom_store

    settings = get_settings()
    base_url = settings.supabase_url.strip()
    api_key = settings.supabase_service_role_key.strip() or settings.supabase_anon_key.strip()
    if base_url and api_key:
        return SupabaseRoomMissionStore(supabase_url=base_url, api_key=api_key)

    return _default_memory_store


def list_room_missions(
    room_code: str,
    *,
    store: RoomMissionStore | None = None,
) -> tuple[str, str, list[RoomMissionItem], RoomProgressSummary]:
    """방의 전체 미션 목록과 진행률·리캡 가능 여부를 반환합니다."""
    code = normalize_room_code(room_code)
    active_store = store or get_room_mission_store()
    room_id, missions = active_store.get_room_and_missions(code)
    progress = compute_room_progress(code, missions)
    return code, room_id, missions, progress


def skip_room_mission(
    room_code: str,
    mission_id: str,
    *,
    reason: str | None = None,
    skipped_by: str | None = None,
    store: RoomMissionStore | None = None,
) -> tuple[str, RoomMissionItem, RoomProgressSummary]:
    """방 내 특정 미션을 `skipped` 상태로 전환하고 갱신된 진행률을 반환합니다."""
    return update_room_mission_status(
        room_code,
        mission_id,
        status="skipped",
        actor_nickname=skipped_by,
        reason=reason,
        store=store,
    )


def update_room_mission_status(
    room_code: str,
    mission_id: str,
    *,
    status: RoomMissionStatus,
    actor_nickname: str | None = None,
    reason: str | None = None,
    store: RoomMissionStore | None = None,
) -> tuple[str, RoomMissionItem, RoomProgressSummary]:
    """방 내 특정 미션의 상태를 `pending` / `completed` / `skipped`로 전환합니다."""
    code = normalize_room_code(room_code)
    active_store = store or get_room_mission_store()
    updated_mission, all_missions = active_store.update_mission_status(
        code,
        mission_id,
        status=status,
        actor_nickname=actor_nickname,
        reason=reason,
    )
    progress = compute_room_progress(code, all_missions)
    return code, updated_mission, progress
