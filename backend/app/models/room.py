from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field

RoomMissionStatus = Literal["pending", "completed", "skipped"]
RoomMissionCategory = Literal["attraction", "cafe", "restaurant"]


class RoomMissionItem(BaseModel):
    """동행자 방 실시간 미션 항목 모델 (Supabase `public.room_missions` 매핑)."""

    id: str = Field(..., description="미션 UUID")
    room_id: str = Field(..., description="동행자 방 UUID")
    day_number: int = Field(..., ge=1, description="일차 번호 (1부터 시작)")
    stop_order: int = Field(..., ge=1, description="해당 일차 내 장소 순서")
    place_id: str = Field(..., description="자체 시드 DB 장소 슬러그 ID")
    place_name: str = Field(..., description="장소명")
    category: RoomMissionCategory = Field(
        default="attraction",
        description="장소 카테고리 (attraction / cafe / restaurant)",
    )
    mission_content: str = Field(..., description="수행할 미션 설명")
    status: RoomMissionStatus = Field(
        default="pending",
        description="미션 진행 상태 (pending: 대기, completed: 완료, skipped: 건너뜀)",
    )
    is_completed: bool = Field(
        default=False,
        description="미션 완료 여부 (completed 상태일 때만 true; skipped 상태에서는 false)",
    )
    completed_by: str | None = Field(
        default=None,
        description="미션을 완료한 동행자 닉네임 (completed 상태일 때만 값 존재)",
    )
    completed_at: datetime | None = Field(
        default=None,
        description="미션 완료 시각 (UTC ISO8601)",
    )
    skip_reason: str | None = Field(
        default=None,
        description="미션 건너뛰기 사유 (선택, 예: '휴무/웨이팅', '일정 변경')",
    )
    skipped_by: str | None = Field(
        default=None,
        description="미션 건너뛰기를 선택한 동행자 닉네임 (선택)",
    )
    skipped_at: datetime | None = Field(
        default=None,
        description="미션 건너뛰기 시각 (UTC ISO8601)",
    )


class DayMissionProgress(BaseModel):
    """일차별 미션 진행 현황 (건너뛴 미션은 완료 판단을 가로막지 않음)."""

    day_number: int = Field(..., ge=1, description="일차 번호")
    total_count: int = Field(..., ge=0, description="해당 일차 전체 미션 수")
    completed_count: int = Field(..., ge=0, description="인증 완료(completed) 미션 수")
    skipped_count: int = Field(..., ge=0, description="건너뛴(skipped) 미션 수")
    pending_count: int = Field(..., ge=0, description="남은 대기(pending) 미션 수")
    resolved_count: int = Field(..., ge=0, description="처리 완료(completed + skipped) 미션 수")
    progress_ratio: float = Field(..., ge=0.0, le=1.0, description="진행률 (resolved_count / total_count)")
    is_day_completed: bool = Field(
        ...,
        description="해당 일차 완료 여부 (모든 미션이 completed 또는 skipped이면 true)",
    )


class RoomProgressSummary(BaseModel):
    """동행자 방 전체 진행률 및 여행 완료·리캡 진입 가능 여부 요약."""

    room_code: str = Field(..., description="6자리 대문자 방 초대 코드")
    total_count: int = Field(..., ge=0, description="전체 미션 수")
    completed_count: int = Field(..., ge=0, description="인증 완료(completed) 미션 수")
    skipped_count: int = Field(..., ge=0, description="건너뛴(skipped) 미션 수")
    pending_count: int = Field(..., ge=0, description="남은 대기(pending) 미션 수")
    resolved_count: int = Field(..., ge=0, description="처리 완료(completed + skipped) 미션 수")
    progress_ratio: float = Field(..., ge=0.0, le=1.0, description="전체 진행률 (resolved_count / total_count)")
    is_trip_completed: bool = Field(
        ...,
        description="전체 여행 완료 여부 (남은 pending 미션이 0개면 skipped 포함 시에도 true)",
    )
    can_enter_recap: bool = Field(
        ...,
        description="리캡 슬라이드쇼 진입 가능 여부 (skipped 미션은 리캡 진입을 가로막지 않음)",
    )
    days: list[DayMissionProgress] = Field(
        default_factory=list,
        description="일차별 진행 현황 목록",
    )


class RoomMissionSkipRequest(BaseModel):
    """미션 건너뛰기(`skipped`) 전환 요청 스키마."""

    reason: str | None = Field(
        default=None,
        max_length=120,
        description="선택적 건너뛰기 사유 (예: '휴무/웨이팅', '일정 변경')",
    )
    skipped_by: str | None = Field(
        default=None,
        max_length=24,
        description="건너뛰기를 실행한 동행자 닉네임 (선택)",
    )


class RoomMissionStatusUpdateRequest(BaseModel):
    """미션 상태 전환(`pending` / `completed` / `skipped`) 통합 요청 스키마."""

    status: RoomMissionStatus = Field(
        ...,
        description="목표 미션 상태 (pending / completed / skipped)",
    )
    actor_nickname: str | None = Field(
        default=None,
        max_length=24,
        description="상태 변경 동행자 닉네임 (completed 시 미지정이면 '동행자', skipped 시 선택)",
    )
    reason: str | None = Field(
        default=None,
        max_length=120,
        description="건너뛰기 사유 (status='skipped'일 때만 저장)",
    )


class RoomMissionStatusResponse(BaseModel):
    """미션 건너뛰기 / 상태 변경 응답 스키마."""

    room_code: str = Field(..., description="6자리 대문자 방 초대 코드")
    mission: RoomMissionItem = Field(..., description="업데이트된 미션 정보")
    progress: RoomProgressSummary = Field(..., description="업데이트 후 방 전체 진행률 및 리캡 가능 여부")


class RoomMissionsListResponse(BaseModel):
    """방 미션 전체 목록 및 진행률 조회 응답 스키마."""

    room_code: str = Field(..., description="6자리 대문자 방 초대 코드")
    room_id: str = Field(..., description="동행자 방 UUID")
    missions: list[RoomMissionItem] = Field(default_factory=list, description="일차·순서별 정렬된 미션 목록")
    progress: RoomProgressSummary = Field(..., description="방 전체 진행률 및 리캡 가능 여부")
