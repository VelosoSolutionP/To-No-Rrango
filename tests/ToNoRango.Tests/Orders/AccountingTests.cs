using System.IO.Compression;
using ToNoRango.Application.Fiscal;
using ToNoRango.Domain.Fiscal;

namespace ToNoRango.Tests.Orders;

public sealed class AccountingTests
{
    private static AccountingContact Contact()
    {
        var contact = new AccountingContact(Guid.NewGuid(), Guid.NewGuid());
        contact.Update("Contadora Teste", "conta@exemplo.com", null, "Domínio", true, 5);
        return contact;
    }

    private static DateTimeOffset Local(int month, int day, int hour) => new(2026, month, day, hour, 0, 0, TimeSpan.FromHours(-3));

    [Fact]
    public void Needs_a_way_to_reach_the_accountant()
    {
        var contact = new AccountingContact(Guid.NewGuid(), Guid.NewGuid());

        Assert.Throws<ArgumentException>(() => contact.Update("Ana", null, null, null, false, 5));
        Assert.Throws<ArgumentException>(() => contact.Update("Ana", "sem-arroba", null, null, false, 5));
        Assert.Throws<ArgumentException>(() => contact.Update("Ana", "a@b.com", null, null, false, 29));
    }

    [Fact]
    public void Changing_who_receives_closes_the_old_link()
    {
        var contact = Contact();
        var token = contact.Token;

        contact.Update("Outro nome", "conta@exemplo.com", null, null, true, 7);
        Assert.Equal(token, contact.Token);

        contact.RecordDelivery("2026-11", "e-mail", Local(12, 5, 9));
        contact.Update("Outra pessoa", "outra@exemplo.com", null, null, true, 7);

        Assert.NotEqual(token, contact.Token);
        Assert.Null(contact.LastPeriod);
    }

    [Fact]
    public void Delivers_once_a_month_from_the_chosen_day_in_business_hours()
    {
        var contact = Contact();

        Assert.False(AccountingRules.IsDue(contact, Local(12, 4, 10), Local(12, 4, 10)));
        Assert.False(AccountingRules.IsDue(contact, Local(12, 5, 8), Local(12, 5, 8)));
        Assert.True(AccountingRules.IsDue(contact, Local(12, 5, 9), Local(12, 5, 9)));

        contact.RecordFailure("sem canal", Local(12, 5, 9));
        Assert.False(AccountingRules.IsDue(contact, Local(12, 5, 14), Local(12, 5, 14)));
        Assert.True(AccountingRules.IsDue(contact, Local(12, 6, 9), Local(12, 6, 9)));

        contact.RecordDelivery("2026-11", "WhatsApp", Local(12, 6, 9));
        Assert.False(AccountingRules.IsDue(contact, Local(12, 20, 10), Local(12, 20, 10)));
    }

    [Fact]
    public void Only_closed_months_of_the_last_year_are_offered()
    {
        var now = Local(1, 10, 12);

        Assert.Equal((2025, 12), AccountingRules.PreviousMonth(now));
        Assert.True(AccountingRules.IsAvailable(2025, 1, now));
        Assert.False(AccountingRules.IsAvailable(2026, 1, now));
        Assert.False(AccountingRules.IsAvailable(2024, 12, now));
        Assert.False(AccountingRules.IsAvailable(2025, 13, now));
    }

    [Fact]
    public void Empty_month_still_produces_the_spreadsheets()
    {
        var bytes = SalesReport.Zip("Loja", "2026-11", [], [], TimeSpan.FromHours(-3));

        using var zip = new ZipArchive(new MemoryStream(bytes), ZipArchiveMode.Read);
        Assert.Equal(["compras.csv", "resumo.txt", "vendas-por-dia.csv", "vendas.csv"], zip.Entries.Select(entry => entry.FullName).Order());
        using var reader = new StreamReader(zip.GetEntry("resumo.txt")!.Open());
        Assert.Contains("Total vendido: R$ 0,00", reader.ReadToEnd());
    }

    [Fact]
    public void Guides_statement_says_it_is_not_a_guide()
    {
        var text = AccountantPackageService.Statement(new FiscalAssessmentDto(2026, 11, "Lucro Presumido", 100000, 0, 1, 0,
            [new FiscalTaxLine("PIS", "PIS cumulativo", 650, 0, 650, "0,65%")], [], []));

        Assert.Contains("Não é guia de pagamento", text);
        Assert.Contains("PIS;PIS cumulativo;6,50;0,00;6,50;0,65%", text);
    }
}
