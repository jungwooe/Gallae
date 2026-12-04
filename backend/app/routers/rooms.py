from fastapi import APIRouter, Body, HTTPException
from fastapi.concurrency import run_in_threadpool

from app.models.room import (
    RoomMissionsListResponse,
    RoomMissionSkipRequest,
    RoomMissionStatusResponse,
    RoomMissionStatusUpdateRequest,
)
from app.services.room_missions import (
    RoomMissionError,
    list_room_missions,
    skip_room_mission,
    update_room_mission_status,
)

router = APIRouter(prefix="/api/rooms", tags=["rooms"])


@router.get(
    "/{room_code}/missions",
    response_model=RoomMissionsListResponse,
    summary="동행자 방 미션 목록 및 진행률·리캡 진입 가능 여부 조회",
)
async def get_room_missions(room_code: str) -> RoomMissionsListResponse:
    """방의 전체 미션 상태(`pending`/`completed`/`skipped`)와 여행 완료·리캡 가능 여부를 반환합니다."""
    try:
        code, room_id, missions, progress = await run_in_threadpool(list_room_missions, room_code)
    except RoomMissionError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.message) from exc

    return RoomMissionsListResponse(
        room_code=code,
        room_id=room_id,
        missions=missions,
        progress=progress,
    )


@router.post(
    "/{room_code}/missions/{mission_id}/skip",
    response_model=RoomMissionStatusResponse,
    summary="동행자 방 미션 건너뛰기(skipped) 전환",
)
async def post_skip_room_mission(
    room_code: str,
    mission_id: str,
    payload: RoomMissionSkipRequest | None = Body(default=None),
) -> RoomMissionStatusResponse:
    """휴무/웨이팅/일정 변경 등의 사유로 특정 미션을 `skipped` 상태로 전환합니다.

    건너뛴 미션은 완료(`completed`) 미션과 구분되며, 남은 대기(`pending`) 미션에서 제외되어
    여행 진행 완료 판단 및 리캡 진입을 가로막지 않습니다.
    """
    reason = payload.reason if payload else None
    skipped_by = payload.skipped_by if payload else None

    try:
        code, updated_mission, progress = await run_in_threadpool(
            skip_room_mission,
            room_code,
            mission_id,
            reason=reason,
            skipped_by=skipped_by,
        )
    except RoomMissionError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.message) from exc

    return RoomMissionStatusResponse(
        room_code=code,
        mission=updated_mission,
        progress=progress,
    )


@router.patch(
    "/{room_code}/missions/{mission_id}/status",
    response_model=RoomMissionStatusResponse,
    summary="동행자 방 미션 상태 전환(pending / completed / skipped)",
)
async def patch_room_mission_status(
    room_code: str,
    mission_id: str,
    payload: RoomMissionStatusUpdateRequest,
) -> RoomMissionStatusResponse:
    """특정 미션의 상태를 `pending`, `completed`, `skipped` 중 하나로 전환하고 최신 진행률을 반환합니다."""
    try:
        code, updated_mission, progress = await run_in_threadpool(
            update_room_mission_status,
            room_code,
            mission_id,
            status=payload.status,
            actor_nickname=payload.actor_nickname,
            reason=payload.reason,
        )
    except RoomMissionError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.message) from exc

    return RoomMissionStatusResponse(
        room_code=code,
        mission=updated_mission,
        progress=progress,
    )
