using System.Text.Json;
using Microsoft.AspNetCore.Identity;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Microsoft.eShopWeb.Infrastructure.Data;
using Microsoft.eShopWeb.Infrastructure.Identity;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Microsoft.eShopWeb.DataMigrationOrchestrator;

public static class Program
{
    public static async Task<int> Main(string[] args)
    {
        var builder = Host.CreateApplicationBuilder(args);
        builder.Services.AddDbContext<CatalogContext>(options =>
            options.UseSqlServer(CreateConnection(builder.Configuration, "CatalogConnection"),
                contextOwnsConnection: true, sqlServerOptionsAction: sql => sql.EnableRetryOnFailure()));
        builder.Services.AddDbContext<AppIdentityDbContext>(options =>
            options.UseSqlServer(CreateConnection(builder.Configuration, "IdentityConnection"),
                contextOwnsConnection: true, sqlServerOptionsAction: sql => sql.EnableRetryOnFailure()));
        builder.Services.AddIdentityCore<ApplicationUser>()
            .AddRoles<IdentityRole>()
            .AddEntityFrameworkStores<AppIdentityDbContext>();
        builder.Services.AddScoped<DataMigrationOrchestrator>();

        using var host = builder.Build();
        var logger = host.Services.GetRequiredService<ILoggerFactory>().CreateLogger("DatabaseDeployment");
        try
        {
            var principalIds = JsonSerializer.Deserialize<Guid[]>(
                builder.Configuration["SQL_APP_PRINCIPAL_IDS"]
                ?? throw new InvalidOperationException("SQL_APP_PRINCIPAL_IDS is required."))
                ?? throw new InvalidOperationException("SQL_APP_PRINCIPAL_IDS must contain an array of object IDs.");
            if (principalIds.Length == 0 || principalIds.Any(id => id == Guid.Empty))
            {
                throw new InvalidOperationException("At least one nonempty application principal object ID is required.");
            }

            using var scope = host.Services.CreateScope();
            await scope.ServiceProvider.GetRequiredService<DataMigrationOrchestrator>().RunAsync(principalIds);
            return 0;
        }
        catch (Exception exception)
        {
            logger.LogCritical(exception, "Database deployment failed. Do not deploy or swap the applications.");
            return 1;
        }
    }

    private static SqlConnection CreateConnection(IConfiguration configuration, string name)
    {
        var connectionString = configuration.GetConnectionString(name);
        if (string.IsNullOrWhiteSpace(connectionString))
        {
            throw new InvalidOperationException($"ConnectionStrings:{name} is required.");
        }

        var connection = new SqlConnection(connectionString);
        var token = configuration["SQL_ACCESS_TOKEN"];
        if (!string.IsNullOrWhiteSpace(token))
        {
            connection.AccessToken = token;
        }
        return connection;
    }
}
