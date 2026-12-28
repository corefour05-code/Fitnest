import 'dart:io';

import 'package:excel/excel.dart' as xl;
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../network/api_client.dart';
import 'format.dart';

String _safeFileName(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '');

String _formatCell(Object? v, String currency) {
  if (v == null) return '';
  if (v is String && RegExp(r'^-?\d+\.\d{2}$').hasMatch(v)) {
    // Use plain INR prefix inside PDF built-in Helvetica (₹ glyph isn't in standard PDF Type1 font).
    return currency == 'INR' ? 'Rs. $v' : '$currency $v';
  }
  if (v is num) return NumberFormat.decimalPattern('en_IN').format(v);
  if (v is bool) return v ? 'Yes' : 'No';
  return '$v';
}

List<String> _pickColumns(List<Json> rows) {
  if (rows.isEmpty) return const [];
  return rows.first.keys
      .where((k) => !k.endsWith('_id') && k != 'id')
      .toList();
}

/// Picks the best detailed table from a report API response (`rows` first!).
(String, List<Json>) _primaryTable(Json data) {
  if (data['rows'] is List && (data['rows'] as List).isNotEmpty) {
    return ('Details', (data['rows'] as List).cast<Json>());
  }
  for (final e in data.entries) {
    if (e.value is List &&
        e.key != 'monthly' &&
        (e.value as List).isNotEmpty &&
        (e.value as List).first is Map) {
      return (titleCase(e.key), (e.value as List).cast<Json>());
    }
  }
  return ('Details', const []);
}

/// Generates a clean A4 PDF report and opens the system share sheet (WhatsApp / Save / Print).
Future<void> exportReportPdf({
  required String gymName,
  required String reportTitle,
  required String presetLabel,
  required Json data,
  required String currency,
}) async {
  final doc = pw.Document();
  final summary = (data['summary'] as Map?)?.cast<String, dynamic>() ?? {};
  final range = (data['range'] as Map?)?.cast<String, dynamic>();
  final rangeText = range != null && range['start'] != null
      ? '${range['start']} to ${range['end']}'
      : presetLabel;
  final (tableTitle, rows) = _primaryTable(data);
  final cols = _pickColumns(rows);

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(24),
      build: (ctx) => [
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(gymName,
                  style: pw.TextStyle(
                      fontSize: 18, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 2),
              pw.Text('$reportTitle Report',
                  style: const pw.TextStyle(
                      fontSize: 13, color: PdfColors.grey700)),
            ]),
            pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
              pw.Text('Period: $rangeText',
                  style: const pw.TextStyle(fontSize: 10)),
              pw.Text(
                  'Generated: ${DateFormat('d MMM yyyy, h:mm a').format(DateTime.now())}',
                  style: const pw.TextStyle(
                      fontSize: 9, color: PdfColors.grey600)),
            ]),
          ],
        ),
        pw.SizedBox(height: 12),
        pw.Divider(color: PdfColors.grey400),
        if (summary.isNotEmpty) ...[
          pw.SizedBox(height: 8),
          pw.Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              for (final e in summary.entries)
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                      horizontal: 10, vertical: 6),
                  decoration: pw.BoxDecoration(
                    color: PdfColors.grey100,
                    borderRadius: pw.BorderRadius.circular(4),
                    border: pw.Border.all(color: PdfColors.grey300),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(titleCase(e.key).toUpperCase(),
                          style: const pw.TextStyle(
                              fontSize: 7.5, color: PdfColors.grey700)),
                      pw.SizedBox(height: 2),
                      pw.Text(_formatCell(e.value, currency),
                          style: pw.TextStyle(
                              fontSize: 11, fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                ),
            ],
          ),
        ],
        pw.SizedBox(height: 14),
        if (rows.isEmpty)
          pw.Text('No records for this period.',
              style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey700))
        else ...[
          pw.Text('$tableTitle (${rows.length} rows)',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(
                fontSize: 8.5,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey900),
            cellStyle: const pw.TextStyle(fontSize: 8),
            cellPadding:
                const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            oddRowDecoration: const pw.BoxDecoration(color: PdfColors.grey100),
            headers: [for (final k in cols) titleCase(k)],
            data: [
              for (final r in rows)
                [for (final k in cols) _formatCell(r[k], currency)],
            ],
          ),
        ],
      ],
    ),
  );

  final dir = await getTemporaryDirectory();
  final file = File(
      '${dir.path}/${_safeFileName(gymName)}-${_safeFileName(reportTitle)}-${_safeFileName(rangeText)}.pdf');
  await file.writeAsBytes(await doc.save());
  await Share.shareXFiles(
    [XFile(file.path, mimeType: 'application/pdf')],
    text: '$gymName — $reportTitle Report ($rangeText)',
  );
}

/// Generates a real `.xlsx` Excel workbook (Summary + Detailed sheet) and shares/saves it.
Future<void> exportReportExcel({
  required String gymName,
  required String reportTitle,
  required String presetLabel,
  required Json data,
  required String currency,
}) async {
  final book = xl.Excel.createExcel();
  final defaultSheet = book.getDefaultSheet() ?? 'Sheet1';
  final summary = (data['summary'] as Map?)?.cast<String, dynamic>() ?? {};
  final range = (data['range'] as Map?)?.cast<String, dynamic>();
  final rangeText = range != null && range['start'] != null
      ? '${range['start']} to ${range['end']}'
      : presetLabel;
  final (tableTitle, rows) = _primaryTable(data);
  final cols = _pickColumns(rows);

  final sheet = book[reportTitle.length > 28 ? reportTitle.substring(0, 28) : reportTitle];
  if (defaultSheet != sheet.sheetName) {
    book.delete(defaultSheet);
  }

  final headerStyle = xl.CellStyle(
    bold: true,
    backgroundColorHex: xl.ExcelColor.fromHexString('#101315'),
    fontColorHex: xl.ExcelColor.fromHexString('#C8FF00'),
  );
  final titleStyle = xl.CellStyle(bold: true, fontSize: 13);

  sheet.appendRow([xl.TextCellValue('$gymName — $reportTitle Report')]);
  sheet.cell(xl.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0)).cellStyle = titleStyle;
  sheet.appendRow([xl.TextCellValue('Period: $rangeText')]);
  sheet.appendRow([xl.TextCellValue('')]);

  if (summary.isNotEmpty) {
    sheet.appendRow([xl.TextCellValue('SUMMARY'), xl.TextCellValue('VALUE')]);
    for (final e in summary.entries) {
      sheet.appendRow([
        xl.TextCellValue(titleCase(e.key)),
        xl.TextCellValue(_formatCell(e.value, currency)),
      ]);
    }
    sheet.appendRow([xl.TextCellValue('')]);
  }

  if (rows.isNotEmpty) {
    sheet.appendRow([xl.TextCellValue('$tableTitle (${rows.length})')]);
    final headerRowIndex = sheet.maxRows;
    sheet.appendRow([for (final k in cols) xl.TextCellValue(titleCase(k))]);
    for (var c = 0; c < cols.length; c++) {
      sheet
          .cell(xl.CellIndex.indexByColumnRow(
              columnIndex: c, rowIndex: headerRowIndex))
          .cellStyle = headerStyle;
    }
    for (final r in rows) {
      sheet.appendRow([
        for (final k in cols)
          () {
            final v = r[k];
            if (v is num) return xl.DoubleCellValue(v.toDouble());
            if (v is String && RegExp(r'^-?\d+\.\d{2}$').hasMatch(v)) {
              final d = double.tryParse(v);
              if (d != null) return xl.DoubleCellValue(d);
            }
            return xl.TextCellValue(_formatCell(v, currency));
          }(),
      ]);
    }
  }

  final bytes = book.encode();
  if (bytes == null) return;
  final dir = await getTemporaryDirectory();
  final file = File(
      '${dir.path}/${_safeFileName(gymName)}-${_safeFileName(reportTitle)}-${_safeFileName(rangeText)}.xlsx');
  await file.writeAsBytes(bytes);
  await Share.shareXFiles(
    [
      XFile(
        file.path,
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      ),
    ],
    text: '$gymName — $reportTitle Report ($rangeText)',
  );
}

/// Generates a crisp Payment Receipt / Invoice PDF and shares it (straight to WhatsApp, email, or print).
Future<void> sharePaymentReceiptPdf({
  required String gymName,
  required String memberName,
  String? memberCode,
  String? memberPhone,
  required String amount,
  required String method,
  required String receiptNo,
  required String paidAtLabel,
  String? reference,
  String? planName,
  String? gymAddress,
  String? gymPhone,
  String? taxId,
  String currency = 'INR',
}) async {
  final doc = pw.Document();
  final amtText = currency == 'INR' ? 'Rs. $amount' : '$currency $amount';

  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a5,
      margin: const pw.EdgeInsets.all(24),
      build: (ctx) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromHex('#101315'),
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(gymName,
                        style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 16,
                            fontWeight: pw.FontWeight.bold)),
                    if (gymAddress != null && gymAddress.isNotEmpty)
                      pw.Text(gymAddress,
                          style: const pw.TextStyle(
                              color: PdfColors.grey300, fontSize: 8.5)),
                    if (gymPhone != null && gymPhone.isNotEmpty)
                      pw.Text('Phone: $gymPhone',
                          style: const pw.TextStyle(
                              color: PdfColors.grey300, fontSize: 8.5)),
                    if (taxId != null && taxId.isNotEmpty)
                      pw.Text('GSTIN: $taxId',
                          style: const pw.TextStyle(
                              color: PdfColors.grey300, fontSize: 8.5)),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('RECEIPT',
                        style: pw.TextStyle(
                            color: PdfColor.fromHex('#C8FF00'),
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold)),
                    pw.Text('#$receiptNo',
                        style: const pw.TextStyle(
                            color: PdfColors.white, fontSize: 10)),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 18),
          pw.Text('RECEIVED FROM',
              style: pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.grey600,
                  fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 3),
          pw.Text(memberName,
              style:
                  pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
          if (memberCode != null && memberCode.isNotEmpty)
            pw.Text('Member ID: $memberCode',
                style: const pw.TextStyle(fontSize: 9.5)),
          if (memberPhone != null && memberPhone.isNotEmpty)
            pw.Text('Phone: $memberPhone',
                style: const pw.TextStyle(fontSize: 9.5)),
          pw.SizedBox(height: 16),
          pw.Divider(color: PdfColors.grey300),
          pw.SizedBox(height: 10),
          _kv('Date', paidAtLabel),
          if (planName != null && planName.isNotEmpty) _kv('Plan', planName),
          _kv('Payment method', method),
          if (reference != null && reference.isNotEmpty)
            _kv('Reference', reference),
          pw.SizedBox(height: 12),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: pw.BorderRadius.circular(6),
              border: pw.Border.all(color: PdfColors.grey300),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('AMOUNT PAID',
                    style: pw.TextStyle(
                        fontSize: 10, fontWeight: pw.FontWeight.bold)),
                pw.Text(amtText,
                    style: pw.TextStyle(
                        fontSize: 16, fontWeight: pw.FontWeight.bold)),
              ],
            ),
          ),
          pw.Spacer(),
          pw.Center(
            child: pw.Text(
              'Thank you for training with $gymName! · Generated by Fitnest',
              style:
                  const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey600),
            ),
          ),
        ],
      ),
    ),
  );

  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/receipt-${_safeFileName(receiptNo)}.pdf');
  await file.writeAsBytes(await doc.save());
  await Share.shareXFiles(
    [XFile(file.path, mimeType: 'application/pdf')],
    text:
        'Hi $memberName, here is your payment receipt #$receiptNo for $amtText ($method) at $gymName. Thank you!',
  );
}

pw.Widget _kv(String k, String v) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 3),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(k,
              style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
          pw.Text(v,
              style:
                  pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
        ],
      ),
    );
