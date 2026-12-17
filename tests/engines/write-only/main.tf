# ADR 0001, D17: a value Terraform must set comes from an ephemeral resource and
# is written through a write-only attribute, so neither the plan nor the state
# keeps it. write_only.tftest.hcl runs this with mocked providers on both
# engines; no cloud account is used.

ephemeral "random_password" "this" {
  length  = 32
  special = true
}

resource "aws_secretsmanager_secret" "this" {
  name = "catalog-write-only-fixture"
}

resource "aws_secretsmanager_secret_version" "this" {
  secret_id                = aws_secretsmanager_secret.this.id
  secret_string_wo         = ephemeral.random_password.this.result
  secret_string_wo_version = 1
}
