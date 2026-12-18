# tflint for catalog-owned HCL (ADR 0001, D7), run by validate.yml on both
# engines' matrix legs. Only the bundled terraform ruleset, so CI downloads no
# plugins. The cloud rulesets (tflint-ruleset-aws and others) would join pinned
# and from the Atmos toolchain, in a PR of their own.
config {
  call_module_type = "local"
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}
