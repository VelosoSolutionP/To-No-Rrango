/// The printable copy of a note (DANFE on A4, NFC-e on an 80 mm roll), built from the authorized XML.
/// A simplified layout: check it with the accountant before showing it to an inspector.
library;

import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:xml/xml.dart';

import '../core/format.dart';
import 'kit.dart';

/// The stored XML may carry events (cancellation, correction letter) glued after the note.
String onlyNote(String xml) {
  final cut = xml.indexOf(RegExp(r'\n<!-- (evento|carta)'));
  return cut > 0 ? xml.substring(0, cut) : xml;
}

XmlElement? _first(XmlNode? parent, String name) => parent?.descendants.whereType<XmlElement>().where((e) => e.name.local == name).firstOrNull;

String _val(XmlNode? parent, String name) => _first(parent, name)?.innerText.trim() ?? '';

String _money(String value) => brl((double.tryParse(value) ?? 0) * 100).replaceAll('R\$ ', '');

String _qty(String value) => qty(double.tryParse(value) ?? 0);

String keyGroups(String key) => key.replaceAllMapped(RegExp(r'\d{4}(?=\d)'), (m) => '${m[0]} ');

String formatDocument(String value) {
  if (value.length == 14) {
    return '${value.substring(0, 2)}.${value.substring(2, 5)}.${value.substring(5, 8)}/${value.substring(8, 12)}-${value.substring(12)}';
  }
  if (value.length == 11) return '${value.substring(0, 3)}.${value.substring(3, 6)}.${value.substring(6, 9)}-${value.substring(9)}';
  return value;
}

/// The standard PDF fonts only draw Latin-1.
String _latin(String text) => String.fromCharCodes(text.replaceAll(RegExp('[–—]'), '-').runes.map((r) => r < 256 ? r : 63));

pw.Widget _t(String text, {double size = 8, bool bold = false, pw.TextAlign? align}) => pw.Text(
  _latin(text),
  textAlign: align,
  style: pw.TextStyle(fontSize: size, fontWeight: bold ? pw.FontWeight.bold : null),
);

pw.Widget _box(String label, String value, {bool bold = false}) => pw.Container(
  width: double.infinity,
  padding: const pw.EdgeInsets.all(3),
  decoration: pw.BoxDecoration(border: pw.Border.all(width: .5)),
  child: pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      _t(label.toUpperCase(), size: 6),
      _t(value, bold: bold),
    ],
  ),
);

pw.Widget _row(List<(int, pw.Widget)> cells) => pw.Row(
  crossAxisAlignment: pw.CrossAxisAlignment.start,
  children: [for (final (flex, child) in cells) pw.Expanded(flex: flex, child: child)],
);

Future<Uint8List> danfePdf(String xml, {bool cancelled = false, bool homologation = false}) {
  final doc = XmlDocument.parse(onlyNote(xml));
  final ide = _first(doc, 'ide');
  final emit = _first(doc, 'emit');
  final dest = _first(doc, 'dest');
  final total = _first(doc, 'ICMSTot');
  final protocol = _first(doc, 'infProt');
  final address = _first(emit, 'enderEmit');
  final key = (_first(doc, 'infNFe')?.getAttribute('Id') ?? '').replaceAll(RegExp(r'\D'), '');
  final items = doc.descendants.whereType<XmlElement>().where((e) => e.name.local == 'det').toList();
  final test = homologation || _val(ide, 'tpAmb') == '2';
  final stamps = [if (cancelled) 'NOTA CANCELADA', if (test) 'SEM VALOR FISCAL - HOMOLOGACAO'];
  final pdf = pw.Document();

  if (_val(ide, 'mod') == '65') {
    final extra = _first(doc, 'infNFeSupl');
    const kinds = {'01': 'Dinheiro', '03': 'Cartão de crédito', '04': 'Cartão de débito', '17': 'PIX', '90': 'Sem pagamento', '99': 'Outros'};
    final payments = doc.descendants.whereType<XmlElement>().where((e) => e.name.local == 'detPag');
    final change = _val(_first(doc, 'pag'), 'vTroco');
    final consumer = dest == null
        ? 'CONSUMIDOR NÃO IDENTIFICADO'
        : 'CONSUMIDOR ${formatDocument(_val(dest, 'CPF') + _val(dest, 'CNPJ'))} ${_val(dest, 'xNome')}';
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.roll80,
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            _t(_val(emit, 'xNome'), size: 10, bold: true, align: pw.TextAlign.center),
            _t('CNPJ ${formatDocument(_val(emit, 'CNPJ'))} IE ${_val(emit, 'IE')}', align: pw.TextAlign.center),
            _t('${_val(address, 'xLgr')}, ${_val(address, 'nro')} - ${_val(address, 'xMun')}/${_val(address, 'UF')}', align: pw.TextAlign.center),
            pw.Divider(),
            _t('DANFE NFC-e - Documento Auxiliar da Nota Fiscal de Consumidor Eletrônica', bold: true, align: pw.TextAlign.center),
            pw.Divider(),
            for (final item in items)
              _t(
                '${_val(item, 'xProd')}\n  ${_qty(_val(item, 'qCom'))} ${_val(item, 'uCom')} x ${_money(_val(item, 'vUnCom'))} = ${_money(_val(item, 'vProd'))}',
              ),
            pw.Divider(),
            _t('Itens: ${items.length}   Desconto: ${_money(_val(total, 'vDesc'))}'),
            _t('VALOR A PAGAR R\$ ${_money(_val(total, 'vNF'))}', size: 10, bold: true),
            for (final p in payments) _t('${kinds[_val(p, 'tPag')] ?? _val(p, 'tPag')}: ${_money(_val(p, 'vPag'))}'),
            if (change.isNotEmpty) _t('Troco: ${_money(change)}'),
            pw.Divider(),
            _t('Consulte pela chave de acesso em ${_val(extra, 'urlChave')}', align: pw.TextAlign.center),
            _t(keyGroups(key), bold: true, align: pw.TextAlign.center),
            pw.Divider(),
            _t(consumer, align: pw.TextAlign.center),
            _t('NFC-e ${_val(ide, 'nNF')} série ${_val(ide, 'serie')}\nProtocolo ${_val(protocol, 'nProt')}', align: pw.TextAlign.center),
            if (_val(extra, 'qrCode').isNotEmpty)
              pw.Center(
                child: pw.Padding(
                  padding: const pw.EdgeInsets.all(6),
                  child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: _val(extra, 'qrCode'), width: 110, height: 110),
                ),
              ),
            for (final stamp in stamps) _t(stamp, size: 10, bold: true, align: pw.TextAlign.center),
          ],
        ),
      ),
    );
    return pdf.save();
  }

  final destAddress = _first(dest, 'enderDest');
  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(18),
      build: (_) => [
        for (final stamp in stamps) _t(stamp, size: 16, bold: true, align: pw.TextAlign.center),
        _row([
          (
            3,
            _box(
              'Emitente',
              '${_val(emit, 'xNome')}\n${_val(address, 'xLgr')}, ${_val(address, 'nro')} - ${_val(address, 'xBairro')}\n${_val(address, 'xMun')} - ${_val(address, 'UF')}',
              bold: true,
            ),
          ),
          (2, _box('DANFE', '${_val(ide, 'tpNF') == '0' ? 'ENTRADA' : 'SAÍDA'}\nNº ${_val(ide, 'nNF')} · Série ${_val(ide, 'serie')}', bold: true)),
        ]),
        if (key.length == 44)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 4),
            child: pw.BarcodeWidget(barcode: pw.Barcode.code128(), data: key, height: 36, drawText: false),
          ),
        _box('Chave de acesso', keyGroups(key), bold: true),
        _row([(3, _box('Natureza da operação', _val(ide, 'natOp'))), (2, _box('Protocolo de autorização', _val(protocol, 'nProt')))]),
        _row([(1, _box('CNPJ', formatDocument(_val(emit, 'CNPJ')))), (1, _box('Inscrição estadual', _val(emit, 'IE')))]),
        _row([(3, _box('Destinatário', _val(dest, 'xNome'))), (2, _box('CNPJ / CPF', formatDocument(_val(dest, 'CNPJ') + _val(dest, 'CPF'))))]),
        _box(
          'Endereço',
          '${_val(destAddress, 'xLgr')}, ${_val(destAddress, 'nro')} - ${_val(destAddress, 'xBairro')} - ${_val(destAddress, 'xMun')}/${_val(destAddress, 'UF')}',
        ),
        _row([
          (1, _box('Base ICMS', _money(_val(total, 'vBC')))),
          (1, _box('ICMS', _money(_val(total, 'vICMS')))),
          (1, _box('ICMS ST', _money(_val(total, 'vST')))),
          (1, _box('Produtos', _money(_val(total, 'vProd')))),
          (1, _box('Frete', _money(_val(total, 'vFrete')))),
          (1, _box('Desconto', _money(_val(total, 'vDesc')))),
          (1, _box('Total da nota', _money(_val(total, 'vNF')), bold: true)),
        ]),
        pw.SizedBox(height: 6),
        pw.TableHelper.fromTextArray(
          cellStyle: const pw.TextStyle(fontSize: 7),
          headerStyle: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold),
          columnWidths: const {1: pw.FlexColumnWidth(4)},
          headers: ['Código', 'Descrição', 'NCM', 'CST', 'CFOP', 'Un', 'Qtd', 'Unit.', 'Total'],
          data: [
            for (final item in items)
              [
                _val(item, 'cProd'),
                _val(item, 'xProd'),
                _val(item, 'NCM'),
                _val(_first(item, 'ICMS'), 'orig') + _val(_first(item, 'ICMS'), 'CST') + _val(_first(item, 'ICMS'), 'CSOSN'),
                _val(item, 'CFOP'),
                _val(item, 'uCom'),
                _qty(_val(item, 'qCom')),
                _money(_val(item, 'vUnCom')),
                _money(_val(item, 'vProd')),
              ].map(_latin).toList(),
          ],
        ),
        pw.SizedBox(height: 6),
        _box('Informações complementares', _val(_first(doc, 'infAdic'), 'infCpl')),
      ],
    ),
  );
  return pdf.save();
}

/// Kitchen and delivery ticket for an 80 mm printer. Not a fiscal document.
Future<Uint8List> ticketPdf(Map<String, dynamic> order, String storeName, String payment, String receiving) {
  final address = order['deliveryAddress'] as Map<String, dynamic>?;
  final code = order['code'] as String;
  final total = order['totalInCents'] as int;
  final pdf = pw.Document();
  pdf.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.roll80,
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          _t(storeName, size: 12, bold: true, align: pw.TextAlign.center),
          _t('Comanda #${code.length > 8 ? code.substring(code.length - 8) : code} - ${hourMinute(order['createdAt'] as String?)}', align: pw.TextAlign.center),
          _t('DOCUMENTO NÃO FISCAL', align: pw.TextAlign.center),
          pw.Divider(),
          _t('${order['customerName']}', size: 11, bold: true),
          _t('${order['customerPhone']}'),
          _t(receiving),
          if (address != null) _t('${address['street']}, ${address['number']} ${address['complement'] ?? ''} - ${address['district']}'),
          if (order['deliveryReference'] != null) _t('Ref.: ${order['deliveryReference']}'),
          pw.Divider(),
          for (final item in (order['items'] as List).cast<Map<String, dynamic>>()) ...[
            _t('${item['quantity']}x ${item['name']}   ${brl(item['totalInCents'] as int)}', size: 10),
            if ((item['options'] as List).isNotEmpty) _t('   ${(item['options'] as List).map((o) => (o as Map)['name']).join(', ')}'),
            if (item['notes'] != null) _t('   "${item['notes']}"'),
          ],
          pw.Divider(),
          if ((order['deliveryFeeInCents'] as int? ?? 0) > 0) _t('Entrega: ${brl(order['deliveryFeeInCents'] as int)}'),
          if ((order['discountInCents'] as int? ?? 0) > 0) _t('Desconto: - ${brl(order['discountInCents'] as int)}'),
          _t('Total: ${brl(total)}', size: 12, bold: true),
          _t('$payment - ${order['paymentStatus'] == 'Paid' ? 'PAGO' : 'A RECEBER: ${brl(total)}'}'),
          if (order['notes'] != null) _t('Obs.: ${order['notes']}'),
        ],
      ),
    ),
  );
  return pdf.save();
}
