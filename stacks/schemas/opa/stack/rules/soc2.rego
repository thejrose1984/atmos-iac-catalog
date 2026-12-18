# The SOC 2 profile's stack rules (ADR 0001, D6), on when a stack sets
# settings.compliance.soc2 (stacks/mixins/compliance/soc2.yaml). They check the
# cluster components' shared inputs (D3), and every component's state backend
# (D2). A missing input fails: the catalog entry sets every default, so a gap
# means it wasn't imported.
#
# Rules that need components which don't exist yet come with them; see
# `planned` in compliance/controls.yaml.
package stack.soc2

import data.stack.cluster
import rego.v1

applies if {
	cluster.profiles.soc2 == true
	cluster.is_cluster
}

# METADATA
# title: Cluster access only through cloud identities
# custom:
#   controls: [CC6.1, cluster-identity]
#   profiles: [soc2]
deny contains "soc2: local_accounts must be false (D3)" if {
	applies
	not cluster.is_false("local_accounts")
}

# METADATA
# title: Kubernetes Secrets encrypted with a customer-managed key
# custom:
#   controls: [CC6.1, secrets-encryption]
#   profiles: [soc2]
deny contains "soc2: secrets_encryption must be true (D3)" if {
	applies
	not cluster.is_true("secrets_encryption")
}

# METADATA
# title: Node disks and volumes encrypted with a customer-managed key
# custom:
#   controls: [CC6.1, disk-encryption]
#   profiles: [soc2]
deny contains "soc2: disk_encryption_cmk must be true (D17)" if {
	applies
	not cluster.is_true("disk_encryption_cmk")
}

# METADATA
# title: Keys rotate at least yearly
# custom:
#   controls: [CC6.1, key-rotation]
#   profiles: [soc2]
deny contains "soc2: kms_rotation_days must be a number from 1 to 365 (D17)" if {
	has_keys
	not cluster.between("kms_rotation_days", 1, 365)
}

# Clusters, and every other component that creates keys (the state and backup
# buckets' components take kms_rotation_days too).
has_keys if applies

has_keys if {
	cluster.profiles.soc2 == true
	"kms_rotation_days" in object.keys(cluster.vars)
}

remote_backends := {"s3", "azurerm", "gcs", "remote", "cloud"}

backend_type := object.get(input, "backend_type", "")

s3 := object.get(object.get(input, "backend", {}), "s3", object.get(input, "backend", {}))

# METADATA
# title: State is kept in a remote backend
# description: >-
#   Runs on every cloud, but credits state-protection only on AWS, where the
#   encryption rule below and the plan rules cover the rest of the control.
#   Azure and GCP are added with their state backends.
# custom:
#   controls: [CC6.1, A1.2, state-protection]
#   clouds: [aws]
#   profiles: [soc2]
deny contains msg if {
	cluster.profiles.soc2 == true
	not backend_type in remote_backends
	msg := sprintf("soc2: backend_type must be a remote backend (%s), not %v; bootstrap the state backend, then move its state into it (D2)", [concat(", ", sort(remote_backends)), backend_type])
}

# METADATA
# title: S3 state is encrypted with a customer-managed key
# custom:
#   controls: [CC6.1, state-protection]
#   clouds: [aws]
#   profiles: [soc2]
deny contains "soc2: the s3 backend needs encrypt: true and kms_key_id, the state bucket's key (D2, D17)" if {
	cluster.profiles.soc2 == true
	backend_type == "s3"
	not s3_encrypted
}

s3_encrypted if {
	s3.encrypt == true
	is_string(s3.kms_key_id)
	trim_space(s3.kms_key_id) != ""
}

# METADATA
# title: Cluster and key deletion protection
# custom:
#   controls: [A1.2, deletion-protection]
#   profiles: [soc2]
deny contains "soc2: deletion_protection must be true (D17)" if {
	applies
	not cluster.is_true("deletion_protection")
}

# METADATA
# title: Control-plane audit logs on
# custom:
#   controls: [CC7.2, audit-logging]
#   profiles: [soc2]
deny contains "soc2: audit_logs must be true (D3)" if {
	applies
	not cluster.is_true("audit_logs")
}

# METADATA
# title: Audit logs kept for at least a year
# custom:
#   controls: [CC7.2, audit-log-retention]
#   profiles: [soc2]
deny contains "soc2: audit_log_retention_days must be a number, 365 or more (D17)" if {
	applies
	not cluster.at_least("audit_log_retention_days", 365)
}

# METADATA
# title: Audit logs exported outside the cluster's account
# custom:
#   controls: [CC7.2, audit-log-export]
#   profiles: [soc2]
deny contains "soc2: audit_log_export must name a destination outside the cluster's account (D15)" if {
	applies
	not cluster.named("audit_log_export")
}

# METADATA
# title: Alerts have a destination
# custom:
#   controls: [CC7.2, alerting]
#   profiles: [soc2]
deny contains "soc2: alert_destination must name where alerts go (D15)" if {
	applies
	not cluster.named("alert_destination")
}

# METADATA
# title: Threat detection named
# custom:
#   controls: [CC7.2, threat-detection]
#   profiles: [soc2]
deny contains "soc2: threat_detection must name the service in use (D15)" if {
	applies
	not cluster.named("threat_detection")
}

# METADATA
# title: Image scanner named
# custom:
#   controls: [CC7.1, image-scanning]
#   profiles: [soc2]
deny contains "soc2: image_scanning must name the scanner in use (D15)" if {
	applies
	not cluster.named("image_scanning")
}

# METADATA
# title: Images signed by a key the stack trusts
# custom:
#   controls: [CC6.8, image-signing]
#   profiles: [soc2]
deny contains "soc2: image_signing must list the verifiers and their public keys or certificates (D16)" if {
	applies
	not cluster.signing_configured
}

# METADATA
# title: Nodes and networks spread over three zones
# custom:
#   controls: [A1.2, zone-redundancy]
#   profiles: [soc2]
deny contains "soc2: zone_count must be a number, 3 or more (D11, D12)" if {
	spans_zones
	not cluster.at_least("zone_count", 3)
}

# Clusters, and the networks they run in.
spans_zones if applies

spans_zones if {
	cluster.profiles.soc2 == true
	"zone_count" in object.keys(cluster.vars)
}

# METADATA
# title: Backups on
# custom:
#   controls: [A1.2, backups]
#   profiles: [soc2]
deny contains "soc2: backup.enabled must be true (D12)" if {
	applies
	not object.get(cluster.vars, ["backup", "enabled"], false) == true
}
