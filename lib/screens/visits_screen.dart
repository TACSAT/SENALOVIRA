// EN: Day visits (WRK-5): part of a day in another place without moving there.
//     One entry replaces a stay out and a stay back, which spares a commuter
//     dozens of entries. Each visit counts as a day present in its place by "any
//     part of the day".
// FR: Visites d'un jour (WRK-5) : une partie de journée dans un autre lieu, sans
//     y déménager. Une entrée remplace un séjour aller et un séjour retour, ce qui
//     épargne des dizaines d'entrées à un navetteur. Chaque visite compte comme un
//     jour de présence dans son lieu selon « toute partie du jour ».

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:snowbird_in_usa_tracker/l10n/app_localizations.dart';
import 'package:snowbird_in_usa_tracker/logic/input_limits.dart';
import 'package:snowbird_in_usa_tracker/models/day_visit.dart';
import 'package:snowbird_in_usa_tracker/models/place.dart';
import 'package:snowbird_in_usa_tracker/models/trip.dart';
import 'package:snowbird_in_usa_tracker/screens/pickers.dart';
import 'package:snowbird_in_usa_tracker/screens/place_names.dart';
import 'package:snowbird_in_usa_tracker/screens/place_picker_screen.dart';
import 'package:snowbird_in_usa_tracker/screens/value_row.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:snowbird_in_usa_tracker/state/presence_settings.dart';
import 'package:snowbird_in_usa_tracker/state/trip_repository.dart';

class VisitsScreen extends StatelessWidget {
  const VisitsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final repo = context.watch<TripRepository>();
    final visits = repo.visits;
    final dateFmt = DateFormat.yMMMd(strings.localeName);
    return Scaffold(
      appBar: AppBar(title: Text(strings.visitsTitle)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 88),
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(strings.visitsExplain),
          ),
          if (visits.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(strings.visitsEmpty),
            ),
          for (final visit in visits)
            // EN: Not merged into one item: a screen reader needs two, the visit
            //     (opens it) and its delete button, or a double tap could reach the
            //     wrong one (issue #40).
            // FR: Pas fusionnés en un seul élément : un lecteur d'écran en a besoin
            //     de deux, la visite (l'ouvre) et son bouton de suppression, sinon
            //     un double toucher pourrait atteindre le mauvais (issue n° 40).
            ListTile(
              title: Text(placeFullName(strings, visit.place)),
              subtitle: Text(
                visit.status == TripStatus.planned
                    ? '${dateFmt.format(visit.date)} · '
                        '${strings.tripStatusPlanned}'
                    : dateFmt.format(visit.date),
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => VisitEditScreen(existing: visit),
                ),
              ),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: strings.deleteVisit,
                onPressed: () => _delete(context, visit),
              ),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: Text(strings.addVisit),
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const VisitEditScreen()),
        ),
      ),
    );
  }

  // EN: Asked first, naming the visit: the button sits in a list of similar rows, and
  //     a deleted day changes the totals (FR-21).
  // FR: Demandé d'abord, en nommant la visite : le bouton est dans une liste de
  //     rangées semblables, et un jour supprimé change les totaux (FR-21).
  Future<void> _delete(BuildContext context, DayVisit visit) async {
    final strings = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final repo = context.read<TripRepository>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(strings.deleteVisit),
        content: Text(
          strings.deleteVisitConfirm(
            placeFullName(strings, visit.place),
            DateFormat.yMMMMd(strings.localeName).format(visit.date),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(strings.delete),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await repo.deleteVisit(visit.id);
    } on StorageWriteException {
      messenger.showSnackBar(SnackBar(content: Text(strings.errorSaveFailed)));
    }
  }
}

class VisitEditScreen extends StatefulWidget {
  // EN: The visit to correct or confirm, or null for a new one.
  // FR: La visite à corriger ou à confirmer, ou null pour une nouvelle.
  final DayVisit? existing;

  const VisitEditScreen({super.key, this.existing});

  @override
  State<VisitEditScreen> createState() => _VisitEditScreenState();
}

class _VisitEditScreenState extends State<VisitEditScreen> {
  TripStatus _status = TripStatus.actual;
  late DateTime _date;
  Place? _place;
  String? _dateError;
  String? _placeError;
  bool _worked = false;

  @override
  void initState() {
    super.initState();
    // EN: "Worked there" is loaded even when days worked are turned off and its
    //     switch is hidden, so saving another change never loses it.
    // FR: « Travaillé sur place » est chargé même quand les jours travaillés sont
    //     désactivés et son interrupteur masqué ; enregistrer un autre changement ne
    //     le perd donc jamais.
    final existing = widget.existing;
    if (existing != null) {
      _status = existing.status;
      _date = existing.date;
      _place = existing.place;
      _worked = existing.worked;
      return;
    }
    final now = DateTime.now();
    _date = DateTime(now.year, now.month, now.day);
    // EN: Start on the last recorded place, never a planned one (issue #44), as
    //     a new stay does, so someone who records one country sees no extra step
    //     on every visit (section 18, owner decision 2026-11-28). The place stays
    //     shown and can be changed before saving; with nothing recorded yet it is
    //     still asked for.
    // FR: Partir du dernier lieu consigné, jamais d'un lieu prévu (issue n° 44),
    //     comme un nouveau séjour, pour que quelqu'un qui ne consigne qu'un pays
    //     n'ait pas d'étape de plus à chaque visite (section 18, décision du
    //     propriétaire du 2026-11-28). Le lieu reste affiché et peut être changé
    //     avant d'enregistrer ; sans rien de consigné, il est encore demandé.
    _place = context.read<TripRepository>().startingPlace(_status);
  }

  Future<void> _save() async {
    final strings = AppLocalizations.of(context);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final place = _place;
    if (place == null) {
      setState(() => _placeError = strings.errorPlaceRequired);
      return;
    }
    final repo = context.read<TripRepository>();
    final existing = widget.existing;
    try {
      await (existing == null
          ? repo.addVisit(
              DayVisit.create(
                date: _date,
                place: place,
                status: _status,
                worked: _worked,
              ),
            )
          : repo.updateVisit(
              existing.copyWith(
                date: _date,
                place: place,
                status: _status,
                worked: _worked,
              ),
            ));
    } on TripValidationException catch (e) {
      if (e.problem == TripProblem.tooMany) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(strings.errorTooManyVisits(InputLimits.maxVisits)),
          ),
        );
      } else {
        setState(() => _dateError = strings.errorFutureArrival);
      }
      return;
    } on StorageWriteException {
      messenger.showSnackBar(SnackBar(content: Text(strings.errorSaveFailed)));
      return;
    }
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.existing == null ? strings.addVisit : strings.editVisit,
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<TripStatus>(
              segments: [
                ButtonSegment(
                  value: TripStatus.actual,
                  label: Text(strings.tripStatusActual),
                ),
                ButtonSegment(
                  value: TripStatus.planned,
                  label: Text(strings.tripStatusPlanned),
                ),
              ],
              selected: {_status},
              onSelectionChanged: (s) => setState(() {
                _status = s.first;
                _dateError = null;
              }),
            ),
            const SizedBox(height: 16),
            ValueRow(
              label: strings.fieldPlace,
              value: _place == null
                  ? strings.optionalNotSet
                  : placeFullName(strings, _place!),
              error: _placeError,
              onTap: () async {
                final picked = await pickPlace(
                  context,
                  recent: context.read<TripRepository>().recentPlaces(),
                );
                if (picked != null) {
                  setState(() {
                    _place = picked;
                    _placeError = null;
                  });
                }
              },
            ),
            ValueRow(
              label: strings.fieldVisitDate,
              value: DateFormat.yMMMMd(strings.localeName).format(_date),
              error: _dateError,
              onTap: () async {
                final picked = await pickDate(
                  context,
                  initial: _date,
                  first: DateTime(InputLimits.minTripYear),
                  last: DateTime(
                    DateTime.now().year + InputLimits.maxYearsAhead,
                    12,
                    31,
                  ),
                );
                if (picked != null) {
                  setState(() {
                    _date = picked;
                    _dateError = null;
                  });
                }
              },
            ),
            // EN: Only when days worked are turned on (WRK-1).
            // FR: Seulement si les jours travaillés sont activés (WRK-1).
            if (context.watch<PresenceSettings>().workEnabled)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(strings.visitWorked),
                value: _worked,
                onChanged: (v) => setState(() => _worked = v),
              ),
            const SizedBox(height: 24),
            FilledButton(onPressed: _save, child: Text(strings.save)),
          ],
        ),
      ),
    );
  }
}
