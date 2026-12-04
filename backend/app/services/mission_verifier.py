"""현장 GPS 거리 검증 + Gemini 3.5 Flash-Lite AI 사진 판별 + 3회차 소프트 락(신뢰 통과) 서비스."""

from __future__ import annotations

import base64
import binascii
import hashlib
import logging
import math
import re
import threading
from collections.abc import Callable
from dataclasses import dataclass

from google import genai
from google.genai import types

from app.core.config import get_settings
from app.data.seed_places_seoul import PLACES_BY_ID
from app.models.mission import GeminiMissionJudgment, MissionVerifyResponse, VerificationMode
from app.services.place_catalog import get_place_by_id

logger = logging.getLogger("travel_mission.mission_verifier")

# 서울 골목 권역 기본 반경 150m, 공원·대형 장소 250m
DEFAULT_ALLEY_RADIUS_METERS = 150
LARGE_VENUE_RADIUS_METERS = 250

# 같은 미션에서 AI 판별이 2회 연속 실패하면 3회차 자동 통과
SOFT_LOCK_FAILURE_THRESHOLD = 2

# Gemini API 요청 타임아웃 (밀리초, iOS 클라이언트 25초 타임아웃보다 짧게 설정)
GEMINI_TIMEOUT_MS = 20_000

# 로그 마스킹 패턴 (쿼리 키, Bearer 토큰, Google AI API 키 형식)
_SENSITIVE_QUERY_RE = re.compile(
    r"((?:key|apikey|api_key|serviceKey|token)=)[^&\s'\"}\]>]+",
    flags=re.IGNORECASE,
)
_SENSITIVE_BEARER_RE = re.compile(
    r"(Bearer\s+)[A-Za-z0-9._\-]+",
    flags=re.IGNORECASE,
)
_GOOGLE_API_KEY_RE = re.compile(r"AIza[0-9A-Za-z\-_]{12,}")

# Gemini 엄격 사진 미션 판별 시스템 프롬프트
GEMINI_SYSTEM_INSTRUCTION = (
    "당신은 로컬 여행 앱 'TravelMission'의 엄격하고 공정한 현장 미션 사진 검증 AI입니다.\n"
    "판정 원칙:\n"
    "1. 첨부된 사진에서 미션 대상·장소·키워드(특정 음식/음료, 건축물·간판·인테리어, 풍경, 소품, 포즈 등)와 "
    "객관적으로 일치하는 시각적 근거가 명확히 확인될 때만 approved: true로 판정하세요.\n"
    "2. 사진이 미션 대상·장소·키워드와 객관적으로 무관하거나 관계없는 일상/임시 사진"
    "(예: 임의의 꽃·풀·하늘·폭포·시뮬레이터 기본 샘플 사진, 미션과 무관한 실내 책상·바닥·천장·벽면, "
    "PC 모니터·키보드·스크린샷, 새까맣거나 가려진 화면, 전혀 다른 음식이나 장소 사진)이면 "
    "반드시 approved: false로 판정하고 이유를 재치 있게 안내하세요.\n"
    "3. 미션의 핵심 요소가 사진에서 확인되지 않거나 판단이 애매한 경우에도 관대하게 통과시키지 말고 "
    "반드시 approved: false로 판정하세요.\n"
    "4. comment에는 20~65자 이내의 재치 있고 친근한 한국어 한 줄 코멘트를 작성하세요.\n"
    "   - approved: true 시: 사진에서 실제로 확인된 미션 포인트를 짚어 칭찬하는 한 줄\n"
    "   - approved: false 시: 사진 속 실제 피사체가 미션과 왜 다른지 유쾌하게 짚고 다음 촬영 팁을 안내하는 한 줄\n"
    "5. 반드시 구조화된 JSON 형식({\"approved\": boolean, \"comment\": string})으로만 응답하세요."
)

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
    photo_only_fallback: bool = False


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


def _mask_sensitive_text(text: str, *, secrets: tuple[str, ...] = ()) -> str:
    """로그/오류 메시지에 API 키나 인증 토큰이 노출되지 않도록 마스킹합니다."""
    masked = str(text)
    for secret in secrets:
        cleaned = (secret or "").strip()
        if len(cleaned) >= 4:
            masked = masked.replace(cleaned, "***")
    masked = _SENSITIVE_QUERY_RE.sub(r"\1***", masked)
    masked = _SENSITIVE_BEARER_RE.sub(r"\1***", masked)
    masked = _GOOGLE_API_KEY_RE.sub("AIza***", masked)
    return masked


def _build_gemini_prompt(
    mission_description: str,
    place_name: str | None,
    place_category: str | None = None,
) -> str:
    context_lines: list[str] = []
    if place_name:
        context_lines.append(f"목적지 장소: {place_name}")
    if place_category:
        context_lines.append(f"장소 카테고리: {place_category}")
    context_lines.append(f"미션 설명: {mission_description}")
    context_block = "\n".join(context_lines)

    return (
        f"{context_block}\n\n"
        "위 미션 대상·장소·키워드를 기준으로 첨부 사진을 엄격하게 검증해 주세요.\n"
        "- 사진 속 실제 피사체가 위 미션의 핵심 대상/장소와 객관적으로 일치할 때만 approved=true로 판정하세요.\n"
        "- 미션과 객관적으로 무관하거나 관계없는 일상/임시/샘플 사진이면 반드시 approved=false로 판정하고 "
        "이유를 재치 있게 안내하세요.\n"
        "- 반드시 {\"approved\": boolean, \"comment\": string} JSON 형식으로만 응답하세요."
    )


def evaluate_photo_with_gemini(
    image_bytes: bytes,
    mime_type: str,
    mission_description: str,
    place_name: str | None = None,
) -> GeminiMissionJudgment:
    """Gemini 3.5 Flash-Lite(google-genai SDK)로 인증 사진을 엄격 판별합니다.

    API 호출 실패·타임아웃·빈 응답·JSON 파싱 오류 시 절대 Fail-Open(자동 승인)하지 않고
    명확한 MissionVerificationError를 발생시킵니다.
    """
    settings = get_settings()
    api_key = settings.gemini_api_key.strip()
    if not api_key:
        logger.warning(
            "gemini_verify_error: model=%s status=503 reason=missing_gemini_api_key",
            settings.gemini_model,
        )
        raise MissionVerificationError(
            "GEMINI_API_KEY가 서버 환경변수(.env)에 설정되지 않았습니다.",
            status_code=503,
        )

    prompt = _build_gemini_prompt(mission_description, place_name)

    try:
        client = genai.Client(
            api_key=api_key,
            http_options=types.HttpOptions(timeout=GEMINI_TIMEOUT_MS),
        )
        response = client.models.generate_content(
            model=settings.gemini_model,
            contents=[
                types.Part.from_bytes(data=image_bytes, mime_type=mime_type),
                prompt,
            ],
            config=types.GenerateContentConfig(
                system_instruction=GEMINI_SYSTEM_INSTRUCTION,
                response_mime_type="application/json",
                response_schema=GeminiMissionJudgment,
                temperature=0.1,
            ),
        )
    except Exception as exc:
        err_text = str(exc).lower()
        masked_err = _mask_sensitive_text(str(exc), secrets=(api_key,))
        if "timeout" in err_text or "timed out" in err_text or isinstance(exc, TimeoutError):
            logger.warning(
                "gemini_verify_error: model=%s status=504 error_type=%s detail=%s",
                settings.gemini_model,
                type(exc).__name__,
                masked_err,
            )
            raise MissionVerificationError(
                "AI 사진 판별 응답이 지연되고 있어요. 네트워크 상태를 확인하고 잠시 후 다시 시도해 주세요.",
                status_code=504,
            ) from exc
        if "429" in err_text or "resource_exhausted" in err_text or "quota" in err_text:
            logger.warning(
                "gemini_verify_error: model=%s status=429 error_type=%s detail=%s",
                settings.gemini_model,
                type(exc).__name__,
                masked_err,
            )
            raise MissionVerificationError(
                "AI 인증 요청이 잠시 몰렸어요. 몇 초 뒤 다시 시도해 주세요.",
                status_code=429,
            ) from exc
        logger.warning(
            "gemini_verify_error: model=%s status=502 error_type=%s detail=%s",
            settings.gemini_model,
            type(exc).__name__,
            masked_err,
        )
        raise MissionVerificationError(
            "Gemini AI 판별 서버와 통신하지 못했어요. 잠시 후 다시 시도해 주세요.",
            status_code=502,
        ) from exc

    parsed = getattr(response, "parsed", None)
    if isinstance(parsed, GeminiMissionJudgment):
        return parsed
    if isinstance(parsed, dict):
        try:
            return GeminiMissionJudgment.model_validate(parsed)
        except Exception as exc:
            logger.warning(
                "gemini_verify_parse_error: model=%s status=502 source=parsed_dict detail=%s",
                settings.gemini_model,
                _mask_sensitive_text(str(exc), secrets=(api_key,)),
            )
            raise MissionVerificationError(
                "Gemini AI 판별 응답 형식이 올바르지 않아요. 잠시 후 다시 시도해 주세요.",
                status_code=502,
            ) from exc

    raw_text = (getattr(response, "text", None) or "").strip()
    if not raw_text:
        logger.warning(
            "gemini_verify_parse_error: model=%s status=502 source=empty_response",
            settings.gemini_model,
        )
        raise MissionVerificationError(
            "Gemini AI가 빈 응답을 반환했습니다. 잠시 후 다시 시도해 주세요.",
            status_code=502,
        )

    try:
        return GeminiMissionJudgment.model_validate_json(raw_text)
    except Exception as exc:
        logger.warning(
            "gemini_verify_parse_error: model=%s status=502 source=raw_json detail=%s",
            settings.gemini_model,
            _mask_sensitive_text(str(exc), secrets=(api_key,)),
        )
        raise MissionVerificationError(
            "Gemini AI 응답 JSON 파싱에 실패했습니다. 잠시 후 다시 시도해 주세요.",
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

    gps_within_radius = distance_m <= allowed_radius
    verification_mode: VerificationMode = (
        "photo_only" if data.photo_only_fallback else "gps_and_photo"
    )

    # (1) 1차 GPS 거리 검증 (photo_only_fallback=True면 실내 GPS 오차 우회로 즉시 AI 판별 진입)
    if not data.photo_only_fallback and not gps_within_radius:
        current_failures = active_tracker.get_failures(mission_key)
        remaining = max(0, SOFT_LOCK_FAILURE_THRESHOLD - current_failures)
        distance_display = int(round(distance_m))
        logger.info(
            "mission_verify: approved=%s verification_mode=%s attempt_count=%d "
            "fallback_triggered=%s photo_only_fallback=%s soft_lock_applied=%s "
            "stage=gps_failed mission_id=%s place_id=%s distance_m=%.1f allowed_radius_m=%d",
            False,
            "gps_and_photo",
            current_failures,
            False,
            False,
            False,
            data.mission_id or "-",
            data.place_id or "-",
            distance_m,
            allowed_radius,
        )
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
            verification_mode="gps_and_photo",
            soft_lock_applied=False,
            failure_count=current_failures,
            remaining_attempts_until_soft_lock=remaining,
            ai_provider="gps-gate",
        )

    # (3) 소프트 락(신뢰 통과): 같은 미션에서 정상 AI 판별이 2회 연속 실패했다면 3회차에는 자동 통과
    prior_failures = active_tracker.get_failures(mission_key)
    attempt_count = prior_failures + 1
    if prior_failures >= SOFT_LOCK_FAILURE_THRESHOLD:
        active_tracker.reset(mission_key)
        place_label = f"'{data.place_name}' " if data.place_name else ""
        if data.photo_only_fallback and not gps_within_radius:
            soft_lock_comment = (
                f"{place_label}실내 사진 단독 인증 모드 확인! 세 번째 도전의 열정을 믿고 통과시켜 드릴게요. "
                "멋진 여행 추억 남기셨네요!"
            )
        else:
            soft_lock_comment = (
                f"{place_label}현장 GPS 확인 완료! 세 번째 도전의 열정을 믿고 통과시켜 드릴게요. "
                "멋진 여행 추억 남기셨네요!"
            )
        logger.info(
            "mission_verify: approved=%s verification_mode=%s attempt_count=%d "
            "fallback_triggered=%s photo_only_fallback=%s soft_lock_applied=%s "
            "stage=soft_lock_passed mission_id=%s place_id=%s",
            True,
            verification_mode,
            attempt_count,
            True,
            data.photo_only_fallback,
            True,
            data.mission_id or "-",
            data.place_id or "-",
        )
        return MissionVerifyResponse(
            passed=True,
            comment=soft_lock_comment,
            gps_verified=gps_within_radius,
            distance_meters=distance_m,
            allowed_radius_meters=allowed_radius,
            verification_stage="soft_lock_passed",
            verification_mode=verification_mode,
            soft_lock_applied=True,
            failure_count=0,
            remaining_attempts_until_soft_lock=0,
            ai_provider="soft-lock",
        )

    # (2) 2차 AI 사진 판별: Gemini 3.5 Flash-Lite (예외/파싱 실패 시 절대 Fail-Open 금지)
    settings = get_settings()
    judge = ai_judge_fn or evaluate_photo_with_gemini
    try:
        judgment = judge(
            data.image_bytes,
            verified_mime,
            data.mission_description,
            data.place_name,
        )
    except MissionVerificationError as exc:
        logger.warning(
            "mission_verify: approved=%s verification_mode=%s attempt_count=%d "
            "fallback_triggered=%s photo_only_fallback=%s soft_lock_applied=%s "
            "stage=ai_error status_code=%d mission_id=%s place_id=%s detail=%s",
            None,
            verification_mode,
            attempt_count,
            data.photo_only_fallback,
            data.photo_only_fallback,
            False,
            exc.status_code,
            data.mission_id or "-",
            data.place_id or "-",
            _mask_sensitive_text(exc.message, secrets=(settings.gemini_api_key,)),
        )
        raise
    except Exception as exc:
        logger.warning(
            "mission_verify: approved=%s verification_mode=%s attempt_count=%d "
            "fallback_triggered=%s photo_only_fallback=%s soft_lock_applied=%s "
            "stage=ai_error status_code=502 error_type=%s mission_id=%s place_id=%s detail=%s",
            None,
            verification_mode,
            attempt_count,
            data.photo_only_fallback,
            data.photo_only_fallback,
            False,
            type(exc).__name__,
            data.mission_id or "-",
            data.place_id or "-",
            _mask_sensitive_text(str(exc), secrets=(settings.gemini_api_key,)),
        )
        raise MissionVerificationError(
            "AI 사진 판별 처리 중 오류가 발생했어요. 잠시 후 다시 시도해 주세요.",
            status_code=502,
        ) from exc

    if not isinstance(judgment, GeminiMissionJudgment) or not isinstance(judgment.approved, bool):
        logger.warning(
            "mission_verify: approved=%s verification_mode=%s attempt_count=%d "
            "fallback_triggered=%s photo_only_fallback=%s soft_lock_applied=%s "
            "stage=ai_invalid_judgment mission_id=%s place_id=%s",
            None,
            verification_mode,
            attempt_count,
            data.photo_only_fallback,
            data.photo_only_fallback,
            False,
            data.mission_id or "-",
            data.place_id or "-",
        )
        raise MissionVerificationError(
            "AI 사진 판별 응답 형식이 올바르지 않아요. 잠시 후 다시 시도해 주세요.",
            status_code=502,
        )

    approved = judgment.approved
    comment = judgment.comment.strip() or (
        "완벽한 현장 인증샷이에요! 미션 클리어!"
        if approved
        else "미션과 관련 있는 장소나 포인트가 잘 보이게 다시 한 번 찍어볼까요?"
    )

    if approved:
        active_tracker.reset(mission_key)
        logger.info(
            "mission_verify: approved=%s verification_mode=%s attempt_count=%d "
            "fallback_triggered=%s photo_only_fallback=%s soft_lock_applied=%s "
            "stage=ai_passed provider=%s mission_id=%s place_id=%s",
            True,
            verification_mode,
            attempt_count,
            data.photo_only_fallback,
            data.photo_only_fallback,
            False,
            settings.gemini_model,
            data.mission_id or "-",
            data.place_id or "-",
        )
        return MissionVerifyResponse(
            passed=True,
            comment=comment,
            gps_verified=gps_within_radius,
            distance_meters=distance_m,
            allowed_radius_meters=allowed_radius,
            verification_stage="ai_passed",
            verification_mode=verification_mode,
            soft_lock_applied=False,
            failure_count=0,
            remaining_attempts_until_soft_lock=SOFT_LOCK_FAILURE_THRESHOLD,
            ai_provider=settings.gemini_model,
        )

    updated_failures = active_tracker.record_failure(mission_key)
    remaining = max(0, SOFT_LOCK_FAILURE_THRESHOLD - updated_failures)
    logger.info(
        "mission_verify: approved=%s verification_mode=%s attempt_count=%d "
        "fallback_triggered=%s photo_only_fallback=%s soft_lock_applied=%s "
        "stage=ai_failed failure_count=%d remaining_until_soft_lock=%d provider=%s mission_id=%s place_id=%s",
        False,
        verification_mode,
        attempt_count,
        data.photo_only_fallback,
        data.photo_only_fallback,
        False,
        updated_failures,
        remaining,
        settings.gemini_model,
        data.mission_id or "-",
        data.place_id or "-",
    )
    return MissionVerifyResponse(
        passed=False,
        comment=comment,
        gps_verified=gps_within_radius,
        distance_meters=distance_m,
        allowed_radius_meters=allowed_radius,
        verification_stage="ai_failed",
        verification_mode=verification_mode,
        soft_lock_applied=False,
        failure_count=updated_failures,
        remaining_attempts_until_soft_lock=remaining,
        ai_provider=settings.gemini_model,
    )
