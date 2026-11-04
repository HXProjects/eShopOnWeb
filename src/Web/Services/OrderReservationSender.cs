using Azure.Messaging.ServiceBus;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.eShopWeb.ApplicationCore.Entities.OrderAggregate;
using Microsoft.eShopWeb.ApplicationCore.Interfaces;

namespace Microsoft.eShopWeb.Web.Services;

public sealed class OrderReservationSender(
    ServiceBusSender serviceBusSender) : IOrderReservationSender
{
    public Task SendAsync(Order order, CancellationToken cancellationToken)
    {
        var payload = new
        {
            orderId = order.Id,
            items = order.OrderItems.Select(item => new
            {
                itemId = item.ItemOrdered.CatalogItemId,
                quantity = item.Units
            })
        };

        var message = new ServiceBusMessage(
            BinaryData.FromObjectAsJson(payload))
        {
            ContentType = "application/json"
        };

        return serviceBusSender.SendMessageAsync(message, cancellationToken);
    }
}
