namespace OrderDetailsReserver;

public sealed class OrderDetailsReservationMessage
{
    public int OrderId { get; init; }
    public List<OrderReservationItem> Items { get; init; }=new();
    
}
public sealed class OrderReservationItem
{
    public int ItemId { get; init; }
    public int Quantity { get; init; }
}