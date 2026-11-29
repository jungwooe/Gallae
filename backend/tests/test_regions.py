from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_health_check() -> None:
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


def test_list_seoul_pilot_regions() -> None:
    response = client.get("/api/v1/regions")
    assert response.status_code == 200

    body = response.json()
    assert body["count"] == 5
    names = [region["name"] for region in body["regions"]]
    assert names == [
        "서촌·부암동",
        "성수·서울숲",
        "연남·망원",
        "잠실·송리단길",
        "익선동·을지로",
    ]


def test_get_single_region() -> None:
    response = client.get("/api/v1/regions/seongsu-seoulforest")
    assert response.status_code == 200
    assert response.json()["name"] == "성수·서울숲"


def test_get_unknown_region_returns_404() -> None:
    response = client.get("/api/v1/regions/unknown-region")
    assert response.status_code == 404
