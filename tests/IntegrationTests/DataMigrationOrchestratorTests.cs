using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using Microsoft.AspNetCore.Identity;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Microsoft.eShopWeb.ApplicationCore.Entities.OrderAggregate;
using Microsoft.eShopWeb.Infrastructure.Data;
using Microsoft.eShopWeb.Infrastructure.Identity;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Microsoft.eShopWeb.IntegrationTests;

public class DataMigrationOrchestratorTests
{
    [Fact]
    public void CatalogModelMatchesMigrations()
    {
        using var context = new CatalogContext(new DbContextOptionsBuilder<CatalogContext>()
            .UseSqlServer("Server=localhost;Database=ModelValidation;Integrated Security=true;").Options);

        Assert.False(context.Database.HasPendingModelChanges());
    }

    [Fact]
    public void IdentityModelMatchesMigrations()
    {
        using var context = new AppIdentityDbContext(new DbContextOptionsBuilder<AppIdentityDbContext>()
            .UseSqlServer("Server=localhost;Database=ModelValidation;Integrated Security=true;").Options);

        Assert.False(context.Database.HasPendingModelChanges());
    }

    [Fact]
    public async Task MigratesSeedsAndPersistsOrdersOnLocalDb()
    {
        if (!OperatingSystem.IsWindows())
        {
            Assert.Skip("LocalDB is available only on Windows.");
        }

        var catalogConnection = CreateTestConnection("Catalog");
        var identityConnection = CreateTestConnection("Identity");
        var services = new ServiceCollection();
        services.AddLogging();
        services.AddDbContext<CatalogContext>(options => options.UseSqlServer(catalogConnection));
        services.AddDbContext<AppIdentityDbContext>(options => options.UseSqlServer(identityConnection));
        services.AddIdentityCore<ApplicationUser>()
            .AddRoles<IdentityRole>()
            .AddEntityFrameworkStores<AppIdentityDbContext>();
        services.AddScoped<Microsoft.eShopWeb.DataMigrationOrchestrator.DataMigrationOrchestrator>();
        await using var provider = services.BuildServiceProvider();

        try
        {
            for (var run = 0; run < 2; run++)
            {
                await using var scope = provider.CreateAsyncScope();
                await scope.ServiceProvider
                    .GetRequiredService<Microsoft.eShopWeb.DataMigrationOrchestrator.DataMigrationOrchestrator>()
                    .RunAsync(Array.Empty<Guid>());
            }

            int orderId;
            await using (var scope = provider.CreateAsyncScope())
            {
                var catalog = scope.ServiceProvider.GetRequiredService<CatalogContext>();
                var identity = scope.ServiceProvider.GetRequiredService<AppIdentityDbContext>();
                Assert.Empty(await catalog.Database.GetPendingMigrationsAsync());
                Assert.Empty(await identity.Database.GetPendingMigrationsAsync());
                Assert.Equal(12, await catalog.CatalogItems.CountAsync());
                Assert.Equal(2, await identity.Roles.CountAsync());
                Assert.Equal(3, await identity.Users.CountAsync());

                var userManager = scope.ServiceProvider.GetRequiredService<UserManager<ApplicationUser>>();
                var defaultUser = await userManager.FindByNameAsync("demouser@microsoft.com");
                Assert.NotNull(defaultUser);
                Assert.True(await userManager.CheckPasswordAsync(defaultUser,
                    Microsoft.eShopWeb.ApplicationCore.Constants.AuthorizationConstants.DEFAULT_PASSWORD));
                var user = new ApplicationUser { UserName = "sql-test@example.test", Email = "sql-test@example.test" };
                Assert.True((await userManager.CreateAsync(user, "SqlTest-Password123!")).Succeeded);
                Assert.True(await userManager.CheckPasswordAsync(user, "SqlTest-Password123!"));

                var product = await catalog.CatalogItems.FirstAsync();
                var order = new Order(user.Id, new Address("1 Test Street", "City", "State", "Country", "12345"),
                    new List<OrderItem>
                    {
                        new OrderItem(new CatalogItemOrdered(product.Id, product.Name, product.PictureUri), 12.50m, 2)
                    });
                catalog.Orders.Add(order);
                await catalog.SaveChangesAsync();
                orderId = order.Id;
            }

            await using (var scope = provider.CreateAsyncScope())
            {
                var catalog = scope.ServiceProvider.GetRequiredService<CatalogContext>();
                var saved = await catalog.Orders.Include(order => order.OrderItems)
                    .SingleAsync(order => order.Id == orderId);
                Assert.Equal(25m, saved.Total());
                Assert.Equal("1 Test Street", saved.ShipToAddress.Street);
                Assert.Equal(2, Assert.Single(saved.OrderItems).Units);
            }
        }
        finally
        {
            await using var scope = provider.CreateAsyncScope();
            await scope.ServiceProvider.GetRequiredService<CatalogContext>().Database.EnsureDeletedAsync();
            await scope.ServiceProvider.GetRequiredService<AppIdentityDbContext>().Database.EnsureDeletedAsync();
        }
    }

    private static string CreateTestConnection(string database)
    {
        return new SqlConnectionStringBuilder
        {
            DataSource = @"(localdb)\MSSQLLocalDB",
            InitialCatalog = $"eShopTask1Tests_{database}_{Guid.NewGuid():N}",
            IntegratedSecurity = true,
            TrustServerCertificate = true
        }.ConnectionString;
    }
}
