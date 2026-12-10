from web.features.administrators import actions as administrators
from web.features.applications import actions as applications
from web.features.audit import actions as audit
from web.features.config import actions as config
from web.features.members import actions as members
from web.features.organizations import actions as organizations
from web.features.roles import actions as roles
from web.features.tenants import actions as tenants
from web.features.users import actions as users

FEATURES = (tenants, applications, users, members, organizations, roles, config, audit, administrators)

READ_ACTIONS = {
    name: action for feature in FEATURES for name, action in feature.READ_ACTIONS.items()
}
WRITE_ACTIONS = {
    name: action for feature in FEATURES for name, action in feature.WRITE_ACTIONS.items()
}

DETAIL_ACTIONS = {
    name: action
    for feature in FEATURES
    for name, action in getattr(feature, "DETAIL_ACTIONS", {}).items()
}

FORM_OPERATIONS = {name: action.form for name, action in WRITE_ACTIONS.items() if action.form is not None}
