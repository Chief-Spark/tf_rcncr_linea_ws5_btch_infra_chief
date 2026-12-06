output "role_arns" {
  description = "IAM role ARNs created for each component"
  value = {
    redshift_bureau_copy = module.redshift_bureau_copy_role.role_arn
    evb_upload           = try(module.evb_upload_role[0].role_arn, null)
    sfn_upload           = try(module.sfn_upload_role[0].role_arn, null)
  }
}

output "reconocer" {
  description = "Otra punta del flujo (cuenta Reconocer): bucket que lee el COPY y rol que se encadena"
  value = {
    account_id      = var.reconocer_account_id
    triggers_bucket = local.reconocer_triggers_bucket
    copy_role_arn   = local.reconocer_copy_role_arn
  }
}

output "upload" {
  description = "Step Function Upload Bureau y su regla (null mientras no se defina el cluster Bureau)"
  value = {
    state_machine_arn = try(aws_sfn_state_machine.upload[0].arn, null)
    rule_name         = local.upload_enabled == 1 ? "${local.name_prefix}-upload-bureau-event" : null
  }
}
