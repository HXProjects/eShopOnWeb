# Microsoft eShopOnWeb ASP.NET Core Reference Application

This Microsoft reference application is now being maintained by [NimblePros](https://nimblepros.com/).

If you're looking for the .NET Aspire eShop sample it's [here](https://github.com/dotnet/eShop). Microsoft also recommends the [Reliable Web App](https://learn.microsoft.com/azure/architecture/web-apps/guides/reliable-web-app/overview) patterns guidance for building web apps with enterprise app patterns.

Sample ASP.NET Core reference application, powered by Microsoft, demonstrating a single-process (monolithic) application architecture and deployment model. If you're new to .NET development, read the [Getting Started for Beginners](https://nimblepros.github.io/eShopOnWeb/getting-started-for-beginners.html) guide.

A list of Frequently Asked Questions about this repository can be found [here](https://github.com/nimblepros/eShopOnWeb/wiki/Frequently-Asked-Questions).

<!-- START doctoc generated TOC please keep comment here to allow auto update -->
<!-- DON'T EDIT THIS SECTION, INSTEAD RE-RUN doctoc TO UPDATE -->
## Table of Contents

- [Overview Video](#overview-video)
- [eBook](#ebook)
- [Topics (eBook TOC)](#topics-ebook-toc)
- [Running the sample using Azd template](#running-the-sample-using-azd-template)
  - [Windows](#windows)
  - [Linux/MacOS](#linuxmacos)
- [Running the sample locally](#running-the-sample-locally)
  - [Configuring the sample to use SQL Server](#configuring-the-sample-to-use-sql-server)
- [Dev Containers for the eShopOnWeb repo](#dev-containers-for-the-eshoponweb-repo)
  - [eShopOnWeb App Dev Container](#eshoponweb-app-dev-container)
  - [eShopOnWeb Docs Dev Container](#eshoponweb-docs-dev-container)
  - [Learn More about Dev Containers](#learn-more-about-dev-containers)
- [Running the sample using Docker](#running-the-sample-using-docker)
- [Getting the GitHub Single Sign-On Working](#getting-the-github-single-sign-on-working)
- [Community Extensions](#community-extensions)

<!-- END doctoc generated TOC please keep comment here to allow auto update -->

## Overview Video

[Steve "ardalis" Smith](https://twitter.com/ardalis) recorded [a live stream providing an overview of the eShopOnWeb reference app](https://www.youtube.com/watch?v=vRZ8ucGac8M&ab_channel=Ardalis) in October 2020.

## eBook

This reference application is meant to support the free .PDF download ebook: [Architecting Modern Web Applications with ASP.NET Core and Azure](https://aka.ms/webappebook), updated to **ASP.NET Core 8.0**. [Also available in ePub/mobi formats](https://dotnet.microsoft.com/learn/web/aspnet-architecture).

You can also read the book in online pages at the .NET docs here:
https://docs.microsoft.com/dotnet/architecture/modern-web-apps-azure/

[<img src="https://dotnet.microsoft.com/blob-assets/images/e-books/aspnet.png" height="300" />](https://dotnet.microsoft.com/learn/web/aspnet-architecture)

The **eShopOnWeb** sample is related to the [eShopOnContainers](https://github.com/dotnet/eShopOnContainers) sample application which, in that case, focuses on a microservices/containers-based application architecture. However, **eShopOnWeb** is much simpler in regards to its current functionality and focuses on traditional Web Application Development with a single deployment.

The goal for this sample is to demonstrate some of the principles and patterns described in the [eBook](https://aka.ms/webappebook). It is not meant to be an eCommerce reference application, and as such it does not implement many features that would be obvious and/or essential to a real eCommerce application.

> ### VERSIONS
> #### The `main` branch is currently running ASP.NET Core 10.0.
> #### Older versions are tagged.

## Topics (eBook TOC)

- Introduction
- Characteristics of Modern Web Applications
- Choosing Between Traditional Web Apps and SPAs
- Architectural Principles
- Common Web Application Architectures
- Common Client Side Technologies
- Developing ASP.NET Core MVC Apps
- Working with Data in ASP.NET Core Apps
- Testing ASP.NET Core MVC Apps
- Development Process for Azure-Hosted ASP.NET Core Apps
- Azure Hosting Recommendations for ASP.NET Core Web Apps

## MY work with Azure

### Update Azure_credentials secret
template:
```
{
  "clientId": "<application-client-id>",
  "clientSecret": "<new-secret-value>",
  "subscriptionId": "<subscription-id>",
  "tenantId": "<tenant-id>"
}
```
tenant id: https://portal.azure.com/#view/Microsoft_AAD_IAM/ActiveDirectoryMenuBlade/~/Overview
subscriptions: https://portal.azure.com/#servicemenu/Microsoft_Azure_Resources/ResourceManager/subscriptions

### Configure the Azure SQL administrator password

Before running the **1 Provision Infrastructure** workflow, create a GitHub Actions repository secret:

1. Open the repository's **Settings > Secrets and variables > Actions**.
2. Select **New repository secret**.
3. Set the name to `SQL_ADMIN_PASSWORD`.

Also create a separate repository secret named `SQL_APP_PASSWORD` for the application database user `eshop_app`. 

### Container deployment on this branch

For a clean sandbox, run **1 Provision Infrastructure**, then **2 Deploy Applications**
on this branch, using the same assigned resource group and environment name.
Provisioning uses `infra/containers/environment.bicep`: existing backend services
and Function identity behavior are retained, but Web and PublicApi run as two
containers on one Linux B1 plan, with ACR instead of ZIP deployment and staging slots.
No separate `prepare` or staging swap is required. After testing, use **Container Lab**
with `publish-images` to verify ACR-triggered updates.
See [the container deployment guide](docs/container-lab.md) for inputs, costs,
permissions, testing, and cleanup.

### Configure order failure emails with Gmail

Email setup uses an existing, manually authorized Gmail API connection:

1. For a fresh environment, run provisioning with **Gmail connection name** empty
   and **Enable order failure notifications** unchecked. This creates the real
   order-failure Logic App disabled, with its SAS-authorized Service Bus connection
   and a Gmail setup placeholder. Email and message-completion actions are omitted
   until an authorized Gmail connection is supplied. Do not enable or run this
   setup workflow manually.
2. Enable the Gmail API in your Google OAuth web application. Configure
   `https://global.consent.azure-apim.net/redirect/gmail` as an authorized redirect
   URI (use the exact callback shown by Google if it differs), and add your sending
   account as a test user while the Google app is in Testing.
3. Create and authorize a Gmail API connection in Azure Portal using **Bring your
   own application**. Use the same resource group and primary location as provisioning.
   Open the provisioned `logic-order-failure-<environment-name>` Logic App's Designer
   and add a Gmail **Send email** action to create the connection. Keep the workflow
   disabled. No temporary Logic App is required.
4. Rerun provisioning with the connection's **resource name**, not its display name
   (for example, `gmail`). Leave notifications disabled until the Gmail and Service
   Bus connections are confirmed connected. Then rerun with a recipient and
   notifications enabled. Provisioning replaces the setup workflow and any manually
   added action with the complete email and message-completion workflow.

Bicep references the Gmail connection without modifying its credentials or authorization.
Personal Gmail accounts require **Bring your own application** authentication with
Service Bus. Google OAuth apps in Testing can require reauthorization after seven days.
The workflow no longer requires `GMAIL_CLIENT_ID` or `GMAIL_CLIENT_SECRET` repository
secrets. Enter these credentials only in the Azure connection authorization form;
never commit the downloaded credentials.

The Web container sends order reservations using the Send-only
`order-reservations-send` SAS policy. Bicep supplies its connection string in the
`ServiceBusConnection` app setting; do not copy it into source control or logs.
For local Web execution, configure the same setting through user secrets.

The OrderDetailsReserver Function receives order reservations using the Listen-only
`order-reservations-listen` SAS policy. Bicep supplies its connection string in the
Function's `ServiceBusConnection` app setting.

The Logic App's Service Bus API connection also uses the Listen-only
`order-reservations-listen` SAS policy. Bicep supplies its connection string directly
to the connector; no manual Service Bus authorization is required.
Service Bus role assignments are not needed for SAS authentication. Leave
`assignServiceBusRoles = false`, especially where role assignments are prohibited.

Clearing the Gmail connection-name input on a subsequent provisioning run disables
the order-failure workflow and restores its setup placeholder. Incremental deployment
does not delete older Outlook/Gmail connection resources.

## Running the sample using Azd template

The store's home page should look like this:

![eShopOnWeb home page screenshot](https://user-images.githubusercontent.com/782127/88414268-92d83a00-cdaa-11ea-9b4c-db67d95be039.png)

The Azure Developer CLI (`azd`) is a developer-centric command-line interface (CLI) tool for creating Azure applications.

You need to install it before running and deploying with Azure Developer CLI.

### Windows

```powershell
powershell -ex AllSigned -c "Invoke-RestMethod 'https://aka.ms/install-azd.ps1' | Invoke-Expression"
```

### Linux/MacOS

```
curl -fsSL https://aka.ms/install-azd.sh | bash
```

And you can also install with package managers, like winget, choco, and brew. For more details, you can follow the documentation: https://aka.ms/azure-dev/install.

After logging in with the following command, you will be able to use the azd cli to quickly provision and deploy the application.

```
azd auth login
```

Then, execute the `azd init` command to initialize the environment.
```
azd init -t NimblePros/eShopOnWeb
```

Run `azd up` to provision all the resources to Azure and deploy the code to those resources.
```
azd up
```

According to the prompt, enter an `env name`, and select `subscription` and `location`, these are the necessary parameters when you create resources. Wait a moment for the resource deployment to complete, click the web endpoint and you will see the home page.

**Notes:**
1. The upstream template may use Azure Key Vault. The Task 1 GitHub workflow deployment described above uses SQL authentication for the apps and Entra authentication for migrations, without Key Vault.
2. The resource group name created in azure portal will be **rg-{env name}**.

You can also run the sample directly locally (See below).

## Running the sample locally
Most of the site's functionality works with just the web application running. However, the site's Admin page relies on Blazor WebAssembly running in the browser, and it must communicate with the server using the site's PublicApi web application. You'll need to also run this project. You can configure Visual Studio to start multiple projects, or just go to the PublicApi folder in a terminal window and run `dotnet run` from there. After that from the Web folder you should run `dotnet run --launch-profile https`. Now you should be able to browse to `https://localhost:5001/`. The admin part in Blazor is accessible to `https://localhost:5001/admin`

Note that if you use this approach, you'll need to stop the application manually in order to build the solution (otherwise you'll get file locking errors).

After cloning or downloading the sample you must setup your database.
To use the sample with a persistent database, you will need to run its Entity Framework Core migrations before you will be able to run the app.

You can also run the samples in Docker (see below).

### Configuring the sample to use SQL Server

1. By default, the project uses a real database. If you want an in memory database, you can add in the `appsettings.json` file in the Web folder

    ```json
   {
       "UseOnlyInMemoryDatabase": true
   }
    ```

1. Ensure your connection strings in `appsettings.json` point to a local SQL Server instance.
1. Ensure the tool EF was already installed. You can find some help [here](https://docs.microsoft.com/ef/core/miscellaneous/cli/dotnet)

    ```
    dotnet tool update --global dotnet-ef
    ```

1. Open a command prompt in the Web folder and execute the following commands:

    ```
    dotnet restore
    dotnet tool restore
    dotnet ef database update -c catalogcontext -p ../Infrastructure/Infrastructure.csproj -s Web.csproj
    dotnet ef database update -c appidentitydbcontext -p ../Infrastructure/Infrastructure.csproj -s Web.csproj
    ```

    These commands will create two separate databases, one for the store's catalog data and shopping cart information, and one for the app's user credentials and identity data.

1. Run the application.

    The first time you run the application, it will seed both databases with data such that you should see products in the store, and you should be able to log in using the demouser@microsoft.com account.

    Note: If you need to create migrations, you can use these commands:

    ```
    -- create migration (from Web folder CLI)
    dotnet ef migrations add InitialModel --context catalogcontext -p ../Infrastructure/Infrastructure.csproj -s Web.csproj -o Data/Migrations

    dotnet ef migrations add InitialIdentityModel --context appidentitydbcontext -p ../Infrastructure/Infrastructure.csproj -s Web.csproj -o Identity/Migrations
    ```

## Dev Containers for the eShopOnWeb repo

We use dev containers to make it easier for you to run the eShopOnWeb application locally as well as our documentation.

### eShopOnWeb App Dev Container

This project includes a `.devcontainer` folder with a [dev container configuration](https://containers.dev/), which lets you use a container as a full-featured dev environment.

You can use the dev container to build and run the app without needing to install any of its tools locally! You can work in GitHub Codespaces or the VS Code Dev Containers extension.

Learn more about using the dev container in [eShopOnWeb's dev container readme](/.devcontainer/devcontainerreadme.md).

### eShopOnWeb Docs Dev Container

If you want to help maintain [the documentation](https://nimblepros.github.io/eShopOnWeb/), we have a [.devcontainer folder within the docs folder](/docs/.devcontainer). This allows us to see our documentation changes in a container running Ruby and the GitHub Pages environment.

### Learn More about Dev Containers

- [NimblePros YouTube: Run GitHub Pages Locally in a Dev Container](https://www.youtube.com/watch?v=JpLJi5JBmYM&t=5s)
- [NimblePros Blog: Run GitHub Pages Locally in a Dev Container](https://blog.nimblepros.com/blogs/github-pages-with-dev-containers/)
- [NimblePros Blog: Introduction to Dev Containers](https://blog.nimblepros.com/blogs/introduction-to-dev-containers/)
- [NimblePros Webinar: Dev Containers Unwrapped!](https://www.youtube.com/watch?v=Wvetp2YkwPY)

## Running the sample using Docker

You can run the Web sample by running these commands from the root folder (where the .sln file is located):

```
docker-compose build
docker-compose up
```

You should be able to make requests to localhost:5106 for the Web project, and localhost:5200 for the Public API project once these commands complete. If you have any problems, especially with login, try from a new guest or incognito browser instance.

You can also run the applications by using the instructions located in their `Dockerfile` file in the root of each project. Again, run these commands from the root of the solution (where the .sln file is located).

## Getting the GitHub Single Sign-On Working

We include GitHub as our external provider for single sign-on.

To get it running locally, you'll want to register an application in GitHub and store values in user secrets for the client ID and client secret.

We explain the code in detail in our course on [ASP.NET Identity in Action: Implementing Individual Accounts](https://academy.nimblepros.com/p/applying-identity-to-asp-net).

## Community Extensions

We have some great contributions from the community, and while these aren't maintained by Microsoft we still want to highlight them.

[eShopOnWeb VB.NET](https://github.com/VBAndCs/eShopOnWeb_VB.NET) by Mohammad Hamdy Ghanem

[FShopOnWeb](https://github.com/NitroDevs/FShopOnWeb) An F# take on eShopOnWeb by Sean G. Wright and Kyle McMaster
