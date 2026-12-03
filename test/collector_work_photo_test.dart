import 'dart:async';
import 'dart:typed_data';
import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/screens/collector/collector_shell.dart';
import 'package:ecocycle/src/services/collector_work_photo_store.dart';
import 'package:ecocycle/src/widgets/account_avatar.dart';
import 'package:ecocycle/src/widgets/collector_work_photo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
// Exercise the camera/gallery boundary with a local image.
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'home_collection_test.dart' show FakeCollectionStore, jobWithStatus;
import 'support/notification_fixtures.dart';
import 'support/schedule_fixture.dart';

Uint8List picture() =>
    Uint8List.fromList(img.encodePng(img.Image(width: 64, height: 64)));
const person = CollectorAccount(
  collectorId: 'collector',
  userId: 'staff',
  name: 'Jason',
  availabilityStatus: 'available',
);
const pending = CollectorAccount(
  collectorId: 'collector',
  userId: 'staff',
  name: 'Jason',
  availabilityStatus: 'available',
  pendingPhoto: 'new.png',
);

class _Photos extends Fake implements CollectorWorkPhotoStore {
  Uint8List bytes = picture();
  Uint8List? submitted;
  final decisions = <(String, String, bool)>[];
  @override
  Future<Uint8List> download(String path) async => bytes;
  @override
  Future<void> submit(Uint8List png) async {
    submitted = png;
  }

  @override
  Future<void> review(String id, String path, {required bool approve}) async {
    decisions.add((id, path, approve));
  }
}

class _Picker extends ImagePickerPlatform {
  Completer<void>? waitForSelection;
  ImageSource? selected;
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    selected = source;
    await waitForSelection?.future;
    return XFile.fromData(
      picture(),
      name: 'portrait.png',
      mimeType: 'image/png',
    );
  }
}

class _RefreshingProfile extends FakeCollectionStore {
  _RefreshingProfile() : super(jobWithStatus('assigned'));
  Completer<CollectorAccount?>? refresh;
  int reads = 0;

  @override
  Future<CollectorAccount?> loadMyCollectorProfile() {
    reads++;
    return refresh?.future ?? Future.value(person);
  }
}

void main() {
  for (final offline in [false, true]) {
    testWidgets(
      'gallery selection survives profile refresh on resume, offline=$offline',
      (t) async {
        SharedPreferences.setMockInitialValues({});
        final original = ImagePickerPlatform.instance;
        final picker = _Picker()..waitForSelection = Completer<void>();
        ImagePickerPlatform.instance = picker;
        addTearDown(() => ImagePickerPlatform.instance = original);
        final store = _RefreshingProfile();
        await t.pumpWidget(
          MaterialApp(
            home: CollectorShell(
              collectionStore: store,
              notificationStore: NotificationFixture(),
              scheduleStore: MemoryScheduleStore(),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('Me'));
        await t.pumpAndSettle();
        await t.tap(find.byType(AccountAvatar));
        await t.pumpAndSettle();
        await t.tap(find.text('Choose from gallery'));
        await t.pumpAndSettle();
        expect(picker.selected, ImageSource.gallery);

        final reads = store.reads;
        final editor = t.state(find.byType(CollectorPhotoEditorButton));
        store.refresh = Completer<CollectorAccount?>();
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pump();
        expect(store.reads, greaterThan(reads));
        if (offline) {
          store.refresh!.completeError(StateError('Offline'));
          await t.pump();
        }
        expect(editor.mounted, isTrue);
        picker.waitForSelection!.complete();
        for (
          var i = 0;
          i < 12 && find.text('Edit profile photo').evaluate().isEmpty;
          i++
        ) {
          await t.pump(const Duration(milliseconds: 50));
        }
        expect(find.text('Edit profile photo'), findsOneWidget);
        if (!offline) store.refresh!.complete(person);
        await t.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'collector chooses a gallery image, crops and submits the work photo',
    (t) async {
      final original = ImagePickerPlatform.instance;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      final picker = _Picker();
      ImagePickerPlatform.instance = picker;
      addTearDown(() => ImagePickerPlatform.instance = original);
      final photos = _Photos();
      var refreshes = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: CollectorPhotoEditorButton(
                profile: person,
                store: photos,
                onChanged: () => refreshes++,
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byType(AccountAvatar));
      await t.pumpAndSettle();
      expect(find.text('Take photo'), findsOneWidget);
      await t.tap(find.text('Choose from gallery'));
      await t.pump();
      final use = find.widgetWithText(FilledButton, 'Use photo');
      for (
        var i = 0;
        i < 30 &&
            (use.evaluate().isEmpty ||
                t.widget<FilledButton>(use).onPressed == null);
        i++
      ) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.tap(use);
      expect(picker.selected, ImageSource.gallery);
      for (var i = 0; i < 40 && photos.submitted == null; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(img.decodePng(photos.submitted!)!.width, 512);
      expect(refreshes, 1);
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
    },
  );

  for (final valid in [true, false]) {
    testWidgets('admin can review the exact pending image, valid=$valid', (
      t,
    ) async {
      final photos = _Photos();
      if (!valid) photos.bytes = Uint8List.fromList([1, 2, 3]);
      var refreshes = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => reviewCollectorPhoto(
                  context,
                  pending,
                  store: photos,
                  onChanged: () => refreshes++,
                ),
                child: const Text('Review work photo'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Review work photo'));
      await t.pump();
      final decision = find.widgetWithText(OutlinedButton, 'Request new photo');
      for (
        var i = 0;
        i < 30 &&
            (decision.evaluate().isEmpty ||
                t.widget<OutlinedButton>(decision).onPressed == null);
        i++
      ) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 50));
      }
      final approve = find.widgetWithText(FilledButton, 'Approve photo');
      expect(t.widget<FilledButton>(approve).enabled, valid);
      await t.tap(valid ? approve : decision);
      await t.pumpAndSettle();
      expect(photos.decisions, [('collector', 'new.png', valid)]);
      expect(refreshes, 1);
    });
  }

  testWidgets(
    'reassignment closes the old enlarged photo and replaces the identity',
    (t) async {
      final person = ValueNotifier(true);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 780);
      addTearDown(t.view.reset);
      addTearDown(person.dispose);
      final bytes = picture();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: person,
              builder: (_, first, _) => CollectorWorkAvatar(
                name: first ? 'Alice' : 'Jason',
                path: first ? 'one' : null,
                load: (_) async => bytes,
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byType(AccountAvatar));
      await t.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('Alice'), findsOneWidget);
      person.value = false;
      await t.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(find.text('Alice'), findsNothing);
      expect(find.text('J'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
