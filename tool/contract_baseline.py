#!/usr/bin/env python3
"""Generate / verify the versioned Cognithorin <-> Cognithor route baseline.

This is the live-backend contract harness. It never needs a production backend,
real credentials, or a listening port:

  * It imports the real Cognithor FastAPI app with every DB path redirected to a
    throwaway directory, so no production database is opened.
  * It reads ``app.openapi()`` / ``app.routes`` for the authoritative route
    table (the route source of truth), recording the backend git commit.
  * It scans the frontend's typed services for the routes they actually call.

The generated JSON is committed as ``test/fixtures/openapi_baseline.json`` and
consumed by ``test/contracts/openapi_route_coverage_test.dart``. When a live
backend checkout is not available (notably in CI), the committed baseline is
the versioned snapshot; drift is still caught because any frontend route that
is not in the baseline fails the contract test.

Usage:
  python3 tool/contract_baseline.py generate --backend DIR
  python3 tool/contract_baseline.py check    --backend DIR
  python3 tool/contract_baseline.py catalog  --backend DIR  # plugin-id snapshot
  python3 tool/contract_baseline.py scan-frontend           # frontend only

The ``catalog`` command records the backend's plugin ids so the no-app-ID guard
can prove its fixture covers every plugin, without needing a live backend.

``check`` regenerates in memory and fails (exit 1) if the result differs from
the committed baseline -- use it locally after bumping the backend to make the
drift explicit before committing a new baseline.
"""

from __future__ import annotations

import argparse
import datetime as _dt
import inspect
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

SCHEMA_VERSION = 1
BASELINE_REL = Path("test/fixtures/openapi_baseline.json")
CATALOG_REL = Path("test/fixtures/backend_app_ids.json")
FRONTEND_SERVICE_GLOB = "lib/services/api_service/*_service.dart"

# ApiClient verbs -> HTTP methods. getList and postRaw are ApiClient helpers,
# not HTTP methods of their own.
VERB_METHODS = {
    "get": "GET",
    "getList": "GET",
    "post": "POST",
    "postRaw": "POST",
    "put": "PUT",
    "delete": "DELETE",
    "patch": "PATCH",
}

# Every module that pins DB_PATH. Redirecting all of them before importing
# api_service.main guarantees the app never touches the production data dir.
DB_MODULES = (
    "api_service.database",
    "api_service.main",
    "cli_service.server",
    "endpoint.database",
    "log_service.database",
    "sim_agent_service.simulator",
)

PATH_LITERAL = re.compile(r"""['"](/[A-Za-z0-9_$/{}.?=&%\-]+)['"]""")
VERB_CALL = re.compile(
    r"_client\s*\.\s*(getList|postRaw|get|post|put|delete|patch)\s*\(\s*"
    r"(?:['\"](?P<literal>/[^'\"]+)['\"]|(?P<var>[A-Za-z_]\w*))"
)
VAR_ASSIGN = re.compile(r"(?:(?:final|var)\s+)?(?P<var>[A-Za-z_]\w*)\s*=\s*(?P<expr>[^;]+);")


def _normalise(path: str) -> str:
    """Collapse any path-parameter spelling to a single ``{}`` wildcard."""
    out: list[str] = []
    for segment in path.strip("/").split("/"):
        if segment.startswith("{") and segment.endswith("}"):
            out.append("{}")
        elif segment.startswith("$"):
            out.append("{}")
        elif seg_has_interpolation(segment):
            out.append("{}")
        else:
            out.append(segment)
    return "/" + "/".join(out)


def seg_has_interpolation(segment: str) -> bool:
    return "${" in segment or ("$" in segment and not segment.startswith("$"))


def _git_commit(backend: Path) -> str | None:
    try:
        result = subprocess.run(
            ["git", "-C", str(backend), "rev-parse", "HEAD"],
            capture_output=True,
            text=True,
            check=True,
        )
        return result.stdout.strip() or None
    except (OSError, subprocess.CalledProcessError):
        return None


def extract_catalog(backend: Path) -> tuple[list[str], str | None]:
    """List plugin ids from a Cognithor checkout's apps/ directory.

    This is a pure directory read: no app import, database or port is needed,
    so it is safe to run from a developer machine. Directory names are the
    backend's plugin ids (CAPABILITY_PLUGIN_API.md §16). Private helper dirs
    (``_lib``) and ``__pycache__`` are not plugins.
    """
    backend = backend.resolve()
    apps = backend / "apps"
    if not apps.is_dir():
        raise SystemExit(f"Not a Cognithor backend checkout: {backend}")
    ids = sorted(
        path.name
        for path in apps.iterdir()
        if path.is_dir()
        and not path.name.startswith("_")
        and path.name != "__pycache__"
    )
    if not ids:
        raise SystemExit(f"No plugin directories found in {apps}")
    return ids, _git_commit(backend)


def build_catalog(backend: Path) -> dict:
    """The versioned catalog snapshot consumed by the no-app-ID guard tests."""
    ids, commit = extract_catalog(backend)
    return {
        "_comment": [
            "Versioned snapshot of the Cognithor backend plugin/app catalog.",
            "Generated by `python3 tool/contract_baseline.py catalog --backend DIR`.",
            "The no-app-ID guard fixture (app_ids.json) must cover every id here.",
            "test/contracts/no_app_id_guard_test.dart fails loudly when it does not.",
        ],
        "backend_commit": commit,
        "app_ids": ids,
    }


def _iter_api_routes(routes):
    """Yield APIRoutes, descending into FastAPI's lazy included routers."""
    for route in routes:
        if hasattr(route, "original_router"):
            yield from _iter_api_routes(route.original_router.routes)
            continue
        if hasattr(route, "routes") and not hasattr(route, "endpoint"):
            yield from _iter_api_routes(route.routes)
            continue
        if hasattr(route, "endpoint"):
            yield route


def _source_of(route) -> str:
    endpoint = getattr(route, "endpoint", None)
    if endpoint is None:
        return ""
    try:
        _, line = inspect.getsourcelines(endpoint)
        file = inspect.getsourcefile(endpoint) or ""
        return f"{Path(file).name}:{line}" if file else str(line)
    except (OSError, TypeError):
        return getattr(endpoint, "__name__", "")


def extract_backend(backend: Path, temp_dir: Path) -> tuple[list[dict], int]:
    """Import the real FastAPI app against a temp DB and enumerate routes."""
    backend = backend.resolve()
    if not (backend / "api_service" / "main.py").is_file():
        raise SystemExit(f"Not a Cognithor backend checkout: {backend}")

    sys.path.insert(0, str(backend))

    # Redirect all pinned DB paths to a throwaway directory *before* the app
    # module is imported. No data/ directory in the real checkout is touched.
    for name in DB_MODULES:
        try:
            module = __import__(name, fromlist=["*"])
        except ImportError:
            continue
        for attr in ("DB_PATH", "DB_DIR", "LOG_DB_PATH"):
            if hasattr(module, attr):
                value = getattr(module, attr)
                temp_value = (
                    temp_dir / value.name
                    if isinstance(value, Path)
                    else temp_dir / "cognithor.db"
                )
                setattr(module, attr, temp_value)
        if hasattr(module, "DB_NAME"):
            module.DB_NAME = "cognithor.db"

    import api_service.main as app_module  # noqa: E402

    app = app_module.create_app(use_encryption=False)
    spec = app.openapi()

    # Map (METHOD, path) -> source line from the actual route objects.
    sources: dict[tuple[str, str], str] = {}
    for route in _iter_api_routes(app.routes):
        path = getattr(route, "path", None)
        if not path:
            continue
        source = _source_of(route)
        for method in getattr(route, "methods", None) or set():
            sources[(method, path)] = source

    routes: list[dict] = []
    for path, operations in spec.get("paths", {}).items():
        for method in operations:
            if method not in {"get", "post", "put", "delete", "patch"}:
                continue
            upper = method.upper()
            routes.append(
                {
                    "method": upper,
                    "path": path,
                    "match": _normalise(path),
                    "source": sources.get((upper, path), ""),
                }
            )
    routes.sort(key=lambda r: (r["path"], r["method"]))
    return routes, len(spec.get("paths", {}))


def extract_frontend(root: Path) -> tuple[list[dict], list[str]]:
    """Scan typed service sources for the routes they call."""
    routes: list[dict] = []
    seen: set[tuple[str, str]] = set()
    files = sorted(root.glob(FRONTEND_SERVICE_GLOB))

    for file in files:
        text = file.read_text(encoding="utf-8")

        # Resolve local variables that hold a path literal or a ternary of
        # literals (e.g. `final path = all ? '/apps/all' : '/apps';`).
        var_paths: dict[str, list[str]] = {}
        for match in VAR_ASSIGN.finditer(text):
            literals = PATH_LITERAL.findall(match.group("expr"))
            if literals:
                var_paths.setdefault(match.group("var"), []).extend(literals)

        for match in VERB_CALL.finditer(text):
            method = VERB_METHODS[match.group(1)]
            literal = match.group("literal")
            if literal is not None:
                candidates = [literal]
            else:
                candidates = var_paths.get(match.group("var"), [])
            for candidate in candidates:
                normalised = _normalise(candidate)
                key = (method, normalised)
                if key in seen:
                    continue
                seen.add(key)
                routes.append(
                    {
                        "method": method,
                        "path": normalised,
                        "service": file.name,
                    }
                )
    routes.sort(key=lambda r: (r["path"], r["method"]))
    return routes, [f.relative_to(root).as_posix() for f in files]


def build(backend: Path | None, root: Path, temp_dir: Path) -> dict:
    frontend_routes, service_files = extract_frontend(root)
    backend_routes: list[dict] = []
    path_count = 0
    commit = None
    if backend is not None:
        backend_routes, path_count = extract_backend(backend, temp_dir)
        commit = _git_commit(backend)

    return {
        "schema_version": SCHEMA_VERSION,
        "generated_at": _dt.datetime.now(_dt.timezone.utc)
        .replace(microsecond=0)
        .isoformat()
        .replace("+00:00", "Z"),
        "generator": "tool/contract_baseline.py",
        "backend": {
            "commit": commit,
            "openapi_path_count": path_count,
            "route_count": len(backend_routes),
        },
        "frontend": {
            "service_files": service_files,
            "route_count": len(frontend_routes),
        },
        "backend_routes": backend_routes,
        "frontend_routes": frontend_routes,
    }


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("generate", "check"):
        p = sub.add_parser(name)
        p.add_argument("--backend", required=True, help="Cognithor backend checkout")
        p.add_argument("--root", default=".", help="frontend package root")
        p.add_argument("--out", default=None, help="baseline output path")
    p = sub.add_parser("catalog")
    p.add_argument("--backend", required=True, help="Cognithor backend checkout")
    p.add_argument("--root", default=".", help="frontend package root")
    p.add_argument("--out", default=None, help="catalog snapshot output path")
    p = sub.add_parser("scan-frontend")
    p.add_argument("--root", default=".", help="frontend package root")

    args = parser.parse_args(argv)
    root = Path(args.root).resolve()
    baseline_path = (
        Path(args.out).resolve()
        if getattr(args, "out", None)
        else root / BASELINE_REL
    )

    if args.command == "scan-frontend":
        routes, files = extract_frontend(root)
        print(json.dumps({"service_files": files, "routes": routes}, indent=2))
        return 0

    if args.command == "catalog":
        snapshot = build_catalog(Path(args.backend))
        catalog_path = (
            Path(args.out).resolve()
            if getattr(args, "out", None)
            else root / CATALOG_REL
        )
        catalog_path.parent.mkdir(parents=True, exist_ok=True)
        catalog_path.write_text(
            json.dumps(snapshot, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        print(f"Wrote {catalog_path}")
        print(f"  backend commit : {snapshot['backend_commit']}")
        print(f"  plugin ids     : {len(snapshot['app_ids'])}")
        return 0

    backend = Path(args.backend)
    with tempfile.TemporaryDirectory(prefix="cognithor_contract_db_") as tmp:
        baseline = build(backend, root, Path(tmp))

    serialised = json.dumps(baseline, indent=2, sort_keys=True) + "\n"

    if args.command == "generate":
        baseline_path.parent.mkdir(parents=True, exist_ok=True)
        baseline_path.write_text(serialised, encoding="utf-8")
        print(f"Wrote {baseline_path}")
        print(
            f"  backend commit : {baseline['backend']['commit']}\n"
            f"  backend routes : {baseline['backend']['route_count']}\n"
            f"  frontend routes: {baseline['frontend']['route_count']}"
        )
        return 0

    # check
    if not baseline_path.is_file():
        print(f"FAIL: missing baseline {baseline_path}", file=sys.stderr)
        return 1
    current = baseline_path.read_text(encoding="utf-8")

    def stable(value: dict) -> dict:
        # generated_at is metadata, not contract shape; it changes on every
        # generation and must not make a fresh run look like drift.
        result = dict(value)
        result.pop("generated_at", None)
        return result

    if stable(json.loads(current)) != stable(baseline):
        print(
            f"FAIL: {baseline_path} is stale. "
            "Regenerate with `contract_baseline.py generate --backend DIR`.",
            file=sys.stderr,
        )
        return 1
    print(f"OK: {baseline_path} matches the live backend route table.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
