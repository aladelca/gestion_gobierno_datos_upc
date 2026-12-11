# ---------------------------------------------------------------------------
# Buckets: bronze, silver, gold y assets
#
# Los buckets se crean con un stack de CloudFormation declarado aquí, NO con
# aws_s3_bucket: en AWS Academy Learner Lab una SCP deniega
# s3:GetBucketObjectLockConfiguration, y el proveedor aws lee esa configuración
# cada vez que refresca un aws_s3_bucket (falla al crear, planificar y
# destruir). El stack se aplica igualmente con terraform apply. El resto de la
# configuración (versionado, cifrado, ciclo de vida, política TLS) son
# recursos Terraform nativos porque sus lecturas sí están permitidas.
#
# Destruir: CloudFormation no borra buckets con objetos; hay que vaciarlos antes.
# ---------------------------------------------------------------------------

locals {
  bucket_logical_ids = { for b in keys(local.bucket_names) : b => "Bucket${title(b)}" }
  bucket_arns        = { for b, name in local.bucket_names : b => "arn:aws:s3:::${name}" }
}

resource "aws_cloudformation_stack" "buckets" {
  name = "${var.project}-buckets"

  template_body = jsonencode({
    AWSTemplateFormatVersion = "2010-09-09"
    Description              = "Buckets S3 del lakehouse ${var.project}. Gestionado por Terraform: no editar a mano."
    Resources = {
      for b, name in local.bucket_names : local.bucket_logical_ids[b] => {
        Type                = "AWS::S3::Bucket"
        DeletionPolicy      = "Delete"
        UpdateReplacePolicy = "Retain"
        Properties = {
          BucketName = name
          PublicAccessBlockConfiguration = {
            BlockPublicAcls       = true
            BlockPublicPolicy     = true
            IgnorePublicAcls      = true
            RestrictPublicBuckets = true
          }
          OwnershipControls = {
            Rules = [{ ObjectOwnership = "BucketOwnerEnforced" }]
          }
          # Las etiquetas del proveedor (default_tags) se propagan desde el stack.
          Tags = [
            { Key = "Layer", Value = b },
            { Key = "Purpose", Value = local.bucket_purpose[b] },
          ]
        }
      }
    }
    Outputs = {
      for b in keys(local.bucket_names) : local.bucket_logical_ids[b] => {
        Value = { Ref = local.bucket_logical_ids[b] }
      }
    }
  })

  timeouts {
    create = "15m"
    delete = "15m"
  }
}

resource "aws_s3_bucket_versioning" "this" {
  for_each = local.bucket_names
  bucket   = each.value

  versioning_configuration {
    status = "Enabled"
  }

  depends_on = [aws_cloudformation_stack.buckets]
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = local.bucket_names
  bucket   = each.value

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256" # SSE-S3: sin coste extra y sin depender de KMS
    }
  }

  depends_on = [aws_cloudformation_stack.buckets]
}

data "aws_iam_policy_document" "tls_only" {
  for_each = { for b, arn in local.bucket_arns : b => arn if var.enforce_tls_bucket_policy }

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [each.value, "${each.value}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "tls_only" {
  for_each = data.aws_iam_policy_document.tls_only

  bucket = local.bucket_names[each.key]
  policy = each.value.json

  depends_on = [aws_cloudformation_stack.buckets]
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  for_each = local.bucket_names
  bucket   = each.value

  rule {
    id     = "cleanup-noncurrent-and-multipart"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_expiration_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  dynamic "rule" {
    for_each = each.key == "bronze" && var.bronze_ia_transition_days > 0 ? [var.bronze_ia_transition_days] : []

    content {
      id     = "bronze-to-standard-ia"
      status = "Enabled"

      filter {}

      transition {
        days          = rule.value
        storage_class = "STANDARD_IA"
      }
    }
  }

  dynamic "rule" {
    for_each = each.key == "assets" ? ["tmp/", "athena-results/"] : []

    content {
      id     = "expire-${trimsuffix(rule.value, "/")}"
      status = "Enabled"

      filter {
        prefix = rule.value
      }

      expiration {
        days = 7
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}

# ---------------------------------------------------------------------------
# Código que usan los Glue jobs (versionado en infra/, subido por Terraform)
# ---------------------------------------------------------------------------

resource "aws_s3_object" "glue_scripts" {
  for_each = fileset("${path.module}/glue_scripts", "*.py")

  bucket = local.bucket_names.assets
  key    = "scripts/${each.value}"
  source = "${path.module}/glue_scripts/${each.value}"
  etag   = filemd5("${path.module}/glue_scripts/${each.value}")

  depends_on = [aws_s3_bucket_server_side_encryption_configuration.this]
}

resource "aws_s3_object" "silver_sql" {
  for_each = { for k, v in var.datasets : k => v.silver_sql if v.silver_sql != null }

  bucket = local.bucket_names.assets
  key    = "sql/silver/${each.key}.sql"
  source = "${path.module}/silver_sql/${each.value}"
  etag   = filemd5("${path.module}/silver_sql/${each.value}")

  depends_on = [aws_s3_bucket_server_side_encryption_configuration.this]
}

resource "aws_s3_object" "gold_sql" {
  for_each = var.gold_tables

  bucket = local.bucket_names.assets
  key    = "sql/gold/${each.key}.sql"
  source = "${path.module}/gold_sql/${each.value.sql_file}"
  etag   = filemd5("${path.module}/gold_sql/${each.value.sql_file}")

  depends_on = [aws_s3_bucket_server_side_encryption_configuration.this]
}
