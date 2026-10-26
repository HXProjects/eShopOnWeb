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
            var appPassword = builder.Configuration["SQL_APP_PASSWORD"];
            if (string.IsNullOrWhiteSpace(appPassword) || appPassword.Length < 16 || appPassword.Length > 128)
            {
                throw new InvalidOperationException("SQL_APP_PASSWORD must contain between 16 and 128 characters.");
            }

            using var scope = host.Services.CreateScope();
            await scope.ServiceProvider.GetRequiredService<DataMigrationOrchestrator>()
                .RunAsync(Array.Empty<Guid>(), appPassword);
            foreach (var name in new[] { "CatalogConnection", "IdentityConnection" })
            {
                var appConnectionString = new SqlConnectionStringBuilder(
                    builder.Configuration.GetConnectionString(name))
                {
                    Authentication = SqlAuthenticationMethod.SqlPassword,
                    IntegratedSecurity = false,
                    UserID = "eshop_app",
                    Password = appPassword
                };
                await using var appConnection = new SqlConnection(appConnectionString.ConnectionString);
                await appConnection.OpenAsync();
                await using var command = appConnection.CreateCommand();
                command.CommandText = name == "CatalogConnection"
                    ? "SELECT COUNT(*) FROM dbo.Catalog;"
                    : "SELECT COUNT(*) FROM dbo.AspNetRoles;";
                await command.ExecuteScalarAsync();
            }
            logger.LogInformation("Application SQL authentication verified for both databases.");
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
