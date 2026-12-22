"""Runtime settings, all overridable through environment variables."""
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def _load_dotenv(path: Path) -> None:
    if path.exists():
        for line in path.read_text().splitlines():
            key, sep, value = line.partition("=")
            if sep and not key.lstrip().startswith("#"):
                os.environ.setdefault(key.strip(), value.strip().strip('"'))


_load_dotenv(ROOT / ".env")

DATABASE_URL = os.getenv("DATABASE_URL", "postgresql://bi:bi@localhost:5432/bi_platform")
RAW_DIR = Path(os.getenv("RAW_DIR", ROOT / "data" / "raw"))
# Five years of analysis need earlier years as the base for growth rates.
START_FISCAL_YEAR = int(os.getenv("START_FISCAL_YEAR", "2020"))


def sec_user_agent() -> str:
    """SEC's fair-access policy asks automated clients to identify themselves."""
    value = os.getenv("SEC_USER_AGENT", "").strip()
    if not value:
        raise SystemExit(
            "SEC_USER_AGENT is not set. SEC asks automated clients to declare who they are; "
            "set it in .env (see .env.example and https://www.sec.gov/os/accessing-edgar-data)."
        )
    return value
