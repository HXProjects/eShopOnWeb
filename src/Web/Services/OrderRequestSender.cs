using System.Linq;
using System.Net.Http;
using System.Net.Http.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Configuration;
using Microsoft.eShopWeb.ApplicationCore.Entities.OrderAggregate;
using Microsoft.eShopWeb.ApplicationCore.Interfaces;

namespace Microsoft.eShopWeb.Web.Services;

public sealed class OrderRequestSender(
    HttpClient httpClient,
    IConfiguration configuration) : IOrderRequestSender
{
    public async Task SendAsync(Order order, CancellationToken cancellationToken)
    {
        var functionUrl = configuration["OrderItemsReserver:Url"]
            ?? throw new InvalidOperationException(
                "OrderItemsReserver:Url configuration is missing.");

        var functionKey = configuration["OrderItemsReserver:FunctionKey"];

        var payload = new
        {
            orderId = order.Id,
            shippingAddress = new
            {
                street = order.ShipToAddress.Street,
                city = order.ShipToAddress.City,
                state = order.ShipToAddress.State,
                country = order.ShipToAddress.Country,
                zipCode = order.ShipToAddress.ZipCode
            },
            finalPrice = order.Total(),
            items = order.OrderItems.Select(item => new
            {
                itemId = item.ItemOrdered.CatalogItemId,
                quantity = item.Units
            })
        };

        using var request = new HttpRequestMessage(HttpMethod.Post, functionUrl)
        {
            Content = JsonContent.Create(payload)
        };

        if (!string.IsNullOrWhiteSpace(functionKey))
        {
            request.Headers.Add("x-functions-key", functionKey);
        }

        using var response = await httpClient.SendAsync(request, cancellationToken);
        response.EnsureSuccessStatusCode();
    }
}