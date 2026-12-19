package ci.cidrs_test

import data.ci.cidrs
import rego.v1

network(cidr) := {"metadata": {"component": "aws/network"}, "vars": {"vpc_cidr": cidr}}

legacy(cidr) := {"metadata": {"component": "vpc"}, "vars": {"ipv4_primary_cidr_block": cidr}}

stacks(configs) := {stack: {"components": {"terraform": {"net": config}}} | some stack, config in configs}

one_failure(d, text) if {
	msgs := cidrs.deny with input as d
	count(msgs) == 1
	every m in msgs { contains(m, text) }
}

test_separate_ranges_pass if count(cidrs.deny) == 0 with input as stacks({"east": network("10.20.0.0/16"), "west": network("10.21.0.0/16")})

test_overlap_is_reported_once if {
	one_failure(stacks({"east": network("10.20.0.0/16"), "west": network("10.20.0.0/16")}), "east net (10.20.0.0/16) overlaps west net")
	one_failure(stacks({"east": network("10.20.32.0/19"), "west": network("10.20.0.0/16")}), "east net (10.20.32.0/19) overlaps west net")
}

test_two_networks_in_one_stack if {
	one_failure({"s": {"components": {"terraform": {"a": network("10.20.0.0/16"), "b": network("10.20.0.0/17")}}}}, "s a (10.20.0.0/16) overlaps s b")
}

# Whichever sorts first, the message starts from the catalog-owned one.
test_owned_against_legacy if {
	one_failure(stacks({"a": legacy("10.20.0.0/16"), "b": network("10.20.0.0/16")}), "b net (10.20.0.0/16) overlaps a net")
	one_failure(stacks({"a": network("10.20.0.0/16"), "b": legacy("10.20.0.0/16")}), "a net (10.20.0.0/16) overlaps b net")
}

test_legacy_may_share if count(cidrs.deny) == 0 with input as stacks({"a": legacy("10.20.0.0/16"), "b": legacy("10.20.0.0/16")})

# A legacy network with no readable range isn't this check's to fail.
test_legacy_without_a_range if count(cidrs.deny) == 0 with input as stacks({"a": legacy(null), "b": network("10.20.0.0/16")})

test_unreadable_range_fails if {
	every cidr in [null, "", "10.20.0.0", "!terraform.output x", 7] {
		one_failure(stacks({"a": network(cidr), "b": network("10.20.0.0/16")}), "a net: no IPv4 range")
	}
	one_failure(stacks({"a": {"metadata": {"component": "aws/network"}}}), "a net: no IPv4 range")
}

# Its range input isn't listed yet, so it can't pass unchecked.
test_unlisted_network_component_fails if {
	one_failure(stacks({"a": {"metadata": {"component": "gcp/network"}, "vars": {"vpc_cidr": "10.20.0.0/16"}}}), "a net: no IPv4 range")
}

test_abstract_and_other_components_skipped if {
	abstract := object.union(network("10.20.0.0/16"), {"metadata": {"type": "abstract"}})
	other := {"metadata": {"component": "aws/eks"}, "vars": {"vpc_cidr": "10.20.0.0/16"}}
	count(cidrs.deny) == 0 with input as stacks({"a": abstract, "b": other, "c": network("10.20.0.0/16")})
}

test_component_without_metadata if {
	d := {"a": {"components": {"terraform": {"aws/network": {"vars": {"vpc_cidr": "10.20.0.0/16"}}}}}, "b": {"components": {"terraform": {"net": network("10.20.0.0/16")}}}}
	one_failure(d, "overlaps")
}
