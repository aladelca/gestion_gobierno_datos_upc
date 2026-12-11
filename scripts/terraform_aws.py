"""Ejecuta Terraform con las credenciales del .env local de AWS Academy."""
import os
from pathlib import Path
import sys


def main():
    root = Path(__file__).resolve().parents[1]
    credentials = {}
    allowed = {"AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN",
               "AWS_REGION", "AWS_DEFAULT_REGION"}
    for raw_line in (root / ".env").read_text().splitlines():
        line = raw_line.strip().removeprefix("export ")
        key, sep, value = line.partition("=")
        key, value = key.strip().upper(), value.strip()
        if sep and key in allowed:
            if len(value) >= 2 and value[0] == value[-1] and value[0] in {"'", '"'}:
                value = value[1:-1]
            if value:
                credentials[key] = value
    required = {"AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY"}
    if credentials.get("AWS_ACCESS_KEY_ID", "").startswith("ASIA"):
        required.add("AWS_SESSION_TOKEN")
    missing = required - credentials.keys()
    if missing:
        sys.exit("Faltan credenciales en .env: " + ", ".join(sorted(missing)))

    env = {k: v for k, v in os.environ.items() if not k.startswith("AWS_")}
    env.update(credentials, AWS_PAGER="", AWS_EC2_METADATA_DISABLED="true")
    os.execvpe("terraform", ["terraform", *sys.argv[1:]], env)


if __name__ == "__main__":
    main()
