# Container deployment from a clean sandbox

Use the existing assigned resource group; no workflow creates or deletes a
resource group. On this branch the usual provisioning and deployment workflows
now build the container architecture directly. Do not run the legacy
`infra/main.bicep` template as an additional deployment.

## Architecture

| Component | Hosting |
| --- | --- |
| Web | One Linux App Service custom container |
| PublicApi | One Linux App Service custom container |
| Web/API compute | One shared Linux B1 plan; no staging slots |
| Images | One ACR Basic registry |
| OrderItemsReserver and OrderDetailsReserver | Existing Windows S1 Function hosting model, unchanged |
| Data and messaging | Existing SQL, Key Vault, Cosmos DB, storage and Service Bus design |
| Monitoring and notifications | Existing Log Analytics, Application Insights and optional Gmail Logic App design |

There are no old Web/API code apps, second Web replica, Web/API S1 plan,
deployment slots, Traffic Manager, or autoscaling resources in the new
provisioning path. The S1 plan that hosts the two Functions is retained.
Only Web and PublicApi are containerized; Function application code is unchanged.

The existing identity design is preserved: Web/API managed identities read SQL
connection secrets through Key Vault access policies, SQL uses the `eshop_app`
user, and OrderItemsReserver uses its managed identity and existing Cosmos DB
data-role assignment. Service Bus continues using the existing Send/Listen SAS
policies. No new Azure IAM role assignments are introduced for ACR; its admin
credentials are used for pushes and App Service pulls.

App Service custom containers require B1 or higher; F1 is not supported.
ACR, B1, the retained S1 Function plan, databases, and other services can incur
charges. This is a training deployment, not a production-hardened storefront.

## 1. Configure secrets and provision

For each new sandbox, update repository secret `AZURE_CREDENTIALS` and ensure
`SQL_ADMIN_PASSWORD` and `SQL_APP_PASSWORD` are configured. The application SQL
password must contain 16-128 characters.

Commit/push this branch yourself, then run **1 Provision Infrastructure**,
selecting this branch:

- **resource_group:** the sandbox's assigned existing resource group
- **environment_name:** your environment suffix, for example `eshop` (1-20 lowercase letters, digits or hyphens)
- **location:** the existing primary region for database and Function services
- **location2:** the region for Linux B1 container hosting, ACR, and monitoring
- For a fresh sandbox, leave Gmail connection empty and failure notifications off
  until the existing Gmail authorization steps have been completed.

Provisioning uses `infra/containers/environment.bicep`. It creates the backends
once, the two Function Apps on their existing S1 hosting model, ACR, and the Linux
B1 plan. It applies database migrations, seeds required data, creates the
least-privilege SQL app user, and verifies its connections using the existing
database initialization action.

Web/API apps are created later, once their images exist. Planned names and URLs
are recorded in deployment `eshop-<environment-name>` outputs. App names include
a resource-group-specific suffix for global uniqueness. Use the same resource
group and environment name in every subsequent run.

There is no separate `prepare` action anymore: provisioning performs that role.
Do not run the old template or old ZIP-deployment workflow from another branch
against the same sandbox. Incremental deployment does not delete old resources;
this architecture is intended to start in your clean assigned group.

## 2. Deploy the application

Run **2 Deploy Applications** on this branch with the same group and environment.
It calls the reusable **Container Lab** workflow with `action: deploy`.

The deployment:

1. Verifies that the provisioning outputs identify the container architecture.
2. Applies SQL initialization again, so application schema changes are deployed
   once by the pipeline rather than racing at Web/API startup.
3. Builds both existing Function projects and submits their ZIPs asynchronously
   to Kudu. A separate **Verify existing Function deployments** step polls each
   returned status URL, matches the unique GitHub run/attempt message, and tracks
   that deployment ID until success before reading Function keys or deploying
   the container apps. An older successful deployment cannot satisfy this check.
   Pending deployments and temporary HTTP 404/429/502/503/504
   status-check responses are retried up to 30 checks per Function; failed
   deployments, unconfirmed uploads (including HTTP 502), and verification
   exhaustion fail the workflow explicitly. This verifies package deployment,
   not runtime health or order processing. Function code, authentication, and
   order-processing behavior are unchanged.
4. Reads the provisioned Key Vault references, Send-only Service Bus connection,
   and deployed Function URL/key into a temporary secure parameter file outside
   the Docker build context. Secrets are not committed or placed in job outputs.
5. Generates `src/BlazorAdmin/wwwroot/appsettings.Production.json` on the runner
   from the planned Web/API URLs. It is included in the Web image, not committed.
   Local Docker/Development settings are unchanged. Any checked-in Production
   URL file is replaced on the runner.
6. Builds/pushes the Web and PublicApi images with unique commit/run tags and
   the moving `lab` tag. The GitHub Linux runner uses Docker; your local Windows
   machine can continue using Podman without Docker Desktop.
7. Creates the two B1 container apps, their Key Vault access policies, matching
   server URLs/CORS, port 8080, forwarded HTTPS configuration, and SQL firewall
   rules for their outbound IPs. Production mode is used and startup migrations
   are disabled.
8. Refreshes Key Vault references after granting the new identities secret access,
   enables container logging, and creates one ACR push webhook per repository,
   scoped to `eshopwebmvc:lab` and `eshoppublicapi:lab`.
9. Checks the home page, nonempty SQL-backed API catalog, served browser
   configuration, and API CORS.

This deploys directly to the new apps: **do not run a staging swap**. B1 does not
support deployment slots, so updates may briefly interrupt service. The swap
workflow explicitly rejects the container architecture.

You can also run **Container Lab** directly with `action: deploy` and the same
group/environment; it is the same deployment, not another set of resources.
Reprovisioning resets Key Vault access policies as in the original template;
run deployment afterward to restore the container apps' access. Do not treat
reprovisioning as a zero-downtime production operation.

## Permissions and existing identity behavior

The pipeline identity needs the same backend provisioning/migration permissions
as before, plus permissions to manage ACR, retrieve its admin credentials, and
configure the new App Services and their publishing settings. Standard
ACR-to-App-Service webhooks require SCM basic publishing authentication. Stop
and check sandbox policy if ACR admin or SCM basic authentication is prohibited.

The existing Cosmos DB data-role assignment is deliberately retained; it is
not replaced with key authentication. No Function identity changes are required.
Treat ACR credentials, Function keys, Service Bus connections, and webhook URLs
as secrets. If registry credentials rotate, rerun deployment so App Service gets
the current password.

The sample has publicly known demo passwords and a hard-coded JWT signing key.
Before using it beyond a controlled training exercise, secure those separately;
this deployment does not change the application's authentication implementation.

## 3. Test functionality and inspect logs

Use the Web/API URLs in the deployment summary:

- Browse products and images.
- Add/remove basket items, update quantities, and verify the basket after login.
- Register, log out, and log in.
- Open `/admin` using an authorized account. Confirm product listing and editing,
  restore any changed test data, and inspect browser Network/Console errors.
- Complete checkout; verify order history and the existing downstream Function,
  Service Bus, Cosmos DB, and storage behavior.
- When explicitly testing restart persistence, recheck login and stored data.

The automated smoke tests do not replace these functionality checks.
Use **App Service > Log stream** and **Deployment Center > Logs**, or:

```powershell
az webapp log tail --resource-group "<assigned-group>" --name "<web-app>"
az webapp log tail --resource-group "<assigned-group>" --name "<api-app>"
```

Run one live stream at a time; Ctrl+C stops following logs. Do not publish
connection strings or credentials from the logs.

## 4. Prove image-push continuous deployment

After deployment succeeds, run **Container Lab** on this branch with
`action: publish-images` and the same group/environment. It builds/pushes only:
no migrations, Function deployment, Bicep deployment, app-setting changes, or
manual app restarts.

Each build gets commit/run OCI labels, so new runs have distinguishable image
metadata even without source changes. Only the moving `lab` tags trigger the
webhooks; unique tags remain for diagnosis.

For both repositories:

1. Record the new image digests:

   ```powershell
   az acr repository show --name "<registry>" --image "eshopwebmvc:lab" --query digest --output tsv
   az acr repository show --name "<registry>" --image "eshoppublicapi:lab" --query digest --output tsv
   ```

2. Check **ACR > Webhooks > eshopwebmvc/eshoppublicapi > Events** for successful
   push delivery. A 401 usually indicates disabled SCM basic authentication or
   changed publishing credentials.
3. Check App Service container/deployment logs for an automatic restart and pull
   of each matching digest after the push. Do not manually restart the apps.
4. Recheck catalog, basket, login, and admin functionality.

A successful push or webhook alone does not prove the new image is running.
Record matching running-image evidence and functional results for both apps.

## Cleanup and alternatives

Do not delete the assigned resource group. All new container resources carry
the same `azd-env-name` tag as the backends. The destroy workflow deletes
compute resources and the tagged ACR registry (including its image history),
then lists remaining tagged services. It is not a full cleanup
of SQL, Cosmos DB, storage, and other billable resources. Review that list
and follow your sandbox's cleanup rules for the remaining resources.

Alternatives include Azure Container Apps (managed revisions and consumption
billing), a Linux VM with Compose (more operational responsibility), and AKS
(more control but excessive complexity for this two-app exercise). Ordinary
App Service code deployment avoids managing images but does not satisfy this
task's container-hosting requirement.
