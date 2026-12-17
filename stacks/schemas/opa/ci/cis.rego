# Adopters' CIS Level 1 mappings (ADR 0001, D13): compliance/cis.d/<adopter>/
# <cloud>-<version>.yaml, in the format of compliance/cis/schema.json. The
# catalog ships none. Every mapping present is checked, and a cluster on the
# cis-level1 profile needs one for its cloud.
#
# Input (scripts/policy.sh cis builds it):
#   {"stacks": <describe stacks>, "schema": {...}, "controls": {...},
#    "rules": [{"layer", "controls", "clouds"}], "files": [{"path", "content"}]}
package ci.cis

import rego.v1

# Only maps: json.match_schema would read a string as JSON.
parsed[f.path] := doc if {
	some f in input.files
	doc := yaml.unmarshal(f.content)
	is_object(doc)
}

checked[path] := json.match_schema(doc, input.schema) if some path, doc in parsed

# The rules below read fields freely, so they run on files that fit the schema.
valid[path] := parsed[path] if {
	some path, result in checked
	result[0]
}

by_id := {c.id: c | some c in input.controls.controls}

# METADATA
# title: CIS mappings fit the schema
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some path, result in checked
	some e in result[1]
	msg := sprintf("%s: %s: %s", [path, e.field, e.desc])
}

# METADATA
# title: CIS mappings parse
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some f in input.files
	not checked[f.path]
	msg := sprintf("%s: isn't a readable YAML map", [f.path])
}

# METADATA
# title: CIS mappings are in an adopter's folder
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some path, doc in valid
	want := sprintf("%s-%s.yaml", [doc.cloud, doc.version])
	not regex.match(`^compliance/cis\.d/[^/]+/[^/]+$`, path)
	msg := sprintf("%s: must be compliance/cis.d/<adopter>/%s", [path, want])
}

# METADATA
# title: CIS mappings are named for their cloud and version
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some path, doc in valid
	want := sprintf("%s-%s.yaml", [doc.cloud, doc.version])
	not endswith(path, concat("", ["/", want]))
	msg := sprintf("%s: is for %s %s, so its name must be %s", [path, doc.cloud, doc.version, want])
}

# METADATA
# title: CIS items are answered once
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some path, doc in valid
	some i, a in doc.items
	some j, b in doc.items
	i < j
	a.id == b.id
	msg := sprintf("%s: item %s is listed twice", [path, a.id])
}

# METADATA
# title: Every CIS Level 1 item has an answer
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some path, doc in valid
	count(doc.items) != doc.level1_items
	msg := sprintf("%s: has %d items, but level1_items says the benchmark has %d", [path, count(doc.items), doc.level1_items])
}

# METADATA
# title: CIS items credited to the catalog name a control
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some path, doc in valid
	some item in doc.items
	item.status == "catalog"
	not by_id[item.control]
	msg := sprintf("%s: item %s: control %s isn't in compliance/controls.yaml", [path, item.id, item.control])
}

# METADATA
# title: CIS items credited to the catalog are enforced where they say
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some path, doc in valid
	some item in doc.items
	item.status == "catalog"
	by_id[item.control]
	not enforced(item, doc.cloud)
	msg := sprintf("%s: item %s: no %s rule that runs under cis-level1 enforces %s on %s yet", [path, item.id, item.layer, item.control, doc.cloud])
}

# The rule must run on a stack with only this profile on: a soc2 rule doesn't
# count.
enforced(item, cloud) if {
	some r in input.rules
	r.layer == item.layer
	item.control in r.controls
	cloud in r.clouds
	runs_under_cis(object.get(r, "profiles", null))
}

runs_under_cis(null)

runs_under_cis([])

runs_under_cis(list) if "cis-level1" in list

# Clusters on the profile, each with the cloud it runs on.
clusters contains {"label": sprintf("%s %s", [stack, name]), "config": config} if {
	some stack, s in input.stacks
	some name, config in s.components.terraform
	not object.get(config, ["metadata", "type"], "") == "abstract"
	config.settings.compliance["cis-level1"] == true
	data.stack.cluster.is_cluster with input as config
}

# aws/eks says its cloud; a fork's acme/eks-nodes needs settings.cloud.
cloud_of(config) := cloud if {
	some cloud in ["aws", "azure", "gcp"]
	startswith(object.get(config, ["metadata", "component"], object.get(config, "component", "")), concat("", [cloud, "/"]))
} else := config.settings.cloud

# METADATA
# title: Clusters on the CIS profile have a mapping for their cloud
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some c in clusters
	cloud := cloud_of(c.config)
	not mapped(cloud)
	msg := sprintf("%s: is on the cis-level1 profile, but no valid mapping for %v is in compliance/cis.d/ (D13)", [c.label, cloud])
}

# METADATA
# title: The cloud of a cluster on the CIS profile is known
# custom:
#   controls: [CC5.2, control-enforcement]
deny contains msg if {
	some c in clusters
	not cloud_of(c.config)
	msg := sprintf("%s: set settings.cloud to aws, azure or gcp, so its CIS mapping can be found (D13)", [c.label])
}

mapped(cloud) if {
	some doc in valid
	doc.cloud == cloud
}
