# The optional CIS Level 1 profile's stack rules (ADR 0001, D13), on when a
# stack sets settings.compliance.cis-level1. They refuse the shared cluster
# inputs below what docs/cis-level1.md says the benchmarks need. Where the
# clouds' benchmarks differ, the stricter one applies to all three. Settings
# that aren't shared inputs are for the plan and runtime rules.
package stack.cis_level1

import data.stack.cluster
import rego.v1

applies if {
	cluster.profiles["cis-level1"] == true
	cluster.is_cluster
}

# METADATA
# title: "CIS Level 1: control-plane audit logs on"
# custom:
#   controls: [CC7.2, audit-logging]
#   profiles: [cis-level1]
deny contains "cis-level1: audit_logs must be true (D13)" if {
	applies
	not cluster.is_true("audit_logs")
}

# METADATA
# title: "CIS Level 1: cluster access only through cloud identities"
# custom:
#   controls: [CC6.1, cluster-identity]
#   profiles: [cis-level1]
deny contains "cis-level1: local_accounts must be false (D13)" if {
	applies
	not cluster.is_false("local_accounts")
}

# METADATA
# title: "CIS Level 1: Kubernetes Secrets encrypted with a customer-managed key"
# custom:
#   controls: [CC6.1, secrets-encryption]
#   profiles: [cis-level1]
deny contains "cis-level1: secrets_encryption must be true (D13)" if {
	applies
	not cluster.is_true("secrets_encryption")
}

# METADATA
# title: "CIS Level 1: image scanner named"
# custom:
#   controls: [CC7.1, image-scanning]
#   profiles: [cis-level1]
deny contains "cis-level1: image_scanning must name the scanner in use (D13)" if {
	applies
	not cluster.named("image_scanning")
}
