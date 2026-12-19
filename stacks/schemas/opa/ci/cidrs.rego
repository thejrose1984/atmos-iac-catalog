# The address plan (ADR 0001, D11): no catalog-owned network may overlap any
# other network in the deploy stacks, whatever its region or cloud. Overlapping
# networks can't be connected later without renumbering one of them.
#
# Two legacy `vpc` components may overlap each other: they're frozen (D2), and
# the sandbox and Floci stacks share a range. A catalog-owned network may not
# overlap a legacy one.
#
# Input: `atmos describe stacks --format json`. Abstract components are never
# deployed, so they're skipped.
package ci.cidrs

import rego.v1

# Each network component's range input. azure/network and gcp/network are added
# here with their components; until then, a stack that uses one fails.
owned_input := {"aws/network": "vpc_cidr"}

legacy_input := {"vpc": "ipv4_primary_cidr_block"}

network_components := {"aws/network", "azure/network", "gcp/network", "vpc"}

networks[label] := {"component": component, "cidr": cidr} if {
	some stack, s in input
	some name, config in s.components.terraform
	not object.get(config, ["metadata", "type"], "") == "abstract"
	component := object.get(config, ["metadata", "component"], object.get(config, "component", name))
	component in network_components
	label := sprintf("%s %s", [stack, name])
	range_input := object.get(object.union(owned_input, legacy_input), component, "")
	cidr := object.get(config, ["vars", range_input], null)
}

owned(network) if not network.component in object.keys(legacy_input)

readable(network) if {
	is_string(network.cidr)
	net.cidr_is_valid(network.cidr)
}

# METADATA
# title: Networks don't overlap
# custom:
#   controls: [A1.2, address-plan]
#   clouds: [aws]
deny contains msg if {
	some a, x in networks
	some b, y in networks
	a != b
	readable(x)
	readable(y)
	net.cidr_intersects(x.cidr, y.cidr)
	owned(x)

	# Report a pair of owned networks once.
	not reported_from_other_side(a, b, y)
	msg := sprintf("%s (%s) overlaps %s (%s): give each network its own range (D11)", [a, x.cidr, b, y.cidr])
}

reported_from_other_side(a, b, y) if {
	owned(y)
	b < a
}

# METADATA
# title: Every catalog-owned network's range can be checked
# custom:
#   controls: [A1.2, address-plan]
#   clouds: [aws]
deny contains msg if {
	some label, network in networks
	owned(network)
	not readable(network)
	msg := sprintf("%s: no IPv4 range the overlap check can read; set it in the stack as a plain value, and list the component's range input in ci/cidrs.rego (D11)", [label])
}
