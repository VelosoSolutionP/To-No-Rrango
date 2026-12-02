using ToNoRango.Domain.Marketing;

namespace ToNoRango.Tests.Modules;

public class CarrinhoAbandonadoTests
{
    private static readonly DateTimeOffset T0 = new(2026, 12, 2, 12, 0, 0, TimeSpan.Zero);

    private static CartDraft Make() => new(Guid.NewGuid(), Guid.NewGuid(), "(31) 99999-0000", "Maria Silva", "[]", "1× Açaí", 1800, T0);

    [Fact]
    public void Telefone_e_guardado_no_formato_do_whatsapp() => Assert.Equal("5531999990000", Make().Phone);

    [Fact]
    public void Telefone_invalido_e_recusado() =>
        Assert.Throws<ArgumentException>(() => new CartDraft(Guid.NewGuid(), Guid.NewGuid(), "123", "A", "[]", "x", 1, T0));

    [Fact]
    public void So_lembra_depois_de_20_minutos_parado_e_antes_de_3_horas()
    {
        var draft = Make();

        Assert.False(draft.NeedsReminder(T0.AddMinutes(10)));
        Assert.True(draft.NeedsReminder(T0.AddMinutes(25)));
        Assert.False(draft.NeedsReminder(T0.AddHours(4)));
    }

    [Fact]
    public void Mexer_no_carrinho_adia_o_lembrete_e_ele_sai_uma_vez_so()
    {
        var draft = Make();
        draft.Update("31999990000", "Maria", "[]", "2× Açaí", 3600, T0.AddMinutes(15));

        Assert.False(draft.NeedsReminder(T0.AddMinutes(25)));
        Assert.True(draft.NeedsReminder(T0.AddMinutes(40)));

        draft.MarkReminded(T0.AddMinutes(40));
        draft.Update("31999990000", "Maria", "[]", "3× Açaí", 5400, T0.AddMinutes(41));
        Assert.False(draft.NeedsReminder(T0.AddMinutes(90)));
    }
}
