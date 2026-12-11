"""Ingesta URL -> bronze (Glue Python shell).

Descarga el archivo de --source_url y lo guarda SIN MODIFICAR en
s3://<bronze>/<dataset>/ingest_date=YYYY-MM-DD/<archivo>.

- Bronze es inmutable: si ya existe un objeto idéntico (mismo sha256) no se
  vuelve a subir; si existe uno distinto con el mismo nombre, se añade la hora
  al nombre en vez de sobrescribir.
- Si la fuente es un .zip, se suben los archivos del formato declarado que
  contenga (Spark no lee zip).
- El linaje queda en los metadatos del objeto: source-url, sha256, ingested-at.
"""
import hashlib
import os
import re
import sys
import tempfile
import unicodedata
import urllib.parse
import urllib.request
import zipfile
from datetime import datetime, timezone

import boto3
from awsglue.utils import getResolvedOptions
from botocore.exceptions import ClientError

REQUIRED = ["dataset", "source_url", "source_format", "bronze_bucket"]
OPTIONAL = ["ingest_date"]

EXTENSIONS = {
    "csv": (".csv", ".tsv", ".txt", ".csv.gz", ".tsv.gz", ".txt.gz"),
    "json": (".json", ".jsonl", ".ndjson", ".json.gz", ".jsonl.gz", ".ndjson.gz"),
    "parquet": (".parquet",),
}

s3 = boto3.client("s3")


def resolve_args():
    present = [k for k in OPTIONAL if f"--{k}" in sys.argv]
    return getResolvedOptions(sys.argv, REQUIRED + present)


def safe_name(name):
    ascii_name = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode("ascii")
    return re.sub(r"[^A-Za-z0-9._-]+", "_", ascii_name).strip("_") or "data"


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download(url, dest):
    request = urllib.request.Request(url, headers={"User-Agent": "medallion-ingest/1.0"})
    with urllib.request.urlopen(request, timeout=300) as response, open(dest, "wb") as out:
        content_type = response.headers.get("Content-Type", "")
        size = 0
        while True:
            chunk = response.read(1 << 20)
            if not chunk:
                break
            out.write(chunk)
            size += len(chunk)
    if size == 0:
        raise RuntimeError(f"La URL devolvió un archivo vacío: {url}")
    if "text/html" in content_type.lower():
        raise RuntimeError(
            f"La URL devolvió una página HTML, no un archivo de datos ({url}). "
            "Usa el enlace de descarga directa del archivo."
        )
    return size


def put_immutable(local_path, bucket, key, metadata, now):
    """Sube a bronze sin sobrescribir nunca un objeto existente."""
    digest = metadata["sha256"]
    try:
        head = s3.head_object(Bucket=bucket, Key=key)
        if head.get("Metadata", {}).get("sha256") == digest:
            print(f"[skip] s3://{bucket}/{key} ya existe con el mismo contenido (sha256={digest[:12]}…)")
            return key
        stem, dot, ext = key.rpartition("/")[2].partition(".")
        prefix = key.rpartition("/")[0]
        key = f"{prefix}/{stem}_{now.strftime('%H%M%S')}{dot}{ext}"
    except ClientError as err:
        if err.response["Error"]["Code"] not in ("404", "NoSuchKey", "NotFound"):
            raise
    s3.upload_file(local_path, bucket, key, ExtraArgs={"Metadata": metadata})
    print(f"[ok] s3://{bucket}/{key} ({os.path.getsize(local_path)} bytes, sha256={digest[:12]}…)")
    return key


def main():
    args = resolve_args()
    now = datetime.now(timezone.utc)
    dataset, fmt, bucket, url = args["dataset"], args["source_format"], args["bronze_bucket"], args["source_url"]
    ingest_date = args.get("ingest_date") or now.strftime("%Y-%m-%d")
    prefix = f"{dataset}/ingest_date={ingest_date}"

    url_name = os.path.basename(urllib.parse.urlparse(url).path) or f"{dataset}.{fmt}"
    if "." not in url_name:
        url_name = f"{url_name}.{fmt}"
    url_name = safe_name(url_name)

    base_meta = {
        # Los metadatos de S3 deben ser ASCII y caber en 2 KB.
        "source-url": urllib.parse.quote(url, safe=":/?&=%#+,;@")[:1500],
        "ingested-at": now.isoformat(timespec="seconds"),
        "ingested-by": "glue-ingest-job",
    }

    with tempfile.TemporaryDirectory() as tmp:
        downloaded = os.path.join(tmp, url_name)
        size = download(url, downloaded)
        print(f"Descargados {size} bytes de {url}")

        if url_name.lower().endswith(".zip"):
            uploaded = 0
            with zipfile.ZipFile(downloaded) as archive:
                for member in archive.infolist():
                    member_name = os.path.basename(member.filename)
                    if member.is_dir() or not member_name.lower().endswith(EXTENSIONS[fmt]):
                        continue
                    extracted = archive.extract(member, os.path.join(tmp, "unzipped"))
                    meta = dict(base_meta, sha256=sha256_of(extracted), **{"zip-member": safe_name(member_name)})
                    put_immutable(extracted, bucket, f"{prefix}/{safe_name(member_name)}", meta, now)
                    uploaded += 1
            if uploaded == 0:
                raise RuntimeError(f"El zip no contiene archivos {fmt} ({', '.join(EXTENSIONS[fmt])}).")
            return

        if not url_name.lower().endswith(EXTENSIONS[fmt]):
            print(f"[aviso] la extensión de {url_name} no coincide con el formato declarado ({fmt}).")
        meta = dict(base_meta, sha256=sha256_of(downloaded))
        put_immutable(downloaded, bucket, f"{prefix}/{url_name}", meta, now)


if __name__ == "__main__":
    main()
