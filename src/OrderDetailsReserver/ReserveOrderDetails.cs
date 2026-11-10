using Azure;
using Azure.Messaging.ServiceBus;
using Azure.Storage.Blobs;
using Microsoft.Azure.Functions.Worker;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Logging;
using System.Text.Json;

namespace OrderDetailsReserver;

public class ReserveOrderDetails
{
    private readonly IConfiguration _configuration;
    private readonly ILogger<ReserveOrderDetails> _logger;
    
    public ReserveOrderDetails(IConfiguration configuration, ILogger<ReserveOrderDetails> logger)
    {
        _configuration = configuration;
        _logger = logger;
    }
    
    [Function(nameof(ReserveOrderDetails))]
    public async Task RunAsync(
        [ServiceBusTrigger("%OrderReservationsQueue%",
            Connection = "ServiceBusConnection", AutoCompleteMessages = false)] ServiceBusReceivedMessage message,
            ServiceBusMessageActions messageActions,
            CancellationToken cancellationToken)
    {
        OrderDetailsReservationMessage? order;
        try{
            order = JsonSerializer.Deserialize<OrderDetailsReservationMessage>(
                message.Body.ToString(),
                new JsonSerializerOptions(JsonSerializerDefaults.Web));
        }
        catch (JsonException ex)
        {
            _logger.LogWarning(
                ex,
                "Malformed order reservation JSON in message {MessageId}.",
                message.MessageId);

            await messageActions.DeadLetterMessageAsync(
                message,
                deadLetterReason: "MalformedOrderJson",
                deadLetterErrorDescription:
                    "Message body is not valid order JSON",
                cancellationToken: cancellationToken);

            return;
        }

        if (order is null ||
            order.OrderId <= 0 ||
            order.Items is null ||
            order.Items.Count == 0 ||
            order.Items.Any(i => i.ItemId <= 0 || i.Quantity <= 0))
        {
            _logger.LogWarning(
                 "Invalid order reservation message {MessageId}.",
                  message.MessageId);

                  await messageActions.DeadLetterMessageAsync(
                       message,
                       deadLetterReason: "InvalidOrder",
                       deadLetterErrorDescription:
                           "An order ID and at least one item with positive ID and quantity are required.",
                       cancellationToken: cancellationToken);

            return;           
        }
        try{

        await UploadOrderAsync(order, cancellationToken);
        }
        catch(Exception ex)when (
                        ex is RequestFailedException or
                              FormatException or
                              ArgumentException or
                              HttpRequestException or
                              InvalidOperationException)
        {
            _logger.LogError(
                ex,
                "Blob upload failed for order {OrderId}. Dead-lettering message.",
                order.OrderId);

            await messageActions.DeadLetterMessageAsync(
                message,
                deadLetterReason: "BlobUploadFailed",
                deadLetterErrorDescription:
                    "The order file could not be uploaded. Check function logs.",
                cancellationToken: cancellationToken);
        
            return;
        }

        await messageActions.CompleteMessageAsync(
            message,
            cancellationToken: cancellationToken);
    }

    private async Task UploadOrderAsync(OrderDetailsReservationMessage order, CancellationToken cancellationToken)
    {
        var blobName = $"{order.OrderId}.json";
        var json = JsonSerializer.Serialize(
            order,
            new JsonSerializerOptions(JsonSerializerDefaults.Web));

        var blobOptions = new BlobClientOptions();
        blobOptions.Retry.MaxRetries = 0;

        var connectionString = _configuration["OrderReservationsBlobConnection"]
        ?? throw new InvalidOperationException("OrderReservationsBlobConnection is missing");

        var containerName = _configuration["OrderReservationsBlobContainer"]
        ?? throw new InvalidOperationException("OrderReservationsBlobContainer is missing");

        for (var attempt = 1; attempt <= 3; attempt++)
        {
            cancellationToken.ThrowIfCancellationRequested();

            try
            {
                var blob = new BlobClient(
                    connectionString, containerName, blobName, blobOptions);

                await blob.UploadAsync(
                    BinaryData.FromString(json),
                    overwrite: true,
                    cancellationToken: cancellationToken);

                return;
            }
            catch (Exception ex) when (
                ex is RequestFailedException or
                FormatException or
                ArgumentException or
                HttpRequestException)
            {
                _logger.LogWarning(
                    ex,
                    "Blob upload attempt {Attempt}/3 failed for order {OrderId}.",
                    attempt,
                    order.OrderId);

                if (attempt == 3)
                {
                    throw;
                }

                await Task.Delay(TimeSpan.FromSeconds(2), cancellationToken);
            }
        }
    }
}