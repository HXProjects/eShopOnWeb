using System.Collections.Generic;

namespace OrderItemsReserver;

public sealed class OrderReservationPayload
{
    public int OrderId { get; init; }
    public OrderShippingAddress ShippingAddress { get; init; } = new();
    public List<OrderReservationItem> Items { get; init; } = new();
    public decimal? FinalPrice { get; init; }
}

public sealed class OrderShippingAddress
{
    public string Street { get; init; } = string.Empty;
    public string City { get; init; } = string.Empty;
    public string State { get; init; } = string.Empty;
    public string Country { get; init; } = string.Empty;
    public string ZipCode { get; init; } = string.Empty;
}

public sealed class OrderReservationItem
{
    public int ItemId { get; init; }
    public int Quantity { get; init; }
}