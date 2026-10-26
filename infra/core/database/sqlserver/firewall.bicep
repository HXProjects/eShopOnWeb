param serverName string
param allowedIpAddresses string[]

resource sqlServer 'Microsoft.Sql/servers@2023-08-01' existing = {
  name: serverName
}

resource firewallRules 'Microsoft.Sql/servers/firewallRules@2023-08-01' = [
  for ip in allowedIpAddresses: {
    parent: sqlServer
    name: 'app-${uniqueString(ip)}'
    properties: {
      startIpAddress: ip
      endIpAddress: ip
    }
  }
]
