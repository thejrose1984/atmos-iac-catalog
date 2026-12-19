# Entry point Atmos runs (stacks/mixins/policy.yaml). Atmos needs the package
# name `atmos` and the set `errors`; the rules are in rules/.
package atmos

import data.stack.cis_level1
import data.stack.kubernetes
import data.stack.profiles
import data.stack.secrets
import data.stack.soc2
import rego.v1

errors contains msg if some msg in secrets.deny

errors contains msg if some msg in soc2.deny

errors contains msg if some msg in kubernetes.deny

errors contains msg if some msg in profiles.deny

errors contains msg if some msg in cis_level1.deny
