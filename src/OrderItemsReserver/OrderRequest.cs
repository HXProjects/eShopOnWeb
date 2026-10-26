using Microsoft.Azure.Functions.Worker;
using Microsoft.Extensions.Logging;
using Microsoft.Azure.Cosmos;
using Microsoft.Extensions.Configuration;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OrderItemsReserver;

public class OrderRequest
{
    private readonly ILogger<OrderRequest> _logger;
    private readonly Container _container;

    public OrderRequest(
        ILogger<OrderRequest> logger,
        CosmosClient cosmosClient,
        IConfiguration configuration)
    {
        _logger = logger;

        var databaseName = configuration["Cosmos:DatabaseName"];
        var containerName = configuration["Cosmos:ContainerName"];

        if (string.IsNullOrWhiteSpace(databaseName) ||
            string.IsNullOrWhiteSpace(containerName))
        {
            throw new InvalidOperationException(
                "Cosmos:DatabaseName and Cosmos:ContainerName are required.");
        }

        _container = cosmosClient.GetContainer(databaseName, containerName);
    }

    [Function("OrderRequest")]
    public async Task<IActionResult> Run(
        [HttpTrigger(AuthorizationLevel.Function, "post")] HttpRequest req)
    {
        var payload = await req.ReadFromJsonAsync<OrderReservationPayload>();

        if (payload is null)
        {
            _logger.LogWarning("Rejected order request: the request body is required.");
            return new BadRequestObjectResult("The request body is required.");
        }

        var errors = new List<string>();

        if (payload.OrderId <= 0)
        {
            errors.Add("orderId must be greater than zero.");
        }

        var address = payload.ShippingAddress;
        if (address is null ||
            string.IsNullOrWhiteSpace(address.Street) ||
            string.IsNullOrWhiteSpace(address.City) ||
            string.IsNullOrWhiteSpace(address.Country) ||
            string.IsNullOrWhiteSpace(address.ZipCode))
        {
            errors.Add("shippingAddress must include street, city, country, and zipCode.");
        }

        if (payload.Items is null || payload.Items.Count == 0)
        {
            errors.Add("At least one item is required.");
        }
        else if (payload.Items.Any(item =>
                     item is null || item.ItemId <= 0 || item.Quantity <= 0))
        {
            errors.Add("Each item must have an itemId and quantity greater than zero.");
        }

        if (!payload.FinalPrice.HasValue || payload.FinalPrice.Value < 0)
        {
            errors.Add("finalPrice is required and must not be negative.");
        }

        if (errors.Count > 0)
        {
            _logger.LogWarning(
                "Rejected order request for order {OrderId}: {ValidationErrors}",
                payload.OrderId,
                string.Join(" ", errors));
            return new BadRequestObjectResult(new { errors });
        }

        _logger.LogInformation(
            "Received order {OrderId} with {ItemCount} item lines",
            payload.OrderId,
            payload.Items?.Count);

        await SaveOrderAsync(payload, req.HttpContext.RequestAborted);

        return new OkObjectResult(new { received = true, orderId = payload.OrderId });
    }

    private async Task SaveOrderAsync(
        OrderReservationPayload payload,
        CancellationToken cancellationToken)
    {
        var id = payload.OrderId.ToString(CultureInfo.InvariantCulture);

        var document = new
        {
            id,
            orderId = payload.OrderId,
            shippingAddress = payload.ShippingAddress,
            items = payload.Items,
            finalPrice = payload.FinalPrice
        };

        await _container.UpsertItemAsync(
            document,
            new PartitionKey(id),
            cancellationToken: cancellationToken);
    }
}
