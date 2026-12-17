# What the compliance profiles' rules share: which components are clusters, and
# tests on their shared inputs (ADR 0001, D3).
package stack.cluster

import rego.v1

vars := object.get(input, "vars", {})

profiles := object.get(object.get(input, "settings", {}), "compliance", {})

metadata := object.get(input, "metadata", {})

cluster_components := {"aws/eks", "azure/aks", "gcp/gke"}

is_cluster if object.get(metadata, "component", "") in cluster_components

is_cluster if object.get(input, "component", "") in cluster_components

# A fork's own cluster component inherits the shared baseline (D1, D3).
is_cluster if "k8s-cluster/defaults" in object.get(metadata, "inherits", [])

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
