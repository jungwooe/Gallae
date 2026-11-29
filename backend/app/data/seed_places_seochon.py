"""서촌·부암동 파일럿 권역 자체 시드 장소 모듈 (하위 호환 re-export)."""

from app.data.seed_places_seoul import (
    ALL_SEOUL_PLACES,
    PLACES_BY_ID,
    PLACES_BY_REGION,
    SEOCHON_BUAMDONG_PLACES,
)

__all__ = [
    "SEOCHON_BUAMDONG_PLACES",
    "PLACES_BY_REGION",
    "ALL_SEOUL_PLACES",
    "PLACES_BY_ID",
]
