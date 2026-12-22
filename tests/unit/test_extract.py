import httpx
import pytest
from bi_etl.extract import ExtractError, SecClient


def client(tmp_path, responses, **kw):
    calls = iter(responses)
    return SecClient("tests", tmp_path, backoff=0, transport=httpx.MockTransport(lambda _: next(calls)), **kw)


def test_retries_transient_errors_then_caches(tmp_path):
    sec = client(tmp_path, [httpx.Response(503), httpx.Response(429), httpx.Response(200, json={"ok": 1})])
    assert sec.company_facts("1") == {"ok": 1}
    assert SecClient("x", tmp_path, offline=True).company_facts("1") == {"ok": 1}


def test_permanent_error_fails_at_once_without_writing_cache(tmp_path):
    with pytest.raises(ExtractError, match="403"):
        client(tmp_path, [httpx.Response(403)]).company_facts("1")
    assert not list(tmp_path.iterdir())


def test_offline_without_cache_is_a_clear_error(tmp_path):
    with pytest.raises(ExtractError, match="not been downloaded"):
        SecClient("x", tmp_path, offline=True).company_facts("1")
