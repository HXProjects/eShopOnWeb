targetScope = 'resourceGroup'

@minLength(1)
@maxLength(20)
param environmentName string

param location string = resourceGroup().location
param location2 string

@secure()
param sqlAdminPassword string

@secure()
@minLength(16)
@maxLength(128)
param sqlAppPassword string

param sqlEntraAdminName string
param sqlEntraAdminObjectId string
param orderNotificationRecipient string = ''
param gmailConnectionName string = ''
param enableOrderFailureNotifications bool = false

var resourceToken = toLower(environmentName)
var tags = {
  'azd-env-name': environmentName
}
var configureOrderFailureNotifications = !empty(gmailConnectionName)
var orderReservationsQueueName = 'order-reservations'
var quotedSqlAppPassword = replace(sqlAppPassword, '"', '""')
var catalogConnectionString = 'Server=tcp:${sqlServer.properties.fullyQualifiedDomainName},1433;Database=${catalogDatabase.name};User ID=eshop_app;Password="${quotedSqlAppPassword}";Encrypt=True;TrustServerCertificate=False;'
var identityConnectionString = 'Server=tcp:${sqlServer.properties.fullyQualifiedDomainName},1433;Database=${identityDatabase.name};User ID=eshop_app;Password="${quotedSqlAppPassword}";Encrypt=True;TrustServerCertificate=False;'

resource databaseKeyVault 'Microsoft.KeyVault/vaults@2023-07-01' = {
  name: 'kv-${uniqueString(resourceGroup().id, environmentName)}'
  location: location
  tags: tags
  properties: {
    tenantId: tenant().tenantId
    sku: {
      family: 'A'
      name: 'standard'
    }
    enableRbacAuthorization: false
    accessPolicies: []
  }
}

resource catalogConnectionSecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: databaseKeyVault
  name: 'CatalogConnection'
  properties: {
    value: catalogConnectionString
  }
}

resource identityConnectionSecret 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: databaseKeyVault
  name: 'IdentityConnection'
  properties: {
    value: identityConnectionString
  }
}

resource sqlServer 'Microsoft.Sql/servers@2023-08-01' = {
  name: 'sql-${uniqueString(resourceGroup().id, environmentName)}'
  location: location
  tags: tags
  properties: {
    administratorLogin: 'sqladmin'
    administratorLoginPassword: sqlAdminPassword
    version: '12.0'
    minimalTlsVersion: '1.2'
    publicNetworkAccess: 'Enabled'
  }
}

resource sqlEntraAdministrator 'Microsoft.Sql/servers/administrators@2023-08-01' = {
  parent: sqlServer
  name: 'ActiveDirectory'
  properties: {
    administratorType: 'ActiveDirectory'
    login: sqlEntraAdminName
    sid: sqlEntraAdminObjectId
    tenantId: tenant().tenantId
  }
}

resource catalogDatabase 'Microsoft.Sql/servers/databases@2023-08-01' = {
  parent: sqlServer
  name: 'CatalogDb'
  location: location
  tags: tags
  sku: {
    name: 'Basic'
    tier: 'Basic'
  }
}

resource identityDatabase 'Microsoft.Sql/servers/databases@2023-08-01' = {
  parent: sqlServer
  name: 'IdentityDb'
  location: location
  tags: tags
  sku: {
    name: 'Basic'
    tier: 'Basic'
  }
}

resource logAnalyticsWorkspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'log-${resourceToken}'
  location: location2
  tags: tags
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
  }
}

resource applicationInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: 'appi-publicapi-${resourceToken}'
  location: location2
  tags: tags
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: logAnalyticsWorkspace.id
  }
}

resource deliveryCosmosAccount 'Microsoft.DocumentDB/databaseAccounts@2024-05-15' = {
  name: 'cosmos-${uniqueString(resourceGroup().id, environmentName)}'
  location: location
  tags: tags
  kind: 'GlobalDocumentDB'
  properties: {
    databaseAccountOfferType: 'Standard'
    capabilities: [
      {
        name: 'EnableServerless'
      }
    ]
    locations: [
      {
        locationName: location
        failoverPriority: 0
      }
    ]
    consistencyPolicy: {
      defaultConsistencyLevel: 'Session'
    }
    disableLocalAuth: true
  }
}

resource deliveryDatabase 'Microsoft.DocumentDB/databaseAccounts/sqlDatabases@2024-05-15' = {
  parent: deliveryCosmosAccount
  name: 'delivery'
  properties: {
    resource: {
      id: 'delivery'
    }
  }
}

resource deliveryOrdersContainer 'Microsoft.DocumentDB/databaseAccounts/sqlDatabases/containers@2024-05-15' = {
  parent: deliveryDatabase
  name: 'orders'
  properties: {
    resource: {
      id: 'orders'
      partitionKey: {
        paths: [
          '/id'
        ]
        kind: 'Hash'
      }
    }
  }
}

resource deliveryOrdersRoleAssignment 'Microsoft.DocumentDB/databaseAccounts/sqlRoleAssignments@2024-05-15' = {
  parent: deliveryCosmosAccount
  name: guid(deliveryCosmosAccount.id, orderItemsReserver.name, 'delivery-orders-contributor')
  properties: {
    principalId: orderItemsReserver.outputs.identityPrincipalId
    roleDefinitionId: '${deliveryCosmosAccount.id}/sqlRoleDefinitions/00000000-0000-0000-0000-000000000002'
    scope: '${deliveryCosmosAccount.id}/dbs/${deliveryDatabase.name}/colls/${deliveryOrdersContainer.name}'
  }
}

resource orderStorage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: 'st${uniqueString(resourceGroup().id)}'
  location: location
  tags: tags
  sku: {
    name: 'Standard_LRS'
  }
  kind: 'StorageV2'
  properties: {
    accessTier: 'Hot'
    allowBlobPublicAccess: false
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
  }
}

resource orderStorageBlobService 'Microsoft.Storage/storageAccounts/blobServices@2023-01-01' = {
  parent: orderStorage
  name: 'default'
}

resource orderReservationsContainer 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-01-01' = {
  parent: orderStorageBlobService
  name: 'order-reservations'
  properties: {
    publicAccess: 'None'
  }
}

var orderStorageConnectionString = 'DefaultEndpointsProtocol=https;AccountName=${orderStorage.name};AccountKey=${orderStorage.listKeys().keys[0].value};EndpointSuffix=${environment().suffixes.storage}'

resource orderReservationsNamespace 'Microsoft.ServiceBus/namespaces@2024-01-01' = {
  name: 'sb-${uniqueString(resourceGroup().id, environmentName)}'
  location: location
  tags: tags
  sku: {
    name: 'Basic'
    tier: 'Basic'
  }
}

resource orderReservationsSendPolicy 'Microsoft.ServiceBus/namespaces/authorizationRules@2024-01-01' = {
  parent: orderReservationsNamespace
  name: 'order-reservations-send'
  properties: {
    rights: [
      'Send'
    ]
  }
}

resource orderReservationsListenPolicy 'Microsoft.ServiceBus/namespaces/authorizationRules@2024-01-01' = {
  parent: orderReservationsNamespace
  name: 'order-reservations-listen'
  properties: {
    rights: [
      'Listen'
    ]
  }
}

resource orderReservationsQueue 'Microsoft.ServiceBus/namespaces/queues@2024-01-01' = {
  parent: orderReservationsNamespace
  name: orderReservationsQueueName
  properties: {
    maxDeliveryCount: 1
  }
}

module functionPlan '../core/host/appserviceplan.bicep' = {
  name: 'appserviceplan1'
  params: {
    name: 'plan-1-${resourceToken}'
    location: location
    tags: tags
    sku: {
      name: 'S1'
    }
  }
}

module orderItemsReserver '../core/host/appservice.bicep' = {
  name: 'orderItemsReserver'
  params: {
    managedIdentity: true
    name: 'app-oir-${resourceToken}'
    location: location
    tags: union(tags, { 'azd-service-name': 'orderItemsReserver' })
    appServicePlanId: functionPlan.outputs.id
    runtimeName: 'dotnet-isolated'
    runtimeVersion: '10.0'
    kind: 'functionapp'
    appSettings: {
      FUNCTIONS_EXTENSION_VERSION: '~4'
      FUNCTIONS_WORKER_RUNTIME: 'dotnet-isolated'
      AzureWebJobsStorage: orderStorageConnectionString
      Cosmos__Endpoint: deliveryCosmosAccount.properties.documentEndpoint
      Cosmos__DatabaseName: deliveryDatabase.name
      Cosmos__ContainerName: deliveryOrdersContainer.name
      WEBSITE_RUN_FROM_PACKAGE: '1'
    }
  }
}

module orderDetailsReserver '../core/host/appservice.bicep' = {
  name: 'orderDetailsReserver'
  params: {
    managedIdentity: true
    name: 'app-odr-${resourceToken}'
    location: location
    tags: union(tags, { 'azd-service-name': 'orderDetailsReserver' })
    appServicePlanId: functionPlan.outputs.id
    runtimeName: 'dotnet-isolated'
    runtimeVersion: '10.0'
    kind: 'functionapp'
    appSettings: {
      FUNCTIONS_EXTENSION_VERSION: '~4'
      FUNCTIONS_WORKER_RUNTIME: 'dotnet-isolated'
      AzureWebJobsStorage: orderStorageConnectionString
      WEBSITE_RUN_FROM_PACKAGE: '1'
      ServiceBusConnection: orderReservationsListenPolicy.listKeys().primaryConnectionString
      OrderReservationsQueue: orderReservationsQueueName
      OrderReservationsBlobConnection: orderStorageConnectionString
      OrderReservationsBlobContainer: orderReservationsContainer.name
    }
  }
}

resource orderNotificationGmailConnection 'Microsoft.Web/connections@2016-06-01' existing = if (configureOrderFailureNotifications) {
  name: gmailConnectionName
}

resource orderNotificationServiceBusConnection 'Microsoft.Web/connections@2016-06-01' = {
  name: 'order-notification-servicebus'
  location: location
  properties: {
    displayName: 'order-notification-servicebus'
    api: {
      id: subscriptionResourceId('Microsoft.Web/locations/managedApis', location, 'servicebus')
    }
    parameterValues: {
      connectionString: orderReservationsListenPolicy.listKeys().primaryConnectionString
    }
  }
}

resource orderFailureNotification 'Microsoft.Logic/workflows@2019-05-01' = {
  name: 'logic-order-failure-${resourceToken}'
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    state: (configureOrderFailureNotifications && !empty(orderNotificationRecipient) && enableOrderFailureNotifications) ? 'Enabled' : 'Disabled'
    parameters: {
      '$connections': {
        value: union({
          servicebus: {
            connectionId: orderNotificationServiceBusConnection.id
            connectionName: orderNotificationServiceBusConnection.name
            id: subscriptionResourceId('Microsoft.Web/locations/managedApis', location, 'servicebus')
          }
        }, configureOrderFailureNotifications ? {
          gmail: {
            connectionId: orderNotificationGmailConnection!.id
            connectionName: orderNotificationGmailConnection!.name
            id: subscriptionResourceId('Microsoft.Web/locations/managedApis', location, 'gmail')
          }
        } : {})
      }
    }
    definition: {
      '$schema': 'https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#'
      contentVersion: '1.0.0.0'
      parameters: {
        '$connections': {
          type: 'Object'
          defaultValue: {}
        }
      }
      triggers: {
        When_dead_letter_message_received: {
          type: 'ApiConnection'
          recurrence: {
            frequency: 'Minute'
            interval: 1
          }
          inputs: {
            host: {
              connection: {
                name: '@parameters(\'$connections\')[\'servicebus\'][\'connectionId\']'
              }
            }
            method: 'get'
            path: '/@{encodeURIComponent(\'${orderReservationsQueueName}\')}/messages/head/peek'
            queries: {
              queueType: 'DeadLetter'
            }
          }
        }
      }
      actions: configureOrderFailureNotifications ? {
        Send_order_failure_email: {
          type: 'ApiConnection'
          runAfter: {}
          inputs: {
            host: {
              connection: {
                name: '@parameters(\'$connections\')[\'gmail\'][\'connectionId\']'
              }
            }
            method: 'post'
            path: '/v2/Mail'
            body: {
              To: orderNotificationRecipient
              Subject: 'Order reservation failed - manual processing required'
              Body: '''
                <p>The order request could not be saved to Blob Storage. Please process it manually.</p>
                <pre>@{replace(replace(replace(base64ToString(triggerBody()?['ContentData']), '&', '&amp;'), '<', '&lt;'), '>', '&gt;')}</pre>
                '''
              Importance: 'High'
            }
          }
        }
        Complete_dead_letter_message: {
          type: 'ApiConnection'
          runAfter: {
            Send_order_failure_email: [
              'Succeeded'
            ]
          }
          inputs: {
            host: {
              connection: {
                name: '@parameters(\'$connections\')[\'servicebus\'][\'connectionId\']'
              }
            }
            method: 'delete'
            path: '/@{encodeURIComponent(\'${orderReservationsQueueName}\')}/messages/complete'
            queries: {
              lockToken: '@triggerBody()?[\'LockToken\']'
              queueType: 'DeadLetter'
            }
          }
        }
      } : {
        Gmail_setup_pending: {
          type: 'Compose'
          runAfter: {}
          inputs: 'Keep this workflow disabled. Create and authorize a Gmail BYOA connection in Designer, then rerun provisioning with its resource name to install the email and message-completion actions.'
        }
      }
      outputs: {}
    }
  }
}

module containerHosting './main.bicep' = {
  name: 'container-hosting'
  params: {
    environmentName: resourceToken
    location: location2
    sqlServerName: sqlServer.name
    keyVaultName: databaseKeyVault.name
    applicationInsightsName: applicationInsights.name
  }
}

output DEPLOYMENT_MODEL string = 'containers'
output LOCATION string = location2
output REGISTRY_NAME string = containerHosting.outputs.registryName
output LOGIN_SERVER string = containerHosting.outputs.loginServer
output WEB_NAME string = containerHosting.outputs.webName
output API_NAME string = containerHosting.outputs.apiName
output WEB_URL string = containerHosting.outputs.webUrl
output PUBLICAPI_URL string = containerHosting.outputs.apiUrl
output SQL_SERVER_FQDN string = sqlServer.properties.fullyQualifiedDomainName
output SQL_SERVER_NAME string = sqlServer.name
output SQL_CATALOG_DATABASE string = catalogDatabase.name
output SQL_IDENTITY_DATABASE string = identityDatabase.name
output KEY_VAULT_NAME string = databaseKeyVault.name
output CATALOG_CONNECTION_REFERENCE string = '@Microsoft.KeyVault(SecretUri=${catalogConnectionSecret.properties.secretUriWithVersion})'
output IDENTITY_CONNECTION_REFERENCE string = '@Microsoft.KeyVault(SecretUri=${identityConnectionSecret.properties.secretUriWithVersion})'
output APPLICATION_INSIGHTS_NAME string = applicationInsights.name
output SERVICE_BUS_NAMESPACE string = orderReservationsNamespace.name
output ORDER_RESERVATIONS_QUEUE string = orderReservationsQueue.name
output ORDER_ITEMS_FUNCTION_NAME string = orderItemsReserver.outputs.name
output ORDER_DETAILS_FUNCTION_NAME string = orderDetailsReserver.outputs.name
