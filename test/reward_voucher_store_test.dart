import 'dart:convert';
import 'package:ecocycle/src/services/reward_voucher_store.dart';
import 'package:ecocycle/src/services/reward_store.dart';
import 'package:ecocycle/src/models/reward_voucher_data.dart';
import 'package:ecocycle/src/models/reward_tier_benefits.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'reward_store_test.dart' show RewardHttpFixture;
import 'support/voucher_fixtures.dart';

void main() {
  late RewardHttpFixture fixture;
  late SupabaseRewardVoucherStore store;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fixture = RewardHttpFixture();
    store = SupabaseRewardVoucherStore(fixture.client);
  });
  tearDown(() => fixture.client.dispose());
  test(
    'tier-aware redemption sends only expected server quote fields and preserves the retry key',
    () async {
      await fixture.signIn();
      final requests = <Map<String, dynamic>>[];
      var fail = true;
      fixture.extraResponder = (r) async {
        if (!r.url.path.endsWith('redeem_reward_offer_with_benefit')) {
          return null;
        }
        requests.add(Map<String, dynamic>.from(jsonDecode(r.body) as Map));
        return http.Response(
          jsonEncode(
            fail ? {'code': 'XX000', 'message': 'Unknown result'} : 'voucher-1',
          ),
          fail ? 500 : 200,
          request: r,
          headers: {'content-type': 'application/json'},
        );
      };
      final quote = RewardBenefitQuote.fromMap({
        'base_points_cost': 300,
        'points_cost': 285,
        'tier_level': 'silver',
        'discount_percent': 5,
        'policy_revision': 1,
      });
      await expectLater(
        store.redeem('offer-1', quote: quote),
        throwsA(isA<PostgrestException>()),
      );
      fail = false;
      expect(await store.redeem('offer-1', quote: quote), 'voucher-1');
      expect(requests[0], requests[1]);
      expect(requests[0]['p_expected_points'], 285);
      expect(requests[0]['p_expected_revision'], 1);
      expect(requests[0]['p_expected_tier'], 'silver');
      expect(requests[0].containsKey('p_discount_percent'), false);
    },
  );
  test(
    'failed publication reports the saved voucher without creating it again',
    () async {
      await fixture.signIn();
      var creations = 0;
      fixture.extraResponder = (r) async {
        if (r.url.path.endsWith('admin_save_reward_offer')) {
          creations++;
          return http.Response(
            '"created-offer"',
            200,
            request: r,
            headers: {'content-type': 'application/json'},
          );
        }
        if (r.url.path.endsWith('admin_publish_reward_offer')) {
          return http.Response(
            '{"code":"XX000","message":"Unavailable"}',
            500,
            request: r,
            headers: {'content-type': 'application/json'},
          );
        }
        return null;
      };
      await expectLater(
        store.createOffer({'title': 'Test'}),
        throwsA(
          isA<RewardException>().having(
            (e) => e.message,
            'message',
            contains('Voucher saved, but publishing could not be confirmed'),
          ),
        ),
      );
      expect(creations, 1);
    },
  );
  test(
    'admin offer mutations send complete typed snapshots and dedicated RPCs',
    () async {
      await fixture.signIn();
      final requests = <String, Map<String, dynamic>>{};
      fixture.extraResponder = (r) async {
        requests[r.url.pathSegments.last] = Map<String, dynamic>.from(
          jsonDecode(r.body) as Map,
        );
        return http.Response(
          r.url.path.endsWith('admin_save_reward_offer')
              ? '"new-offer-id"'
              : 'null',
          200,
          request: r,
          headers: {'content-type': 'application/json'},
        );
      };
      final offer = RewardOffer.fromMap(offerRow());
      final data = {'offer_key': offer.offerKey, 'title': 'Edited title'};
      await store.editOffer(offer, data);
      expect(requests['admin_save_reward_offer'], {
        'p_offer': data,
        'p_offer_id': offer.offerId,
        'p_expected': offer.toMap(),
      });
      await store.publishOffer(offer, false);
      await store.deleteOffer(offer);
      await store.createOffer(data);
      final edit = requests['admin_save_reward_offer'];
      // The later create uses the same save API with no historical identity.
      expect(edit, {'p_offer': data});
      expect(requests['admin_publish_reward_offer'], {
        'p_offer_id': 'new-offer-id',
        'p_active': true,
      });
      expect(requests['admin_change_reward_offer_state'], {
        'p_offer_id': offer.offerId,
        'p_active': false,
        'p_expected': offer.toMap(),
      });
      expect(requests['admin_delete_reward_offer'], {
        'p_offer_id': offer.offerId,
        'p_expected': offer.toMap(),
      });
      expect(offer.toMap().length, 18);
      expect(RewardOffer.fromMap(offer.toMap()).toMap(), offer.toMap());
      expect(offer.deletedAt, isNull);
    },
  );
  test(
    'uncertain redemption keeps one persisted key across retries; success clears it',
    () async {
      await fixture.signIn();
      final keys = <String>[];
      var fail = true;
      fixture.extraResponder = (r) async {
        if (!r.url.path.endsWith('redeem_reward_offer')) return null;
        keys.add((jsonDecode(r.body) as Map)['p_key'] as String);
        return http.Response(
          jsonEncode(
            fail
                ? {'code': 'XX000', 'message': 'Fixture unknown outcome'}
                : 'voucher-1',
          ),
          fail ? 500 : 200,
          request: r,
          headers: {'content-type': 'application/json'},
        );
      };
      await expectLater(
        store.redeem('offer-1'),
        throwsA(isA<PostgrestException>()),
      );
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().where((k) => k.contains('redemption')),
        isNotEmpty,
      );
      fail = false;
      expect(await store.redeem('offer-1'), 'voucher-1');
      expect(keys[0], keys[1]);
      expect(prefs.getKeys().where((k) => k.contains('redemption')), isEmpty);
    },
  );
  test(
    'catalogue pagination and all original redemption attributes survive parsing',
    () async {
      await fixture.signIn();
      fixture.extraResponder = (r) async {
        final data = r.url.path.endsWith('get_reward_catalogue')
            ? List.generate(21, (i) => offerRow(id: 'offer-$i'))
            : r.url.path.endsWith('get_my_reward_vouchers')
            ? [voucherRow()]
            : null;
        return data == null
            ? null
            : http.Response(
                jsonEncode(data),
                200,
                request: r,
                headers: {'content-type': 'application/json'},
              );
      };
      final offers = await store.offers();
      expect(offers.rows.length, 20);
      expect(offers.hasMore, true);
      final owned = (await store.vouchers()).rows.single;
      expect(owned.rewardTransactionId, 'movement-1');
      expect(owned.idempotencyKey, 'request-1');
      expect(owned.usable, true);
    },
  );
}
