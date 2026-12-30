// EN: Export the Presence Record (section 11). Four steps come before any
//     file leaves the phone:
//     - what the record covers (EXP-1): all places, or one country. "United
//       States only" is the original US Presence Record, the one handed to a
//       border officer, who should not be shown unrelated travel;
//     - whether to add days worked (WRK-8): off every time this screen opens,
//       never remembered, because what someone does in a country can affect
//       their right to be there;
//     - the format: PDF, text, image, CSV, day-by-day ledger, or print;
//     - a plain preview of what THAT file will contain (EXP-6, issue #43): places,
//       dates, how many stays and visits, and which personal details go with it.
//       It comes after the format because the day-by-day ledger covers other dates
//       and holds other details than the rest.
//     Only then the button that shares or prints.
// FR: Exporter la fiche de présence (section 11). Quatre étapes viennent avant
//     qu'un fichier ne quitte le téléphone :
//     - ce que couvre la fiche (EXP-1) : tous les lieux, ou un pays. « États-Unis
//       seulement » est la fiche de présence d'origine, celle remise à un agent
//       frontalier, à qui il ne faut pas montrer des voyages sans rapport ;
//     - ajouter ou non les jours travaillés (WRK-8) : désactivé à chaque
//       ouverture de cet écran, jamais mémorisé, car ce que l'on fait dans un pays
//       peut compter pour le droit d'y être ;
//     - le format : PDF, texte, image, CSV, registre jour par jour, ou impression ;
//     - un aperçu simple de ce que contiendra CE fichier (EXP-6, issue n° 43) :
//       lieux, dates, nombre de séjours et de visites, et quels détails personnels
//       l'accompagnent. Il vient après le format car le registre jour par jour couvre
//       d'autres dates et contient d'autres détails que le reste.
//     Ensuite seulement le bouton qui partage ou imprime.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:snowbird_in_usa_tracker/l10n/app_localizations.dart';
import 'package:snowbird_in_usa_tracker/logic/export_contents.dart';
import 'package:snowbird_in_usa_tracker/logic/presence_record.dart';
import 'package:snowbird_in_usa_tracker/models/place.dart';
import 'package:snowbird_in_usa_tracker/screens/missing_records_notice.dart';
import 'package:snowbird_in_usa_tracker/screens/place_names.dart';
import 'package:snowbird_in_usa_tracker/screens/section_heading.dart';
import 'package:snowbird_in_usa_tracker/services/record_exporter.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:snowbird_in_usa_tracker/state/presence_settings.dart';
import 'package:snowbird_in_usa_tracker/state/trip_repository.dart';

class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key});

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  // EN: The chosen scope; null means all places. Set on first build from the
  //     data: a user whose stays are all in the United States starts on the
  //     US-only record, exactly as before places existed.
  // FR: La portée choisie ; null signifie tous les lieux. Fixée au premier
  //     affichage d'après les données : un utilisateur dont tous les séjours
  //     sont aux États-Unis commence sur la fiche des États-Unis seuls,
  //     exactement comme avant les lieux.
  Place? _scope;
  bool _scopeSet = false;
  bool _includeWork = false;

  // EN: The PDF first: it is the record people hand over.
  // FR: Le PDF d'abord : c'est la fiche que l'on remet.
  ExportFormat _format = ExportFormat.pdf;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final repo = context.watch<TripRepository>();
    final settings = context.watch<PresenceSettings>();
    final countries = <Place>{
      for (final t in repo.trips) t.place.country,
      for (final v in repo.visits) v.place.country,
    };
    final ordered = [
      for (final c in PlaceCatalog.countries)
        if (countries.contains(c)) c,
      ...([
        for (final c in countries)
          if (!PlaceCatalog.countries.contains(c)) c,
      ]..sort((a, b) => a.code.compareTo(b.code))),
    ];
    if (!_scopeSet) {
      _scopeSet = true;
      _scope = ordered.length == 1 && ordered.single == Place.unitedStates
          ? Place.unitedStates
          : null;
    }
    final work = settings.workEnabled && _includeWork;
    final record = PresenceRecord.build(
      trips: repo.trips,
      visits: repo.visits,
      scope: _scope,
      tracked: settings.tracked,
      home: settings.home,
      includeWork: work,
      incomplete: repo.recordsProblem != StorageLoadProblem.none,
    );

    return Scaffold(
      appBar: AppBar(title: Text(strings.exportRecord)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          const MissingRecordsNotice(),
          SectionHeading(
            strings.exportScopeHeading,
            style: theme.textTheme.titleSmall,
          ),
          RadioGroup<String>(
            groupValue: _scope?.code ?? '',
            onChanged: (code) => setState(
              () => _scope =
                  code == null || code.isEmpty ? null : Place.parse(code),
            ),
            child: Column(
              children: [
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: '',
                  title: Text(strings.exportScopeAll),
                ),
                for (final c in ordered)
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: c.code,
                    title: Text(
                      strings.exportScopeOnly(placeShortName(strings, c)),
                    ),
                  ),
              ],
            ),
          ),
          if (settings.workEnabled)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(strings.exportIncludeWork),
              subtitle: Text(strings.exportIncludeWorkHelper),
              value: _includeWork,
              onChanged: (v) => setState(() => _includeWork = v),
            ),
          const SizedBox(height: 8),
          SectionHeading(
            strings.exportFormatsHeading,
            style: theme.textTheme.titleSmall,
          ),
          RadioGroup<ExportFormat>(
            groupValue: _format,
            onChanged: (f) => setState(() => _format = f ?? _format),
            child: Column(
              children: [
                for (final (format, icon, label) in [
                  (
                    ExportFormat.pdf,
                    Icons.picture_as_pdf_outlined,
                    strings.exportAsPdf
                  ),
                  (ExportFormat.text, Icons.notes, strings.exportAsText),
                  (
                    ExportFormat.image,
                    Icons.image_outlined,
                    strings.exportAsImage
                  ),
                  (
                    ExportFormat.csv,
                    Icons.table_chart_outlined,
                    strings.exportAsCsv
                  ),
                  (
                    ExportFormat.ledger,
                    Icons.calendar_view_day,
                    strings.exportAsLedger
                  ),
                  (
                    ExportFormat.print,
                    Icons.print_outlined,
                    strings.exportPrint
                  ),
                ])
                  RadioListTile<ExportFormat>(
                    contentPadding: EdgeInsets.zero,
                    value: format,
                    title: Text(label),
                    secondary: Icon(icon),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _Preview(
            contents: ExportContents.of(record, _format),
            workEnabled: settings.workEnabled,
          ),
          const SizedBox(height: 16),
          Builder(
            builder: (button) => FilledButton.icon(
              icon: Icon(
                _format == ExportFormat.print
                    ? Icons.print_outlined
                    : Icons.ios_share,
              ),
              label: Text(
                _format == ExportFormat.print
                    ? strings.exportPrint
                    : strings.exportShare,
              ),
              onPressed: _busy || record.entries.isEmpty
                  ? null
                  : () => _export(button, record, _format),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _export(
    BuildContext button,
    PresenceRecord record,
    ExportFormat format,
  ) async {
    final strings = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final localeName = strings.localeName;
    // EN: The share sheet points at the button on tablets.
    // FR: La feuille de partage pointe vers le bouton sur tablette.
    final box = button.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : const Rect.fromLTWH(0, 0, 1, 1);
    setState(() => _busy = true);
    try {
      switch (format) {
        case ExportFormat.pdf:
          await RecordExporter.sharePdf(
            record,
            strings: strings,
            localeName: localeName,
            origin: origin,
          );
        case ExportFormat.text:
          await RecordExporter.shareText(
            record,
            strings: strings,
            localeName: localeName,
            origin: origin,
          );
        case ExportFormat.image:
          await RecordExporter.shareImage(
            record,
            strings: strings,
            localeName: localeName,
            origin: origin,
          );
        case ExportFormat.csv:
          await RecordExporter.shareCsv(record, origin: origin);
        case ExportFormat.ledger:
          await RecordExporter.shareLedgerCsv(record, origin: origin);
        case ExportFormat.print:
          await RecordExporter.printRecord(
            record,
            strings: strings,
            localeName: localeName,
          );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(strings.exportError(e.toString()))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

// EN: What the file will contain, in plain words (EXP-6). [ExportContents] reads it from
//     what the file is written from; this only chooses the words.
// FR: Ce que contiendra le fichier, en mots simples (EXP-6). [ExportContents] le lit dans
//     ce dont le fichier est tiré ; ceci ne fait que choisir les mots.
class _Preview extends StatelessWidget {
  final ExportContents contents;
  final bool workEnabled;

  const _Preview({required this.contents, required this.workEnabled});

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final dates = DateFormat.yMMMMd(strings.localeName);
    final contents = this.contents;
    final from = contents.from;
    final to = contents.to;
    final work = [
      if (workEnabled)
        contents.includesWork
            ? strings.exportPreviewWorkYes
            : strings.exportPreviewWorkNo,
    ];
    final lines = <String>[
      if (contents.countries.isNotEmpty)
        strings.exportPreviewPlaces(
          [for (final p in contents.countries) placeShortName(strings, p)]
              .join(', '),
        ),
      ...switch (contents) {
        RecordContents() => [
            if (from != null && to != null)
              strings.exportPreviewDates(dates.format(from), dates.format(to)),
            strings.exportPreviewStays(contents.stays),
            strings.exportPreviewVisits(contents.visits),
            strings.exportPreviewTotals,
            if (contents.showsSpt) strings.recordSptLabel,
            strings.exportPreviewNames(contents.names),
            strings.exportPreviewNotes(contents.notes),
            strings.exportPreviewCrossings(contents.crossings),
            if (contents.assumedHome) strings.exportPreviewHome,
            ...work,
            if (contents.workDetails > 0)
              strings.exportPreviewWorkDetails(contents.workDetails),
          ],
        LedgerContents() => [
            if (from != null && to != null)
              strings.exportPreviewEveryDate(
                dates.format(from),
                dates.format(to),
              ),
            strings.exportPreviewRecordedDays(contents.recordedDays),
            if (contents.assumedDays > 0)
              strings.exportPreviewAssumedDays(contents.assumedDays),
            if (contents.notRecordedDays > 0)
              strings.exportPreviewNotRecordedDays(contents.notRecordedDays),
            ...work,
            strings.exportPreviewLedgerLeavesOut,
          ],
      },
      // EN: The very line the file will carry.
      // FR: La ligne même que portera le fichier.
      if (contents.incomplete) strings.recordIncomplete,
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Semantics(
          container: true,
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionHeading(
                strings.exportPreviewHeading,
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(line),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
