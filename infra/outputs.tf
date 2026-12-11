# medallion.py lee estas salidas (terraform output -json); si cambias sus
# nombres, actualiza también el script.

output "account_id" {
  value = local.account_id
}

output "region" {
  value = var.region
}

output "buckets" {
  description = "Bucket por capa (bronze, silver, gold) y bucket de assets."
  value       = local.bucket_names
  depends_on  = [aws_cloudformation_stack.buckets]
}

output "glue_databases" {
  value = { for k, d in aws_glue_catalog_database.this : k => d.name }
}

output "crawlers" {
  value = { for k, c in aws_glue_crawler.this : k => c.name }
}

output "athena_workgroup" {
  value = aws_athena_workgroup.this.name
}

output "datasets" {
  value = {
    for k, v in var.datasets : k => {
      source_type = v.source_type
      format      = v.format
      bronze_path = "s3://${local.bucket_names.bronze}/${k}/"
      silver_path = "s3://${local.bucket_names.silver}/${k}/"
      ingest_job  = try(aws_glue_job.ingest[k].name, null)
      silver_job  = aws_glue_job.bronze_to_silver[k].name
    }
  }
}

output "gold_tables" {
  value = {
    for k, v in var.gold_tables : k => {
      inputs        = v.inputs
      gold_path     = "s3://${local.bucket_names.gold}/${k}/"
      job           = aws_glue_job.gold[k].name
      sql_sha256    = filesha256("${path.module}/gold_sql/${v.sql_file}")
      script_sha256 = filesha256("${path.module}/glue_scripts/silver_to_gold.py")
    }
  }
}
