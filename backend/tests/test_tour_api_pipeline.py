from __future__ import annotations

import json
import logging
from pathlib import Path
from typing import Any

import httpx
import pytest

from app.models.route import Place
from app.services.route_optimizer import (
    _affinity_score,
    _filter_by_transport,
    _parse_operating_window_minutes,
    _pick_mission_prompt,
)
from scripts.fetch_tour_api import (
    DEFAULT_TOUR_API_BASE_URL,
    GeminiMissionGenerator,
    MissionBatchResponse,
    PlaceMissionsItem,
    RawTourPlace,
    ServiceKeyMaskingFilter,
    SupabasePlacesRepository,
    TourAPIClient,
    TourAPIError,
    build_arg_parser,
    classify_category,
    deduplicate_tour_records,
    extract_tour_items,
    format_summary_report,
    main,
    mask_service_key,
    merge_tour_responses,
    normalize_service_key,
    parse_and_validate_coordinates,
    parse_closed_days,
    parse_operating_hours,
    parse_parking_info,
    resolve_region_and_cluster,
    run_pipeline,
    transform_to_ingested_place,
)


def test_normalize_service_key_handles_encoded_and_decoded_keys() -> None:
    raw_decoded = "abc+123/xyz=="
    raw_encoded = "abc%2B123%2Fxyz%3D%3D"
    assert normalize_service_key(raw_decoded) == raw_decoded
    assert normalize_service_key(raw_encoded) == raw_decoded
    assert normalize_service_key("   ") == ""


def test_extract_tour_items_handles_list_single_dict_empty_string_and_errors() -> None:
    list_payload = {
        "response": {
            "header": {"resultCode": "0000", "resultMsg": "OK"},
            "body": {"items": {"item": [{"contentid": "1"}, {"contentid": "2"}]}},
        }
    }
    assert len(extract_tour_items(list_payload)) == 2

    single_payload = {
        "response": {
            "header": {"resultCode": "0000", "resultMsg": "OK"},
            "body": {"items": {"item": {"contentid": "1"}}},
        }
    }
    assert extract_tour_items(single_payload) == [{"contentid": "1"}]

    # TourAPI 특유: 결과 0건이면 items가 빈 문자열("")로 내려옴
    empty_payload = {
        "response": {
            "header": {"resultCode": "0000", "resultMsg": "OK"},
            "body": {"items": ""},
        }
    }
    assert extract_tour_items(empty_payload) == []

    error_payload = {
        "response": {
            "header": {"resultCode": "30", "resultMsg": "SERVICE_KEY_IS_NOT_REGISTERED_ERROR"},
            "body": {},
        }
    }
    with pytest.raises(TourAPIError, match="SERVICE_KEY_IS_NOT_REGISTERED_ERROR"):
        extract_tour_items(error_payload)


def test_coordinate_validation_rejects_missing_zero_swapped_and_area_outliers() -> None:
    # 정상 서울 좌표
    assert parse_and_validate_coordinates("37.579617", "126.977041", area_code="1") == (
        37.579617,
        126.977041,
    )
    # 정상 수원 좌표 (경기=31)
    assert parse_and_validate_coordinates("37.282150", "127.013820", area_code="31") == (
        37.28215,
        127.01382,
    )
    # 누락 / 빈 문자열 / 0,0 / 위경도 반전 / 타 지역 이상치(부산 좌표에 서울 area_code)
    assert parse_and_validate_coordinates("", "126.97") is None
    assert parse_and_validate_coordinates(None, None) is None
    assert parse_and_validate_coordinates("0", "0") is None
    assert parse_and_validate_coordinates("126.9770", "37.5796") is None
    assert parse_and_validate_coordinates("not-a-float", "126.97") is None
    assert parse_and_validate_coordinates("35.1796", "129.0756", area_code="1") is None


def test_category_classification_distinguishes_attraction_cafe_and_restaurant() -> None:
    assert classify_category("12", "경복궁") == "attraction"
    assert classify_category("14", "대림미술관") == "attraction"
    assert classify_category("39", "카페 어니언 성수", cat3="A05020900") == "cafe"
    assert classify_category("39", "행궁동 스페셜티 로스터리", cat3="A05020100") == "cafe"
    assert classify_category("39", "토속촌 삼계탕", cat3="A05020100", first_menu="삼계탕") == "restaurant"


def test_operating_hours_and_break_time_parsing_matches_route_optimizer() -> None:
    hours, brk = parse_operating_hours("11:30 ~ 21:00<br>브레이크타임 15:00~17:00", "restaurant")
    assert hours == "11:30-21:00"
    assert brk == "15:00-17:00"
    open_min, close_min = _parse_operating_window_minutes(hours)
    assert (open_min, close_min) == (11 * 60 + 30, 21 * 60)

    always_open, brk2 = parse_operating_hours("상시 개방 (연중무휴 24시간)", "attraction")
    assert always_open == "00:00-24:00"
    assert brk2 is None

    korean_fmt, _ = parse_operating_hours("오전 10시 30분 ~ 20시", "cafe")
    assert korean_fmt == "10:30-20:00"

    default_cafe, _ = parse_operating_hours("", "cafe")
    assert default_cafe == "10:00-21:00"


def test_closed_days_parsing_avoids_date_and_yoil_false_positives() -> None:
    assert parse_closed_days("매주 화요일 휴무") == ["화"]
    assert parse_closed_days("매주 월, 화요일 휴무") == ["월", "화"]
    assert parse_closed_days("매주 월·수 휴무") == ["월", "수"]
    assert parse_closed_days("매월 첫째 일요일 휴무") == ["일"]
    assert parse_closed_days("연중무휴") == []
    assert parse_closed_days("1월 1일, 설날, 추석, 공휴일 휴무") == []


def test_parking_info_parsing_for_car_mode_compatibility() -> None:
    assert parse_parking_info("경복궁 동편 지하주차장 보유 (유료, 소형 240대)")[0] == 0
    assert parse_parking_info("서울숲 공영주차장 보유 (유료)")[0] == 0
    assert parse_parking_info("주차 불가 (인근 통의동 공영주차장 도보 2분 이용)")[0] == 2
    assert parse_parking_info("인근 망원동 공영주차장 이용")[0] == 3
    assert parse_parking_info("주차 불가")[0] is None
    assert parse_parking_info("")[0] is None


def test_region_and_cluster_mapping_for_seoul_pilots_and_capital_areas() -> None:
    # 서울 5개 파일럿 권역 매핑
    seochon_region, seochon_cluster = resolve_region_and_cluster(
        lat=37.57751,
        lng=126.97352,
        area_code="1",
        sigungu_code="23",
        title="대림미술관",
        address="서울특별시 종로구 자하문로4길 21 (통의동)",
    )
    assert seochon_region == "seochon-buamdong"
    assert seochon_cluster == "seochon-south"

    seongsu_region, seongsu_cluster = resolve_region_and_cluster(
        lat=37.54481,
        lng=127.05821,
        area_code="1",
        sigungu_code="16",
        title="카페 어니언 성수",
        address="서울특별시 성동구 아차산로9길 8 (성수동2가)",
    )
    assert seongsu_region == "seongsu-seoulforest"
    assert seongsu_cluster == "seongsu-yeonmujang"

    # 인천·경기 수도권 매핑
    incheon_region, incheon_cluster = resolve_region_and_cluster(
        lat=37.47572,
        lng=126.61775,
        area_code="2",
        sigungu_code="10",
        title="인천 차이나타운",
        address="인천광역시 중구 차이나타운로26번길 12-17",
    )
    assert incheon_region == "incheon-jung"
    assert incheon_cluster.startswith("incheon-jung-c")

    suwon_region, suwon_cluster = resolve_region_and_cluster(
        lat=37.28215,
        lng=127.01382,
        area_code="31",
        sigungu_code="13",
        title="수원 화성행궁",
        address="경기도 수원시 팔달구 정조로 825",
    )
    assert suwon_region == "gyeonggi-suwon"
    assert suwon_cluster.startswith("gyeonggi-suwon-c")


def test_deduplication_prefers_richer_metadata_record() -> None:
    sparse = RawTourPlace(
        content_id="100_dup",
        content_type_id="14",
        title="대림 미술관",
        area_code="1",
        sigungu_code="23",
        lat=37.57753,
        lng=126.97355,
    )
    rich = RawTourPlace(
        content_id="100",
        content_type_id="14",
        title="대림미술관",
        area_code="1",
        sigungu_code="23",
        lat=37.57751,
        lng=126.97352,
        first_image="http://tong.visitkorea.or.kr/img.jpg",
        overview="서촌 대표 미술관",
        raw_operating_hours="11:00 ~ 19:00",
        raw_parking="인근 공영주차장 도보 2분",
    )
    same_id = RawTourPlace(
        content_id="100",
        content_type_id="14",
        title="대림미술관",
        area_code="1",
        sigungu_code="23",
        lat=37.57751,
        lng=126.97352,
    )

    deduped, removed = deduplicate_tour_records([sparse, rich, same_id])
    assert removed == 2
    assert len(deduped) == 1
    assert deduped[0].content_id == "100"
    assert deduped[0].first_image != ""


def test_transformed_places_validate_against_route_place_and_optimizer_helpers() -> None:
    summary = run_pipeline(dry_run=True, limit=20)
    assert summary.mapped_count == 8
    assert summary.filtered_invalid_coords == 2
    assert summary.deduplicated_count == 1

    places = [item.place for item in summary.places]
    for item in summary.places:
        validated = Place.model_validate(item.place.model_dump())
        assert len(validated.mission_prompts) >= 2
        assert "-" in validated.operating_hours
        open_m, close_m = _parse_operating_window_minutes(validated.operating_hours)
        assert close_m > open_m
        assert _affinity_score(validated, "coupleDate", "duo", "walking") >= -2.0
        assert len(_pick_mission_prompt(validated, seed_offset=1)) > 10

        row = item.to_supabase_row()
        assert row["tour_content_id"] == item.tour_content_id
        assert row["source"] == "tour_api_4.0"
        if item.image_url is not None:
            assert item.image_url.startswith("https://")

    # 자동차 모드 필터링: parking_walk_min <= 3인 장소만 남는지 검증
    car_places = _filter_by_transport(places, "car")
    assert len(car_places) >= 4
    assert all(p.parking_walk_min is not None and p.parking_walk_min <= 3 for p in car_places)


def test_tour_api_client_fetches_list_common_and_intro_with_mock_transport() -> None:
    assert DEFAULT_TOUR_API_BASE_URL.endswith("/KorService2")
    called_ops: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        assert "/KorService2/" in str(request.url)
        op = request.url.path.rsplit("/", 1)[-1]
        called_ops.append(op)
        assert request.url.params["serviceKey"] == "decoded+key/123="
        assert request.url.params["_type"] == "json"

        if op == "areaBasedList2":
            return httpx.Response(
                200,
                json={
                    "response": {
                        "header": {"resultCode": "0000", "resultMsg": "OK"},
                        "body": {
                            "items": {
                                "item": [
                                    {
                                        "contentid": "555",
                                        "contenttypeid": "12",
                                        "title": "덕수궁",
                                        "areacode": "1",
                                        "sigungucode": "24",
                                        "addr1": "서울특별시 중구 세종대로 99",
                                        "mapx": "126.9751",
                                        "mapy": "37.5658",
                                    }
                                ]
                            }
                        },
                    }
                },
            )
        if op == "detailCommon2":
            # KorService2 detailCommon2는 레거시 *YN 플래그를 전송하지 않아야 400 방지
            for legacy_param in (
                "defaultYN",
                "firstImageYN",
                "areacodeYN",
                "catcodeYN",
                "addrinfoYN",
                "mapinfoYN",
                "overviewYN",
                "contentTypeId",
            ):
                assert legacy_param not in request.url.params
            assert request.url.params["contentId"] == "555"
            return httpx.Response(
                200,
                json={
                    "response": {
                        "header": {"resultCode": "0000", "resultMsg": "OK"},
                        "body": {"items": {"item": {"contentid": "555", "overview": "근대 건축과 고궁이 어우러진 공간"}}},
                    }
                },
            )
        if op == "detailIntro2":
            assert request.url.params["contentId"] == "555"
            assert request.url.params["contentTypeId"] == "12"
            return httpx.Response(
                200,
                json={
                    "response": {
                        "header": {"resultCode": "0000", "resultMsg": "OK"},
                        "body": {
                            "items": {
                                "item": {
                                    "contentid": "555",
                                    "usetime": "09:00 ~ 21:00",
                                    "restdate": "매주 월요일",
                                    "parking": "인근 공영주차장 도보 3분",
                                }
                            }
                        },
                    }
                },
            )
        return httpx.Response(404)

    http_client = httpx.Client(transport=httpx.MockTransport(handler))
    with TourAPIClient(
        api_key="decoded%2Bkey%2F123%3D",
        request_delay=0.0,
        http_client=http_client,
    ) as client:
        items = client.fetch_area_based_list(area_code="1", sigungu_code="24", content_type_id="12")
        assert len(items) == 1
        common = client.fetch_detail_common("555", "12")
        intro = client.fetch_detail_intro("555", "12")
        merged = merge_tour_responses(items[0], common, intro)
        assert merged is not None
        ingested = transform_to_ingested_place(merged)
        assert ingested.place.name == "덕수궁"
        assert ingested.place.operating_hours == "09:00-21:00"
        assert ingested.place.closed_days == ["월"]
        assert ingested.place.parking_walk_min == 3

    assert called_ops == ["areaBasedList2", "detailCommon2", "detailIntro2"]


def test_tour_api_400_fails_fast_without_retry_and_masks_service_key(caplog: pytest.LogCaptureFixture) -> None:
    secret_key = "SUPER_SECRET_TOUR_KEY_12345"
    call_count = {"n": 0}
    sleep_calls: list[float] = []

    def handler(request: httpx.Request) -> httpx.Response:
        call_count["n"] += 1
        return httpx.Response(
            400,
            text='{"resultCode":"10","resultMsg":"INVALID_REQUEST_PARAMETER_ERROR: unexpected param"}',
        )

    http_client = httpx.Client(transport=httpx.MockTransport(handler))
    with caplog.at_level(logging.WARNING, logger="travel_mission.tour_etl"):
        with TourAPIClient(
            api_key=secret_key,
            request_delay=0.0,
            max_retries=3,
            http_client=http_client,
            sleep_fn=sleep_calls.append,
        ) as client:
            with pytest.raises(TourAPIError) as exc_info:
                client.fetch_detail_common("555")

    # 400 클라이언트 에러는 재시도 없이 1회만 호출 후 즉시 실패
    assert call_count["n"] == 1
    assert sleep_calls == []
    assert "HTTP 400" in str(exc_info.value)
    assert "INVALID_REQUEST_PARAMETER_ERROR" in str(exc_info.value)
    assert secret_key not in str(exc_info.value)

    # 에러 로그에 응답 본문이 포함되고 serviceKey는 ***로 마스킹됨
    combined_logs = "\n".join(rec.getMessage() for rec in caplog.records)
    assert "INVALID_REQUEST_PARAMETER_ERROR" in combined_logs
    assert "serviceKey=***" in combined_logs
    assert secret_key not in combined_logs


def test_service_key_masking_filter_masks_httpx_url_and_strings() -> None:
    secret = "MY_RAW_API_KEY_999"
    masked = mask_service_key(
        f"GET https://apis.data.go.kr/B551011/KorService2/areaBasedList2?serviceKey={secret}&_type=json"
    )
    assert "serviceKey=***" in masked
    assert secret not in masked

    log_filter = ServiceKeyMaskingFilter()
    record = logging.LogRecord(
        name="httpx",
        level=logging.INFO,
        pathname="",
        lineno=0,
        msg="HTTP Request: %s %s",
        args=(
            "GET",
            httpx.URL(f"https://apis.data.go.kr/B551011/KorService2/detailCommon2?serviceKey={secret}&contentId=123"),
        ),
        exc_info=None,
    )
    assert log_filter.filter(record) is True
    formatted = record.getMessage()
    assert "serviceKey=***" in formatted
    assert secret not in formatted


def test_gemini_mission_generator_batches_with_rate_limit_delay_and_retry() -> None:
    summary = run_pipeline(dry_run=True, limit=3)
    targets = summary.places

    sleep_calls: list[float] = []
    call_counter = {"count": 0}

    class FakeModels:
        def generate_content(self, *, model: str, contents: Any, config: Any) -> Any:
            assert model == "gemini-3.5-flash-lite"
            call_counter["count"] += 1
            # 첫 번째 배치 1차 시도에서 429 Rate Limit 시뮬레이션 -> 재시도 성공
            if call_counter["count"] == 1:
                raise RuntimeError("429 RESOURCE_EXHAUSTED: rate limit")

            if call_counter["count"] == 2:
                batch_items = targets[:2]
            else:
                batch_items = targets[2:]

            parsed = MissionBatchResponse(
                items=[
                    PlaceMissionsItem(
                        place_id=item.place.id,
                        mission_prompts=[
                            f"{item.place.name} 대표 포인트 앞에서 감성 인증샷 찍기",
                            f"{item.place.name}의 분위기를 살린 여행 스냅 남기기",
                        ],
                    )
                    for item in batch_items
                ]
            )

            class FakeResp:
                def __init__(self, value: MissionBatchResponse) -> None:
                    self.parsed = value
                    self.text = value.model_dump_json()

            return FakeResp(parsed)

    class FakeGenAIClient:
        models = FakeModels()

    generator = GeminiMissionGenerator(
        api_key="test-key",
        model="gemini-3.5-flash-lite",
        batch_size=2,
        delay_seconds=0.5,
        max_retries=3,
        genai_client=FakeGenAIClient(),
        sleep_fn=sleep_calls.append,
    )
    generated = generator.generate_for_places(targets)

    assert len(generated) == 3
    assert all(len(v) == 2 for v in generated.values())
    # 1회 429 백오프(2.0s) + 배치 간 딜레이(0.5s) 확인
    assert 2.0 in sleep_calls
    assert 0.5 in sleep_calls


def test_pipeline_skip_existing_missions_and_supabase_upsert_with_mocks() -> None:
    upserted_payloads: list[list[dict[str, Any]]] = []
    gemini_requested_ids: list[str] = []

    def supabase_handler(request: httpx.Request) -> httpx.Response:
        if request.method == "GET":
            # 126508(경복궁)은 이미 미션 2개가 DB에 존재하는 상태 시뮬레이션
            return httpx.Response(
                200,
                json=[
                    {
                        "id": "tour-seochon-126508",
                        "tour_content_id": "126508",
                        "mission_prompts": [
                            "기존 DB 저장 미션 1: 근정전 처마 배경 인증샷 찍기",
                            "기존 DB 저장 미션 2: 경회루 연못 반영 샷 남기기",
                        ],
                    }
                ],
            )
        if request.method == "POST":
            assert request.url.params["on_conflict"] == "tour_content_id"
            assert "resolution=merge-duplicates" in request.headers["Prefer"]
            body = json.loads(request.content.decode("utf-8"))
            upserted_payloads.append(body)
            return httpx.Response(201, json=body)
        return httpx.Response(405)

    def tour_handler(request: httpx.Request) -> httpx.Response:
        op = request.url.path.rsplit("/", 1)[-1]
        if op == "areaBasedList2":
            return httpx.Response(
                200,
                json={
                    "response": {
                        "header": {"resultCode": "0000", "resultMsg": "OK"},
                        "body": {
                            "items": {
                                "item": [
                                    {
                                        "contentid": "126508",
                                        "contenttypeid": "12",
                                        "title": "경복궁",
                                        "areacode": "1",
                                        "sigungucode": "23",
                                        "addr1": "서울특별시 종로구 사직로 161",
                                        "mapx": "126.977041",
                                        "mapy": "37.579617",
                                    },
                                    {
                                        "contentid": "129854",
                                        "contenttypeid": "14",
                                        "title": "대림미술관",
                                        "areacode": "1",
                                        "sigungucode": "23",
                                        "addr1": "서울특별시 종로구 자하문로4길 21 (통의동)",
                                        "mapx": "126.973520",
                                        "mapy": "37.577510",
                                    },
                                ]
                            }
                        },
                    }
                },
            )
        cid = request.url.params["contentId"]
        if op == "detailCommon2":
            return httpx.Response(
                200,
                json={
                    "response": {
                        "header": {"resultCode": "0000", "resultMsg": "OK"},
                        "body": {"items": {"item": {"contentid": cid, "overview": f"{cid} 소개"}}},
                    }
                },
            )
        return httpx.Response(
            200,
            json={
                "response": {
                    "header": {"resultCode": "0000", "resultMsg": "OK"},
                    "body": {"items": {"item": {"contentid": cid, "usetime": "10:00 ~ 18:00"}}},
                }
            },
        )

    class StubGenerator(GeminiMissionGenerator):
        def __init__(self) -> None:
            self.model = "gemini-3.5-flash-lite"

        def generate_for_places(self, targets: list[Any]) -> dict[str, list[str]]:
            for item in targets:
                gemini_requested_ids.append(item.tour_content_id)
            return {
                item.place.id: [
                    f"{item.place.name} 신규 생성 미션 A",
                    f"{item.place.name} 신규 생성 미션 B",
                ]
                for item in targets
            }

    tour_client = TourAPIClient(
        api_key="dummy-key",
        request_delay=0.0,
        http_client=httpx.Client(transport=httpx.MockTransport(tour_handler)),
    )
    repo = SupabasePlacesRepository(
        supabase_url="https://example.supabase.co",
        api_key="service-role-key",
        http_client=httpx.Client(transport=httpx.MockTransport(supabase_handler)),
    )

    summary = run_pipeline(
        area_codes=["1"],
        sigungu_codes=["23"],
        content_types=["12"],
        limit=10,
        dry_run=False,
        skip_existing_missions=True,
        tour_client=tour_client,
        mission_generator=StubGenerator(),
        repository=repo,
    )

    # 경복궁(126508)은 기존 미션 재사용으로 스킵되고 대림미술관(129854)만 Gemini 호출
    assert summary.missions_skipped == 1
    assert summary.missions_generated == 1
    assert gemini_requested_ids == ["129854"]
    assert summary.upserted_count == 2
    assert len(upserted_payloads) == 1
    by_cid = {row["tour_content_id"]: row for row in upserted_payloads[0]}
    assert by_cid["126508"]["mission_prompts"][0].startswith("기존 DB 저장 미션 1")
    assert by_cid["129854"]["mission_prompts"] == [
        "대림미술관 신규 생성 미션 A",
        "대림미술관 신규 생성 미션 B",
    ]


def test_dry_run_cli_filters_deduplicates_and_writes_output_json(tmp_path: Path) -> None:
    out_file = tmp_path / "tour_places.json"
    exit_code = main(
        [
            "--dry-run",
            "--area-code",
            "1",
            "--limit",
            "5",
            "--output-json",
            str(out_file),
        ]
    )
    assert exit_code == 0
    assert out_file.exists()

    saved = json.loads(out_file.read_text(encoding="utf-8"))
    assert len(saved) == 5
    # 서울(area_code=1)만 필터링되었고 모든 레코드에 2~3개 미션 포함
    assert all(row["area_code"] == "1" for row in saved)
    assert all(2 <= len(row["mission_prompts"]) <= 3 for row in saved)


def test_cli_arg_parser_supports_bulk_collection_options_and_skip_existing_default_true() -> None:
    parser = build_arg_parser()
    default_args = parser.parse_args([])
    assert default_args.skip_existing is True
    assert default_args.content_types == "12,14,39"
    assert default_args.limit_per_type is None

    bulk_args = parser.parse_args(
        [
            "--area-code",
            "31",
            "--sigungu-code",
            "13",
            "--content-types",
            "12,14,39",
            "--limit-per-type",
            "100",
            "--no-skip-existing",
        ]
    )
    assert bulk_args.area_code == "31"
    assert bulk_args.sigungu_code == "13"
    assert bulk_args.content_types == "12,14,39"
    assert bulk_args.limit_per_type == 100
    assert bulk_args.skip_existing is False


def test_pipeline_skip_existing_skips_detail_api_gemini_and_upsert() -> None:
    detail_requested_ids: list[str] = []
    gemini_requested_ids: list[str] = []
    upserted_payloads: list[list[dict[str, Any]]] = []

    def supabase_handler(request: httpx.Request) -> httpx.Response:
        if request.method == "GET":
            assert request.url.params["select"] == "tour_content_id"
            # 126508(경복궁)은 이미 Supabase public.places에 적재된 상태
            return httpx.Response(200, json=[{"tour_content_id": "126508"}])
        if request.method == "POST":
            body = json.loads(request.content.decode("utf-8"))
            upserted_payloads.append(body)
            return httpx.Response(201, json=body)
        return httpx.Response(405)

    def tour_handler(request: httpx.Request) -> httpx.Response:
        op = request.url.path.rsplit("/", 1)[-1]
        if op == "areaBasedList2":
            return httpx.Response(
                200,
                json={
                    "response": {
                        "header": {"resultCode": "0000", "resultMsg": "OK"},
                        "body": {
                            "items": {
                                "item": [
                                    {
                                        "contentid": "126508",
                                        "contenttypeid": "12",
                                        "title": "경복궁",
                                        "areacode": "1",
                                        "sigungucode": "23",
                                        "addr1": "서울특별시 종로구 사직로 161",
                                        "mapx": "126.977041",
                                        "mapy": "37.579617",
                                    },
                                    {
                                        "contentid": "129854",
                                        "contenttypeid": "12",
                                        "title": "대림미술관",
                                        "areacode": "1",
                                        "sigungucode": "23",
                                        "addr1": "서울특별시 종로구 자하문로4길 21",
                                        "mapx": "126.973520",
                                        "mapy": "37.577510",
                                    },
                                ]
                            }
                        },
                    }
                },
            )
        cid = request.url.params["contentId"]
        detail_requested_ids.append(f"{op}:{cid}")
        if op == "detailCommon2":
            return httpx.Response(
                200,
                json={
                    "response": {
                        "header": {"resultCode": "0000", "resultMsg": "OK"},
                        "body": {"items": {"item": {"contentid": cid, "overview": f"{cid} 소개"}}},
                    }
                },
            )
        return httpx.Response(
            200,
            json={
                "response": {
                    "header": {"resultCode": "0000", "resultMsg": "OK"},
                    "body": {"items": {"item": {"contentid": cid, "usetime": "10:00 ~ 18:00"}}},
                }
            },
        )

    class StubGenerator(GeminiMissionGenerator):
        def __init__(self) -> None:
            self.model = "gemini-3.5-flash-lite"

        def generate_for_places(self, targets: list[Any]) -> dict[str, list[str]]:
            for item in targets:
                gemini_requested_ids.append(item.tour_content_id)
            return {
                item.place.id: [
                    f"{item.place.name} 현장 미션 1",
                    f"{item.place.name} 현장 미션 2",
                ]
                for item in targets
            }

    tour_client = TourAPIClient(
        api_key="dummy-key",
        request_delay=0.0,
        http_client=httpx.Client(transport=httpx.MockTransport(tour_handler)),
    )
    repo = SupabasePlacesRepository(
        supabase_url="https://example.supabase.co",
        api_key="service-role-key",
        http_client=httpx.Client(transport=httpx.MockTransport(supabase_handler)),
    )

    summary = run_pipeline(
        area_codes=["1"],
        sigungu_codes=["23"],
        content_types=["12"],
        limit_per_type=5,
        dry_run=False,
        skip_existing=True,
        tour_client=tour_client,
        mission_generator=StubGenerator(),
        repository=repo,
    )

    # 이미 저장된 126508은 상세 API, Gemini, Upsert 모두 완전히 스킵됨
    assert summary.skipped_existing_count == 1
    assert summary.upserted_count == 1
    assert summary.failed_count == 0
    assert detail_requested_ids == ["detailCommon2:129854", "detailIntro2:129854"]
    assert gemini_requested_ids == ["129854"]
    assert len(upserted_payloads) == 1
    assert [row["tour_content_id"] for row in upserted_payloads[0]] == ["129854"]

    report = format_summary_report(summary)
    assert "신규 Upsert 건수" in report
    assert "기존 스킵 건수" in report
    assert "필터링 제외 건수" in report
    assert "실패 건수" in report


def test_tour_api_429_and_network_error_exponential_backoff_max_3_retries(
    caplog: pytest.LogCaptureFixture,
) -> None:
    secret_key = "SECRET_TOUR_KEY_429_TEST"
    attempts = {"count": 0}
    sleeps: list[float] = []

    def handler_429_then_ok(request: httpx.Request) -> httpx.Response:
        attempts["count"] += 1
        if attempts["count"] <= 3:
            return httpx.Response(429, text="Too Many Requests")
        return httpx.Response(
            200,
            json={
                "response": {
                    "header": {"resultCode": "0000", "resultMsg": "OK"},
                    "body": {"items": {"item": [{"contentid": "777", "title": "테스트"}]}},
                }
            },
        )

    # 429 3회 실패 후 4회차(최대 3회 재시도)에서 성공 + 지수 백오프(1.0, 2.0, 4.0) 검증
    with caplog.at_level(logging.WARNING, logger="travel_mission.tour_etl"):
        with TourAPIClient(
            api_key=secret_key,
            request_delay=0.1,
            max_retries=3,
            http_client=httpx.Client(transport=httpx.MockTransport(handler_429_then_ok)),
            sleep_fn=sleeps.append,
        ) as client:
            items = client.fetch_area_based_list(area_code="31", content_type_id="12")

    assert len(items) == 1
    assert attempts["count"] == 4
    assert sleeps == [1.0, 2.0, 4.0, 0.1]
    logs = "\n".join(rec.getMessage() for rec in caplog.records)
    assert "serviceKey=***" in logs
    assert secret_key not in logs

    # 429가 4회 연속 발생하면 최대 3회 재시도 후 TourAPIError 발생
    fail_attempts = {"count": 0}
    fail_sleeps: list[float] = []

    def handler_always_429(request: httpx.Request) -> httpx.Response:
        fail_attempts["count"] += 1
        return httpx.Response(429, text="rate limit exceeded")

    with TourAPIClient(
        api_key=secret_key,
        request_delay=0.0,
        max_retries=3,
        http_client=httpx.Client(transport=httpx.MockTransport(handler_always_429)),
        sleep_fn=fail_sleeps.append,
    ) as client:
        with pytest.raises(TourAPIError, match="HTTP 429") as exc_info:
            client.fetch_detail_common("777")

    assert fail_attempts["count"] == 4
    assert fail_sleeps == [1.0, 2.0, 4.0]
    assert secret_key not in str(exc_info.value)

    # 일시적 네트워크 타임아웃 2회 후 복구 검증
    net_attempts = {"count": 0}
    net_sleeps: list[float] = []

    def handler_timeout_then_ok(request: httpx.Request) -> httpx.Response:
        net_attempts["count"] += 1
        if net_attempts["count"] <= 2:
            raise httpx.ConnectTimeout("simulated timeout")
        return httpx.Response(
            200,
            json={
                "response": {
                    "header": {"resultCode": "0000", "resultMsg": "OK"},
                    "body": {"items": {"item": {"contentid": "777", "overview": "복구 성공"}}},
                }
            },
        )

    with TourAPIClient(
        api_key=secret_key,
        request_delay=0.0,
        max_retries=3,
        http_client=httpx.Client(transport=httpx.MockTransport(handler_timeout_then_ok)),
        sleep_fn=net_sleeps.append,
    ) as client:
        common = client.fetch_detail_common("777")

    assert common["overview"] == "복구 성공"
    assert net_attempts["count"] == 3
    assert net_sleeps == [0.5, 1.0]


def test_gemini_429_exhausts_max_3_retries_with_exponential_backoff() -> None:
    summary = run_pipeline(dry_run=True, limit=1)
    targets = summary.places
    sleep_calls: list[float] = []
    attempts = {"n": 0}

    class Always429Models:
        def generate_content(self, *, model: str, contents: Any, config: Any) -> Any:
            attempts["n"] += 1
            raise RuntimeError("429 RESOURCE_EXHAUSTED: quota exceeded")

    class FakeClient:
        models = Always429Models()

    generator = GeminiMissionGenerator(
        api_key="test-key",
        model="gemini-3.5-flash-lite",
        batch_size=5,
        delay_seconds=0.5,
        max_retries=3,
        genai_client=FakeClient(),
        sleep_fn=sleep_calls.append,
    )

    with pytest.raises(RuntimeError, match="429 RESOURCE_EXHAUSTED"):
        generator.generate_for_places(targets)

    assert attempts["n"] == 4
    assert sleep_calls == [2.0, 4.0, 8.0]


def test_pipeline_pagination_limit_per_type_and_partial_failure_resilience() -> None:
    """경기도(areaCode=31) 대량 수집 시 페이지네이션, 기존 스킵, 좌표 필터링, 단건 상세 실패 내결함성을 검증합니다."""
    upserted_rows: list[dict[str, Any]] = []

    def supabase_handler(request: httpx.Request) -> httpx.Response:
        if request.method == "GET":
            return httpx.Response(200, json=[{"tour_content_id": "310001"}])
        if request.method == "POST":
            body = json.loads(request.content.decode("utf-8"))
            upserted_rows.extend(body)
            return httpx.Response(201, json=body)
        return httpx.Response(405)

    # 페이지 1(20건 중 기존 1, 좌표오류 1, 상세실패 1, 정상 1 + 나머지 16건은 생략하고 2건 페이지를 시뮬레이션하기 위해
    # pageNo=1에서 20건을 채워 다음 페이지로 넘어가게 구성)
    page1_items: list[dict[str, Any]] = [
        # 기존 적재 -> 스킵
        {
            "contentid": "310001",
            "contenttypeid": "12",
            "title": "수원 화성행궁",
            "areacode": "31",
            "sigungucode": "13",
            "addr1": "경기도 수원시 팔달구 정조로 825",
            "mapx": "127.013820",
            "mapy": "37.282150",
        },
        # 좌표 누락 -> 필터링 제외
        {
            "contentid": "310002",
            "contenttypeid": "12",
            "title": "좌표없는 경기 스팟",
            "areacode": "31",
            "sigungucode": "23",
            "addr1": "경기도 용인시 처인구",
            "mapx": "",
            "mapy": "",
        },
        # 상세 API 500 실패 -> 실패 건수 집계 후 계속 진행
        {
            "contentid": "310003",
            "contenttypeid": "12",
            "title": "상세실패 용인 스팟",
            "areacode": "31",
            "sigungucode": "23",
            "addr1": "경기도 용인시 기흥구 민속촌로 90",
            "mapx": "127.1170",
            "mapy": "37.2586",
        },
        # 정상 신규 용인 장소
        {
            "contentid": "310004",
            "contenttypeid": "12",
            "title": "한국민속촌",
            "areacode": "31",
            "sigungucode": "23",
            "addr1": "경기도 용인시 기흥구 민속촌로 90",
            "mapx": "127.1172",
            "mapy": "37.2588",
        },
    ]
    # 나머지 16건은 이미 존재하는 ID("310001")로 채워 len(items) == 20 -> 페이지 2 요청 유도
    while len(page1_items) < 20:
        page1_items.append(dict(page1_items[0]))

    page2_items: list[dict[str, Any]] = [
        # 정상 신규 화성시 장소 (sigunguCode=31 -> gyeonggi-hwaseong)
        {
            "contentid": "310005",
            "contenttypeid": "12",
            "title": "제부도 해상케이블카",
            "areacode": "31",
            "sigungucode": "31",
            "addr1": "경기도 화성시 서신면 전곡항로 1-10",
            "mapx": "126.6485",
            "mapy": "37.1852",
        },
        # limit_per_type=2이므로 수집 중단되어야 하는 3번째 신규 장소
        {
            "contentid": "310006",
            "contenttypeid": "12",
            "title": "초과 수집 방지 장소",
            "areacode": "31",
            "sigungucode": "12",
            "addr1": "경기도 성남시 분당구",
            "mapx": "127.1234",
            "mapy": "37.3821",
        },
    ]

    def tour_handler(request: httpx.Request) -> httpx.Response:
        op = request.url.path.rsplit("/", 1)[-1]
        if op == "areaBasedList2":
            page_no = int(request.url.params.get("pageNo", "1"))
            items = page1_items if page_no == 1 else page2_items
            return httpx.Response(
                200,
                json={
                    "response": {
                        "header": {"resultCode": "0000", "resultMsg": "OK"},
                        "body": {"items": {"item": items}},
                    }
                },
            )
        cid = request.url.params["contentId"]
        if cid == "310003":
            return httpx.Response(500, text="Temporary Server Error")
        if op == "detailCommon2":
            return httpx.Response(
                200,
                json={
                    "response": {
                        "header": {"resultCode": "0000", "resultMsg": "OK"},
                        "body": {"items": {"item": {"contentid": cid, "overview": f"{cid} 소개"}}},
                    }
                },
            )
        return httpx.Response(
            200,
            json={
                "response": {
                    "header": {"resultCode": "0000", "resultMsg": "OK"},
                    "body": {"items": {"item": {"contentid": cid, "usetime": "09:30 ~ 18:00"}}},
                }
            },
        )

    class StubGenerator(GeminiMissionGenerator):
        def __init__(self) -> None:
            self.model = "gemini-3.5-flash-lite"

        def generate_for_places(self, targets: list[Any]) -> dict[str, list[str]]:
            return {
                item.place.id: [f"{item.place.name} 미션 A", f"{item.place.name} 미션 B"]
                for item in targets
            }

    tour_client = TourAPIClient(
        api_key="dummy-key",
        request_delay=0.0,
        max_retries=1,
        http_client=httpx.Client(transport=httpx.MockTransport(tour_handler)),
        sleep_fn=lambda _: None,
    )
    repo = SupabasePlacesRepository(
        supabase_url="https://example.supabase.co",
        api_key="service-role-key",
        http_client=httpx.Client(transport=httpx.MockTransport(supabase_handler)),
        sleep_fn=lambda _: None,
    )

    summary = run_pipeline(
        area_codes=["31"],
        content_types=["12"],
        limit_per_type=2,
        dry_run=False,
        skip_existing=True,
        tour_client=tour_client,
        mission_generator=StubGenerator(),
        repository=repo,
    )

    assert summary.upserted_count == 2
    assert summary.failed_count == 1
    assert summary.filtered_invalid_coords == 1
    assert summary.skipped_existing_count == 17
    slugs = [row["region_slug"] for row in upserted_rows]
    assert slugs == ["gyeonggi-yongin", "gyeonggi-hwaseong"]


def test_supabase_fetch_existing_content_ids_paginates_large_tables() -> None:
    offsets_seen: list[int] = []

    def handler(request: httpx.Request) -> httpx.Response:
        offset = int(request.url.params["offset"])
        offsets_seen.append(offset)
        if offset == 0:
            return httpx.Response(200, json=[{"tour_content_id": "1"}, {"tour_content_id": "2"}])
        if offset == 2:
            return httpx.Response(200, json=[{"tour_content_id": "3"}])
        return httpx.Response(200, json=[])

    with SupabasePlacesRepository(
        supabase_url="https://example.supabase.co",
        api_key="service-role-key",
        http_client=httpx.Client(transport=httpx.MockTransport(handler)),
    ) as repo:
        ids = repo.fetch_existing_content_ids(page_size=2)

    assert ids == {"1", "2", "3"}
    assert offsets_seen == [0, 2]


def test_area_based_list_defaults_to_arrange_q_and_cli_supports_arrange_override() -> None:
    observed_arranges: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        observed_arranges.append(request.url.params["arrange"])
        return httpx.Response(
            200,
            json={
                "response": {
                    "header": {"resultCode": "0000", "resultMsg": "OK"},
                    "body": {"items": {"item": []}},
                }
            },
        )

    with TourAPIClient(
        api_key="dummy-key",
        request_delay=0.0,
        http_client=httpx.Client(transport=httpx.MockTransport(handler)),
    ) as client:
        client.fetch_area_based_list(area_code="1", content_type_id="12")
        client.fetch_area_based_list(area_code="1", content_type_id="14", arrange="o")

    assert observed_arranges == ["Q", "O"]

    parser = build_arg_parser()
    default_args = parser.parse_args([])
    assert default_args.arrange == "Q"
    assert default_args.content_types == "12,14,39"
    assert default_args.max_pages == 5

    custom_args = parser.parse_args(["--arrange", "r", "--max-pages", "3", "--require-image"])
    assert custom_args.arrange == "R"
    assert custom_args.max_pages == 3
    assert custom_args.require_image is True


def test_content_type_28_leports_maps_to_attraction_and_parses_leports_intro_fields() -> None:
    assert classify_category("28", "뚝섬 한강 카약 체험") == "attraction"

    list_item = {
        "contentid": "280001",
        "contenttypeid": "28",
        "title": "뚝섬 한강 카약 체험",
        "areacode": "1",
        "sigungucode": "6",
        "addr1": "서울특별시 광진구 강변북로 139",
        "firstimage": "http://tong.visitkorea.or.kr/cms/resource/28/280001_image2_1.jpg",
        "mapx": "127.0699",
        "mapy": "37.5293",
    }
    common_item = {
        "contentid": "280001",
        "overview": "한강 위에서 도심 스카이라인을 감상하며 즐기는 수상 레포츠 체험입니다.",
    }
    intro_item = {
        "contentid": "280001",
        "contenttypeid": "28",
        "usetimeleports": "10:00 ~ 19:00",
        "restdateleports": "매주 화요일 휴무",
        "parkingleports": "뚝섬한강공원 공영주차장 보유 (유료)",
        "usefeeleports": "25,000원",
    }

    merged = merge_tour_responses(list_item, common_item, intro_item)
    assert merged is not None
    ingested = transform_to_ingested_place(merged)
    assert ingested.place.category == "attraction"
    assert ingested.tour_content_type_id == "28"
    assert ingested.place.operating_hours == "10:00-19:00"
    assert ingested.place.closed_days == ["화"]
    assert ingested.place.parking_walk_min == 0
    assert ingested.image_url == "https://tong.visitkorea.or.kr/cms/resource/28/280001_image2_1.jpg"

    # run_pipeline end-to-end에서 --content-types 28 지정 시 attraction으로 적재되는지 확인
    upserted_rows: list[dict[str, Any]] = []
    seen_content_types: list[str] = []

    def tour_handler(request: httpx.Request) -> httpx.Response:
        op = request.url.path.rsplit("/", 1)[-1]
        if op == "areaBasedList2":
            seen_content_types.append(request.url.params["contentTypeId"])
            assert request.url.params["arrange"] == "Q"
            return httpx.Response(
                200,
                json={
                    "response": {
                        "header": {"resultCode": "0000", "resultMsg": "OK"},
                        "body": {"totalCount": 1, "items": {"item": [list_item]}},
                    }
                },
            )
        if op == "detailCommon2":
            return httpx.Response(
                200,
                json={
                    "response": {
                        "header": {"resultCode": "0000", "resultMsg": "OK"},
                        "body": {"items": {"item": common_item}},
                    }
                },
            )
        return httpx.Response(
            200,
            json={
                "response": {
                    "header": {"resultCode": "0000", "resultMsg": "OK"},
                    "body": {"items": {"item": intro_item}},
                }
            },
        )

    def supabase_handler(request: httpx.Request) -> httpx.Response:
        if request.method == "GET":
            return httpx.Response(200, json=[])
        body = json.loads(request.content.decode("utf-8"))
        upserted_rows.extend(body)
        return httpx.Response(201, json=body)

    class StubGenerator(GeminiMissionGenerator):
        def __init__(self) -> None:
            self.model = "gemini-3.5-flash-lite"

        def generate_for_places(self, targets: list[Any]) -> dict[str, list[str]]:
            return {
                item.place.id: [f"{item.place.name} 미션 1", f"{item.place.name} 미션 2"]
                for item in targets
            }

    summary = run_pipeline(
        area_codes=["1"],
        content_types=["28"],
        limit_per_type=5,
        dry_run=False,
        tour_client=TourAPIClient(
            api_key="dummy-key",
            request_delay=0.0,
            http_client=httpx.Client(transport=httpx.MockTransport(tour_handler)),
        ),
        mission_generator=StubGenerator(),
        repository=SupabasePlacesRepository(
            supabase_url="https://example.supabase.co",
            api_key="service-role-key",
            http_client=httpx.Client(transport=httpx.MockTransport(supabase_handler)),
        ),
    )

    assert seen_content_types == ["28"]
    assert summary.upserted_count == 1
    assert upserted_rows[0]["category"] == "attraction"
    assert upserted_rows[0]["tour_content_type_id"] == "28"


def test_overfetching_paginates_until_limit_per_type_met_and_reports_filter_reasons() -> None:
    """오버페칭(numOfRows 확대 + pageNo 증가)으로 필터링/기존 스킵 이후에도 목표 신규 건수를 충족하고 사유별 로그를 출력합니다."""
    observed_list_calls: list[dict[str, str]] = []
    upserted_rows: list[dict[str, Any]] = []

    def _valid_item(cid: str, title: str, lat: str, lng: str) -> dict[str, Any]:
        return {
            "contentid": cid,
            "contenttypeid": "12",
            "title": title,
            "areacode": "1",
            "sigungucode": "23",
            "addr1": "서울특별시 종로구 사직로 161",
            "firstimage": f"http://tong.visitkorea.or.kr/cms/resource/{cid}_image.jpg",
            "mapx": lng,
            "mapy": lat,
        }

    # page 1: 기존 2건, 이미지 누락 1건, 좌표 이상치 1건, 중복 1건, 제목 누락(기타 필터) 1건, 유효 신규 2건
    page1_items = [
        _valid_item("10001", "이미적재 경복궁", "37.5796", "126.9770"),
        _valid_item("10002", "이미적재 창덕궁", "37.5794", "126.9910"),
        {
            **_valid_item("10003", "이미지없는 관광지", "37.5780", "126.9750"),
            "firstimage": "",
        },
        {
            **_valid_item("10004", "좌표이상치 관광지", "0", "0"),
        },
        {
            "contentid": "",
            "contenttypeid": "12",
            "title": "아이디누락 항목",
            "areacode": "1",
            "mapx": "126.9760",
            "mapy": "37.5760",
        },
        _valid_item("20001", "신규 관광지 A", "37.5750", "126.9760"),
        _valid_item("20001", "신규 관광지 A 중복", "37.5750", "126.9760"),
        _valid_item("20002", "신규 관광지 B", "37.5740", "126.9820"),
    ]
    # page 2: 유효 신규 3건 중 목표(4건) 충족을 위해 2건만 수집하고 중단
    page2_items = [
        _valid_item("20003", "신규 관광지 C", "37.5720", "126.9880"),
        _valid_item("20004", "신규 관광지 D", "37.5710", "126.9930"),
        _valid_item("20005", "목표초과 미수집 E", "37.5700", "126.9990"),
    ]

    def tour_handler(request: httpx.Request) -> httpx.Response:
        op = request.url.path.rsplit("/", 1)[-1]
        if op == "areaBasedList2":
            observed_list_calls.append(dict(request.url.params))
            page_no = int(request.url.params["pageNo"])
            items = page1_items if page_no == 1 else page2_items
            return httpx.Response(
                200,
                json={
                    "response": {
                        "header": {"resultCode": "0000", "resultMsg": "OK"},
                        "body": {"totalCount": 120, "items": {"item": items}},
                    }
                },
            )
        cid = request.url.params["contentId"]
        if op == "detailCommon2":
            return httpx.Response(
                200,
                json={
                    "response": {
                        "header": {"resultCode": "0000", "resultMsg": "OK"},
                        "body": {"items": {"item": {"contentid": cid, "overview": f"{cid} 설명"}}},
                    }
                },
            )
        return httpx.Response(
            200,
            json={
                "response": {
                    "header": {"resultCode": "0000", "resultMsg": "OK"},
                    "body": {"items": {"item": {"contentid": cid, "usetime": "09:00 ~ 18:00"}}},
                }
            },
        )

    def supabase_handler(request: httpx.Request) -> httpx.Response:
        if request.method == "GET":
            return httpx.Response(200, json=[{"tour_content_id": "10001"}, {"tour_content_id": "10002"}])
        body = json.loads(request.content.decode("utf-8"))
        upserted_rows.extend(body)
        return httpx.Response(201, json=body)

    class StubGenerator(GeminiMissionGenerator):
        def __init__(self) -> None:
            self.model = "gemini-3.5-flash-lite"

        def generate_for_places(self, targets: list[Any]) -> dict[str, list[str]]:
            return {
                item.place.id: [f"{item.place.name} 미션 A", f"{item.place.name} 미션 B"]
                for item in targets
            }

    summary = run_pipeline(
        area_codes=["1"],
        content_types=["12"],
        limit_per_type=4,
        require_image=True,
        dry_run=False,
        skip_existing=True,
        tour_client=TourAPIClient(
            api_key="dummy-key",
            request_delay=0.0,
            http_client=httpx.Client(transport=httpx.MockTransport(tour_handler)),
        ),
        mission_generator=StubGenerator(),
        repository=SupabasePlacesRepository(
            supabase_url="https://example.supabase.co",
            api_key="service-role-key",
            http_client=httpx.Client(transport=httpx.MockTransport(supabase_handler)),
        ),
    )

    # numOfRows는 min(100, max(4 * 3, 40)) == 40, arrange == Q, 2페이지 조회 후 목표 4건 충족
    assert len(observed_list_calls) == 2
    assert observed_list_calls[0]["arrange"] == "Q"
    assert observed_list_calls[0]["numOfRows"] == "40"
    assert observed_list_calls[0]["pageNo"] == "1"
    assert observed_list_calls[1]["pageNo"] == "2"

    assert summary.upserted_count == 4
    assert [row["tour_content_id"] for row in upserted_rows] == ["20001", "20002", "20003", "20004"]
    assert summary.skipped_existing_count == 2
    assert summary.filtered_missing_image == 1
    assert summary.filtered_invalid_coords == 1
    assert summary.deduplicated_count == 1
    assert summary.filtered_other == 1
    assert summary.filtered_excluded_count == 4

    report = format_summary_report(summary)
    assert "이미지 누락 1" in report
    assert "좌표 이상치 1" in report
    assert "중복 1" in report
    assert "기타 필터 1" in report


def test_overfetching_respects_max_pages_cap_to_prevent_infinite_loop() -> None:
    """모든 항목이 필터링되어 목표 건수에 도달하지 못하더라도 최대 페이지 상한(기본 5페이지)에서 안전하게 종료합니다."""
    pages_requested: list[int] = []

    def tour_handler(request: httpx.Request) -> httpx.Response:
        page_no = int(request.url.params["pageNo"])
        pages_requested.append(page_no)
        # 매 페이지 새로운 contentid지만 좌표 이상치로 모두 탈락
        items = [
            {
                "contentid": f"bad-{page_no}-{idx}",
                "contenttypeid": "14",
                "title": f"좌표불량 문화시설 {page_no}-{idx}",
                "areacode": "1",
                "mapx": "",
                "mapy": "",
            }
            for idx in range(3)
        ]
        return httpx.Response(
            200,
            json={
                "response": {
                    "header": {"resultCode": "0000", "resultMsg": "OK"},
                    "body": {"totalCount": 500, "items": {"item": items}},
                }
            },
        )

    summary = run_pipeline(
        area_codes=["1"],
        content_types=["14"],
        limit_per_type=10,
        dry_run=True,
        tour_client=TourAPIClient(
            api_key="dummy-key",
            request_delay=0.0,
            http_client=httpx.Client(transport=httpx.MockTransport(tour_handler)),
        ),
    )

    assert pages_requested == [1, 2, 3, 4, 5]
    assert summary.mapped_count == 0
    assert summary.filtered_invalid_coords == 15
