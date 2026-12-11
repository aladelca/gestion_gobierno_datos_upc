# Pruebas offline: `medallion tf test`. Usan un proveedor AWS simulado, así que
# no necesitan credenciales ni crean nada en AWS. Ejecútalas tras editar infra/.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

# La configuración real del proyecto (terraform.tfvars + datasets.auto.tfvars)
# produce un plan válido: validaciones, archivos SQL de gold, etc.
run "config_del_proyecto" {
  command = plan

  assert {
    condition     = length(jsondecode(aws_cloudformation_stack.buckets.template_body).Resources) == 4
    error_message = "El stack debe crear 4 buckets (bronze, silver, gold, assets)."
  }

  assert {
    condition     = alltrue([for r in values(jsondecode(aws_cloudformation_stack.buckets.template_body).Resources) : length(regexall(",", r.Properties.Tags[1].Value)) == 0])
    error_message = "Las etiquetas Purpose de los buckets no pueden tener comas (S3 las rechaza)."
  }

  assert {
    condition     = length(aws_glue_job.bronze_to_silver) == length(var.datasets)
    error_message = "Cada dataset necesita su job bronze-to-silver."
  }

  assert {
    condition = (
      toset(keys(aws_glue_catalog_table.gold)) == toset(["dim_cliente", "dim_producto", "dim_fecha", "fact_ventas"]) &&
      alltrue([for k, t in aws_glue_catalog_table.gold :
        t.database_name == aws_glue_catalog_database.this["gold"].name &&
        t.storage_descriptor[0].location == "s3://${local.bucket_names.gold}/${k}/" &&
        t.storage_descriptor[0].columns[length(var.gold_tables[k].columns)].name == "_generated_at"
      ]) &&
      local.crawler_targets.gold == ["s3://${local.bucket_names.gold}/ventas_por_mes_categoria/"]
    )
    error_message = "Las cuatro tablas de la estrella deben declarar sus esquemas y rutas Gold. El crawler solo debe catalogar el agregado."
  }
}

run "ejemplo_completo" {
  command = plan

  variables {
    datasets = {
      ejemplo_ventas = {
        description     = "csv local con ; y reglas de negocio en SQL"
        csv_delimiter   = ";"
        silver_sql      = "../tests/fixtures/ejemplo_silver.sql"
        primary_keys    = ["id_venta"]
        dedupe_order_by = ["fecha"]
      }
      ejemplo_url = {
        description   = "csv remoto tabulado"
        source_type   = "url"
        source_url    = "https://example.org/datos.zip"
        csv_delimiter = "tab"
      }
      ejemplo_json = {
        description = "json local"
        format      = "json"
      }
    }
    gold_tables = {
      ejemplo_gold = {
        description = "gold de prueba"
        sql_file    = "../tests/fixtures/ejemplo.sql"
        inputs      = ["ejemplo_ventas"]
      }
    }
  }

  assert {
    condition     = endswith(jsondecode(aws_cloudformation_stack.buckets.template_body).Resources.BucketBronze.Properties.BucketName, "-bronze-123456789012")
    error_message = "El bucket bronze debe llamarse <project>-bronze-<account_id>."
  }

  assert {
    condition     = length(aws_s3_bucket_policy.tls_only) == 4 && length(aws_s3_bucket_versioning.this) == 4
    error_message = "Cada bucket necesita versionado y política TLS."
  }

  assert {
    condition     = length(aws_glue_job.ingest) == 1 && length(aws_glue_job.bronze_to_silver) == 3 && length(aws_glue_job.gold) == 1
    error_message = "Conteo de jobs inesperado."
  }

  assert {
    condition     = aws_glue_job.bronze_to_silver["ejemplo_ventas"].default_arguments["--primary_keys"] == "id_venta"
    error_message = "primary_keys no llega al job."
  }

  assert {
    condition     = !contains(keys(aws_glue_job.bronze_to_silver["ejemplo_json"].default_arguments), "--primary_keys")
    error_message = "No se debe pasar --primary_keys vacío."
  }

  assert {
    condition     = endswith(aws_glue_job.bronze_to_silver["ejemplo_ventas"].default_arguments["--silver_sql_s3_path"], "/sql/silver/ejemplo_ventas.sql")
    error_message = "El job debe recibir la ruta del SQL de silver."
  }

  assert {
    condition     = aws_glue_job.bronze_to_silver["ejemplo_ventas"].default_arguments["--dedupe_order_by"] == "fecha"
    error_message = "dedupe_order_by no llega al job."
  }

  assert {
    condition     = length(aws_s3_object.silver_sql) == 1 && !contains(keys(aws_glue_job.bronze_to_silver["ejemplo_json"].default_arguments), "--silver_sql_s3_path")
    error_message = "Solo los datasets con silver_sql deben tener SQL de silver."
  }

  assert {
    condition     = toset(keys(aws_glue_classifier.csv)) == toset(["semicolon", "tab"])
    error_message = "Debe haber un clasificador CSV por delimitador."
  }

  assert {
    condition     = length(aws_glue_crawler.this) == 3
    error_message = "Debe haber un crawler por capa."
  }

  assert {
    condition     = endswith(aws_glue_catalog_database.this["silver"].name, "_silver")
    error_message = "La base de datos de silver debe terminar en _silver."
  }

  assert {
    condition     = aws_glue_job.ingest["ejemplo_url"].command[0].name == "pythonshell"
    error_message = "La ingesta debe ser un job Python shell."
  }
}

run "sin_datasets" {
  command = plan

  variables {
    datasets    = {}
    gold_tables = {}
  }

  assert {
    condition     = length(aws_glue_crawler.this) == 0 && length(aws_glue_job.bronze_to_silver) == 0
    error_message = "Sin datasets no debe haber crawlers ni jobs."
  }
}

run "rechaza_gold_con_input_inexistente" {
  command = plan

  variables {
    datasets = { ejemplo_ventas = { description = "x" } }
    gold_tables = {
      malo = { description = "x", sql_file = "../tests/fixtures/ejemplo.sql", inputs = ["no_existe"] }
    }
  }

  expect_failures = [var.gold_tables]
}

run "rechaza_url_sin_source_url" {
  command = plan

  variables {
    datasets    = { roto = { description = "x", source_type = "url" } }
    gold_tables = {}
  }

  expect_failures = [var.datasets]
}

run "rechaza_nombre_no_snake_case" {
  command = plan

  variables {
    datasets    = { "Ventas-2024" = { description = "x" } }
    gold_tables = {}
  }

  expect_failures = [var.datasets]
}
