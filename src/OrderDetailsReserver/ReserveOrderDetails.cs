using Microsoft.Azure.Functions.Worker;

namespace OrderDetailsReserver;

public class ReserveOrderDetails
{
    [Function(nameof(ReserveOrderDetails))]
    public Task RunAsync([ServiceBusTrigger("%OrderReservationsQueue%",
            Connection = "ServiceBusConnection")] string message, CancellationToken cancellationToken)
    {
        // to do
return Task.CompletedTask;
    }
}