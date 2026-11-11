param serverName string
param rulePrefix string
param allowedIpAddresses array

resource sqlServer 'Microsoft.Sql/servers@2023-08-01' existing = {
  name: serverName
}

resource firewallRules 'Microsoft.Sql/servers/firewallRules@2023-08-01' = [
  for ip in allowedIpAddresses: {
    parent: sqlServer
    name: '${rulePrefix}-${uniqueString(ip)}'
    properties: {
      startIpAddress: ip
      endIpAddress: ip
    }
  }
]
