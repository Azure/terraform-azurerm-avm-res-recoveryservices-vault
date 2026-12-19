# Unit tests for the Recovery Services Vault module.
#
# These tests use provider mocking so they require no Azure credentials and run
# quickly.  They focus on two things:
#
# 1. The vault is managed as `azapi_resource.this` (the target address of the
#    `moved` block that migrates state from v0.x `azurerm_recovery_services_vault.this`).
#
# 2. Key optional features (locks, role assignments, diagnostic settings) are
#    conditionally created or omitted as expected.
#
# To run (using the ./avm wrapper script at the repository root, which runs
# commands inside the AVM-managed container):
#   PORCH_NO_TUI=1 ./avm tf-test-unit

mock_provider "azapi" {
  mock_data "azapi_client_config" {
    defaults = {
      subscription_id          = "00000000-0000-0000-0000-000000000000"
      tenant_id                = "00000000-0000-0000-0000-000000000001"
      subscription_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000"
    }
  }
  mock_resource "azapi_resource" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.RecoveryServices/vaults/rsv-test-001"
    }
  }
}

mock_provider "time" {}

# ---------------------------------------------------------------------------
# Shared variable defaults applied to every run block.
# ---------------------------------------------------------------------------
variables {
  location            = "eastus"
  name                = "rsv-test-001"
  resource_group_name = "rg-test"
  sku                 = "RS0"
}

# ---------------------------------------------------------------------------
# run: vault_at_correct_state_address
#
# Verifies that the vault is managed by `azapi_resource.this`, which is the
# target of the `moved` block.  When a caller upgrades from module v0.x
# (where the vault lived at `azurerm_recovery_services_vault.this`), Terraform
# will move the existing state entry to this address rather than destroying and
# recreating the resource.
# ---------------------------------------------------------------------------
run "vault_at_correct_state_address" {
  command = apply

  assert {
    condition     = can(azapi_resource.this)
    error_message = "The vault must be managed as azapi_resource.this – this is the target address of the v0.x -> v1.x moved block. If this resource is absent, upgrades from v0.x will destroy existing vaults."
  }

  assert {
    condition     = azapi_resource.this.name == var.name
    error_message = "The vault name should match the value supplied via var.name."
  }

  assert {
    condition     = azapi_resource.this.type == "Microsoft.RecoveryServices/vaults@2024-10-01"
    error_message = "The vault must be declared as a Microsoft.RecoveryServices/vaults AzAPI resource."
  }
}

# ---------------------------------------------------------------------------
# run: no_lock_by_default
#
# The management lock is optional (var.lock defaults to null).  Verify that no
# lock is created when the variable is not set.
# ---------------------------------------------------------------------------
run "no_lock_by_default" {
  command = apply

  assert {
    condition     = length(azapi_resource.lock) == 0
    error_message = "No management lock should be created when var.lock is null."
  }
}

# ---------------------------------------------------------------------------
# run: lock_created_when_configured
#
# When var.lock is provided a lock resource must be created.
# ---------------------------------------------------------------------------
run "lock_created_when_configured" {
  command = apply

  variables {
    lock = {
      kind = "CanNotDelete"
      name = "lock-rsv-test"
    }
  }

  assert {
    condition     = length(azapi_resource.lock) == 1
    error_message = "A management lock should be created when var.lock is supplied."
  }

  assert {
    condition     = azapi_resource.lock[0].body.properties.level == "CanNotDelete"
    error_message = "The lock level should match the value supplied via var.lock.kind."
  }
}

# ---------------------------------------------------------------------------
# run: no_role_assignments_by_default
#
# Role assignments are optional.  Verify none are created when not requested.
# ---------------------------------------------------------------------------
run "no_role_assignments_by_default" {
  command = apply

  assert {
    condition     = length(azapi_resource.role_assignments) == 0
    error_message = "No role assignments should be created when var.role_assignments is empty."
  }
}

# ---------------------------------------------------------------------------
# run: telemetry_enabled_by_default
#
# AVM modules must emit telemetry unless explicitly disabled.
# ---------------------------------------------------------------------------
run "telemetry_enabled_by_default" {
  command = apply

  assert {
    condition     = can(azapi_resource.telemetry)
    error_message = "Telemetry resource should be created when enable_telemetry is true (default)."
  }
}

# ---------------------------------------------------------------------------
# run: cmk_requires_managed_identity
#
# CMK encryption requires a managed identity configuration.
# ---------------------------------------------------------------------------
run "cmk_requires_managed_identity" {
  command = plan

  variables {
    customer_managed_key = {
      key_vault_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.KeyVault/vaults/kv-test"
      key_name              = "https://kv-test.vault.azure.net/keys/key1/00000000000000000000000000000000"
    }
  }

  expect_failures = [var.customer_managed_key]
}

# ---------------------------------------------------------------------------
# run: cmk_allows_system_assigned_identity
#
# CMK should be allowed without customer_managed_key.user_assigned_identity
# when the vault has a system-assigned managed identity enabled.
# ---------------------------------------------------------------------------
run "cmk_allows_system_assigned_identity" {
  command = plan

  variables {
    managed_identities = {
      system_assigned = true
    }
    customer_managed_key = {
      key_vault_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.KeyVault/vaults/kv-test"
      key_name              = "https://kv-test.vault.azure.net/keys/key1/00000000000000000000000000000000"
    }
  }
}

# ---------------------------------------------------------------------------
# run: cmk_allows_user_assigned_identity_when_attached
#
# CMK should be allowed when a user-assigned identity is provided and that same
# identity is attached to the vault via managed_identities.user_assigned_resource_ids.
# ---------------------------------------------------------------------------
run "cmk_allows_user_assigned_identity_when_attached" {
  command = plan

  variables {
    managed_identities = {
      user_assigned_resource_ids = [
        "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/uai-test"
      ]
    }
    customer_managed_key = {
      key_vault_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.KeyVault/vaults/kv-test"
      key_name              = "https://kv-test.vault.azure.net/keys/key1/00000000000000000000000000000000"
      user_assigned_identity = {
        resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/uai-test"
      }
    }
  }
}

# ---------------------------------------------------------------------------
# run: cmk_user_assigned_identity_must_be_attached
#
# If customer_managed_key.user_assigned_identity is provided, it must also be
# listed in managed_identities.user_assigned_resource_ids.
# ---------------------------------------------------------------------------
run "cmk_user_assigned_identity_must_be_attached" {
  command = plan

  variables {
    customer_managed_key = {
      key_vault_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.KeyVault/vaults/kv-test"
      key_name              = "https://kv-test.vault.azure.net/keys/key1/00000000000000000000000000000000"
      user_assigned_identity = {
        resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/uai-test"
      }
    }
  }

  expect_failures = [var.customer_managed_key]
}

# ---------------------------------------------------------------------------
# run: import_null_identity_ignored
#
# Verifies that the vault resource sets ignore_null_property = true so that
# a null `identity` in the body (when no managed identity is configured) is
# not treated as "remove identity" during plan/apply.
#
# Without this setting, importing a vault whose identity was set or
# auto-assigned by Azure would produce a PUT body without the identity field,
# causing a 400 ManagedIdentityDetailsNotPresent error from the Azure API.
# ---------------------------------------------------------------------------
run "import_null_identity_ignored" {
  command = apply

  assert {
    condition     = azapi_resource.this.ignore_null_property == true
    error_message = "ignore_null_property must be true so that a null identity body property is not treated as a request to remove Azure-assigned identities. Without this, importing a vault causes a 400 ManagedIdentityDetailsNotPresent error."
  }
}

# ---------------------------------------------------------------------------
# run: soft_delete_enabled_by_default
#
# The default soft delete state must be "Enabled".
# ---------------------------------------------------------------------------
run "soft_delete_enabled_by_default" {
  command = apply

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.softDeleteSettings.softDeleteState == "Enabled"
    error_message = "Soft delete state should default to 'Enabled'."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.softDeleteSettings.enhancedSecurityState == null
    error_message = "Enhanced security state should not be sent unless always-on soft delete is enabled."
  }
}

# ---------------------------------------------------------------------------
# run: soft_delete_disabled
#
# Verifies that soft delete can be set to "Disabled".
# ---------------------------------------------------------------------------
run "soft_delete_disabled" {
  command = apply

  variables {
    soft_delete_enabled = "Disabled"
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.softDeleteSettings.softDeleteState == "Disabled"
    error_message = "Soft delete state should be 'Disabled' when set to 'Disabled'."
  }
}

# ---------------------------------------------------------------------------
# run: soft_delete_always_on
#
# Verifies that always-on soft delete sends "AlwaysON" for both softDeleteState
# (cloud) and enhancedSecurityState (hybrid). ARM silently ignores softDeleteState
# "AlwaysON" unless enhancedSecurityState is "AlwaysON" in the same request.
# ---------------------------------------------------------------------------
run "soft_delete_always_on" {
  command = apply

  variables {
    soft_delete_enabled = "AlwaysON"
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.softDeleteSettings.softDeleteState == "AlwaysON"
    error_message = "Soft delete state should be 'AlwaysON' when always-on soft delete is enabled."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.softDeleteSettings.enhancedSecurityState == "AlwaysON"
    error_message = "Enhanced security state should be 'AlwaysON' when always-on soft delete is enabled."
  }
}

# ---------------------------------------------------------------------------
# run: soft_delete_always_on_legacy_casing
#
# The deprecated "AlwaysOn" alias must normalise to the API value "AlwaysON"
# for both fields so existing callers keep working.
# ---------------------------------------------------------------------------
run "soft_delete_always_on_legacy_casing" {
  command = apply

  variables {
    soft_delete_enabled = "AlwaysOn"
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.softDeleteSettings.softDeleteState == "AlwaysON"
    error_message = "The 'AlwaysOn' alias should normalise softDeleteState to the API enum value 'AlwaysON'."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.softDeleteSettings.enhancedSecurityState == "AlwaysON"
    error_message = "The 'AlwaysOn' alias should also set enhancedSecurityState to 'AlwaysON'."
  }
}

# ---------------------------------------------------------------------------
# run: soft_delete_invalid_value
#
# Verifies that an invalid value for soft_delete_enabled is rejected.
# ---------------------------------------------------------------------------
run "soft_delete_invalid_value" {
  command = plan

  variables {
    soft_delete_enabled = "Invalid"
  }

  expect_failures = [var.soft_delete_enabled]
}

# ---------------------------------------------------------------------------
# run: default_api_version_keeps_legacy_body
#
# Azure only accepts new vaults with always-on soft delete from API version
# 2025-08-01, so the default stays on 2024-10-01 and the request body keeps its
# shape: no immutability configuration, no enhancedSecurityState, no retention.
# ---------------------------------------------------------------------------
run "default_api_version_keeps_legacy_body" {
  command = apply

  assert {
    condition     = azapi_resource.this.type == "Microsoft.RecoveryServices/vaults@2024-10-01"
    error_message = "The vault should default to API version 2024-10-01."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.immutabilitySettings.state == "Unlocked"
    error_message = "Immutability should default to Unlocked."
  }

  assert {
    condition     = !can(azapi_resource.this.body.properties.securitySettings.immutabilitySettings.configuration)
    error_message = "The immutability configuration should not be sent with API version 2024-10-01."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.softDeleteSettings.softDeleteRetentionPeriodInDays == null
    error_message = "The retention period should not be sent unless it is set or the API version requires it."
  }
}

# ---------------------------------------------------------------------------
# run: immutability_configuration_uses_current_api_version
#
# An immutability configuration needs API version 2026-05-01. That version also
# requires enhancedSecurityState and the soft delete retention period on updates.
# ---------------------------------------------------------------------------
run "immutability_configuration_uses_current_api_version" {
  command = apply

  variables {
    immutability_configuration = {
      type = "AsPerPolicy"
    }
  }

  assert {
    condition     = azapi_resource.this.type == "Microsoft.RecoveryServices/vaults@2026-05-01"
    error_message = "Setting immutability_configuration should select API version 2026-05-01."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.immutabilitySettings.configuration.type == "AsPerPolicy"
    error_message = "The configuration type should match var.immutability_configuration.type."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.immutabilitySettings.configuration.durationInDays == null
    error_message = "AsPerPolicy must not send durationInDays."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.softDeleteSettings.enhancedSecurityState == "Enabled"
    error_message = "enhancedSecurityState should mirror the soft delete state on API version 2026-05-01."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.softDeleteSettings.softDeleteRetentionPeriodInDays == 14
    error_message = "The retention period should default to 14 days on API version 2026-05-01."
  }
}

# ---------------------------------------------------------------------------
# run: always_on_soft_delete_uses_current_api_version
#
# Azure silently ignores always-on soft delete before API version 2025-08-01.
# ---------------------------------------------------------------------------
run "always_on_soft_delete_uses_current_api_version" {
  command = apply

  variables {
    soft_delete_enabled = "AlwaysON"
  }

  assert {
    condition     = azapi_resource.this.type == "Microsoft.RecoveryServices/vaults@2026-05-01"
    error_message = "Always-on soft delete should select API version 2026-05-01."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.softDeleteSettings.softDeleteRetentionPeriodInDays == 14
    error_message = "The retention period should be sent on API version 2026-05-01."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.immutabilitySettings.configuration.type == "AsPerPolicy"
    error_message = "AsPerPolicy should be sent by default on API version 2026-05-01."
  }
}
# ---------------------------------------------------------------------------
# run: immutability_time_based_configuration
# ---------------------------------------------------------------------------
run "immutability_time_based_configuration" {
  command = apply

  variables {
    immutability = "Locked"
    immutability_configuration = {
      type             = "TimeBased"
      duration_in_days = 90
    }
    soft_delete_retention_period_in_days = 60
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.immutabilitySettings.state == "Locked"
    error_message = "The immutability state should match var.immutability."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.immutabilitySettings.configuration.durationInDays == 90
    error_message = "TimeBased should send durationInDays."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.softDeleteSettings.softDeleteRetentionPeriodInDays == 60
    error_message = "The retention period should match var.soft_delete_retention_period_in_days."
  }
}

# ---------------------------------------------------------------------------
# run: api_version_override_adds_immutability_configuration
#
# Callers that already override the vault API version to 2026-05-01 or later get
# a request the API accepts without setting immutability_configuration.
# ---------------------------------------------------------------------------
run "api_version_override_adds_immutability_configuration" {
  command = apply

  variables {
    resource_types = {
      recoveryservices_vaults = "Microsoft.RecoveryServices/vaults@2026-11-01"
    }
  }

  assert {
    condition     = azapi_resource.this.type == "Microsoft.RecoveryServices/vaults@2026-11-01"
    error_message = "The resource_types override should be used."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.immutabilitySettings.configuration.type == "AsPerPolicy"
    error_message = "AsPerPolicy should be sent by default on API version 2026-05-01 or later."
  }

  assert {
    condition     = azapi_resource.this.body.properties.securitySettings.softDeleteSettings.softDeleteRetentionPeriodInDays == 14
    error_message = "The retention period should be sent on API version 2026-05-01 or later."
  }
}

# ---------------------------------------------------------------------------
# run: immutability_disabled_omits_configuration
#
# The API rejects a configuration type or duration when immutability is Disabled.
# ---------------------------------------------------------------------------
run "immutability_disabled_omits_configuration" {
  command = apply

  variables {
    immutability = "Disabled"
    immutability_configuration = {
      type = "AsPerPolicy"
    }
  }

  assert {
    condition     = !can(azapi_resource.this.body.properties.securitySettings.immutabilitySettings.configuration)
    error_message = "No configuration should be sent when immutability is Disabled."
  }
}

# ---------------------------------------------------------------------------
# run: immutability_time_based_requires_duration
# ---------------------------------------------------------------------------
run "immutability_time_based_requires_duration" {
  command = plan

  variables {
    immutability_configuration = {
      type = "TimeBased"
    }
  }

  expect_failures = [var.immutability_configuration]
}

# ---------------------------------------------------------------------------
# run: immutability_as_per_policy_rejects_duration
# ---------------------------------------------------------------------------
run "immutability_as_per_policy_rejects_duration" {
  command = plan

  variables {
    immutability_configuration = {
      type             = "AsPerPolicy"
      duration_in_days = 30
    }
  }

  expect_failures = [var.immutability_configuration]
}

# ---------------------------------------------------------------------------
# run: soft_delete_retention_period_out_of_range
# ---------------------------------------------------------------------------
run "soft_delete_retention_period_out_of_range" {
  command = plan

  variables {
    soft_delete_retention_period_in_days = 13
  }

  expect_failures = [var.soft_delete_retention_period_in_days]
}
# ---------------------------------------------------------------------------
# run: monitoring_alerts_defaults
#
# Replication and failover alerts default to "Disabled", job failure alerts to
# "Enabled".
# ---------------------------------------------------------------------------
run "monitoring_alerts_defaults" {
  command = apply

  assert {
    condition     = azapi_resource.this.body.properties.monitoringSettings.azureMonitorAlertSettings.alertsForAllReplicationIssues == "Disabled"
    error_message = "Alerts for all replication issues should default to 'Disabled'."
  }

  assert {
    condition     = azapi_resource.this.body.properties.monitoringSettings.azureMonitorAlertSettings.alertsForAllFailoverIssues == "Disabled"
    error_message = "Alerts for all failover issues should default to 'Disabled'."
  }
}

# ---------------------------------------------------------------------------
# run: monitoring_alerts_enabled
#
# Verifies that replication and failover alerts can be enabled.
# ---------------------------------------------------------------------------
run "monitoring_alerts_enabled" {
  command = apply

  variables {
    alerts_for_all_replication_issues_enabled = true
    alerts_for_all_failover_issues_enabled    = true
  }

  assert {
    condition     = azapi_resource.this.body.properties.monitoringSettings.azureMonitorAlertSettings.alertsForAllReplicationIssues == "Enabled"
    error_message = "Alerts for all replication issues should be 'Enabled' when alerts_for_all_replication_issues_enabled is true."
  }

  assert {
    condition     = azapi_resource.this.body.properties.monitoringSettings.azureMonitorAlertSettings.alertsForAllFailoverIssues == "Enabled"
    error_message = "Alerts for all failover issues should be 'Enabled' when alerts_for_all_failover_issues_enabled is true."
  }
}

# ---------------------------------------------------------------------------
# run: resource_guard_operation_requests_applied
#
# Verifies that Resource Guard operation request IDs are passed through to the
# vault properties when supplied.
# ---------------------------------------------------------------------------
run "resource_guard_operation_requests_applied" {
  command = apply

  variables {
    resource_guard_operation_requests = [
      "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-guard/providers/Microsoft.DataProtection/resourceGuards/rg1/modifyEncryptionSettings/default"
    ]
  }

  assert {
    condition     = length(azapi_resource.this.body.properties.resourceGuardOperationRequests) == 1
    error_message = "Expected one Resource Guard operation request ID to be set on the vault properties."
  }

  assert {
    condition     = azapi_resource.this.body.properties.resourceGuardOperationRequests[0] == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-guard/providers/Microsoft.DataProtection/resourceGuards/rg1/modifyEncryptionSettings/default"
    error_message = "The supplied Resource Guard operation request ID should be passed through unchanged."
  }
}

# ---------------------------------------------------------------------------
# run: resource_guard_association_created
#
# Verifies that Resource Guard association is created when resource_guard_id
# is supplied.
# ---------------------------------------------------------------------------
run "resource_guard_association_created" {
  command = apply

  variables {
    resource_guard_association_enabled = true
    resource_guard_id                  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-guard/providers/Microsoft.DataProtection/resourceGuards/rg-guard-01"
  }

  assert {
    condition     = azapi_resource.resource_guard_association[0].parent_id == azapi_resource.this.id
    error_message = "Resource Guard association parent_id should match the vault resource ID."
  }

  assert {
    condition     = azapi_resource.resource_guard_association[0].body.properties.resourceGuardResourceId == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-guard/providers/Microsoft.DataProtection/resourceGuards/rg-guard-01"
    error_message = "Resource Guard association resource_guard_id should match the supplied variable."
  }
}

# ---------------------------------------------------------------------------
# run: no_resource_guard_association_by_default
#
# Verifies that no Resource Guard association is created when resource_guard_id
# is not supplied.
# ---------------------------------------------------------------------------
run "no_resource_guard_association_by_default" {
  command = plan

  assert {
    condition     = length(azapi_resource.resource_guard_association) == 0
    error_message = "No Resource Guard association should be created when resource_guard_id is not supplied."
  }
}

# ---------------------------------------------------------------------------
# run: unmanaged_private_endpoints_omit_dns_zone_group
#
# When callers manage private DNS zone groups outside the module, the private
# module must omit private DNS zone group actions entirely.
# This avoids update calls that can fail for Recovery Services Vault private
# endpoints when centrally managed DNS zone groups are attached separately.
# ---------------------------------------------------------------------------
run "unmanaged_private_endpoints_omit_dns_zone_group" {
  command = apply

  variables {
    private_endpoints_manage_dns_zone_group = false
    private_endpoints = {
      backup = {
        subnet_resource_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Network/virtualNetworks/vnet-test/subnets/snet-test"
        subresource_name              = "AzureBackup"
        private_dns_zone_resource_ids = ["/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-dns/providers/Microsoft.Network/privateDnsZones/privatelink.test.windowsazure.com"]
        application_security_group_associations = {
          asg = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Network/applicationSecurityGroups/asg-test"
        }
      }
    }
  }

  assert {
    condition     = length(azapi_resource.private_endpoint_managed_dns_zone_groups) == 0
    error_message = "Managed private endpoint resources should not be created when var.private_endpoints_manage_dns_zone_group is false."
  }

  assert {
    condition     = length(azapi_resource.private_endpoint_unmanaged_dns_zone_groups) == 1
    error_message = "Exactly one unmanaged private endpoint should be created when DNS zone groups are managed externally."
  }

  assert {
    condition     = length(azapi_resource_action.private_dns_zone_group) == 0
    error_message = "Unmanaged private endpoints must not manage private DNS zone groups even when private DNS zone IDs are supplied."
  }

  assert {
    condition     = azapi_resource.private_endpoint_unmanaged_dns_zone_groups["backup"].body.properties.applicationSecurityGroups[0].id == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Network/applicationSecurityGroups/asg-test"
    error_message = "Private endpoint ASG associations must target the unmanaged private endpoint resource when DNS zone groups are managed externally."
  }
}

# ---------------------------------------------------------------------------
# run: managed_private_endpoints_include_dns_zone_group
#
# When the module manages private DNS zone groups (default), the managed
# private endpoint resource and its private DNS zone group action must be
# created when DNS zone IDs are supplied. The unmanaged resource must be absent.
#
# This complements the unmanaged_private_endpoints_omit_dns_zone_group test
# and ensures the two exclusive resource types are not created concurrently,
# which would trigger overlapping ARM operations on the same
# privateDnsZoneGroups/default resource (CanceledAndSupersededDueToAnotherOperation).
# ---------------------------------------------------------------------------
run "managed_private_endpoints_include_dns_zone_group" {
  command = apply

  variables {
    private_endpoints_manage_dns_zone_group = true
    private_endpoints = {
      backup = {
        subnet_resource_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Network/virtualNetworks/vnet-test/subnets/snet-test"
        subresource_name              = "AzureBackup"
        private_dns_zone_resource_ids = ["/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-dns/providers/Microsoft.Network/privateDnsZones/privatelink.test.windowsazure.com"]
      }
    }
  }

  assert {
    condition     = length(azapi_resource.private_endpoint_managed_dns_zone_groups) == 1
    error_message = "Exactly one managed private endpoint should be created when var.private_endpoints_manage_dns_zone_group is true."
  }

  assert {
    condition     = length(azapi_resource.private_endpoint_unmanaged_dns_zone_groups) == 0
    error_message = "Unmanaged private endpoint resources must not be created when var.private_endpoints_manage_dns_zone_group is true."
  }

  assert {
    condition     = length(azapi_resource_action.private_dns_zone_group) == 1
    error_message = "Managed private endpoints must create a private DNS zone group when private DNS zone IDs are supplied."
  }

  assert {
    condition     = azapi_resource_action.private_dns_zone_group["backup"].body.properties.privateDnsZoneConfigs[0].properties.privateDnsZoneId == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-dns/providers/Microsoft.Network/privateDnsZones/privatelink.test.windowsazure.com"
    error_message = "The private DNS zone group must contain the configured private DNS zone ID."
  }
}

run "managed_private_endpoints_sequence_and_unique_defaults" {
  command = apply

  variables {
    private_endpoints_manage_dns_zone_group = true
    private_endpoints = {
      backup = {
        subnet_resource_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Network/virtualNetworks/vnet-test/subnets/snet-test"
        subresource_name              = "AzureBackup"
        private_dns_zone_resource_ids = ["/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-dns/providers/Microsoft.Network/privateDnsZones/privatelink.test.windowsazure.com"]
      }
      site_recovery = {
        subnet_resource_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.Network/virtualNetworks/vnet-test/subnets/snet-test"
        subresource_name              = "AzureSiteRecovery"
        private_dns_zone_resource_ids = ["/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-dns/providers/Microsoft.Network/privateDnsZones/privatelink.siterecovery.windowsazure.com"]
      }
    }

  }

  assert {
    condition     = azapi_resource.private_endpoint_managed_dns_zone_groups["backup"].name == "pep-${var.name}-backup" && azapi_resource.private_endpoint_managed_dns_zone_groups["site_recovery"].name == "pep-${var.name}-site_recovery"
    error_message = "When multiple managed private endpoints are configured without explicit names, default names must include the map key to avoid collisions."
  }

  assert {
    condition     = azapi_resource.private_endpoint_managed_dns_zone_groups["backup"].body.properties.privateLinkServiceConnections[0].name == "pse-${var.name}-backup" && azapi_resource.private_endpoint_managed_dns_zone_groups["site_recovery"].body.properties.privateLinkServiceConnections[0].name == "pse-${var.name}-site_recovery"
    error_message = "When multiple managed private endpoints are configured without explicit private service connection names, defaults must include the map key to avoid collisions."
  }
}

run "workload_daily_full_uses_retention_weekly_monthly_yearly_config" {
  command = apply

  variables {
    workload_backup_policy = {
      daily_full = {
        name          = "pol-rsv-saph-vault-01"
        workload_type = "SAPHanaDatabase"
        settings = {
          time_zone           = "Pacific Standard Time"
          compression_enabled = false
        }
        backup_frequency = "Daily"
        protection_policy = {
          full = {
            policy_type           = "Full"
            retention_daily_count = 15
            backup = {
              time     = "22:00"
              weekdays = ["Monday"]
            }
            retention_weekly = {
              count    = 10
              weekdays = ["Saturday"]
            }
            retention_monthly = {
              count    = 10
              weekdays = ["Saturday"]
              weeks    = ["First"]
            }
            retention_yearly = {
              count    = 10
              months   = ["January"]
              weekdays = ["Sunday"]
              weeks    = ["Last"]
            }
          }
        }
      }
    }
  }

  assert {
    condition     = module.recovery_workload_policy["daily_full"].body.properties.subProtectionPolicy[0].retentionPolicy.weeklySchedule != null
    error_message = "weeklySchedule should be set when retention_weekly is configured, even when backup_frequency is Daily."
  }

  assert {
    condition     = contains(module.recovery_workload_policy["daily_full"].body.properties.subProtectionPolicy[0].retentionPolicy.monthlySchedule.retentionScheduleWeekly.daysOfTheWeek, "Saturday") && !contains(module.recovery_workload_policy["daily_full"].body.properties.subProtectionPolicy[0].retentionPolicy.monthlySchedule.retentionScheduleWeekly.daysOfTheWeek, "Monday")
    error_message = "Monthly retention weekly days should come from retention_monthly.weekdays, not backup.weekdays."
  }

  assert {
    condition     = module.recovery_workload_policy["daily_full"].body.properties.subProtectionPolicy[0].retentionPolicy.monthlySchedule.retentionScheduleFormatType == "Weekly"
    error_message = "Monthly retention schedule format should be Weekly when retention_monthly.weekdays is set."
  }

  assert {
    condition     = contains(module.recovery_workload_policy["daily_full"].body.properties.subProtectionPolicy[0].retentionPolicy.yearlySchedule.retentionScheduleWeekly.daysOfTheWeek, "Sunday") && !contains(module.recovery_workload_policy["daily_full"].body.properties.subProtectionPolicy[0].retentionPolicy.yearlySchedule.retentionScheduleWeekly.daysOfTheWeek, "Monday")
    error_message = "Yearly retention weekly days should come from retention_yearly.weekdays, not backup.weekdays."
  }

  assert {
    condition     = module.recovery_workload_policy["daily_full"].body.properties.subProtectionPolicy[0].retentionPolicy.yearlySchedule.retentionScheduleFormatType == "Weekly"
    error_message = "Yearly retention schedule format should be Weekly when retention_yearly.weekdays is set."
  }
}

run "workload_daily_full_uses_monthdays_for_daily_monthly_yearly_retention" {
  command = apply

  variables {
    workload_backup_policy = {
      daily_full_monthdays = {
        name          = "pol-rsv-saph-vault-02"
        workload_type = "SAPHanaDatabase"
        settings = {
          time_zone           = "Pacific Standard Time"
          compression_enabled = false
        }
        backup_frequency = "Daily"
        protection_policy = {
          full = {
            policy_type           = "Full"
            retention_daily_count = 15
            backup = {
              time = "22:00"
            }
            retention_monthly = {
              count     = 10
              monthdays = [3, 10]
            }
            retention_yearly = {
              count     = 10
              months    = ["January"]
              monthdays = [20]
            }
          }
        }
      }
    }
  }

  assert {
    condition     = module.recovery_workload_policy["daily_full_monthdays"].body.properties.subProtectionPolicy[0].retentionPolicy.monthlySchedule.retentionScheduleFormatType == "Daily"
    error_message = "Monthly retention schedule format should be Daily when retention_monthly.monthdays is set."
  }

  assert {
    condition     = module.recovery_workload_policy["daily_full_monthdays"].body.properties.subProtectionPolicy[0].retentionPolicy.monthlySchedule.retentionScheduleWeekly == null
    error_message = "Monthly retention weekly schedule should be null when retention_monthly.weekdays is not set."
  }

  assert {
    condition     = module.recovery_workload_policy["daily_full_monthdays"].body.properties.subProtectionPolicy[0].retentionPolicy.yearlySchedule.retentionScheduleFormatType == "Daily"
    error_message = "Yearly retention schedule format should be Daily when retention_yearly.monthdays is set."
  }

  assert {
    condition     = module.recovery_workload_policy["daily_full_monthdays"].body.properties.subProtectionPolicy[0].retentionPolicy.yearlySchedule.retentionScheduleWeekly == null
    error_message = "Yearly retention weekly schedule should be null when retention_yearly.weekdays is not set."
  }
}

# ---------------------------------------------------------------------------
# run: file_share_hourly_policy_parses_without_error
#
# Regression test for the v1.1.8 duplicate `is_hourly` local bug in
# modules/file_share_policy/main.tf.  On the buggy code Terraform would emit
# "Attribute redefined" and refuse to plan; the fix removes the duplicate.
# This run exercises the hourly path end-to-end and verifies that:
#   - the schedule policy type is set to Hourly
#   - the hourlySchedule block is populated with the configured interval
# ---------------------------------------------------------------------------
run "file_share_hourly_policy_parses_without_error" {
  command = apply

  variables {
    file_share_backup_policy = {
      hourly = {
        name      = "pol-rsv-fileshare-hourly-001"
        timezone  = "UTC"
        frequency = "Hourly"
        backup = {
          time = "06:00"
          hourly = {
            interval        = 4
            start_time      = "06:00"
            window_duration = 12
          }
        }
        retention_daily = 7
      }
    }
  }

  assert {
    condition     = module.recovery_services_vault_file_share_policy["hourly"].body.properties.schedulePolicy.scheduleRunFrequency == "Hourly"
    error_message = "scheduleRunFrequency should be Hourly for an hourly file share backup policy."
  }

  assert {
    condition     = module.recovery_services_vault_file_share_policy["hourly"].body.properties.schedulePolicy.hourlySchedule.interval == 4
    error_message = "hourlySchedule.interval should match the configured backup interval."
  }

  assert {
    condition     = module.recovery_services_vault_file_share_policy["hourly"].body.properties.schedulePolicy.hourlySchedule.scheduleWindowDuration == 12
    error_message = "hourlySchedule.scheduleWindowDuration should match the configured window_duration."
  }
}

# ---------------------------------------------------------------------------
# run: workload_protected_item_addressing_and_body
#
# The workload (SQL Server on Azure VM) protection is composed of a
# `VMAppContainer` protection container registration and one protected item per
# selected database.  Both resource names are constructed by the module from the
# supplied virtual machine ID and database selection, so verify:
#   - the container name follows `VMAppContainer;Compute;<rg>;<vm>`
#   - the container is created under the `Azure` backup fabric of the vault
#   - protected items are addressed by the caller supplied map key and named
#     `<workload type>;<sql instance>;<database>`
#   - the protected item body carries the workload policy ID and the source VM
# ---------------------------------------------------------------------------
run "workload_protected_item_addressing_and_body" {
  command = apply

  variables {
    backup_protected_workload = {
      sqlvm1 = {
        source_vm_id                = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-sql/providers/Microsoft.Compute/virtualMachines/vm-sql-001"
        workload_backup_policy_name = "pol-rsv-workload-vault-001"
        protected_databases = {
          master = {
            server_name   = "MSSQLSERVER"
            database_name = "master"
          }
          model = {
            server_name               = "MSSQLSERVER"
            database_name             = "model"
            workload_backup_policy_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.RecoveryServices/vaults/rsv-test-001/backupPolicies/pol-rsv-workload-vault-002"
          }
        }
      }
    }
  }

  assert {
    condition     = module.backup_protected_workload["sqlvm1"].resource.name == "VMAppContainer;Compute;rg-sql;vm-sql-001"
    error_message = "The protection container should be named VMAppContainer;Compute;<vm resource group>;<vm name>."
  }

  assert {
    condition     = endswith(module.backup_protected_workload["sqlvm1"].resource.parent_id, "/backupFabrics/Azure")
    error_message = "The protection container should be registered under the Azure backup fabric of the vault."
  }

  assert {
    condition     = module.backup_protected_workload["sqlvm1"].resource.body.properties.containerType == "VMAppContainer"
    error_message = "The protection container type should be VMAppContainer for a workload registration."
  }

  assert {
    condition     = module.backup_protected_workload["sqlvm1"].resource.body.properties.workloadType == "SQLDataBase"
    error_message = "The protection container workload type should be SQLDataBase when protecting SQLDataBase items."
  }

  assert {
    condition     = module.backup_protected_workload["sqlvm1"].inquire_filter == "workloadType eq 'SQLDataBase'"
    error_message = "The inquiry workload filter should use SQLDataBase."
  }

  assert {
    condition     = module.backup_protected_workload["sqlvm1"].protected_item_names["master"] == "SQLDataBase;MSSQLSERVER;master"
    error_message = "The protected item should be named <workload type>;<sql instance name>;<database name>."
  }

  assert {
    condition     = module.backup_protected_workload["sqlvm1"].protected_items["master"].body.properties.protectedItemType == "AzureVmWorkloadSQLDatabase"
    error_message = "SQLDataBase workloads should be protected as AzureVmWorkloadSQLDatabase protected items."
  }

  assert {
    condition     = module.backup_protected_workload["sqlvm1"].protected_items["master"].body.properties.sourceResourceId == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-sql/providers/Microsoft.Compute/virtualMachines/vm-sql-001"
    error_message = "The protected item should reference the virtual machine hosting the database."
  }

  assert {
    condition     = endswith(module.backup_protected_workload["sqlvm1"].protected_items["master"].body.properties.policyId, "/backupPolicies/pol-rsv-workload-vault-001")
    error_message = "The protected item should be associated with the workload policy of this vault."
  }

  assert {
    condition     = endswith(module.backup_protected_workload["sqlvm1"].protected_items["model"].body.properties.policyId, "/backupPolicies/pol-rsv-workload-vault-002")
    error_message = "A per database workload_backup_policy_id should override the vault policy name."
  }
}

# ---------------------------------------------------------------------------
# run: no_workload_protection_by_default
#
# var.backup_protected_workload defaults to null, so no container registration
# or protected item should be created for callers that do not use the feature.
# ---------------------------------------------------------------------------
run "no_workload_protection_by_default" {
  command = apply

  assert {
    condition     = length(module.backup_protected_workload) == 0
    error_message = "No workload protection should be created when var.backup_protected_workload is null."
  }
}

# ---------------------------------------------------------------------------
# run: workload_source_vm_id_must_be_a_virtual_machine
#
# The container name is derived from the virtual machine resource ID, so a
# non virtual machine ID must be rejected at plan time rather than producing an
# invalid container name.
# ---------------------------------------------------------------------------
run "workload_source_vm_id_must_be_a_virtual_machine" {
  command = plan

  variables {
    backup_protected_workload = {
      sqlvm1 = {
        source_vm_id                = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-sql/providers/Microsoft.Sql/servers/sql-001"
        workload_backup_policy_name = "pol-rsv-workload-vault-001"
        protected_databases = {
          master = {
            server_name   = "MSSQLSERVER"
            database_name = "master"
          }
        }
      }
    }
  }

  expect_failures = [var.backup_protected_workload]
}

# ---------------------------------------------------------------------------
# run: protected_item_bodies_omit_read_only_properties
#
# `friendlyName`, `virtualMachineId` and `workloadType` are read-only on
# protected items. Sending them makes the AzAPI embedded schema validation fail
# at plan time, so the protected VM and file share bodies must only carry the
# writable properties.
# ---------------------------------------------------------------------------
run "protected_item_bodies_omit_read_only_properties" {
  command = apply

  variables {
    backup_protected_vm = {
      vm1 = {
        source_vm_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-vm/providers/Microsoft.Compute/virtualMachines/vm-001"
        vm_backup_policy_name = "pol-rsv-vm-001"
        sleep_timer           = "0s"
      }
    }
    backup_protected_file_share = {
      share1 = {
        source_storage_account_id     = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-st/providers/Microsoft.Storage/storageAccounts/st001"
        backup_file_share_policy_name = "pol-rsv-fs-001"
        source_file_share_name        = "share01"
        sleep_timer                   = "0s"
      }
    }
  }

  override_data {
    target = module.backup_protected_file_share["share1"].data.azapi_resource_list.protectable_items
    values = {
      output = {
        value = [
          {
            name = "azurefileshare;share01"
            properties = {
              friendlyName                = "share01"
              parentContainerFriendlyName = "st001"
            }
          }
        ]
      }
    }
  }

  override_data {
    target = module.backup_protected_file_share["share1"].data.azapi_resource_list.protected_items
    values = {
      output = {
        value = []
      }
    }
  }

  assert {
    condition     = length(setintersection(keys(module.backup_protected_vm["vm1"].resource.body.properties), ["friendlyName", "virtualMachineId", "workloadType"])) == 0
    error_message = "The protected VM body must not set the read-only friendlyName, virtualMachineId or workloadType properties."
  }

  assert {
    condition     = module.backup_protected_vm["vm1"].resource.body.properties.sourceResourceId == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-vm/providers/Microsoft.Compute/virtualMachines/vm-001"
    error_message = "The protected VM body should still reference the source virtual machine."
  }

  assert {
    condition     = !contains(keys(module.backup_protected_file_share["share1"].resource.body.properties), "workloadType")
    error_message = "The protected file share body must not set the read-only workloadType property."
  }
}
