import json
import os
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import urlparse


project = Path(__file__).resolve().parents[1]
workdir = os.environ.get("ADMIN_ACCEPTANCE_SUPABASE_WORKDIR")
if not workdir:
    raise SystemExit("Set ADMIN_ACCEPTANCE_SUPABASE_WORKDIR to the disposable fixture.")
supabase_workdir = Path(workdir).resolve(strict=True)
config = (supabase_workdir / "supabase/config.toml").read_text()
if not re.search(
    r'^project_id\s*=\s*"moliseis_pr54_acceptance"\s*$',
    config,
    re.MULTILINE,
):
    raise SystemExit("Refusing a Supabase project without the acceptance ID.")
status = subprocess.run(
    ["supabase", "--workdir", str(supabase_workdir), "status", "-o", "json"],
    check=False,
    capture_output=True,
    text=True,
)
if status.returncode != 0:
    raise SystemExit("The disposable local Supabase stack is unavailable.")

services = json.loads(status.stdout)
api_url = urlparse(services.get("API_URL", ""))
if (
    api_url.scheme != "http"
    or api_url.hostname not in {"127.0.0.1", "localhost"}
    or api_url.port != 55421
):
    raise SystemExit("Refusing a non-disposable or non-loopback Supabase target.")
environment = os.environ.copy()
environment.update(
    {
        "SUPABASE_URL": api_url.geturl(),
        "SUPABASE_PUBLISHABLE_KEY": services.get(
            "PUBLISHABLE_KEY", services["ANON_KEY"]
        ),
        "SUPABASE_SERVICE_ROLE_KEY": services["SERVICE_ROLE_KEY"],
    }
)
environment["ADMIN_BACKEND_ACCEPTANCE"] = "1"
settlement = "test/acceptance/admin_workspace_backend_settlement_test.dart"
if sys.argv[1:] == ["--settlement"]:
    test_paths = [settlement]
elif not sys.argv[1:]:
    test_paths = ["test/acceptance/admin_backend_credential_test.dart", settlement]
else:
    raise SystemExit("Use --settlement to run only the Workspace settlement cases.")
result = subprocess.run(
    [
        "flutter",
        "test",
        "--no-pub",
        "--concurrency=1",
        *test_paths,
        "--reporter",
        "expanded",
    ],
    cwd=project,
    env=environment,
    check=False,
)
raise SystemExit(result.returncode)
