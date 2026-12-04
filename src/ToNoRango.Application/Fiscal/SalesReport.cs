using System.Globalization;
using System.IO.Compression;
using System.Text;
using ToNoRango.Domain.Inventory;
using ToNoRango.Domain.Orders;

namespace ToNoRango.Application.Fiscal;

public sealed record SalesTotals(int Sales, long TotalInCents, long DiscountInCents, long DeliveryFeeInCents, int Cancelled, int Open, int Purchases, long PurchasesInCents);

/// <summary>
/// The month of a store in plain spreadsheets, for any tax regime. No customer name, phone or address
/// goes in it.
/// </summary>
public static class SalesReport
{
    public static bool IsSale(Order order) =>
        order.Status != OrderStatus.Cancelled
        && order.PaymentStatus != PaymentStatus.Refunded
        && (order.Status == OrderStatus.Delivered || order.PaymentStatus == PaymentStatus.Paid);

    public static SalesTotals Totals(IReadOnlyList<Order> orders, IReadOnlyList<PurchaseEntry> purchases)
    {
        var sales = orders.Where(IsSale).ToList();
        var cancelled = orders.Count(order => order.Status == OrderStatus.Cancelled || order.PaymentStatus == PaymentStatus.Refunded);

        return new SalesTotals(
            sales.Count,
            sales.Sum(order => order.TotalInCents),
            sales.Sum(order => order.DiscountInCents),
            sales.Sum(order => order.DeliveryFeeInCents),
            cancelled,
            orders.Count - sales.Count - cancelled,
            purchases.Count,
            purchases.Sum(purchase => purchase.TotalInCents));
    }

    public static byte[] Zip(string storeName, string period, IReadOnlyList<Order> orders, IReadOnlyList<PurchaseEntry> purchases, TimeSpan offset)
    {
        var totals = Totals(orders, purchases);
        var sales = orders.Where(IsSale).OrderBy(order => order.CreatedAt).ToList();
        using var buffer = new MemoryStream();

        using (var zip = new ZipArchive(buffer, ZipArchiveMode.Create, leaveOpen: true))
        {
            var summary = new StringBuilder()
                .Append("Fechamento de ").Append(period).Append(" - ").Append(storeName).Append("\r\n\r\n")
                .Append("Vendas concluídas: ").Append(totals.Sales).Append("\r\n")
                .Append("Total vendido: R$ ").Append(Money(totals.TotalInCents)).Append("\r\n")
                .Append("  dos quais taxa de entrega: R$ ").Append(Money(totals.DeliveryFeeInCents)).Append("\r\n")
                .Append("Descontos concedidos: R$ ").Append(Money(totals.DiscountInCents)).Append("\r\n")
                .Append("Pedidos cancelados ou estornados (fora do total): ").Append(totals.Cancelled).Append("\r\n")
                .Append("Pedidos ainda em aberto (fora do total): ").Append(totals.Open).Append("\r\n")
                .Append("Compras lançadas no estoque: ").Append(totals.Purchases).Append(" (R$ ").Append(Money(totals.PurchasesInCents)).Append(")\r\n\r\n")
                .Append("Por forma de pagamento:\r\n");

            foreach (var group in sales.GroupBy(order => order.PaymentMethod).OrderBy(group => group.Key))
            {
                summary.Append("  ").Append(Payment(group.Key)).Append(": ").Append(group.Count()).Append(" venda(s), R$ ").Append(Money(group.Sum(order => order.TotalInCents))).Append("\r\n");
            }

            summary.Append("\r\nVenda concluída = pedido entregue ou pago, pela data do pedido. Só entra o que foi registrado no sistema.\r\n")
                .Append("Relatório para conferência: não é documento fiscal nem guia.\r\n");
            Write(zip, "resumo.txt", summary.ToString());

            var list = new StringBuilder("data;hora;pedido;canal;pagamento;pago;produtos;desconto;entrega;total\r\n");

            foreach (var order in sales)
            {
                var at = order.CreatedAt.ToOffset(offset);
                list.Append(at.ToString("dd/MM/yyyy;HH:mm", CultureInfo.InvariantCulture)).Append(';')
                    .Append(order.Code).Append(';').Append(order.Channel).Append(';').Append(Payment(order.PaymentMethod)).Append(';')
                    .Append(order.PaymentStatus == PaymentStatus.Paid ? "sim" : "não marcado").Append(';')
                    .Append(Money(order.SubtotalInCents)).Append(';').Append(Money(order.DiscountInCents)).Append(';')
                    .Append(Money(order.DeliveryFeeInCents)).Append(';').Append(Money(order.TotalInCents)).Append("\r\n");
            }

            Write(zip, "vendas.csv", list.ToString());

            var days = new StringBuilder("data;vendas;total\r\n");

            foreach (var day in sales.GroupBy(order => order.CreatedAt.ToOffset(offset).Date))
            {
                days.Append(day.Key.ToString("dd/MM/yyyy", CultureInfo.InvariantCulture)).Append(';').Append(day.Count()).Append(';').Append(Money(day.Sum(order => order.TotalInCents))).Append("\r\n");
            }

            Write(zip, "vendas-por-dia.csv", days.ToString());

            var bought = new StringBuilder("data;nota;chave;total\r\n");

            foreach (var purchase in purchases.OrderBy(purchase => purchase.IssuedOn))
            {
                bought.Append(purchase.IssuedOn.ToString("dd/MM/yyyy", CultureInfo.InvariantCulture)).Append(';')
                    .Append(Cell(purchase.InvoiceNumber)).Append(';').Append(Cell(purchase.AccessKey)).Append(';')
                    .Append(Money(purchase.TotalInCents)).Append("\r\n");
            }

            Write(zip, "compras.csv", bought.ToString());

            foreach (var purchase in purchases.Where(purchase => purchase.NfeXml is not null))
            {
                Write(zip, $"xml-compras/{purchase.Id:N}.xml", purchase.NfeXml!, bom: false);
            }
        }

        return buffer.ToArray();
    }

    private static string Payment(PaymentMethod method) => method switch
    {
        PaymentMethod.Cash => "Dinheiro",
        PaymentMethod.Pix => "Pix",
        PaymentMethod.CardOnDelivery => "Cartão na entrega",
        PaymentMethod.Online => "Online",
        _ => method.ToString()
    };

    private static string Money(long cents) => (cents / 100m).ToString("0.00", CultureInfo.InvariantCulture).Replace('.', ',');

    /// <summary>Typed text never becomes a spreadsheet formula.</summary>
    private static string Cell(string? value)
    {
        var clean = (value ?? string.Empty).Replace(';', ',').Replace('\n', ' ').Replace('\r', ' ').Trim();
        return clean.Length > 0 && "=+-@".Contains(clean[0]) ? "'" + clean : clean;
    }

    private static void Write(ZipArchive zip, string path, string content, bool bom = true)
    {
        var entry = zip.CreateEntry(path, CompressionLevel.Optimal);
        using var writer = new StreamWriter(entry.Open(), new UTF8Encoding(bom));
        writer.Write(content);
    }
}
