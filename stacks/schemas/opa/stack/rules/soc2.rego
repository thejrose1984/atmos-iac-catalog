# The SOC 2 profile's stack rules (ADR 0001, D6), on when a stack sets
# settings.compliance.soc2 (stacks/mixins/compliance/soc2.yaml). They check the
# cluster components' shared inputs (D3). A missing input fails: the catalog
# entry sets every default, so a gap means it wasn't imported.
#
# Rules that need components which don't exist yet come with them; see
# `planned` in compliance/controls.yaml.
package stack.soc2

import rego.v1

vars := object.get(input, "vars", {})

profiles := object.get(object.get(input, "settings", {}), "compliance", {})

metadata := object.get(input, "metadata", {})

cluster_components := {"aws/eks", "azure/aks", "gcp/gke"}

is_cluster if object.get(metadata, "component", "") in cluster_components

is_cluster if object.get(input, "component", "") in cluster_components

# A fork's own cluster component inherits the shared baseline (D1, D3).
is_cluster if "k8s-cluster/defaults" in object.get(metadata, "inherits", [])

applies if {
	profiles.soc2 == true
	is_cluster
}

is_true(name) if vars[name] == true

is_false(name) if vars[name] == false

at_least(name, low) if {
	is_number(vars[name])
	vars[name] >= low
}

between(name, low, high) if {
	at_least(name, low)
	vars[name] <= high
}

named(name) if {
	is_string(vars[name])
	trim_space(vars[name]) != ""
}

# Every verifier lists at least one key or certificate, such as
# {cosign: {keys: [...]}, notation: {certificates: [...]}} (D16).
signing_configured if {
	is_object(vars.image_signing)
	count(vars.image_signing) > 0
	every _, verifier in vars.image_signing { trusts_something(verifier) }
}

trusts_something(verifier) if {
	some field in ["keys", "certificates"]
	is_array(verifier[field])
	some item in verifier[field]
	trim_space(item) != ""
}

# METADATA
# title: Compliance profiles are declared so that they can't be dropped
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	not is_object(profiles)
	msg := "settings.compliance must be a map such as {soc2: true}; Atmos replaces lists when it merges, which drops profiles (D6)"
}

# METADATA
# title: Compliance profiles are on or off
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	is_object(profiles)
	some name, value in profiles
	not is_boolean(value)
	msg := sprintf("settings.compliance.%s must be true or false (D6)", [name])
}

# METADATA
# title: Cluster access only through cloud identities
# custom:
#   controls: [CC6.1, cluster-identity]
deny contains "soc2: local_accounts must be false (D3)" if {
	applies
	not is_false("local_accounts")
}

# METADATA
# title: Kubernetes Secrets encrypted with a customer-managed key
# custom:
#   controls: [CC6.1, secrets-encryption]
deny contains "soc2: secrets_encryption must be true (D3)" if {
	applies
	not is_true("secrets_encryption")
}

# METADATA
# title: Node disks and volumes encrypted with a customer-managed key
# custom:
#   controls: [CC6.1, disk-encryption]
deny contains "soc2: disk_encryption_cmk must be true (D17)" if {
	applies
	not is_true("disk_encryption_cmk")
}

# METADATA
# title: Keys rotate at least yearly
# custom:
#   controls: [CC6.1, key-rotation]
deny contains "soc2: kms_rotation_days must be a number from 1 to 365 (D17)" if {
	applies
	not between("kms_rotation_days", 1, 365)
}

# METADATA
# title: Cluster and key deletion protection
# custom:
#   controls: [A1.2, deletion-protection]
deny contains "soc2: deletion_protection must be true (D17)" if {
	applies
	not is_true("deletion_protection")
}

# METADATA
# title: Control-plane audit logs on
# custom:
#   controls: [CC7.2, audit-logging]
deny contains "soc2: audit_logs must be true (D3)" if {
	applies
	not is_true("audit_logs")
}

# METADATA
# title: Audit logs kept for at least a year
# custom:
#   controls: [CC7.2, audit-log-retention]
deny contains "soc2: audit_log_retention_days must be a number, 365 or more (D17)" if {
	applies
	not at_least("audit_log_retention_days", 365)
}

# METADATA
# title: Audit logs exported outside the cluster's account
# custom:
#   controls: [CC7.2, audit-log-export]
deny contains "soc2: audit_log_export must name a destination outside the cluster's account (D15)" if {
	applies
	not named("audit_log_export")
}

# METADATA
# title: Alerts have a destination
# custom:
#   controls: [CC7.2, alerting]
deny contains "soc2: alert_destination must name where alerts go (D15)" if {
	applies
	not named("alert_destination")
}

# METADATA
# title: Threat detection named
# custom:
#   controls: [CC7.2, threat-detection]
deny contains "soc2: threat_detection must name the service in use (D15)" if {
	applies
	not named("threat_detection")
}

# METADATA
# title: Image scanner named
# custom:
#   controls: [CC7.1, image-scanning]
deny contains "soc2: image_scanning must name the scanner in use (D15)" if {
	applies
	not named("image_scanning")
}

# METADATA
# title: Images signed by a key the stack trusts
# custom:
#   controls: [CC6.8, image-signing]
deny contains "soc2: image_signing must list the verifiers and their public keys or certificates (D16)" if {
	applies
	not signing_configured
}

# METADATA
# title: Nodes spread over three zones
# custom:
#   controls: [A1.2, zone-redundancy]
deny contains "soc2: zone_count must be a number, 3 or more (D12)" if {
	applies
	not at_least("zone_count", 3)
}

# METADATA
# title: Backups on
# custom:
#   controls: [A1.2, backups]
deny contains "soc2: backup.enabled must be true (D12)" if {
	applies
	not object.get(vars, ["backup", "enabled"], false) == true
}
