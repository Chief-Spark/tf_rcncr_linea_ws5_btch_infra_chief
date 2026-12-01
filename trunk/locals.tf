locals {
  # Stage de la convencion de nombres de cada cuenta Batch (como los roles
  # existentes BURoleFor-<stage>-<cuenta>-fwdynbtch-*).
  env_prefix = {
    develop    = "dev"
    qa         = "qa"
    demo       = "stg"
    production = "prd"
  }

  # Valores del tag Environment que aceptan las librerias eits-tf-aws-*
  # (dev, prd, sbx, stg, tst, uat).
  env_tag = {
    develop    = "dev"
    qa         = "tst"
    demo       = "stg"
    production = "prd"
  }

  env_short   = lookup(local.env_prefix, var.environment, var.environment)
  name_prefix = "${local.env_short}-${var.account_id}-${var.project}"

  permissions_boundary_arn = "arn:aws:iam::${var.account_id}:policy/${var.permissions_boundary}"

  # Otra punta (cuenta Reconocer, repo TF_RCNCR_LINEA_WS5_INFRA).
  reconocer_prefix          = "${var.reconocer_stage}-${var.reconocer_account_id}-${var.project}"
  reconocer_triggers_bucket = "${local.reconocer_prefix}-triggers-reconocer-s3"
  reconocer_copy_role_arn   = "arn:aws:iam::${var.reconocer_account_id}:role/BURoleFor-${local.reconocer_prefix}-redshift-copy-xacct"

  upload_enabled = var.redshift_cluster_identifier != "" ? 1 : 0

  names = {
    sfn_upload = "${local.name_prefix}-upload-bureau-sfn"
  }

  arns = {
    sfn_upload       = "arn:aws:states:${var.region}:${var.account_id}:stateMachine:${local.names.sfn_upload}"
    redshift_cluster = "arn:aws:redshift:${var.region}:${var.account_id}:cluster:${var.redshift_cluster_identifier}"
    redshift_dbuser  = "arn:aws:redshift:${var.region}:${var.account_id}:dbuser:${var.redshift_cluster_identifier}/${var.redshift_db_user}"
    redshift_dbname  = "arn:aws:redshift:${var.region}:${var.account_id}:dbname:${var.redshift_cluster_identifier}/${var.redshift_database}"
    default_bus      = "arn:aws:events:${var.region}:${var.account_id}:event-bus/default"
  }

  default_tags = {
    Environment = lookup(local.env_tag, var.environment, var.environment)
    Project     = var.project
    AppID       = var.app_id
    CostString  = var.cost_string
    ManagedBy   = "terraform"
    Repository  = "tf_rcncr_linea_ws5_btch_infra"
  }
}
