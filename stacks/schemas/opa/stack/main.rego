# Entry point Atmos runs (stacks/mixins/policy.yaml). Atmos needs the package
# name `atmos` and the set `errors`; the rules are in rules/.
package atmos

import data.stack.secrets
import data.stack.soc2
import rego.v1

errors contains msg if some msg in secrets.deny

errors contains msg if some msg in soc2.deny
