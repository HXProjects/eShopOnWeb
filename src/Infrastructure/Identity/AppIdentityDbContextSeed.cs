using System;
using System.Linq;
using System.Threading.Tasks;
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;
using Microsoft.eShopWeb.ApplicationCore.Constants;

namespace Microsoft.eShopWeb.Infrastructure.Identity;

public class AppIdentityDbContextSeed
{
    public static async Task SeedAsync(AppIdentityDbContext identityDbContext,
        UserManager<ApplicationUser> userManager, RoleManager<IdentityRole> roleManager,
        bool migrateDatabase = true, bool seedDemoUsers = true)
    {
        if (migrateDatabase && identityDbContext.Database.IsSqlServer())
        {
            identityDbContext.Database.Migrate();
        }

        var administratorRole = BlazorShared.Authorization.Constants.Roles.ADMINISTRATORS;
        var productManagerRole = BlazorShared.Authorization.Constants.Roles.PRODUCT_MANAGERS;
        foreach (var role in new[] { administratorRole, productManagerRole })
        {
            if (!await roleManager.RoleExistsAsync(role))
            {
                EnsureSucceeded(await roleManager.CreateAsync(new IdentityRole(role)));
            }
        }

        if (!seedDemoUsers)
        {
            return;
        }

        await EnsureUserAsync(userManager, "demouser@microsoft.com");
        var productManager = await EnsureUserAsync(userManager, "productmgr@microsoft.com");
        if (!await userManager.IsInRoleAsync(productManager, productManagerRole))
        {
            EnsureSucceeded(await userManager.AddToRoleAsync(productManager, productManagerRole));
        }

        var adminUser = await EnsureUserAsync(userManager, "admin@microsoft.com");
        if (!await userManager.IsInRoleAsync(adminUser, administratorRole))
        {
            EnsureSucceeded(await userManager.AddToRoleAsync(adminUser, administratorRole));
        }
    }

    private static async Task<ApplicationUser> EnsureUserAsync(UserManager<ApplicationUser> userManager, string email)
    {
        var existing = await userManager.FindByNameAsync(email);
        if (existing != null)
        {
            return existing;
        }

        var user = new ApplicationUser { UserName = email, Email = email };
        EnsureSucceeded(await userManager.CreateAsync(user, AuthorizationConstants.DEFAULT_PASSWORD));
        return user;
    }

    private static void EnsureSucceeded(IdentityResult result)
    {
        if (!result.Succeeded)
        {
            throw new InvalidOperationException(
                $"Identity initialization failed: {string.Join("; ", result.Errors.Select(error => error.Description))}");
        }
    }
}
