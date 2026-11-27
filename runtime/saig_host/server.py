from __future__ import annotations

import asyncio
import io
import json
import math
import os
import sys
import urllib.error
import urllib.request
import wave
from array import array
from contextlib import suppress
from pathlib import Path
from typing import Callable
from uuid import uuid4

from fastapi import FastAPI, HTTPException, Request, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse, JSONResponse, Response
from fastapi.staticfiles import StaticFiles

from .action_gateway import ActionGateway
from .city_services import CityServiceClient
from .content_index import ContentIndex
from .domestic_images import DomesticImageRetriever
from .contracts import (
    ClientEvent,
    ClientEventType,
    ServerEvent,
    ServerEventType,
    utc_now,
)
from .narrator import NarrativeResult, Narrator, build_narrator_from_env
from .planner import RoutePlanner
from .provider_control import ProviderConfigurationError, ProviderController
from .reception import (
    ReceptionApprovalRequest,
    ReceptionCaseService,
    ReceptionDraftRequest,
    ReceptionEmailPrepareRequest,
    ReceptionError,
    ReceptionFollowUpRequest,
    ReceptionHandoffRequest,
    ReceptionIntake,
    ReceptionSendRequest,
    ReceptionStaffLoginRequest,
)
from .road_geocoder import RoadGeocoder, RoadGeocoderError
from .rail_fares import RailFareClient
from .security import (
    LanAccessManager,
    LanSecurityConfig,
    PairingRateLimitedError,
)
from .session import SessionManager
from .web_search import WebSearchController


PROJECT_ROOT = Path(__file__).resolve().parents[2]
DEMO_EXAMPLES = [
    "请结合我的位置，用一小段介绍武汉。",
    "规划一条90分钟老汉口路线，带老人、少走路，最后回智民里。",
    "介绍数命SPU社区，并说明智民里和AI工坊。",
    "解释SPU、U=P^S和SAIG四项比赛能力。",
]


def normalize_spoken_wav(audio_bytes: bytes) -> bytes:
    try:
        with wave.open(io.BytesIO(audio_bytes), "rb") as source:
            channels = source.getnchannels()
            sample_width = source.getsampwidth()
            sample_rate = source.getframerate()
            frame_count = source.getnframes()
            compression = source.getcomptype()
            raw_frames = source.readframes(frame_count)
        if channels != 1 or sample_width != 2 or compression != "NONE":
            return audio_bytes
        samples = array("h")
        samples.frombytes(raw_frames)
        if sys.byteorder != "little":
            samples.byteswap()
        if len(samples) == 0:
            return audio_bytes
        peak = max(max(samples), -min(samples)) / 32768.0
        rms = (
            sum(sample * sample for sample in samples) / len(samples)
        ) ** 0.5 / 32768.0
        if peak <= 0 or rms <= 0:
            return audio_bytes
        gain = min(0.105 / rms, 0.9 / peak, 6.0)
        if gain <= 1.05:
            return audio_bytes
        normalized = array(
            "h",
            (
                max(-32768, min(32767, int(round(sample * gain))))
                for sample in samples
            ),
        )
        if sys.byteorder != "little":
            normalized.byteswap()
        output = io.BytesIO()
        with wave.open(output, "wb") as target:
            target.setnchannels(channels)
            target.setsampwidth(sample_width)
            target.setframerate(sample_rate)
            target.writeframes(normalized.tobytes())
        return output.getvalue()
    except (EOFError, OSError, wave.Error):
        return audio_bytes


def create_app(
    *,
    project_root: Path | None = None,
    ledger_dir: Path | None = None,
    state_dir: Path | None = None,
    narrator: Narrator | None = None,
    narrator_factory: Callable[[str], Narrator] | None = None,
    road_geocoder: RoadGeocoder | None = None,
    security_config: LanSecurityConfig | None = None,
    image_retriever: DomesticImageRetriever | None = None,
    web_search_controller: WebSearchController | None = None,
    rail_fare_client: RailFareClient | None = None,
    rail_fares_enabled: bool = True,
    reception_staff_code: str | None = None,
) -> FastAPI:
    root = (project_root or PROJECT_ROOT).resolve()
    runtime = root / "runtime"
    data_dir = runtime / "data"
    web_dir = runtime / "web"
    ledger_root = (ledger_dir or runtime / "logs").resolve()
    state_root = (state_dir or runtime / "sessions").resolve()

    content = ContentIndex.load(
        data_dir / "content_cards.json",
        route_seeds_path=root / "content" / "wuhan_routes_v0.json",
        extra_card_paths=(
            data_dir / "content_cards_expansion_v1.json",
        ),
    )
    planner = RoutePlanner(
        data_dir / "demo_route.json",
        route_seeds_path=root / "content" / "wuhan_routes_v0.json",
    )
    active_narrator = narrator or build_narrator_from_env()
    provider_controller = ProviderController(
        active_narrator,
        narrator_factory=narrator_factory,
    )
    active_road_geocoder = road_geocoder or RoadGeocoder()
    city_services = CityServiceClient(data_dir / "local_merchants.json")
    web_images_enabled = os.environ.get(
        "SAIG_WEB_IMAGES",
        "0",
    ).strip().lower() in {"1", "true", "yes", "on"}
    active_image_retriever = image_retriever
    if active_image_retriever is None and web_images_enabled:
        active_image_retriever = DomesticImageRetriever()
    third_media_enabled = os.environ.get(
        "SAIG_ENABLE_THIRD_MEDIA",
        "0",
    ).strip().lower() in {"1", "true", "yes", "on"}
    active_web_search = web_search_controller or WebSearchController(
        provider=os.environ.get(
            "SAIG_WEB_SEARCH_PROVIDER",
            "bing",
        ).strip().lower(),
        api_key=os.environ.get("SAIG_WEB_SEARCH_KEY", "").strip(),
        enabled=os.environ.get(
            "SAIG_WEB_SEARCH_ENABLED",
            "0",
        ).strip().lower() in {"1", "true", "yes", "on"},
    )
    active_rail_fares = (
        rail_fare_client
        if rail_fare_client is not None
        else (RailFareClient() if rail_fares_enabled else None)
    )
    manager = SessionManager(
        content,
        planner,
        ActionGateway(),
        ledger_root,
        provider_controller.narrator,
        state_root,
        city_services,
        web_search=active_web_search,
        rail_fares=active_rail_fares,
        image_retriever=active_image_retriever,
        max_media=3 if third_media_enabled else 2,
    )
    configured_staff_code = (
        reception_staff_code
        if reception_staff_code is not None
        else os.environ.get("SAIG_RECEPTION_STAFF_CODE", "")
    ).strip()
    reception = ReceptionCaseService(
        resources_path=data_dir / "reception_resources.json",
        policies_path=data_dir / "reception_policies.json",
        state_path=state_root / "reception" / "cases.json",
        ledger_path=ledger_root / "reception.jsonl",
        staff_access_code=configured_staff_code or None,
    )

    app = FastAPI(title="SAIG Host", version="0.1.0")
    app.state.manager = manager
    app.router.add_event_handler("shutdown", manager.close)
    app.state.provider_controller = provider_controller
    app.state.web_search_controller = active_web_search
    app.state.project_root = root
    app.state.road_geocoder = active_road_geocoder
    app.state.reception_service = reception
    app.state.reception_staff_code_generated = (
        reception.staff_auth.generated_code
    )
    app.state.reception_staff_bootstrap_code = (
        reception.staff_auth.access_code
    )
    generation_tasks: dict[str, asyncio.Task[None]] = {}
    tts_generation_lock = asyncio.Lock()
    tts_audio_cache: dict[str, bytes] = {}
    access = LanAccessManager(security_config or LanSecurityConfig())
    tts_service_url = os.environ.get(
        "SAIG_TTS_URL",
        "http://127.0.0.1:9880/tts",
    )
    tts_reference_audio = root / "runtime" / "voice" / "cute_prompt.wav"

    def request_token(request: Request) -> str | None:
        cookie = request.cookies.get(access.cookie_name)
        if cookie:
            return cookie
        authorization = request.headers.get("authorization", "")
        if authorization.lower().startswith("bearer "):
            return authorization[7:].strip()
        return None

    @app.middleware("http")
    async def lan_http_guard(request: Request, call_next):
        if not access.enabled:
            return await call_next(request)
        path = request.url.path
        if (
            path in {"/", "/demo", "/api/pair", "/api/demo/sessions"}
            or path.startswith("/assets/")
        ):
            return await call_next(request)
        origin = request.headers.get("origin")
        if origin and not access.origin_allowed(origin):
            return JSONResponse(
                {"code": "ORIGIN_DENIED", "message": "来源不在允许列表中。"},
                status_code=403,
            )
        if not access.authorized(request_token(request)):
            return JSONResponse(
                {
                    "code": "PAIRING_REQUIRED",
                    "message": "临时局域网会话尚未配对。",
                },
                status_code=401,
            )
        return await call_next(request)

    @app.post("/api/pair")
    async def pair_device(request: Request) -> JSONResponse:
        origin = request.headers.get("origin")
        if origin and not access.origin_allowed(origin):
            raise HTTPException(status_code=403, detail="ORIGIN_DENIED")
        try:
            payload = await request.json()
        except Exception as exc:
            raise HTTPException(status_code=400, detail="INVALID_PAIR_REQUEST") from exc
        code = str((payload or {}).get("code", ""))
        client_key = request.client.host if request.client else "unknown"
        try:
            token = access.pair(code, client_key)
        except PairingRateLimitedError as exc:
            raise HTTPException(status_code=429, detail="PAIR_RATE_LIMITED") from exc
        if token is None:
            raise HTTPException(status_code=401, detail="PAIRING_FAILED")
        response = JSONResponse(
            {
                "paired": True,
                "expires_in": access.config.session_ttl_seconds,
                "access_token": token,
            }
        )
        response.set_cookie(
            key=access.cookie_name,
            value=token,
            max_age=access.config.session_ttl_seconds,
            httponly=True,
            secure=access.config.cookie_secure,
            samesite="strict",
            path="/",
        )
        return response

    @app.get("/health")
    def health() -> dict:
        narrator = manager.narrator
        return {
            "status": "ok",
            "product_version": os.environ.get("SAIG_PRODUCT_VERSION", "dev"),
            "sessions": len(manager.sessions),
            "narrator": narrator.name,
            "narrator_degraded": bool(
                getattr(narrator, "degraded", False)
            ),
            "active_generations": len(generation_tasks),
            "snapshot_skip_count": manager.snapshot_skip_count,
            "snapshot_skip_reasons": list(manager.snapshot_skip_reasons),
            "reception_at_rest_protection": reception.at_rest_protection,
            "web_images": active_image_retriever is not None,
            "web_search": active_web_search.status(),
            "max_media": manager.max_media,
        }

    @app.get("/api/provider")
    def provider_status() -> JSONResponse:
        return JSONResponse(
            provider_controller.status(),
            headers={"Cache-Control": "no-store"},
        )

    async def read_provider_key(request: Request) -> str:
        try:
            payload = await request.json()
        except Exception as exc:
            raise HTTPException(
                status_code=400,
                detail={
                    "code": "INVALID_PROVIDER_PAYLOAD",
                    "message": "Provider 请求格式无效。",
                },
            ) from exc
        raw = payload.get("api_key") if isinstance(payload, dict) else None
        value = raw.strip() if isinstance(raw, str) else ""
        if (
            len(value) < 16
            or len(value) > 512
            or any(character.isspace() for character in value)
        ):
            raise HTTPException(
                status_code=422,
                detail={
                    "code": "INVALID_API_KEY",
                    "message": "API Key 格式无效。",
                },
            )
        return value

    @app.post("/api/provider/test")
    async def provider_test(request: Request) -> JSONResponse:
        api_key = await read_provider_key(request)
        result = provider_controller.test_key(api_key)
        return JSONResponse(result, headers={"Cache-Control": "no-store"})

    @app.post("/api/provider/configure")
    async def provider_configure(request: Request) -> JSONResponse:
        api_key = await read_provider_key(request)
        try:
            status = provider_controller.configure(api_key)
        except ProviderConfigurationError as exc:
            raise HTTPException(
                status_code=400,
                detail={
                    "code": exc.code,
                    "message": "Provider 连接测试失败，未启用该 Key。",
                },
            ) from exc
        manager.set_narrator(provider_controller.narrator)
        return JSONResponse(status, headers={"Cache-Control": "no-store"})

    @app.post("/api/provider/deterministic")
    def provider_deterministic() -> JSONResponse:
        status = provider_controller.use_deterministic()
        manager.set_narrator(provider_controller.narrator)
        return JSONResponse(status, headers={"Cache-Control": "no-store"})

    @app.get("/api/web-search")
    def web_search_status() -> JSONResponse:
        return JSONResponse(
            active_web_search.status(),
            headers={"Cache-Control": "no-store"},
        )

    async def read_search_payload(
        request: Request,
    ) -> tuple[str, str, bool]:
        try:
            payload = await request.json()
        except Exception as exc:
            raise HTTPException(
                status_code=400,
                detail={
                    "code": "INVALID_SEARCH_PAYLOAD",
                    "message": "联网搜索请求格式无效。",
                },
            ) from exc
        if not isinstance(payload, dict):
            raise HTTPException(
                status_code=400,
                detail={
                    "code": "INVALID_SEARCH_PAYLOAD",
                    "message": "联网搜索请求格式无效。",
                },
            )
        provider = str(payload.get("provider") or "bocha").strip().lower()
        if provider not in {"bocha", "tavily", "bing"}:
            raise HTTPException(
                status_code=422,
                detail={
                    "code": "INVALID_SEARCH_PROVIDER",
                    "message": "联网搜索 Provider 仅支持 bocha 或 tavily。",
                },
            )
        api_key = str(payload.get("api_key") or "").strip()
        if provider != "bing" and (
            len(api_key) < 16
            or len(api_key) > 512
            or any(character.isspace() for character in api_key)
        ):
            raise HTTPException(
                status_code=422,
                detail={
                    "code": "INVALID_SEARCH_KEY",
                    "message": "搜索 API Key 格式无效。",
                },
            )
        return provider, api_key, bool(payload.get("enabled", True))

    @app.post("/api/web-search/test")
    async def web_search_test(request: Request) -> JSONResponse:
        provider, api_key, _ = await read_search_payload(request)
        result = active_web_search.test(provider, api_key)
        return JSONResponse(result, headers={"Cache-Control": "no-store"})

    @app.post("/api/web-search/configure")
    async def web_search_configure(request: Request) -> JSONResponse:
        provider, api_key, enabled = await read_search_payload(request)
        try:
            status = active_web_search.configure(
                provider=provider,
                api_key=api_key,
                enabled=enabled,
            )
        except ValueError as exc:
            raise HTTPException(
                status_code=400,
                detail={
                    "code": str(exc),
                    "message": "联网搜索测试失败，未启用该 Key。",
                },
            ) from exc
        manager.set_web_search(active_web_search)
        return JSONResponse(status, headers={"Cache-Control": "no-store"})

    @app.post("/api/web-search/disable")
    def web_search_disable() -> JSONResponse:
        status = active_web_search.set_enabled(False)
        manager.set_web_search(active_web_search)
        return JSONResponse(status, headers={"Cache-Control": "no-store"})

    @app.get("/api/reverse-geocode")
    def reverse_geocode(lat: float, lon: float) -> JSONResponse:
        if (
            not math.isfinite(lat)
            or not math.isfinite(lon)
            or lat < -90
            or lat > 90
            or lon < -180
            or lon > 180
        ):
            raise HTTPException(status_code=400, detail="INVALID_COORDINATES")
        try:
            result = active_road_geocoder.reverse_geocode(lat, lon)
        except ValueError as exc:
            raise HTTPException(
                status_code=400,
                detail="INVALID_COORDINATES",
            ) from exc
        except RoadGeocoderError as exc:
            raise HTTPException(
                status_code=503,
                detail=f"ROAD_GEOCODER_UNAVAILABLE:{type(exc).__name__}",
            ) from exc
        return JSONResponse(
            result.to_dict(),
            headers={
                "Cache-Control": "no-store",
                "X-Address-Truth-Boundary": "nearby-road-not-exact-address",
            },
        )

    @app.get("/tts")
    async def speech_audio(text: str = "") -> Response:
        spoken_text = text.strip()
        if spoken_text == "":
            raise HTTPException(status_code=400, detail="TTS_TEXT_REQUIRED")
        if len(spoken_text) > 80:
            raise HTTPException(status_code=400, detail="TTS_TEXT_TOO_LONG")
        if not tts_reference_audio.exists():
            raise HTTPException(status_code=503, detail="TTS_REFERENCE_MISSING")
        cached_audio = tts_audio_cache.get(spoken_text)
        if cached_audio is not None:
            return Response(
                content=cached_audio,
                media_type="audio/wav",
                headers={"Cache-Control": "no-store"},
            )

        request_payload = {
            "text": spoken_text,
            "text_lang": "zh",
            "ref_audio_path": str(tts_reference_audio),
            "prompt_text": "希望你以后能够做的比我还好呦。",
            "prompt_lang": "zh",
            "top_k": 15,
            "top_p": 0.82,
            "temperature": 0.78,
            "text_split_method": "cut5",
            "batch_size": 1,
            "speed_factor": 0.88,
            "fragment_interval": 0.18,
            "seed": -1,
            "media_type": "wav",
            "streaming_mode": False,
            "parallel_infer": True,
            "repetition_penalty": 1.3,
            "sample_steps": 32,
            "super_sampling": False,
        }

        def fetch_audio() -> bytes:
            request_object = urllib.request.Request(
                tts_service_url,
                data=json.dumps(request_payload, ensure_ascii=False).encode("utf-8"),
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with urllib.request.urlopen(request_object, timeout=60) as response:
                if response.status != 200:
                    raise RuntimeError(f"TTS_HTTP_{response.status}")
                audio = response.read()
            if len(audio) < 44 or audio[:4] != b"RIFF":
                raise RuntimeError("TTS_INVALID_WAV")
            return normalize_spoken_wav(audio)

        async with tts_generation_lock:
            cached_audio = tts_audio_cache.get(spoken_text)
            if cached_audio is not None:
                audio_bytes = cached_audio
            else:
                try:
                    audio_bytes = await asyncio.to_thread(fetch_audio)
                except (urllib.error.URLError, TimeoutError, RuntimeError) as exc:
                    raise HTTPException(
                        status_code=503,
                        detail=f"TTS_UNAVAILABLE:{type(exc).__name__}",
                    ) from exc
                if len(tts_audio_cache) >= 32:
                    tts_audio_cache.pop(next(iter(tts_audio_cache)))
                tts_audio_cache[spoken_text] = audio_bytes
        return Response(
            content=audio_bytes,
            media_type="audio/wav",
            headers={
                "Cache-Control": "no-store",
                "Content-Disposition": "inline; filename=saig-speech.wav",
            },
        )

    @app.post("/api/sessions")
    def create_session() -> dict:
        session = manager.create()
        return {"session": session.view().model_dump(mode="json")}

    @app.post("/api/demo/sessions")
    def create_demo_session() -> dict:
        if access.enabled:
            raise HTTPException(
                status_code=403,
                detail="DEMO_SESSION_LOCAL_ONLY",
            )
        session = manager.create()
        demo_location = ClientEvent(
            type=ClientEventType.CONTEXT_UPDATE,
            session_id=session.session_id,
            seq=1,
            occurred_at=utc_now(),
            payload={
                "location": {
                    "latitude": 30.5928,
                    "longitude": 114.3055,
                    "accuracy_m": 30,
                    "captured_at": utc_now().isoformat(),
                    "source": "mock",
                    "is_mock": True,
                    "display_address": "湖北省武汉市江岸区 · 智民里演示位置",
                    "address_source": "评委模式模拟位置",
                    "address_level": "district",
                }
            },
        )
        manager.process(session.session_id, demo_location)
        return {
            "session": session.view().model_dump(mode="json"),
            "demo_mode": True,
            "examples": DEMO_EXAMPLES,
            "truth_notice": "评委模式使用明确标注的模拟位置，不冒充真实 GPS。",
        }

    @app.get("/api/sessions/{session_id}")
    def get_session(session_id: str) -> dict:
        session = manager.get(session_id)
        if session is None:
            raise HTTPException(status_code=404, detail="session not found")
        return {"session": session.view().model_dump(mode="json")}

    @app.get("/api/sessions/{session_id}/ledger")
    def get_ledger(session_id: str) -> dict:
        session = manager.get(session_id)
        if session is None:
            raise HTTPException(status_code=404, detail="session not found")
        return {"events": session.ledger.read_all()}

    @app.delete("/api/sessions/{session_id}")
    def delete_session(session_id: str) -> JSONResponse:
        if manager.get(session_id) is None:
            raise HTTPException(status_code=404, detail="session not found")
        active = any(
            key.startswith(f"{session_id}:") and not task.done()
            for key, task in list(generation_tasks.items())
        )
        if active:
            raise HTTPException(status_code=409, detail="SESSION_BUSY")
        try:
            deleted = manager.delete(session_id)
        except OSError as exc:
            raise HTTPException(
                status_code=500,
                detail="SESSION_DELETE_FAILED",
            ) from exc
        if not deleted:
            raise HTTPException(status_code=404, detail="session not found")
        return JSONResponse(
            {"deleted": True, "session_id": session_id},
            headers={"Cache-Control": "no-store"},
        )

    @app.post("/api/sessions/{session_id}/events")
    def post_event(session_id: str, event: ClientEvent) -> dict:
        try:
            events = manager.process(session_id, event)
        except KeyError as exc:
            raise HTTPException(status_code=404, detail="session not found") from exc
        except ValueError as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc
        return {"events": [item.model_dump(mode="json") for item in events]}

    def staff_token(request: Request) -> str:
        authorization = request.headers.get("authorization", "")
        if not authorization.lower().startswith("bearer "):
            return ""
        return authorization[7:].strip()

    def require_staff(request: Request) -> None:
        if not reception.staff_auth.authenticate(staff_token(request)):
            raise HTTPException(
                status_code=401,
                detail="RECEPTION_STAFF_AUTH_REQUIRED",
            )

    def reception_call(callback):
        try:
            return callback()
        except ReceptionError as exc:
            status = (
                404
                if exc.code == "RECEPTION_CASE_NOT_FOUND"
                else 403
                if exc.code in {
                    "VISITOR_ACCESS_DENIED",
                    "RECEPTION_STAFF_AUTH_REQUIRED",
                }
                else 401
                if exc.code == "RECEPTION_AUTH_INVALID"
                else 429
                if exc.code == "RECEPTION_AUTH_RATE_LIMITED"
                else 409
                if exc.code
                in {
                    "RECEPTION_STATUS_CONFLICT",
                    "RECEPTION_NOT_APPROVED",
                    "RECEPTION_MESSAGE_EMPTY",
                    "RECEPTION_CLOSED",
                    "RECEPTION_EMAIL_RECIPIENT_INVALID",
                    "RECEPTION_EMAIL_TOO_LARGE",
                }
                else 503
            )
            raise HTTPException(status_code=status, detail=exc.code) from exc

    reception_headers = {
        "Cache-Control": "no-store",
        "X-Reception-Data-Mode": "SIMULATED_ADAPTER",
    }

    @app.get("/api/reception/catalog")
    def reception_catalog() -> JSONResponse:
        return JSONResponse(
            reception.public_catalog(),
            headers=reception_headers,
        )

    @app.post("/api/reception/staff/login")
    def reception_staff_login(
        body: ReceptionStaffLoginRequest,
        request: Request,
    ) -> JSONResponse:
        client_key = request.client.host if request.client else "unknown"
        payload = reception_call(
            lambda: reception.login_staff(body.code, client_key)
        )
        return JSONResponse(payload, headers=reception_headers)

    @app.get("/api/reception/staff/status")
    def reception_staff_status(request: Request) -> JSONResponse:
        token = staff_token(request)
        if not token:
            raise HTTPException(
                status_code=401,
                detail="RECEPTION_STAFF_AUTH_REQUIRED",
            )
        payload = reception.staff_status(token)
        return JSONResponse(
            payload,
            status_code=200 if payload["authenticated"] else 401,
            headers=reception_headers,
        )

    @app.post("/api/reception/staff/logout")
    def reception_staff_logout(request: Request) -> JSONResponse:
        token = staff_token(request)
        if token:
            reception.logout_staff(token)
        return JSONResponse(
            {"authenticated": False},
            headers=reception_headers,
        )

    @app.post("/api/reception/cases")
    def create_reception_case(intake: ReceptionIntake) -> JSONResponse:
        case, visitor_token = reception_call(
            lambda: reception.create_case(intake)
        )
        payload = {
            "case": case,
            "visitor_token": visitor_token,
            "visitor_url": f"/reception?case={case['case_id']}",
        }
        return JSONResponse(payload, status_code=201, headers=reception_headers)

    @app.get("/api/reception/cases")
    def list_reception_cases(request: Request) -> JSONResponse:
        require_staff(request)
        return JSONResponse(
            reception_call(reception.list_cases),
            headers=reception_headers,
        )

    @app.get("/api/reception/cases/{case_id}")
    def get_reception_case(
        case_id: str,
        request: Request,
    ) -> JSONResponse:
        staff = reception.staff_auth.authenticate(staff_token(request))
        visitor_token = request.headers.get("x-saig-visitor-token", "").strip()
        payload = reception_call(
            lambda: reception.get_case(
                case_id,
                visitor_token=visitor_token,
                staff=staff,
            )
        )
        return JSONResponse(payload, headers=reception_headers)

    @app.post("/api/reception/cases/{case_id}/draft")
    def generate_reception_draft(
        case_id: str,
        request: Request,
        body: ReceptionDraftRequest,
    ) -> JSONResponse:
        require_staff(request)
        return JSONResponse(
            reception_call(lambda: reception.generate_draft(case_id, body)),
            headers=reception_headers,
        )

    @app.post("/api/reception/cases/{case_id}/approve")
    def approve_reception_message(
        case_id: str,
        request: Request,
        body: ReceptionApprovalRequest,
    ) -> JSONResponse:
        require_staff(request)
        return JSONResponse(
            reception_call(lambda: reception.approve(case_id, body)),
            headers=reception_headers,
        )

    @app.post("/api/reception/cases/{case_id}/send")
    def send_reception_message(
        case_id: str,
        request: Request,
        body: ReceptionSendRequest,
    ) -> JSONResponse:
        require_staff(request)
        return JSONResponse(
            reception_call(lambda: reception.send_simulated(case_id, body)),
            headers=reception_headers,
        )

    @app.post("/api/reception/cases/{case_id}/prepare-email")
    def prepare_reception_email(
        case_id: str,
        request: Request,
        body: ReceptionEmailPrepareRequest,
    ) -> JSONResponse:
        require_staff(request)
        return JSONResponse(
            reception_call(lambda: reception.prepare_email(case_id, body)),
            headers=reception_headers,
        )

    @app.post("/api/reception/cases/{case_id}/handoff")
    def handoff_reception_case(
        case_id: str,
        request: Request,
        body: ReceptionHandoffRequest,
    ) -> JSONResponse:
        require_staff(request)
        return JSONResponse(
            reception_call(lambda: reception.handoff(case_id, body)),
            headers=reception_headers,
        )

    @app.post("/api/reception/cases/{case_id}/follow-up")
    def follow_up_reception_case(
        case_id: str,
        request: Request,
        body: ReceptionFollowUpRequest,
    ) -> JSONResponse:
        require_staff(request)
        return JSONResponse(
            reception_call(lambda: reception.follow_up(case_id, body)),
            headers=reception_headers,
        )

    @app.get("/api/reception/cases/{case_id}/audit")
    def reception_audit(case_id: str, request: Request) -> JSONResponse:
        require_staff(request)
        return JSONResponse(
            {
                "events": reception_call(
                    lambda: reception.audit_events(case_id)
                )
            },
            headers=reception_headers,
        )

    @app.websocket("/ws/{session_id}")
    async def websocket_endpoint(websocket: WebSocket, session_id: str) -> None:
        if access.enabled:
            origin = websocket.headers.get("origin")
            if origin and not access.origin_allowed(origin):
                await websocket.accept()
                await websocket.close(code=4403)
                return
            cookie = websocket.cookies.get(access.cookie_name)
            authorization = websocket.headers.get("authorization", "")
            bearer = (
                authorization[7:].strip()
                if authorization.lower().startswith("bearer ")
                else None
            )
            if not access.authorized(cookie or bearer):
                await websocket.accept()
                await websocket.close(code=4401)
                return
        session = manager.get(session_id)
        if session is None:
            await websocket.accept()
            await websocket.close(code=4404)
            return
        await websocket.accept()
        connection_key = f"{session_id}:{uuid4().hex}"
        connection_generation_id: str | None = None
        send_lock = asyncio.Lock()
        control_lock = asyncio.Lock()

        async def send_event(item: ServerEvent) -> None:
            async with send_lock:
                await websocket.send_json(item.model_dump(mode="json"))

        async def send_error(code: str, message: str) -> None:
            async with send_lock:
                await websocket.send_json(
                    {
                        "type": "error",
                        "session_id": session_id,
                        "state": session.state.value,
                        "payload": {
                            "code": code,
                            "message": message,
                        },
                    }
                )

        async def cancel_generation(task: asyncio.Task[None] | None) -> None:
            if task is None:
                return
            if not task.done():
                task.cancel()
            with suppress(asyncio.CancelledError, Exception):
                if task.done():
                    task.result()
                else:
                    await asyncio.wait_for(task, timeout=0.5)

        async def run_generation(context) -> None:
            async def emit_delta(delta: str) -> None:
                if not delta:
                    return
                async with send_lock:
                    if not session.is_generation_active(context.generation_id):
                        return
                    item = session.transient_event(
                        ServerEventType.ASSISTANT_DELTA,
                        {
                            "generation_id": context.generation_id,
                            "delta": delta,
                        },
                    )
                    await websocket.send_json(item.model_dump(mode="json"))

            try:
                try:
                    narrative = await session.compose_stream_generation(
                        context,
                        emit_delta,
                    )
                except asyncio.CancelledError:
                    raise
                except Exception as exc:
                    narrative = NarrativeResult(
                        text=(
                            f"{context.location_confirmation}"
                            f"{context.fallback_text}"
                        ),
                        provider=manager.narrator.name,
                        degraded=True,
                        error_code=f"GENERATION_{type(exc).__name__.upper()}",
                    )

                async with control_lock:
                    if not session.is_generation_active(context.generation_id):
                        return
                    for item in session.complete_stream_generation(
                        context,
                        narrative,
                    ):
                        await send_event(item)
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                if session.is_generation_active(context.generation_id):
                    async with control_lock:
                        session.abort_active_generation("generation_delivery_failed")
                with suppress(Exception):
                    await send_error(
                        "GENERATION_DELIVERY_FAILED",
                        type(exc).__name__,
                    )
            finally:
                current_task = asyncio.current_task()
                if generation_tasks.get(connection_key) is current_task:
                    generation_tasks.pop(connection_key, None)

        hello = ClientEvent(
            type=ClientEventType.HELLO,
            session_id=session_id,
            occurred_at=utc_now(),
        )
        for item in manager.process(session_id, hello):
            await send_event(item)
        try:
            while True:
                raw = await websocket.receive_text()
                try:
                    payload = json.loads(raw)
                    event = ClientEvent.model_validate(payload)
                except Exception as exc:
                    await send_error("INVALID_EVENT", str(exc))
                    continue

                if event.session_id != session_id:
                    await send_error(
                        "SESSION_MISMATCH",
                        "消息 session_id 与连接不一致。",
                    )
                    continue

                if event.type is ClientEventType.USER_MESSAGE:
                    previous = generation_tasks.pop(connection_key, None)
                    previous_generation_id = connection_generation_id
                    if previous is not None:
                        if previous_generation_id and session.is_generation_active(
                            previous_generation_id
                        ):
                            async with control_lock:
                                session.abort_active_generation("superseded")
                        await cancel_generation(previous)
                    async with control_lock:
                        try:
                            context = session.begin_stream_user_message(event)
                        except ValueError as exc:
                            await send_error("EMPTY_MESSAGE", str(exc))
                            continue
                        await send_event(
                            session.transient_event(
                                ServerEventType.ASSISTANT_STARTED,
                                {
                                    "generation_id": context.generation_id,
                                    "provider": (
                                        "deterministic"
                                        if context.skip_model
                                        else manager.narrator.name
                                    ),
                                    "streaming": True,
                                },
                            )
                        )
                        task = asyncio.create_task(run_generation(context))
                        generation_tasks[connection_key] = task
                        connection_generation_id = context.generation_id
                    continue

                if event.type is ClientEventType.INTERRUPT:
                    active_here = (
                        connection_generation_id is not None
                        and session.is_generation_active(connection_generation_id)
                    )
                    if (
                        session.has_active_generation()
                        and not active_here
                    ):
                        await send_error(
                            "NO_ACTIVE_GENERATION",
                            "当前连接没有正在生成的回答。",
                        )
                        continue
                    previous = generation_tasks.pop(connection_key, None)
                    async with control_lock:
                        try:
                            events = manager.process(session_id, event)
                        except Exception as exc:
                            await send_error("INVALID_EVENT", str(exc))
                            continue
                        for item in events:
                            await send_event(item)
                    await cancel_generation(previous)
                    connection_generation_id = None
                    continue

                async with control_lock:
                    try:
                        events = manager.process(session_id, event)
                    except Exception as exc:
                        await send_error("INVALID_EVENT", str(exc))
                        continue
                    for item in events:
                        await send_event(item)
        except WebSocketDisconnect:
            return
        finally:
            previous = generation_tasks.pop(connection_key, None)
            if connection_generation_id and session.is_generation_active(
                connection_generation_id
            ):
                async with control_lock:
                    session.abort_active_generation("websocket_disconnected")
            await cancel_generation(previous)

    app.mount("/assets", StaticFiles(directory=web_dir), name="assets")

    @app.get("/")
    def index() -> FileResponse:
        return FileResponse(web_dir / "index.html")

    @app.get("/demo")
    def demo_index() -> FileResponse:
        return FileResponse(web_dir / "index.html")

    @app.get("/reception")
    def reception_index() -> FileResponse:
        return FileResponse(web_dir / "reception.html")

    return app


app = create_app()

