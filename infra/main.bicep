targetScope = 'resourceGroup'

@minLength(1)
@maxLength(40)
@description('Name suffix for all resources. Must be globally unique (App Service / Traffic Manager DNS names); lowercase letters, digits and hyphens.')
param environmentName string

@minLength(1)
@description('Primary location for Web #1')
param location string = resourceGroup().location

@minLength(1)
@description('Secondary location for Web #2')
param location2 string
@secure()
@description('Administrator password for Azure SQL')
param sqlAdminPassword string

@secure()
@minLength(16)
@maxLength(128)
@description('Password for the eshop_app database user used by the running applications.')
param sqlAppPassword string

@description('Display name of the Microsoft Entra principal that administers Azure SQL.')
param sqlEntraAdminName string

@description('Object ID of the Microsoft Entra principal that administers Azure SQL.')
param sqlEntraAdminObjectId string

@description('Email address for order-reservation failure notifications. Set before testing email delivery.')
param orderNotificationRecipient string = ''

@description('Resource name of an existing authorized Gmail API connection in this resource group and primary location. Leave empty to create a disabled workflow for Gmail setup.')
param gmailConnectionName string = ''

@description('Enable order failure emails only after Gmail is authorized and a recipient is configured.')
param enableOrderFailureNotifications bool = false

@description('Create Service Bus role assignments. Requires permission to assign Azure roles.')
param assignServiceBusRoles bool = false

var configureOrderFailureNotifications = !empty(gmailConnectionName)

resource orderNotificationGmailConnection 'Microsoft.Web/connections@2016-06-01' existing = if (configureOrderFailureNotifications) {
  name: gmailConnectionName
}

resource orderNotificationServiceBusConnection 'Microsoft.Web/connections@2016-06-01' = {
  name: 'order-notification-servicebus'
  location: location
  properties: {
    displayName: 'order-notification-servicebus'
    api: {
      id: subscriptionResourceId(
        'Microsoft.Web/locations/managedApis',
        location,
        'servicebus'
      )
    }
    parameterValues: {
      connectionString: orderReservationsListenPolicy.listKeys().primaryConnectionString
    }
  }
}


var token = uniqueString(resourceGroup().id, environmentName)
var registryName = 'acr${token}'
var publicApiImage = 'DOCKER|${registry.properties.loginServer}/eshoppublicapi:latest'
var publicApiContainerSettings = {
  WEBSITES_PORT: '8080'
  WEBSITES_ENABLE_APP_SERVICE_STORAGE: 'false'
  DOCKER_REGISTRY_SERVER_URL: 'https://${registry.properties.loginServer}'
  DOCKER_REGISTRY_SERVER_USERNAME: registry.listCredentials().username
  DOCKER_REGISTRY_SERVER_PASSWORD: registry.listCredentials().passwords[0].value
}

var tags = {
  'azd-env-name': environmentName
}

resource registry 'Microsoft.ContainerRegistry/registries@2023-07-01' = {
  name: registryName
  location: location2
  tags: tags
  sku: {
    name: 'Basic'
  }
  properties: {
    adminUserEnabled: true
    publicNetworkAccess: 'Enabled'
  }
}

/*
var commonSettings = {
  ASPNETCORE_ENVIRONMENT: 'Production'
  ASPNETCORE_URLS: 'http://+:8080'
  ASPNETCORE_FORWARDEDHEADERS_ENABLED: 'true'
  WEBSITES_PORT: '8080'
  WEBSITES_ENABLE_APP_SERVICE_STORAGE: 'true'
  UseOnlyInMemoryDatabase: 'false'
  UseVault: 'false'
  InitializeDatabaseOnStartup: 'false'
  baseUrls__apiBase: '${apiUrl}/api/'
  Logging__LogLevel__Default: 'Information'
  Logging__LogLevel__Microsoft: 'Warning'
  'Logging__LogLevel__Microsoft.Hosting.Lifetime': 'Information'
  APPLICATIONINSIGHTS_CONNECTION_STRING: deployApps ? applicationInsights.properties.ConnectionString : ''
}
*/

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
            id: subscriptionResourceId(
              'Microsoft.Web/locations/managedApis',
              location,
              'servicebus'
            )
          }
        }, configureOrderFailureNotifications ? {
          gmail: {
            connectionId: orderNotificationGmailConnection!.id
            connectionName: orderNotificationGmailConnection!.name
            id: subscriptionResourceId(
              'Microsoft.Web/locations/managedApis',
              location,
              'gmail'
            )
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

var abbrs = loadJsonContent('./abbreviations.json')
var resourceToken = toLower(environmentName)
var quotedSqlAppPassword = replace(sqlAppPassword, '"', '""')
var catalogConnectionString = 'Server=tcp:${sqlServer.properties.fullyQualifiedDomainName},1433;Database=${catalogDatabase.name};User ID=eshop_app;Password="${quotedSqlAppPassword}";Encrypt=True;TrustServerCertificate=False;'
var identityConnectionString = 'Server=tcp:${sqlServer.properties.fullyQualifiedDomainName},1433;Database=${identityDatabase.name};User ID=eshop_app;Password="${quotedSqlAppPassword}";Encrypt=True;TrustServerCertificate=False;'

resource databaseKeyVault 'Microsoft.KeyVault/vaults@2023-07-01' = {
  name: 'kv-${uniqueString(resourceGroup().id, environmentName)}'
  location: location
  tags: tags
  properties:{
    tenantId: tenant().tenantId
    sku: {
      family: 'A'
      name: 'standard'
    }
    enableRbacAuthorization: false
    accessPolicies:[]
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

var catalogConnectionReference = '@Microsoft.KeyVault(SecretUri=${catalogConnectionSecret.properties.secretUriWithVersion})'
var identityConnectionReference = '@Microsoft.KeyVault(SecretUri=${identityConnectionSecret.properties.secretUriWithVersion})'

resource databaseKeyVaultAccessPolicies 'Microsoft.KeyVault/vaults/accessPolicies@2023-07-01' = {
  parent: databaseKeyVault
  name: 'add'
  properties: {
    accessPolicies: [
      {
        tenantId: tenant().tenantId
        objectId: web1.outputs.identityPrincipalId
        permissions:{
          secrets: [
            'get'
          ]
        }
      }
      {
        tenantId: tenant().tenantId
        objectId: web2.outputs.identityPrincipalId
        permissions:{
          secrets: [
            'get'
          ]
        }
      }
      {
        tenantId: tenant().tenantId
        objectId: publicApi.outputs.identityPrincipalId
        permissions: {
          secrets: [
            'get'
          ]
        }
      }
      {
        tenantId: tenant().tenantId
        objectId: web1StagingSlot.identity.principalId
        permissions: {
          secrets: [
            'get'
          ]
        }
      }
      {
        tenantId: tenant().tenantId
        objectId: web2StagingSlot.identity.principalId
        permissions: {
         secrets: [
            'get'
          ]
        }
      }
      {
        tenantId: tenant().tenantId
        objectId: publicApiStagingSlot.identity.principalId
        permissions: {
          secrets: [
            'get'
          ]
        }
      }
    ]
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

var orderStorageKey = orderStorage.listKeys().keys[0].value
var orderStorageConnectionString = 'DefaultEndpointsProtocol=https;AccountName=${orderStorage.name};AccountKey=${orderStorageKey};EndpointSuffix=${environment().suffixes.storage}'

var orderReservationsQueueName = 'order-reservations'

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

// App Service Plan — Region 1 (Web #1)
module appServicePlan1 './core/host/appserviceplan.bicep' = {
  name: 'appserviceplan1'
  params: {
    name: '${abbrs.webServerFarms}1-${resourceToken}'
    location: location
    tags: tags
    sku: {
      name: 'S1'
    }
  }
}

// App Service Plan — Region 2, Linux (PublicApi container)
module appServicePlanApi './core/host/appserviceplan.bicep' = {
  name: 'appserviceplanapi'
  params: {
    name: '${abbrs.webServerFarms}api-${resourceToken}'
    location: location2
    tags: tags
    kind: 'linux'
    reserved: true
    sku: {
      name: 'S1'
    }
  }
}


module orderItemsReserver './core/host/appservice.bicep' = {
  name: 'orderItemsReserver'
  params: {
    managedIdentity: true
    name: '${abbrs.webSitesAppService}oir-${resourceToken}'
    location: location
    tags: union(tags, { 'azd-service-name': 'orderItemsReserver' })
    appServicePlanId: appServicePlan1.outputs.id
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

module orderDetailsReserver './core/host/appservice.bicep' = {
  name: 'orderDetailsReserver'
  params: {
    managedIdentity: true
    name: '${abbrs.webSitesAppService}odr-${resourceToken}'
    location: location
    tags: union(tags, { 'azd-service-name': 'orderDetailsReserver' })
    appServicePlanId: appServicePlan1.outputs.id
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

resource orderDetailsReserverServiceBusReceiver 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (assignServiceBusRoles) {
  name: guid(orderReservationsQueue.id, 'orderDetailsReserver-servicebus-receiver')
  scope: orderReservationsQueue
  properties: {
    roleDefinitionId: subscriptionResourceId(
      'Microsoft.Authorization/roleDefinitions',
      '4f6d3b9b-027b-4f4c-914f-0e5a2a2247e0'
    )
    principalId: orderDetailsReserver.outputs.identityPrincipalId
    principalType: 'ServicePrincipal'
  }
}

resource orderFailureNotificationServiceBusReceiver 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (assignServiceBusRoles && configureOrderFailureNotifications) {
  name: guid(orderReservationsQueue.id, 'order-failure-notification-receiver')
  scope: orderReservationsQueue
  properties: {
    roleDefinitionId: subscriptionResourceId(
      'Microsoft.Authorization/roleDefinitions',
      '4f6d3b9b-027b-4f4c-914f-0e5a2a2247e0'
    )
    principalId: orderFailureNotification.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

// App Service Plan — Region 2 (Web #2)
module appServicePlan2 './core/host/appserviceplan.bicep' = {
  name: 'appserviceplan2'
  params: {
    name: '${abbrs.webServerFarms}2-${resourceToken}'
    location: location2
    tags: tags
    perSiteScaling: true
    sku: {
      name: 'S1'
    }
  }
}

// Web App #1 — Region 1
module web1 './core/host/appservice.bicep' = {
  name: 'web1'
  params: {
    managedIdentity: true
    name: '${abbrs.webSitesAppService}web1-${resourceToken}'
    location: location
    tags: union(tags, { 'azd-service-name': 'web' })
    appServicePlanId: appServicePlan1.outputs.id
    runtimeName: 'dotnetcore'
    runtimeVersion: '10.0'
    appSettings: {
      UseOnlyInMemoryDatabase: 'false'
      UseVault: 'false'
      InitializeDatabaseOnStartup: 'false'
      ConnectionStrings__CatalogConnection: catalogConnectionReference
      ConnectionStrings__IdentityConnection: identityConnectionReference
      OrderItemsReserver__Url: '${orderItemsReserver.outputs.uri}/api/OrderRequest'
      ServiceBusConnection: orderReservationsSendPolicy.listKeys().primaryConnectionString
      OrderReservationsQueue: orderReservationsQueueName
    }
  }
}

// Deployment slot on Web #1
resource web1StagingSlot 'Microsoft.Web/sites/slots@2022-03-01' = {
  name: '${abbrs.webSitesAppService}web1-${resourceToken}/staging'
  location: location
  tags: union(tags, { 'azd-service-name': 'web' })
  kind: 'app'
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    serverFarmId: appServicePlan1.outputs.id
    siteConfig: {
      netFrameworkVersion: 'v10.0'
      alwaysOn: true
      ftpsState: 'FtpsOnly'
      minTlsVersion: '1.2'
      appSettings: [
        {
          name: 'UseOnlyInMemoryDatabase'
          value: 'false'
        }
        {
          name: 'UseVault'
          value: 'false'
        }
        {
          name: 'InitializeDatabaseOnStartup'
          value: 'false'
        }
        {
          name: 'ConnectionStrings__CatalogConnection'
          value: catalogConnectionReference
        }
        {
          name: 'ConnectionStrings__IdentityConnection'
          value: identityConnectionReference
        }
        {
          name: 'ServiceBusConnection'
          value: orderReservationsSendPolicy.listKeys().primaryConnectionString
        }
        {
          name: 'OrderReservationsQueue'
          value: orderReservationsQueueName
        }
      ]
    }
    httpsOnly: true
  }
  dependsOn: [
    web1
  ]
}

// Deployment slot on Web #2
resource web2StagingSlot 'Microsoft.Web/sites/slots@2022-03-01' = {
  name: '${abbrs.webSitesAppService}web2-${resourceToken}/staging'
  location: location2
  tags: union(tags, { 'azd-service-name': 'web2' })
  kind: 'app'
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    serverFarmId: appServicePlan2.outputs.id
    siteConfig: {
      netFrameworkVersion: 'v10.0'
      alwaysOn: true
      ftpsState: 'FtpsOnly'
      minTlsVersion: '1.2'
      appSettings: [
        {
          name: 'UseOnlyInMemoryDatabase'
          value: 'false'
        }
        {
          name: 'UseVault'
          value: 'false'
        }
        {
          name: 'InitializeDatabaseOnStartup'
          value: 'false'
        }
        {
          name: 'ConnectionStrings__CatalogConnection'
          value: catalogConnectionReference
        }
        {
          name: 'ConnectionStrings__IdentityConnection'
          value: identityConnectionReference
        }
        {
          name: 'ServiceBusConnection'
          value: orderReservationsSendPolicy.listKeys().primaryConnectionString
        }
        {
          name: 'OrderReservationsQueue'
          value: orderReservationsQueueName
        }
      ]
    }
    httpsOnly: true
  }
  dependsOn: [
    web2
  ]
}

// Web App #2 — Region 2
module web2 './core/host/appservice.bicep' = {
  name: 'web2'
  params: {
    managedIdentity: true
    name: '${abbrs.webSitesAppService}web2-${resourceToken}'
    location: location2
    tags: union(tags, { 'azd-service-name': 'web2' })
    appServicePlanId: appServicePlan2.outputs.id
    runtimeName: 'dotnetcore'
    runtimeVersion: '10.0'
    appSettings: {
      UseOnlyInMemoryDatabase: 'false'
      UseVault: 'false'
      InitializeDatabaseOnStartup: 'false'
      ConnectionStrings__CatalogConnection: catalogConnectionReference
      ConnectionStrings__IdentityConnection: identityConnectionReference
      OrderItemsReserver__Url: '${orderItemsReserver.outputs.uri}/api/OrderRequest'
      ServiceBusConnection: orderReservationsSendPolicy.listKeys().primaryConnectionString
      OrderReservationsQueue: orderReservationsQueueName
    }
  }
}

resource web1ServiceBusSender 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (assignServiceBusRoles) {
  name: guid(orderReservationsQueue.id, 'web1-servicebus-data-sender')
  scope: orderReservationsQueue
  properties: {
    roleDefinitionId: subscriptionResourceId(
      'Microsoft.Authorization/roleDefinitions',
      '69a216fc-b8fb-44d8-bc22-1f3c2cd27a39'
    )
    principalId: web1.outputs.identityPrincipalId
    principalType: 'ServicePrincipal'
  }
}

resource web2ServiceBusSender 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (assignServiceBusRoles) {
  name: guid(orderReservationsQueue.id, 'web2-servicebus-data-sender')
  scope: orderReservationsQueue
  properties: {
    roleDefinitionId: subscriptionResourceId(
      'Microsoft.Authorization/roleDefinitions',
      '69a216fc-b8fb-44d8-bc22-1f3c2cd27a39'
    )
    principalId: web2.outputs.identityPrincipalId
    principalType: 'ServicePrincipal'
  }
}

resource web1StagingServiceBusSender 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (assignServiceBusRoles) {
  name: guid(orderReservationsQueue.id, 'web1-staging-servicebus-data-sender')
  scope: orderReservationsQueue
  properties: {
    roleDefinitionId: subscriptionResourceId(
      'Microsoft.Authorization/roleDefinitions',
      '69a216fc-b8fb-44d8-bc22-1f3c2cd27a39'
    )
    principalId: web1StagingSlot.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

resource web2StagingServiceBusSender 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (assignServiceBusRoles) {
  name: guid(orderReservationsQueue.id, 'web2-staging-servicebus-data-sender')
  scope: orderReservationsQueue
  properties: {
    roleDefinitionId: subscriptionResourceId(
      'Microsoft.Authorization/roleDefinitions',
      '69a216fc-b8fb-44d8-bc22-1f3c2cd27a39'
    )
    principalId: web2StagingSlot.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

// PublicApi App — Region 2,  Linux container
module publicApi './core/host/appservice.bicep' = {
  name: 'publicapi'
  params: {
    managedIdentity: true
    name: '${abbrs.webSitesAppService}api-${resourceToken}'
    location: location2
    tags: union(tags, { 'azd-service-name': 'publicapi' })
    appServicePlanId: appServicePlanApi.outputs.id
    applicationInsightsName: applicationInsights.name
    kind: 'app,linux,container'
    runtimeName: 'custom'
    runtimeVersion: ''
    linuxFxVersion: publicApiImage
    enableOryxBuild: false
    appSettings: union(publicApiContainerSettings, {
      UseOnlyInMemoryDatabase: 'false'
      UseVault: 'false'
      InitializeDatabaseOnStartup: 'false'
      ConnectionStrings__CatalogConnection: catalogConnectionReference
      ConnectionStrings__IdentityConnection: identityConnectionReference
    })
  }
}

// Deployment slot on PublicApi
resource publicApiStagingSlot 'Microsoft.Web/sites/slots@2022-03-01' = {
  name: '${abbrs.webSitesAppService}api-${resourceToken}/staging'
  location: location2
  tags: union(tags, { 'azd-service-name': 'publicapi' })
  kind: 'app,linux,container'
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    serverFarmId: appServicePlanApi.outputs.id
    siteConfig: {
      linuxFxVersion: publicApiImage
      alwaysOn: true
      ftpsState: 'FtpsOnly'
      minTlsVersion: '1.2'
      appSettings: concat(
        map(items(publicApiContainerSettings), s => { name: s.key, value: s.value }),
        [
          {
            name: 'UseOnlyInMemoryDatabase'
            value: 'false'
          }
          {
            name: 'UseVault'
            value: 'false'
          }
          {
            name: 'InitializeDatabaseOnStartup'
            value: 'false'
          }
          {
            name: 'ConnectionStrings__CatalogConnection'
            value: catalogConnectionReference
          }
          {
            name: 'ConnectionStrings__IdentityConnection'
            value: identityConnectionReference
          }
          {
            name: 'APPLICATIONINSIGHTS_CONNECTION_STRING'
            value: applicationInsights.properties.ConnectionString
          }
        ]
      )
    }
    httpsOnly: true
  }
  dependsOn: [
    publicApi
  ]
}

// Auto-scale for App Service Plan 2 (covers Web #2)
resource autoScalePlan2 'Microsoft.Insights/autoscalesettings@2022-10-01' = {
  name: 'autoscale-plan2-${resourceToken}'
  location: location2
  tags: tags
  properties: {
    enabled: true
    targetResourceUri: appServicePlan2.outputs.id
    profiles: [
      {
        name: 'default'
        capacity: {
          minimum: '1'
          maximum: '3'
          default: '1'
        }
        rules: [
          {
            metricTrigger: {
              metricName: 'CpuPercentage'
              metricResourceUri: appServicePlan2.outputs.id
              timeGrain: 'PT1M'
              statistic: 'Average'
              timeWindow: 'PT5M'
              timeAggregation: 'Average'
              operator: 'GreaterThan'
              threshold: 70
            }
            scaleAction: {
              direction: 'Increase'
              type: 'ChangeCount'
              value: '1'
              cooldown: 'PT5M'
            }
          }
          {
            metricTrigger: {
              metricName: 'CpuPercentage'
              metricResourceUri: appServicePlan2.outputs.id
              timeGrain: 'PT1M'
              statistic: 'Average'
              timeWindow: 'PT5M'
              timeAggregation: 'Average'
              operator: 'LessThan'
              threshold: 30
            }
            scaleAction: {
              direction: 'Decrease'
              type: 'ChangeCount'
              value: '1'
              cooldown: 'PT5M'
            }
          }
        ]
      }
    ]
  }
}

// Traffic Manager Profile
resource trafficManagerProfile 'Microsoft.Network/trafficmanagerprofiles@2022-04-01' = {
  name: 'tm-${resourceToken}'
  location: 'global'
  tags: tags
  properties: {
    trafficRoutingMethod: 'Performance'
    dnsConfig: {
      relativeName: 'tm-${resourceToken}'
      ttl: 60
    }
    monitorConfig: {
      protocol: 'HTTPS'
      port: 443
      path: '/'
    }
    endpoints: [
      {
        name: 'web1-endpoint'
        type: 'Microsoft.Network/trafficManagerProfiles/azureEndpoints'
        properties: {
          targetResourceId: resourceId('Microsoft.Web/sites', web1.outputs.name)
          endpointStatus: 'Enabled'
        }
      }
      {
        name: 'web2-endpoint'
        type: 'Microsoft.Network/trafficManagerProfiles/azureEndpoints'
        properties: {
          targetResourceId: resourceId('Microsoft.Web/sites', web2.outputs.name)
          endpointStatus: 'Enabled'
        }
      }
    ]
  }
}

module sqlFirewall './core/database/sqlserver/firewall.bicep' = {
  name: 'sql-firewall'
  params: {
    serverName: sqlServer.name
    allowedIpAddresses: union(
      split(web1.outputs.possibleOutboundIpAddresses, ','),
      split(web2.outputs.possibleOutboundIpAddresses, ','),
      split(publicApi.outputs.possibleOutboundIpAddresses, ','),
      split(web1StagingSlot.properties.possibleOutboundIpAddresses, ','),
      split(web2StagingSlot.properties.possibleOutboundIpAddresses, ','),
      split(publicApiStagingSlot.properties.possibleOutboundIpAddresses, ',')
    )
  }
}

output WEB1_URL string = web1.outputs.uri
output SQL_SERVER_FQDN string = sqlServer.properties.fullyQualifiedDomainName
output SQL_SERVER_NAME string = sqlServer.name
output SQL_CATALOG_DATABASE string = catalogDatabase.name
output SQL_IDENTITY_DATABASE string = identityDatabase.name
output SQL_APP_PRINCIPAL_IDS array = [
  web1.outputs.identityPrincipalId
  web2.outputs.identityPrincipalId
  publicApi.outputs.identityPrincipalId
  web1StagingSlot.identity.principalId
  web2StagingSlot.identity.principalId
  publicApiStagingSlot.identity.principalId
]
output WEB2_URL string = web2.outputs.uri
output PUBLICAPI_URL string = publicApi.outputs.uri
output TRAFFIC_MANAGER_URL string = 'https://${trafficManagerProfile.properties.dnsConfig.fqdn}'
output APPLICATIONINSIGHTS_RESOURCE_ID string = applicationInsights.id
output LOG_ANALYTICS_WORKSPACE_ID string = logAnalyticsWorkspace.id
output ACR_NAME string = registry.name
output ACR_LOGIN_SERVER string = registry.properties.loginServer