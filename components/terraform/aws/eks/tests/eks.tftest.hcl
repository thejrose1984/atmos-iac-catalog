# Mocked provider: no AWS account, no emulator (ADR 0001, D7). `apply` runs
# against the mock, so ARNs and policies are known and can be checked.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-east-1" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:us-east-1:123456789012:key/mock" }
  }
  mock_resource "aws_iam_openid_connect_provider" {
    defaults = { arn = "arn:aws:iam::123456789012:oidc-provider/mock" }
  }
  mock_resource "aws_eks_cluster" {
    defaults = {
      arn                   = "arn:aws:eks:us-east-1:123456789012:cluster/acme-ci"
      endpoint              = "https://mock.eks.amazonaws.com"
      certificate_authority = [{ data = "bW9jaw==" }]
      identity              = [{ oidc = [{ issuer = "https://oidc.eks.us-east-1.amazonaws.com/id/MOCK" }] }]
    }
  }
}

# The two keys and two roles need ARNs of their own to be told apart.
override_resource {
  target = aws_kms_key.disks
  values = { arn = "arn:aws:kms:us-east-1:123456789012:key/disks" }
}

override_resource {
  target = aws_iam_role.node
  values = { arn = "arn:aws:iam::123456789012:role/acme-ci-node" }
}

variables {
  name                 = "acme-ci"
  kubernetes_version   = "1.36"
  subnet_ids           = ["subnet-0a", "subnet-0b", "subnet-0c"]
  deploy_principal_arn = "arn:aws:iam::123456789012:role/deploy"
}

run "private_cluster_on_auto_mode" {
  command = apply

  assert {
    condition     = !aws_eks_cluster.this.vpc_config[0].endpoint_public_access && aws_eks_cluster.this.vpc_config[0].endpoint_private_access
    error_message = "the Kubernetes API must be private"
  }

  assert {
    condition     = toset(aws_eks_cluster.this.vpc_config[0].subnet_ids) == toset(["subnet-0a", "subnet-0b", "subnet-0c"]) && aws_eks_cluster.this.version == "1.36"
    error_message = "the cluster must use the subnets and version it is given"
  }

  assert {
    condition = (
      aws_eks_cluster.this.compute_config[0].enabled
      && aws_eks_cluster.this.kubernetes_network_config[0].elastic_load_balancing[0].enabled
      && aws_eks_cluster.this.storage_config[0].block_storage[0].enabled
      && !aws_eks_cluster.this.bootstrap_self_managed_addons
    )
    error_message = "Auto Mode must run compute, load balancing and block storage"
  }

  assert {
    condition     = aws_eks_cluster.this.deletion_protection
    error_message = "the cluster must be protected from deletion by default"
  }

  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.api_clients) == 0
    error_message = "nothing outside the cluster may reach the API unless the stack says so"
  }
}

run "roles" {
  command = apply

  assert {
    condition = toset([for a in values(aws_iam_role_policy_attachment.cluster) : a.policy_arn]) == toset([
      "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy",
      "arn:aws:iam::aws:policy/AmazonEKSComputePolicy",
      "arn:aws:iam::aws:policy/AmazonEKSBlockStoragePolicyV2",
      "arn:aws:iam::aws:policy/AmazonEKSLoadBalancingPolicy",
      "arn:aws:iam::aws:policy/AmazonEKSNetworkingPolicy",
    ])
    error_message = "the cluster role must have Auto Mode's policies and no others"
  }

  assert {
    condition     = toset(jsondecode(aws_iam_role.cluster.assume_role_policy).Statement[0].Action) == toset(["sts:AssumeRole", "sts:TagSession"])
    error_message = "Auto Mode needs sts:TagSession on the cluster role"
  }

  assert {
    condition = toset([for a in values(aws_iam_role_policy_attachment.node) : a.policy_arn]) == toset([
      "arn:aws:iam::aws:policy/AmazonEKSWorkerNodeMinimalPolicy",
      "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryPullOnly",
    ])
    error_message = "nodes may only join the cluster and pull images"
  }

  assert {
    condition     = aws_iam_openid_connect_provider.cluster.url == "https://oidc.eks.us-east-1.amazonaws.com/id/MOCK" && tolist(aws_iam_openid_connect_provider.cluster.client_id_list) == tolist(["sts.amazonaws.com"])
    error_message = "service accounts must be able to assume IAM roles through the cluster's issuer"
  }
}

run "keys" {
  command = apply

  assert {
    condition     = alltrue([for k in [aws_kms_key.secrets[0], aws_kms_key.disks[0]] : k.enable_key_rotation && k.rotation_period_in_days == 365 && k.deletion_window_in_days == 30])
    error_message = "both keys must rotate yearly and have the longest deletion window"
  }

  assert {
    condition     = tolist(aws_eks_cluster.this.encryption_config[0].resources) == tolist(["secrets"]) && aws_eks_cluster.this.encryption_config[0].provider[0].key_arn == aws_kms_key.secrets[0].arn
    error_message = "Secrets must be encrypted with their own key"
  }

  assert {
    condition     = jsondecode(aws_iam_role_policy.cluster_secrets_key[0].policy).Statement[0].Resource == aws_kms_key.secrets[0].arn && !strcontains(aws_iam_role_policy.cluster_secrets_key[0].policy, "kms:*")
    error_message = "the cluster role may only use the Secrets key, not administer it"
  }

  assert {
    condition = (
      jsondecode(aws_kms_key.disks[0].policy).Statement[1].Principal.AWS == aws_iam_role.cluster.arn
      && jsondecode(aws_kms_key.disks[0].policy).Statement[1].Condition.StringEquals["kms:ViaService"] == "ec2.us-east-1.amazonaws.com"
      && jsondecode(aws_kms_key.disks[0].policy).Statement[1].Condition.StringEquals["kms:CallerAccount"] == "123456789012"
    )
    error_message = "the cluster role may use the disk key through EC2 only"
  }

  assert {
    condition     = output.disk_kms_key_arn == "arn:aws:kms:us-east-1:123456789012:key/disks"
    error_message = "k8s/eks-auto-mode must get the disk key, not the Secrets key"
  }
}

run "only_the_pipeline_by_default" {
  command = apply

  assert {
    condition     = aws_eks_cluster.this.access_config[0].authentication_mode == "API" && !aws_eks_cluster.this.access_config[0].bootstrap_cluster_creator_admin_permissions
    error_message = "access must come only from access entries, and the creator must get none"
  }

  assert {
    condition     = { for k, a in aws_eks_access_policy_association.admin : k => a.principal_arn } == { deploy = "arn:aws:iam::123456789012:role/deploy" }
    error_message = "without break-glass, only the pipeline may have the whole cluster"
  }

  assert {
    condition     = aws_eks_access_entry.node.type == "EC2" && aws_eks_access_entry.node.principal_arn == "arn:aws:iam::123456789012:role/acme-ci-node" && endswith(aws_eks_access_policy_association.node.policy_arn, "/AmazonEKSAutoNodePolicy")
    error_message = "the node role must be admitted as a node, with the node policy"
  }
}

run "break_glass" {
  command = apply

  variables {
    break_glass_group = "arn:aws:iam::123456789012:role/break-glass"
  }

  assert {
    condition = { for k, a in aws_eks_access_policy_association.admin : k => a.principal_arn } == {
      deploy      = "arn:aws:iam::123456789012:role/deploy"
      break_glass = "arn:aws:iam::123456789012:role/break-glass"
    }
    error_message = "the pipeline and break-glass must have the whole cluster"
  }

  assert {
    condition     = alltrue([for k, e in aws_eks_access_entry.admin : e.principal_arn == aws_eks_access_policy_association.admin[k].principal_arn && e.type == "STANDARD"])
    error_message = "each admin needs a standard access entry"
  }
}

run "audit_logs_kept_and_exported" {
  command = apply

  variables {
    audit_log_retention_days = 731
    audit_log_export         = "arn:aws:logs:us-east-1:210987654321:destination:audit"
  }

  assert {
    condition     = length(setsubtract(["api", "audit", "authenticator"], aws_eks_cluster.this.enabled_cluster_log_types)) == 0
    error_message = "API, audit and authenticator logs must be on"
  }

  assert {
    condition     = aws_cloudwatch_log_group.cluster.name == "/aws/eks/acme-ci/cluster" && aws_cloudwatch_log_group.cluster.retention_in_days == 731
    error_message = "the log group EKS writes to must keep logs as long as the stack asks"
  }

  assert {
    condition     = aws_cloudwatch_log_subscription_filter.export[0].destination_arn == "arn:aws:logs:us-east-1:210987654321:destination:audit" && aws_cloudwatch_log_subscription_filter.export[0].filter_pattern == ""
    error_message = "every log event must go to the export destination"
  }
}

run "api_clients" {
  command = apply

  variables {
    api_client_cidrs = ["10.60.0.0/24"]
  }

  assert {
    condition = (
      length(aws_vpc_security_group_ingress_rule.api_clients) == 1
      && aws_vpc_security_group_ingress_rule.api_clients["10.60.0.0/24"].cidr_ipv4 == "10.60.0.0/24"
      && aws_vpc_security_group_ingress_rule.api_clients["10.60.0.0/24"].from_port == 443
      && aws_vpc_security_group_ingress_rule.api_clients["10.60.0.0/24"].to_port == 443
    )
    error_message = "a client range may reach the API's port only"
  }
}

# The shared inputs a non-SOC 2 stack may turn off.
run "shared_inputs_turned_off" {
  command = apply

  variables {
    secrets_encryption  = false
    disk_encryption_cmk = false
    audit_logs          = false
    deletion_protection = false
  }

  assert {
    condition = (
      length(aws_kms_key.secrets) == 0 && length(aws_kms_key.disks) == 0
      && length(aws_eks_cluster.this.encryption_config) == 0
      && length(aws_eks_cluster.this.enabled_cluster_log_types) == 0
      && !aws_eks_cluster.this.deletion_protection
      && output.disk_kms_key_arn == null
    )
    error_message = "each shared input must turn its own setting off"
  }
}

run "local_accounts_refused" {
  command = plan

  variables {
    local_accounts = true
  }

  expect_failures = [aws_eks_cluster.this]
}

run "break_glass_group_name_refused" {
  command = plan

  variables {
    break_glass_group = "platform-admins"
  }

  expect_failures = [aws_eks_access_entry.admin]
}

run "break_glass_same_as_pipeline_refused" {
  command = plan

  variables {
    break_glass_group = "arn:aws:iam::123456789012:role/deploy"
  }

  expect_failures = [var.deploy_principal_arn]
}

run "pipeline_user_refused" {
  command = plan

  variables {
    deploy_principal_arn = "arn:aws:iam::123456789012:user/deploy"
  }

  expect_failures = [var.deploy_principal_arn]
}

run "export_in_the_same_account_refused" {
  command = plan

  variables {
    audit_log_export = "arn:aws:logs:us-east-1:123456789012:destination:audit"
  }

  expect_failures = [aws_cloudwatch_log_subscription_filter.export]
}

run "export_to_something_else_refused" {
  command = plan

  variables {
    audit_log_export = "arn:aws:s3:::audit-archive"
  }

  expect_failures = [aws_cloudwatch_log_subscription_filter.export]
}

run "retention_cloudwatch_lacks_refused" {
  command = plan

  variables {
    audit_log_retention_days = 366
  }

  expect_failures = [aws_cloudwatch_log_group.cluster]
}

run "fewer_subnets_than_zones_refused" {
  command = plan

  variables {
    subnet_ids = ["subnet-0a", "subnet-0b"]
  }

  expect_failures = [var.subnet_ids]
}

run "repeated_subnet_refused" {
  command = plan

  variables {
    subnet_ids = ["subnet-0a", "subnet-0a", "subnet-0b"]
  }

  expect_failures = [var.subnet_ids]
}

run "public_api_client_refused" {
  command = plan

  variables {
    api_client_cidrs = ["203.0.113.0/24"]
  }

  expect_failures = [var.api_client_cidrs]
}

run "wide_api_client_refused" {
  command = plan

  variables {
    api_client_cidrs = ["10.0.0.0/7"]
  }

  expect_failures = [var.api_client_cidrs]
}

run "long_name_refused" {
  command = plan

  variables {
    name = "a23456789-123456789-123456789-123456789-123456789-1234567"
  }

  expect_failures = [var.name]
}

run "isolated_namespaces" {
  command = apply
  variables {
    namespace_secrets_role_names = { "red" = "acme-ci-red-eso", "blue" = "acme-ci-blue-eso" }
    namespaces = {
      red  = { owner_group = "arn:aws:iam::123456789012:role/red" }
      blue = { owner_group = "arn:aws:iam::123456789012:role/blue" }
    }
    alert_destination = "arn:aws:sns:us-east-1:123456789012:on-call"
  }

  assert {
    condition = alltrue([for ns, config in var.namespaces :
      aws_eks_access_entry.owner[ns].principal_arn == config.owner_group &&
      aws_eks_access_policy_association.owner[ns].principal_arn == config.owner_group &&
      aws_eks_access_policy_association.owner[ns].access_scope[0].type == "namespace" &&
      toset(aws_eks_access_policy_association.owner[ns].access_scope[0].namespaces) == toset([ns]) &&
      endswith(aws_eks_access_policy_association.owner[ns].policy_arn, "/AmazonEKSEditPolicy")
    ])
    error_message = "Owners must have edit rights only in their own namespace."
  }

  assert {
    condition = length(output.namespace_secrets_role_arns) == 2 && alltrue([for ns, role in aws_iam_role.secrets :
      role.name == var.namespace_secrets_role_names[ns] &&
      jsondecode(role.assume_role_policy).Statement[0].Condition.StringEquals == {
        "oidc.eks.us-east-1.amazonaws.com/id/MOCK:sub" = "system:serviceaccount:${ns}:external-secrets"
        "oidc.eks.us-east-1.amazonaws.com/id/MOCK:aud" = "sts.amazonaws.com"
      } &&
      jsondecode(role.assume_role_policy).Statement[0].Principal.Federated == aws_iam_openid_connect_provider.cluster.arn &&
      aws_iam_role_policy.secrets[ns].role == role.name &&
      jsondecode(aws_iam_role_policy.secrets[ns].policy).Statement[0].Resource == "arn:aws:secretsmanager:us-east-1:123456789012:secret:acme-ci/${ns}/*"
    ])
    error_message = "Each secrets role must bind one service account to one secret prefix."
  }

  assert {
    condition     = toset(jsondecode(aws_cloudwatch_event_rule.key_recovery[0].event_pattern).detail.eventName) == toset(["DisableKey", "ScheduleKeyDeletion"]) && aws_cloudwatch_event_target.key_recovery[0].arn == var.alert_destination && aws_cloudwatch_event_target.key_recovery[0].rule == aws_cloudwatch_event_rule.key_recovery[0].name
    error_message = "Both KMS events must reach the configured topic."
  }
}

run "admin_owner_refused" {
  command = plan
  variables {
    namespace_secrets_role_names = { "red" = "acme-ci-red-eso" }
    namespaces                   = { red = { owner_group = "arn:aws:iam::123456789012:role/deploy" } }
  }
  expect_failures = [aws_eks_access_entry.owner["red"]]
}

run "wildcard_namespace_refused" {
  command = plan
  variables {
    namespace_secrets_role_names = { "red*" = "acme-ci-red-eso" }
    namespaces                   = { "red*" = { owner_group = "arn:aws:iam::123456789012:role/red" } }
  }
  expect_failures = [aws_eks_access_entry.owner["red*"]]
}

run "invalid_topic_refused" {
  command = plan
  variables {
    alert_destination = "email"
  }
  expect_failures = [aws_cloudwatch_event_target.key_recovery[0]]
}

run "duplicate_owner_refused" {
  command = plan
  variables {
    namespace_secrets_role_names = { "red" = "acme-ci-red-eso", "blue" = "acme-ci-blue-eso" }
    namespaces = {
      red  = { owner_group = "arn:aws:iam::123456789012:role/red" }
      blue = { owner_group = "arn:aws:iam::123456789012:role/red" }
    }
  }
  expect_failures = [aws_eks_access_entry.owner]
}

run "system_namespace_refused" {
  command = plan
  variables {
    namespace_secrets_role_names = { "kube-system" = "acme-ci-kube-system-eso" }
    namespaces                   = { kube-system = { owner_group = "arn:aws:iam::123456789012:role/red" } }
  }
  expect_failures = [aws_eks_access_entry.owner["kube-system"]]
}

run "missing_role_name" {
  command = plan
  variables {
    namespaces = { red = { owner_group = "arn:aws:iam::123456789012:role/red" } }
  }
  expect_failures = [var.namespace_secrets_role_names]
}

run "duplicate_role_names" {
  command = plan
  variables {
    namespaces = {
      red  = { owner_group = "arn:aws:iam::123456789012:role/red" }
      blue = { owner_group = "arn:aws:iam::123456789012:role/blue" }
    }
    namespace_secrets_role_names = { red = "same", blue = "Same" }
  }
  expect_failures = [var.namespace_secrets_role_names]
}

run "long_role_name" {
  command = plan
  variables {
    namespaces                   = { red = { owner_group = "arn:aws:iam::123456789012:role/red" } }
    namespace_secrets_role_names = { red = format("%065d", 1) }
  }
  expect_failures = [var.namespace_secrets_role_names]
}
