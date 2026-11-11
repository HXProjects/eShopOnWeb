# Separate App Service container lab

This deployment leaves the original Bicep template and workflows unchanged.
It creates an ACR Basic registry and, later, two Linux container apps sharing
one B1 plan. There are no deployment slots or Azure role assignments.
ACR admin credentials are used because role assignments are prohibited.
The registry, B1 plan, and existing backend services can incur charges.

The existing SQL databases, Service Bus, and Functions are reused. Users,
catalog changes, baskets, and orders are shared with the original deployment.
The only additions to existing resources are narrowly scoped SQL firewall rules
for the new apps' possible outbound IPs. The workflow does not migrate, seed,
rotate passwords, or redeploy Functions.

## Prerequisites

- The original provisioning and application deployment have succeeded.
  SQL must already contain the schema, seeded data, and `eshop_app` user;
  both order-processing Functions must already be deployed and operational.
- The source environment uses the naming and deployment outputs from
  [the existing template](../infra/main.bicep).
- Repository secrets `AZURE_CREDENTIALS` and `SQL_APP_PASSWORD` already exist.
  The SQL password must match the current contained database user's password.
- The identity in `AZURE_CREDENTIALS` can create the new resource group (or it
  is created beforehand), manage its ACR and App Service resources, retrieve
  ACR credentials and publishing credentials, read source Web app settings
  and Function keys, and add firewall rules to the existing SQL server.
  No new role assignments are made. Existing Contributor permissions on the
  relevant groups are typically sufficient if group creation is not required.
- Organizational policies allow ACR admin credentials and SCM basic publishing
  authentication. Standard ACR-to-App-Service webhooks require the latter.
  If either is prohibited, stop and agree on a different deployment mechanism.
- The Dockerfiles must use SDK/runtime images compatible with the repository's
  .NET SDK, and the Web Dockerfile must not require a nonexistent `.sln` file.

## 1. Prepare the registry

Commit the new infrastructure and workflow files to your working branch yourself.
The harmless placeholder at the same workflow path on `master` registers the
manual workflow with GitHub. Keep the full implementation on your working branch;
select that branch explicitly when running it, not `master`.
In GitHub Actions, choose **Container Lab**, **Run workflow**, and this branch.
Use:

- **action:** `prepare`
- **resource_group:** a separate lab group, for example `rg-eshop-containers`
- **environment_name:** `containers` or another short lowercase suffix
- **location:** a region that supports Linux B1 for your subscription
- **backend_resource_group:** your original resource group
- **backend_environment_name:** the environment name used by the original pipeline

This action creates only ACR and reports the intended Web/API URLs in its summary.
The apps do not exist yet. Registry and app names include a deterministic,
resource-group-specific suffix to avoid global naming collisions.
Keep the same inputs for all subsequent actions. Do not select the original
backend resource group as the lab group.

## 2. Automatic application URLs

No manual application configuration is needed. During both `deploy` and
`publish-images`, the workflow reads the prepared Web/API URLs and generates
`src/BlazorAdmin/wwwroot/appsettings.Production.json` on the GitHub runner
before building. Its `baseUrls.apiBase` points to the new API's `/api/` URL,
and `baseUrls.webBase` points to the new Web URL, both with trailing slashes.

The generated browser configuration is packaged in the Web image, not committed
back to the branch. Any existing Production URL file is replaced on the runner.
Your local files and Docker/Development settings remain unchanged.
Blazor WebAssembly loads this file in the browser, so App Service environment
variables alone cannot configure it.

The Bicep template configures the server-side API URL and matching CORS origin.
Production mode, port 8080, forwarded HTTPS headers, SQL connections, and order
settings are also configured by the deployment. Startup database initialization
is disabled for both apps; the original pipeline owns migrations.

The sample has publicly known demo passwords and a hard-coded JWT signing key.
Before exposing it beyond a controlled training exercise, change demo account
passwords and implement configurable signing-key handling yourself. Do not put
real passwords or keys in browser settings or commit them. This workflow does
not change the sample's authentication implementation or existing shared users.

## 3. Build and deploy

Run **Container Lab** again on the same branch with the same inputs and
**action:** `deploy`.

The workflow:

1. Generates the admin Production URLs from the prepared deployment outputs.
2. Reads the existing backend deployment outputs, Send-only Service Bus
   connection, and Function key. SQL connection strings use `SQL_APP_PASSWORD`.
   Secrets are passed through a temporary secure Bicep parameter file outside
   the Docker build context, not repository files or workflow outputs.
3. Builds the Web and PublicApi images on a GitHub-hosted Linux runner. Docker
   Desktop is not required on your Windows computer.
4. Pushes each image with a unique commit/run tag and a moving `lab` tag.
5. Deploys the two B1 apps, logs, registry credentials, and SQL firewall rules.
6. Enables container CD and creates one ACR push webhook per repository,
   scoped to `eshopwebmvc:lab` and `eshoppublicapi:lab`.
7. Checks the home page, nonempty SQL-backed API catalog, published browser
   settings, and API CORS. This is not a full functional test.

Registry credential rotation requires rerunning `deploy` so App Service receives
the current password. Treat registry credentials and webhook URLs as secrets;
do not paste full webhook URLs or app settings into issues or logs.

## 4. Test functionality and inspect logs yourself

Use the URLs in the workflow summary:

- Browse products and images.
- Add/remove basket items, update quantities, and verify the basket after login.
- Register, log out, and log in.
- Open `/admin` using an authorized account. Confirm product listing and editing,
  restore any shared data you changed, and inspect browser Network/Console errors.
- Complete checkout; confirm order history and the existing downstream Function,
  Service Bus, and storage behavior.
- Restart the app only when explicitly testing persistence, then recheck login
  and stored data. Do not use manual restarts to prove automatic deployment.

In Azure Portal, use **App Service > Log stream** and
**Deployment Center > Logs**. From PowerShell, substitute your lab names:

```powershell
az webapp log tail --resource-group "<lab-group>" --name "<web-app>"
az webapp log tail --resource-group "<lab-group>" --name "<api-app>"
```

Run one live log stream at a time; Ctrl+C stops following logs.
Investigate startup, SQL connectivity, authentication, CORS, and order-processing
errors. Do not publish connection strings, keys, or credentials from the logs.

## 5. Prove image-push continuous deployment

After the first successful deployment, run **Container Lab** with
**action:** `publish-images`. This action builds and pushes only; it does not
deploy Bicep, change app settings, or restart the apps.

Every build includes commit/run OCI labels, so a new run produces new image
metadata even when the source has not changed. Only pushes of the moving `lab`
tags trigger webhooks; unique commit/run tags remain available for diagnosis.

For **both** repositories:

1. Record the pushed `lab` digest:

   ```powershell
   az acr repository show --name "<registry>" --image "eshopwebmvc:lab" --query digest --output tsv
   az acr repository show --name "<registry>" --image "eshoppublicapi:lab" --query digest --output tsv
   ```

2. Check **ACR > Webhooks > eshopwebmvc/eshoppublicapi > Events** for successful
   push delivery. A 401 usually means SCM basic publishing authentication is
   disabled or the publishing credentials changed.
3. Check App Service container/deployment logs for an automatic restart and pull
   of the matching image digest after that push. Do not manually restart the apps.
4. Recheck catalog, basket, login, and admin functionality.

A successful workflow, push, or webhook alone does not prove that the new image
is running. Record matching image evidence and the functional result.

## Cleanup and alternatives

Deleting the separate lab resource group removes its registry, apps, and B1 plan,
not the shared backends. First record the SQL firewall rule prefix from the
prepare summary. Remove only rules with that prefix from the original SQL server
when the lab is retired; preserve every original firewall rule.
Deleting the lab also removes its ACR image history.

Alternatives include Azure Container Apps (managed container revisions and
consumption billing), a Linux VM with Compose (more operational responsibility),
and AKS (more control but excessive complexity for this two-app exercise).
App Service code deployment avoids managing images but does not satisfy this
task's container-hosting requirement. B1 does not provide deployment slots.
