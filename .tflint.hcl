# tflint for catalog-owned HCL (ADR 0001, D7), run by validate.yml on both
# engines' matrix legs. Only the bundled terraform ruleset for now, so CI
# downloads no plugins; the cloud rulesets join, pinned, with the first
# components under components/terraform/{aws,azure,gcp}.
config {
  call_module_type = "local"
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}
