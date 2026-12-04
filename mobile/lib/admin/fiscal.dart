/// Fiscal: issuing, received notes, setup and what goes to the accountant.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import 'fiscal_notes.dart';
import 'fiscal_office.dart';
import 'fiscal_setup.dart';
import 'inventory.dart';
import 'kit.dart';
import 'share.dart';

class FiscalPage extends StatelessWidget {
  const FiscalPage(this.panel, {super.key});

  final Panel panel;

  @override
  Widget build(BuildContext context) {
    final sales = panel.has('fiscal_nfce');
    final entry = panel.has('fiscal');
    Widget row(IconData icon, String title, String subtitle, Widget Function() page) => Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => openPage<void>(context, page()),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Fiscal')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          const Text('Recomendamos fortemente a consultoria de um contador antes de escolher a tributação.'),
          if (sales) ...[
            const Heading('Notas'),
            row(Icons.receipt_long, 'Emitir', 'NFC-e e NF-e dos pedidos pagos', () => IssuePage(panel)),
            row(Icons.fact_check_outlined, 'Conferência da IA fiscal', 'O que falta e o que fazer', () => ReviewPage(panel)),
            row(Icons.move_to_inbox, 'Notas recebidas', 'Direto da SEFAZ, pelo CNPJ', () => ReceivedPage(panel)),
            row(Icons.assignment_return_outlined, 'Devolução e ajuste', 'Nota avulsa', () => ManualNotePage(panel)),
            row(Icons.handyman_outlined, 'NFS-e (serviços)', 'Padrão nacional', () => ServiceNotesPage(panel)),
            const Heading('Configurar'),
            row(Icons.tune, 'Emitente e certificado', 'Dados da empresa, A1 e CSC', () => FiscalSetupPage(panel)),
            row(Icons.percent, 'Tributação dos produtos', 'NCM, CFOP e CST', () => ProductTaxPage(panel)),
            row(Icons.event_note, 'Obrigações e inutilização', 'SINTEGRA, SPED e números pulados', () => DutiesPage(panel)),
          ],
          const Heading('Contador'),
          if (sales) row(Icons.folder_zip_outlined, 'Fechamento do mês', 'Pacote com tudo para o contador', () => ClosingPage(panel)),
          if (entry) ...[
            row(Icons.input, 'Notas de entrada', 'Compras lançadas por XML', () => EntriesPage(panel)),
            row(Icons.menu_book_outlined, 'Apuração e livros', 'Impostos do mês, para conferência', () => BooksPage(panel)),
            row(Icons.history, 'Histórico e auditoria', 'Quem fez o quê', () => HistoryPage(panel)),
            row(Icons.handshake_outlined, 'Contador e parceiros', 'Convites e conversa', () => AccountantDeskPage(panel)),
            row(Icons.api, 'API e integrações', 'Chaves e avisos para outros sistemas', () => FiscalApiPage(panel)),
          ],
          row(Icons.table_chart_outlined, 'Tabelas CFOP e CST', 'Consulta', () => FiscalTablesPage(panel)),
        ],
      ),
    );
  }
}

/// "2026-12-04T10:00:00Z" -> "04/12 07:00".
String when(String? iso) => hourMinute(iso);

/// Sends a text file the server returned inside JSON.
Future<void> shareText(String content, String name, String mime) => shareBytes(utf8.encode(content), name, mime);

class EntriesPage extends StatelessWidget {
  const EntriesPage(this.panel, {super.key});

  final Panel panel;

  @override
  Widget build(BuildContext context) => DataPage<List<Json>>(
    title: 'Notas de entrada',
    load: () async => (await panel.list('${panel.base}/purchases')).where((p) => p['accessKey'] != null).toList(),
    fab: (context, data, reload) => FloatingActionButton.extended(
      onPressed: () => openPage<void>(context, InventoryPage(panel)).then((_) => reload()),
      icon: const Icon(Icons.upload_file),
      label: const Text('Importar XML'),
    ),
    builder: (context, data, reload) => Records(
      items: data,
      empty: 'Nenhuma NF-e de entrada importada. Importe pelo Estoque.',
      onRefresh: reload,
      search: (p) => '${p['invoiceNumber']} ${p['accessKey']}',
      tile: (p) => ListTile(
        title: Text('Nota ${p['invoiceNumber'] ?? '—'} · ${brDay(p['issuedOn'] as String?)}'),
        subtitle: Text('${p['accessKey']}'),
        trailing: Text(brl(p['totalInCents'] as int)),
        onTap: () => copy(context, '${p['accessKey']}'),
      ),
    ),
  );
}
