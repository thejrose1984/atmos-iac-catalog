# The exceptions files (ADR 0001, D6): compliance/exceptions.yaml and an
# adopter's compliance/exceptions.d/*.yaml. Fails malformed and expired entries.
#
# Input (scripts/policy.sh exceptions builds it):
#   {"today": "2026-12-17", "controls": {...}, "files": [{"path", "content"}]}
package ci.exceptions

import rego.v1

parsed := {f.path: yaml.unmarshal(f.content) | some f in input.files}

entries contains {"path": path, "n": n, "e": e} if {
	some path, doc in parsed
	some n, e in doc.exceptions
	is_object(e)
}

# A rule of its own: a failed lookup nested inside `not` would drop the whole
# check instead of failing the file.
readable(path) if is_array(parsed[path].exceptions)

control_ids := {c.id | some c in input.controls.controls}

common := {"id", "kind", "owner", "controls", "created", "expires", "reason"}

# Extra fields each kind needs. `gap` is any other accepted gap.
kinds := {
	"vulnerability": {"images", "vulnerabilities"},
	"secret-in-state": {"component", "address", "attribute", "no_alternative", "compensating_controls"},
	"emulator-gap": {"emulator", "component", "address", "attribute", "issue"},
	"gap": set(),
}

lists := {"controls", "images", "vulnerabilities", "compensating_controls"}

label(x) := sprintf("%s: %v", [x.path, object.get(x.e, "id", sprintf("entry %d", [x.n + 1]))])

day(value) := time.parse_ns("2006-01-02", value) if regex.match(`^\d{4}-\d{2}-\d{2}$`, value)

filled(name, value) if {
	name in lists
	is_array(value)
	count(value) > 0
	every item in value {
		is_string(item)
		trim_space(item) != ""
	}
}

filled(name, value) if {
	not name in lists
	is_string(value)
	trim_space(value) != ""
}

# METADATA
# title: Exceptions files parse
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some f in input.files
	not readable(f.path)
	msg := sprintf("%s: needs a top-level `exceptions` list", [f.path])
}

# METADATA
# title: Exceptions are maps
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some path, doc in parsed
	some n, e in doc.exceptions
	not is_object(e)
	msg := sprintf("%s: entry %d must be a map of fields", [path, n + 1])
}

# YAML keeps the last of two equal keys without an error, so an entry could
# look different from what is enforced. OPA can't see the duplicate, so count
# each key in the text and compare it with what was parsed.
# A quoted key needs no space after its colon; a bare one does, or a bracket.
written(content, name) := count(regex.find_n(
	sprintf(`(?m)(^|[\s{,])(["']%s["']\s*:|%s\s*:([\s\[\]{},]|$))`, [name, name]),
	regex.replace(content, `(?m)^\s*#.*$`, ""), -1,
))

kept(_, "exceptions") := 1

kept(path, name) := count([1 | some x in entries; x.path == path; name in object.keys(x.e)]) if name != "exceptions"

# METADATA
# title: Exceptions files have no duplicate keys
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some f in input.files
	readable(f.path)
	some name in (({"exceptions"} | common) | union({fields | some fields in kinds}))
	written(f.content, name) != kept(f.path, name)
	msg := sprintf("%s: `%s:` is written %d times but read %d times; remove the duplicate key, or reword text that contains it", [f.path, name, written(f.content, name), kept(f.path, name)])
}

# METADATA
# title: Exceptions have a known kind
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some x in entries
	not object.get(x.e, "kind", "") in object.keys(kinds)
	msg := sprintf("%s: kind must be one of %s", [label(x), concat(", ", sort(object.keys(kinds)))])
}

# METADATA
# title: Exceptions have an owner, controls, dates, a reason and their kind's fields
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some x in entries
	some name in (common | object.get(kinds, object.get(x.e, "kind", ""), set()))
	not filled(name, object.get(x.e, name, null))
	msg := sprintf("%s: %s is missing, empty or the wrong type", [label(x), name])
}

# METADATA
# title: Exceptions have no unknown fields
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some x in entries
	some name in (object.keys(x.e) - (common | kinds[x.e.kind]))
	msg := sprintf("%s: unknown field %s", [label(x), name])
}

# METADATA
# title: Emulator gaps link the upstream issue
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some x in entries
	x.e.kind == "emulator-gap"
	not regex.match(`^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/issues/[0-9]+$`, object.get(x.e, "issue", ""))
	msg := sprintf("%s: issue must be the upstream GitHub issue's URL", [label(x)])
}

# METADATA
# title: Exception owners are GitHub users or teams
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some x in entries
	is_string(x.e.owner)
	not regex.match(`^@[A-Za-z0-9-]+(/[A-Za-z0-9_.-]+)?$`, x.e.owner)
	msg := sprintf("%s: owner must be a GitHub @user or @org/team", [label(x)])
}

# METADATA
# title: Exceptions name controls that exist
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some x in entries
	some id in x.e.controls
	not id in control_ids
	msg := sprintf("%s: control %v isn't in compliance/controls.yaml", [label(x), id])
}

# METADATA
# title: Exception IDs are unique
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some x in entries
	some y in entries
	x.e.id == y.e.id
	[x.path, x.n] != [y.path, y.n]
	msg := sprintf("%s: id is used more than once", [label(x)])
}

# METADATA
# title: Exception dates are real dates
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some x in entries
	some name in ["created", "expires"]
	not day(x.e[name])
	msg := sprintf("%s: %s must be a date, YYYY-MM-DD", [label(x), name])
}

# METADATA
# title: Exceptions aren't dated in the future
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some x in entries
	day(x.e.created) > day(input.today)
	msg := sprintf("%s: created is in the future", [label(x)])
}

# METADATA
# title: Exceptions expire within a year
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some x in entries
	day(x.e.expires) > time.add_date(day(x.e.created), 1, 0, 0)
	msg := sprintf("%s: expires more than a year after created", [label(x)])
}

# METADATA
# title: Expired exceptions fail
# custom:
#   controls: [CC5.2, exception-management]
deny contains msg if {
	some x in entries
	day(x.e.expires) <= day(input.today)
	msg := sprintf("%s: expired on %s; fix the gap or renew it in a reviewed PR", [label(x), x.e.expires])
}
