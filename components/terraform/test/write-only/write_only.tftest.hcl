# Both pinned engines must accept an ephemeral resource feeding a write-only
# attribute, and must keep the value out of the plan and the state (D17).
mock_provider "aws" {}
mock_provider "random" {}

run "plan_keeps_no_secret" {
  command = plan

  assert {
    condition     = aws_secretsmanager_secret_version.this.secret_string_wo == null
    error_message = "secret_string_wo must not appear in the plan"
  }

  assert {
    condition     = aws_secretsmanager_secret_version.this.secret_string == null
    error_message = "the plain secret_string must stay unset"
  }
}

run "state_keeps_no_secret" {
  command = apply

  assert {
    condition     = aws_secretsmanager_secret_version.this.secret_string_wo == null
    error_message = "secret_string_wo must not appear in the state"
  }

  assert {
    condition     = aws_secretsmanager_secret_version.this.secret_string_wo_version == 1
    error_message = "the write-only version must be recorded, so a change re-sends the value"
  }
}
