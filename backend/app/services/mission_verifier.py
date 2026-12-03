"""현장 GPS 거리 검증 + Gemini 3.5 Flash-Lite AI 사진 판별 + 3회차 소프트 락(신뢰 통과) 서비스."""

from __future__ import annotations

import base64
import binascii
import hashlib
import math
import threading
from collections.abc import Callable
from dataclasses import dataclass

from google import genai
from google.genai import types

from app.core.config import get_settings
from app.data.seed_places_seoul import PLACES_BY_ID
from app.models.mission import GeminiMissionJudgment, MissionVerifyResponse
from app.services.place_catalog import get_place_by_id

# 서울 골목 권역 기본 반경 150m, 공원·대형 장소 250m
DEFAULT_ALLEY_RADIUS_METERS = 150
LARGE_VENUE_RADIUS_METERS = 250

# 같은 미션에서 AI 판별이 2회 연속 실패하면 3회차 자동 통과
SOFT_LOCK_FAILURE_THRESHOLD = 2

# 업로드 이미지 안전 상한 (클라이언트는 최대 768x768 JPEG 전송, 서버도 10MB 방어선 유지)
MAX_IMAGE_BYTES = 10 * 1024 * 1024

# 허용 이미지 시그니처(매직 바이트) 기반 포맷 검증 상수
HEIF_BRANDS: frozenset[bytes] = frozenset(
    {b"heic", b"heix", b"hevc", b"hevx", b"mif1", b"msf1", b"heim", b"heis"}
)
ALLOWED_IMAGE_MIME_TYPES: frozenset[str] = frozenset(
    {"image/jpeg", "image/jpg", "image/png", "image/webp", "image/heic", "image/heif"}
)

# 서울 5개 파일럿 권역 자체 시드 DB 내 공원·대형 장소 목록 (250m 반경 적용)
LARGE_VENUE_PLACE_IDS: frozenset[str] = frozenset(
    {
        "seochon-suseongdong-valley",
        "seochon-tongin-market",
        "buam-seokpajeong-museum",
        "seongsu-seoul-forest",
        "seongsu-understands",
        "yeonnam-forest-park",
        "mangwon-traditional-market",
        "mangwon-hangang-cafe",
        "jamsil-seokchon-lake",
        "jamsil-museum-of-art",
        "jamsil-olympic-park",
        "ikseon-jongmyo-walk",
        "euljiro-sewoon-plaza",
    }
)

LARGE_VENUE_KEYWORDS: tuple[str, ...] = (
    "공원",
    "서울숲",
    "호수",
    "한강",
    "숲길",
    "계곡",
    "광장",
    "전망대",
    "시장",
    "토성",
    "정원",
    "타워",
    "파크",
)


@dataclass(frozen=True)
class MissionVerificationInput:
    mission_description: str
    current_lat: float
    current_lng: float
    target_lat: float
    target_lng: float
    image_bytes: bytes
    mime_type: str = "image/jpeg"
    mission_id: str | None = None
    room_id: str | None = None
    place_id: str | None = None
    place_name: str | None = None
    place_category: str | None = None
    is_large_venue: bool | None = None


AIJudgeFn = Callable[[bytes, str, str, str | None], GeminiMissionJudgment]


class MissionVerificationError(Exception):
    """미션 인증 처리 중 발생한 도메인/외부 연동 오류."""

    def __init__(self, message: str, status_code: int = 400) -> None:
        super().__init__(message)
        self.message = message
        self.status_code = status_code


class SoftLockTracker:
    """같은 미션의 연속 AI 실패 횟수를 스레드 안전하게 추적하는 인메모리 스토어."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._failures: dict[str, int] = {}

    def get_failures(self, mission_key: str) -> int:
        with self._lock:
            return self._failures.get(mission_key, 0)

    def record_failure(self, mission_key: str) -> int:
        with self._lock:
            next_count = self._failures.get(mission_key, 0) + 1
            self._failures[mission_key] = next_count
            return next_count

    def reset(self, mission_key: str) -> None:
        with self._lock:
            self._failures.pop(mission_key, None)

    def clear_all(self) -> None:
        with self._lock:
            self._failures.clear()


_soft_lock_tracker = SoftLockTracker()


def reset_soft_lock_state() -> None:
    """테스트용 소프트 락 상태 전체 초기화."""
    _soft_lock_tracker.clear_all()


def haversine_distance_meters(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """두 위경도 좌표 간의 지표면 직선 거리(m)를 Haversine 공식으로 계산합니다."""
    earth_radius_m = 6_371_000.0
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    delta_phi = math.radians(lat2 - lat1)
    delta_lambda = math.radians(lng2 - lng1)

    a = (
        math.sin(delta_phi / 2.0) ** 2
        + math.cos(phi1) * math.cos(phi2) * math.sin(delta_lambda / 2.0) ** 2
    )
    c = 2.0 * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))
    return earth_radius_m * c


def resolve_allowed_radius_meters(
    *,
    is_large_venue: bool | None = None,
    place_id: str | None = None,
    place_name: str | None = None,
    mission_description: str = "",
) -> int:
    """서울 골목 권역 기본 150m, 공원·대형 장소 250m 허용 반경을 결정합니다."""
    if is_large_venue is True:
        return LARGE_VENUE_RADIUS_METERS
    if is_large_venue is False:
        return DEFAULT_ALLEY_RADIUS_METERS

    if place_id:
        cleaned_id = place_id.strip()
        normalized_id = cleaned_id.lower()
        catalog_place = get_place_by_id(cleaned_id) or PLACES_BY_ID.get(normalized_id)
        if catalog_place is not None and getattr(catalog_place, "is_large_venue", False):
            return LARGE_VENUE_RADIUS_METERS
        if normalized_id in LARGE_VENUE_PLACE_IDS:
            return LARGE_VENUE_RADIUS_METERS

    searchable_text = f"{place_name or ''} {mission_description}"
    if any(keyword in searchable_text for keyword in LARGE_VENUE_KEYWORDS):
        return LARGE_VENUE_RADIUS_METERS

    return DEFAULT_ALLEY_RADIUS_METERS


def detect_and_validate_image_format(image_bytes: bytes, declared_mime_type: str = "image/jpeg") -> str:
    """매직 바이트로 실제 이미지 포맷(JPEG/PNG/WebP/HEIC)을 검증하고 정규화된 MIME을 반환합니다."""
    if not image_bytes:
        raise MissionVerificationError("인증 사진 데이터가 비어 있습니다.", status_code=400)
    if len(image_bytes) > MAX_IMAGE_BYTES:
        raise MissionVerificationError("이미지 용량이 너무 큽니다. 최대 10MB 이하 사진을 사용해 주세요.", status_code=413)

    detected_mime: str | None = None
    if image_bytes.startswith(b"\xff\xd8\xff"):
        detected_mime = "image/jpeg"
    elif image_bytes.startswith(b"\x89PNG\r\n\x1a\n"):
        detected_mime = "image/png"
    elif len(image_bytes) >= 12 and image_bytes[:4] == b"RIFF" and image_bytes[8:12] == b"WEBP":
        detected_mime = "image/webp"
    elif len(image_bytes) >= 12 and image_bytes[4:8] == b"ftyp" and image_bytes[8:12] in HEIF_BRANDS:
        detected_mime = "image/heic"

    if detected_mime is None:
        raise MissionVerificationError(
            "지원하지 않거나 손상된 이미지 형식이에요. JPEG, PNG, WebP 또는 HEIC 사진을 사용해 주세요.",
            status_code=400,
        )

    cleaned_declared = (declared_mime_type or "").split(";", 1)[0].strip().lower()
    if cleaned_declared and cleaned_declared not in ALLOWED_IMAGE_MIME_TYPES and cleaned_declared != "application/octet-stream":
        raise MissionVerificationError(
            "지원하지 않는 파일 형식이에요. 사진 파일(JPEG, PNG, WebP, HEIC)을 올려주세요.",
            status_code=400,
        )

    return detected_mime


def decode_base64_image(raw_base64: str, default_mime_type: str = "image/jpeg") -> tuple[bytes, str]:
    """Base64 문자열(data URI 접두어 포함 가능)을 바이트와 MIME 타입으로 디코딩하고 포맷을 검증합니다."""
    cleaned = raw_base64.strip()
    mime_type = default_mime_type

    if cleaned.startswith("data:") and "," in cleaned:
        header, cleaned = cleaned.split(",", 1)
        # data:image/jpeg;base64 형태에서 MIME 추출
        media_part = header[5:].split(";", 1)[0].strip()
        if media_part:
            mime_type = media_part

    try:
        image_bytes = base64.b64decode(cleaned, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise MissionVerificationError("올바른 Base64 이미지 형식이 아닙니다. 사진을 다시 선택해 주세요.", status_code=400) from exc

    verified_mime = detect_and_validate_image_format(image_bytes, declared_mime_type=mime_type)
    return image_bytes, verified_mime


def _build_mission_tracking_key(data: MissionVerificationInput) -> str:
    """소프트 락 연속 실패 추적을 위한 미션 고유 키를 생성합니다."""
    if data.mission_id and data.mission_id.strip():
        return f"mission:{data.mission_id.strip()}"

    if data.room_id and data.place_id:
        return f"room:{data.room_id.strip()}:place:{data.place_id.strip()}"

    fingerprint = (
        f"{data.place_id or ''}|{data.mission_description.strip()}|"
        f"{data.target_lat:.5f}|{data.target_lng:.5f}"
    )
    digest = hashlib.sha256(fingerprint.encode("utf-8")).hexdigest()[:20]
    return f"hash:{digest}"


def _build_gemini_prompt(mission_description: str, place_name: str | None) -> str:
    place_context = f"목적지 장소: {place_name}\n" if place_name else ""
    return (
        "당신은 서울 로컬 여행 앱 'TravelMission'의 재치 있고 다정한 현장 미션 판별 AI입니다.\n"
        f"{place_context}"
        f"미션 설명: {mission_description}\n\n"
        "판별 규칙:\n"
        "1. 첨부된 사진이 위 미션의 핵심 요소(장소 분위기, 음식/음료, 풍경, 소품, 포즈, 거리 등)에 "
        "합리적으로 부합하면 passed=true로 통과시켜 주세요.\n"
        "2. 여행자의 즐거움을 최우선으로 하되, 완전히 무관한 사진(예: 새까만 화면, PC 모니터/키보드만 찍힌 사진, "
        "미션과 전혀 관계없는 실내 책상 등)은 passed=false로 판별해 주세요.\n"
        "3. comment에는 20~65자 이내의 재치 있고 따뜻한 한국어 한 줄 코멘트를 작성해 주세요.\n"
        "   - 통과 시: 사진 속 인상적인 포인트를 짚어 칭찬하는 센스 있는 한 줄\n"
        "   - 실패 시: 유쾌하게 이유를 알려주고 다음 촬영 팁을 주는 한 줄\n"
        "4. 반드시 JSON 형식({\"passed\": boolean, \"comment\": string})으로만 응답하세요."
    )


def evaluate_photo_with_gemini(
    image_bytes: bytes,
    mime_type: str,
    mission_description: str,
    place_name: str | None = None,
) -> GeminiMissionJudgment:
    """Gemini 3.5 Flash-Lite(google-genai SDK)로 인증 사진을 판별합니다."""
    settings = get_settings()
    api_key = settings.gemini_api_key.strip()
    if not api_key:
        raise MissionVerificationError(
            "GEMINI_API_KEY가 서버 환경변수(.env)에 설정되지 않았습니다.",
            status_code=503,
        )

    prompt = _build_gemini_prompt(mission_description, place_name)

    try:
        client = genai.Client(api_key=api_key)
        response = client.models.generate_content(
            model=settings.gemini_model,
            contents=[
                types.Part.from_bytes(data=image_bytes, mime_type=mime_type),
                prompt,
            ],
            config=types.GenerateContentConfig(
                response_mime_type="application/json",
                response_schema=GeminiMissionJudgment,
                temperature=0.4,
            ),
        )
    except Exception as exc:  # pragma: no cover - external network failure
        err_text = str(exc).lower()
        if "timeout" in err_text or "timed out" in err_text or isinstance(exc, TimeoutError):
            raise MissionVerificationError(
                "AI 사진 판별 응답이 지연되고 있어요. 네트워크 상태를 확인하고 잠시 후 다시 시도해 주세요.",
                status_code=504,
            ) from exc
        if "429" in err_text or "resource_exhausted" in err_text or "quota" in err_text:
            raise MissionVerificationError(
                "AI 인증 요청이 잠시 몰렸어요. 몇 초 뒤 다시 시도해 주세요.",
                status_code=429,
            ) from exc
        raise MissionVerificationError(
            "Gemini AI 판별 서버와 통신하지 못했어요. 잠시 후 다시 시도해 주세요.",
            status_code=502,
        ) from exc

    parsed = getattr(response, "parsed", None)
    if isinstance(parsed, GeminiMissionJudgment):
        return parsed

    raw_text = (getattr(response, "text", None) or "").strip()
    if not raw_text:
        raise MissionVerificationError(
            "Gemini AI가 빈 응답을 반환했습니다. 잠시 후 다시 시도해 주세요.",
            status_code=502,
        )

    try:
        return GeminiMissionJudgment.model_validate_json(raw_text)
    except Exception as exc:
        raise MissionVerificationError(
            f"Gemini AI 응답 JSON 파싱에 실패했습니다: {exc}",
            status_code=502,
        ) from exc


def verify_mission(
    data: MissionVerificationInput,
    *,
    ai_judge_fn: AIJudgeFn | None = None,
    tracker: SoftLockTracker | None = None,
) -> MissionVerifyResponse:
    """1차 GPS 거리 검증 -> 소프트 락 체크 -> 2차 Gemini AI 판별 파이프라인을 실행합니다."""
    verified_mime = detect_and_validate_image_format(data.image_bytes, declared_mime_type=data.mime_type)

    coords = (data.current_lat, data.current_lng, data.target_lat, data.target_lng)
    if not all(math.isfinite(c) for c in coords):
        raise MissionVerificationError("유효한 GPS 좌표가 아닙니다. 위치 정보를 다시 확인해 주세요.", status_code=400)
    if not (-90.0 <= data.current_lat <= 90.0 and -90.0 <= data.target_lat <= 90.0):
        raise MissionVerificationError("위도 값은 -90도에서 90도 사이여야 합니다.", status_code=422)
    if not (-180.0 <= data.current_lng <= 180.0 and -180.0 <= data.target_lng <= 180.0):
        raise MissionVerificationError("경도 값은 -180도에서 180도 사이여야 합니다.", status_code=422)

    active_tracker = tracker or _soft_lock_tracker
    mission_key = _build_mission_tracking_key(data)
    allowed_radius = resolve_allowed_radius_meters(
        is_large_venue=data.is_large_venue,
        place_id=data.place_id,
        place_name=data.place_name,
        mission_description=data.mission_description,
    )
    distance_m = round(
        haversine_distance_meters(
            data.current_lat,
            data.current_lng,
            data.target_lat,
            data.target_lng,
        ),
        1,
    )

    # (1) 1차 GPS 거리 검증 (실패 시 AI 호출 및 소프트 락 실패 카운트 증가 없이 즉시 반환)
    if distance_m > allowed_radius:
        current_failures = active_tracker.get_failures(mission_key)
        remaining = max(0, SOFT_LOCK_FAILURE_THRESHOLD - current_failures)
        distance_display = int(round(distance_m))
        return MissionVerifyResponse(
            passed=False,
            comment=(
                f"현재 목적지에서 약 {distance_display}m 떨어져 있어요! "
                f"허용 반경 {allowed_radius}m 안으로 조금만 더 가까이 이동해 주세요."
            ),
            gps_verified=False,
            distance_meters=distance_m,
            allowed_radius_meters=allowed_radius,
            verification_stage="gps_failed",
            soft_lock_applied=False,
            failure_count=current_failures,
            remaining_attempts_until_soft_lock=remaining,
            ai_provider="gps-gate",
        )

    # (3) 소프트 락(신뢰 통과): 같은 미션에서 AI 판별이 2회 연속 실패했다면 3회차에는 자동 통과
    prior_failures = active_tracker.get_failures(mission_key)
    if prior_failures >= SOFT_LOCK_FAILURE_THRESHOLD:
        active_tracker.reset(mission_key)
        place_label = f"'{data.place_name}' " if data.place_name else ""
        return MissionVerifyResponse(
            passed=True,
            comment=(
                f"{place_label}현장 GPS 확인 완료! 세 번째 도전의 열정을 믿고 통과시켜 드릴게요. "
                "멋진 여행 추억 남기셨네요!"
            ),
            gps_verified=True,
            distance_meters=distance_m,
            allowed_radius_meters=allowed_radius,
            verification_stage="soft_lock_passed",
            soft_lock_applied=True,
            failure_count=0,
            remaining_attempts_until_soft_lock=0,
            ai_provider="soft-lock",
        )

    # (2) 2차 AI 사진 판별: Gemini 3.5 Flash-Lite
    settings = get_settings()
    judge = ai_judge_fn or evaluate_photo_with_gemini
    judgment = judge(
        data.image_bytes,
        verified_mime,
        data.mission_description,
        data.place_name,
    )

    comment = judgment.comment.strip() or (
        "완벽한 현장 인증샷이에요! 미션 클리어!"
        if judgment.passed
        else "조금만 더 미션 포인트가 잘 보이게 한 번 더 찍어볼까요?"
    )

    if judgment.passed:
        active_tracker.reset(mission_key)
        return MissionVerifyResponse(
            passed=True,
            comment=comment,
            gps_verified=True,
            distance_meters=distance_m,
            allowed_radius_meters=allowed_radius,
            verification_stage="ai_passed",
            soft_lock_applied=False,
            failure_count=0,
            remaining_attempts_until_soft_lock=SOFT_LOCK_FAILURE_THRESHOLD,
            ai_provider=settings.gemini_model,
        )

    updated_failures = active_tracker.record_failure(mission_key)
    remaining = max(0, SOFT_LOCK_FAILURE_THRESHOLD - updated_failures)
    return MissionVerifyResponse(
        passed=False,
        comment=comment,
        gps_verified=True,
        distance_meters=distance_m,
        allowed_radius_meters=allowed_radius,
        verification_stage="ai_failed",
        soft_lock_applied=False,
        failure_count=updated_failures,
        remaining_attempts_until_soft_lock=remaining,
        ai_provider=settings.gemini_model,
    )
