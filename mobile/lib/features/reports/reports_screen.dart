import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/utils/format.dart';
import '../../core/utils/report_export.dart';
import '../../core/widgets/bar_chart.dart';
import '../../core/widgets/widgets.dart';
import '../authentication/session.dart';

const reportTypes = <(String, String, String)>[
  ('collections', 'Collections', 'Money received in the period, by method'),
  ('revenue', 'Revenue', 'Recognized membership revenue vs collections'),
  ('memberships', 'Memberships', 'New, renewals and plan mix'),
  ('renewals', 'Renewals', 'Memberships due and renewed'),
  ('attendance', 'Attendance', 'Check-ins and busiest days'),
  ('leads', 'Enquiries', 'Leads and conversion'),
  (
    'staff-performance',
    'Staff performance',
    'Registrations and collections by staff'
  ),
  ('expenses', 'Expenses', 'Spending by category'),
  ('profit', 'Operating result', 'Collections minus expenses (cash view)'),
];

/// Mirrors the server's plan rules: Basic has collections and attendance; the rest need Standard.
bool reportInPlan(ActiveWorkspace ws, String name) {
  if (name == 'collections' || name == 'attendance') return true;
  if (name == 'expenses' || name == 'profit') return ws.hasFeature('expenses');
  return ws.hasFeature('advanced_reports');
}

typedef ReportQuery = ({String name, String preset});

final reportProvider = FutureProvider.autoDispose.family<Json, ReportQuery>(
    (ref, q) => ref
        .watch(apiProvider)
        .get<Json>('/reports/${q.name}', query: {'preset': q.preset}));

/// Reports. Labels follow the backend: collections are cash received, never presented as profit.
class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  String _name = 'collections';
  String _preset = 'month';

  ReportQuery get _q => (name: _name, preset: _preset);

  Future<void> _exportFormat(String format) async {
    final ws = ref.read(workspaceProvider)!;
    final meta = reportTypes.firstWhere((r) => r.$1 == _name);
    if (format == 'csv') {
      final csv = await runAction(
          context,
          () => ref.read(apiProvider).getText('/reports/$_name/export.csv',
              query: {'preset': _preset}));
      if (csv == null || !mounted) return;
      await Clipboard.setData(ClipboardData(text: csv));
      if (mounted) {
        showSuccess(context,
            'CSV copied to clipboard (${csv.split('\n').length - 1} rows)');
      }
      return;
    }
    final data = ref.read(reportProvider(_q)).valueOrNull ??
        await runAction(
          context,
          () => ref
              .read(apiProvider)
              .get<Json>('/reports/$_name', query: {'preset': _preset}),
        );
    if (data == null || !mounted) return;
    if (format == 'pdf') {
      await runAction(
        context,
        () => exportReportPdf(
          gymName: ws.gymName,
          reportTitle: meta.$2,
          presetLabel: titleCase(_preset),
          data: data,
          currency: ws.currency,
        ),
      );
    } else if (format == 'excel') {
      await runAction(
        context,
        () => exportReportExcel(
          gymName: ws.gymName,
          reportTitle: meta.$2,
          presetLabel: titleCase(_preset),
          data: data,
          currency: ws.currency,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider)!;
    final inPlan = reportInPlan(ws, _name);
    final report = inPlan
        ? ref.watch(reportProvider(_q))
        : const AsyncValue<Json>.loading();
    final canExport = ws.hasFeature('advanced_reports');
    final t = Theme.of(context).textTheme;
    final meta = reportTypes.firstWhere((r) => r.$1 == _name);
    return Scaffold(
      appBar: AppBar(title: const Text('Reports'), actions: [
        if (!canExport)
          IconButton(
            tooltip: 'Exports are on the Standard plan',
            icon: const Icon(Icons.lock_outline),
            onPressed: () => showError(
                context,
                ApiException(
                    'PDF, Excel and CSV exports are available on the Standard plan and above.')),
          )
        else
          PopupMenuButton<String>(
            tooltip: 'Download / Share report',
            icon: const Icon(Icons.download_outlined),
            onSelected: _exportFormat,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'pdf',
                child: Row(children: [
                  Icon(Icons.picture_as_pdf_outlined,
                      size: 18, color: FnColors.danger),
                  SizedBox(width: 8),
                  Text('Download / Share PDF'),
                ]),
              ),
              PopupMenuItem(
                value: 'excel',
                child: Row(children: [
                  Icon(Icons.table_chart_outlined,
                      size: 18, color: FnColors.success),
                  SizedBox(width: 8),
                  Text('Download / Share Excel (.xlsx)'),
                ]),
              ),
              PopupMenuItem(
                value: 'csv',
                child: Row(children: [
                  Icon(Icons.content_copy_outlined, size: 18),
                  SizedBox(width: 8),
                  Text('Copy CSV'),
                ]),
              ),
            ],
          ),
      ]),
      body: ListView(
          padding: const EdgeInsets.fromLTRB(
              FnSpace.lg, FnSpace.lg, FnSpace.lg, FnSpace.xxl),
          children: [
            DropdownButtonFormField<String>(
              value: _name,
              decoration: const InputDecoration(labelText: 'Report'),
              items: [
                for (final (v, l, _) in reportTypes)
                  DropdownMenuItem(
                    value: v,
                    child: Row(children: [
                      Text(l),
                      if (!reportInPlan(ws, v)) ...[
                        const SizedBox(width: 6),
                        const Icon(Icons.lock_outline,
                            size: 14, color: FnColors.muted),
                      ],
                    ]),
                  ),
              ],
              onChanged: (v) => setState(() => _name = v!),
            ),
            const SizedBox(height: FnSpace.sm),
            Text(meta.$3, style: t.bodySmall),
            const SizedBox(height: FnSpace.md),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'today', label: Text('Today')),
                ButtonSegment(value: 'week', label: Text('Week')),
                ButtonSegment(value: 'month', label: Text('Month')),
                ButtonSegment(value: 'year', label: Text('Year')),
              ],
              selected: {_preset},
              onSelectionChanged: (s) => setState(() => _preset = s.first),
            ),
            const SizedBox(height: FnSpace.lg),
            if (!inPlan)
              SizedBox(
                height: 340,
                child: LockedFeature(
                    title: meta.$2,
                    planNeeded: 'Standard',
                    description:
                        'Collections and attendance reports are on every plan. '
                        '${meta.$2} and the other detailed reports are on Standard and above.'),
              )
            else ...[
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: Icon(
                      canExport
                          ? Icons.picture_as_pdf_outlined
                          : Icons.lock_outline,
                      size: 18,
                      color: canExport ? FnColors.danger : FnColors.muted,
                    ),
                    label: const Text('Export PDF'),
                    onPressed: canExport
                        ? () => _exportFormat('pdf')
                        : () => showError(
                            context,
                            ApiException(
                                'PDF export is available on the Standard plan and above.')),
                  ),
                ),
                const SizedBox(width: FnSpace.sm),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          canExport ? FnColors.ink : FnColors.line,
                      foregroundColor:
                          canExport ? FnColors.lime : FnColors.muted,
                    ),
                    icon: Icon(
                      canExport
                          ? Icons.table_chart_outlined
                          : Icons.lock_outline,
                      size: 18,
                    ),
                    label: const Text('Export Excel'),
                    onPressed: canExport
                        ? () => _exportFormat('excel')
                        : () => showError(
                            context,
                            ApiException(
                                'Excel export is available on the Standard plan and above.')),
                  ),
                ),
              ]),
              const SizedBox(height: FnSpace.md),
              AsyncView<Json>(
                value: report,
                onRetry: () => ref.invalidate(reportProvider(_q)),
                builder: (d) => ReportBody(data: d, currency: ws.currency),
              ),
            ],
          ]),
    );
  }
}

/// Generic renderer: summary key/values, an optional monthly chart, and breakdown tables.
class ReportBody extends StatelessWidget {
  const ReportBody({super.key, required this.data, required this.currency});

  final Json data;
  final String currency;

  static final _decimal = RegExp(r'^-?\d+\.\d{2}$');

  String _fmt(Object? v) {
    if (v == null) return '—';
    if (v is String && _decimal.hasMatch(v))
      return money(v, currency: currency);
    if (v is num) return NumberFormat.decimalPattern('en_IN').format(v);
    if (v is String && DateTime.tryParse(v) != null && v.length == 10)
      return dateLabel(v);
    return '$v';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final summary = (data['summary'] as Map?)?.cast<String, dynamic>();
    final monthly = (data['monthly'] as List?)?.cast<Json>();
    final tables = <String, List<Json>>{
      for (final e in data.entries)
        if (e.value is List &&
            e.key != 'monthly' &&
            (e.value as List).isNotEmpty &&
            (e.value as List).first is Map)
          e.key: (e.value as List).cast<Json>(),
    };
    final hasContent = (summary?.isNotEmpty ?? false) || tables.isNotEmpty;
    if (!hasContent)
      return const EmptyState(
          icon: Icons.bar_chart, title: 'No data for this period');

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (summary != null && summary.isNotEmpty)
        ListCard(children: [
          for (final e in summary.entries)
            KeyValueRow(titleCase(e.key), _fmt(e.value))
        ]),
      if (data['notes'] is String) ...[
        const SizedBox(height: FnSpace.sm),
        Text(data['notes'] as String, style: t.bodySmall),
      ],
      if (monthly != null && monthly.isNotEmpty) ...[
        const SectionHeader('Monthly collections'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(FnSpace.lg),
            child: SimpleBarChart(
              values: [for (final m in monthly) toNum(m['collections'])],
              labels: [
                for (final m in monthly)
                  DateFormat('MMM').format(DateTime.parse('${m['month']}-01'))
              ],
              format: (v) => money(v, currency: currency),
            ),
          ),
        ),
      ],
      for (final e in tables.entries) ...[
        SectionHeader(titleCase(e.key)),
        Card(
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingTextStyle: t.labelSmall,
              dataTextStyle: t.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.onSurface),
              columnSpacing: FnSpace.xl,
              columns: [
                for (final k in e.value.first.keys
                    .where((k) => !k.endsWith('_id') && k != 'id'))
                  DataColumn(label: Text(titleCase(k).toUpperCase())),
              ],
              rows: [
                for (final row in e.value.take(200))
                  DataRow(cells: [
                    for (final k in row.keys
                        .where((k) => !k.endsWith('_id') && k != 'id'))
                      DataCell(Text(_fmt(row[k]))),
                  ]),
              ],
            ),
          ),
        ),
      ],
    ]);
  }
}
