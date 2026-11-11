targetScope = 'resourceGroup'

@minLength(1)
@maxLength(20)
@description('Lowercase letters, digits, and hyphens. Use a separate resource group for this lab.')
param environmentName string

param location string = resourceGroup().location

@description('Prepare the registry first; deploy apps only after images and browser configuration are ready.')
param deployApps bool = false

param backendResourceGroup string
param sqlServerName string = ''

@secure()
@description('Existing SQL connection strings and Web order-processing settings. Never commit this object.')
param backendSettings object = {}

var token = uniqueString(resourceGroup().id, environmentName)
var registryName = 'acr${token}'
var webName = 'web-${environmentName}-${token}'
var apiName = 'api-${environmentName}-${token}'
var webUrl = 'https://${webName}.azurewebsites.net'
var apiUrl = 'https://${apiName}.azurewebsites.net'
var tags = {
  environment: environmentName
  purpose: 'eshop-container-lab'
}

resource registry 'Microsoft.ContainerRegistry/registries@2023-07-01' = {
  name: registryName
  location: location
  tags: tags
  sku: {
    name: 'Basic'
  }
  properties: {
    adminUserEnabled: true
    publicNetworkAccess: 'Enabled'
  }
}

resource plan 'Microsoft.Web/serverfarms@2022-03-01' = if (deployApps) {
  name: 'plan-${environmentName}-${token}'
  location: location
  tags: tags
  kind: 'linux'
  sku: {
    name: 'B1'
    tier: 'Basic'
    capacity: 1
  }
  properties: {
    reserved: true
  }
}

var applications = [
  {
    name: webName
    repository: 'eshopwebmvc'
    settings: {
      ServiceBusConnection: backendSettings.?ServiceBusConnection ?? ''
      OrderReservationsQueue: backendSettings.?OrderReservationsQueue ?? ''
      OrderItemsReserver__Url: backendSettings.?OrderItemsReserver__Url ?? ''
      OrderItemsReserver__FunctionKey: backendSettings.?OrderItemsReserver__FunctionKey ?? ''
    }
  }
  {
    name: apiName
    repository: 'eshoppublicapi'
    settings: {}
  }
]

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
  baseUrls__webBase: '${webUrl}/'
  Logging__LogLevel__Default: 'Information'
  Logging__LogLevel__Microsoft: 'Warning'
  'Logging__LogLevel__Microsoft.Hosting.Lifetime': 'Information'
}

resource apps 'Microsoft.Web/sites@2022-03-01' = [
  for app in applications: if (deployApps) {
    name: app.name
    location: location
    tags: tags
    kind: 'app,linux,container'
    properties: {
      serverFarmId: plan!.id
      httpsOnly: true
      siteConfig: {
        linuxFxVersion: 'DOCKER|${registry.properties.loginServer}/${app.repository}:lab'
        alwaysOn: true
        ftpsState: 'Disabled'
        minTlsVersion: '1.2'
        appSettings: concat([
          {
            name: 'DOCKER_REGISTRY_SERVER_URL'
            value: 'https://${registry.properties.loginServer}'
          }
          {
            name: 'DOCKER_REGISTRY_SERVER_USERNAME'
            value: registry.listCredentials().username
          }
          {
            name: 'DOCKER_REGISTRY_SERVER_PASSWORD'
            value: registry.listCredentials().passwords[0].value
          }
        ], map(items(union(commonSettings, {
            ConnectionStrings__CatalogConnection: backendSettings.?ConnectionStrings__CatalogConnection ?? ''
            ConnectionStrings__IdentityConnection: backendSettings.?ConnectionStrings__IdentityConnection ?? ''
          }, app.settings)), setting => {
            name: setting.key
            value: setting.value
          }))
      }
    }
  }
]

resource scmPublishing 'Microsoft.Web/sites/basicPublishingCredentialsPolicies@2022-03-01' = [
  for (app, index) in applications: if (deployApps) {
    name: '${app.name}/scm'
    properties: {
      allow: true
    }
    dependsOn: [
      apps[index]
    ]
  }
]

resource containerLogs 'Microsoft.Web/sites/config@2022-03-01' = [
  for (app, index) in applications: if (deployApps) {
    name: '${app.name}/logs'
    properties: {
      httpLogs: {
        fileSystem: {
          enabled: true
          retentionInDays: 3
          retentionInMb: 35
        }
      }
      applicationLogs: {
        fileSystem: {
          level: 'Information'
        }
      }
    }
    dependsOn: [
      apps[index]
    ]
  }
]

module sqlFirewall './sql-firewall.bicep' = if (deployApps) {
  name: 'container-lab-sql-${token}'
  scope: resourceGroup(backendResourceGroup)
  params: {
    serverName: sqlServerName
    rulePrefix: 'container-${token}'
    allowedIpAddresses: union(
      split(apps[0]!.properties.possibleOutboundIpAddresses, ','),
      split(apps[1]!.properties.possibleOutboundIpAddresses, ',')
    )
  }
}

output registryName string = registry.name
output loginServer string = registry.properties.loginServer
output webName string = webName
output apiName string = apiName
output webUrl string = webUrl
output apiUrl string = apiUrl
output labEnvironment string = environmentName
output labLocation string = location
output sqlFirewallRulePrefix string = 'container-${token}'
