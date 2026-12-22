"""Automated tests for the Wishlist microservice."""

from __future__ import annotations

import pytest
from fastapi.testclient import TestClient

from app.main import app, store


@pytest.fixture(autouse=True)
def _reset_store() -> None:
    store.clear()


client = TestClient(app)


def test_health_endpoints() -> None:
    for path in ("/health", "/wishlist/health"):
        response = client.get(path)
        assert response.status_code == 200
        assert response.json() == {"status": "healthy", "service": "wishlist-service"}


def test_wishlist_crud_lifecycle() -> None:
    create_resp = client.post(
        "/wishlist",
        json={
            "user_id": "user-1",
            "product_id": "OLJCESPC7Z",
            "product_name": "Sunglasses",
        },
    )
    assert create_resp.status_code == 201
    created = create_resp.json()
    assert created["user_id"] == "user-1"
    assert created["product_id"] == "OLJCESPC7Z"
    assert "id" in created

    list_resp = client.get("/wishlist", params={"user_id": "user-1"})
    assert list_resp.status_code == 200
    assert len(list_resp.json()) == 1

    other_resp = client.get("/wishlist", params={"user_id": "user-2"})
    assert other_resp.status_code == 200
    assert other_resp.json() == []

    delete_resp = client.delete(f"/wishlist/{created['id']}")
    assert delete_resp.status_code == 200
    assert delete_resp.json() == {"status": "deleted", "id": created["id"]}

    missing_resp = client.delete(f"/wishlist/{created['id']}")
    assert missing_resp.status_code == 404


def test_chaos_error_endpoint() -> None:
    response = client.get("/wishlist/chaos/error")
    assert response.status_code == 500
    assert "error" in response.json()


def test_metrics_endpoint() -> None:
    client.get("/health")
    client.post(
        "/wishlist",
        json={
            "user_id": "user-metrics",
            "product_id": "66VCHSJNUP",
            "product_name": "Tank Top",
        },
    )

    metrics_resp = client.get("/metrics")
    assert metrics_resp.status_code == 200
    body = metrics_resp.text
    assert "http_requests_total" in body
    assert "http_request_duration_seconds" in body
    assert "wishlist_items_total 1.0" in body
