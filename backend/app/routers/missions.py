from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import ValidationError
from starlette.datastructures import UploadFile

from app.models.mission import MissionVerifyRequest, MissionVerifyResponse
from app.services.mission_verifier import (
    MissionVerificationError,
    MissionVerificationInput,
    decode_base64_image,
    verify_mission,
)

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
            mime_type = uploaded.content_type or "image/jpeg"
        elif form_dict.get("image_base64"):
            image_bytes, mime_type = decode_base64_image(
                str(form_dict["image_base64"]),
                default_mime_type=str(form_dict.get("mime_type") or "image/jpeg"),
            )
        else:
            raise HTTPException(status_code=422, detail="Missing image file or image_base64 field")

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
                        },
                    }
                },
            },
        }
    },
)
async def post_verify_mission(request: Request) -> MissionVerifyResponse:
    """1차 GPS 거리 검증(기본 150m, 공원·대형 장소 250m) 후 Gemini 2.5 Flash-Lite로 사진을 판별합니다.

    같은 미션에서 AI 판별이 2회 연속 실패하면 3회차에는 사용자 편의를 위해 소프트 락(신뢰 통과)으로 자동 인증됩니다.
    """
    try:
        verification_input = await _extract_verification_input(request)
        return await run_in_threadpool(verify_mission, verification_input)
    except MissionVerificationError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.message) from exc
