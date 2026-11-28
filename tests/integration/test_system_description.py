"""system.yaml must match the code: services, environment variables, ports, folders and cross-seam calls."""
import re
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]
SYSTEM = yaml.safe_load((ROOT / "system.yaml").read_text(encoding="utf-8"))
ENV_READ = re.compile(r'os\.environ(?:\.get)?[\[(]"([A-Z][A-Z0-9_]*)"')


def env_read_by(service_path):
    names = set()
    for source in (ROOT / service_path).rglob("*.py"):
        if "tests" not in source.parts:
            names.update(ENV_READ.findall(source.read_text(encoding="utf-8")))
    return names


def test_services_match_docker_compose():
    compose = yaml.safe_load((ROOT / "docker-compose.yml").read_text(encoding="utf-8"))
    assert set(SYSTEM["services"]) <= set(compose["services"])


def test_every_environment_variable_read_by_the_code_is_documented_and_nothing_else():
    for name, service in SYSTEM["services"].items():
        assert set(service["env"]) == env_read_by(service["path"]), name


def test_folders_and_default_port_exist_in_the_repository():
    for service in SYSTEM["services"].values():
        for key in ("path", "openapi", "migrations"):
            assert (ROOT / service[key]).exists(), service[key]
        dockerfile = (ROOT / service["path"] / "Dockerfile").read_text(encoding="utf-8")
        assert f"PORT={service['port_default']}" in dockerfile


def test_calls_name_endpoints_that_exist_in_the_called_services_openapi():
    for service in SYSTEM["services"].values():
        for call in service.get("calls", []):
            called = SYSTEM["services"][call["service"]]
            spec = yaml.safe_load((ROOT / called["openapi"]).read_text(encoding="utf-8"))
            for endpoint in call["endpoints"]:
                method, path = endpoint.split(" ", 1)
                assert method.lower() in spec["paths"].get(path, {}), endpoint
            assert call["url_env"] in service["env"]
            assert float(service["env"]["BOOKINGS_TIMEOUT_S"]["default"]) == call["timeout_s"]
