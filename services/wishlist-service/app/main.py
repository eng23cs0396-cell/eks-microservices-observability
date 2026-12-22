"""Wishlist microservice with health checks and Prometheus instrumentation."""

from __future__ import annotations

import logging
import os
import threading
import uuid
from datetime import datetime, timezone

from fastapi import FastAPI, HTTPException, Query, status
from fastapi.responses import JSONResponse
from prometheus_client import Gauge
from prometheus_fastapi_instrumentator import Instrumentator
from pydantic import BaseModel, Field

LOG_LEVEL = os.getenv("LOG_LEVEL", "INFO").upper()
logging.basicConfig(
    level=LOG_LEVEL,
    format="%(asctime)s %(levelname)s [wishlist-service] %(message)s",
)
logger = logging.getLogger("wishlist-service")

WISHLIST_ITEMS_TOTAL = Gauge(
    "wishlist_items_total",
    "Current number of items stored in the wishlist service",
)


class WishlistItemCreate(BaseModel):
    """Request payload for adding an item to a user's wishlist."""

    user_id: str = Field(..., min_length=1, max_length=64, examples=["user-123"])
    product_id: str = Field(..., min_length=1, max_length=64, examples=["OLJCESPC7Z"])
    product_name: str = Field(..., min_length=1, max_length=120, examples=["Sunglasses"])


class WishlistItem(WishlistItemCreate):
    """Stored wishlist item representation."""

    id: str
    created_at: str


class WishlistStore:
    """Thread-safe in-memory store for wishlist items."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._items: dict[str, WishlistItem] = {}

    def list_items(self, user_id: str | None = None) -> list[WishlistItem]:
        with self._lock:
            items = list(self._items.values())
        if user_id is not None:
            return [item for item in items if item.user_id == user_id]
        return items

    def add_item(self, payload: WishlistItemCreate) -> WishlistItem:
        item = WishlistItem(
            id=str(uuid.uuid4()),
            user_id=payload.user_id,
            product_id=payload.product_id,
            product_name=payload.product_name,
            created_at=datetime.now(timezone.utc).isoformat(),
        )
        with self._lock:
            self._items[item.id] = item
            WISHLIST_ITEMS_TOTAL.set(len(self._items))
        return item

    def delete_item(self, item_id: str) -> bool:
        with self._lock:
            removed = self._items.pop(item_id, None)
            WISHLIST_ITEMS_TOTAL.set(len(self._items))
        return removed is not None

    def clear(self) -> None:
        with self._lock:
            self._items.clear()
            WISHLIST_ITEMS_TOTAL.set(0)


store = WishlistStore()

app = FastAPI(
    title="Online Boutique Wishlist Service",
    version="1.0.0",
    description="Custom microservice extending Online Boutique with wishlist APIs, health checks, and Prometheus metrics.",
)

Instrumentator(
    should_group_status_codes=False,
    should_ignore_untemplated=True,
    excluded_handlers=["/metrics"],
).instrument(app).expose(app, endpoint="/metrics", include_in_schema=True)


@app.get("/health", tags=["observability"])
@app.get("/wishlist/health", tags=["observability"])
def health_check() -> dict[str, str]:
    """Liveness and readiness probe endpoint."""
    return {"status": "healthy", "service": "wishlist-service"}


@app.get("/wishlist", response_model=list[WishlistItem], tags=["wishlist"])
def list_wishlist(
    user_id: str | None = Query(default=None, description="Filter items by user ID"),
) -> list[WishlistItem]:
    """Return all wishlist items, optionally filtered by user_id."""
    items = store.list_items(user_id=user_id)
    logger.info("Listed %d wishlist items (user_id=%s)", len(items), user_id)
    return items


@app.post(
    "/wishlist",
    response_model=WishlistItem,
    status_code=status.HTTP_201_CREATED,
    tags=["wishlist"],
)
def add_wishlist_item(payload: WishlistItemCreate) -> WishlistItem:
    """Add a product to a user's wishlist."""
    item = store.add_item(payload)
    logger.info(
        "Added wishlist item id=%s product_id=%s user_id=%s",
        item.id,
        item.product_id,
        item.user_id,
    )
    return item


@app.delete("/wishlist/{item_id}", tags=["wishlist"])
def delete_wishlist_item(item_id: str) -> dict[str, str]:
    """Remove an item from the wishlist by ID."""
    if not store.delete_item(item_id):
        logger.warning("Wishlist item not found for deletion id=%s", item_id)
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"Wishlist item '{item_id}' not found",
        )
    logger.info("Deleted wishlist item id=%s", item_id)
    return {"status": "deleted", "id": item_id}


@app.get("/wishlist/chaos/error", tags=["chaos"])
def trigger_simulated_error() -> JSONResponse:
    """Controlled HTTP 500 endpoint for SRE alerting and Loki log verification."""
    logger.error("Simulated chaos HTTP 500 triggered on /wishlist/chaos/error")
    return JSONResponse(
        status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
        content={"error": "Simulated internal server error for observability testing"},
    )
