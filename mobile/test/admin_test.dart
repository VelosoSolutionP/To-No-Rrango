import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tonorango/admin/danfe.dart';
import 'package:tonorango/admin/fiscal_office.dart';
import 'package:tonorango/admin/finance.dart';
import 'package:tonorango/admin/inventory.dart';
import 'package:tonorango/admin/kit.dart';
import 'package:tonorango/admin/photos.dart';
import 'package:tonorango/admin/settings.dart';
import 'package:tonorango/admin/tax_codes.dart';

void main() {
  test('typed money and quantities accept comma or dot', () {
    expect(toCents('1.234,56'), 123456);
    expect(toCents('12.5'), 1250);
    expect(toCents(''), 0);
    expect(money(1250), '12,50');
    expect(qty(1.5), '1,5');
    expect(qty(100), '100');
    expect(brDay('2026-12-04'), '04/12/2026');
  });

  test('installments add up to the total', () {
    expect(installments(100, 3), [33, 33, 34]);
  });

  test('cash flow puts overdue titles today and keeps the realized balance', () {
    final flow = cashFlow([
      {'type': 'Receivable', 'status': 'Settled', 'amountInCents': 1000, 'dueOn': '2026-12-01'},
      {'type': 'Payable', 'status': 'Open', 'amountInCents': 300, 'dueOn': '2026-11-01'},
      {'type': 'Receivable', 'status': 'Open', 'amountInCents': 500, 'dueOn': '2026-12-06'},
    ], DateTime(2026, 12, 4));
    expect(flow.realized, 1000);
    expect(flow.days.first.balance, 700);
    expect(flow.days[2].balance, 1200);
    expect(flow.days.length, 30);
  });

  test('a count records only the difference and a loss takes out', () {
    expect(stockChange('count', 8, 10), -2);
    expect(stockChange('Loss', 3, 10), -3);
    expect(stockChange('entry', -3, 10), 3);
    expect(stockChange('Adjustment', -1, 10), -1);
  });

  test('tax codes follow the regime', () {
    expect(taxDefaults('SimplesNacional').icms, '102');
    expect(icmsOptions('LucroReal').keys.first, '00');
    expect(pisCofinsOptions('Mei').keys, ['49']);
  });

  test('opening hours survive a round trip, with two shifts and closed days', () {
    const text = '1=11:00-15:00,18:00-23:00;6=18:00-02:00';
    final days = parseHours(text);
    expect(days.first.day, 1);
    expect(days.where((d) => d.open).map((d) => d.day), [1, 6]);
    expect(serializeHours(days), text);
    expect(parseHours(null).every((d) => d.open), isTrue);
  });

  test('barcodes pasted in any shape', () {
    expect(parseCodes('789-1000100103, 7896116900029\n7896116900029;'), ['7891000100103', '7896116900029']);
  });

  test('the printable note and the ticket become PDF files', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    String note(String model) =>
        '<nfeProc xmlns="http://www.portalfiscal.inf.br/nfe"><NFe><infNFe Id="NFe${'3' * 44}"><ide><mod>$model</mod><nNF>7</nNF><serie>1</serie><tpAmb>2</tpAmb></ide>'
        '<emit><xNome>Loja — Teste</xNome><CNPJ>11222333000181</CNPJ></emit><det><prod><cProd>1</cProd><xProd>Açaí 500ml</xProd><qCom>2</qCom><vUnCom>18</vUnCom><vProd>36</vProd></prod></det>'
        '<total><ICMSTot><vNF>36</vNF></ICMSTot></total></infNFe><infNFeSupl><qrCode>https://exemplo/qr</qrCode></infNFeSupl></NFe></nfeProc>\n<!-- evento --><x>';
    for (final model in ['55', '65']) {
      final bytes = await danfePdf(note(model), cancelled: true);
      expect(ascii.decode(bytes.sublist(0, 4)), '%PDF');
    }
    final ticket = await ticketPdf(
      {
        'code': 'ABC123456789',
        'customerName': 'Ana',
        'customerPhone': '31999990000',
        'totalInCents': 1800,
        'paymentStatus': 'Pending',
        'items': [
          {'quantity': 1, 'name': 'Açaí', 'totalInCents': 1800, 'options': []},
        ],
      },
      'Loja',
      'Dinheiro',
      'Balcão',
    );
    expect(ascii.decode(ticket.sublist(0, 4)), '%PDF');
  });

  test('spreadsheets quote what would break a column', () {
    expect(
      csv([
        ['a;b', 1],
      ]),
      '﻿"a;b";1',
    );
  });

  test('photo file names find their product', () {
    final items = [
      {'name': 'Pizza Margherita'},
      {'name': 'Pizza Margherita Grande'},
      {'name': 'Açaí 500ml'},
    ];
    expect(matchProduct('pizza-margherita-grande.jpg', items)?['name'], 'Pizza Margherita Grande');
    expect(matchProduct('acai 500ml.png', items)?['name'], 'Açaí 500ml');
    expect(matchProduct('IMG_0001.jpg', items), isNull);
  });
}
