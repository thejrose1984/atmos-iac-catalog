# The counterpart of ../write-only: a generated password passed through the
# plain attribute, so the plan and the state would keep it (ADR 0001, D17).
# `atmos catalog test` plans it and checks that the plan policy refuses it on
# both engines. Never applied.

resource "random_password" "this" {
  length = 32
}

resource "aws_secretsmanager_secret" "this" {
  name = "catalog-plain-secret-fixture"
}

resource "aws_secretsmanager_secret_version" "this" {
  secret_id     = aws_secretsmanager_secret.this.id
  secret_string = random_password.this.result
}
