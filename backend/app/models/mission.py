from typing import Literal

from pydantic import AliasChoices, BaseModel, ConfigDict, Field, StrictBool

VerificationStage = Literal[
    "gps_failed",
    "ai_passed",
    "ai_failed",
    "soft_lock_passed",
]

VerificationMode = Literal[
    "gps_and_photo",
    "photo_only",
]


class MissionVerifyRequest(BaseModel):
    """현장 GPS 확인 및 AI 사진 미션 인증 요청 스키마 (JSON base64 전송용)."""

    mission_id: str | None = Field(
        default=None,
        description="미션 고유 식별자 (소프트 락 연속 실패 횟수 추적 키)",
    )
    room_id: str | None = Field(
        default=None,
        description="동행자 방 UUID (선택)",
    )
    place_id: str | None = Field(
        default=None,
        description="자체 시드 DB 장소 슬러그 ID (공원·대형 장소 250m 반경 자동 판별용)",
    )
    place_name: str | None = Field(
        default=None,
        description="장소명 (선택)",
    )
    place_category: str | None = Field(
        default=None,
        description="장소 카테고리 (attraction/cafe/restaurant)",
    )
    is_large_venue: bool | None = Field(
        default=None,
        description="공원·대형 장소 여부 명시 지정 (true면 250m, false면 150m, 미지정 시 자동 판별)",
    )
    mission_description: str = Field(
        ...,
        min_length=1,
        max_length=500,
        description="수행해야 할 미션 설명",
    )
    current_lat: float = Field(..., ge=-90.0, le=90.0, description="사용자 현재 위도")
    current_lng: float = Field(..., ge=-180.0, le=180.0, description="사용자 현재 경도")
    target_lat: float = Field(..., ge=-90.0, le=90.0, description="목적지 위도")
    target_lng: float = Field(..., ge=-180.0, le=180.0, description="목적지 경도")
    image_base64: str = Field(
        ...,
        min_length=1,
        description="인증 사진 Base64 인코딩 문자열 (data:image/jpeg;base64,... 접두어 허용)",
    )
    mime_type: str = Field(
        default="image/jpeg",
        description="이미지 MIME 타입 (기본 image/jpeg)",
    )
    photo_only_fallback: bool = Field(
        default=False,
        description="실내 GPS 오차 시 1차 GPS 반경 검증을 우회하고 사진 단독 AI 판별로 진행할지 여부",
    )


class GeminiMissionJudgment(BaseModel):
    """Gemini 3.5 Flash-Lite 구조화 JSON 판별 응답 스키마."""

    model_config = ConfigDict(populate_by_name=True)

    approved: StrictBool = Field(
        ...,
        validation_alias=AliasChoices("approved", "passed"),
        description="미션 대상·장소·키워드 부합 여부 (객관적으로 무관하거나 일상/임시 사진이면 반드시 false)",
    )
    comment: str = Field(..., description="재치 있고 따뜻한 한국어 한 줄 코멘트")

    @property
    def passed(self) -> bool:
        """기존 호출부와의 하위 호환성을 위한 별칭 프로퍼티."""
        return self.approved


class MissionVerifyResponse(BaseModel):
    """현장 GPS 확인 및 AI 사진 미션 인증 응답 스키마."""

    passed: bool = Field(..., description="최종 미션 인증 통과 여부")
    comment: str = Field(..., description="재치 있는 한 줄 코멘트 또는 안내 메시지")
    gps_verified: bool = Field(..., description="1차 GPS 반경 검증 통과 여부")
    distance_meters: float = Field(..., ge=0.0, description="현재 위치와 목적지 사이 직선 거리(m)")
    allowed_radius_meters: int = Field(..., description="적용된 GPS 허용 반경(m): 기본 150m, 공원·대형 장소 250m")
    verification_stage: VerificationStage = Field(..., description="최종 판별 단계")
    verification_mode: VerificationMode = Field(
        default="gps_and_photo",
        description="실제 적용된 인증 방식 (gps_and_photo: GPS+사진, photo_only: 실내 사진 단독 우회)",
    )
    soft_lock_applied: bool = Field(
        default=False,
        description="AI 2회 연속 실패 후 3회차 신뢰 자동 통과 적용 여부",
    )
    failure_count: int = Field(
        default=0,
        ge=0,
        description="현재 미션의 연속 AI 실패 횟수 (통과 시 0으로 초기화)",
    )
    remaining_attempts_until_soft_lock: int = Field(
        default=2,
        ge=0,
        description="자동 신뢰 통과(3회차)까지 남은 AI 실패 허용 횟수",
    )
    ai_provider: str = Field(..., description="판별 주체 (gemini-3.5-flash-lite / soft-lock / gps-gate)")
