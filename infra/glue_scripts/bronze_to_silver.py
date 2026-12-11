"""Bronze -> silver (Glue Spark).

Lee TODAS las particiones ingest_date=... de bronze/<dataset>/ y reconstruye
silver/<dataset>/ completo en Parquet (overwrite). Es idempotente: ejecutarlo
dos veces con el mismo bronze produce el mismo silver.

Pasos (en este orden):
  1. Nombres de columna a snake_case ASCII (sin tildes ni símbolos; únicos).
  2. Textos recortados (espacios, tabuladores, \\r, NBSP); cadenas vacías -> null.
  3. Filas completamente vacías -> se eliminan.
  4. (Opcional) Reglas de negocio: SQL de --silver_sql_s3_path ejecutado sobre
     una vista con el nombre del dataset. Debe conservar _ingest_date y
     _source_file.
  5. Con primary_keys: filas con clave nula -> cuarentena; duplicados por clave
     -> se conserva la fila con mayor dedupe_order_by (si se declaró) y, a
     igualdad, la más reciente (_ingest_date, _source_file).
     Sin primary_keys: se eliminan filas idénticas.
  6. Columnas de linaje: _ingest_date, _source_file, _processed_at.

Al terminar escribe un reporte de calidad en
s3://<assets>/quality/silver/<dataset>/{latest,<timestamp>}.json
"""
import hashlib
import json
import re
import sys
import unicodedata
from datetime import datetime, timezone
from urllib.parse import urlparse

import boto3
from awsglue.context import GlueContext
from awsglue.job import Job
from awsglue.utils import getResolvedOptions
from pyspark.context import SparkContext
from pyspark.sql import Window
from pyspark.sql import functions as F
from pyspark.sql.utils import AnalysisException

REQUIRED = ["JOB_NAME", "dataset", "source_format", "bronze_bucket", "silver_bucket", "assets_bucket"]
OPTIONAL = {
    "csv_delimiter": ",",
    "encoding": "UTF-8",
    "json_multiline": "false",
    "primary_keys": "",
    "dedupe_order_by": "",
    "partition_by": "",
    "silver_sql_s3_path": "",
}
LINEAGE_COLS = ["_ingest_date", "_source_file"]
META_COLS = LINEAGE_COLS + ["_processed_at"]
EDGE_WHITESPACE = r"^[\s ]+|[\s ]+$"


def resolve_args():
    present = [k for k in OPTIONAL if f"--{k}" in sys.argv]
    args = dict(OPTIONAL)
    args.update(getResolvedOptions(sys.argv, REQUIRED + present))
    # Glue ya registra --JOB_RUN_ID en getResolvedOptions: no se declara aquí
    # (argparse falla con "conflicting option string").
    args["JOB_RUN_ID"] = args.get("JOB_RUN_ID") or ""
    return args


def normalize(name):
    """'Fecha de Emisión' -> 'fecha_de_emision', 'montoUSD' -> 'monto_usd'."""
    ascii_name = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode("ascii")
    ascii_name = re.sub(r"(?<=[a-z0-9])(?=[A-Z])", "_", ascii_name)
    snake = re.sub(r"[^0-9a-zA-Z]+", "_", ascii_name).strip("_").lower()
    if not snake:
        snake = "col"
    if snake[0].isdigit():
        snake = f"c_{snake}"
    return snake


def unique(names):
    result, used = [], set()
    for name in names:
        candidate, i = name, 2
        while candidate in used:
            candidate, i = f"{name}_{i}", i + 1
        used.add(candidate)
        result.append(candidate)
    return result


def split_normalized(value):
    return [normalize(v) for v in value.split(",") if v.strip()]


def read_s3_text(s3, uri):
    parsed = urlparse(uri)
    return s3.get_object(Bucket=parsed.netloc, Key=parsed.path.lstrip("/"))["Body"].read().decode("utf-8")


def read_bronze(spark, args, path):
    fmt = args["source_format"]
    try:
        if fmt == "csv":
            delimiter = "\t" if args["csv_delimiter"] in ("tab", "\\t") else args["csv_delimiter"]
            return (
                spark.read.option("header", "true")
                .option("sep", delimiter)
                .option("encoding", args["encoding"])
                .option("inferSchema", "true")
                .option("multiLine", "true")
                .option("escape", '"')
                .option("mode", "PERMISSIVE")
                .csv(path)
            )
        if fmt == "json":
            return spark.read.option("multiLine", args["json_multiline"].lower() == "true").json(path)
        if fmt == "parquet":
            return spark.read.option("mergeSchema", "true").parquet(path)
    except AnalysisException as err:
        raise RuntimeError(f"No hay datos legibles en {path}. ¿Se ingirió el dataset en bronze? ({err})") from err
    raise ValueError(f"source_format no soportado: {fmt}")


def require_columns(kind, wanted, available):
    missing = [c for c in wanted if c not in available]
    if missing:
        raise ValueError(f"{kind} no encontradas: {missing}. Columnas disponibles: {available}")


def main():
    args = resolve_args()
    sc = SparkContext()
    glue = GlueContext(sc)
    spark = glue.spark_session
    spark.conf.set("spark.sql.sources.partitionOverwriteMode", "static")
    job = Job(glue)
    job.init(args["JOB_NAME"], args)

    s3 = boto3.client("s3")
    dataset = args["dataset"]
    bronze_path = f"s3://{args['bronze_bucket']}/{dataset}/"
    silver_path = f"s3://{args['silver_bucket']}/{dataset}/"
    run_ts = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")

    raw = read_bronze(spark, args, bronze_path)
    raw = raw.withColumn("_source_file", F.input_file_name())
    if "ingest_date" in raw.columns:
        raw = raw.withColumn("_ingest_date", F.to_date(F.col("ingest_date").cast("string"))).drop("ingest_date")
    else:
        raw = raw.withColumn("_ingest_date", F.lit(None).cast("date"))

    # 1. Nombres de columna
    original_cols = [c for c in raw.columns if c not in LINEAGE_COLS]
    clean_cols = unique([normalize(c) for c in original_cols])
    column_mapping = dict(zip(original_cols, clean_cols))
    df = raw.select(*[F.col(f"`{old}`").alias(new) for old, new in column_mapping.items()], *LINEAGE_COLS)

    # 2. Textos: recorte y vacío -> null
    string_cols = {c for c, t in df.dtypes if t == "string" and c in clean_cols}
    df = df.select(
        *[
            F.when(F.regexp_replace(F.col(c), EDGE_WHITESPACE, "") == "", F.lit(None))
            .otherwise(F.regexp_replace(F.col(c), EDGE_WHITESPACE, ""))
            .alias(c)
            if c in string_cols
            else F.col(c)
            for c in df.columns
        ]
    ).cache()
    rows_read = df.count()

    # 3. Filas vacías
    df = df.na.drop(how="all", subset=clean_cols)
    rows_non_empty = df.count()

    # 4. Reglas de negocio (opcional)
    silver_sql_sha256 = None
    if args["silver_sql_s3_path"]:
        sql = read_s3_text(s3, args["silver_sql_s3_path"]).strip().rstrip(";")
        silver_sql_sha256 = hashlib.sha256(sql.encode("utf-8")).hexdigest()
        df.createOrReplaceTempView(dataset)
        df = spark.sql(sql)
        require_columns("El SQL de silver debe conservar las columnas de linaje; columnas", LINEAGE_COLS, df.columns)
        df = df.cache()
    rows_transformed = df.count()
    data_cols = [c for c in df.columns if c not in META_COLS]

    # 5. Claves y duplicados
    primary_keys = split_normalized(args["primary_keys"])
    dedupe_order_by = split_normalized(args["dedupe_order_by"])
    require_columns("primary_keys", primary_keys, data_cols)
    require_columns("dedupe_order_by", dedupe_order_by, data_cols)

    rows_quarantined = 0
    if primary_keys:
        null_key = F.lit(False)
        for key in primary_keys:
            null_key = null_key | F.col(key).isNull()
        rejected = df.filter(null_key)
        rows_quarantined = rejected.count()
        if rows_quarantined:
            rejected.write.mode("overwrite").parquet(f"s3://{args['assets_bucket']}/quarantine/{dataset}/run={run_ts}/")
        order = [F.col(c).desc_nulls_last() for c in dedupe_order_by] + [
            F.col("_ingest_date").desc_nulls_last(),
            F.col("_source_file").desc(),
        ]
        df = (
            df.filter(~null_key)
            .withColumn("_rn", F.row_number().over(Window.partitionBy(*primary_keys).orderBy(*order)))
            .filter(F.col("_rn") == 1)
            .drop("_rn")
        )
    else:
        df = df.dropDuplicates(data_cols)

    # 6. Linaje
    df = df.withColumn("_processed_at", F.current_timestamp()).select(*data_cols, *META_COLS).cache()
    rows_written = df.count()

    partition_by = split_normalized(args["partition_by"])
    require_columns("partition_by", partition_by, data_cols)

    writer = df.write.mode("overwrite").option("compression", "snappy")
    if partition_by:
        writer = writer.partitionBy(*partition_by)
    writer.parquet(silver_path)

    # Reporte de calidad
    null_counts = (
        df.select([F.sum(F.col(c).isNull().cast("int")).alias(c) for c in data_cols]).first().asDict()
        if rows_written
        else {c: 0 for c in data_cols}
    )
    types = dict(df.dtypes)
    report = {
        "dataset": dataset,
        "layer": "silver",
        "job_run_id": args["JOB_RUN_ID"],
        "generated_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "source": bronze_path,
        "target": silver_path,
        "source_format": args["source_format"],
        "silver_sql": args["silver_sql_s3_path"] or None,
        "silver_sql_sha256": silver_sql_sha256,
        "rows_read": rows_read,
        "rows_empty_dropped": rows_read - rows_non_empty,
        "rows_after_transform": rows_transformed,
        "rows_quarantined_null_key": rows_quarantined,
        "duplicates_removed": rows_transformed - rows_quarantined - rows_written,
        "rows_written": rows_written,
        "primary_keys": primary_keys,
        "dedupe_order_by": dedupe_order_by,
        "partition_by": partition_by,
        "column_mapping": column_mapping,
        "columns": [
            {
                "name": c,
                "type": types[c],
                "nulls": int(null_counts[c] or 0),
                "null_pct": round(100.0 * (null_counts[c] or 0) / rows_written, 2) if rows_written else 0.0,
            }
            for c in data_cols
        ],
    }
    body = json.dumps(report, indent=2, ensure_ascii=False).encode("utf-8")
    for name in (run_ts, "latest"):
        s3.put_object(
            Bucket=args["assets_bucket"],
            Key=f"quality/silver/{dataset}/{name}.json",
            Body=body,
            ContentType="application/json",
        )
    print(json.dumps({k: v for k, v in report.items() if k != "columns"}, ensure_ascii=False))

    job.commit()


if __name__ == "__main__":
    main()
