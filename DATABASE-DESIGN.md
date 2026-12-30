# Database design (D1)

**Status: approved by the owner on 2026-12-29, with all four recommendations below.** The move itself
is D1 in `PLAN.md`; this says how. All three parts are
written; the results are in `DEVICE-PASS.md`. Only the two tests on real phones remain.

## In short

Stays, day visits and alerts move from a settings file to a small SQLite database on the phone.
Nothing changes on screen, no permission is added, and nothing leaves the phone. The old copy is
removed only after the new one has been read back, found identical, and opened again at a later
launch.

## Why

The app keeps its records with `shared_preferences`. Its own page says there is "no guarantee that
writes will be persisted to disk after returning" and that it "must not be used for storing critical
data". Each change also rewrites the whole list. A database confirms each change once it is written,
and a change is saved completely or not at all.

## What moves

| Data | Today | After |
|---|---|---|
| Stays, day visits, alerts | Settings file | Database |
| Home periods and tracked places | Settings file | Database (decision 2) |
| Originals of records that could not be read | Settings file | Database |
| Language, theme, text size, app lock, one-time notes | Settings file | Stays there: losing one harms no record |

## The package

**Chosen: `sqflite` 2.4.8** (18 December 2026, BSD licence).

- It uses the SQLite already in Android and iOS, so the app carries no extra native library.
- Its Android manifest asks for no permission, and its iOS privacy file declares no data collected.
- It supports iOS 12 and later (the app needs 15).
- Android 7, the oldest version supported, has an old SQLite. The design uses only basic commands.

| Not chosen | Why |
|---|---|
| `drift` | Adds generated code and its own SQLite library, for queries this app does not make |
| `sqlite3` directly | Its own SQLite library to ship and keep patched |
| A plain file, replaced as a whole | Simple, but we would have to write and prove the crash safety ourselves |

## How records are stored

One file, `records.db`, one row per record:

| Table | Columns |
|---|---|
| `stays`, `visits`, `alerts` | `id`, `data` (the record in the same JSON form as today) |
| `settings` | `name`, `data` (home periods, tracked places) |
| `set_aside` | `kind`, `data` (originals that could not be read) |
| `state` | `name`, `value` (progress of the copy, warnings already checked) |

- **Same JSON, same checks.** The existing reading code and its tests still decide what is valid. A
  new field or country needs no change of tables (MIG-5).
- **One bad row stays one bad row.** It moves to `set_aside`, the others load, and the missing-records
  warning (R1) shows.
- **All counting stays in Dart.** Lists are still loaded at launch, so no figure can change.
- **A newer app's file is never changed.** The app reads the file's version first, and refuses to
  write if it is newer (FR-12).

### File settings

| Setting | Why |
|---|---|
| Rollback journal, not WAL | WAL keeps recent changes in a second file; a backup that separates the two can lose them |
| `synchronous=FULL` | A saved change survives a power cut |
| `secure_delete=ON` | A deleted record is overwritten, not left in the file |
| Android: the `databases` folder. iOS: Application Support | Both are in the normal phone backup, and neither is shown to the user as a document |

## Copying the old records

At the first launch of the new version:

1. Read the old lists with today's code, including older formats and damaged records.
2. Write everything to the database in **one** step, marked "copied".
3. Close the file, open it again, and compare every record with the old list. Run SQLite's own check.
4. Only if all of it matches, mark it "verified". From then on the database is the only source.
5. At the **next** launch that opens the database cleanly, delete the old copy.

| If this happens | Then |
|---|---|
| The app or phone stops during steps 1 to 3 | Not marked "verified": the unfinished copy is dropped and made again from the old records |
| The comparison fails | The old records are shown, changes are refused with a message, and the copy is tried again at the next launch |
| The old records come from a newer app | Nothing is copied or removed; the warning asks for an update, as today |
| A backup from before the change is restored | No database yet, so the copy runs again |
| A backup with both is restored | The "verified" mark is inside the database, so the right one is used |

## Damaged database files

**The main risk found.** When Android finds a database file damaged, its standard handler **deletes
the file**, and `sqflite` uses that handler when it opens a file for writing. Unprotected, one bad
block could erase a whole history without a word.

The app therefore never opens the real file first:

1. At launch it makes a copy, opens the **copy**, and runs SQLite's check on it.
2. If the copy is sound, the real file is opened, and the copy is kept as a spare (decision 3).
3. If not, the damaged file is moved aside untouched. The spare is used if there is one, otherwise an
   empty database. Either way the missing-records warning shows, saying that recent changes may be
   missing.
4. If damage appears while the app is open, the lists in memory are written to a new file at once.

The spare is written again after every deletion, so a deleted record does not live on in it.

## Backup and size

- Android's automatic backup includes the database folder. It is limited to 25 MB for each app, and
  an app over the limit is not backed up to the cloud at all. A typical history should be well under
  1 MB. The largest one allowed (2,000 stays, every field full) could approach that with
  the spare, so **the spare and files moved aside are left out of the backup**, and a test measures
  the largest case.
- iOS includes Application Support in the phone backup. The spare is marked as excluded.
- A backup taken while the app is writing includes the journal, which SQLite uses to repair the file.

## What users and documents see

- No new screen. The first launch does the copy before the first screen, and it should not be noticeable.
- `PRIVACY.md` and the teagarden.net privacy page change with R6: they will mention the spare and the
  originals set aside.
- The licences page gains `sqflite` and FMDB (part of its iOS code).

## How it will be proved

**Automatic, at every change**

- Every present storage, migration and integrity test, run on a real SQLite file
  (`sqflite_common_ffi`, for tests only).
- Old records of versions 1, 2 and 3 give the same lists, totals and exports before and after.
- The copy is stopped after each step in turn; no run loses or doubles a record.
- A refused write leaves the list and the file as they were.
- Damaged, cut short, empty and newer files: nothing is deleted, and the warning shows.
- The release app still has no network permission, and contains no second SQLite library.

**On simulators and the emulator:** install the old version, add records, update, compare. Damage the
file on Android and confirm that the history survives. Back up and restore on Android with Google's
test tool. Measure the launch with 2,000 stays.

**On real phones, by the owner:** back up and restore an iPhone, and move to another Android phone.
Simulators cannot prove these two.

## Order of work

Each part is its own branch, with its own review.

1. **The store:** the database code and its tests, not yet used by the app.
2. **The switch:** the copy, the checks and the spare; the app starts using it.
3. **The proof:** update, damage, backup and speed tests on devices; `PRIVACY.md` and the plan.

Private testing starts after part 3. The missing-records warning (R1) must be merged before part 1.

## Owner decisions (approved 2026-12-29)

| # | Question | Decision |
|---|---|---|
| 1 | Use `sqflite`? | Yes |
| 2 | Move home periods and tracked places too? | Yes. The user typed them in, and home periods change the "assumed at home" days |
| 3 | Keep a spare copy on the phone? | Yes. It is the only way back from a damaged file. The cost is a second copy of the records on the phone |
| 4 | Remove the old copy one launch later, not at once? | Yes. It costs nothing and gives one more check |

## Sources (read 2026-12-29)

- [`shared_preferences`](https://pub.dev/packages/shared_preferences), [`sqflite`](https://pub.dev/packages/sqflite) and the source of `sqflite_android` 2.4.8
- Android: [Auto Backup](https://developer.android.com/identity/data/autobackup), and the source of [`DefaultDatabaseErrorHandler`](https://android.googlesource.com/platform/frameworks/base/+/refs/heads/main/core/java/android/database/DefaultDatabaseErrorHandler.java)
- SQLite: [write-ahead log](https://www.sqlite.org/wal.html), [how to corrupt a database](https://www.sqlite.org/howtocorrupt.html), [settings](https://www.sqlite.org/pragma.html)
- Apple: [iCloud backup](https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup)
