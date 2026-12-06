terraform {
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # Mismas versiones que TF_RCNCR_LINEA_WS5_INFRA (cuenta Reconocer).
      version = "~> 6.48"
    }
  }
}

# Cuenta Procesos Batch (en DEV 651706752126): Redshift Bureau.
provider "aws" {
  region = var.region

  assume_role {
    role_arn    = var.assume_role_arn
    external_id = var.assume_role_external_id
  }

  default_tags {
    tags = local.default_tags
  }
}
