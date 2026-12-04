/// Tax codes offered by regime. Simples Nacional and MEI use CSOSN and do not detach PIS/COFINS.
library;

bool isSimples(String? regime) => regime == 'SimplesNacional' || regime == 'Mei';

Map<String, String> icmsOptions(String? regime) => switch (regime) {
  'Mei' => {'102': '102 · Simples sem crédito', '300': '300 · Imune', '400': '400 · Não tributada (só NF-e)'},
  'SimplesNacional' => {
    '102': '102 · Sem permissão de crédito',
    '103': '103 · Isenção por faixa de receita',
    '300': '300 · Imune',
    '400': '400 · Não tributada',
    '500': '500 · ICMS já cobrado por ST',
  },
  _ => {'00': '00 · Tributada integralmente', '40': '40 · Isenta', '41': '41 · Não tributada', '60': '60 · ICMS cobrado por ST'},
};

Map<String, String> pisCofinsOptions(String? regime) => {
  for (final code in isSimples(regime) ? ['49'] : ['01', '02', '04', '06', '07', '08', '09']) code: code,
};

({String icms, String pisCofins, String pis, String cofins}) taxDefaults(String? regime) =>
    isSimples(regime) ? (icms: '102', pisCofins: '49', pis: '0', cofins: '0') : (icms: '00', pisCofins: '01', pis: '0,65', cofins: '3');
