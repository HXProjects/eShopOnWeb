using Microsoft.AspNetCore.Identity;
using Microsoft.Data.SqlClient;
using System.Data;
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
    public async Task RunAsync(IEnumerable<Guid> principalIds, string? appPassword = null)
    {
        logger.LogInformation("Applying catalog migrations.");
        await catalogContext.Database.MigrateAsync();
        logger.LogInformation("Applying identity migrations.");
        await identityContext.Database.MigrateAsync();

        logger.LogInformation("Seeding catalog data and identity roles.");
        await CatalogContextSeed.SeedAsync(catalogContext, logger, migrateDatabase: false);
        await AppIdentityDbContextSeed.SeedAsync(identityContext, userManager, roleManager,
            migrateDatabase: false, seedDemoUsers: false);

        if (appPassword != null)
        {
            await ConfigureSqlUserAsync(catalogContext, appPassword);
            await ConfigureSqlUserAsync(identityContext, appPassword);
        }

        foreach (var principalId in principalIds.Distinct())
        {
            await GrantDataAccessAsync(catalogContext, principalId);
            await GrantDataAccessAsync(identityContext, principalId);
        }

        logger.LogInformation("Database deployment completed successfully.");
    }

    private static async Task ConfigureSqlUserAsync(DbContext context, string password)
    {
        if (string.IsNullOrWhiteSpace(password) || password.Length < 16 || password.Length > 128)
        {
            throw new ArgumentException("The application password must contain between 16 and 128 characters.", nameof(password));
        }

        const string sql = """
            IF EXISTS (
                SELECT 1 FROM sys.database_principals
                WHERE name = N'eshop_app' AND authentication_type_desc <> N'DATABASE'
            )
                THROW 50002, 'eshop_app exists but is not a contained SQL user.', 1;

            DECLARE @statement nvarchar(max);
            IF EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'eshop_app')
                SET @statement = N'ALTER USER [eshop_app] WITH PASSWORD = ' + QUOTENAME(@password, '''');
            ELSE
                SET @statement = N'CREATE USER [eshop_app] WITH PASSWORD = ' + QUOTENAME(@password, '''');
            EXEC sys.sp_executesql @statement;
            ALTER ROLE db_datareader ADD MEMBER [eshop_app];
            ALTER ROLE db_datawriter ADD MEMBER [eshop_app];
            GRANT CONNECT TO [eshop_app];
            """;

        await context.Database.ExecuteSqlRawAsync(sql,
            new SqlParameter("@password", SqlDbType.NVarChar, 128) { Value = password });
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
