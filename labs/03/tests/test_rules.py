"""Run with Python, PyYAML and promtool 3.6.0 in PATH."""
import shutil
import subprocess
import tempfile
from pathlib import Path

import yaml


def main():
    root = Path(__file__).resolve().parent
    docs = yaml.safe_load_all((root.parent / "monitor.yaml").read_text(encoding="utf8"))
    spec = next(obj["spec"] for obj in docs if obj["kind"] == "PrometheusRule")
    with tempfile.TemporaryDirectory() as temp:
        (Path(temp) / "rules.yaml").write_text(yaml.safe_dump(spec), encoding="utf8")
        shutil.copy(root / "cases.yaml", temp)
        subprocess.run(["promtool", "check", "rules", "rules.yaml"], cwd=temp, check=True)
        subprocess.run(["promtool", "test", "rules", "cases.yaml"], cwd=temp, check=True)


if __name__ == "__main__":
    main()
