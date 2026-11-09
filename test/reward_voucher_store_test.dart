import 'dart:convert';
import 'package:ecocycle/src/services/reward_voucher_store.dart';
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
