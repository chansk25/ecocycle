import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/screens/auth/login_screen.dart';
import 'package:ecocycle/src/screens/shared/notification_center.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/motion.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ecocycle/src/screens/admin/home_collection_admin_page.dart';
import '../../test/home_collection_test.dart'
    show FakeCollectionStore, serviceJob;
import '../../test/collection_detail_layout_test.dart' show detailAddress;
import '../../test/support/fake_auth_service.dart';
import '../../test/support/notification_fixtures.dart';
import 'preview_support.dart';

import 'package:ecocycle/src/models/smart_bin_admin_disposal.dart';
import 'package:ecocycle/src/screens/admin/admin_reward_offers_page.dart';
import 'package:ecocycle/src/screens/admin/admin_smart_bins_page.dart';
import 'package:ecocycle/src/widgets/eco_brand_mark.dart';
import '../../test/support/reward_fixtures.dart';
import '../../test/support/voucher_fixtures.dart';
import '../../test/support/smart_bin_admin_fixtures.dart';
import '../../test/support/smart_bin_fixtures.dart' show disposalRow;

void main() {
  for (final dark in [false, true]) {
    testWidgets('hover and field layout in ${dark ? "dark" : "light"} mode', (
      tester,
    ) async {
      await tester.runAsync(loadPreviewFonts);
      final output = Directory(previewDirectory('hover-layout-2026-11-18'));
      final mode = dark ? 'dark' : 'light';
      final theme = dark ? AppTheme.dark : AppTheme.light;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var key = GlobalKey();

      Future<void> show(Widget page, Size size) async {
        key = GlobalKey();
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme,
              home: page,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      Future<ByteData> capture([String? name]) async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final data = await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            if (name != null) {
              final png = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await output.create(recursive: true);
              await File(
                '${output.path}/$name-$mode.png',
              ).writeAsBytes(png!.buffer.asUint8List());
            }
            return image.toByteData(format: ui.ImageByteFormat.rawRgba);
          } finally {
            image.dispose();
          }
        });
        return data!;
      }

      Future<void> verifyHover(
        Finder target,
        Offset pointer,
        List<Offset> samples,
        String name, {
        List<Offset> unchanged = const [],
      }) async {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await tester.pumpAndSettle();
        final before = await capture();
        await mouse.moveTo(pointer);
        await tester.pumpAndSettle();
        final after = await capture(name);
        for (final p in samples) {
          expect(tester.getRect(target).contains(p), isTrue);
          final index =
              4 *
              (p.dy.floor() * tester.view.physicalSize.width.toInt() +
                  p.dx.floor());
          expect(
            after.getUint32(index),
            isNot(before.getUint32(index)),
            reason: 'Hover must cover $p',
          );
        }
        for (final p in unchanged) {
          final index =
              4 *
              (p.dy.floor() * tester.view.physicalSize.width.toInt() +
                  p.dx.floor());
          expect(
            after.getUint32(index),
            before.getUint32(index),
            reason:
                'Read-only body and neighbouring controls retain their colour.',
          );
        }
        await mouse.removePointer();
        await tester.pumpAndSettle();
      }

      await show(
        AuthScope(service: FakeAuthService(), child: const LoginScreen()),
        const Size(560, 760),
      );
      final staff = find.widgetWithText(TextButton, 'Staff');
      final box = tester.getRect(staff);
      final slider = tester.getRect(
        find
            .descendant(
              of: find.byType(AnimatedPositioned),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(box.top, slider.top);
      expect(box.bottom, slider.bottom);
      await verifyHover(staff, box.center, [
        Offset(box.left + 24, box.top + 2),
        Offset(box.left + 24, box.bottom - 2),
      ], 'login');
      await tester.tapAt(Offset(box.left + 24, box.bottom - 2));
      await tester.pumpAndSettle();
      expect(
        find.text('Admin and collector accounts are issued by EcoCycle.'),
        findsOneWidget,
      );

      final store = NotificationFixture();
      var opened = 0;
      store.rows = [
        for (final (id, title, body) in [
          (
            'one',
            'New pickup request',
            'A customer requested collection of an Apple iPhone 13 in Segamat.',
          ),
          (
            'two',
            'Booking updated',
            'The customer has updated their collection details.',
          ),
        ])
          AppNotification(
            id: id,
            eventKey: 'admin_new_booking',
            category: 'collection',
            title: title,
            body: body,
            relatedType: 'booking',
            relatedId: id,
            createdAt: DateTime(2026, 11, 18),
          ),
      ];
      await show(
        NotificationCenterPage(
          store: store,
          role: LoginRole.admin,
          onOpen: (_, row) async {
            expect(row.id, 'one');
            opened++;
          },
        ),
        const Size(600, 650),
      );
      final link = find.text('View booking').first;
      final card = find
          .ancestor(of: link, matching: find.byType(Pressable))
          .first;
      final r = tester.getRect(card);
      expect(
        find.descendant(of: card, matching: find.byType(InkWell)),
        findsOneWidget,
      );
      await verifyHover(card, tester.getCenter(link), [
        Offset(r.right - 28, r.top + 5),
        Offset(r.right - 28, r.bottom - 5),
      ], 'notifications');
      await tester.tap(link);
      await tester.pumpAndSettle();
      await tester.tapAt(Offset(r.right - 28, r.bottom - 5));
      await tester.pumpAndSettle();
      expect(opened, 2);
      expect(store.read, ['one']);
      for (final (name, size) in [
        ('desktop', const Size(780, 710)),
        ('mobile', const Size(390, 1040)),
      ]) {
        final job = serviceJob(
          'cancelled',
          extra: {
            'pickup_address': detailAddress,
            'inspection_report':
                'The display has visible cracks. The device powered on during inspection.',
            'decline_reason':
                'The customer declined the final offer and kept the device.',
            'final_price': 422,
            'payout_method': 'cash',
            'payout_status': 'cancelled',
          },
        );
        await show(
          Scaffold(
            body: HomeCollectionAdminPage(
              bookingId: job.bookingId,
              store: FakeCollectionStore(job),
            ),
          ),
          size,
        );
        final customer = tester.getRect(find.text(job.customerName));
        final address = tester.getRect(find.text(detailAddress));
        expect(address.left, customer.left);
        expect(
          address.left,
          name == 'desktop'
              ? greaterThan(tester.getRect(find.text('Address')).right)
              : equals(tester.getRect(find.text('Address')).left),
        );
        await capture('booking-$name');
      }
      final rewards = MemoryRewardStore();
      final offers = MemoryAdminOfferStore(rewards);
      await show(
        Scaffold(
          body: SingleChildScrollView(
            child: AdminRewardOffersPage(embedded: true, store: offers),
          ),
        ),
        const Size(950, 560),
      );
      final terms = find.widgetWithText(ListTile, 'Terms');
      await tester.tap(terms);
      await tester.pumpAndSettle();
      final body = find.text('One voucher per order.');
      expect(body, findsOneWidget);
      final h = tester.getRect(terms);
      await verifyHover(
        terms,
        h.center,
        [
          Offset(h.left + 2, h.bottom - 2),
          Offset(h.right - 3, h.bottom - 2),
          Offset(h.left + 22, h.top + 2),
          Offset(h.right - 23, h.top + 2),
        ],
        'terms',
        unchanged: [Offset(h.right - 24, tester.getCenter(body).dy)],
      );
      await tester.tap(body);
      await tester.pumpAndSettle();
      expect(body, findsOneWidget);
      await tester.tapAt(Offset(h.left + 2, h.bottom - 2));
      await tester.pumpAndSettle();
      expect(body, findsNothing);
      final bins = MemorySmartBinAdminStore();
      bins.rowsOverride = [
        for (final (item, place, status, points) in [
          ('usb_cable', 'Bukit Siput', 'accepted', 10),
          ('wired_earphones', 'Taman ABC', 'rejected', 0),
        ])
          SmartBinAdminDisposal.fromMap({
            ...disposalRow(bins.now),
            'disposal_id': item,
            'item_type': item,
            'customer_name': 'Customer A',
            'location_name': place,
            'disposal_status': status,
            'awarded_points': points,
            'reversed_points': 0,
            'is_demo': true,
          }),
      ];
      await show(
        Scaffold(body: AdminSmartBinDisposalsPage(store: bins)),
        const Size(950, 980),
      );
      expect(find.byIcon(Icons.cable_outlined), findsOneWidget);
      expect(find.byIcon(Icons.headphones_outlined), findsOneWidget);
      expect(find.byType(EcoBrandMark), findsNothing);
      await capture('disposals');
      await tester.tap(find.text('Bukit Siput'));
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.byIcon(Icons.cable_outlined),
        ),
        findsOneWidget,
      );
      final value = tester.widget<SelectableText>(
        find.descendant(
          of: dialog,
          matching: find.byWidgetPredicate(
            (widget) => widget is SelectableText && widget.data == 'Customer A',
          ),
        ),
      );
      final label = tester.widget<Text>(
        find.descendant(of: dialog, matching: find.text('Customer')),
      );
      final palette = tester.element(dialog).colors;
      expect(value.style?.color, palette.ink);
      expect(label.style?.color, palette.muted);
      for (final color in [palette.ink, palette.muted]) {
        final luminances = [
          color.computeLuminance(),
          palette.panel.computeLuminance(),
        ]..sort();
        expect(
          (luminances.last + .05) / (luminances.first + .05),
          greaterThanOrEqualTo(4.5),
        );
      }
      await capture('disposal-details');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(store.close);
      await tester.runAsync(rewards.close);
      await tester.runAsync(bins.close);
    });
  }
}
