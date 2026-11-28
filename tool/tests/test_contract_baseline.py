#!/usr/bin/env python3
"""Hermetic tests for the live-backend contract harness.

The harness (``tool/contract_baseline.py``) is the foundation of every drift
guard in this package: it redirects the Cognithor DB to a throwaway directory,
reads the real FastAPI route table, and compares it with the routes the typed
services call. If any of that regresses, the downstream Dart guards lose their
source of truth silently.

These tests exercise the harness end to end against a *synthetic* backend and
frontend built in temp directories. They need no Cognithor checkout, no
listening server, no FastAPI install and no credentials: the synthetic app
exposes only the small interface the harness actually consumes
(``create_app``/``openapi``/``routes``).

Run with::

    python3 -m unittest discover -s tool/tests -p 'test_*.py' -v
"""

from __future__ import annotations

import json
import sys
import tempfile
import textwrap
import unittest
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import contract_baseline as cb  # noqa: E402


def _purge_backend_modules() -> None:
    """Drop cached synthetic ``api_service`` modules between tests."""
    for name in list(sys.modules):
        if name == "api_service" or name.startswith("api_service."):
            del sys.modules[name]


def _write_backend(root: Path) -> Path:
    """Create a minimal Cognithor-shaped backend package."""
    package = root / "api_service"
    package.mkdir(parents=True)
    (package / "__init__.py").write_text("", encoding="utf-8")
    (package / "database.py").write_text(
        'from pathlib import Path\nDB_PATH = Path("data/backend.db")\n',
        encoding="utf-8",
    )
    # DB_PATH points at the checkout; the harness must redirect it before the
    # module is imported so no production database is opened.
    (package / "main.py").write_text(
        textwrap.dedent(
            '''
            from pathlib import Path

            DB_PATH = Path("data/production.db")
            LOG_DB_PATH = Path("data/logs.db")


            def ping():
                pass


            def read_notes():
                pass


            def create_agent():
                pass


            class _Route:
                def __init__(self, path, methods, endpoint):
                    self.path = path
                    self.methods = methods
                    self.endpoint = endpoint


            class _App:
                def __init__(self, routes):
                    self.routes = routes

                def openapi(self):
                    return {"paths": {
                        "/ping": {"get": {}},
                        "/agents/{agent_id}/notes": {"get": {}},
                        "/agents": {"post": {}},
                    }}


            def create_app(use_encryption=False):
                return _App([
                    _Route("/ping", {"GET"}, ping),
                    _Route("/agents/{agent_id}/notes", {"GET"}, read_notes),
                    _Route("/agents", {"POST"}, create_agent),
                ])
            '''
        ),
        encoding="utf-8",
    )
    (root / "data").mkdir()
    return root


def _write_frontend(root: Path) -> Path:
    """Create typed services that call a mix of literal and interpolated paths."""
    services = root / "lib" / "services" / "api_service"
    services.mkdir(parents=True)
    (services / "demo_service.dart").write_text(
        textwrap.dedent(
            """
            import 'api_client.dart';

            class DemoService {
              Future<dynamic> ping() => _client.getList('/ping');

              Future<dynamic> notes(String id) =>
                  _client.get('/agents/$id/notes');

              Future<void> create(Map<String, dynamic> body) =>
                  _client.post('/agents', body);
            }
            """
        ),
        encoding="utf-8",
    )
    return root


class ContractBaselineHarnessTest(unittest.TestCase):
    def setUp(self) -> None:
        _purge_backend_modules()
        self._added_paths: list[str] = []

    def tearDown(self) -> None:
        _purge_backend_modules()
        for entry in self._added_paths:
            if entry in sys.path:
                sys.path.remove(entry)

    def _backend(self, temp: str) -> Path:
        root = _write_backend(Path(temp) / "backend")
        self._added_paths.append(str(root))
        return root

    def test_extract_backend_reads_openapi_and_redirects_db(self) -> None:
        with tempfile.TemporaryDirectory(prefix="cb_backend_") as temp:
            backend = self._backend(temp)
            with tempfile.TemporaryDirectory(prefix="cb_db_") as db_dir:
                routes, path_count = cb.extract_backend(backend, Path(db_dir))

        self.assertEqual(path_count, 3)
        self.assertEqual(
            {(r["method"], r["path"]) for r in routes},
            {
                ("GET", "/ping"),
                ("GET", "/agents/{agent_id}/notes"),
                ("POST", "/agents"),
            },
        )
        # Sources come from the real route objects, not from the OpenAPI dict.
        self.assertTrue(all(r["source"].startswith("main.py:") for r in routes))

        # The checkout's DB paths were redirected into the throwaway directory
        # before the app module was imported; no production DB was opened.
        main_module = sys.modules["api_service.main"]
        self.assertEqual(main_module.DB_PATH, Path(db_dir) / "production.db")
        self.assertEqual(main_module.LOG_DB_PATH, Path(db_dir) / "logs.db")
        self.assertFalse((backend / "data" / "production.db").exists())
        self.assertFalse((backend / "data" / "logs.db").exists())

    def test_extract_backend_rejects_a_non_backend_directory(self) -> None:
        with tempfile.TemporaryDirectory(prefix="cb_not_backend_") as temp:
            with tempfile.TemporaryDirectory(prefix="cb_db_") as db_dir:
                with self.assertRaises(SystemExit) as ctx:
                    cb.extract_backend(Path(temp), Path(db_dir))
        self.assertIn("Not a Cognithor backend checkout", str(ctx.exception))

    def test_extract_frontend_normalises_service_routes(self) -> None:
        with tempfile.TemporaryDirectory(prefix="cb_frontend_") as temp:
            root = _write_frontend(Path(temp))
            routes, files = cb.extract_frontend(root)

        self.assertEqual(files, ["lib/services/api_service/demo_service.dart"])
        self.assertEqual(
            {(r["method"], r["path"]) for r in routes},
            {
                ("GET", "/ping"),
                ("GET", "/agents/{}/notes"),
                ("POST", "/agents"),
            },
        )
        self.assertTrue(all(r["service"] == "demo_service.dart" for r in routes))

    def test_build_and_check_roundtrip_then_detect_drift(self) -> None:
        with tempfile.TemporaryDirectory(prefix="cb_build_") as temp:
            temp_root = Path(temp)
            backend = self._backend(temp)
            frontend = _write_frontend(temp_root / "frontend")
            with tempfile.TemporaryDirectory(prefix="cb_db_") as db_dir:
                baseline = cb.build(backend, frontend, Path(db_dir))

            self.assertEqual(baseline["schema_version"], cb.SCHEMA_VERSION)
            self.assertIsNone(baseline["backend"]["commit"])
            self.assertEqual(baseline["backend"]["route_count"], 3)
            self.assertEqual(baseline["frontend"]["route_count"], 3)

            out = temp_root / "baseline.json"
            out.write_text(
                json.dumps(baseline, indent=2, sort_keys=True) + "\n",
                encoding="utf-8",
            )

            with tempfile.TemporaryDirectory(prefix="cb_db_") as db_dir:
                ok = cb.main(
                    [
                        "check",
                        "--backend",
                        str(backend),
                        "--root",
                        str(frontend),
                        "--out",
                        str(out),
                    ]
                )
            self.assertEqual(ok, 0)

            # Drift: drop a backend route from the recorded snapshot. `check`
            # must fail rather than blessing a baseline that no longer matches.
            decoded = json.loads(out.read_text(encoding="utf-8"))
            decoded["backend_routes"] = decoded["backend_routes"][:-1]
            out.write_text(json.dumps(decoded, indent=2, sort_keys=True) + "\n", encoding="utf-8")
            with tempfile.TemporaryDirectory(prefix="cb_db_") as db_dir:
                failed = cb.main(
                    [
                        "check",
                        "--backend",
                        str(backend),
                        "--root",
                        str(frontend),
                        "--out",
                        str(out),
                    ]
                )
            self.assertEqual(failed, 1)

    def test_check_ignores_generated_at_metadata(self) -> None:
        with tempfile.TemporaryDirectory(prefix="cb_metadata_") as temp:
            temp_root = Path(temp)
            backend = self._backend(temp)
            frontend = _write_frontend(temp_root / "frontend")
            with tempfile.TemporaryDirectory(prefix="cb_db_") as db_dir:
                baseline = cb.build(backend, frontend, Path(db_dir))
            out = temp_root / "baseline.json"
            out.write_text(json.dumps(baseline, sort_keys=True) + "\n", encoding="utf-8")

            decoded = json.loads(out.read_text(encoding="utf-8"))
            decoded["generated_at"] = "2000-01-01T00:00:00Z"
            out.write_text(json.dumps(decoded, sort_keys=True) + "\n", encoding="utf-8")

            with tempfile.TemporaryDirectory(prefix="cb_db_") as db_dir:
                result = cb.main(
                    [
                        "check",
                        "--backend",
                        str(backend),
                        "--root",
                        str(frontend),
                        "--out",
                        str(out),
                    ]
                )
            self.assertEqual(result, 0)

    def test_catalog_snapshot_excludes_private_dirs(self) -> None:
        with tempfile.TemporaryDirectory(prefix="cb_catalog_") as temp:
            temp_root = Path(temp)
            backend = self._backend(temp)
            apps = backend / "apps"
            for name in ("agent_mail", "terminal", "_lib", "__pycache__"):
                (apps / name).mkdir(parents=True)
            (apps / "manifest.py").write_text("", encoding="utf-8")

            ids, commit = cb.extract_catalog(backend)
            self.assertEqual(ids, ["agent_mail", "terminal"])
            self.assertIsNone(commit)  # synthetic backend is not a git checkout

            out = temp_root / "catalog.json"
            with redirect_stdout(StringIO()), redirect_stderr(StringIO()):
                result = cb.main(
                    [
                        "catalog",
                        "--backend",
                        str(backend),
                        "--root",
                        str(temp_root),
                        "--out",
                        str(out),
                    ]
                )
            self.assertEqual(result, 0)
            payload = json.loads(out.read_text(encoding="utf-8"))
            self.assertEqual(payload["app_ids"], ["agent_mail", "terminal"])
            self.assertIn("backend_commit", payload)

    def test_scan_frontend_reports_routes_as_json(self) -> None:
        with tempfile.TemporaryDirectory(prefix="cb_scan_") as temp:
            frontend = _write_frontend(Path(temp))
            stdout = StringIO()
            with redirect_stdout(stdout), redirect_stderr(StringIO()):
                result = cb.main(["scan-frontend", "--root", str(frontend)])
            payload = json.loads(stdout.getvalue())

        self.assertEqual(result, 0)
        self.assertEqual(payload["service_files"], ["lib/services/api_service/demo_service.dart"])
        self.assertEqual(len(payload["routes"]), 3)


if __name__ == "__main__":
    unittest.main()
