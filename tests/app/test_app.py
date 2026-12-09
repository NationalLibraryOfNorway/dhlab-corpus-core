import shutil

import pytest
from fastapi.testclient import TestClient

from dhlab_core_api.app import make_app
from dhlab_core_api.config import Config

V1_POST = ["build_corpus", "conc", "conccount", "urncolldist", "urncolldist_urn"]
V1_POST += ["ngram_book", "ngram_periodicals", "ngram_newspapers"]
V2_POST = ["corpus", "concordance", "collocations", "ngram"]


def test_root_points_to_docs(test_client) -> None:
    response = test_client.get("/")
    assert response.status_code == 200
    assert response.json()["docs"] == "/docs"


@pytest.mark.parametrize("path", [f"/{name}" for name in V1_POST] + [f"/v2/{name}" for name in V2_POST])
def test_post_endpoint_is_mounted(test_client, path) -> None:
    """Sending a list where an object is expected is a validation error (422), not a missing route (404)."""
    assert test_client.post(path, json=[]).status_code == 422


def test_openapi_schema_is_generated(test_client) -> None:
    paths = test_client.get("/openapi.json").json()["paths"]
    assert "/totals/{top_words}" in paths
    assert "/v2/totals" in paths


def test_config_is_read_from_env_file(tmp_path, monkeypatch) -> None:
    (tmp_path / ".env").write_text("DATABASE_DIR=/some/where\nMAX_WORKERS=3\nROOT_PATH=/dhlab\n")
    monkeypatch.chdir(tmp_path)
    config = Config()
    assert (str(config.database_dir), config.max_workers, config.root_path) == ("/some/where", 3, "/dhlab")


def test_startup_succeeds_with_test_database(config) -> None:
    with TestClient(make_app(config)) as client:
        assert client.get("/").status_code == 200


def test_startup_fails_without_database_dir(tmp_path) -> None:
    with pytest.raises(FileNotFoundError, match="does not exist"):
        with TestClient(make_app(Config(database_dir=tmp_path / "missing"))):
            pass


def test_startup_names_missing_database_files(tmp_path, database_dir) -> None:
    shutil.copy(database_dir / "urns.db", tmp_path)
    with pytest.raises(FileNotFoundError, match="lacks metadata.db, grand_total.db"):
        with TestClient(make_app(Config(database_dir=tmp_path))):
            pass
