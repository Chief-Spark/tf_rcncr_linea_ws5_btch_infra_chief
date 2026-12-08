# Roles de la cuenta Batch. Uno por componente, con eits-tf-aws-iam.
#
# NOMENCLATURA: el modulo eits-tf-aws-iam antepone "BURoleFor" / "BUPolicyFor"
# sin guion; por eso role_name / policy_name se pasan con guion inicial:
#   "-${local.name_prefix}-<sufijo>" => BURoleFor-dev-651706752126-rcncr-ws5-<sufijo>

# --- Redshift Bureau: COPY desde Triggers_reconocer (cuenta Reconocer) ---
# Role chaining: IAM_ROLE '<este rol>,<redshift-copy-xacct de la cuenta Reconocer>'.
# Este rol solo puede asumir el de la cuenta Reconocer, que es el unico que lee
# el bucket (y su CMK). La cuenta Reconocer confia SOLO en este nombre exacto
# (redshift_bureau_role_arn en TF_RCNCR_LINEA_WS5_INFRA): no cambiarlo sin
# cambiar alla tambien.
# El rol se ASOCIA al cluster Bureau fuera de este repo (lo hace quien lo
# administra): gestionarlo aqui pisaria los roles que el cluster ya tiene.
data "aws_iam_policy_document" "redshift_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["redshift.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "redshift_bureau_copy" {
  statement {
    sid       = "ChainToReconocer"
    actions   = ["sts:AssumeRole"]
    resources = [local.reconocer_copy_role_arn]
  }
}

module "redshift_bureau_copy_role" {
  source = "git::https://code.experian.local/scm/EUCES/eits-tf-aws-iam.git?ref=1.9.7"

  create_role          = var.enable_create_role
  role_name            = "-${local.name_prefix}-redshift-bureau-copy" # BURoleFor-dev-651706752126-rcncr-ws5-redshift-bureau-copy
  role_description     = "Role for Redshift Bureau to COPY novedades from Triggers_reconocer (role chaining)"
  permissions_boundary = local.permissions_boundary_arn
  assume_role_policy   = data.aws_iam_policy_document.redshift_assume_role.json

  policy_name        = "-${local.name_prefix}-redshift-bureau-copy" # BUPolicyFor-dev-651706752126-rcncr-ws5-redshift-bureau-copy
  policy_description = "Assume the Reconocer cross-account role that reads Triggers_reconocer"
  policy_documents   = [data.aws_iam_policy_document.redshift_bureau_copy.json]

  tags = local.default_tags
}

# --- EventBridge: CTL final -> Step Function Upload ---
data "aws_iam_policy_document" "evb_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "evb_upload" {
  statement {
    sid       = "StartSfnUpload"
    actions   = ["states:StartExecution"]
    resources = [local.arns.sfn_upload]
  }
}

module "evb_upload_role" {
  source = "git::https://code.experian.local/scm/EUCES/eits-tf-aws-iam.git?ref=1.9.7"
  count  = local.upload_enabled

  create_role          = var.enable_create_role
  role_name            = "-${local.name_prefix}-evb-upload-bureau" # BURoleFor-dev-651706752126-rcncr-ws5-evb-upload-bureau
  role_description     = "Role for the EventBridge rule that starts the Upload Bureau Step Function"
  permissions_boundary = local.permissions_boundary_arn
  assume_role_policy   = data.aws_iam_policy_document.evb_assume_role.json

  policy_name        = "-${local.name_prefix}-evb-upload-bureau" # BUPolicyFor-dev-651706752126-rcncr-ws5-evb-upload-bureau
  policy_description = "Allows EventBridge to start the Upload Bureau Step Function"
  policy_documents   = [data.aws_iam_policy_document.evb_upload.json]

  tags = local.default_tags
}

# --- Step Function Upload: ejecuta los procedimientos en Redshift Bureau ---
# Data API con credenciales temporales (ClusterIdentifier + DbUser): sin Secrets
# Manager. La Step Function no lee S3: el archivo final lo lee Redshift con el
# mismo role chaining del COPY (procedimiento sp_registrar_ctl).
data "aws_iam_policy_document" "sfn_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["states.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "sfn_upload" {
  statement {
    sid       = "DataApiExecute"
    actions   = ["redshift-data:ExecuteStatement"]
    resources = [local.arns.redshift_cluster]
  }

  # DescribeStatement no admite recurso ni condicion de dueno: la Step Function usa otra sesion en cada llamada.
  statement {
    sid       = "DataApiDescribe"
    actions   = ["redshift-data:DescribeStatement"]
    resources = ["*"]
  }

  statement {
    sid       = "ClusterCredentials"
    actions   = ["redshift:GetClusterCredentials"]
    resources = [local.arns.redshift_dbuser, local.arns.redshift_dbname]
  }

  statement {
    sid = "LogsDelivery"
    actions = [
      "logs:CreateLogDelivery",
      "logs:GetLogDelivery",
      "logs:UpdateLogDelivery",
      "logs:DeleteLogDelivery",
      "logs:ListLogDeliveries",
      "logs:PutResourcePolicy",
      "logs:DescribeResourcePolicies",
      "logs:DescribeLogGroups"
    ]
    resources = ["*"]
  }

  statement {
    sid       = "XRay"
    actions   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords", "xray:GetSamplingRules", "xray:GetSamplingTargets"]
    resources = ["*"]
  }
}

module "sfn_upload_role" {
  source = "git::https://code.experian.local/scm/EUCES/eits-tf-aws-iam.git?ref=1.9.7"
  count  = local.upload_enabled

  create_role          = var.enable_create_role
  role_name            = "-${local.name_prefix}-sfn-upload-bureau" # BURoleFor-dev-651706752126-rcncr-ws5-sfn-upload-bureau
  role_description     = "Role for the Upload Bureau Step Function (Redshift Data API)"
  permissions_boundary = local.permissions_boundary_arn
  assume_role_policy   = data.aws_iam_policy_document.sfn_assume_role.json

  policy_name        = "-${local.name_prefix}-sfn-upload-bureau" # BUPolicyFor-dev-651706752126-rcncr-ws5-sfn-upload-bureau
  policy_description = "Redshift Data API on Redshift Bureau for the Upload Bureau Step Function"
  policy_documents   = [data.aws_iam_policy_document.sfn_upload.json]

  tags = local.default_tags
}
