# La cuenta Reconocer reenvia a este bus (default) el evento S3 "Object Created"
# del archivo final <novedades_prefix><run_id>/<ctl_final_name> (regla
# -fwd-batch-event de TF_RCNCR_LINEA_WS5_INFRA).

# 1. Permiso del bus default: acepta eventos de la cuenta Reconocer.
# aws_cloudwatch_event_permission AGREGA una declaracion a la policy del bus;
# no reemplaza las que ya tenga (aws_cloudwatch_event_bus_policy si lo haria).
resource "aws_cloudwatch_event_permission" "reconocer" {
  principal    = var.reconocer_account_id
  statement_id = "rcncr-ws5-novedades-${local.reconocer_prefix}"
  action       = "events:PutEvents"
}

# 2. Regla: solo el archivo final de la cuenta Reconocer arranca la carga. El
# evento conserva la cuenta y el bucket de origen.
locals {
  ctl_final_event_pattern = jsonencode({
    source        = ["aws.s3"]
    "detail-type" = ["Object Created"]
    account       = [var.reconocer_account_id]
    detail = {
      bucket = { name = [local.reconocer_triggers_bucket] }
      object = { key = [{ wildcard = "${var.novedades_prefix}*/${var.ctl_final_name}" }] }
    }
  })
}

module "evb_upload" {
  source = "git::https://code.experian.local/scm/EUCES/eits-tf-aws-eventbridge.git?ref=2.7.0"
  count  = local.upload_enabled

  name_prefix      = local.name_prefix
  name             = "upload-bureau" # => dev-651706752126-rcncr-ws5-upload-bureau-event
  description      = "Arranca la carga en Redshift Bureau al llegar el archivo final de novedades desde la cuenta Reconocer"
  enable_scheduler = false

  event_pattern_json = local.ctl_final_event_pattern

  # Rol creado con eits-tf-aws-iam (nomenclatura BURoleFor-...), no el del modulo.
  existing_role_arn = module.evb_upload_role[0].role_arn
  rule_targets = {
    sfn = {
      arn      = aws_sfn_state_machine.upload[0].arn
      role_arn = module.evb_upload_role[0].role_arn
    }
  }

  tags = local.default_tags
}
