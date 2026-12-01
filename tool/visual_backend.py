#!/usr/bin/env python3
"""Boot a REAL Cognithor backend with throwaway DBs + fixture data for visual checks.

No production data is touched: every pinned DB path is redirected to a temp
dir before the app is imported (same technique as contract_baseline.py).
Prints a READY line and the onboarding passkey for the frontend to paste.

Usage:
  python3 tool/visual_backend.py [--backend DIR] [--port 4464] [--host 127.0.0.1]
                                 [--data-dir DIR] [--no-seed]
"""

from __future__ import annotations

import argparse
import base64
import json
import sys
import tempfile
from pathlib import Path

DB_MODULES = (
    "api_service.database",
    "api_service.main",
    "cli_service.server",
    "endpoint.database",
    "log_service.database",
    "sim_agent_service.simulator",
)


def redirect_db_paths(backend: Path, temp_dir: Path) -> None:
    sys.path.insert(0, str(backend))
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


def seed(temp_dir: Path, config_mgr):
    """Create one agent with a note + diary entry. Best-effort per step."""
    from secure_db_service.service import SecureDbService

    svc = SecureDbService(db_path=temp_dir / "cognithor.db", use_encryption=False)
    report = {}
    try:
        from agents_service.database import AgentManager

        agents = AgentManager(svc)
        rec = agents.create_agent(name="visual-probe", model_ref="visual::mock")
        report["agent_id"] = rec.agent_id if hasattr(rec, "agent_id") else str(rec)
    except Exception as exc:  # noqa: BLE001
        report["agent_error"] = f"{type(exc).__name__}: {exc}"
        return report
    agent_id = report["agent_id"]
    try:
        from core.notes.notes_handler import NotesManager

        notes = NotesManager(svc)
        report["note_id"] = notes.create_note(
            agent_id, title="visual seed", content="Seeded for visual checks."
        )
    except Exception as exc:  # noqa: BLE001
        report["note_error"] = f"{type(exc).__name__}: {exc}"
    try:
        from core.diary.diary_service import DiaryService

        diary = DiaryService(svc)
        diary.append_diary(agent_id, "Seeded for visual checks.")
        report["diary"] = True
    except Exception as exc:  # noqa: BLE001
        report["diary_error"] = f"{type(exc).__name__}: {exc}"
    return report


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--backend", default="/home/tomi/Cognithor")
    ap.add_argument("--port", type=int, default=4464)
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--data-dir", default=None)
    ap.add_argument("--no-seed", action="store_true")
    args = ap.parse_args(argv)

    backend = Path(args.backend)
    if not (backend / "api_service" / "main.py").is_file():
        print(f"Not a Cognithor backend checkout: {backend}", file=sys.stderr)
        return 2

    tmp = Path(args.data_dir) if args.data_dir else Path(
        tempfile.mkdtemp(prefix="cognithor_visual_db_")
    )
    tmp.mkdir(parents=True, exist_ok=True)

    redirect_db_paths(backend, tmp)

    from log_service import LogDatabase, LogService
    from endpoint import Tracker
    from api_service.database import ApiConfigManager

    log_db = LogDatabase(db_path=tmp / "cognithor_logs.db", use_encryption=False)
    log_svc = LogService(database=log_db)
    Tracker(db_path=tmp / "cognithor.db", use_encryption=False, log_service=log_svc)
    config_mgr = ApiConfigManager(
        db_path=tmp / "cognithor.db", use_encryption=False, key_name="db_key"
    )
    bootstrap_pw = getattr(config_mgr, "_bootstrap_admin_password", None)
    if not bootstrap_pw:
        print("No bootstrap admin password; is this a fresh DB?", file=sys.stderr)
        return 2
    config_mgr.set_config("api_host", args.host)
    config_mgr.set_config("api_port", str(args.port))

    seed_report: dict = {}
    if not args.no_seed:
        seed_report = seed(tmp, config_mgr)

    import api_service.main as app_module

    app = app_module.create_app(use_encryption=False)

    passkey = base64.urlsafe_b64encode(
        json.dumps(
            {
                "host": args.host,
                "port": args.port,
                "username": "admin",
                "password": bootstrap_pw,
                "encryption_available": False,
            },
            separators=(",", ":"),
        ).encode()
    ).decode()

    print(f"READY host={args.host} port={args.port} data={tmp}", flush=True)
    print(f"SEED {json.dumps(seed_report)}", flush=True)
    print(f"PASSKEY {passkey}", flush=True)

    import uvicorn

    uvicorn.run(app, host=args.host, port=args.port, log_level="warning")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
