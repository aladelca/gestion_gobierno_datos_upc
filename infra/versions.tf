terraform {
  # >= 1.9: las validaciones de variables pueden referenciar otras variables
  # (gold_tables.inputs se valida contra datasets).
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.70, < 7.0"
    }
  }

  # Estado local (infra/terraform.tfstate, ignorado por git). No lo borres:
  # sin él Terraform pierde el rastro de los recursos creados.
}

provider "aws" {
  # Las credenciales llegan por variables de entorno (AWS_ACCESS_KEY_ID,
  # AWS_SECRET_ACCESS_KEY, AWS_SESSION_TOKEN) que medallion.py carga desde .env.
  # Nunca las escribas aquí ni en un .tfvars.
  region = var.region

  default_tags {
    tags = {
      Project      = var.project
      Owner        = var.owner
      Environment  = var.environment
      ManagedBy    = "terraform"
      Architecture = "medallion"
    }
  }
}
