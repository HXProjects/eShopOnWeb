using Mediator;
using Azure.Messaging.ServiceBus;
using Microsoft.eShopWeb.Web.Interfaces;
using Microsoft.eShopWeb.Web.Services;
using Microsoft.eShopWeb.ApplicationCore.Interfaces;

namespace Microsoft.eShopWeb.Web.Configuration;

public static class ConfigureWebServices
{
    public static IServiceCollection AddWebServices(this IServiceCollection services, IConfiguration configuration)
    {
        // Add Mediator support for the services
        services.AddMediator(options => options.ServiceLifetime = ServiceLifetime.Scoped);
        services.AddScoped<IBasketViewModelService, BasketViewModelService>();
        services.AddScoped<CatalogViewModelService>();
        services.AddScoped<ICatalogItemViewModelService, CatalogItemViewModelService>();
        services.AddScoped<IOrderReservationSender, OrderReservationSender>();
        services.Configure<CatalogSettings>(configuration);
        services.AddScoped<ICatalogViewModelService, CachedCatalogViewModelService>();
        services.AddHttpClient<IOrderRequestSender, OrderRequestSender>();
        services.AddSingleton<ServiceBusClient>(_ =>
        {
            var connectionString =
                configuration["ServiceBusConnection"]
                ?? throw new InvalidOperationException(
                    "ServiceBusConnection configuration is missing.");

            return new ServiceBusClient(connectionString);
        });
        services.AddSingleton<ServiceBusSender>(serviceProvider =>
        {
            var queueName = configuration["OrderReservationsQueue"]
                ?? throw new InvalidOperationException(
                    "OrderReservationsQueue configuration is missing.");

            return serviceProvider
                .GetRequiredService<ServiceBusClient>()
                .CreateSender(queueName);
        });

        return services;
    }
}
