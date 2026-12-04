/** Tax codes offered by regime. Simples Nacional and MEI use CSOSN and do not detach PIS/COFINS. */
export type TaxRegime = "LucroPresumido" | "LucroReal" | "SimplesNacional" | "Mei";

export const isSimples = (regime: TaxRegime | null | undefined) => regime === "SimplesNacional" || regime === "Mei";

export function icmsOptions(regime: TaxRegime | null | undefined): [string, string][] {
  if (regime === "Mei") {
    return [["102", "102 · Simples sem crédito"], ["300", "300 · Imune"], ["400", "400 · Não tributada (só NF-e)"]];
  }

  if (regime === "SimplesNacional") {
    return [["102", "102 · Sem permissão de crédito"], ["103", "103 · Isenção por faixa de receita"], ["300", "300 · Imune"], ["400", "400 · Não tributada"], ["500", "500 · ICMS já cobrado por ST"]];
  }

  return [["00", "00 · Tributada integralmente"], ["40", "40 · Isenta"], ["41", "41 · Não tributada"], ["60", "60 · ICMS cobrado por ST"]];
}

export const pisCofinsOptions = (regime: TaxRegime | null | undefined) => (isSimples(regime) ? ["49"] : ["01", "02", "04", "06", "07", "08", "09"]);

export const taxDefaults = (regime: TaxRegime | null | undefined) =>
  isSimples(regime)
    ? { icmsCst: "102", pisCofinsCst: "49", pisRate: "0", cofinsRate: "0" }
    : { icmsCst: "00", pisCofinsCst: "01", pisRate: "0,65", cofinsRate: "3" };
