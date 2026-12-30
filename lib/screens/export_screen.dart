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

import 'dart:io';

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

// EN: Creates and hands over one export; see RecordExporter.deliver.
// FR: Crée et remet un export ; voir RecordExporter.deliver.
typedef DeliverExport = Future<void> Function(
  PresenceRecord record,
  ExportFormat format, {
  required AppLocalizations strings,
  required Rect origin,
});

// EN: Why an export failed, as far as it changes what the user can do about it.
// FR: Pourquoi un export a échoué, dans la mesure où cela change ce que l'utilisateur peut
//     y faire.
enum _Failure { storageFull, other }

class ExportScreen extends StatefulWidget {
  // EN: Injected so tests can make an export fail or succeed without a phone.
  // FR: Injecté pour que les tests fassent échouer ou réussir un export sans téléphone.
  final DeliverExport deliver;

  const ExportScreen({super.key, this.deliver = RecordExporter.deliver});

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

  // EN: The last attempt's failure, shown until the user tries again or changes a choice:
  //     it speaks of an export as it was chosen then.
  // FR: L'échec du dernier essai, affiché jusqu'à un nouvel essai ou un changement de choix :
  //     il parle d'un export tel qu'il était choisi alors.
  _Failure? _failure;
  final _failureKey = GlobalKey();

  void _choose(VoidCallback change) => setState(() {
        change();
        _failure = null;
      });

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
            onChanged: (code) => _choose(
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
              onChanged: (v) => _choose(() => _includeWork = v),
            ),
          const SizedBox(height: 8),
          SectionHeading(
            strings.exportFormatsHeading,
            style: theme.textTheme.titleSmall,
          ),
          RadioGroup<ExportFormat>(
            groupValue: _format,
            onChanged: (f) => _choose(() => _format = f ?? _format),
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
          if (_failure case final failure?) ...[
            const SizedBox(height: 16),
            _FailureCard(
              key: _failureKey,
              failure: failure,
              // EN: The plain text holds what the PDF holds and needs neither drawing nor
              //     a printer. The two CSV files have no such stand-in.
              // FR: Le texte brut contient ce que contient le PDF et n'exige ni dessin ni
              //     imprimante. Les deux fichiers CSV n'ont pas de tel remplaçant.
              onPlainText: switch (_format) {
                ExportFormat.pdf ||
                ExportFormat.image ||
                ExportFormat.print =>
                  (context) => _export(context, record, ExportFormat.text),
                ExportFormat.text ||
                ExportFormat.csv ||
                ExportFormat.ledger =>
                  null,
              },
              onRetry: (context) => _export(context, record, _format),
            ),
          ],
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
    // EN: The share sheet points at the button on tablets.
    // FR: La feuille de partage pointe vers le bouton sur tablette.
    final box = button.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : const Rect.fromLTWH(0, 0, 1, 1);
    // EN: The format shown stays the one being sent, also when the plain text stands in.
    // FR: Le format affiché reste celui envoyé, même quand le texte brut le remplace.
    setState(() {
      _busy = true;
      _failure = null;
      _format = format;
    });
    try {
      await widget.deliver(record, format, strings: strings, origin: origin);
    } catch (e) {
      // EN: Only the kind of error, and only in the log: its text may name files, and says
      //     nothing useful to the user (NFR-5, issue #43).
      // FR: Seulement le genre d'erreur, et seulement au journal : son texte peut nommer des
      //     fichiers et ne dit rien d'utile à l'utilisateur (NFR-5, issue n° 43).
      debugPrint('[ExportScreen] Export failed: ${e.runtimeType}');
      if (mounted) setState(() => _failure = _kindOf(e));
      _showFailure();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // EN: 28 is ENOSPC, "no space left on device", on both iOS and Android.
  // FR: 28 est ENOSPC, « plus d'espace sur l'appareil », sur iOS comme sur Android.
  static _Failure _kindOf(Object error) =>
      error is FileSystemException && error.osError?.errorCode == 28
          ? _Failure.storageFull
          : _Failure.other;

  // EN: The message opens below the button, often below the screen: bring it into view.
  // FR: Le message s'ouvre sous le bouton, souvent sous l'écran : l'amener à la vue.
  void _showFailure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = _failureKey.currentContext;
      if (card != null) Scrollable.ensureVisible(card, alignment: 1);
    });
  }
}

// EN: What went wrong and what to do now, in words. It stays on screen, unlike a passing
//     message, and is a live region, so a screen reader says it at once.
// FR: Ce qui n'a pas marché et quoi faire, en mots. Il reste à l'écran, contrairement à un
//     message passager, et c'est une région active : un lecteur d'écran le dit aussitôt.
class _FailureCard extends StatelessWidget {
  final _Failure failure;
  final void Function(BuildContext button) onRetry;
  final void Function(BuildContext button)? onPlainText;

  const _FailureCard({
    super.key,
    required this.failure,
    required this.onRetry,
    required this.onPlainText,
  });

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final plainText = onPlainText;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              container: true,
              liveRegion: true,
              child: Text(
                [
                  switch (failure) {
                    _Failure.storageFull => strings.exportFailedStorage,
                    _Failure.other => strings.exportFailed,
                  },
                  if (plainText != null) strings.exportFailedPlainText,
                ].join(' '),
              ),
            ),
            const SizedBox(height: 12),
            Builder(
              builder: (button) => OutlinedButton(
                onPressed: () => onRetry(button),
                child: Text(strings.exportRetry),
              ),
            ),
            if (plainText != null) ...[
              const SizedBox(height: 8),
              Builder(
                builder: (button) => OutlinedButton(
                  onPressed: () => plainText(button),
                  child: Text(strings.exportSharePlainText),
                ),
              ),
            ],
          ],
        ),
      ),
    );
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
