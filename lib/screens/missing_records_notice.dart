// EN: The warning that stays on every screen showing figures while some stays or
//     day visits are missing from them (FR-13, NFR-4). One message at launch is not
//     enough: a total read next week, or a file handed to someone, would look
//     complete. It shows nothing at all when every record was read.
//
//     It ends in one of two ways: the app is updated, when a newer version wrote the
//     data, or the user says they have checked their records. The app cannot know
//     what was in a damaged record, so only the user can say nothing is missing.
// FR: L'avertissement qui reste sur chaque écran montrant des chiffres tant que des
//     séjours ou des visites d'un jour y manquent (FR-13, NFR-4). Un seul message au
//     lancement ne suffit pas : un total lu la semaine suivante, ou un fichier remis
//     à quelqu'un, semblerait complet. Il n'affiche rien du tout quand tout a été lu.
//
//     Il prend fin de deux façons : l'appli est mise à jour, quand une version plus
//     récente a écrit les données, ou l'utilisateur dit avoir vérifié ses données.
//     L'appli ne peut pas savoir ce que contenait un enregistrement abîmé ; seul
//     l'utilisateur peut donc dire que rien ne manque.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:snowbird_in_usa_tracker/config/app_identity.dart';
import 'package:snowbird_in_usa_tracker/l10n/app_localizations.dart';
import 'package:snowbird_in_usa_tracker/screens/section_heading.dart';
import 'package:snowbird_in_usa_tracker/services/storage_service.dart';
import 'package:snowbird_in_usa_tracker/state/trip_repository.dart';

class MissingRecordsNotice extends StatelessWidget {
  // EN: [brief] shows the title alone, beside a result far below the full notice.
  //     [canDismiss] offers the "I have checked" button, on the main screen only,
  //     where the list to check is.
  // FR: [brief] montre le titre seul, à côté d'un résultat loin sous l'avis complet.
  //     [canDismiss] offre le bouton « j'ai vérifié », sur l'écran principal
  //     seulement, là où se trouve la liste à vérifier.
  final bool brief;
  final bool canDismiss;

  const MissingRecordsNotice({
    super.key,
    this.brief = false,
    this.canDismiss = false,
  });

  @override
  Widget build(BuildContext context) {
    final problem = context.watch<TripRepository>().recordsProblem;
    if (problem == StorageLoadProblem.none) return const SizedBox.shrink();
    final strings = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final newer = problem == StorageLoadProblem.newerVersion;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      // EN: A border and words, never colour alone (ACC-1).
      // FR: Une bordure et des mots, jamais la couleur seule (ACC-1).
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: theme.colorScheme.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.warning_amber_rounded),
                const SizedBox(width: 8),
                Expanded(
                  child: brief
                      ? Text(strings.missingRecordsTitle)
                      : SectionHeading(
                          strings.missingRecordsTitle,
                          style: theme.textTheme.titleSmall,
                        ),
                ),
              ],
            ),
            if (!brief) ...[
              const SizedBox(height: 4),
              Text(
                switch (problem) {
                  StorageLoadProblem.newerVersion =>
                    strings.missingRecordsNewer(AppIdentity.name),
                  StorageLoadProblem.recovered =>
                    strings.missingRecordsRecovered,
                  _ => strings.missingRecordsUnreadable,
                },
              ),
              if (canDismiss && !newer)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: () => _confirm(context),
                    child: Text(strings.missingRecordsChecked),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  // EN: Asked first: once hidden, totals and files no longer say anything is missing.
  // FR: Demandé d'abord : une fois masqué, ni les totaux ni les fichiers ne disent
  //     plus qu'il manque quelque chose.
  Future<void> _confirm(BuildContext context) async {
    final strings = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final repo = context.read<TripRepository>();
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(strings.missingRecordsConfirmTitle),
        content: Text(strings.missingRecordsConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(strings.missingRecordsHide),
          ),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await repo.confirmRecordsChecked();
    } on StorageWriteException {
      messenger.showSnackBar(SnackBar(content: Text(strings.errorSaveFailed)));
    }
  }
}
