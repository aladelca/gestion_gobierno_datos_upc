# ---------------------------------------------------------------------------
# Ingesta URL -> bronze (Python shell: barato, sin Spark)
# ---------------------------------------------------------------------------

resource "aws_glue_job" "ingest" {
  for_each = local.url_datasets

  name         = "${var.project}-${each.key}-ingest"
  description  = "Descarga ${each.value.source_url} y la guarda sin modificar en bronze/${each.key}/"
  role_arn     = local.glue_role_arn
  max_capacity = 0.0625
  timeout      = 15

  command {
    name            = "pythonshell"
    python_version  = "3.9"
    script_location = "s3://${local.bucket_names.assets}/${aws_s3_object.glue_scripts["ingest_url_to_bronze.py"].key}"
  }

  default_arguments = {
    "--dataset"       = each.key
    "--source_url"    = each.value.source_url
    "--source_format" = each.value.format
    "--bronze_bucket" = local.bucket_names.bronze
  }

  execution_property {
    max_concurrent_runs = 1
  }

  tags = {
    Dataset            = each.key
    Layer              = "bronze"
    DataClassification = each.value.classification
    Owner              = coalesce(each.value.owner, var.owner)
  }
}

# ---------------------------------------------------------------------------
# Bronze -> silver (Spark)
# ---------------------------------------------------------------------------

resource "aws_glue_job" "bronze_to_silver" {
  for_each = var.datasets

  name              = "${var.project}-${each.key}-bronze-to-silver"
  description       = "Limpia, tipa y deduplica bronze/${each.key}/ y lo escribe en silver/${each.key}/ (Parquet)"
  role_arn          = local.glue_role_arn
  glue_version      = var.glue_version
  worker_type       = var.glue_worker_type
  number_of_workers = var.glue_number_of_workers
  timeout           = var.glue_timeout_minutes

  command {
    name            = "glueetl"
    python_version  = "3"
    script_location = "s3://${local.bucket_names.assets}/${aws_s3_object.glue_scripts["bronze_to_silver.py"].key}"
  }

  default_arguments = merge(
    local.spark_common_args,
    {
      "--dataset"        = each.key
      "--source_format"  = each.value.format
      "--csv_delimiter"  = each.value.csv_delimiter
      "--encoding"       = each.value.encoding
      "--json_multiline" = tostring(each.value.json_multiline)
      "--bronze_bucket"  = local.bucket_names.bronze
      "--silver_bucket"  = local.bucket_names.silver
    },
    length(each.value.primary_keys) > 0 ? { "--primary_keys" = join(",", each.value.primary_keys) } : {},
    length(each.value.dedupe_order_by) > 0 ? { "--dedupe_order_by" = join(",", each.value.dedupe_order_by) } : {},
    length(each.value.partition_by) > 0 ? { "--partition_by" = join(",", each.value.partition_by) } : {},
    each.value.silver_sql != null ? { "--silver_sql_s3_path" = "s3://${local.bucket_names.assets}/sql/silver/${each.key}.sql" } : {},
  )

  execution_property {
    max_concurrent_runs = 1
  }

  depends_on = [aws_s3_object.silver_sql]

  tags = {
    Dataset            = each.key
    Layer              = "silver"
    DataClassification = each.value.classification
    Owner              = coalesce(each.value.owner, var.owner)
  }
}

# ---------------------------------------------------------------------------
# Silver -> gold (Spark SQL)
# ---------------------------------------------------------------------------

resource "aws_glue_job" "gold" {
  for_each = var.gold_tables

  name              = "${var.project}-gold-${each.key}"
  description       = "Construye gold/${each.key}/ con ${each.value.sql_file} a partir de: ${join(", ", each.value.inputs)}"
  role_arn          = local.glue_role_arn
  glue_version      = var.glue_version
  worker_type       = var.glue_worker_type
  number_of_workers = var.glue_number_of_workers
  timeout           = var.glue_timeout_minutes

  command {
    name            = "glueetl"
    python_version  = "3"
    script_location = "s3://${local.bucket_names.assets}/${aws_s3_object.glue_scripts["silver_to_gold.py"].key}"
  }

  default_arguments = merge(
    local.spark_common_args,
    {
      "--table_name"     = each.key
      "--sql_s3_path"    = "s3://${local.bucket_names.assets}/${aws_s3_object.gold_sql[each.key].key}"
      "--input_datasets" = join(",", each.value.inputs)
      "--silver_bucket"  = local.bucket_names.silver
      "--gold_bucket"    = local.bucket_names.gold
    },
    length(each.value.partition_by) > 0 ? { "--partition_by" = join(",", each.value.partition_by) } : {},
  )

  execution_property {
    max_concurrent_runs = 1
  }

  tags = {
    GoldTable          = each.key
    Layer              = "gold"
    DataClassification = each.value.classification
    Owner              = coalesce(each.value.owner, var.owner)
  }
}
