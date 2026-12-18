data "azuread_client_config" "current" {}

data "azurerm_subscription" "current" {}

data "azuread_application_published_app_ids" "well_known" {}

data "azuread_service_principal" "msgraph" {
  client_id = data.azuread_application_published_app_ids.well_known.result["MicrosoftGraph"]
}

resource "azurerm_resource_group" "crossplane" {
  name     = "rg-crossplane"
  location = var.location
}

resource "azuread_application" "crossplane" {
  display_name = "crossplane-homelab"
  owners       = [data.azuread_client_config.current.object_id]

  required_resource_access {
    resource_app_id = data.azuread_application_published_app_ids.well_known.result["MicrosoftGraph"]

    resource_access {
      id   = data.azuread_service_principal.msgraph.app_role_ids["Application.ReadWrite.OwnedBy"]
      type = "Role"
    }
  }
}

resource "azuread_service_principal" "crossplane" {
  client_id = azuread_application.crossplane.client_id
  owners    = [data.azuread_client_config.current.object_id]
}

# admin consent: only apps it owns itself
resource "azuread_app_role_assignment" "graph" {
  app_role_id         = data.azuread_service_principal.msgraph.app_role_ids["Application.ReadWrite.OwnedBy"]
  principal_object_id = azuread_service_principal.crossplane.object_id
  resource_object_id  = data.azuread_service_principal.msgraph.object_id
}

resource "azurerm_role_assignment" "contributor" {
  scope                = azurerm_resource_group.crossplane.id
  role_definition_name = "Contributor"
  principal_id         = azuread_service_principal.crossplane.object_id
  principal_type       = "ServicePrincipal"
}

data "azurerm_role_definition" "assignable" {
  for_each = toset(var.assignable_roles)
  name     = each.value
  scope    = data.azurerm_subscription.current.id
}

locals {
  assignable_role_ids = join(", ", [for r in data.azurerm_role_definition.assignable : r.role_definition_id])
}

# may only grant or remove the roles in var.assignable_roles
resource "azurerm_role_assignment" "rbac_admin" {
  scope                = azurerm_resource_group.crossplane.id
  role_definition_name = "Role Based Access Control Administrator"
  principal_id         = azuread_service_principal.crossplane.object_id
  principal_type       = "ServicePrincipal"
  condition_version    = "2.0"
  condition            = <<-EOT
    (
      (!(ActionMatches{'Microsoft.Authorization/roleAssignments/write'}))
      OR
      (@Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.assignable_role_ids}})
    )
    AND
    (
      (!(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'}))
      OR
      (@Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.assignable_role_ids}})
    )
  EOT
}

resource "azurerm_consumption_budget_resource_group" "crossplane" {
  name              = "crossplane"
  resource_group_id = azurerm_resource_group.crossplane.id
  amount            = var.monthly_budget_eur
  time_grain        = "Monthly"

  time_period {
    start_date = "2026-12-01T00:00:00Z"
  }

  notification {
    enabled        = true
    threshold      = 80
    operator       = "GreaterThan"
    threshold_type = "Forecasted"
    contact_roles  = ["Owner"]
  }
}
