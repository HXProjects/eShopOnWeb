using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;
using Microsoft.eShopWeb.Infrastructure.Data;
using Microsoft.eShopWeb.Infrastructure.Identity;
using Microsoft.Extensions.Logging;

namespace Microsoft.eShopWeb.DataMigrationOrchestrator;

public sealed class DataMigrationOrchestrator(
    CatalogContext catalogContext,
    AppIdentityDbContext identityContext,
    UserManager<ApplicationUser> userManager,
    RoleManager<IdentityRole> roleManager,
    ILogger<DataMigrationOrchestrator> logger)
{
    public async Task RunAsync(IEnumerable<Guid> principalIds)
    {
        logger.LogInformation("Applying catalog migrations.");
        await catalogContext.Database.MigrateAsync();
        logger.LogInformation("Applying identity migrations.");
        await identityContext.Database.MigrateAsync();

        logger.LogInformation("Seeding catalog data and identity roles.");
        await CatalogContextSeed.SeedAsync(catalogContext, logger, migrateDatabase: false);
        await AppIdentityDbContextSeed.SeedAsync(identityContext, userManager, roleManager,
            migrateDatabase: false, seedDemoUsers: false);

        foreach (var principalId in principalIds.Distinct())
        {
            await GrantDataAccessAsync(catalogContext, principalId);
            await GrantDataAccessAsync(identityContext, principalId);
        }

        logger.LogInformation("Database deployment completed successfully.");
    }

    private static async Task GrantDataAccessAsync(DbContext context, Guid principalId)
    {
        if (principalId == Guid.Empty)
        {
            throw new ArgumentException("An application principal object ID cannot be empty.", nameof(principalId));
        }

        var userName = $"app-{principalId:D}";
        var sid = $"0x{Convert.ToHexString(principalId.ToByteArray())}";

        // Explicit object IDs avoid directory lookups and SQL server Graph permissions.
        var sql = $"""
            IF EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'{userName}' AND sid <> {sid})
                THROW 50001, 'The application database user has an unexpected SID.', 1;
            IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'{userName}')
                CREATE USER [{userName}] WITH SID = {sid}, TYPE = E;
            ALTER ROLE db_datareader ADD MEMBER [{userName}];
            ALTER ROLE db_datawriter ADD MEMBER [{userName}];
            """;

        // Only a validated GUID is interpolated; no names or SQL come from workflow inputs.
        await context.Database.ExecuteSqlRawAsync(sql);
    }
}
