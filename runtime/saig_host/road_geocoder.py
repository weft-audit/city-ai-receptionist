from __future__ import annotations

import json
import math
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from dataclasses import asdict, dataclass
from typing import Any


PHOTON_REVERSE_URL = "https://photon.komoot.io/reverse"
OSRM_NEAREST_URL = "https://router.project-osrm.org/nearest/v1/foot"
CACHE_TTL_SECONDS = 300
CACHE_MAX_ITEMS = 128
MAX_ROAD_DISTANCE_M = 1500


class RoadGeocoderError(RuntimeError):
    """Raised when neither road provider can return a usable result."""


@dataclass(frozen=True)
class RoadGeocodeResult:
    country: str
    province: str
    city: str
    county: str
    township: str
    neighborhood: str
    road_name: str
    road_distance_m: float | None
    display_address: str
    source: str
    truth_boundary: str

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True)
class _PhotonAddress:
    country: str = ""
    province: str = ""
    city: str = ""
    county: str = ""
    township: str = ""
    neighborhood: str = ""
    road_name: str = ""
    road_distance_m: float | None = None


class RoadGeocoder:
    """Resolves a display address and a nearby named road for the mobile client.

    Photon supplies administrative and neighbourhood context. OSRM is used to
    identify the nearest named road. The result deliberately says “附近” and
    never claims a house number.
    """

    def __init__(
        self,
        *,
        photon_url: str = PHOTON_REVERSE_URL,
        osrm_url: str = OSRM_NEAREST_URL,
        timeout_seconds: float = 5.0,
    ) -> None:
        self._photon_url = photon_url
        self._osrm_url = osrm_url
        self._timeout_seconds = timeout_seconds
        self._cache: dict[tuple[float, float], tuple[float, RoadGeocodeResult]] = {}
        self._cache_lock = threading.Lock()

    def reverse_geocode(self, latitude: float, longitude: float) -> RoadGeocodeResult:
        if not math.isfinite(latitude) or not math.isfinite(longitude):
            raise ValueError("latitude and longitude must be finite")
        if latitude < -90 or latitude > 90 or longitude < -180 or longitude > 180:
            raise ValueError("latitude or longitude is outside the valid range")

        key = (round(latitude, 5), round(longitude, 5))
        now = time.monotonic()
        with self._cache_lock:
            cached = self._cache.get(key)
            if cached is not None and now - cached[0] < CACHE_TTL_SECONDS:
                return cached[1]

        result = self._resolve_uncached(latitude, longitude)
        with self._cache_lock:
            if len(self._cache) >= CACHE_MAX_ITEMS:
                oldest_key = min(self._cache, key=lambda item: self._cache[item][0])
                self._cache.pop(oldest_key, None)
            self._cache[key] = (now, result)
        return result

    def _resolve_uncached(
        self,
        latitude: float,
        longitude: float,
    ) -> RoadGeocodeResult:
        photon_query = urllib.parse.urlencode(
            {
                "lat": f"{latitude:.6f}",
                "lon": f"{longitude:.6f}",
                "limit": "5",
            }
        )
        osrm_coordinates = f"{longitude:.6f},{latitude:.6f}"
        osrm_query = urllib.parse.urlencode({"number": "5"})
        photon_url = f"{self._photon_url}?{photon_query}"
        osrm_url = f"{self._osrm_url}/{osrm_coordinates}?{osrm_query}"

        with ThreadPoolExecutor(max_workers=2) as pool:
            photon_future = pool.submit(
                self._fetch_json,
                photon_url,
                self._timeout_seconds,
            )
            osrm_future = pool.submit(
                self._fetch_json,
                osrm_url,
                self._timeout_seconds,
            )

            photon_data: dict[str, Any] | None = None
            osrm_data: dict[str, Any] | None = None
            photon_error: Exception | None = None
            osrm_error: Exception | None = None

            try:
                photon_data = photon_future.result()
            except Exception as exc:  # The second provider may still be usable.
                photon_error = exc
            try:
                osrm_data = osrm_future.result()
            except Exception as exc:
                osrm_error = exc

        photon = self._parse_photon(photon_data, latitude, longitude)
        osrm_road, osrm_distance = self._parse_osrm(osrm_data)

        road_name = osrm_road
        road_distance_m = osrm_distance
        if not road_name and photon is not None:
            road_name = photon.road_name
            road_distance_m = photon.road_distance_m
        if road_distance_m is not None and road_distance_m > MAX_ROAD_DISTANCE_M:
            road_name = ""
            road_distance_m = None

        if photon is None and not road_name:
            errors = [exc for exc in (photon_error, osrm_error) if exc is not None]
            message = "; ".join(type(exc).__name__ for exc in errors)
            raise RoadGeocoderError(message or "ROAD_GEOCODER_UNAVAILABLE")

        country = photon.country if photon is not None else ""
        province = photon.province if photon is not None else ""
        city = photon.city if photon is not None else ""
        county = photon.county if photon is not None else ""
        township = photon.township if photon is not None else ""
        neighborhood = photon.neighborhood if photon is not None else ""

        sources: list[str] = []
        if photon is not None:
            sources.append("Photon/OpenStreetMap")
        if road_name:
            sources.append("OSRM" if osrm_road else "Photon/OpenStreetMap")

        return RoadGeocodeResult(
            country=country,
            province=province,
            city=city,
            county=county,
            township=township,
            neighborhood=neighborhood,
            road_name=road_name,
            road_distance_m=(
                round(road_distance_m, 1) if road_distance_m is not None else None
            ),
            display_address=self._format_display_address(
                country=country,
                province=province,
                city=city,
                county=county,
                township=township,
                neighborhood=neighborhood,
                road_name=road_name,
            ),
            source=" + ".join(sources) or "unavailable",
            truth_boundary="道路名称来自最近命名道路，仅表示附近，不代表门牌号或精确入口",
        )

    def _fetch_json(self, url: str, timeout_seconds: float) -> dict[str, Any]:
        request = urllib.request.Request(
            url,
            headers={
                "Accept": "application/json",
                "User-Agent": "SAIG-City-Agent-Demo/0.1",
            },
            method="GET",
        )
        try:
            with urllib.request.urlopen(request, timeout=timeout_seconds) as response:
                status = getattr(response, "status", 200)
                body = response.read()
        except (OSError, TimeoutError, urllib.error.URLError) as exc:
            raise RoadGeocoderError(f"HTTP_ERROR:{type(exc).__name__}") from exc
        if status != 200:
            raise RoadGeocoderError(f"HTTP_STATUS:{status}")
        try:
            payload = json.loads(body.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise RoadGeocoderError("INVALID_JSON") from exc
        if not isinstance(payload, dict):
            raise RoadGeocoderError("INVALID_PAYLOAD")
        return payload

    def _parse_photon(
        self,
        payload: dict[str, Any] | None,
        latitude: float,
        longitude: float,
    ) -> _PhotonAddress | None:
        if payload is None:
            return None
        raw_features = payload.get("features")
        if not isinstance(raw_features, list):
            return None

        features = [
            item
            for item in raw_features
            if isinstance(item, dict) and isinstance(item.get("properties"), dict)
        ]
        if not features:
            return None

        first_properties = features[0]["properties"]
        neighborhood = ""
        for feature in features:
            properties = feature["properties"]
            feature_type = self._text(properties.get("type"))
            if feature_type in {"locality", "district", "city"}:
                neighborhood = self._text(properties.get("name"))
                if neighborhood:
                    break

        road_name = ""
        road_distance_m: float | None = None
        for feature in features:
            properties = feature["properties"]
            candidate = self._text(properties.get("street"))
            if not candidate and self._text(properties.get("type")) == "street":
                candidate = self._text(properties.get("name"))
            if not candidate:
                continue
            coordinates = (
                feature.get("geometry", {}).get("coordinates")
                if isinstance(feature.get("geometry"), dict)
                else None
            )
            distance_m = 0.0
            if (
                isinstance(coordinates, list)
                and len(coordinates) >= 2
                and isinstance(coordinates[0], (int, float))
                and isinstance(coordinates[1], (int, float))
            ):
                distance_m = self._distance_m(
                    latitude,
                    longitude,
                    float(coordinates[1]),
                    float(coordinates[0]),
                )
            if road_distance_m is None or distance_m < road_distance_m:
                road_name = candidate
                road_distance_m = distance_m

        return _PhotonAddress(
            country=self._text(first_properties.get("country")),
            province=self._text(first_properties.get("state")),
            city=self._text(first_properties.get("city")),
            county=(
                self._text(first_properties.get("county"))
                or self._text(first_properties.get("district_county"))
            ),
            township=self._text(first_properties.get("district")),
            neighborhood=neighborhood,
            road_name=road_name,
            road_distance_m=road_distance_m,
        )

    def _parse_osrm(
        self,
        payload: dict[str, Any] | None,
    ) -> tuple[str, float | None]:
        if payload is None or payload.get("code") != "Ok":
            return "", None
        waypoints = payload.get("waypoints")
        if not isinstance(waypoints, list):
            return "", None
        best_name = ""
        best_distance: float | None = None
        for item in waypoints:
            if not isinstance(item, dict):
                continue
            name = self._text(item.get("name"))
            raw_distance = item.get("distance")
            if not name or not isinstance(raw_distance, (int, float)):
                continue
            distance_m = float(raw_distance)
            if best_distance is None or distance_m < best_distance:
                best_name = name
                best_distance = distance_m
        return best_name, best_distance

    def _format_display_address(
        self,
        *,
        country: str,
        province: str,
        city: str,
        county: str,
        township: str,
        neighborhood: str,
        road_name: str,
    ) -> str:
        parts: list[str] = []
        for value in (
            country,
            province,
            city,
            county,
            township,
            neighborhood,
            f"{road_name}附近" if road_name else "",
        ):
            normalized = value.strip()
            if normalized and normalized not in parts:
                parts.append(normalized)
        return " · ".join(parts)

    @staticmethod
    def _text(value: Any) -> str:
        if isinstance(value, str):
            return value.strip()
        return ""

    @staticmethod
    def _distance_m(
        latitude1: float,
        longitude1: float,
        latitude2: float,
        longitude2: float,
    ) -> float:
        radius_m = 6371000.0
        to_radians = math.pi / 180
        latitude_delta = (latitude2 - latitude1) * to_radians
        longitude_delta = (longitude2 - longitude1) * to_radians
        first_latitude = latitude1 * to_radians
        second_latitude = latitude2 * to_radians
        haversine = (
            math.sin(latitude_delta / 2) ** 2
            + math.cos(first_latitude)
            * math.cos(second_latitude)
            * math.sin(longitude_delta / 2) ** 2
        )
        return radius_m * 2 * math.atan2(
            math.sqrt(haversine),
            math.sqrt(1 - haversine),
        )
