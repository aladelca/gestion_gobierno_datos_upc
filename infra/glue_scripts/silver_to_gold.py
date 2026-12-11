"""Silver -> gold (Glue Spark SQL).

Registra cada dataset de --input_datasets como vista temporal con su propio
nombre (leída de s3://<silver>/<dataset>/), ejecuta el SQL de --sql_s3_path y
escribe el resultado en s3://<gold>/<table_name>/ (Parquet, overwrite).

En el SQL, referencia los datasets por su nombre:  SELECT ... FROM ventas v
JOIN clientes c ON ...  Las columnas son las de silver (snake_case).

Al terminar escribe un reporte de calidad en
s3://<assets>/quality/gold/<table_name>/{latest,<timestamp>}.json
"""
import hashlib
import json
import sys
from datetime import datetime, timezone
from urllib.parse import urlparse

import boto3
from awsglue.context import GlueContext
from awsglue.job import Job
from awsglue.utils import getResolvedOptions
from pyspark.context import SparkContext
from pyspark.sql import functions as F
from pyspark.sql.utils import AnalysisException

REQUIRED = ["JOB_NAME", "table_name", "sql_s3_path", "input_datasets", "silver_bucket", "gold_bucket", "assets_bucket"]
OPTIONAL = {"partition_by": ""}


def resolve_args():
    present = [k for k in OPTIONAL if f"--{k}" in sys.argv]
    args = dict(OPTIONAL)
    args.update(getResolvedOptions(sys.argv, REQUIRED + present))
    # Glue ya registra --JOB_RUN_ID en getResolvedOptions: no se declara aquí
    # (argparse falla con "conflicting option string").
    args["JOB_RUN_ID"] = args.get("JOB_RUN_ID") or ""
    return args


def read_s3_text(s3, uri):
    parsed = urlparse(uri)
    return s3.get_object(Bucket=parsed.netloc, Key=parsed.path.lstrip("/"))["Body"].read().decode("utf-8")


def main():
    args = resolve_args()
    sc = SparkContext()
    glue = GlueContext(sc)
    spark = glue.spark_session
    spark.conf.set("spark.sql.sources.partitionOverwriteMode", "static")
    job = Job(glue)
    job.init(args["JOB_NAME"], args)

    s3 = boto3.client("s3")
    table = args["table_name"]
    gold_path = f"s3://{args['gold_bucket']}/{table}/"
    run_ts = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")

    inputs = [d.strip() for d in args["input_datasets"].split(",") if d.strip()]
    input_rows = {}
    for dataset in inputs:
        path = f"s3://{args['silver_bucket']}/{dataset}/"
        try:
            frame = spark.read.parquet(path)
        except AnalysisException as err:
            raise RuntimeError(f"Silver de '{dataset}' no existe en {path}: ejecuta primero su job bronze-to-silver.") from err
        frame.createOrReplaceTempView(dataset)
        input_rows[dataset] = frame.count()

    sql = read_s3_text(s3, args["sql_s3_path"]).strip().rstrip(";")
    df = spark.sql(sql).withColumn("_generated_at", F.current_timestamp()).cache()
    rows_written = df.count()
    if rows_written == 0:
        print(f"[aviso] la consulta de {table} no devolvió filas")

    partition_by = [p.strip() for p in args["partition_by"].split(",") if p.strip()]
    missing = [p for p in partition_by if p not in df.columns]
    if missing:
        raise ValueError(f"partition_by no está en el resultado del SQL: {missing}. Columnas: {df.columns}")

    writer = df.write.mode("overwrite").option("compression", "snappy")
    if partition_by:
        writer = writer.partitionBy(*partition_by)
    writer.parquet(gold_path)

    data_cols = [c for c in df.columns if c != "_generated_at"]
    null_counts = (
        df.select([F.sum(F.col(f"`{c}`").isNull().cast("int")).alias(c) for c in data_cols]).first().asDict()
        if rows_written
        else {c: 0 for c in data_cols}
    )
    types = dict(df.dtypes)
    report = {
        "table": table,
        "layer": "gold",
        "job_run_id": args["JOB_RUN_ID"],
        "generated_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "target": gold_path,
        "inputs": input_rows,
        "sql_sha256": hashlib.sha256(sql.encode("utf-8")).hexdigest(),
        "rows_written": rows_written,
        "partition_by": partition_by,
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
            Key=f"quality/gold/{table}/{name}.json",
            Body=body,
            ContentType="application/json",
        )
    print(json.dumps({k: v for k, v in report.items() if k != "columns"}, ensure_ascii=False))

    job.commit()


if __name__ == "__main__":
    main()
