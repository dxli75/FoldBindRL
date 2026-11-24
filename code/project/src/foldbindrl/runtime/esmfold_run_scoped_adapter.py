from __future__ import annotations

import gc
from dataclasses import dataclass
from enum import Enum
from typing import Any, Callable, Generic, Optional, TypeVar

_BackendT = TypeVar("_BackendT")
_RequestT = TypeVar("_RequestT")
_ResponseT = TypeVar("_ResponseT")


class AdapterState(str, Enum):
    NEW = "NEW"
    STARTED = "STARTED"
    CLOSED = "CLOSED"


@dataclass(frozen=True)
class RunScopedESMFoldAdapterStats:
    start_count: int
    request_count: int
    close_count: int
    state: AdapterState


class RunScopedESMFoldAdapter(Generic[_BackendT, _RequestT, _ResponseT]):
    # Own exactly one in-process ESMFold backend for one controlled run.

    def __init__(
        self,
        *,
        backend_factory: Callable[[], _BackendT],
        predictor: Callable[[_BackendT, _RequestT], _ResponseT],
        cleanup: Optional[Callable[[_BackendT], None]] = None,
        healthcheck: Optional[Callable[[_BackendT], bool]] = None,
        empty_cuda_cache_on_close: bool = True,
    ) -> None:
        if not callable(backend_factory):
            raise TypeError("backend_factory must be callable")
        if not callable(predictor):
            raise TypeError("predictor must be callable")
        if cleanup is not None and not callable(cleanup):
            raise TypeError("cleanup must be callable or None")
        if healthcheck is not None and not callable(healthcheck):
            raise TypeError("healthcheck must be callable or None")

        self._backend_factory = backend_factory
        self._predictor = predictor
        self._cleanup = cleanup
        self._healthcheck = healthcheck
        self._empty_cuda_cache_on_close = bool(empty_cuda_cache_on_close)

        self._backend: Optional[_BackendT] = None
        self._state = AdapterState.NEW
        self._start_count = 0
        self._request_count = 0
        self._close_count = 0

    @property
    def state(self) -> AdapterState:
        return self._state

    @property
    def started(self) -> bool:
        return self._state is AdapterState.STARTED

    @property
    def closed(self) -> bool:
        return self._state is AdapterState.CLOSED

    @property
    def stats(self) -> RunScopedESMFoldAdapterStats:
        return RunScopedESMFoldAdapterStats(
            start_count=self._start_count,
            request_count=self._request_count,
            close_count=self._close_count,
            state=self._state,
        )

    def start_once(self) -> _BackendT:
        if self._state is AdapterState.CLOSED:
            raise RuntimeError(
                "RunScopedESMFoldAdapter is closed and cannot be restarted"
            )
        if self._backend is not None:
            return self._backend

        backend = self._backend_factory()
        if backend is None:
            raise RuntimeError("ESMFold backend_factory returned None")

        self._backend = backend
        self._state = AdapterState.STARTED
        self._start_count += 1

        if not self.health_or_ready():
            self.close_owned_worker()
            raise RuntimeError(
                "ESMFold backend failed health/readiness check after start"
            )
        return backend

    def health_or_ready(self) -> bool:
        if self._state is not AdapterState.STARTED or self._backend is None:
            return False
        if self._healthcheck is None:
            return True
        return bool(self._healthcheck(self._backend))

    def predict_many_or_request(self, request: _RequestT) -> _ResponseT:
        backend = self.start_once()
        if not self.health_or_ready():
            raise RuntimeError(
                "ESMFold backend is not healthy/ready before prediction"
            )
        response = self._predictor(backend, request)
        self._request_count += 1
        return response

    def close_owned_worker(self) -> None:
        if self._state is AdapterState.CLOSED:
            return

        backend = self._backend
        self._backend = None
        try:
            if backend is not None and self._cleanup is not None:
                self._cleanup(backend)
        finally:
            self._state = AdapterState.CLOSED
            self._close_count += 1
            gc.collect()
            if self._empty_cuda_cache_on_close:
                self._empty_cuda_cache()

    @staticmethod
    def _empty_cuda_cache() -> None:
        try:
            import torch
        except Exception:
            return
        try:
            if torch.cuda.is_available():
                torch.cuda.empty_cache()
        except Exception:
            return

    def __enter__(self) -> "RunScopedESMFoldAdapter[_BackendT, _RequestT, _ResponseT]":
        self.start_once()
        return self

    def __exit__(self, exc_type: Any, exc: Any, tb: Any) -> None:
        self.close_owned_worker()
