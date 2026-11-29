"""서울 5개 핵심 파일럿 권역 자체 시드 데이터.

추후 Supabase PostgreSQL 시드 테이블과 1:1 매핑됩니다.
포털 크롤링이나 네이버 검색 API는 절대 사용하지 않습니다.
"""

from app.models.region import Coordinates, Region

PILOT_SEOUL_REGIONS: list[Region] = [
    Region(
        id=1,
        slug="seochon-buamdong",
        name="서촌·부암동",
        name_en="Seochon & Buam-dong",
        city="서울특별시",
        districts=["종로구 체부동", "종로구 통인동", "종로구 부암동"],
        summary="한옥 골목과 인왕산 자락의 감성 카페·미술관이 어우러진 고즈넉한 산책 권역",
        tags=["한옥", "골목산책", "전시", "로컬맛집"],
        center=Coordinates(lat=37.5818, lng=126.9707),
        is_pilot=True,
    ),
    Region(
        id=2,
        slug="seongsu-seoulforest",
        name="성수·서울숲",
        name_en="Seongsu & Seoul Forest",
        city="서울특별시",
        districts=["성동구 성수동1가", "성동구 성수동2가"],
        summary="트렌디한 팝업스토어, 공방, 도심 속 숲이 공존하는 크리에이티브 핫플레이스",
        tags=["팝업", "카페투어", "서울숲", "편집샵"],
        center=Coordinates(lat=37.5446, lng=127.0442),
        is_pilot=True,
    ),
    Region(
        id=3,
        slug="yeonnam-mangwon",
        name="연남·망원",
        name_en="Yeonnam & Mangwon",
        city="서울특별시",
        districts=["마포구 연남동", "마포구 망원동"],
        summary="경의선숲길과 망원시장·한강공원을 잇는 개성 넘치는 소품샵과 미식 권역",
        tags=["숲길산책", "소품샵", "시장투어", "한강"],
        center=Coordinates(lat=37.5597, lng=126.9154),
        is_pilot=True,
    ),
    Region(
        id=4,
        slug="jamsil-songridangil",
        name="잠실·송리단길",
        name_en="Jamsil & Songridan-gil",
        city="서울특별시",
        districts=["송파구 잠실동", "송파구 송파동", "송파구 방이동"],
        summary="석촌호수 산책로와 감각적인 브런치·디저트 골목이 펼쳐진 도심 힐링 권역",
        tags=["석촌호수", "디저트", "야경", "데이트"],
        center=Coordinates(lat=37.5096, lng=127.1086),
        is_pilot=True,
    ),
    Region(
        id=5,
        slug="ikseon-euljiro",
        name="익선동·을지로",
        name_en="Ikseon-dong & Euljiro",
        city="서울특별시",
        districts=["종로구 익선동", "중구 을지로3가", "중구 을지로4가"],
        summary="레트로 한옥 골목과 힙지로 감성 노포·루프탑이 만나는 뉴트로 탐험 권역",
        tags=["뉴트로", "한옥카페", "힙지로", "미식탐방"],
        center=Coordinates(lat=37.5701, lng=126.9910),
        is_pilot=True,
    ),
]
