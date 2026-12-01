# State de Terraform en la cuenta del ambiente (324037294240), mismo patron que
# TF_RCNCR_LINEA_WS5_INFRA (dto-terraform-<cuenta>). No va en trunk/: el pipeline
# copia trunk/* a la carpeta del ambiente y pisaria este archivo.
terraform {
  backend "s3" {
    bucket  = "dto-terraform-324037294240"
    key     = "rcncr-linea-ws5-btch/terraform.tfstate"
    region  = "us-east-1"
    encrypt = true
  }
}
