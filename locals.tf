locals {
  role_definition_resource_substring = "/providers/Microsoft.Authorization/roleDefinitions"
}

# Private endpoint application security group associations
locals {
  private_endpoint_application_security_group_associations = { for assoc in flatten([
    for pe_k, pe_v in var.private_endpoints : [
      for asg_k, asg_v in pe_v.application_security_group_associations : {
        asg_key         = asg_k
        pe_key          = pe_k
        asg_resource_id = asg_v
      }
    ]
  ]) : "${assoc.pe_key}-${assoc.asg_key}" => assoc }
}

locals {
  managed_identities = {
    system_assigned_user_assigned = (var.managed_identities.system_assigned || length(var.managed_identities.user_assigned_resource_ids) > 0) ? {
      this = {
        type                       = var.managed_identities.system_assigned && length(var.managed_identities.user_assigned_resource_ids) > 0 ? "SystemAssigned, UserAssigned" : length(var.managed_identities.user_assigned_resource_ids) > 0 ? "UserAssigned" : "SystemAssigned"
        user_assigned_resource_ids = var.managed_identities.user_assigned_resource_ids
      }
    } : {}
    system_assigned = var.managed_identities.system_assigned ? {
      this = {
        type = "SystemAssigned"
      }
    } : {}
    user_assigned = length(var.managed_identities.user_assigned_resource_ids) > 0 ? {
      this = {
        type                       = "UserAssigned"
        user_assigned_resource_ids = var.managed_identities.user_assigned_resource_ids
      }
    } : {}
  }
}

# Always-on soft delete covers both cloud (softDeleteState) and hybrid (enhancedSecurityState)
# workloads, so both must be sent as "AlwaysON" in the same request. Both fields are extensible
# enums: a mis-cased value, or softDeleteState "AlwaysON" without enhancedSecurityState "AlwaysON",
# is accepted by ARM without error and silently leaves the vault's soft delete state unchanged.
# "AlwaysOn" is accepted for backwards compatibility and normalised to the API value.
locals {
  soft_delete_always_on = contains(["AlwaysON", "AlwaysOn"], var.soft_delete_enabled)
  soft_delete_settings = {
    softDeleteState                 = local.soft_delete_always_on ? "AlwaysON" : var.soft_delete_enabled
    enhancedSecurityState           = local.soft_delete_always_on ? "AlwaysON" : (local.vault_requires_full_settings ? var.soft_delete_enabled : null)
    softDeleteRetentionPeriodInDays = var.soft_delete_enabled == "Disabled" ? null : var.soft_delete_retention_period_in_days != null ? var.soft_delete_retention_period_in_days : (local.vault_requires_full_settings ? 14 : null)
  }
}

# API version 2026-05-01 adds the immutability configuration, which Azure requires on every update of a vault
# that has one, and rejects updates that omit enhancedSecurityState or the soft delete retention period.
# Always-on soft delete is silently ignored before API version 2025-08-01, so it also selects 2026-05-01.
# Otherwise the default stays 2024-10-01 because Azure only accepts new vaults with soft delete Enabled
# or Disabled before API version 2025-08-01.
locals {
  vault_default_resource_type = "Microsoft.RecoveryServices/vaults@2024-10-01"
  vault_resource_type = (
    var.resource_types.recoveryservices_vaults == local.vault_default_resource_type && (var.immutability_configuration != null || local.soft_delete_always_on)
    ? "Microsoft.RecoveryServices/vaults@2026-05-01"
    : var.resource_types.recoveryservices_vaults
  )
  vault_requires_full_settings = sort(["2026-05-01", split("@", local.vault_resource_type)[1]])[0] == "2026-05-01"
  immutability_configuration = var.immutability == "Disabled" ? null : (
    var.immutability_configuration != null ? var.immutability_configuration : (
      local.vault_requires_full_settings ? { type = "AsPerPolicy", duration_in_days = null } : null
    )
  )
}

locals {
  managed_private_endpoints = {
    for k, v in var.private_endpoints : k => v
    if var.private_endpoints_manage_dns_zone_group
  }
  unmanaged_private_endpoints = {
    for k, v in var.private_endpoints : k => v
    if !var.private_endpoints_manage_dns_zone_group
  }
}
