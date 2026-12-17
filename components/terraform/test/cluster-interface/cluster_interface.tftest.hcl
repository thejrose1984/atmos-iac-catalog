# The component defaults and the stack baseline are the same (ADR 0001, D3).
variables {
  kubernetes_version = "1.0"
}

run "defaults_match_the_baseline" {
  command = plan

  assert {
    condition     = length(output.different) == 0
    error_message = "variables.shared.tf and stacks/catalog/k8s/baseline.yaml disagree on: ${join(", ", output.different)}"
  }
}

# `nullable = false`: a null from a stack means the default, never "off".
run "null_means_the_default" {
  command = plan

  variables {
    secrets_encryption = null
    backup             = { schedule = "0 1 * * *" }
  }

  assert {
    condition     = output.defaults.secrets_encryption == true
    error_message = "a null input must fall back to the secure default"
  }

  assert {
    condition     = output.defaults.backup.enabled == true && output.defaults.backup.ttl == "720h"
    error_message = "a partly set object must keep the other defaults"
  }
}
