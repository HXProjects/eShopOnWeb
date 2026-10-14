using Microsoft.Azure.Functions.Worker;
using Microsoft.Extensions.Logging;
using Azure.Storage.Blobs;
using Azure.Storage.Blobs.Models;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using System.Text.Json;
using System.Threading.Tasks;

namespace OrderItemsReserver;

public class OrderRequest
{
    private readonly ILogger<OrderRequest> _logger;
    private readonly BlobServiceClient _blobServiceClient;

    public OrderRequest(ILogger<OrderRequest> logger, BlobServiceClient blobServiceClient)
    {
        _logger = logger;
        _blobServiceClient = blobServiceClient;
    }

    [Function("OrderRequest")]
    public async Task<IActionResult> Run(
        [HttpTrigger(AuthorizationLevel.Function, "post")] HttpRequest req)
    {
        var payload = await req.ReadFromJsonAsync<OrderReservationPayload>();

        if (payload is null || payload.OrderId <= 0 ||
            payload.Items is null || payload.Items.Count == 0)
        {
            return new BadRequestObjectResult(
                "A valid orderId and at least one item are required.");
        }

        _logger.LogInformation(
            "Received order {OrderId} with {ItemCount} item lines",
            payload.OrderId,
            payload.Items.Count);

        await UploadOrderRequestAsync(payload);

        return new OkObjectResult(new { received = true, orderId = payload.OrderId });
    }

    private async Task UploadOrderRequestAsync(OrderReservationPayload payload)
    {
        var container = _blobServiceClient.GetBlobContainerClient("order-requests");
        await container.CreateIfNotExistsAsync();
    
        var blob = container.GetBlobClient($"{payload.OrderId}.json");
        var json = BinaryData.FromObjectAsJson(
            payload,
            new JsonSerializerOptions(JsonSerializerDefaults.Web));
    
        await blob.UploadAsync(json, new BlobUploadOptions
        {
            HttpHeaders = new BlobHttpHeaders { ContentType = "application/json" }
        });
    }
}
