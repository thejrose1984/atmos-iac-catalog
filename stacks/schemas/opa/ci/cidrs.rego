# The address plan (ADR 0001, D11): no network may overlap any other network in
# the deploy stacks, whatever its region or cloud. Overlapping networks can't be
# connected later without renumbering one of them.
#
# Input: `atmos describe stacks --format json`. Abstract components are never
# deployed, so they're skipped.
package ci.cidrs

import rego.v1

# Each network component's range input. azure/network and gcp/network are added
# here with their components; until then, a stack that uses one fails.
range_input := {"aws/network": "vpc_cidr"}

network_components := {"aws/network", "azure/network", "gcp/network"}

networks[label] := {"cidr": cidr} if {
	some stack, s in input
	some name, config in s.components.terraform
	not object.get(config, ["metadata", "type"], "") == "abstract"
	component := object.get(config, ["metadata", "component"], object.get(config, "component", name))
	component in network_components
	label := sprintf("%s %s", [stack, name])
	cidr := object.get(config, ["vars", object.get(range_input, component, "")], null)
}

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
	a < b # report each pair once
	readable(x)
	readable(y)
	net.cidr_intersects(x.cidr, y.cidr)
	msg := sprintf("%s (%s) overlaps %s (%s): give each network its own range (D11)", [a, x.cidr, b, y.cidr])
}

# METADATA
# title: Every network's range can be checked
# custom:
#   controls: [A1.2, address-plan]
#   clouds: [aws]
deny contains msg if {
	some label, network in networks
	not readable(network)
	msg := sprintf("%s: no IPv4 range the overlap check can read; set it in the stack as a plain value, and list the component's range input in ci/cidrs.rego (D11)", [label])
}
