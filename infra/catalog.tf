# ---------------------------------------------------------------------------
# Glue Data Catalog: una base de datos por capa
# ---------------------------------------------------------------------------

resource "aws_glue_catalog_database" "this" {
  for_each = local.databases

  name        = each.value
  description = "Capa ${each.key} de ${var.project}: ${local.bucket_purpose[each.key]}"

  tags = {
    Layer = each.key
  }
}

resource "aws_glue_classifier" "csv" {
  for_each = local.csv_classifiers

  name = "${var.project}-csv-${each.key}"

  csv_classifier {
    contains_header = "PRESENT"
    delimiter       = each.value
    quote_symbol    = "\""
  }
}

resource "aws_glue_catalog_table" "gold" {
  for_each = { for k, t in var.gold_tables : k => t if length(t.columns) > 0 }

  name          = each.key
  database_name = aws_glue_catalog_database.this["gold"].name
  description   = each.value.description
  table_type    = "EXTERNAL_TABLE"
  parameters = {
    EXTERNAL       = "TRUE"
    classification = "parquet"
  }

  storage_descriptor {
    location      = "s3://${local.bucket_names.gold}/${each.key}/"
    input_format  = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetOutputFormat"

    ser_de_info {
      serialization_library = "org.apache.hadoop.hive.ql.io.parquet.serde.ParquetHiveSerDe"
    }

    dynamic "columns" {
      for_each = concat(each.value.columns, [{ name = "_generated_at", type = "timestamp" }])
      content {
        name = columns.value.name
        type = columns.value.type
      }
    }
  }
}

# ---------------------------------------------------------------------------
# Crawlers: registran/actualizan las tablas de cada capa en el catálogo.
# Un target por dataset => una tabla por dataset con el mismo nombre.
# ---------------------------------------------------------------------------

resource "aws_glue_crawler" "this" {
  for_each = { for layer, targets in local.crawler_targets : layer => targets if length(targets) > 0 }

  name          = "${var.project}-${each.key}-crawler"
  description   = "Cataloga las tablas de la capa ${each.key}"
  role          = local.glue_role_arn
  database_name = aws_glue_catalog_database.this[each.key].name
  classifiers   = each.key == "bronze" ? [for c in aws_glue_classifier.csv : c.name] : []

  dynamic "s3_target" {
    for_each = each.value

    content {
      path       = s3_target.value
      exclusions = ["_*", "**/_*", "**/.*"] # _SUCCESS, _temporary, ocultos
    }
  }

  schema_change_policy {
    update_behavior = "UPDATE_IN_DATABASE"
    delete_behavior = "LOG"
  }

  recrawl_policy {
    recrawl_behavior = "CRAWL_EVERYTHING"
  }

  # Glue valida que el bucket del target exista al crear el crawler.
  depends_on = [aws_cloudformation_stack.buckets]

  configuration = jsonencode({
    Version = 1.0
    CrawlerOutput = {
      Partitions = { AddOrUpdateBehavior = "InheritFromTable" }
    }
  })

  tags = {
    Layer = each.key
  }
}

# ---------------------------------------------------------------------------
# Athena: workgroup con resultados cifrados y límite de escaneo por consulta
# ---------------------------------------------------------------------------

resource "aws_athena_workgroup" "this" {
  name          = "${var.project}-wg"
  description   = "Consultas sobre las capas bronze/silver/gold de ${var.project}"
  force_destroy = true # solo borra el historial de consultas, no datos
  depends_on    = [aws_cloudformation_stack.buckets]

  configuration {
    enforce_workgroup_configuration    = true
    publish_cloudwatch_metrics_enabled = true
    bytes_scanned_cutoff_per_query     = var.athena_bytes_scanned_cutoff

    result_configuration {
      output_location = "s3://${local.bucket_names.assets}/athena-results/"

      encryption_configuration {
        encryption_option = "SSE_S3"
      }
    }
  }
}
