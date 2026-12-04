from fastapi import APIRouter, HTTPException, Query, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import ValidationError
from starlette.datastructures import UploadFile

from app.models.mission import MissionVerifyRequest, MissionVerifyResponse
from app.services.mission_verifier import (
    MissionVerificationError,
    MissionVerificationInput,
    decode_base64_image,
    detect_and_validate_image_format,
    verify_mission,
)
from app.services.place_catalog import get_catalog_snapshot, get_places_for_region

router = APIRouter(prefix="/api/missions", tags=["missions"])


def _parse_optional_bool(raw: object) -> bool | None:
    if raw is None:
        return None
    text = str(raw).strip().lower()
    if text in {"true", "1", "yes", "y"}:
        return True
    if text in {"false", "0", "no", "n"}:
        return False
    return None


def _parse_required_float(form: dict[str, object], key: str) -> float:
    raw = form.get(key)
    if raw is None or str(raw).strip() == "":
        raise HTTPException(status_code=422, detail=f"Missing required field: {key}")
    try:
        return float(str(raw))
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=f"Invalid float value for field: {key}") from exc


async def _extract_verification_input(request: Request) -> MissionVerificationInput:
    """JSON(image_base64)과 multipart/form-data(image 파일) 두 형식을 모두 수용합니다."""
    content_type = request.headers.get("content-type", "").lower()

    if "multipart/form-data" in content_type:
        form = await request.form()
        form_dict: dict[str, object] = dict(form)

        mission_description = str(form_dict.get("mission_description") or "").strip()
        if not mission_description:
            raise HTTPException(status_code=422, detail="Missing required field: mission_description")

        current_lat = _parse_required_float(form_dict, "current_lat")
        current_lng = _parse_required_float(form_dict, "current_lng")
        target_lat = _parse_required_float(form_dict, "target_lat")
        target_lng = _parse_required_float(form_dict, "target_lng")

        uploaded = form.get("image") or form.get("photo") or form.get("file")
        if isinstance(uploaded, UploadFile):
            image_bytes = await uploaded.read()
            raw_mime = uploaded.content_type or "image/jpeg"
            mime_type = detect_and_validate_image_format(image_bytes, declared_mime_type=raw_mime)
        elif form_dict.get("image_base64"):
            image_bytes, mime_type = decode_base64_image(
                str(form_dict["image_base64"]),
                default_mime_type=str(form_dict.get("mime_type") or "image/jpeg"),
            )
        else:
            raise HTTPException(status_code=422, detail="인증 사진 파일(image) 또는 image_base64 필드가 필요합니다.")

        return MissionVerificationInput(
            mission_description=mission_description,
            current_lat=current_lat,
            current_lng=current_lng,
            target_lat=target_lat,
            target_lng=target_lng,
            image_bytes=image_bytes,
            mime_type=mime_type,
            mission_id=str(form_dict["mission_id"]) if form_dict.get("mission_id") else None,
            room_id=str(form_dict["room_id"]) if form_dict.get("room_id") else None,
            place_id=str(form_dict["place_id"]) if form_dict.get("place_id") else None,
            place_name=str(form_dict["place_name"]) if form_dict.get("place_name") else None,
            place_category=str(form_dict["place_category"]) if form_dict.get("place_category") else None,
            is_large_venue=_parse_optional_bool(form_dict.get("is_large_venue")),
            photo_only_fallback=bool(_parse_optional_bool(form_dict.get("photo_only_fallback"))),
        )

    try:
        raw_json = await request.json()
    except Exception as exc:
        raise HTTPException(status_code=400, detail="유효한 JSON 또는 multipart/form-data 요청이 필요합니다.") from exc

    try:
        payload = MissionVerifyRequest.model_validate(raw_json)
    except ValidationError as exc:
        raise HTTPException(status_code=422, detail=exc.errors()) from exc

    image_bytes, mime_type = decode_base64_image(payload.image_base64, default_mime_type=payload.mime_type)
    return MissionVerificationInput(
        mission_description=payload.mission_description,
        current_lat=payload.current_lat,
        current_lng=payload.current_lng,
        target_lat=payload.target_lat,
        target_lng=payload.target_lng,
        image_bytes=image_bytes,
        mime_type=mime_type,
        mission_id=payload.mission_id,
        room_id=payload.room_id,
        place_id=payload.place_id,
        place_name=payload.place_name,
        place_category=payload.place_category,
        is_large_venue=payload.is_large_venue,
        photo_only_fallback=payload.photo_only_fallback,
    )


@router.post(
    "/verify",
    response_model=MissionVerifyResponse,
    summary="현장 GPS 확인 및 Gemini AI 사진 미션 인증",
    openapi_extra={
        "requestBody": {
            "required": True,
            "content": {
                "application/json": {
                    "schema": MissionVerifyRequest.model_json_schema(),
                },
                "multipart/form-data": {
                    "schema": {
                        "type": "object",
                        "required": [
                            "image",
                            "mission_description",
                            "current_lat",
                            "current_lng",
                            "target_lat",
                            "target_lng",
                        ],
                        "properties": {
                            "image": {"type": "string", "format": "binary"},
                            "mission_description": {"type": "string"},
                            "current_lat": {"type": "number"},
                            "current_lng": {"type": "number"},
                            "target_lat": {"type": "number"},
                            "target_lng": {"type": "number"},
                            "mission_id": {"type": "string"},
                            "place_id": {"type": "string"},
                            "place_name": {"type": "string"},
                            "is_large_venue": {"type": "boolean"},
                            "photo_only_fallback": {"type": "boolean", "default": False},
                        },
                    }
                },
            },
        }
    },
)
async def post_verify_mission(request: Request) -> MissionVerifyResponse:
    """1차 GPS 거리 검증(기본 150m, 공원·대형 장소 250m) 후 Gemini 3.5 Flash-Lite로 사진을 판별합니다.

    같은 미션에서 AI 판별이 2회 연속 실패하면 3회차에는 사용자 편의를 위해 소프트 락(신뢰 통과)으로 자동 인증됩니다.
    """
    try:
        verification_input = await _extract_verification_input(request)
        return await run_in_threadpool(verify_mission, verification_input)
    except MissionVerificationError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.message) from exc


@router.get("/pool", summary="권역별 사진 미션 풀 조회 (Supabase DB + 시드 폴백)")
def list_mission_pool(
    region_slug: str | None = Query(default=None, description="특정 권역 슬러그로 필터링 (미지정 시 등록된 전체 권역 반환)")
) -> dict[str, object]:
    """Supabase `public.places` 및 시드 카탈로그 기반 장소별 사진 미션 문구 풀과 GPS 반경 정보를 반환합니다."""
    if region_slug is not None:
        places = get_places_for_region(region_slug)
        if places is None:
            raise HTTPException(status_code=404, detail=f"알 수 없는 권역입니다: {region_slug}")
    else:
        snapshot = get_catalog_snapshot()
        places = [
            place
            for slug in snapshot.ordered_region_slugs
            for place in snapshot.places_by_region.get(slug, [])
        ]

    items = [
        {
            "place_id": place.id,
            "region_slug": place.region_slug,
            "place_name": place.name,
            "category": place.category,
            "is_large_venue": getattr(place, "is_large_venue", False),
            "allowed_radius_meters": 250 if getattr(place, "is_large_venue", False) else 150,
            "mission_prompts": list(getattr(place, "mission_prompts", [])),
        }
        for place in places
    ]
    return {
        "count": len(items),
        "total_missions": sum(len(item["mission_prompts"]) for item in items),
        "items": items,
    }
