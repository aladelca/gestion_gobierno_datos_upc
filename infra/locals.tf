data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  layers     = ["bronze", "silver", "gold"]

  # Un bucket por capa + "assets" (scripts de Glue, SQL, temporales, resultados
  # de Athena, reportes de calidad y cuarentena). El account_id hace el nombre único.
  bucket_names = { for b in concat(local.layers, ["assets"]) : b => "${var.project}-${b}-${local.account_id}" }

  # Se usan como valor de etiqueta: S3 solo admite letras, números, espacios y
  # + - = . _ : / @ (sin comas).
  bucket_purpose = {
    bronze = "Datos crudos e inmutables tal como llegan de la fuente"
    silver = "Datos limpios tipados y deduplicados en Parquet"
    gold   = "Tablas agregadas listas para negocio y analitica"
    assets = "Scripts SQL temporales resultados de Athena y reportes de calidad"
  }

  # Glue/Athena prefieren guiones bajos en nombres de base de datos.
  databases = { for l in local.layers : l => "${replace(var.project, "-", "_")}_${l}" }

  glue_role_arn = "arn:aws:iam::${local.account_id}:role/${var.glue_role_name}"

  url_datasets = { for k, v in var.datasets : k => v if v.source_type == "url" }

  # Un clasificador CSV por delimitador distinto, para que el crawler de bronze
  # reconozca la cabecera.
  delimiter_names = { "," = "comma", ";" = "semicolon", "|" = "pipe", "\t" = "tab" }
  csv_delimiters  = toset([for d in values(var.datasets) : (d.csv_delimiter == "tab" ? "\t" : d.csv_delimiter) if d.format == "csv"])
  csv_classifiers = { for d in local.csv_delimiters : lookup(local.delimiter_names, d, "char-${substr(md5(d), 0, 6)}") => d }

  spark_common_args = {
    "--job-language"            = "python"
    "--TempDir"                 = "s3://${local.bucket_names.assets}/tmp/"
    "--enable-glue-datacatalog" = "true"
    "--enable-metrics"          = "true"
    "--job-bookmark-option"     = "job-bookmark-disable" # cada ejecución reconstruye la capa completa
    "--assets_bucket"           = local.bucket_names.assets
  }

  crawler_targets = {
    bronze = [for k in keys(var.datasets) : "s3://${local.bucket_names.bronze}/${k}/"]
    silver = [for k in keys(var.datasets) : "s3://${local.bucket_names.silver}/${k}/"]
    gold   = [for k, t in var.gold_tables : "s3://${local.bucket_names.gold}/${k}/" if length(t.columns) == 0]
  }
}
